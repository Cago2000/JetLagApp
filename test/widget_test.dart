import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_app/main.dart';
import 'package:jetlag_app/models/game_models.dart';
import 'package:jetlag_app/models/geo_models.dart';
import 'package:jetlag_app/models/question_models.dart';
import 'package:jetlag_app/models/station_models.dart';
import 'package:jetlag_app/services/game_transfer_service.dart';
import 'package:jetlag_app/services/landmark_search_service.dart';
import 'package:jetlag_app/services/location_service.dart';
import 'package:jetlag_app/services/region_search_service.dart';
import 'package:jetlag_app/state/game_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeLocationService extends LocationService {
  @override
  Future<LocationResult> getCurrentLocation() async =>
      const LocationResult.success(GeoPoint(47.3769, 8.5417));
}

class _NoFileScanTransferService extends GameTransferService {
  @override
  Future<List<ExportedFileInfo>> listAvailableExportFiles() async => const [];
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('JetLagApp renders tabs and allows adding a Radar question',
      (WidgetTester tester) async {
    final controller = GameController(locationService: _FakeLocationService());
    await controller.initialize();
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      15000,
    );
    await controller.completeSetup();

    await tester.pumpWidget(
      JetLagApp(
        controller: controller,
        mapBuilder: (
          context, {
          required mapController,
          required initialCenter,
          required polygons,
          required polylines,
          required circles,
          required markers,
          required onCameraCenterChanged,
          required onTap,
        }) {
          return Container(
            key: const Key('mock_osm_map'),
            color: Colors.grey.shade200,
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('mock_osm_map')), findsOneWidget);
    expect(find.textContaining('Remaining:'), findsOneWidget);

    // Open Radar sheet and submit a Radar Hit
    await tester.tap(find.text('Radar'));
    await tester.pumpAndSettle();

    expect(find.text('Radar Question'), findsOneWidget);
    await tester.tap(find.text('YES (Inside)'));
    await tester.pumpAndSettle();

    expect(controller.activeGame.questions.length, 1);

    // Switch to Questions tab and verify entry appears
    await tester.tap(find.text('Questions'));
    await tester.pumpAndSettle();
    expect(find.textContaining('1 / 1 Active Questions'), findsOneWidget);

    // Switch to Timers & Cards tab
    await tester.tap(find.text('Timers & Cards'));
    await tester.pumpAndSettle();
    expect(find.text('Total Run Stopwatch'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Hider Hand & Curses'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Hider Hand & Curses'), findsOneWidget);

    controller.dispose();
  });

  testWidgets('Stations sheet supports switching to Custom List and importing GPS coords',
      (WidgetTester tester) async {
    final controller = GameController(locationService: _FakeLocationService());
    await controller.initialize();
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      15000,
    );
    await controller.completeSetup();

    var renderedMarkerCount = 0;

    await tester.pumpWidget(
      JetLagApp(
        controller: controller,
        mapBuilder: (
          context, {
          required mapController,
          required initialCenter,
          required polygons,
          required polylines,
          required circles,
          required markers,
          required onCameraCenterChanged,
          required onTap,
        }) {
          renderedMarkerCount = markers.length;
          return Container(
            key: const Key('mock_osm_map'),
            color: Colors.grey.shade200,
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    // Open Stations sheet
    await tester.tap(find.text('Stations'));
    await tester.pumpAndSettle();

    expect(find.text('Train Stations'), findsOneWidget);
    expect(find.text('Fetch Train Stations in Region'), findsOneWidget);

    // Switch to Custom List mode
    await tester.tap(find.text('Custom List'));
    await tester.pumpAndSettle();

    expect(find.text('Paste / Import GPS List'), findsOneWidget);

    // Import two custom stations
    await tester.tap(find.text('Paste / Import GPS List'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).last,
      'Zurich HB, 47.3779, 8.5402\nOerlikon, 47.4115, 8.5441',
    );
    await tester.tap(find.text('Import'));
    await tester.pumpAndSettle();

    expect(controller.activeStations.length, 2);
    await tester.scrollUntilVisible(
      find.text('Zurich HB'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Zurich HB'), findsOneWidget);
    expect(find.text('Oerlikon'), findsOneWidget);
    // Markers include the 2 custom stations (plus current GPS if fetched)
    expect(renderedMarkerCount, greaterThanOrEqualTo(2));

    controller.dispose();
  });

  testWidgets('App launches in Game Setup Mode before going to the real map',
      (WidgetTester tester) async {
    final controller = GameController(locationService: _FakeLocationService());
    await controller.initialize();

    await tester.pumpWidget(
      JetLagApp(
        controller: controller,
        mapBuilder: (
          context, {
          required mapController,
          required initialCenter,
          required polygons,
          required polylines,
          required circles,
          required markers,
          required onCameraCenterChanged,
          required onTap,
        }) {
          return Container(
            key: const Key('mock_osm_map'),
            color: Colors.grey.shade200,
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    // Starts in Setup Mode
    expect(find.text('Game Setup'), findsOneWidget);
    expect(find.text('Select Play Region'), findsOneWidget);
    expect(find.text('Skip Setup & Go to Map'), findsOneWidget);

    // Switch to Radius mode and select a quick circle region during setup
    final radiusModeBtn = find.text('Radius');
    await tester.scrollUntilVisible(
      radiusModeBtn,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(radiusModeBtn);
    await tester.pumpAndSettle();
    await tester.tap(radiusModeBtn);
    await tester.pumpAndSettle();

    final circleBtn = find.text('Circle (15.0 km)');
    await tester.scrollUntilVisible(
      circleBtn,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(circleBtn);
    await tester.pumpAndSettle();
    await tester.tap(circleBtn);
    await tester.pumpAndSettle();

    expect(controller.activeGame.gameAreaPoints.length, greaterThanOrEqualTo(3));
    expect(find.text('Go to Map'), findsOneWidget);

    // Scroll to Train Stations section, switch to Custom List & import one station
    await tester.scrollUntilVisible(
      find.text('Choose Train Stations'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Choose Train Stations'), findsOneWidget);

    final customListBtn = find.text('Custom List');
    await tester.scrollUntilVisible(
      customListBtn,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(customListBtn);
    await tester.pumpAndSettle();
    await tester.tap(customListBtn);
    await tester.pumpAndSettle();

    final importBtn = find.text('Paste / Import GPS List');
    await tester.scrollUntilVisible(
      importBtn,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(importBtn);
    await tester.pumpAndSettle();
    await tester.tap(importBtn);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField).last,
      'Zurich HB, 47.3779, 8.5402',
    );
    await tester.tap(find.text('Import'));
    await tester.pumpAndSettle();

    expect(controller.activeStations.length, 1);

    // Complete setup and enter the real map
    await tester.tap(find.text('Go to Map'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Remaining:'), findsOneWidget);
    expect(find.text('Radar'), findsOneWidget);

    // Reopen setup from AppBar tune icon
    await tester.tap(find.byTooltip('Game Setup (Region & Stations)'));
    await tester.pumpAndSettle();
    expect(find.text('Game Setup'), findsOneWidget);

    controller.dispose();
  });

  testWidgets('Setup Mode allows searching and picking a city boundary',
      (WidgetTester tester) async {
    final mockRegionClient = MockClient((request) async {
      final q = request.url.queryParameters['q'] ?? '';
      if (q == 'Winterthur') {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode([
              {
                'osm_type': 'relation',
                'osm_id': 999,
                'name': 'Winterthur',
                'display_name': 'Winterthur, Schweiz',
                'addresstype': 'city',
                'lat': '47.50',
                'lon': '8.72',
                'geojson': {
                  'type': 'Polygon',
                  'coordinates': [
                    [
                      [8.69, 47.47],
                      [8.76, 47.47],
                      [8.76, 47.53],
                      [8.69, 47.53],
                      [8.69, 47.47],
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
      regionSearchService: RegionSearchService(client: mockRegionClient),
    );
    await controller.initialize();

    await tester.pumpWidget(
      JetLagApp(
        controller: controller,
        mapBuilder: (
          context, {
          required mapController,
          required initialCenter,
          required polygons,
          required polylines,
          required circles,
          required markers,
          required onCameraCenterChanged,
          required onTap,
        }) {
          return Container(
            key: const Key('mock_osm_map'),
            color: Colors.grey.shade200,
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    final quickChip = find.widgetWithText(ActionChip, 'Zürich');
    await tester.scrollUntilVisible(
      quickChip,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(quickChip);
    await tester.pumpAndSettle();
    await tester.tap(quickChip);
    await tester.pumpAndSettle();

    final resultTile = find.textContaining('Zürich, Schweiz');
    await tester.scrollUntilVisible(
      resultTile,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(resultTile);
    await tester.pumpAndSettle();
    await tester.tap(resultTile);
    await tester.pumpAndSettle();

    // Add a second city
    final winterthurChip = find.widgetWithText(ActionChip, 'Winterthur');
    await tester.scrollUntilVisible(
      winterthurChip,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(winterthurChip);
    await tester.pumpAndSettle();
    await tester.tap(winterthurChip);
    await tester.pumpAndSettle();

    final winterthurTile = find.textContaining('Winterthur, Schweiz');
    await tester.scrollUntilVisible(
      winterthurTile,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(winterthurTile);
    await tester.pumpAndSettle();
    await tester.tap(winterthurTile);
    await tester.pumpAndSettle();

    expect(controller.activeGame.selectedRegions.length, 2);
    expect(controller.analysis.validPolygons.length, 2);
    expect(find.text('Added Cities / Regions (2)'), findsOneWidget);
    expect(find.text('Go to Map'), findsOneWidget);

    // Go to Map and verify both individual city borders are rendered on the map
    var mapPolylineCount = 0;
    await controller.completeSetup();
    await tester.pumpWidget(
      JetLagApp(
        controller: controller,
        mapBuilder: (
          context, {
          required mapController,
          required initialCenter,
          required polygons,
          required polylines,
          required circles,
          required markers,
          required onCameraCenterChanged,
          required onTap,
        }) {
          mapPolylineCount = polylines.length;
          return Container(
            key: const Key('mock_osm_map'),
            color: Colors.grey.shade200,
          );
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(mapPolylineCount, 2);

    controller.dispose();
  });

  testWidgets('Setup Mode allows exporting and importing game JSON',
      (WidgetTester tester) async {
    final controller = GameController(
      locationService: _FakeLocationService(),
      transferService: _NoFileScanTransferService(),
    );
    await controller.initialize();
    await controller.renameActiveGame('Exportable Setup');
    await controller.importCustomStationsFromText(
      'Zurich HB, 47.3779, 8.5402',
    );
    await controller.setStationSourceMode(StationSourceMode.custom);
    final exportedJson = controller.exportGameJson(settingsAndStationsOnly: true);

    await tester.pumpWidget(
      JetLagApp(
        controller: controller,
        mapBuilder: (
          context, {
          required mapController,
          required initialCenter,
          required polygons,
          required polylines,
          required circles,
          required markers,
          required onCameraCenterChanged,
          required onTap,
        }) {
          return Container(
            key: const Key('mock_osm_map'),
            color: Colors.grey.shade200,
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    // Open Export dialog from Setup AppBar
    await tester.tap(find.byTooltip('Export / Share Settings (.json)'));
    await tester.pumpAndSettle();
    expect(find.text('Export / Share Game'), findsOneWidget);
    expect(find.text('Settings, regions & stations only'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    // Open Import dialog from Setup AppBar and import pasted JSON
    await tester.tap(find.byTooltip('Import Game (.json)'));
    await tester.pumpAndSettle();
    expect(find.text('Import Game (.json)'), findsOneWidget);

    await tester.enterText(find.byType(TextField).last, exportedJson);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Import JSON'));
    await tester.pumpAndSettle();

    expect(controller.games.length, 2);
    expect(controller.activeGame.name, 'Exportable Setup');
    expect(controller.activeGame.customStations.length, 1);

    controller.dispose();
  });

  testWidgets(
      'Measuring sheet uses preloaded landmarks without inline API buttons',
      (WidgetTester tester) async {
    final mockLandmarkClient = MockClient((request) async {
      expect(request.url.queryParameters['q'], '[amenity=hospital]');
      return http.Response.bytes(
        utf8.encode(
          jsonEncode([
            {
              'name': 'Universitätsspital Zürich',
              'lat': '47.3777',
              'lon': '8.5514',
            },
            {
              'name': 'Stadtspital Triemli',
              'lat': '47.3664',
              'lon': '8.4973',
            },
          ]),
        ),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });

    final controller = GameController(
      locationService: _FakeLocationService(),
      landmarkService: LandmarkSearchService(client: mockLandmarkClient),
    );
    await controller.initialize();
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      15000,
    );
    await controller.preloadLandmarkCategories([MeasuringCategory.hospital]);
    await controller.completeSetup();

    await tester.pumpWidget(
      JetLagApp(
        controller: controller,
        mapBuilder: (
          context, {
          required mapController,
          required initialCenter,
          required polygons,
          required polylines,
          required circles,
          required markers,
          required onCameraCenterChanged,
          required onTap,
        }) {
          return Container(
            key: const Key('mock_osm_map'),
            color: Colors.grey.shade200,
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    // Open Measuring sheet
    await tester.tap(find.text('Measure'));
    await tester.pumpAndSettle();

    // Switch category from Rail Station to Hospital
    await tester.tap(find.text('Rail Station'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hospital').last);
    await tester.pumpAndSettle();

    // Measuring sheet does not show inline API load/refresh buttons
    expect(find.text('Load Hospitals via API'), findsNothing);
    expect(find.text('Refresh via API'), findsNothing);
    expect(controller.draftMeasuringLandmarks.length, 2);
    expect(find.textContaining('Universitätsspital Zürich'), findsWidgets);
    expect(find.textContaining('Stadtspital Triemli'), findsWidgets);

    // Unpreloaded API category guides back to Game Setup instead of loading inline
    await tester.tap(find.text('Hospital'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Museum').last);
    await tester.pumpAndSettle();
    expect(find.text('Load Museums via API'), findsNothing);
    expect(find.text('Preload in Game Setup'), findsOneWidget);

    controller.dispose();
  });

  testWidgets('Setup Mode preloads region landmarks and Measuring sheet auto-fills them',
      (WidgetTester tester) async {
    final mockLandmarkClient = MockClient((request) async {
      return http.Response.bytes(
        utf8.encode(
          jsonEncode([
            {
              'name': 'Universitätsspital Zürich',
              'lat': '47.3777',
              'lon': '8.5514',
            },
            {
              'name': 'Outside City Hospital',
              'lat': '47.5500',
              'lon': '8.9000',
            },
          ]),
        ),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });

    final controller = GameController(
      locationService: _FakeLocationService(),
      landmarkService: LandmarkSearchService(client: mockLandmarkClient),
    );
    await controller.initialize();
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      10000,
    );

    await tester.pumpWidget(
      JetLagApp(
        controller: controller,
        mapBuilder: (
          context, {
          required mapController,
          required initialCenter,
          required polygons,
          required polylines,
          required circles,
          required markers,
          required onCameraCenterChanged,
          required onTap,
        }) {
          return Container(
            key: const Key('mock_osm_map'),
            color: Colors.grey.shade200,
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    // Deselect Museum and Library so only Hospital is fetched in test
    for (final label in ['Museum', 'Library']) {
      final chip = find.widgetWithText(FilterChip, label);
      await tester.scrollUntilVisible(
        chip,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(chip);
      await tester.pumpAndSettle();
      await tester.tap(chip);
      await tester.pumpAndSettle();
    }

    final loadLandmarksBtn = find.text('Load Selected Landmarks in Region');
    await tester.scrollUntilVisible(
      loadLandmarksBtn,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(loadLandmarksBtn);
    await tester.pumpAndSettle();
    await tester.tap(loadLandmarksBtn);
    await tester.pumpAndSettle();

    expect(
      controller.activeGame.landmarksForCategory(MeasuringCategory.hospital).length,
      1,
    );

    // Go to Map -> open Measure -> switch to Hospital -> auto-fills cached landmark
    await tester.tap(find.text('Go to Map'));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Measure'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Rail Station'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hospital').last);
    await tester.pumpAndSettle();

    expect(find.textContaining('Universitätsspital Zürich'), findsOneWidget);
    expect(find.textContaining('Outside City Hospital'), findsNothing);

    controller.dispose();
  });

  testWidgets(
      'Lobby hides Hider pin from Seekers and auto-answers Measuring Hospital question',
      (WidgetTester tester) async {
    final controller = GameController(
      locationService: _FakeLocationService(),
      transferService: _NoFileScanTransferService(),
    );
    await controller.initialize();
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      10000,
    );
    await controller.completeSetup();

    await controller.updateLobbyConfig(
      enabled: true,
      roomCode: 'JET-7777',
      autoAnswerEnabled: true,
      hideHiderPinFromSeeker: true,
    );
    await controller.setGroupGpsManual(
      team: PlayerRole.seeker,
      location: const GeoPoint(47.3769, 8.5417),
    );
    await controller.setGroupGpsManual(
      team: PlayerRole.hider,
      location: const GeoPoint(47.3766, 8.5494),
    );

    var capturedMarkers = <dynamic>[];

    await tester.pumpWidget(
      JetLagApp(
        controller: controller,
        mapBuilder: (
          context, {
          required mapController,
          required initialCenter,
          required polygons,
          required polylines,
          required circles,
          required markers,
          required onCameraCenterChanged,
          required onTap,
        }) {
          capturedMarkers = markers;
          return Container(
            key: const Key('mock_osm_map'),
            color: Colors.grey.shade200,
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    // Seekers see Lobby bar and Seeker group marker, while Hider group marker is hidden
    expect(find.textContaining('Lobby JET-7777'), findsOneWidget);
    expect(controller.shouldShowHiderGroupPinOnMap, isFalse);
    expect(
      capturedMarkers.any((m) => (m.point.latitude - 47.3769).abs() < 1e-6),
      isTrue,
    );
    expect(
      capturedMarkers.any((m) => (m.point.latitude - 47.3766).abs() < 1e-6),
      isFalse,
    );

    // Open Measure -> Hospital -> Send Question (no manual CLOSER/FURTHER buttons in Lobby mode)
    await tester.tap(find.text('Measure'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Rail Station'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hospital').last);
    await tester.pumpAndSettle();

    controller.addDraftMeasuringLandmark(
      const GeoPoint(47.3765, 8.5495),
      label: 'Universitätsspital Zürich',
    );
    await tester.pumpAndSettle();

    expect(find.text('CLOSER'), findsNothing);
    expect(find.text('FURTHER'), findsNothing);
    final sendBtn = find.text('Send Question');
    expect(sendBtn, findsOneWidget);
    await tester.ensureVisible(sendBtn);
    await tester.pumpAndSettle();
    await tester.tap(sendBtn);
    await tester.pumpAndSettle();

    expect(controller.activeGame.questions.length, 1);
    final q = controller.activeGame.questions.single as MeasuringQuestion;
    expect(q.category, MeasuringCategory.hospital);
    expect(q.isCloser, isTrue);

    controller.dispose();
  });

  testWidgets(
      'Debug menu reveals Hider GPS to Seekers and previews Radar, Thermometer & Hospital landmarks',
      (WidgetTester tester) async {
    final controller = GameController(
      locationService: _FakeLocationService(),
      transferService: _NoFileScanTransferService(),
    );
    await controller.initialize();
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      10000,
    );
    await controller.completeSetup();

    await controller.updateLobbyConfig(
      enabled: true,
      roomCode: 'JET-DBG1',
      hideHiderPinFromSeeker: true,
    );
    await controller.setRole(PlayerRole.seeker);
    await controller.setGroupGpsManual(
      team: PlayerRole.seeker,
      location: const GeoPoint(47.3769, 8.5417),
    );
    await controller.setGroupGpsManual(
      team: PlayerRole.hider,
      location: const GeoPoint(47.3765, 8.5495),
    );

    var capturedMarkers = <dynamic>[];
    var capturedCircles = <dynamic>[];
    var capturedPolylines = <dynamic>[];

    await tester.pumpWidget(
      JetLagApp(
        controller: controller,
        mapBuilder: (
          context, {
          required mapController,
          required initialCenter,
          required polygons,
          required polylines,
          required circles,
          required markers,
          required onCameraCenterChanged,
          required onTap,
        }) {
          capturedMarkers = markers;
          capturedCircles = circles;
          capturedPolylines = polylines;
          return Container(
            key: const Key('mock_osm_map'),
            color: Colors.grey.shade200,
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    // Hider pin starts hidden for Seekers
    expect(
      capturedMarkers.any((m) => (m.point.latitude - 47.3765).abs() < 1e-6),
      isFalse,
    );

    // Open Debug Menu and toggle Reveal Hider GPS to Seekers
    await tester.tap(find.byTooltip('Debug Menu'));
    await tester.pumpAndSettle();
    expect(find.text('Reveal Hider GPS to Seekers'), findsOneWidget);
    await tester.tap(find.text('Reveal Hider GPS to Seekers'));
    await tester.pumpAndSettle();

    expect(controller.shouldShowHiderGroupPinOnMap, isTrue);
    expect(
      capturedMarkers.any((m) => (m.point.latitude - 47.3765).abs() < 1e-6),
      isTrue,
    );

    // Close Debug Menu
    await tester.tap(find.byIcon(Icons.close).last);
    await tester.pumpAndSettle();

    // Open Radar and verify live Radius + Hider distance preview renders on sheet & map
    await tester.tap(find.text('Radar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1.60 km'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Radius Preview: 1.60 km'), findsOneWidget);
    expect(find.textContaining('INSIDE (YES)'), findsOneWidget);

    await tester.tap(find.text('Map').last);
    await tester.pumpAndSettle();
    expect(capturedCircles.isNotEmpty, isTrue);
    expect(capturedPolylines.isNotEmpty, isTrue);

    // Verify Thermometer min-range circle around starting point & bisector + A->B preview lines
    controller.setDraftThermoStart(const GeoPoint(47.3769, 8.5417));
    controller.setDraftThermoTargetMeters(3500);
    await tester.pumpAndSettle();
    expect(
      capturedCircles.any(
        (c) => (c.radius - 3500.0).abs() < 1e-6 &&
            (c.point.latitude - 47.3769).abs() < 1e-6,
      ),
      isTrue,
    );

    // End Point (B) selector & active map picker preview min range even with guide lines hidden
    await tester.tap(find.text('Thermo'));
    await tester.pumpAndSettle();
    expect(find.text('Not set (Min 3.50 km from A)'), findsOneWidget);
    await tester.tap(find.text('Tap Map').last);
    await tester.pumpAndSettle();
    expect(
      find.text('Tap map to set Thermometer End (B) · Min 3.50 km from A'),
      findsOneWidget,
    );
    controller.setShowQuestionLines(false);
    await tester.pumpAndSettle();
    expect(
      capturedCircles.any(
        (c) => (c.radius - 3500.0).abs() < 1e-6 &&
            (c.point.latitude - 47.3769).abs() < 1e-6,
      ),
      isTrue,
    );
    controller.setShowQuestionLines(true);
    controller.setActiveTool(MapPlacementTool.none);
    await tester.pumpAndSettle();

    controller.setDraftThermoEnd(const GeoPoint(47.3820, 8.5520));
    await tester.pumpAndSettle();
    expect(capturedPolylines.length, greaterThanOrEqualTo(3));

    // When picking Start Point (A) while End Point (B) is set, circle centers on B & banner mentions B
    controller.setActiveTool(MapPlacementTool.thermometerStart);
    await tester.pumpAndSettle();
    expect(
      find.text('Tap map to set Thermometer Start (A) · Min 3.50 km from B'),
      findsOneWidget,
    );
    expect(
      capturedCircles.any(
        (c) => (c.radius - 3500.0).abs() < 1e-6 &&
            (c.point.latitude - 47.3820).abs() < 1e-6,
      ),
      isTrue,
    );
    controller.setActiveTool(MapPlacementTool.none);
    await tester.pumpAndSettle();

    // Verify Measuring named Hospital landmark preview renders on map
    controller.setPreviewLandmarkCategory(MeasuringCategory.hospital);
    controller.addDraftMeasuringLandmark(
      const GeoPoint(47.3810, 8.5500),
      label: 'Universitätsspital Zürich',
    );
    await tester.pumpAndSettle();
    expect(
      capturedMarkers.any((m) => (m.point.latitude - 47.3810).abs() < 1e-6),
      isTrue,
    );

    // Ask a question -> 5-minute waiting period locks asking another until disabled in Debug Menu
    await controller.addRadarQuestion(
      center: const GeoPoint(47.3769, 8.5417),
      radiusMeters: 1600,
      isHit: true,
      answerAvailableAtEpochMs: DateTime.now()
          .add(const Duration(minutes: 5))
          .millisecondsSinceEpoch,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Waiting for answer:'), findsOneWidget);
    // Seekers must never get an Answer button even with debug hider reveal enabled
    expect(find.text('Answer'), findsNothing);
    await controller.answerQuestionEarly(controller.activeGame.questions.last.id);
    expect(controller.activeGame.questions.last.isWaitingForAnswer, isTrue);

    await tester.tap(find.text('Radar'));
    await tester.pumpAndSettle();
    expect(find.textContaining('for the current answer'), findsOneWidget);
    Navigator.of(tester.element(find.text('Radar Question'))).pop();
    await tester.pumpAndSettle();

    // Disable 5-Min Question Wait via Debug Menu
    await tester.tap(find.byTooltip('Debug Menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Disable 5-Min Question Wait'));
    await tester.pumpAndSettle();
    expect(controller.debugDisableQuestionWait, isTrue);
    expect(controller.isQuestionWaitActive, isFalse);

    controller.dispose();
  });

  testWidgets(
      'Measuring question omits per-landmark circles and Map Layers toggles icons and lines',
      (WidgetTester tester) async {
    final controller = GameController(
      locationService: _FakeLocationService(),
      transferService: _NoFileScanTransferService(),
    );
    await controller.initialize();
    controller.setDebugDisableQuestionWait(true);
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      10000,
    );
    await controller.addMeasuringQuestion(
      seekerPosition: const GeoPoint(47.3769, 8.5417),
      landmarks: const [
        GeoPoint(47.3765, 8.5495),
        GeoPoint(47.3659, 8.4979),
      ],
      category: MeasuringCategory.hospital,
      isCloser: true,
    );
    await controller.completeSetup();

    var capturedMarkers = <dynamic>[];
    var capturedCircles = <dynamic>[];
    var capturedPolylines = <dynamic>[];

    await tester.pumpWidget(
      JetLagApp(
        controller: controller,
        mapBuilder: (
          context, {
          required mapController,
          required initialCenter,
          required polygons,
          required polylines,
          required circles,
          required markers,
          required onCameraCenterChanged,
          required onTap,
        }) {
          capturedMarkers = markers;
          capturedCircles = circles;
          capturedPolylines = polylines;
          return Container(
            key: const Key('mock_osm_map'),
            color: Colors.grey.shade200,
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    // Measuring question should NOT add per-landmark circles
    expect(capturedCircles, isEmpty);
    // Markers & single nearest line start visible
    expect(capturedMarkers.length, 3); // S1 + 2 landmarks
    expect(capturedPolylines.length, 1);

    // Toggle off Icons & Guide Lines via Map Layers & Guides sheet
    await tester.tap(find.byTooltip('Map Layers & Guides'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Question & Landmark Icons'));
    await tester.pumpAndSettle();
    expect(controller.showQuestionIcons, isFalse);
    expect(capturedMarkers, isEmpty);

    await tester.tap(find.text('Question Guide Lines & Rings'));
    await tester.pumpAndSettle();
    expect(controller.showQuestionLines, isFalse);
    expect(capturedPolylines, isEmpty);

    // Close Map Layers sheet and verify visual options also live in the Settings tab (not Debug Menu)
    await tester.tap(find.byIcon(Icons.close).last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Map Visuals & Previews'), findsOneWidget);
    expect(find.text('Question & Landmark Icons'), findsOneWidget);
    expect(find.text('Show Landmark Previews on Map'), findsOneWidget);

    await tester.tap(find.byTooltip('Debug Menu'));
    await tester.pumpAndSettle();
    expect(find.text('Reveal Hider GPS to Seekers'), findsOneWidget);
    expect(find.text('Disable 5-Min Question Wait'), findsOneWidget);
    expect(find.text('Enable Mock GPS'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Show Landmark Previews on Map'),
      ),
      findsNothing,
    );

    controller.dispose();
  });

  testWidgets(
      'Hider can send automatic question response early from popup or Questions tab',
      (WidgetTester tester) async {
    final controller = GameController(
      locationService: _FakeLocationService(),
      transferService: _NoFileScanTransferService(),
    );
    await controller.initialize();
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      10000,
    );
    await controller.setRole(PlayerRole.hider);
    await controller.completeSetup();

    await tester.pumpWidget(
      JetLagApp(
        controller: controller,
        mapBuilder: (
          context, {
          required mapController,
          required initialCenter,
          required polygons,
          required polylines,
          required circles,
          required markers,
          required onCameraCenterChanged,
          required onTap,
        }) =>
            Container(key: const Key('mock_osm_map')),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Simulate incoming pending question for Hider -> auto popup appears
    final futureMs =
        DateTime.now().add(const Duration(minutes: 5)).millisecondsSinceEpoch;
    await controller.addRadarQuestion(
      center: const GeoPoint(47.3769, 8.5417),
      radiusMeters: 3000,
      isHit: true,
      answerAvailableAtEpochMs: futureMs,
    );
    await tester.pumpAndSettle();

    expect(find.text('Incoming Question'), findsOneWidget);
    // Dismiss popup with Wait 5:00, then send automatic answer early via Questions tab card
    await tester.tap(find.text('Wait 5:00'));
    await tester.pumpAndSettle();
    expect(controller.activeGame.questions.single.isWaitingForAnswer, isTrue);

    await tester.tap(find.text('Questions'));
    await tester.pumpAndSettle();
    expect(
      find.text('Send Answer (YES (Inside))'),
      findsOneWidget,
    );
    await tester.tap(find.text('Send Answer (YES (Inside))'));
    await tester.pumpAndSettle();

    final firstQ = controller.activeGame.questions.single as RadarQuestion;
    expect(firstQ.isWaitingForAnswer, isFalse);
    expect(firstQ.isHit, isTrue);

    // 2. Simulate second pending question -> send answer early directly from popup
    final futureMs2 =
        DateTime.now().add(const Duration(minutes: 5)).millisecondsSinceEpoch;
    await controller.addRadarQuestion(
      center: const GeoPoint(47.3769, 8.5417),
      radiusMeters: 5000,
      isHit: false,
      answerAvailableAtEpochMs: futureMs2,
    );
    await tester.pumpAndSettle();

    expect(find.text('Incoming Question'), findsOneWidget);
    await tester.tap(find.text('Send Answer'));
    await tester.pumpAndSettle();

    final secondQ = controller.activeGame.questions.last as RadarQuestion;
    expect(secondQ.isWaitingForAnswer, isFalse);
    expect(secondQ.isHit, isFalse);

    controller.dispose();
  });
}
