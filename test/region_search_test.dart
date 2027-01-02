import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jetlag_app/geometry/map_geometry_engine.dart';
import 'package:jetlag_app/models/geo_models.dart';
import 'package:jetlag_app/models/station_models.dart';
import 'package:jetlag_app/services/api_cache.dart';
import 'package:jetlag_app/services/location_service.dart';
import 'package:jetlag_app/services/region_search_service.dart';
import 'package:jetlag_app/services/train_station_service.dart';
import 'package:jetlag_app/state/game_controller.dart';
import 'package:jetlag_app/widgets/map_overlays_builder.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeLocationService extends LocationService {
  @override
  Future<LocationResult> getCurrentLocation() async =>
      const LocationResult.success(GeoPoint(47.3769, 8.5417));
}

void main() {
  const center = GeoPoint(47.3769, 8.5417);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('MapGeometryEngine simplify & buffer', () {
    test('simplifyRing reduces high-vertex ring to maxPoints', () {
      final denseCircle = GeoMath.circleRing(center, 5000, segments: 240);
      final simplified =
          MapGeometryEngine.simplifyRing(denseCircle, maxPoints: 50);

      expect(simplified.length, lessThanOrEqualTo(50));
      expect(simplified.length, greaterThanOrEqualTo(12));
    });

    test('bufferPolygon expands and shrinks polygon area', () {
      final square = [
        const GeoPoint(47.35, 8.50),
        const GeoPoint(47.35, 8.56),
        const GeoPoint(47.40, 8.56),
        const GeoPoint(47.40, 8.50),
      ];
      final baseArea = MapGeometryEngine.analyze(
        gameAreaOuter: square,
        questions: const [],
      ).totalAreaSqKm;

      final expanded = MapGeometryEngine.bufferPolygon(square, 1000);
      final expandedArea = MapGeometryEngine.analyze(
        gameAreaOuter: expanded,
        questions: const [],
      ).totalAreaSqKm;

      final shrunk = MapGeometryEngine.bufferPolygon(square, -500);
      final shrunkArea = MapGeometryEngine.analyze(
        gameAreaOuter: shrunk,
        questions: const [],
      ).totalAreaSqKm;

      expect(expandedArea, greaterThan(baseArea * 1.25));
      expect(shrunkArea, lessThan(baseArea * 0.85));
    });
  });

  group('RegionSearchService', () {
    test('parses Polygon, MultiPolygon, and boundingbox fallback', () {
      final raw = [
        {
          'osm_type': 'relation',
          'osm_id': 1682248,
          'name': 'Zürich',
          'display_name': 'Zürich, Schweiz',
          'addresstype': 'city',
          'lat': '47.3744',
          'lon': '8.5410',
          'geojson': {
            'type': 'Polygon',
            'coordinates': [
              [
                [8.48, 47.34],
                [8.58, 47.34],
                [8.58, 47.41],
                [8.48, 47.41],
                [8.48, 47.34],
              ],
            ],
          },
        },
        {
          'osm_type': 'relation',
          'osm_id': 200,
          'name': 'Island City',
          'display_name': 'Island City',
          'addresstype': 'city',
          'lat': '47.0',
          'lon': '8.0',
          'geojson': {
            'type': 'MultiPolygon',
            'coordinates': [
              [
                [
                  [8.00, 47.00],
                  [8.01, 47.00],
                  [8.01, 47.01],
                  [8.00, 47.01],
                ],
              ],
              [
                [
                  [8.00, 47.00],
                  [8.20, 47.00],
                  [8.20, 47.20],
                  [8.00, 47.20],
                ],
              ],
            ],
          },
        },
        {
          'osm_type': 'node',
          'osm_id': 300,
          'name': 'Fallback Town',
          'display_name': 'Fallback Town',
          'addresstype': 'town',
          'lat': '47.5',
          'lon': '8.7',
          'boundingbox': ['47.48', '47.52', '8.68', '8.72'],
        },
      ];

      final places = RegionSearchService.parseNominatimResponse(raw);
      expect(places.length, 3);

      expect(places[0].name, 'Zürich');
      expect(places[0].hasExactPolygon, isTrue);
      expect(places[0].boundaryPolygon.length, 4);

      expect(places[1].name, 'Island City');
      expect(places[1].hasExactPolygon, isTrue);
      // Should select the larger MultiPolygon sub-ring (0.2 x 0.2 deg)
      expect(places[1].boundaryPolygon[1].longitude, closeTo(8.20, 1e-6));

      expect(places[2].name, 'Fallback Town');
      expect(places[2].hasExactPolygon, isFalse);
      expect(places[2].boundaryPolygon.length, 4);
    });

    test('searchPlaces queries Nominatim and applies region to GameController',
        () async {
      final client = MockClient((request) async {
        expect(request.url.queryParameters['q'], 'Zurich');
        expect(request.url.queryParameters['polygon_geojson'], '1');
        return http.Response.bytes(
          utf8.encode(
            jsonEncode([
              {
                'osm_type': 'relation',
                'osm_id': 1682248,
                'name': 'Zürich',
                'display_name': 'Zürich, Schweiz',
                'addresstype': 'city',
                'lat': '47.3744',
                'lon': '8.5410',
                'geojson': {
                  'type': 'Polygon',
                  'coordinates': [
                    [
                      [8.48, 47.34],
                      [8.58, 47.34],
                      [8.58, 47.41],
                      [8.48, 47.41],
                      [8.48, 47.34],
                    ],
                  ],
                },
              },
            ]),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final controller = GameController(
        locationService: _FakeLocationService(),
        regionSearchService: RegionSearchService(client: client),
      );
      await controller.initialize();

      final searchRes = await controller.searchRegions('Zurich');
      expect(searchRes.isSuccess, isTrue);
      expect(searchRes.places.length, 1);

      await controller.applyRegionPlace(searchRes.places.first);
      final baseArea = controller.analysis.totalAreaSqKm;
      expect(baseArea, greaterThan(40));

      await controller.bufferActiveGameArea(1000);
      expect(controller.analysis.totalAreaSqKm, greaterThan(baseArea));

      controller.dispose();
    });

    test('supports adding multiple cities, combining areas, removing one, and persisting',
        () async {
      final controller = GameController(
        locationService: _FakeLocationService(),
      );
      await controller.initialize();

      const cityA = RegionPlace(
        id: 'relation_1',
        name: 'Zürich',
        displayName: 'Zürich, Schweiz',
        placeType: 'city',
        center: GeoPoint(47.375, 8.53),
        hasExactPolygon: true,
        boundaryPolygon: [
          GeoPoint(47.34, 8.48),
          GeoPoint(47.34, 8.58),
          GeoPoint(47.41, 8.58),
          GeoPoint(47.41, 8.48),
        ],
      );

      const cityB = RegionPlace(
        id: 'relation_2',
        name: 'Winterthur',
        displayName: 'Winterthur, Schweiz',
        placeType: 'city',
        center: GeoPoint(47.50, 8.72),
        hasExactPolygon: true,
        boundaryPolygon: [
          GeoPoint(47.47, 8.69),
          GeoPoint(47.47, 8.76),
          GeoPoint(47.53, 8.76),
          GeoPoint(47.53, 8.69),
        ],
      );

      await controller.applyRegionPlace(cityA);
      final areaA = controller.analysis.totalAreaSqKm;
      expect(controller.activeGame.selectedRegions.length, 1);

      await controller.applyRegionPlace(cityB);
      expect(controller.activeGame.selectedRegions.length, 2);
      expect(controller.analysis.validPolygons.length, 2);
      expect(controller.analysis.totalAreaSqKm, greaterThan(areaA * 1.4));

      // Verify persistence across reload
      final reloaded = GameController(locationService: _FakeLocationService());
      await reloaded.initialize();
      expect(reloaded.activeGame.selectedRegions.length, 2);
      expect(reloaded.analysis.validPolygons.length, 2);

      // Removing one city leaves the other intact
      await reloaded.removeSelectedRegion('relation_1');
      expect(reloaded.activeGame.selectedRegions.length, 1);
      expect(reloaded.activeGame.selectedRegions.single.name, 'Winterthur');

      controller.dispose();
      reloaded.dispose();
    });

    test('adjacent and overlapping multi-city polygons never drop a city in analyze',
        () {
      // Simulate adjacent/overlapping simplified borders like Duisburg + Oberhausen + Essen
      final duisburgLike = [
        const GeoPoint(51.35, 6.65),
        const GeoPoint(51.35, 6.82),
        const GeoPoint(51.45, 6.83),
        const GeoPoint(51.54, 6.81),
        const GeoPoint(51.54, 6.65),
      ];
      final oberhausenLike = [
        const GeoPoint(51.44, 6.81),
        const GeoPoint(51.44, 6.92),
        const GeoPoint(51.55, 6.92),
        const GeoPoint(51.55, 6.80),
      ];
      final essenLike = [
        const GeoPoint(51.36, 6.90),
        const GeoPoint(51.36, 7.10),
        const GeoPoint(51.50, 7.10),
        const GeoPoint(51.50, 6.89),
      ];

      final a1 = MapGeometryEngine.analyze(
        gameAreaOuter: const [],
        gameAreaPolygons: [duisburgLike],
        questions: const [],
      );
      final combined = MapGeometryEngine.analyze(
        gameAreaOuter: const [],
        gameAreaPolygons: [duisburgLike, oberhausenLike, essenLike],
        questions: const [],
      );

      expect(combined.validPolygons, isNotEmpty);
      expect(combined.totalAreaSqKm, greaterThan(a1.totalAreaSqKm * 2.0));
      // Points in each of the 3 cities must be inside the valid combined region
      expect(
        MapGeometryEngine.isPointInValidRegion(
          const GeoPoint(51.43, 6.77),
          combined,
        ),
        isTrue,
      );
      expect(
        MapGeometryEngine.isPointInValidRegion(
          const GeoPoint(51.47, 6.86),
          combined,
        ),
        isTrue,
      );
      expect(
        MapGeometryEngine.isPointInValidRegion(
          const GeoPoint(51.45, 7.01),
          combined,
        ),
        isTrue,
      );
    });

    test('handles 4 dense overlapping 120-vertex polygons without hanging', () {
      final densePolys = [
        GeoMath.circleRing(const GeoPoint(51.43, 6.76), 7000, segments: 120),
        GeoMath.circleRing(const GeoPoint(51.47, 6.86), 7000, segments: 120),
        GeoMath.circleRing(const GeoPoint(51.45, 7.01), 7000, segments: 120),
        GeoMath.circleRing(const GeoPoint(51.23, 6.78), 7000, segments: 120),
      ];
      final sw = Stopwatch()..start();
      final res = MapGeometryEngine.analyze(
        gameAreaOuter: const [],
        gameAreaPolygons: densePolys,
        questions: const [],
      );
      sw.stop();
      expect(res.validPolygons, isNotEmpty);
      expect(res.totalAreaSqKm, greaterThan(400));
      expect(sw.elapsedMilliseconds, lessThan(3000));
    });

    test('fetchDistrictsInRegion fetches and persists Stadtteil districts via Overpass on demand',
        () async {
      final client = MockClient((request) async {
        if (request.url.host.contains('nominatim')) {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode([
                {
                  'osm_type': 'relation',
                  'osm_id': 62713,
                  'name': 'Essen',
                  'display_name': 'Essen, Nordrhein-Westfalen, Deutschland',
                  'addresstype': 'city',
                  'lat': '51.45',
                  'lon': '7.01',
                  'geojson': {
                    'type': 'Polygon',
                    'coordinates': [
                      [
                        [6.90, 51.38],
                        [7.12, 51.38],
                        [7.12, 51.52],
                        [6.90, 51.52],
                        [6.90, 51.38],
                      ],
                    ],
                  },
                },
              ]),
            ),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'elements': [
                {
                  'type': 'relation',
                  'id': 9001,
                  'tags': {
                    'name': 'Südviertel',
                    'boundary': 'administrative',
                    'admin_level': '10',
                  },
                  'members': [
                    {
                      'role': 'outer',
                      'geometry': [
                        {'lat': 51.44, 'lon': 7.00},
                        {'lat': 51.44, 'lon': 7.02},
                        {'lat': 51.46, 'lon': 7.02},
                      ],
                    },
                    {
                      'role': 'outer',
                      'geometry': [
                        {'lat': 51.46, 'lon': 7.02},
                        {'lat': 51.46, 'lon': 7.00},
                        {'lat': 51.44, 'lon': 7.00},
                      ],
                    },
                  ],
                },
              ],
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final controller = GameController(
        locationService: _FakeLocationService(),
        regionSearchService: RegionSearchService(client: client),
      );
      await controller.initialize();

      final searchRes = await controller.searchRegions('Essen');
      expect(searchRes.isSuccess, isTrue);

      await controller.applyRegionPlace(searchRes.places.first);
      expect(controller.isFetchingDistricts, isFalse);
      expect(controller.activeGame.districts, isEmpty);

      final fetched = await controller.fetchDistrictsInRegion();
      expect(fetched.length, 1);
      expect(controller.activeGame.districts.length, 1);
      expect(controller.activeGame.districts.single.name, 'Südviertel');
      expect(controller.activeGame.districts.single.points.length, greaterThanOrEqualTo(3));

      controller.dispose();
    });

    test('parseOverpassDistricts excludes border-touching neighbor cities and prefers admin_level 10',
        () {
      final mulheimPoly = [
        const GeoPoint(51.38, 6.80),
        const GeoPoint(51.38, 6.95),
        const GeoPoint(51.48, 6.95),
        const GeoPoint(51.48, 6.80),
      ];
      final districts = RegionSearchService.parseOverpassDistricts(
        {
          'elements': [
            {
              'type': 'relation',
              'id': 1,
              'tags': {
                'name': 'Duisburg-Neudorf (Neighbor)',
                'boundary': 'administrative',
                'admin_level': '10',
              },
              'members': [
                {
                  'role': 'outer',
                  'geometry': [
                    {'lat': 51.41, 'lon': 6.75},
                    {'lat': 51.41, 'lon': 6.801}, // touches border inside
                    {'lat': 51.44, 'lon': 6.75},
                  ],
                },
              ],
            },
            {
              'type': 'relation',
              'id': 2,
              'tags': {
                'name': 'Stadtbezirk 1 (Level 9)',
                'boundary': 'administrative',
                'admin_level': '9',
              },
              'members': [
                {
                  'role': 'outer',
                  'geometry': [
                    {'lat': 51.40, 'lon': 6.84},
                    {'lat': 51.40, 'lon': 6.90},
                    {'lat': 51.45, 'lon': 6.87},
                  ],
                },
              ],
            },
            {
              'type': 'relation',
              'id': 3,
              'tags': {
                'name': 'Broich',
                'boundary': 'administrative',
                'admin_level': '10',
              },
              'members': [
                {
                  'role': 'outer',
                  'geometry': [
                    {'lat': 51.41, 'lon': 6.84},
                    {'lat': 51.41, 'lon': 6.88},
                    {'lat': 51.44, 'lon': 6.86},
                  ],
                },
              ],
            },
          ],
        },
        [mulheimPoly],
      );

      expect(districts.length, 1);
      expect(districts.single.name, 'Broich');
    });

    test('removeSelectedRegion unloads that city\'s train stations and districts',
        () async {
      final controller = GameController(
        locationService: _FakeLocationService(),
      );
      await controller.initialize();

      const cityA = RegionPlace(
        id: 'city_a',
        name: 'City A',
        displayName: 'City A',
        placeType: 'city',
        center: GeoPoint(51.43, 6.85),
        hasExactPolygon: true,
        boundaryPolygon: [
          GeoPoint(51.40, 6.80),
          GeoPoint(51.40, 6.90),
          GeoPoint(51.46, 6.90),
          GeoPoint(51.46, 6.80),
        ],
      );
      const cityB = RegionPlace(
        id: 'city_b',
        name: 'City B',
        displayName: 'City B',
        placeType: 'city',
        center: GeoPoint(51.43, 7.05),
        hasExactPolygon: true,
        boundaryPolygon: [
          GeoPoint(51.40, 7.00),
          GeoPoint(51.40, 7.10),
          GeoPoint(51.46, 7.10),
          GeoPoint(51.46, 7.00),
        ],
      );

      await controller.applyRegionPlace(cityA);
      await controller.applyRegionPlace(cityB);

      // Seed stations & districts across both cities
      await controller.setStationsAndDistrictsForTest(
        stations: const [
          TrainStation(
            id: 's_a',
            name: 'Station A',
            location: GeoPoint(51.43, 6.85),
            source: StationSource.api,
          ),
          TrainStation(
            id: 's_b',
            name: 'Station B',
            location: GeoPoint(51.43, 7.05),
            source: StationSource.api,
          ),
        ],
        districts: const [
          DistrictBoundary(
            id: 'd_a',
            name: 'District A',
            points: [
              GeoPoint(51.42, 6.83),
              GeoPoint(51.42, 6.87),
              GeoPoint(51.44, 6.85),
            ],
          ),
          DistrictBoundary(
            id: 'd_b',
            name: 'District B',
            points: [
              GeoPoint(51.42, 7.03),
              GeoPoint(51.42, 7.07),
              GeoPoint(51.44, 7.05),
            ],
          ),
        ],
      );

      await controller.removeSelectedRegion('city_a');
      expect(controller.activeGame.apiStations.map((s) => s.id), ['s_b']);
      expect(controller.activeGame.districts.map((d) => d.id), ['d_b']);

      await controller.removeSelectedRegion('city_b');
      expect(controller.activeGame.apiStations, isEmpty);
      expect(controller.activeGame.districts, isEmpty);

      controller.dispose();
    });

    test('recentRegionSearches stores last 7 searched cities in MRU order across reload',
        () async {
      SharedPreferences.setMockInitialValues({});
      final client = MockClient((request) async {
        final q = request.url.queryParameters['q'] ?? 'City';
        final display =
            q.isEmpty ? 'City' : '${q[0].toUpperCase()}${q.substring(1)}';
        return http.Response.bytes(
          utf8.encode(
            jsonEncode([
              {
                'place_id': q.hashCode,
                'name': display,
                'display_name': '$display, Test',
                'type': 'city',
                'lat': '51.4556',
                'lon': '7.0116',
                'boundingbox': ['51.40', '51.50', '6.95', '7.10'],
              },
            ]),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final controller = GameController(
        locationService: _FakeLocationService(),
        regionSearchService: RegionSearchService(client: client),
      );
      await controller.initialize();
      expect(controller.recentRegionSearches.length, 7);
      expect(controller.recentRegionSearches.first, 'Essen');

      for (final city in [
        'Bochum',
        'Dortmund',
        'Duisburg',
        'Mülheim',
        'Oberhausen',
        'Gelsenkirchen',
        'Bottrop',
        'Herne',
      ]) {
        await controller.searchRegions(city);
      }

      // Capped at last 7 searched cities, most recent first
      expect(controller.recentRegionSearches, [
        'Herne',
        'Bottrop',
        'Gelsenkirchen',
        'Oberhausen',
        'Mülheim',
        'Duisburg',
        'Dortmund',
      ]);

      // Searching an existing city moves it to index 0 without duplicating
      await controller.searchRegions('duisburg');
      expect(controller.recentRegionSearches.first, 'Duisburg');
      expect(controller.recentRegionSearches.length, 7);

      controller.dispose();

      // Reload verifies persistence in SharedPreferences cache
      final reloaded = GameController(locationService: _FakeLocationService());
      await reloaded.initialize();
      expect(reloaded.recentRegionSearches, [
        'Duisburg',
        'Herne',
        'Bottrop',
        'Gelsenkirchen',
        'Oberhausen',
        'Mülheim',
        'Dortmund',
      ]);
      reloaded.dispose();
    });

    test(
        'parseNominatimResponse accepts only cities/towns/municipalities and filters out regions, states, counties, and countries',
        () {
      final raw = [
        {
          'osm_type': 'relation',
          'osm_id': 8888,
          'name': 'Ruhrgebiet',
          'display_name': 'Ruhrgebiet, Nordrhein-Westfalen, Deutschland',
          'addresstype': 'region',
          'lat': '51.45',
          'lon': '7.10',
          'boundingbox': ['51.30', '51.70', '6.60', '7.60'],
        },
        {
          'osm_type': 'relation',
          'osm_id': 62761,
          'name': 'Nordrhein-Westfalen',
          'display_name': 'Nordrhein-Westfalen, Deutschland',
          'addresstype': 'state',
          'lat': '51.43',
          'lon': '7.66',
          'boundingbox': ['50.32', '52.53', '5.86', '9.46'],
        },
        {
          'osm_type': 'relation',
          'osm_id': 62770,
          'name': 'Kreis Recklinghausen',
          'display_name': 'Kreis Recklinghausen, Nordrhein-Westfalen, Deutschland',
          'addresstype': 'county',
          'lat': '51.62',
          'lon': '7.15',
          'boundingbox': ['51.54', '51.75', '6.90', '7.40'],
        },
        {
          'osm_type': 'relation',
          'osm_id': 51477,
          'name': 'Deutschland',
          'display_name': 'Deutschland',
          'addresstype': 'country',
          'lat': '51.16',
          'lon': '10.45',
          'boundingbox': ['47.27', '55.09', '5.86', '15.04'],
        },
        {
          'osm_type': 'relation',
          'osm_id': 62713,
          'name': 'Essen',
          'display_name': 'Essen, North Rhine-Westphalia, Germany',
          'addresstype': 'city',
          'address': {
            'city': 'Essen',
            'state': 'North Rhine-Westphalia',
            'country': 'Germany',
          },
          'lat': '51.4556',
          'lon': '7.0116',
          'boundingbox': ['51.38', '51.52', '6.90', '7.12'],
        },
        {
          'osm_type': 'relation',
          'osm_id': 62456,
          'name': 'Mülheim an der Ruhr',
          'display_name': 'Mülheim an der Ruhr, Nordrhein-Westfalen, Deutschland',
          'addresstype': 'city',
          'lat': '51.4275',
          'lon': '6.8825',
          'boundingbox': ['51.38', '51.48', '6.80', '6.94'],
        },
        {
          'osm_type': 'relation',
          'osm_id': 62599,
          'name': 'Witten',
          'display_name': 'Witten, Ennepe-Ruhr-Kreis, Nordrhein-Westfalen, Deutschland',
          'addresstype': 'town',
          'lat': '51.44',
          'lon': '7.33',
          'boundingbox': ['51.40', '51.48', '7.28', '7.38'],
        },
      ];

      final places = RegionSearchService.parseNominatimResponse(raw);
      expect(
        places.map((p) => p.name).toList(),
        ['Essen', 'Mülheim an der Ruhr', 'Witten'],
      );
      // Structured address preferred when present
      expect(places[0].country, 'Germany');
      expect(places[0].state, 'North Rhine-Westphalia');
      // Falls back to display_name parsing when address object is absent
      expect(places[1].country, 'Deutschland');
      expect(places[1].state, 'Nordrhein-Westfalen');
      expect(places[2].country, 'Deutschland');
      expect(places[2].state, 'Nordrhein-Westfalen');
    });

    test(
        'Multiple selected cities (Mülheim, Essen, Duisburg) render all cities with distinct colors, enable City Matching, format pin info as [City]-[District], and cluster wide Overpass district queries',
        () async {
      SharedPreferences.setMockInitialValues({});
      final recordedQueries = <String>[];
      final client = MockClient((request) async {
        final data = request.bodyFields['data'] ?? '';
        recordedQueries.add(data);
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'elements': [
                {
                  'type': 'relation',
                  'id': 9101,
                  'tags': {
                    'name': 'Frohnhausen',
                    'boundary': 'administrative',
                    'admin_level': '10',
                  },
                  'members': [
                    {
                      'role': 'outer',
                      'geometry': [
                        {'lat': 51.43, 'lon': 6.97},
                        {'lat': 51.43, 'lon': 7.01},
                        {'lat': 51.46, 'lon': 7.01},
                        {'lat': 51.46, 'lon': 6.97},
                        {'lat': 51.43, 'lon': 6.97},
                      ],
                    },
                  ],
                },
                {
                  'type': 'relation',
                  'id': 9102,
                  'tags': {
                    'name': 'Broich',
                    'boundary': 'administrative',
                    'admin_level': '10',
                  },
                  'members': [
                    {
                      'role': 'outer',
                      'geometry': [
                        {'lat': 51.41, 'lon': 6.84},
                        {'lat': 51.41, 'lon': 6.88},
                        {'lat': 51.44, 'lon': 6.88},
                        {'lat': 51.44, 'lon': 6.84},
                        {'lat': 51.41, 'lon': 6.84},
                      ],
                    },
                  ],
                },
                {
                  'type': 'relation',
                  'id': 9103,
                  'tags': {
                    'name': 'Neudorf',
                    'boundary': 'administrative',
                    'admin_level': '10',
                  },
                  'members': [
                    {
                      'role': 'outer',
                      'geometry': [
                        {'lat': 51.41, 'lon': 6.72},
                        {'lat': 51.41, 'lon': 6.77},
                        {'lat': 51.44, 'lon': 6.77},
                        {'lat': 51.44, 'lon': 6.72},
                        {'lat': 51.41, 'lon': 6.72},
                      ],
                    },
                  ],
                },
              ],
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final controller = GameController(
        locationService: _FakeLocationService(),
        regionSearchService: RegionSearchService(client: client),
      );
      await controller.initialize();

      const duisburg = RegionPlace(
        id: 'rel_duisburg',
        name: 'Duisburg',
        displayName: 'Duisburg, Nordrhein-Westfalen, Deutschland',
        placeType: 'city',
        center: GeoPoint(51.43, 6.75),
        boundaryPolygon: [
          GeoPoint(51.38, 6.65),
          GeoPoint(51.38, 6.80),
          GeoPoint(51.48, 6.80),
          GeoPoint(51.48, 6.65),
        ],
        hasExactPolygon: true,
      );
      const mulheim = RegionPlace(
        id: 'rel_mulheim',
        name: 'Mülheim an der Ruhr',
        displayName: 'Mülheim an der Ruhr, Nordrhein-Westfalen, Deutschland',
        placeType: 'city',
        center: GeoPoint(51.43, 6.88),
        boundaryPolygon: [
          GeoPoint(51.38, 6.81),
          GeoPoint(51.38, 6.94),
          GeoPoint(51.48, 6.94),
          GeoPoint(51.48, 6.81),
        ],
        hasExactPolygon: true,
      );
      const essen = RegionPlace(
        id: 'rel_essen',
        name: 'Essen',
        displayName: 'Essen, Nordrhein-Westfalen, Deutschland',
        placeType: 'city',
        center: GeoPoint(51.45, 7.04),
        boundaryPolygon: [
          GeoPoint(51.38, 6.95),
          GeoPoint(51.38, 7.15),
          GeoPoint(51.50, 7.15),
          GeoPoint(51.50, 6.95),
        ],
        hasExactPolygon: true,
      );

      // Single city: City Matching stays hidden/unavailable
      await controller.applyRegionPlace(duisburg);
      expect(controller.activeGame.isSingleCityRegion, isTrue);
      expect(controller.activeGame.supportsCityMatchingQuestion, isFalse);
      expect(controller.activeGame.hasCityMatchingData, isFalse);

      // Add Mülheim and Essen -> all 3 cities appear on map and City Matching is ready immediately
      await controller.applyRegionPlace(mulheim);
      await controller.applyRegionPlace(essen);
      expect(controller.activeGame.isSingleCityRegion, isFalse);
      expect(controller.activeGame.supportsCityMatchingQuestion, isTrue);
      expect(controller.activeGame.hasCityMatchingData, isTrue);

      final effectiveCities = controller.activeGame.effectiveCityRegions;
      expect(
        effectiveCities.map((c) => c.name).toSet(),
        {'Duisburg', 'Mülheim an der Ruhr', 'Essen'},
      );
      expect(controller.activeGame.effectiveRegionPolygons.length, 3);
      expect(buildMultiCityBorderPolylines(effectiveCities).length, 3);
      expect(buildMultiCityFillPolygons(effectiveCities).length, 3);

      const duisburgPt = GeoPoint(51.425, 6.74);
      const mulheimPt = GeoPoint(51.425, 6.86);
      const essenPt = GeoPoint(51.445, 6.99);
      expect(
        MapGeometryEngine.isPointInValidRegion(duisburgPt, controller.analysis),
        isTrue,
      );
      expect(
        MapGeometryEngine.isPointInValidRegion(mulheimPt, controller.analysis),
        isTrue,
      );
      expect(
        MapGeometryEngine.isPointInValidRegion(essenPt, controller.analysis),
        isTrue,
      );

      final dColor = cityColorForPoint(duisburgPt, effectiveCities);
      final mColor = cityColorForPoint(mulheimPt, effectiveCities);
      final eColor = cityColorForPoint(essenPt, effectiveCities);
      expect(dColor, isNotNull);
      expect(mColor, isNotNull);
      expect(eColor, isNotNull);
      expect(dColor, isNot(equals(mColor)));
      expect(mColor, isNot(equals(eColor)));

      // Fetching districts queries ONLY districts (no admin_level=6/8 city query)
      // and clusters wide multi-city bboxes (> 0.45 deg lng span)
      await controller.fetchDistrictsInRegion();
      expect(recordedQueries, isNotEmpty);
      for (final q in recordedQueries) {
        expect(q, contains('"admin_level"="10"'));
        expect(q, isNot(contains('"admin_level"="6"')));
        expect(q, isNot(contains('"admin_level"="8"')));
      }
      expect(
        controller.activeGame.districts.map((d) => d.name).toSet(),
        {'Broich', 'Frohnhausen', 'Neudorf'},
      );

      final essenInfo = controller.localLocationInfo(essenPt);
      expect(essenInfo.city, 'Essen');
      expect(essenInfo.district, 'Frohnhausen');
      expect(essenInfo.placeLabel, 'Essen-Frohnhausen');

      final mulheimInfo = controller.localLocationInfo(mulheimPt);
      expect(mulheimInfo.city, 'Mülheim an der Ruhr');
      expect(mulheimInfo.district, 'Broich');
      expect(mulheimInfo.placeLabel, 'Mülheim an der Ruhr-Broich');

      // Each city is cached individually, so re-selecting all 3 reloads offline with 0 network calls
      expect(
        controller.cachedRegions.map((c) => c.name).toSet(),
        {'Duisburg', 'Mülheim an der Ruhr', 'Essen'},
      );
      final callsBeforeReload = recordedQueries.length;
      await controller.clearGameArea();
      await controller.applyRegionPlace(duisburg);
      await controller.applyRegionPlace(mulheim);
      await controller.applyRegionPlace(essen);
      final loadRes = await controller.loadSelectedRegionData(
        includeDistricts: true,
      );
      expect(recordedQueries.length, callsBeforeReload);
      expect(loadRes.districtsFetched, 3);
      expect(controller.activeGame.effectiveRegionPolygons.length, 3);
      expect(
        MapGeometryEngine.isPointInValidRegion(duisburgPt, controller.analysis),
        isTrue,
      );
      expect(
        MapGeometryEngine.isPointInValidRegion(mulheimPt, controller.analysis),
        isTrue,
      );
      expect(
        MapGeometryEngine.isPointInValidRegion(essenPt, controller.analysis),
        isTrue,
      );

      controller.dispose();
    });

    test(
        'CachedRegionData persists grouped region data, supports item/region edits & deletes, restores edits, and clears all caches',
        () async {
      SharedPreferences.setMockInitialValues({});
      final apiCache = ApiCache();
      await apiCache.put('k1', Uint8List.fromList([1, 2, 3]));
      expect(await apiCache.get('k1'), isNotNull);

      final controller = GameController(
        locationService: _FakeLocationService(),
        apiCache: apiCache,
      );
      await controller.initialize();

      const essen = RegionPlace(
        id: 'rel_essen',
        name: 'Essen',
        displayName: 'Essen',
        placeType: 'city',
        center: GeoPoint(51.45, 7.01),
        boundaryPolygon: [
          GeoPoint(51.40, 6.95),
          GeoPoint(51.40, 7.08),
          GeoPoint(51.50, 7.08),
          GeoPoint(51.50, 6.95),
        ],
        hasExactPolygon: true,
      );
      const bochum = RegionPlace(
        id: 'rel_bochum',
        name: 'Bochum',
        displayName: 'Bochum',
        placeType: 'city',
        center: GeoPoint(51.48, 7.21),
        boundaryPolygon: [
          GeoPoint(51.44, 7.15),
          GeoPoint(51.44, 7.28),
          GeoPoint(51.52, 7.28),
          GeoPoint(51.52, 7.15),
        ],
        hasExactPolygon: true,
      );

      await controller.applyRegionPlace(essen);
      await controller.setStationsAndDistrictsForTest(
        stations: const [
          TrainStation(
            id: 'st_ehbf',
            name: 'Essen Hbf',
            location: GeoPoint(51.451, 7.014),
            source: StationSource.api,
          ),
          TrainStation(
            id: 'st_efrohn',
            name: 'Essen-Frohnhausen',
            location: GeoPoint(51.445, 6.985),
            source: StationSource.api,
          ),
          TrainStation(
            id: 'st_u11',
            name: 'Essen U-Bahn',
            location: GeoPoint(51.455, 7.012),
            source: StationSource.api,
            isSubwayOrLightRail: true,
          ),
        ],
        districts: const [
          DistrictBoundary(
            id: 'd_frohn',
            name: 'Frohnhausen',
            points: [
              GeoPoint(51.44, 6.97),
              GeoPoint(51.44, 7.00),
              GeoPoint(51.46, 7.00),
            ],
          ),
        ],
      );

      // Start a fresh draft with Bochum -> Essen remains cached separately
      await controller.applyRegionPlace(bochum, replaceExisting: true);
      await controller.setStationsAndDistrictsForTest(
        stations: const [
          TrainStation(
            id: 'st_bhbf',
            name: 'Bochum Hbf',
            location: GeoPoint(51.478, 7.223),
            source: StationSource.api,
          ),
        ],
      );

      expect(controller.cachedRegions.length, 2);
      expect(
        controller.cachedRegions.map((c) => c.name).toSet(),
        {'Essen', 'Bochum'},
      );

      // Rename & delete items inside Essen's cached entry
      await controller.renameCachedRegion('rel_essen', 'Stadt Essen');
      await controller.renameCachedStation(
        'rel_essen',
        'st_ehbf',
        'Essen Hauptbahnhof',
      );
      await controller.deleteCachedStation('rel_essen', 'st_efrohn');
      await controller.renameCachedDistrict('rel_essen', 'd_frohn', 'West');

      controller.dispose();

      // Reload verifies persistence of cachedRegions.
      // Selecting Essen does NOT auto-load cached data (so unwanted items like
      // Light Rail stay out until explicitly selected and loaded).
      var networkCalls = 0;
      final noNetworkClient = MockClient((req) async {
        networkCalls++;
        return http.Response('{}', 500);
      });
      final reloaded = GameController(
        locationService: _FakeLocationService(),
        stationService: TrainStationService(client: noNetworkClient),
        regionSearchService: RegionSearchService(client: noNetworkClient),
        apiCache: apiCache,
      );
      await reloaded.initialize();
      final essenCached =
          reloaded.cachedRegions.firstWhere((c) => c.id == 'rel_essen');
      expect(essenCached.name, 'Stadt Essen');
      expect(
        essenCached.stations.map((s) => s.name).toSet(),
        {'Essen Hauptbahnhof', 'Essen U-Bahn'},
      );
      expect(essenCached.districts.map((d) => d.name), ['West']);

      await reloaded.applyRegionPlace(essen, replaceExisting: true);
      expect(reloaded.activeGame.apiStations, isEmpty);
      expect(reloaded.activeGame.districts, isEmpty);

      // Loading ONLY Train Stations + Districts (Light Rail unchecked) restores
      // edited cached data with 0 network calls and leaves Light Rail unloaded!
      final loadRes = await reloaded.loadSelectedRegionData(
        includeStations: true,
        includeSubwayAndLightRail: false,
        includeDistricts: true,
      );
      expect(networkCalls, 0);
      expect(loadRes.stationsFetched, 1);
      expect(loadRes.subwayLightRailFetched, isNull);
      expect(loadRes.districtsFetched, 1);
      expect(
        reloaded.activeGame.apiStations.map((s) => s.name),
        ['Essen Hauptbahnhof'],
      );
      expect(reloaded.activeGame.districts.map((d) => d.name), ['West']);
      // Cached Light Rail remains preserved in the region cache for future games!
      final stillCached =
          reloaded.cachedRegions.firstWhere((c) => c.id == 'rel_essen');
      expect(
        stillCached.stations.any((s) => s.isSubwayOrLightRail),
        isTrue,
      );

      await reloaded.deleteCachedRegion('rel_bochum');
      expect(reloaded.cachedRegions.map((c) => c.id), ['rel_essen']);

      await reloaded.clearAllCachedData();
      expect(reloaded.cachedRegions, isEmpty);
      expect(reloaded.activeGame.apiStations, isEmpty);
      expect(await apiCache.get('k1'), isNull);
      reloaded.dispose();
    });

    test(
        'adjacent, corner-touching, near-border, enclave, and hub cities never share the same color',
        () {
      // 8x3 grid (24 cities > 8-color palette): cell (r, c) and (r+1, c) are
      // exactly 8 indices apart, which previously always collided with index % 8.
      const rows = 3;
      const cols = 8;
      const cellLat = 0.04;
      const cellLng = 0.06;
      const baseLat = 51.38;
      const baseLng = 6.70;
      final gridCities = <SelectedRegion>[];
      for (var r = 0; r < rows; r++) {
        for (var c = 0; c < cols; c++) {
          final lat0 = baseLat + r * cellLat;
          final lng0 = baseLng + c * cellLng;
          gridCities.add(
            SelectedRegion(
              id: 'grid_${r}_$c',
              name: 'City_${r}_$c',
              placeType: 'city',
              points: [
                GeoPoint(lat0, lng0),
                GeoPoint(lat0, lng0 + cellLng),
                GeoPoint(lat0 + cellLat, lng0 + cellLng),
                GeoPoint(lat0 + cellLat, lng0),
              ],
            ),
          );
        }
      }

      final gridColors = cityColorsForRegions(gridCities);
      expect(gridColors.length, gridCities.length);

      // Verify no orthogonal or corner-touching neighbors share a color.
      for (var r = 0; r < rows; r++) {
        for (var c = 0; c < cols; c++) {
          final idx = r * cols + c;
          for (var dr = -1; dr <= 1; dr++) {
            for (var dc = -1; dc <= 1; dc++) {
              if (dr == 0 && dc == 0) continue;
              final nr = r + dr;
              final nc = c + dc;
              if (nr < 0 || nr >= rows || nc < 0 || nc >= cols) continue;
              final nIdx = nr * cols + nc;
              expect(
                gridColors[idx],
                isNot(equals(gridColors[nIdx])),
                reason: 'Grid cells ($r,$c) and ($nr,$nc) touch and must differ',
              );
            }
          }
        }
      }

      // Overlays and point lookup all stay consistent with cityColorsForRegions.
      final fills = buildMultiCityFillPolygons(gridCities, alpha: 0.1);
      final borders = buildMultiCityBorderPolylines(gridCities);
      expect(fills.length, gridCities.length);
      expect(borders.length, gridCities.length);
      for (var i = 0; i < gridCities.length; i++) {
        final r = i ~/ cols;
        final c = i % cols;
        final pt = GeoPoint(
          baseLat + (r + 0.5) * cellLat,
          baseLng + (c + 0.5) * cellLng,
        );
        expect(cityColorForPoint(pt, gridCities), equals(gridColors[i]));
        expect(borders[i].color, equals(gridColors[i].withValues(alpha: 0.92)));
        expect(fills[i].color, equals(gridColors[i].withValues(alpha: 0.1)));
      }

      // Simplified-border small gap (~300m) + enclave city placed 8 indices apart.
      final specialCities = <SelectedRegion>[
        // Index 0: large outer city
        const SelectedRegion(
          id: 'outer',
          name: 'Outer',
          placeType: 'city',
          points: [
            GeoPoint(51.40, 7.00),
            GeoPoint(51.40, 7.20),
            GeoPoint(51.55, 7.20),
            GeoPoint(51.55, 7.00),
          ],
        ),
        // Index 1: city across a ~300m river/simplification gap (~0.004 deg lng)
        const SelectedRegion(
          id: 'near_gap',
          name: 'NearGap',
          placeType: 'city',
          points: [
            GeoPoint(51.40, 7.204),
            GeoPoint(51.40, 7.30),
            GeoPoint(51.55, 7.30),
            GeoPoint(51.55, 7.204),
          ],
        ),
        // Indices 2..7: distant filler cities so enclave lands at index 8 (0 % 8)
        for (var k = 0; k < 6; k++)
          SelectedRegion(
            id: 'far_$k',
            name: 'Far$k',
            placeType: 'city',
            points: [
              GeoPoint(52.0 + k * 0.2, 8.0),
              GeoPoint(52.0 + k * 0.2, 8.05),
              GeoPoint(52.05 + k * 0.2, 8.05),
              GeoPoint(52.05 + k * 0.2, 8.0),
            ],
          ),
        // Index 8: enclave city strictly inside Outer
        const SelectedRegion(
          id: 'enclave',
          name: 'Enclave',
          placeType: 'city',
          points: [
            GeoPoint(51.45, 7.07),
            GeoPoint(51.45, 7.12),
            GeoPoint(51.50, 7.12),
            GeoPoint(51.50, 7.07),
          ],
        ),
        // Index 9: another near-gap city next to NearGap (~300m gap, index 1 vs 9)
        const SelectedRegion(
          id: 'near_gap_2',
          name: 'NearGap2',
          placeType: 'city',
          points: [
            GeoPoint(51.40, 7.304),
            GeoPoint(51.40, 7.40),
            GeoPoint(51.55, 7.40),
            GeoPoint(51.55, 7.304),
          ],
        ),
      ];
      final specialColors = cityColorsForRegions(specialCities);
      expect(specialColors[0], isNot(equals(specialColors[1])));
      expect(specialColors[0], isNot(equals(specialColors[8])));
      expect(specialColors[1], isNot(equals(specialColors[9])));

      // High-degree hub city (10 outer wedge cities around 1 central hub = 11 cities).
      const hubCenter = GeoPoint(51.50, 7.10);
      const innerR = 0.04;
      const outerR = 0.09;
      const wedges = 10;
      final hubRing = <GeoPoint>[];
      final wheelCities = <SelectedRegion>[];
      for (var w = 0; w < wedges; w++) {
        final a0 = 2 * math.pi * w / wedges;
        final a1 = 2 * math.pi * (w + 1) / wedges;
        hubRing.add(
          GeoPoint(
            hubCenter.latitude + innerR * math.sin(a0),
            hubCenter.longitude + innerR * math.cos(a0),
          ),
        );
        wheelCities.add(
          SelectedRegion(
            id: 'wedge_$w',
            name: 'Wedge$w',
            placeType: 'city',
            points: [
              GeoPoint(
                hubCenter.latitude + innerR * math.sin(a0),
                hubCenter.longitude + innerR * math.cos(a0),
              ),
              GeoPoint(
                hubCenter.latitude + outerR * math.sin(a0),
                hubCenter.longitude + outerR * math.cos(a0),
              ),
              GeoPoint(
                hubCenter.latitude + outerR * math.sin(a1),
                hubCenter.longitude + outerR * math.cos(a1),
              ),
              GeoPoint(
                hubCenter.latitude + innerR * math.sin(a1),
                hubCenter.longitude + innerR * math.cos(a1),
              ),
            ],
          ),
        );
      }
      // Put hub last so index-order greedy wouldn't have colored it first.
      wheelCities.add(
        SelectedRegion(
          id: 'hub',
          name: 'Hub',
          placeType: 'city',
          points: hubRing,
        ),
      );
      final wheelColors = cityColorsForRegions(wheelCities);
      final hubColor = wheelColors.last;
      for (var w = 0; w < wedges; w++) {
        expect(wheelColors[w], isNot(equals(hubColor)));
        expect(wheelColors[w], isNot(equals(wheelColors[(w + 1) % wedges])));
      }
    });

  });
}
