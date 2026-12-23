import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jetlag_app/geometry/map_geometry_engine.dart';
import 'package:jetlag_app/models/geo_models.dart';
import 'package:jetlag_app/models/question_models.dart';
import 'package:jetlag_app/models/station_models.dart';
import 'package:jetlag_app/services/location_service.dart';
import 'package:jetlag_app/services/train_station_service.dart';
import 'package:jetlag_app/state/game_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeLocationService extends LocationService {
  @override
  Future<LocationResult> getCurrentLocation() async =>
      const LocationResult.success(GeoPoint(47.3769, 8.5417));
}

void main() {
  // ~10 km x 10 km square centered near Zurich (47.3769, 8.5417)
  const center = GeoPoint(47.3769, 8.5417);
  final squareArea = [
    const GeoPoint(47.3319, 8.4754),
    const GeoPoint(47.3319, 8.6080),
    const GeoPoint(47.4219, 8.6080),
    const GeoPoint(47.4219, 8.4754),
  ];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('StationListParser', () {
    test('parses multiple coordinate formats and skips comments/blank lines', () {
      var seq = 0;
      const raw = '''
# Comment line
Zurich HB, 47.3779, 8.5402

Bern; 46.9488; 7.4391
Basel SBB: 47.5474, 7.5896
47.5003, 8.7239, Winterthur
47.0502, 8.3093
Invalid line here
BadLat, 95.0, 8.5
''';

      final result = StationListParser.parse(
        raw,
        idGenerator: () => 'id_${++seq}',
      );

      expect(result.stations.length, 5);
      expect(result.errors.length, 2);

      expect(result.stations[0].name, 'Zurich HB');
      expect(result.stations[0].location.latitude, closeTo(47.3779, 1e-6));
      expect(result.stations[0].location.longitude, closeTo(8.5402, 1e-6));
      expect(result.stations[0].source, StationSource.custom);

      expect(result.stations[1].name, 'Bern');
      expect(result.stations[2].name, 'Basel SBB');
      expect(result.stations[3].name, 'Winterthur');
      expect(result.stations[4].name, 'Custom Station 5');
    });
  });

  group('MapGeometryEngine station containment', () {
    test('identifies points inside valid region and excludes holes', () {
      final radarMiss = RadarQuestion(
        id: 'r1',
        createdAt: DateTime(2026),
        isActive: true,
        center: center,
        radiusMeters: 1500,
        isHit: false,
      );
      final analysis = MapGeometryEngine.analyze(
        gameAreaOuter: squareArea,
        questions: [radarMiss],
      );

      // Center is inside the Radar Miss hole -> eliminated
      expect(MapGeometryEngine.isPointInValidRegion(center, analysis), isFalse);

      // Point 3 km north is inside squareArea and outside the 1.5 km hole -> valid
      final northPoint = GeoMath.destinationPoint(center, 3000, 0);
      expect(
        MapGeometryEngine.isPointInValidRegion(northPoint, analysis),
        isTrue,
      );

      // Point 15 km away is outside the squareArea -> not valid
      final farPoint = GeoMath.destinationPoint(center, 15000, 0);
      expect(
        MapGeometryEngine.isPointInValidRegion(farPoint, analysis),
        isFalse,
      );
    });
  });

  group('TrainStationService', () {
    test('parses Overpass JSON, filters to polygon, and deduplicates nodes/ways',
        () {
      final overpassJson = {
        'elements': [
          {
            'type': 'node',
            'id': 1,
            'lat': 47.3779,
            'lon': 8.5402,
            'tags': {'name': 'Zürich HB', 'railway': 'station', 'operator': 'SBB'},
          },
          {
            'type': 'way',
            'id': 2,
            'center': {'lat': 47.3782, 'lon': 8.5405},
            'tags': {'name': 'Zürich HB', 'railway': 'station'},
          },
          {
            'type': 'node',
            'id': 3,
            'lat': 47.3663,
            'lon': 8.5518,
            'tags': {'name': 'Zürich Stadelhofen', 'railway': 'station'},
          },
          {
            'type': 'node',
            'id': 4,
            'lat': 47.5003,
            'lon': 8.7239,
            'tags': {'name': 'Winterthur (Outside)', 'railway': 'station'},
          },
        ],
      };

      final stations = TrainStationService.parseOverpassResponse(
        overpassJson,
        gameAreaPoints: squareArea,
      );

      expect(stations.length, 2);
      expect(stations.map((s) => s.name), ['Zürich HB', 'Zürich Stadelhofen']);
      expect(stations.first.id, 'osm_node_1');
      expect(stations.first.operatorName, 'SBB');
    });

    test('fetchStationsInRegion posts Overpass query and falls back on HTTP 504',
        () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        if (calls == 1) {
          return http.Response('Gateway Timeout', 504);
        }
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'elements': [
                {
                  'type': 'node',
                  'id': 10,
                  'lat': 47.3779,
                  'lon': 8.5402,
                  'tags': {'name': 'Zürich HB', 'railway': 'station'},
                },
              ],
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final service = TrainStationService(client: client);
      final result = await service.fetchStationsInRegion(squareArea);

      expect(calls, 2);
      expect(result.isSuccess, isTrue);
      expect(result.stations.length, 1);
      expect(result.stations.first.name, 'Zürich HB');
    });

    test('fetchStationsInRegion requires a defined game area', () async {
      final service = TrainStationService(
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      final result = await service.fetchStationsInRegion(const []);
      expect(result.isSuccess, isFalse);
      expect(result.errorMessage, isNotNull);
    });

    test('falls back cleanly when an endpoint returns Overpass XML error',
        () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        if (calls == 1) {
          return http.Response(
            '<?xml version="1.0" encoding="UTF-8"?>\n'
            '<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.0 Strict//EN" "http://www.w3.org/TR/xhtml1/DTD/xhtml1-strict.dtd">\n'
            '<html><body><p>Error: runtime error: Query timed out</p></body></html>',
            200,
          );
        }
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'elements': [
                {
                  'type': 'node',
                  'id': 20,
                  'lat': 47.3779,
                  'lon': 8.5402,
                  'tags': {'name': 'Zürich HB', 'railway': 'station'},
                },
              ],
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final service = TrainStationService(client: client);
      final result = await service.fetchStationsInRegion(squareArea);
      expect(calls, 2);
      expect(result.isSuccess, isTrue);
      expect(result.stations.single.name, 'Zürich HB');
    });

    test('parses OSM XML station response when mirror returns XML', () async {
      final client = MockClient((_) async {
        final xml = '''
<?xml version="1.0" encoding="UTF-8"?>
<osm version="0.6">
  <node id="1" lat="47.3779" lon="8.5402">
    <tag k="name" v="Zürich HB"/>
    <tag k="railway" v="station"/>
    <tag k="operator" v="SBB"/>
  </node>
  <way id="2">
    <center lat="47.3663" lon="8.5518"/>
    <tag k="name" v="Zürich Stadelhofen"/>
    <tag k="railway" v="station"/>
  </way>
</osm>
''';
        return http.Response.bytes(utf8.encode(xml), 200);
      });

      final service = TrainStationService(client: client);
      final result = await service.fetchStationsInRegion(squareArea);
      expect(result.isSuccess, isTrue);
      expect(result.stations.length, 2);
      expect(result.stations.map((s) => s.name), ['Zürich HB', 'Zürich Stadelhofen']);
      expect(result.stations.first.operatorName, 'SBB');
    });

    test('surfaces clean XML error when all Overpass endpoints return XML errors',
        () async {
      final client = MockClient((_) async {
        return http.Response(
          '<?xml version="1.0" encoding="UTF-8"?><html><body><p>Too many requests</p></body></html>',
          429,
        );
      });

      final service = TrainStationService(client: client);
      final result = await service.fetchStationsInRegion(squareArea);
      expect(result.isSuccess, isFalse);
      expect(result.errorMessage, contains('Too many requests'));
    });

    test('buildOverpassQuery uses fast node-only indexed tags without regexes',
        () {
      final query = TrainStationService.buildOverpassQuery(
        minLat: 47.3,
        minLng: 8.4,
        maxLat: 47.4,
        maxLng: 8.6,
      );
      expect(query, contains('node["railway"="station"]'));
      expect(query, contains('node["railway"="halt"]'));
      expect(query, isNot(contains('way[')));
      expect(query, isNot(contains('~')));
      expect(query, isNot(contains('relation')));
    });

    test('falls back when an endpoint returns HTTP 200 JSON with error field',
        () async {
      var calls = 0;
      final client = MockClient((_) async {
        calls++;
        if (calls == 1) {
          return http.Response(
            jsonEncode({'error': 'You are permanently banned'}),
            200,
          );
        }
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'elements': [
                {
                  'type': 'node',
                  'id': 30,
                  'lat': 47.3779,
                  'lon': 8.5402,
                  'tags': {'name': 'Zürich HB', 'railway': 'station'},
                },
              ],
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final service = TrainStationService(client: client);
      final result = await service.fetchStationsInRegion(squareArea);
      expect(calls, 2);
      expect(result.isSuccess, isTrue);
      expect(result.stations.single.name, 'Zürich HB');
    });

    test('filters subway/light_rail client-side unless included', () {
      final json = {
        'elements': [
          {
            'type': 'node',
            'id': 1,
            'lat': 47.3779,
            'lon': 8.5402,
            'tags': {'name': 'Main Rail', 'railway': 'station'},
          },
          {
            'type': 'node',
            'id': 2,
            'lat': 47.3790,
            'lon': 8.5410,
            'tags': {
              'name': 'Metro Stop',
              'railway': 'station',
              'station': 'subway',
            },
          },
        ],
      };

      final railOnly = TrainStationService.parseOverpassResponse(
        json,
        gameAreaPoints: squareArea,
        includeSubwayAndLightRail: false,
      );
      expect(railOnly.map((s) => s.name), ['Main Rail']);

      final withMetro = TrainStationService.parseOverpassResponse(
        json,
        gameAreaPoints: squareArea,
        includeSubwayAndLightRail: true,
      );
      expect(withMetro.map((s) => s.name), ['Main Rail', 'Metro Stop']);
    });

    test('skips heritage / tourist railway halts and disused stations', () {
      final json = {
        'elements': [
          {
            'type': 'node',
            'id': 1,
            'lat': 47.3779,
            'lon': 8.5402,
            'tags': {
              'name': 'Real Station',
              'railway': 'halt',
              'public_transport': 'station',
            },
          },
          {
            'type': 'node',
            'id': 2,
            'lat': 47.3790,
            'lon': 8.5410,
            'tags': {
              'name': 'Heritage Halt',
              'railway': 'halt',
              'usage': 'tourism',
            },
          },
          {
            'type': 'node',
            'id': 3,
            'lat': 47.3785,
            'lon': 8.5405,
            'tags': {
              'name': 'Preserved Halt',
              'railway': 'halt',
              'railway:preserved': 'yes',
            },
          },
          {
            'type': 'node',
            'id': 4,
            'lat': 47.3788,
            'lon': 8.5408,
            'tags': {
              'name': 'Closed Station',
              'railway': 'station',
              'disused': 'yes',
            },
          },
        ],
      };

      final stations = TrainStationService.parseOverpassResponse(
        json,
        gameAreaPoints: squareArea,
      );
      expect(stations.map((s) => s.name), ['Real Station']);
    });

    test('fetchStationsInRegions queries multiple polygons and filters accurately',
        () async {
      // Distant polygons (Zurich & Bern) stay separate; nearby ones merge.
      final polyA = [
        const GeoPoint(47.34, 8.48),
        const GeoPoint(47.34, 8.58),
        const GeoPoint(47.41, 8.58),
        const GeoPoint(47.41, 8.48),
      ];
      final polyB = [
        const GeoPoint(46.92, 7.38),
        const GeoPoint(46.92, 7.50),
        const GeoPoint(46.98, 7.50),
        const GeoPoint(46.98, 7.38),
      ];

      final client = MockClient((request) async {
        final data = request.url.queryParameters['data'] ?? '';
        // Expect two separate bbox clauses for distant cities
        expect(
          RegExp(r'node\["railway"="station"\]').allMatches(data).length,
          2,
        );
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'elements': [
                {
                  'type': 'node',
                  'id': 1,
                  'lat': 47.3779,
                  'lon': 8.5402,
                  'tags': {'name': 'Zürich HB', 'railway': 'station'},
                },
                {
                  'type': 'node',
                  'id': 2,
                  'lat': 46.9488,
                  'lon': 7.4391,
                  'tags': {'name': 'Bern', 'railway': 'station'},
                },
                {
                  'type': 'node',
                  'id': 3,
                  'lat': 47.2000,
                  'lon': 8.0000,
                  'tags': {'name': 'Between Cities', 'railway': 'station'},
                },
              ],
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final service = TrainStationService(client: client);
      final res = await service.fetchStationsInRegions([polyA, polyB]);
      expect(res.isSuccess, isTrue);
      expect(res.stations.map((s) => s.name), ['Bern', 'Zürich HB']);
    });

    test('merges adjacent city bounding boxes into one fast Overpass query', () {
      final duisburg = [
        const GeoPoint(51.35, 6.65),
        const GeoPoint(51.35, 6.82),
        const GeoPoint(51.54, 6.82),
        const GeoPoint(51.54, 6.65),
      ];
      final oberhausen = [
        const GeoPoint(51.44, 6.81),
        const GeoPoint(51.44, 6.92),
        const GeoPoint(51.55, 6.92),
        const GeoPoint(51.55, 6.81),
      ];
      final query = TrainStationService.buildOverpassQueryForPolygons(
        [duisburg, oberhausen],
      );
      expect(query, isNotNull);
      expect(
        RegExp(r'node\["railway"="station"\]').allMatches(query!).length,
        1,
      );
    });
  });

  group('GameController station integration', () {
    test('switches between API default, custom list, and both, and persists',
        () async {
      final mockClient = MockClient((_) async {
        return http.Response(
          jsonEncode({
            'elements': [
              {
                'type': 'node',
                'id': 100,
                'lat': 47.3779,
                'lon': 8.5402,
                'tags': {'name': 'API Station Central', 'railway': 'station'},
              },
              {
                'type': 'node',
                'id': 101,
                'lat': 47.4100,
                'lon': 8.5417,
                'tags': {'name': 'API Station North', 'railway': 'halt'},
              },
            ],
          }),
          200,
        );
      });

      final controller = GameController(
        locationService: _FakeLocationService(),
        stationService: TrainStationService(client: mockClient),
      );
      await controller.initialize();
      await controller.setPresetCircleGameArea(center, 6000);

      // Default mode is API
      expect(controller.activeGame.stationSourceMode, StationSourceMode.api);

      final fetchRes = await controller.fetchStationsInRegion();
      expect(fetchRes.isSuccess, isTrue);
      expect(controller.activeStations.length, 2);
      expect(controller.validActiveStationCount, 2);

      // Eliminate center with a 1.5 km Radar Miss -> API Station Central eliminated
      await controller.addRadarQuestion(
        center: center,
        radiusMeters: 1500,
        isHit: false,
      );
      expect(controller.validActiveStationCount, 1);

      // Add custom stations and switch to Custom mode
      final importRes = await controller.importCustomStationsFromText(
        'My Custom Stop, 47.4050, 8.5417',
      );
      expect(importRes.stations.length, 1);

      await controller.setStationSourceMode(StationSourceMode.custom);
      expect(controller.activeStations.length, 1);
      expect(controller.activeStations.first.name, 'My Custom Stop');

      await controller.setStationSourceMode(StationSourceMode.both);
      expect(controller.activeStations.length, 3);

      // Verify persistence across reload
      final reloaded = GameController(locationService: _FakeLocationService());
      await reloaded.initialize();
      expect(reloaded.activeGame.stationSourceMode, StationSourceMode.both);
      expect(reloaded.activeGame.apiStations.length, 2);
      expect(reloaded.activeGame.customStations.length, 1);

      controller.dispose();
      reloaded.dispose();
    });

    test(
        'station outside remaining area stays valid if its hiding zone radius overlaps valid region',
        () async {
      const center = GeoPoint(47.3769, 8.5417);
      // 1200 m north of center -> 300 m inside a 1500 m Radar Miss (so 500 m hiding zone reaches 200 m into valid area)
      final edgeOverlapStation = GeoMath.destinationPoint(center, 1200, 0);
      // 800 m north of center -> 700 m inside a 1500 m Radar Miss (outside 500 m Medium zone, inside 1000 m Large zone)
      final mediumEliminatedLargeValid =
          GeoMath.destinationPoint(center, 800, 0);
      // Center itself -> 1500 m from valid edge (eliminated in both Medium and Large)
      const deepEliminated = center;

      final controller = GameController(locationService: _FakeLocationService());
      await controller.initialize();
      await controller.setGameSize(GameSize.medium); // 500 m hiding zone
      await controller.setPresetCircleGameArea(center, 6000);
      await controller.setStationSourceMode(StationSourceMode.custom);
      await controller.importCustomStationsFromText(
        'Edge Overlap, ${edgeOverlapStation.latitude}, ${edgeOverlapStation.longitude}\n'
        'Medium Out Large In, ${mediumEliminatedLargeValid.latitude}, ${mediumEliminatedLargeValid.longitude}\n'
        'Deep Out, ${deepEliminated.latitude}, ${deepEliminated.longitude}',
      );
      controller.setDebugDisableQuestionWait(true);

      // Eliminate a 1500 m circle around center -> all 3 station centers are eliminated
      await controller.addRadarQuestion(
        center: center,
        radiusMeters: 1500,
        isHit: false,
      );

      final sEdge = controller.activeStations
          .firstWhere((s) => s.name == 'Edge Overlap');
      final sMid = controller.activeStations
          .firstWhere((s) => s.name == 'Medium Out Large In');
      final sDeep =
          controller.activeStations.firstWhere((s) => s.name == 'Deep Out');

      // All 3 station points themselves are outside the remaining valid area
      expect(controller.isStationPointInValidRegion(sEdge), isFalse);
      expect(controller.isStationPointInValidRegion(sMid), isFalse);
      expect(controller.isStationPointInValidRegion(sDeep), isFalse);

      // In Medium (500 m zone): Edge Overlap is still possible; the other 2 are eliminated
      expect(controller.isStationInValidRegion(sEdge), isTrue);
      expect(controller.isStationInValidRegion(sMid), isFalse);
      expect(controller.isStationInValidRegion(sDeep), isFalse);
      expect(controller.validActiveStationCount, 1);

      // In Large (1000 m zone): Medium Out Large In now also overlaps valid region
      await controller.setGameSize(GameSize.large);
      expect(controller.isStationInValidRegion(sEdge), isTrue);
      expect(controller.isStationInValidRegion(sMid), isTrue);
      expect(controller.isStationInValidRegion(sDeep), isFalse);
      expect(controller.validActiveStationCount, 2);

      controller.dispose();
    });

    test(
        'loadSelectedRegionData loads rail and subway/light rail separately and counts them together',
        () async {
      final mockClient = MockClient((request) async {
        final elements = [
          {
            'type': 'node',
            'id': 101,
            'lat': 47.3779,
            'lon': 8.5402,
            'tags': {'name': 'Zurich HB', 'railway': 'station'},
          },
          {
            'type': 'node',
            'id': 201,
            'lat': 47.3780,
            'lon': 8.5420,
            'tags': {
              'name': 'Central U-Bahn',
              'railway': 'station',
              'station': 'subway',
            },
          },
          {
            'type': 'node',
            'id': 202,
            'lat': 47.3750,
            'lon': 8.5380,
            'tags': {
              'name': 'West Light Rail',
              'railway': 'station',
              'station': 'light_rail',
            },
          },
        ];
        return http.Response(
          jsonEncode({'elements': elements}),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final controller = GameController(
        locationService: _FakeLocationService(),
        stationService: TrainStationService(client: mockClient),
      );
      await controller.initialize();
      await controller.setPresetCircleGameArea(center, 10000);

      final railRes = await controller.loadSelectedRegionData(
        includeStations: true,
        includeSubwayAndLightRail: false,
        includeDistricts: false,
        landmarkCategories: const [],
      );
      expect(railRes.stationsFetched, 1);
      expect(railRes.subwayLightRailFetched, isNull);
      expect(controller.isTrainStationsLoadedForRegion, isTrue);
      expect(controller.isSubwayLightRailLoadedForRegion, isFalse);
      expect(controller.railStationCount, 1);
      expect(controller.subwayLightRailStationCount, 0);
      expect(controller.activeStations.length, 1);

      final subwayRes = await controller.loadSelectedRegionData(
        includeStations: false,
        includeSubwayAndLightRail: true,
        includeDistricts: false,
        landmarkCategories: const [],
      );
      expect(subwayRes.stationsFetched, isNull);
      expect(subwayRes.subwayLightRailFetched, 2);
      expect(controller.isTrainStationsLoadedForRegion, isTrue);
      expect(controller.isSubwayLightRailLoadedForRegion, isTrue);
      expect(controller.railStationCount, 1);
      expect(controller.subwayLightRailStationCount, 2);
      expect(controller.activeStations.length, 3);
      expect(
        controller.activeGame.apiStations
            .where((s) => s.isSubwayOrLightRail)
            .length,
        2,
      );

      controller.dispose();
    });
  });
}
