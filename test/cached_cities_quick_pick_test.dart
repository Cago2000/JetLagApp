import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jetlag_app/models/geo_models.dart';
import 'package:jetlag_app/models/station_models.dart';
import 'package:jetlag_app/services/api_cache.dart';
import 'package:jetlag_app/services/location_service.dart';
import 'package:jetlag_app/services/region_search_service.dart';
import 'package:jetlag_app/services/train_station_service.dart';
import 'package:jetlag_app/state/game_controller.dart';
import 'package:jetlag_app/widgets/region_picker_widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeLocationService extends LocationService {
  @override
  Future<LocationResult> getCurrentLocation() async =>
      const LocationResult.success(GeoPoint(51.45, 7.01));
}

void main() {
  testWidgets(
      'CityRegionSearchPanel lets users add and remove cached cities offline with zero network calls',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    var networkCalls = 0;
    final offlineClient = MockClient((_) async {
      networkCalls++;
      return http.Response('{}', 500);
    });
    final controller = GameController(
      locationService: _FakeLocationService(),
      regionSearchService: RegionSearchService(client: offlineClient),
      stationService: TrainStationService(client: offlineClient),
      apiCache: ApiCache(),
    );
    await controller.initialize();

    // Seed Essen & Duisburg in cache
    await controller.applyRegionPlace(
      const RegionPlace(
        id: 'rel_essen',
        name: 'Essen',
        displayName: 'Essen, North Rhine-Westphalia, Germany',
        placeType: 'city',
        country: 'Germany',
        state: 'North Rhine-Westphalia',
        center: GeoPoint(51.45, 7.01),
        boundaryPolygon: [
          GeoPoint(51.40, 6.95),
          GeoPoint(51.40, 7.08),
          GeoPoint(51.50, 7.08),
          GeoPoint(51.50, 6.95),
        ],
        hasExactPolygon: true,
      ),
    );
    await controller.setStationsAndDistrictsForTest(
      stations: const [
        TrainStation(
          id: 's_essen',
          name: 'Essen Hbf',
          location: GeoPoint(51.451, 7.014),
          source: StationSource.api,
        ),
      ],
    );
    await controller.applyRegionPlace(
      const RegionPlace(
        id: 'rel_duisburg',
        name: 'Duisburg',
        displayName: 'Duisburg, North Rhine-Westphalia, Germany',
        placeType: 'city',
        country: 'Germany',
        state: 'North Rhine-Westphalia',
        center: GeoPoint(51.43, 6.76),
        boundaryPolygon: [
          GeoPoint(51.38, 6.68),
          GeoPoint(51.38, 6.82),
          GeoPoint(51.48, 6.82),
          GeoPoint(51.48, 6.68),
        ],
        hasExactPolygon: true,
      ),
      replaceExisting: true,
    );
    await controller.setStationsAndDistrictsForTest(
      stations: const [
        TrainStation(
          id: 's_duisburg',
          name: 'Duisburg Hbf',
          location: GeoPoint(51.43, 6.775),
          source: StationSource.api,
        ),
      ],
    );

    // Clear active setup to simulate starting a new game completely offline
    await controller.clearGameArea();
    expect(controller.activeGame.selectedRegions, isEmpty);
    expect(controller.areSelectedCitiesCachedOffline, isFalse);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: CityRegionSearchPanel(controller: controller),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Cached Offline (2)'), findsOneWidget);
    expect(find.byKey(const Key('cached_quick_pick_rel_essen')), findsOneWidget);
    expect(
      find.byKey(const Key('cached_quick_pick_rel_duisburg')),
      findsOneWidget,
    );

    // Tap both cached cities -> selected completely offline with 0 network calls!
    await tester.tap(find.byKey(const Key('cached_quick_pick_rel_essen')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cached_quick_pick_rel_duisburg')));
    await tester.pumpAndSettle();

    expect(
      controller.activeGame.selectedRegions.map((r) => r.name).toSet(),
      {'Essen', 'Duisburg'},
    );
    expect(controller.areSelectedCitiesCachedOffline, isTrue);

    // Loading stations restores both offline with 0 network calls
    final loadRes = await controller.loadSelectedRegionData(
      includeStations: true,
    );
    expect(networkCalls, 0);
    expect(loadRes.stationsFetched, 2);

    // Tapping again deselects cleanly
    await tester.tap(find.byKey(const Key('cached_quick_pick_rel_essen')));
    await tester.pumpAndSettle();
    expect(
      controller.activeGame.selectedRegions.map((r) => r.name),
      ['Duisburg'],
    );

    controller.dispose();
  });
}
