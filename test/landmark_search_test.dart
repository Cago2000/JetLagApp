import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jetlag_app/models/geo_models.dart';
import 'package:jetlag_app/models/question_models.dart';
import 'package:jetlag_app/models/station_models.dart';
import 'package:jetlag_app/services/api_cache.dart';
import 'package:jetlag_app/services/elevation_service.dart';
import 'package:jetlag_app/services/landmark_search_service.dart';
import 'package:jetlag_app/services/location_service.dart';
import 'package:jetlag_app/services/region_search_service.dart';
import 'package:jetlag_app/services/train_station_service.dart';
import 'package:jetlag_app/state/game_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeLocationService extends LocationService {
  @override
  Future<LocationResult> getCurrentLocation() async =>
      const LocationResult.success(GeoPoint(47.3769, 8.5417));
}

void main() {
  const seeker = GeoPoint(47.3769, 8.5417);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('LandmarkSearchService', () {
    test('supportsApiLookup matches discrete POI categories', () {
      expect(LandmarkSearchService.supportsApiLookup(MeasuringCategory.hospital),
          isTrue);
      expect(LandmarkSearchService.supportsApiLookup(MeasuringCategory.museum),
          isTrue);
      expect(LandmarkSearchService.supportsApiLookup(MeasuringCategory.library),
          isTrue);
      expect(
          LandmarkSearchService.supportsApiLookup(
            MeasuringCategory.commercialAirport,
          ),
          isTrue);
      expect(LandmarkSearchService.supportsApiLookup(MeasuringCategory.border),
          isFalse);
      expect(
          LandmarkSearchService.supportsApiLookup(
            MeasuringCategory.coastlineOrWater,
          ),
          isTrue);
    });

    test('fetches hospitals via Nominatim bounded viewbox and sorts by distance',
        () async {
      final client = MockClient((request) async {
        expect(request.url.host, 'nominatim.openstreetmap.org');
        expect(request.url.queryParameters['q'], '[amenity=hospital]');
        expect(request.url.queryParameters['bounded'], '1');
        return http.Response.bytes(
          utf8.encode(
            jsonEncode([
              {
                'name': 'Stadtspital Triemli',
                'lat': '47.3664',
                'lon': '8.4973',
              },
              {
                'name': 'Universitätsspital Zürich',
                'lat': '47.3777',
                'lon': '8.5514',
              },
            ]),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final service = LandmarkSearchService(client: client);
      final res = await service.fetchLandmarks(
        category: MeasuringCategory.hospital,
        seekerPosition: seeker,
      );

      expect(res.isSuccess, isTrue);
      expect(res.landmarks.length, 2);
      // University Hospital (~0.7 km) should be sorted before Triemli (~3.5 km)
      expect(res.landmarks.first.name, 'Universitätsspital Zürich');
      expect(res.landmarks.last.name, 'Stadtspital Triemli');
    });

    test('falls back to Overpass node query when Nominatim fails', () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        if (request.url.host == 'nominatim.openstreetmap.org') {
          return http.Response('Too Many Requests', 429);
        }
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'elements': [
                {
                  'type': 'node',
                  'id': 1,
                  'lat': 47.378,
                  'lon': 8.551,
                  'tags': {'name': 'Spital Fallback', 'amenity': 'hospital'},
                },
              ],
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final service = LandmarkSearchService(client: client);
      final res = await service.fetchLandmarks(
        category: MeasuringCategory.hospital,
        seekerPosition: seeker,
      );

      expect(calls, 2);
      expect(res.isSuccess, isTrue);
      expect(res.landmarks.single.name, 'Spital Fallback');
    });

    test('GameController loads measuring landmarks and uses loaded stations',
        () async {
      final client = MockClient((request) async {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode([
              {
                'name': 'City Hospital A',
                'lat': '47.3800',
                'lon': '8.5500',
              },
              {
                'name': 'City Hospital B',
                'lat': '47.3900',
                'lon': '8.5600',
              },
            ]),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final controller = GameController(
        locationService: _FakeLocationService(),
        landmarkService: LandmarkSearchService(client: client),
      );
      await controller.initialize();

      final fetchRes = await controller.fetchMeasuringLandmarks(
        category: MeasuringCategory.hospital,
        seekerPosition: seeker,
      );
      expect(fetchRes.isSuccess, isTrue);
      expect(controller.draftMeasuringLandmarks.length, 2);
      expect(
        controller.draftMeasuringLandmarkNames,
        ['City Hospital A', 'City Hospital B'],
      );

      await controller.importCustomStationsFromText(
        'Station Alpha, 47.3779, 8.5402',
      );
      await controller.setStationSourceMode(StationSourceMode.custom);
      controller.useLoadedStationsAsMeasuringLandmarks();
      expect(controller.draftMeasuringLandmarks.length, 1);
      expect(controller.draftMeasuringLandmarkNames, ['Station Alpha']);

      controller.dispose();
    });

    test('excludes landmarks outside the selected region polygon', () async {
      final regionPolygon = [
        const GeoPoint(47.36, 8.52),
        const GeoPoint(47.36, 8.56),
        const GeoPoint(47.39, 8.56),
        const GeoPoint(47.39, 8.52),
      ];

      final client = MockClient((request) async {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode([
              {
                'name': 'Inside Hospital',
                'lat': '47.3777',
                'lon': '8.5514',
              },
              {
                'name': 'Outside Hospital',
                'lat': '47.3664',
                'lon': '8.4973',
              },
            ]),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final service = LandmarkSearchService(client: client);
      final res = await service.fetchLandmarks(
        category: MeasuringCategory.hospital,
        regionPolygons: [regionPolygon],
      );

      expect(res.isSuccess, isTrue);
      expect(res.landmarks.map((l) => l.name), ['Inside Hospital']);
    });

    test('preloadLandmarkCategories caches per-category landmarks and persists',
        () async {
      final client = MockClient((request) async {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode([
              {
                'name': 'Region Hospital',
                'lat': '47.3777',
                'lon': '8.5514',
              },
            ]),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final controller = GameController(
        locationService: _FakeLocationService(),
        landmarkService: LandmarkSearchService(client: client),
      );
      await controller.initialize();
      await controller.setPresetCircleGameArea(seeker, 10000);

      final res = await controller.preloadLandmarkCategories([
        MeasuringCategory.hospital,
      ]);
      expect(res[MeasuringCategory.hospital]?.isSuccess, isTrue);
      expect(
        controller.activeGame.landmarksForCategory(MeasuringCategory.hospital).length,
        1,
      );

      // Verify persistence across reload
      final reloaded = GameController(locationService: _FakeLocationService());
      await reloaded.initialize();
      expect(
        reloaded.activeGame.landmarksForCategory(MeasuringCategory.hospital).single.name,
        'Region Hospital',
      );
      expect(
        reloaded.applyCachedLandmarksToMeasuringDraft(MeasuringCategory.hospital),
        isTrue,
      );
      expect(reloaded.draftMeasuringLandmarkNames, ['Region Hospital']);

      controller.dispose();
      reloaded.dispose();
    });

    test(
        'fetchWaterFeatures parses rivers, lakes, and coastlines while filtering tiny ponds, and preloads via GameController',
        () async {
      final client = MockClient((request) async {
        expect(request.url.path, contains('interpreter'));
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'elements': [
                // Named major river (open polyline ~1.5 km)
                {
                  'type': 'way',
                  'id': 101,
                  'tags': {'name': 'Limmat', 'waterway': 'river'},
                  'geometry': [
                    {'lat': 47.3700, 'lon': 8.5420},
                    {'lat': 47.3770, 'lon': 8.5415},
                    {'lat': 47.3840, 'lon': 8.5360},
                  ],
                },
                // Large lake (closed way ~500 m span)
                {
                  'type': 'way',
                  'id': 102,
                  'tags': {
                    'name': 'Zürichsee',
                    'natural': 'water',
                    'water': 'lake',
                  },
                  'geometry': [
                    {'lat': 47.3620, 'lon': 8.5400},
                    {'lat': 47.3620, 'lon': 8.5480},
                    {'lat': 47.3670, 'lon': 8.5480},
                    {'lat': 47.3670, 'lon': 8.5400},
                    {'lat': 47.3620, 'lon': 8.5400},
                  ],
                },
                // Tiny garden pond (~10 m span) -> should be filtered out
                {
                  'type': 'way',
                  'id': 103,
                  'tags': {'natural': 'water', 'name': 'Mini Pond'},
                  'geometry': [
                    {'lat': 47.3750, 'lon': 8.5450},
                    {'lat': 47.37505, 'lon': 8.5450},
                    {'lat': 47.37505, 'lon': 8.54508},
                    {'lat': 47.3750, 'lon': 8.54508},
                    {'lat': 47.3750, 'lon': 8.5450},
                  ],
                },
                // Coastline (unnamed -> labeled "Coastline")
                {
                  'type': 'way',
                  'id': 104,
                  'tags': {'natural': 'coastline'},
                  'geometry': [
                    {'lat': 47.3600, 'lon': 8.5200},
                    {'lat': 47.3600, 'lon': 8.5300},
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
        landmarkService: LandmarkSearchService(client: client),
      );
      await controller.initialize();
      await controller.setPresetCircleGameArea(seeker, 10000);

      final res = await controller.preloadLandmarkCategories([
        MeasuringCategory.coastlineOrWater,
      ]);
      expect(res[MeasuringCategory.coastlineOrWater]?.isSuccess, isTrue);
      expect(controller.activeGame.waterFeatures.length, 3);
      final names =
          controller.activeGame.waterFeatures.map((w) => w.name).toSet();
      expect(names, containsAll(['Limmat', 'Zürichsee', 'Coastline']));
      expect(names, isNot(contains('Mini Pond')));

      // Verify persistence across reload
      final reloaded = GameController(locationService: _FakeLocationService());
      await reloaded.initialize();
      expect(reloaded.activeGame.waterFeatures.length, 3);
      expect(reloaded.activeGame.allWaterPolylines.length, 3);

      controller.dispose();
      reloaded.dispose();
    });

    test(
        'ElevationService decodes AWS Terrarium PNG tiles at ~10m zoom, smooths grid, and persists via base64',
        () async {
      // Verify zoom selection for Essen (~19 km x 20 km at lat 51.45) picks z=13 (~11.9m/px)
      final essenZoom = ElevationService.chooseTerrariumZoom(
        minLat: 51.35,
        maxLat: 51.54,
        minLng: 6.88,
        maxLng: 7.14,
      );
      expect(essenZoom, 13);

      // Verify Terrarium RGB formula: 400.0 m -> 400 + 32768 = 33168 -> R=129, G=144, B=0
      expect(ElevationService.terrariumRgbToMeters(129, 144, 0), closeTo(400.0, 0.01));

      var tileRequests = 0;
      final client = MockClient((request) async {
        expect(request.url.host, 's3.amazonaws.com');
        expect(request.url.path, contains('/terrarium/'));
        tileRequests++;
        return http.Response.bytes(Uint8List.fromList([1, 2, 3, 4]), 200);
      });

      // Mock RGBA decoder: encodes 300m at north (py=0) to 500m at south (py=255)
      Future<({Uint8List rgba, int width, int height})?> mockDecoder(
        Uint8List bytes,
      ) async {
        const w = 16;
        const h = 16;
        final rgba = Uint8List(w * h * 4);
        for (var py = 0; py < h; py++) {
          final meters = 300.0 + (200.0 * py / (h - 1));
          final raw = meters + 32768.0;
          final r = raw.floor() ~/ 256;
          final g = raw.floor() % 256;
          final b = ((raw - raw.floor()) * 256.0).round().clamp(0, 255);
          for (var px = 0; px < w; px++) {
            final off = (py * w + px) * 4;
            rgba[off] = r;
            rgba[off + 1] = g;
            rgba[off + 2] = b;
            rgba[off + 3] = 255;
          }
        }
        return (rgba: rgba, width: w, height: h);
      }

      final controller = GameController(
        locationService: _FakeLocationService(),
        elevationService: ElevationService(
          client: client,
          tileDecoder: mockDecoder,
        ),
      );
      await controller.initialize();
      await controller.setPresetCircleGameArea(seeker, 1500);

      final res = await controller.preloadLandmarkCategories([
        MeasuringCategory.seaLevel,
      ]);
      expect(res[MeasuringCategory.seaLevel]?.isSuccess, isTrue);
      expect(tileRequests, greaterThanOrEqualTo(1));
      expect(controller.activeGame.hasElevationGrid, isTrue);
      final grid = controller.activeGame.elevationGrid!;
      expect(grid.rows, greaterThanOrEqualTo(100));
      expect(grid.cols, greaterThanOrEqualTo(100));

      // Verify compact base64 persistence across reload
      final reloaded = GameController(locationService: _FakeLocationService());
      await reloaded.initialize();
      expect(reloaded.activeGame.hasElevationGrid, isTrue);
      expect(
        reloaded.activeGame.elevationGrid!.elevationsMeters.length,
        grid.elevationsMeters.length,
      );

      controller.dispose();
      reloaded.dispose();
    });

    test(
        'ElevationService falls back to Open-Meteo batched 20x20 grid when Terrarium is disabled or unavailable',
        () async {
      var requestCount = 0;
      final client = MockClient((request) async {
        requestCount++;
        expect(request.url.host, 'api.open-meteo.com');
        final lats = request.url.queryParameters['latitude']!.split(',');
        expect(lats.length, lessThanOrEqualTo(ElevationService.maxBatchSize));
        final elevs = [
          for (final latStr in lats)
            400.0 + (double.parse(latStr) - 47.30) * 1000.0,
        ];
        return http.Response(
          jsonEncode({'elevation': elevs}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final controller = GameController(
        locationService: _FakeLocationService(),
        elevationService: ElevationService(
          client: client,
          useTerrariumTiles: false,
        ),
      );
      await controller.initialize();
      await controller.setPresetCircleGameArea(seeker, 5000);

      expect(
        LandmarkSearchService.supportsApiLookup(MeasuringCategory.seaLevel),
        isTrue,
      );
      final res = await controller.preloadLandmarkCategories([
        MeasuringCategory.seaLevel,
      ]);
      expect(res[MeasuringCategory.seaLevel]?.isSuccess, isTrue);
      expect(requestCount, 4); // 400 points / 100 per batch = 4 requests
      expect(controller.activeGame.hasElevationGrid, isTrue);
      expect(controller.activeGame.elevationGrid!.rows, 20);
      expect(controller.activeGame.elevationGrid!.cols, 20);
      expect(controller.activeGame.elevationGrid!.elevationsMeters.length, 400);

      controller.dispose();
    });

    test(
        'loadSelectedRegionData loads stations, districts, and landmarks sequentially with live status updates',
        () async {
      final stationClient = MockClient((req) async {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'elements': [
                {
                  'type': 'node',
                  'id': 1,
                  'lat': 47.3779,
                  'lon': 8.5402,
                  'tags': {'name': 'Zurich HB', 'railway': 'station'},
                },
              ],
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final districtClient = MockClient((req) async {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'elements': [
                {
                  'type': 'relation',
                  'id': 2,
                  'tags': {'name': 'Kreis 1', 'admin_level': '9'},
                  'members': [
                    {
                      'type': 'way',
                      'role': 'outer',
                      'geometry': [
                        {'lat': 47.370, 'lon': 8.535},
                        {'lat': 47.370, 'lon': 8.548},
                        {'lat': 47.382, 'lon': 8.548},
                        {'lat': 47.382, 'lon': 8.535},
                        {'lat': 47.370, 'lon': 8.535},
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
      final landmarkClient = MockClient((req) async {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode([
              {
                'name': 'City Hospital',
                'lat': '47.3777',
                'lon': '8.5514',
              },
            ]),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final controller = GameController(
        locationService: _FakeLocationService(),
        stationService: TrainStationService(client: stationClient),
        regionSearchService: RegionSearchService(client: districtClient),
        landmarkService: LandmarkSearchService(client: landmarkClient),
      );
      await controller.initialize();
      await controller.setPresetCircleGameArea(seeker, 5000);

      final seenAspects = <String>[];
      controller.addListener(() {
        final aspect = controller.regionDataCurrentAspect;
        if (aspect != null &&
            (seenAspects.isEmpty || seenAspects.last != aspect)) {
          seenAspects.add(aspect);
        }
      });

      final res = await controller.loadSelectedRegionData(
        includeStations: true,
        includeDistricts: true,
        landmarkCategories: const [MeasuringCategory.hospital],
      );

      expect(res.errors, isEmpty);
      expect(res.stationsFetched, 1);
      expect(res.districtsFetched, 1);
      expect(res.totalLandmarksLoaded, 1);
      expect(seenAspects, ['Train Stations', 'Districts', 'Hospital']);
      expect(controller.isLoadingRegionData, isFalse);
      expect(controller.activeGame.apiStations.single.name, 'Zurich HB');
      expect(controller.activeGame.districts.single.name, 'Kreis 1');
      expect(
        controller.activeGame
            .landmarksForCategory(MeasuringCategory.hospital)
            .single
            .name,
        'City Hospital',
      );

      controller.dispose();
    });

    test(
        'loadSelectedRegionData only retries failed or missing aspects on subsequent runs',
        () async {
      var stationAttempts = 0;
      var districtCalls = 0;
      var hospitalCalls = 0;

      final stationClient = MockClient((req) async {
        stationAttempts++;
        // Fail on first attempt (HTTP 504 on all mirrors), succeed on second run
        if (stationAttempts <= 3) {
          return http.Response('Gateway Timeout', 504);
        }
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'elements': [
                {
                  'type': 'node',
                  'id': 1,
                  'lat': 47.3779,
                  'lon': 8.5402,
                  'tags': {'name': 'Zurich HB', 'railway': 'station'},
                },
              ],
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final districtClient = MockClient((req) async {
        districtCalls++;
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'elements': [
                {
                  'type': 'relation',
                  'id': 2,
                  'tags': {'name': 'Kreis 1', 'admin_level': '9'},
                  'members': [
                    {
                      'type': 'way',
                      'role': 'outer',
                      'geometry': [
                        {'lat': 47.370, 'lon': 8.535},
                        {'lat': 47.370, 'lon': 8.548},
                        {'lat': 47.382, 'lon': 8.548},
                        {'lat': 47.382, 'lon': 8.535},
                        {'lat': 47.370, 'lon': 8.535},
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
      final landmarkClient = MockClient((req) async {
        hospitalCalls++;
        return http.Response.bytes(
          utf8.encode(
            jsonEncode([
              {
                'name': 'City Hospital',
                'lat': '47.3777',
                'lon': '8.5514',
              },
            ]),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final controller = GameController(
        locationService: _FakeLocationService(),
        stationService: TrainStationService(client: stationClient),
        regionSearchService: RegionSearchService(client: districtClient),
        landmarkService: LandmarkSearchService(client: landmarkClient),
      );
      await controller.initialize();
      await controller.setPresetCircleGameArea(seeker, 5000);

      // Run 1: Train Stations fails, Districts & Hospital succeed
      final run1 = await controller.loadSelectedRegionData(
        includeStations: true,
        includeDistricts: true,
        landmarkCategories: const [MeasuringCategory.hospital],
      );
      expect(run1.stationsFetched, isNull);
      expect(run1.errors, isNotEmpty);
      expect(run1.districtsFetched, 1);
      expect(run1.totalLandmarksLoaded, 1);
      expect(controller.isTrainStationsLoadedForRegion, isFalse);
      expect(controller.isDistrictsLoadedForRegion, isTrue);
      expect(
        controller.isLandmarkCategoryLoadedForRegion(MeasuringCategory.hospital),
        isTrue,
      );
      expect(districtCalls, 1);
      expect(hospitalCalls, 1);

      // Run 2: ONLY Train Stations is retried; Districts & Hospital are NOT re-fetched
      final run2Aspects = <String>[];
      controller.addListener(() {
        final a = controller.regionDataCurrentAspect;
        if (a != null && (run2Aspects.isEmpty || run2Aspects.last != a)) {
          run2Aspects.add(a);
        }
      });

      final run2 = await controller.loadSelectedRegionData(
        includeStations: true,
        includeDistricts: true,
        landmarkCategories: const [MeasuringCategory.hospital],
      );
      expect(run2.errors, isEmpty);
      expect(run2.stationsFetched, 1);
      expect(run2Aspects, ['Train Stations']);
      expect(districtCalls, 1); // unchanged!
      expect(hospitalCalls, 1); // unchanged!
      expect(controller.isTrainStationsLoadedForRegion, isTrue);

      controller.dispose();
    });

    test(
        'treats empty Nominatim response with Overpass 504 as no data available and skips duplicate API calls',
        () async {
      SharedPreferences.setMockInitialValues({});
      var nominatimCalls = 0;
      var overpassCalls = 0;

      final apiCache = ApiCache();
      final rawClient = MockClient((request) async {
        if (request.url.host == 'nominatim.openstreetmap.org') {
          nominatimCalls++;
          return http.Response.bytes(
            utf8.encode('[]'),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        overpassCalls++;
        return http.Response('Gateway Timeout', 504);
      });

      final cachedClient = CachingHttpClient(rawClient, cache: apiCache);
      final service = LandmarkSearchService(
        client: cachedClient,
        emptyResultCache: apiCache,
      );

      final controller = GameController(
        locationService: _FakeLocationService(),
        landmarkService: service,
      );
      await controller.initialize();
      await controller.setPresetCircleGameArea(
        const GeoPoint(51.4556, 7.0116),
        8000,
      );

      final run1 = await controller.loadSelectedRegionData(
        landmarkCategories: const [MeasuringCategory.aquarium],
      );
      expect(run1.errors, isEmpty);
      expect(
        controller.isLandmarkCategoryLoadedForRegion(MeasuringCategory.aquarium),
        isTrue,
      );
      expect(
        controller.activeGame.landmarksForCategory(MeasuringCategory.aquarium),
        isEmpty,
      );
      expect(nominatimCalls, 1);
      expect(overpassCalls, 3); // 3 Overpass fallback endpoints tried once

      // Subsequent load & Measuring API call skip completely inside GameController
      final run2 = await controller.loadSelectedRegionData(
        landmarkCategories: const [MeasuringCategory.aquarium],
      );
      expect(run2.errors, isEmpty);
      final measuringRes = await controller.fetchMeasuringLandmarks(
        category: MeasuringCategory.aquarium,
        seekerPosition: const GeoPoint(51.4556, 7.0116),
      );
      expect(measuringRes.isSuccess, isTrue);
      expect(measuringRes.landmarks, isEmpty);
      expect(nominatimCalls, 1);
      expect(overpassCalls, 3);

      // Even a fresh service call for the same bounding box hits cached empty result without 504 retry
      final freshRes = await service.fetchLandmarks(
        category: MeasuringCategory.aquarium,
        regionPolygons: controller.activeGame.effectiveRegionPolygons,
      );
      expect(freshRes.isSuccess, isTrue);
      expect(freshRes.landmarks, isEmpty);
      expect(nominatimCalls, 1);
      expect(overpassCalls, 3);

      controller.dispose();
    });
  });
}
