import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jetlag_app/geometry/map_geometry_engine.dart';
import 'package:jetlag_app/models/geo_models.dart';
import 'package:jetlag_app/models/station_models.dart';
import 'package:jetlag_app/services/location_service.dart';
import 'package:jetlag_app/services/region_search_service.dart';
import 'package:jetlag_app/state/game_controller.dart';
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
  });
}
