import 'dart:convert';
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

    test(
        'Larger region (Ruhrgebiet) loads constituent cities, enables City Matching, and formats pin info as [City]-[District]',
        () async {
      SharedPreferences.setMockInitialValues({});
      final client = MockClient((request) async {
        if (request.url.host.contains('nominatim') &&
            request.url.path.contains('/search')) {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode([
                {
                  'osm_type': 'relation',
                  'osm_id': 8888,
                  'name': 'Ruhrgebiet',
                  'display_name': 'Ruhrgebiet, Nordrhein-Westfalen, Deutschland',
                  'addresstype': 'region',
                  'lat': '51.45',
                  'lon': '7.10',
                  'geojson': {
                    'type': 'Polygon',
                    'coordinates': [
                      [
                        [6.90, 51.35],
                        [7.30, 51.35],
                        [7.30, 51.55],
                        [6.90, 51.55],
                        [6.90, 51.35],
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
                  'id': 62713,
                  'tags': {
                    'name': 'Essen',
                    'boundary': 'administrative',
                    'admin_level': '8',
                  },
                  'members': [
                    {
                      'role': 'outer',
                      'geometry': [
                        {'lat': 51.40, 'lon': 6.95},
                        {'lat': 51.40, 'lon': 7.08},
                        {'lat': 51.50, 'lon': 7.08},
                        {'lat': 51.50, 'lon': 6.95},
                        {'lat': 51.40, 'lon': 6.95},
                      ],
                    },
                  ],
                },
                {
                  'type': 'relation',
                  'id': 62644,
                  'tags': {
                    'name': 'Bochum',
                    'boundary': 'administrative',
                    'admin_level': '8',
                  },
                  'members': [
                    {
                      'role': 'outer',
                      'geometry': [
                        {'lat': 51.40, 'lon': 7.12},
                        {'lat': 51.40, 'lon': 7.26},
                        {'lat': 51.50, 'lon': 7.26},
                        {'lat': 51.50, 'lon': 7.12},
                        {'lat': 51.40, 'lon': 7.12},
                      ],
                    },
                  ],
                },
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

      final searchRes = await controller.searchRegions('Ruhrgebiet');
      expect(searchRes.isSuccess, isTrue);
      expect(searchRes.places.single.placeType, 'region');

      await controller.applyRegionPlace(searchRes.places.single);
      expect(controller.activeGame.selectedRegions.single.isCityPlace, isFalse);

      // Before loading Overpass cities, Ruhrgebiet must NOT appear as city in pin info
      const frohnhausenPt = GeoPoint(51.445, 6.99);
      expect(controller.localLocationInfo(frohnhausenPt).city, isNull);
      expect(controller.activeGame.hasCityMatchingData, isFalse);

      // Loading districts fetches both districts and constituent cities
      await controller.fetchDistrictsInRegion();
      expect(controller.activeGame.districts.map((d) => d.name), ['Frohnhausen']);
      expect(
        controller.activeGame.cities.map((c) => c.name).toSet(),
        {'Essen', 'Bochum'},
      );
      expect(controller.activeGame.hasCityMatchingData, isTrue);

      final info = controller.localLocationInfo(frohnhausenPt);
      expect(info.city, 'Essen');
      expect(info.district, 'Frohnhausen');
      expect(info.placeLabel, 'Essen-Frohnhausen');

      controller.dispose();
    });

    test(
        'Large region (Ruhrgebiet bbox > 0.45 deg) loads cities first then fetches districts for those cities per-city',
        () async {
      var callIndex = 0;
      final recordedQueries = <String>[];
      final client = MockClient((request) async {
        callIndex++;
        final data = request.bodyFields['data'] ?? '';
        recordedQueries.add(data);
        if (callIndex == 1) {
          // Stage 1: Constituent cities in Ruhrgebiet (Essen admin_level=6+place=city, Witten admin_level=8, outside neighbor)
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'elements': [
                  {
                    'type': 'relation',
                    'id': 62713,
                    'tags': {
                      'name': 'Essen',
                      'boundary': 'administrative',
                      'admin_level': '6',
                      'place': 'city',
                    },
                    'members': [
                      {
                        'role': 'outer',
                        'geometry': [
                          {'lat': 51.40, 'lon': 6.95},
                          {'lat': 51.40, 'lon': 7.08},
                          {'lat': 51.50, 'lon': 7.08},
                          {'lat': 51.50, 'lon': 6.95},
                          {'lat': 51.40, 'lon': 6.95},
                        ],
                      },
                    ],
                  },
                  {
                    'type': 'relation',
                    'id': 62599,
                    'tags': {
                      'name': 'Witten',
                      'boundary': 'administrative',
                      'admin_level': '8',
                    },
                    'members': [
                      {
                        'role': 'outer',
                        'geometry': [
                          {'lat': 51.40, 'lon': 7.18},
                          {'lat': 51.40, 'lon': 7.34},
                          {'lat': 51.48, 'lon': 7.34},
                          {'lat': 51.48, 'lon': 7.18},
                          {'lat': 51.40, 'lon': 7.18},
                        ],
                      },
                    ],
                  },
                  {
                    'type': 'relation',
                    'id': 62539,
                    'tags': {
                      'name': 'NeighborOutside',
                      'boundary': 'administrative',
                      'admin_level': '6',
                      'place': 'city',
                    },
                    'members': [
                      {
                        'role': 'outer',
                        'geometry': [
                          {'lat': 51.20, 'lon': 6.30},
                          {'lat': 51.20, 'lon': 6.35},
                          {'lat': 51.24, 'lon': 6.35},
                          {'lat': 51.24, 'lon': 6.30},
                          {'lat': 51.20, 'lon': 6.30},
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
        }
        // Stage 2: Districts inside the loaded city cluster(s)
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'elements': [
                {
                  'type': 'relation',
                  'id': 1001,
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
                        {'lat': 51.43, 'lon': 7.00},
                        {'lat': 51.46, 'lon': 7.00},
                        {'lat': 51.46, 'lon': 6.97},
                        {'lat': 51.43, 'lon': 6.97},
                      ],
                    },
                  ],
                },
                {
                  'type': 'relation',
                  'id': 1002,
                  'tags': {
                    'name': 'Mitte',
                    'boundary': 'administrative',
                    'admin_level': '10',
                  },
                  'members': [
                    {
                      'role': 'outer',
                      'geometry': [
                        {'lat': 51.44, 'lon': 7.01},
                        {'lat': 51.44, 'lon': 7.04},
                        {'lat': 51.47, 'lon': 7.04},
                        {'lat': 51.47, 'lon': 7.01},
                        {'lat': 51.44, 'lon': 7.01},
                      ],
                    },
                  ],
                },
                {
                  'type': 'relation',
                  'id': 1003,
                  'tags': {
                    'name': 'Stadtbezirk I (Essen L9)',
                    'boundary': 'administrative',
                    'admin_level': '9',
                  },
                  'members': [
                    {
                      'role': 'outer',
                      'geometry': [
                        {'lat': 51.44, 'lon': 7.00},
                        {'lat': 51.44, 'lon': 7.05},
                        {'lat': 51.47, 'lon': 7.05},
                        {'lat': 51.47, 'lon': 7.00},
                        {'lat': 51.44, 'lon': 7.00},
                      ],
                    },
                  ],
                },
                {
                  'type': 'relation',
                  'id': 2001,
                  'tags': {
                    'name': 'Mitte',
                    'boundary': 'administrative',
                    'admin_level': '9',
                  },
                  'members': [
                    {
                      'role': 'outer',
                      'geometry': [
                        {'lat': 51.43, 'lon': 7.22},
                        {'lat': 51.43, 'lon': 7.28},
                        {'lat': 51.46, 'lon': 7.28},
                        {'lat': 51.46, 'lon': 7.22},
                        {'lat': 51.43, 'lon': 7.22},
                      ],
                    },
                  ],
                },
                {
                  'type': 'relation',
                  'id': 2002,
                  'tags': {
                    'name': 'Heven',
                    'place': 'suburb',
                  },
                  'members': [
                    {
                      'role': 'outer',
                      'geometry': [
                        {'lat': 51.42, 'lon': 7.20},
                        {'lat': 51.42, 'lon': 7.25},
                        {'lat': 51.45, 'lon': 7.25},
                        {'lat': 51.45, 'lon': 7.20},
                        {'lat': 51.42, 'lon': 7.20},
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

      final service = RegionSearchService(client: client);
      final ruhrPoly = [
        const GeoPoint(51.30, 6.60),
        const GeoPoint(51.30, 7.60),
        const GeoPoint(51.70, 7.60),
        const GeoPoint(51.70, 6.60),
      ];
      final statuses = <String>[];
      final result = await service.fetchDistrictsAndCitiesInRegions(
        [ruhrPoly],
        onProgress: statuses.add,
      );

      expect(callIndex, greaterThanOrEqualTo(2));
      expect(recordedQueries.first, contains('"place"="city"'));
      expect(recordedQueries.first, isNot(contains('"admin_level"="10"')));
      expect(recordedQueries[1], contains('"admin_level"="10"'));
      expect(statuses, contains('Loading cities in region...'));

      expect(result.cities.map((c) => c.name).toSet(), {'Essen', 'Witten'});
      expect(
        result.districts.map((d) => d.name).toList(),
        ['Frohnhausen', 'Heven', 'Mitte', 'Mitte'],
      );

      // GameController.loadSelectedRegionData keeps button status on a single Districts step (x/y)
      SharedPreferences.setMockInitialValues({});
      callIndex = 0;
      final controller = GameController(
        locationService: _FakeLocationService(),
        regionSearchService: RegionSearchService(client: client),
      );
      await controller.initialize();
      await controller.setGameAreaPoints(ruhrPoly);
      final recordedStatuses = <String>[];
      controller.addListener(() {
        final s = controller.regionDataLoadStatus;
        if (s != null &&
            (recordedStatuses.isEmpty || recordedStatuses.last != s)) {
          recordedStatuses.add(s);
        }
      });
      await controller.loadSelectedRegionData(includeDistricts: true);
      expect(recordedStatuses, ['Loading Districts (1/1)...']);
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

      // Reload verifies persistence of cachedRegions & selecting Essen restores edited cache
      final reloaded = GameController(
        locationService: _FakeLocationService(),
        apiCache: apiCache,
      );
      await reloaded.initialize();
      final essenCached =
          reloaded.cachedRegions.firstWhere((c) => c.id == 'rel_essen');
      expect(essenCached.name, 'Stadt Essen');
      expect(essenCached.stations.map((s) => s.name), ['Essen Hauptbahnhof']);
      expect(essenCached.districts.map((d) => d.name), ['West']);

      await reloaded.applyRegionPlace(essen, replaceExisting: true);
      expect(
        reloaded.activeGame.apiStations.map((s) => s.name),
        ['Essen Hauptbahnhof'],
      );
      expect(reloaded.activeGame.districts.map((d) => d.name), ['West']);

      await reloaded.deleteCachedRegion('rel_bochum');
      expect(reloaded.cachedRegions.map((c) => c.id), ['rel_essen']);

      await reloaded.clearAllCachedData();
      expect(reloaded.cachedRegions, isEmpty);
      expect(reloaded.activeGame.apiStations, isEmpty);
      expect(await apiCache.get('k1'), isNull);
      reloaded.dispose();
    });
  });
}
