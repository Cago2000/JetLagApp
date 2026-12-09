import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jetlag_app/models/geo_models.dart';
import 'package:jetlag_app/models/question_models.dart';
import 'package:jetlag_app/models/station_models.dart';
import 'package:jetlag_app/services/landmark_search_service.dart';
import 'package:jetlag_app/services/location_service.dart';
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
          isFalse);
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
  });
}
