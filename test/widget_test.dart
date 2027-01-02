import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:jetlag_app/geometry/map_geometry_engine.dart';
import 'package:jetlag_app/main.dart';
import 'package:jetlag_app/models/game_models.dart';
import 'package:jetlag_app/models/geo_models.dart';
import 'package:jetlag_app/models/lobby_invite.dart';
import 'package:jetlag_app/models/lobby_models.dart';
import 'package:jetlag_app/models/question_models.dart';
import 'package:jetlag_app/models/station_models.dart';
import 'package:jetlag_app/services/elevation_service.dart';
import 'package:jetlag_app/services/game_storage_service.dart';
import 'package:jetlag_app/services/game_transfer_service.dart';
import 'package:jetlag_app/services/landmark_search_service.dart';
import 'package:jetlag_app/services/lobby_sync_service.dart';
import 'package:jetlag_app/services/local_notification_service.dart';
import 'package:jetlag_app/services/location_service.dart';
import 'package:jetlag_app/services/region_search_service.dart';
import 'package:jetlag_app/state/game_controller.dart';
import 'package:jetlag_app/widgets/cached_data_screen.dart';
import 'package:jetlag_app/widgets/custom_questions_screen.dart';
import 'package:jetlag_app/widgets/debug_menu_sheet.dart';
import 'package:jetlag_app/widgets/game_setup_screen.dart';
import 'package:jetlag_app/widgets/gps_info_popup.dart';
import 'package:jetlag_app/widgets/hider_question_dialog.dart';
import 'package:jetlag_app/widgets/timers_and_cards_tab.dart';
import 'package:jetlag_app/widgets/lobby_invite_sheet.dart';
import 'package:jetlag_app/widgets/lobby_sheet.dart';
import 'package:jetlag_app/widgets/map_hud_widgets.dart';
import 'package:jetlag_app/widgets/question_sheets/question_sheet_common.dart';
import 'package:jetlag_app/widgets/settings_tab.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeLocationService extends LocationService {
  @override
  Future<LocationResult> getCurrentLocation() async =>
      const LocationResult.success(GeoPoint(47.3769, 8.5417));
}

class _RecordingNotificationService extends LocalNotificationService {
  final List<({int id, String title, String body, String? payload})> sent = [];

  @override
  Future<void> initialize() async {}

  @override
  Future<void> showPush({
    required int id,
    required String title,
    required String body,
    bool ongoing = false,
    bool? autoCancel,
    bool onlyAlertOnce = false,
    bool includeAnswerAction = false,
    bool includeVetoAction = false,
    bool vetoArmed = false,
    bool includeRandomizeAction = false,
    bool randomizeArmed = false,
    bool includeDismissAction = false,
    int? countdownToEpochMs,
    String? payload,
  }) async {
    sent.add((id: id, title: title, body: body, payload: payload));
  }

  @override
  Future<void> cancel(int id) async {}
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
    await controller.setStationSourceMode(StationSourceMode.custom);
    await controller.importCustomStationsFromText(
      'Zurich HB, 47.3779, 8.5402\nOerlikon, 47.4115, 8.5441',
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
    expect(find.textContaining('km² area left'), findsOneWidget);
    expect(find.textContaining('Total '), findsNothing);
    expect(find.textContaining('Metric (m/km)'), findsNothing);

    // Open Radar sheet and submit a Radar Hit
    await tester.tap(find.text('Radar'));
    await tester.pumpAndSettle();

    expect(find.text('Radar Question'), findsOneWidget);
    expect(find.text('Are you within 1.60 km of me?'), findsOneWidget);
    expect(find.text('Draw 2, Keep 1'), findsOneWidget);
    await tester.tap(find.text('INSIDE'));
    await tester.pumpAndSettle();

    expect(controller.activeGame.questions.length, 1);
    expect(controller.isQuestionWaitActive, isTrue);

    // Removing the question stops its waiting timer too
    await controller.removeQuestion(controller.activeGame.questions.single.id);
    await tester.pumpAndSettle();
    expect(controller.activeGame.questions, isEmpty);
    expect(controller.isQuestionWaitActive, isFalse);

    // Re-add question to inspect Questions tab
    await controller.addRadarQuestion(
      center: const GeoPoint(47.3769, 8.5417),
      radiusMeters: 1600,
      isHit: true,
    );
    await tester.pumpAndSettle();

    // Asking the same 1.60 km Radar again shows doubled numbers in bold orange without (2x)
    controller.setDebugDisableQuestionWait(true);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Radar'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(QuestionSheetHeader),
        matching: find.textContaining('(2x)'),
      ),
      findsNothing,
    );
    final doubledCostWidget = tester.widget<Text>(
      find.descendant(
        of: find.byType(QuestionSheetHeader),
        matching: find.textContaining('Draw 4, Keep 2'),
      ),
    );
    final costSpans =
        (doubledCostWidget.textSpan! as TextSpan).children!.cast<TextSpan>();
    expect(costSpans[1].text, '4');
    expect(costSpans[1].style?.color, JetLagPalette.activeOrange);
    expect(costSpans[1].style?.fontWeight, FontWeight.w700);
    expect(costSpans[3].text, '2');
    expect(costSpans[3].style?.color, JetLagPalette.activeOrange);
    expect(costSpans[3].style?.fontWeight, FontWeight.w700);
    Navigator.of(tester.element(find.text('Radar Question'))).pop();
    await tester.pumpAndSettle();
    controller.setDebugDisableQuestionWait(false);

    // Switch to Questions tab and verify entry appears (without Delete All button)
    await tester.tap(find.text('Questions'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Active Questions'), findsNothing);
    expect(find.byTooltip('Clear all questions'), findsNothing);
    expect(find.text('#1'), findsOneWidget);
    expect(find.text('Radar (1.60 km)'), findsOneWidget);
    final numRect = tester.getRect(find.text('#1'));
    final iconAvatarFinder = find.ancestor(
      of: find.byIcon(Icons.radar).first,
      matching: find.byType(CircleAvatar),
    );
    final avatarRect = tester.getRect(iconAvatarFinder);
    final cardFinder =
        find.ancestor(of: find.text('#1'), matching: find.byType(Card));
    final panelRect = tester.getRect(
      find.descendant(of: cardFinder, matching: find.byType(Material)).first,
    );
    expect(numRect.top, greaterThanOrEqualTo(avatarRect.bottom));
    expect((numRect.center.dx - avatarRect.center.dx).abs(), lessThan(4));
    expect(
      ((numRect.top - avatarRect.bottom) - (panelRect.bottom - numRect.bottom))
          .abs(),
      lessThan(2),
    );

    // Repeat the same Radar 1.60 km question -> appends (2) directly to title
    await controller.addRadarQuestion(
      center: const GeoPoint(47.3769, 8.5417),
      radiusMeters: 1600,
      isHit: false,
    );
    await tester.pumpAndSettle();
    expect(find.text('#2'), findsOneWidget);
    expect(find.text('Radar (1.60 km)(2)'), findsOneWidget);
    await controller.undoLastQuestion();
    await tester.pumpAndSettle();

    // Switch to Curses tab (only curses tracked; stopwatch & manual timers removed)
    await tester.tap(find.text('Curses'));
    await tester.pumpAndSettle();
    expect(find.text('Total Run Stopwatch'), findsNothing);
    expect(find.textContaining('Hiding Period Timer'), findsNothing);
    expect(find.text('Question Response Timer'), findsNothing);
    expect(find.text('Role & Game Scale'), findsNothing);
    expect(find.text('Active Curses'), findsOneWidget);
    final cursesHeaderCard = find.ancestor(
      of: find.text('Active Curses'),
      matching: find.byType(Card),
    );
    expect(cursesHeaderCard, findsOneWidget);
    expect(
      find.descendant(of: cursesHeaderCard, matching: find.text('Add Curse')),
      findsOneWidget,
    );
    expect(
      Theme.of(tester.element(cursesHeaderCard)).cardTheme.color,
      JetLagPalette.navy,
    );
    // In Seeker mode, Veto/Randomize token panel is hidden and Add Curse is disabled
    expect(find.text('Veto'), findsNothing);
    expect(find.text('Randomize'), findsNothing);
    expect(find.text('Only Hiders can play curses.'), findsOneWidget);
    expect(find.text('Enjoy it.'), findsOneWidget);
    await tester.tap(find.text('Add Curse'));
    await tester.pumpAndSettle();
    expect(find.text('Add Active Curse'), findsNothing);

    // Switch to Hider mode -> Add Curse is enabled and only Curses can be added & cleared
    await controller.setRole(PlayerRole.hider);
    await tester.pumpAndSettle();
    expect(find.text('Enjoy it.'), findsNothing);
    await tester.tap(find.text('Add Curse'));
    await tester.pumpAndSettle();
    expect(find.text('Add Active Curse'), findsOneWidget);
    final closeAddCurseBtn = find.byKey(const Key('close_add_curse_sheet_btn'));
    expect(closeAddCurseBtn, findsOneWidget);
    expect(
      tester.getRect(closeAddCurseBtn).left,
      greaterThanOrEqualTo(tester.getRect(find.text('Custom')).right),
    );
    await tester.tap(closeAddCurseBtn);
    await tester.pumpAndSettle();
    expect(find.text('Add Active Curse'), findsNothing);

    await tester.tap(find.text('Add Curse'));
    await tester.pumpAndSettle();
    expect(find.text('+2 Min Time Bonus'), findsNothing);
    expect(find.text('Veto Question'), findsNothing);
    expect(find.text('Curse of the Ransom Note'), findsOneWidget);

    await tester.tap(find.text('Curse of the Ransom Note'));
    await tester.pumpAndSettle();
    expect(find.text('Curse of the Ransom Note'), findsOneWidget);
    // Hiders cannot clear curses; switch to Seeker to clear it
    expect(find.text('Clear'), findsNothing);

    await controller.setRole(PlayerRole.seeker);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    // Cleared curses remain visible on the list marked as Cleared (with Clear button removed)
    expect(find.text('Curse of the Ransom Note'), findsOneWidget);
    expect(find.text('Cleared'), findsOneWidget);
    expect(find.text('Clear'), findsNothing);
    expect(controller.activeGame.activeCurses, isEmpty);
    expect(controller.activeGame.clearedCurses.length, 1);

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

    await tester.tap(find.text('Host Lobby'));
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
    expect(find.text('Added Cities (2)'), findsOneWidget);
    expect(find.text('Open Lobby'), findsOneWidget);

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
    await controller.setStationSourceMode(StationSourceMode.custom);
    await controller.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');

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

    await tester.tap(find.text('Host Lobby'));
    await tester.pumpAndSettle();

    // Deselect Train Stations, Districts, Museum and Library so only Hospital is fetched in test
    for (final label in [
      'Train Stations',
      'Districts',
      'Museum',
      'Library',
    ]) {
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

    final loadDataBtn = find.text('Load Selected Data (1)');
    await tester.scrollUntilVisible(
      loadDataBtn,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(loadDataBtn);
    await tester.pumpAndSettle();
    await tester.tap(loadDataBtn);
    await tester.pumpAndSettle();

    expect(
      controller.activeGame.landmarksForCategory(MeasuringCategory.hospital).length,
      1,
    );
    // Let the region load SnackBar expire before navigating to Hiding Zone selection.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // Lock setup -> Lobby -> assign Hider -> Start Game -> Hiding Timer -> Select train station Hiding Zone -> switch to Seeker via debug
    await tester.tap(find.text('Open Lobby'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Join Hiders'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Join Hiders'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start Game'));
    await tester.pumpAndSettle();
    expect(find.text('Start Game?'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Start Game'),
      ),
    );
    await tester.pump();
    expect(controller.phase, GamePhase.hiding);
    await controller.completeHidingTimerNow();
    await tester.pumpAndSettle();
    expect(find.text('Use Current GPS'), findsNothing);
    final stationDropdown = find.text('Pick a train station');
    await tester.scrollUntilVisible(
      stationDropdown,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(stationDropdown);
    await tester.pumpAndSettle();
    await tester.tap(stationDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Zurich HB').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm Hiding Zone'));
    await tester.pumpAndSettle();
    await controller.setRole(PlayerRole.seeker, forceDebug: true);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Measure'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('measuring_category_selector')));
    await tester.pumpAndSettle();
    // Unloaded categories are hidden; picker leaves top headroom with top-right Close
    expect(find.text('Museum'), findsNothing);
    expect(find.text('Aquarium'), findsNothing);
    final pickerTitleRect = tester.getRect(find.text('Select Landmark Category'));
    expect(pickerTitleRect.top, greaterThan(100));
    final pickerClose = find.descendant(
      of: find.byType(BottomSheet).last,
      matching: find.byTooltip('Close'),
    );
    expect(tester.getRect(pickerClose).left, greaterThan(pickerTitleRect.right - 4));
    await tester.tap(find.text('Hospital').last);
    await tester.pumpAndSettle();

    expect(find.text('Load Hospitals via API'), findsNothing);
    expect(find.text('Refresh via API'), findsNothing);
    expect(find.text('Tap Map to Add'), findsNothing);
    expect(find.textContaining('Universitätsspital Zürich'), findsWidgets);
    expect(find.textContaining('Outside City Hospital'), findsNothing);

    controller.dispose();
  });

  testWidgets(
      'Lobby hides Hider pin from Seekers and auto-answers Measuring Hospital question',
      (WidgetTester tester) async {
    final mockHospitalClient = MockClient((request) async {
      return http.Response.bytes(
        utf8.encode(
          jsonEncode([
            {
              'name': 'Universitätsspital Zürich',
              'lat': '47.3765',
              'lon': '8.5495',
            },
          ]),
        ),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final controller = GameController(
      locationService: _FakeLocationService(),
      landmarkService: LandmarkSearchService(client: mockHospitalClient),
    );
    await controller.initialize();
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      10000,
    );
    await controller.preloadLandmarkCategories([MeasuringCategory.hospital]);
    await controller.completeSetup();

    await controller.updateLobbyConfig(
      enabled: true,
      roomCode: '7777',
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

    // Main panel shows a direct Sync Lobby button (no redundant Manage Lobby quick drawer)
    expect(find.byTooltip('Sync Lobby'), findsOneWidget);
    expect(find.byTooltip('Lobby Controls'), findsNothing);
    expect(find.text('Manage Lobby'), findsNothing);

    // During active gameplay, opening Lobby from the top app bar hides Teams locked label and omits GPS toggle (controlled solely in Settings)
    await tester.tap(find.byTooltip('Lobby & Group GPS'));
    await tester.pumpAndSettle();
    expect(find.text('Seekers'), findsNothing);
    expect(find.text('Hiders'), findsNothing);
    expect(find.text('Pull Host Setup'), findsNothing);
    expect(find.text('Teams locked'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byIcon(Icons.lock_outline),
      ),
      findsNothing,
    );
    expect(find.text('Your Role'), findsNothing);
    expect(find.text('Select Role'), findsNothing);
    expect(find.text('Join Hiders'), findsNothing);
    expect(find.text('Seeker Group GPS'), findsNothing);
    expect(find.text('Hider Group GPS'), findsNothing);
    expect(find.text('Push My GPS'), findsNothing);
    expect(find.text('GPS'), findsNothing);
    expect(find.text('GPS On'), findsNothing);
    expect(find.text('GPS Off'), findsNothing);
    expect(find.text('GPS Paused'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(Switch),
      ),
      findsNothing,
    );
    Navigator.of(tester.element(find.text('Lobby'))).pop();
    await tester.pumpAndSettle();

    // Seekers see Seeker group marker while Hider group marker stays hidden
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

    await tester.tap(find.byKey(const Key('measuring_category_selector')));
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
    );
    await controller.initialize();
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      10000,
    );
    await controller.completeSetup();

    await controller.updateLobbyConfig(
      enabled: true,
      isHost: true,
      roomCode: 'JET-DBG1',
      hideHiderPinFromSeeker: true,
      debugModeEnabled: true,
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
    await controller.updateLobbyConfig(
      enabled: true,
      isHost: true,
      debugModeEnabled: true,
    );
    await tester.pumpAndSettle();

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
    // Preview mode hides the questions panel & Close button, showing Return arrow
    expect(find.byTooltip('Return'), findsOneWidget);
    expect(find.text('Close'), findsNothing);
    expect(find.text('Thermo'), findsNothing);
    await tester.tap(find.byTooltip('Return'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Thermo'), findsOneWidget);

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
      find.text('Tap map to set point B (3.50 km)'),
      findsOneWidget,
    );
    expect(find.byTooltip('Return'), findsOneWidget);
    expect(find.text('Cancel'), findsNothing);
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

    // When picking Start Point (A) while End Point (B) is set, circle centers on B & shows point A prompt
    controller.setActiveTool(MapPlacementTool.thermometerStart);
    await tester.pumpAndSettle();
    expect(
      find.text('Tap map to set point A (3.50 km)'),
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

    // Verify Measuring named Hospital landmark preview renders on map when All Landmark Icons is enabled
    controller.setShowLandmarkPreviewsOnMap(true);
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
    final waitCard = tester.widget<Card>(
      find
          .descendant(
            of: find.byType(QuestionWaitBanner),
            matching: find.byType(Card),
          )
          .first,
    );
    expect(waitCard.color, isNot(Colors.amber.shade100));
    final waitText = tester.widget<Text>(
      find.textContaining('Waiting for answer:'),
    );
    expect(waitText.style?.fontSize, greaterThanOrEqualTo(13.5));
    // Seekers must never get an Answer button even with debug hider reveal enabled
    expect(find.text('Answer'), findsNothing);
    await controller.answerQuestionEarly(controller.activeGame.questions.last.id);
    expect(controller.activeGame.questions.last.isWaitingForAnswer, isTrue);

    await tester.tap(find.text('Radar'));
    await tester.pumpAndSettle();
    expect(find.textContaining('for the current answer'), findsOneWidget);
    expect(find.textContaining('Debug Menu'), findsNothing);
    Navigator.of(tester.element(find.text('Radar Question'))).pop();
    await tester.pumpAndSettle();

    // Main panel has Point North compass button next to GPS locate button,
    // and top banner hides Saved Games during active gameplay
    expect(find.byTooltip('Point North'), findsOneWidget);
    expect(find.byTooltip('Saved Games'), findsNothing);

    // Skip All Timers and switch Seeker/Hider role via Debug Menu
    await tester.tap(find.byTooltip('Debug Menu'));
    await tester.pumpAndSettle();
    expect(find.text('Skip Hiding Timer'), findsNothing);
    await tester.tap(find.text('Skip All Timers'));
    await tester.pumpAndSettle();
    expect(controller.debugSkipAllTimers, isTrue);
    expect(controller.debugDisableQuestionWait, isTrue);
    expect(controller.isQuestionWaitActive, isFalse);

    // Dismiss the Answer Arrived popup triggered by revealing the pending question
    if (find.text('OK').evaluate().isNotEmpty) {
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
    }

    expect(controller.activeGame.role, PlayerRole.seeker);
    await tester.tap(find.text('Hider'));
    await tester.pumpAndSettle();
    expect(controller.activeGame.role, PlayerRole.hider);
    await tester.tap(find.text('Seeker'));
    await tester.pumpAndSettle();
    expect(controller.activeGame.role, PlayerRole.seeker);

    controller.dispose();
  });

  testWidgets(
      'Measuring question omits per-landmark circles and Map Layers toggles icons and lines',
      (WidgetTester tester) async {
    final controller = GameController(
      locationService: _FakeLocationService(),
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
    // Matched Measuring shows S1 + single nearest L1 marker + dashed line
    expect(capturedMarkers.length, 2);
    expect(capturedPolylines.length, 1);

    // Also add a draft landmark so we verify All Landmark Icons stays independent
    controller.addDraftMeasuringLandmark(
      const GeoPoint(47.3810, 8.5500),
      label: 'Universitätsspital Zürich',
    );
    await tester.pumpAndSettle();

    // Map Layers & Guides and Center on Mock GPS buttons are removed from the main panel
    expect(find.byTooltip('Map Layers & Guides'), findsNothing);
    expect(find.byTooltip('Center on Mock GPS'), findsNothing);

    // Toggle off Radar & Thermometer Guides and Matched Measuring Landmarks via Settings tab
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();

    final settingsScrollable = find
        .descendant(
          of: find.byType(SettingsTab),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('Radar & Thermometer Guides'),
      200,
      scrollable: settingsScrollable,
    );
    await tester.ensureVisible(find.text('Radar & Thermometer Guides'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Radar & Thermometer Guides'));
    await tester.pumpAndSettle();
    expect(controller.showQuestionLines, isFalse);

    final measuringToggle = find.text('Matched Measuring Landmarks');
    await tester.scrollUntilVisible(
      measuringToggle,
      200,
      scrollable: settingsScrollable,
    );
    await tester.ensureVisible(measuringToggle);
    await tester.pumpAndSettle();
    await tester.tap(measuringToggle);
    await tester.pumpAndSettle();
    expect(controller.showQuestionIcons, isFalse);
    expect(capturedPolylines, isEmpty);
    // All Landmark Icons defaults to OFF, so no landmark preview icons are shown
    expect(controller.showLandmarkPreviewsOnMap, isFalse);
    expect(capturedMarkers, isEmpty);

    // Toggling Landmark Icons ON shows the draft landmark preview independently
    final landmarkToggle = find.text('Landmark Icons');
    await tester.scrollUntilVisible(
      landmarkToggle,
      200,
      scrollable: settingsScrollable,
    );
    await tester.ensureVisible(landmarkToggle);
    await tester.pumpAndSettle();
    await tester.tap(landmarkToggle);
    await tester.pumpAndSettle();
    expect(controller.showLandmarkPreviewsOnMap, isTrue);
    expect(capturedMarkers.length, 1);

    // Toggling Landmark Icons back OFF hides landmark icons again
    await tester.tap(find.text('Landmark Icons'));
    await tester.pumpAndSettle();
    expect(controller.showLandmarkPreviewsOnMap, isFalse);
    expect(capturedMarkers, isEmpty);

    // Verify visual options live in Settings tab with concise titles only (not Debug Menu)
    expect(find.text('Map Visuals & Previews'), findsOneWidget);
    expect(find.text('Radar & Thermometer Guides'), findsOneWidget);
    expect(find.textContaining('Show Radar radii'), findsNothing);
    expect(find.textContaining('nearest matched landmark lines'), findsNothing);
    expect(find.text('Matched Measuring Landmarks'), findsOneWidget);
    expect(find.text('Landmark Icons'), findsOneWidget);
    expect(find.text('Lobby & Sync'), findsNothing);
    expect(find.text('Hide Hider Pin from Seekers'), findsNothing);

    await controller.updateLobbyConfig(
      enabled: true,
      isHost: true,
      debugModeEnabled: true,
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Debug Menu'));
    await tester.pumpAndSettle();
    expect(find.text('Reveal Hider GPS to Seekers'), findsOneWidget);
    expect(find.text('Skip All Timers'), findsOneWidget);
    expect(find.text('Enable Mock GPS'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Landmark Icons'),
      ),
      findsNothing,
    );

    // Enable Mock GPS in Debug Menu -> close sheet -> return to Map tab
    await tester.tap(find.text('Enable Mock GPS'));
    await tester.pumpAndSettle();
    expect(controller.useMockGps, isTrue);
    await tester.tap(find.byIcon(Icons.close).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Map'));
    await tester.pumpAndSettle();

    // No automatic Mock GPS popup banner and no Center on Mock GPS icon in header; bug icon toggles inline controls
    expect(find.byTooltip('Center on Mock GPS'), findsNothing);
    expect(find.text('Center Map'), findsNothing);
    expect(find.byTooltip('Mock GPS Controls'), findsOneWidget);
    await tester.tap(find.byTooltip('Mock GPS Controls'));
    await tester.pumpAndSettle();
    expect(find.text('Center Map'), findsOneWidget);
    expect(find.text('Tap Map'), findsOneWidget);
    expect(find.text('At Center'), findsNothing);
    expect(find.text('500 m'), findsNothing);
    expect(find.text('N'), findsNothing);

    await tester.tap(find.text('Tap Map'));
    await tester.pumpAndSettle();
    expect(controller.activeTool, MapPlacementTool.mockGps);
    controller.cancelPlacement();

    controller.dispose();
  });

  testWidgets(
      'Hider can send automatic question response early from popup or Questions tab',
      (WidgetTester tester) async {
    final controller = GameController(
      locationService: _FakeLocationService(),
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
    expect(find.text('Radar (3.00 km)'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Draw 2, Keep 1'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('•  Draw 2, Keep 1'), findsNothing);
    expect(find.textContaining('Answer: INSIDE  •  Sends in '), findsOneWidget);
    expect(find.textContaining('Send the answer now'), findsNothing);
    // Dismiss popup with Wait (not "Wait 5:00"), then send automatic answer early via Questions tab card
    expect(find.text('Wait 5:00'), findsNothing);
    await tester.tap(find.text('Wait'));
    await tester.pumpAndSettle();
    expect(controller.activeGame.questions.single.isWaitingForAnswer, isTrue);

    await tester.tap(find.text('Questions'));
    await tester.pumpAndSettle();
    // On Questions tab with a pending question, the redundant wait banner is hidden
    expect(find.textContaining('Waiting for answer ('), findsNothing);
    expect(find.text('Send Answer Now'), findsNothing);
    expect(find.text('Answer'), findsOneWidget);
    expect(find.textContaining('Send Answer ('), findsNothing);
    // Cost renders on its own line without leading bullet dot
    expect(find.text('Draw 2, Keep 1'), findsOneWidget);
    // Answer text renders in bold JetLag orange
    final answerRichText = tester.widget<Text>(
      find.textContaining('INSIDE'),
    );
    final firstSpan =
        (answerRichText.textSpan! as TextSpan).children!.first as TextSpan;
    expect(firstSpan.text, 'INSIDE');
    expect(firstSpan.style?.color, JetLagPalette.activeOrange);
    expect(firstSpan.style?.fontWeight, FontWeight.w700);
    await tester.tap(find.text('Answer'));
    await tester.pumpAndSettle();

    final firstQ = controller.activeGame.questions.single as RadarQuestion;
    expect(firstQ.isWaitingForAnswer, isFalse);
    expect(firstQ.isHit, isTrue);

    // 2. While still in Questions tab, a new pending question does NOT trigger the modal popup
    final futureMsInTab =
        DateTime.now().add(const Duration(minutes: 5)).millisecondsSinceEpoch;
    await controller.addRadarQuestion(
      center: const GeoPoint(47.3769, 8.5417),
      radiusMeters: 4000,
      isHit: true,
      answerAvailableAtEpochMs: futureMsInTab,
    );
    await tester.pumpAndSettle();
    expect(find.text('Incoming Question'), findsNothing);
    expect(find.textContaining('Waiting for answer ('), findsNothing);
    expect(find.text('Answer'), findsOneWidget);
    await tester.tap(find.text('Answer'));
    await tester.pumpAndSettle();

    // 3. Switch back to Map tab -> incoming pending question DOES show the modal popup
    await tester.tap(find.text('Map'));
    await tester.pumpAndSettle();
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
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(OutlinedButton, 'Wait'),
      ),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Answer'),
      ),
    );
    await tester.pumpAndSettle();

    final secondQ = controller.activeGame.questions.last as RadarQuestion;
    expect(secondQ.isWaitingForAnswer, isFalse);
    expect(secondQ.isHit, isFalse);

    // 4. If a pending question popup is open and answered externally via push action,
    // the in-app popup auto-dismisses cleanly
    final futureMs3 =
        DateTime.now().add(const Duration(minutes: 5)).millisecondsSinceEpoch;
    await controller.addRadarQuestion(
      center: const GeoPoint(47.3769, 8.5417),
      radiusMeters: 6000,
      isHit: true,
      answerAvailableAtEpochMs: futureMs3,
    );
    await tester.pumpAndSettle();
    expect(find.text('Incoming Question'), findsOneWidget);

    final thirdQId = controller.activeGame.questions.last.id;
    await controller.handleNotificationAction(
      payload: 'pending:$thirdQId',
      actionId: LocalNotificationService.answerQuestionActionId,
    );
    await tester.pumpAndSettle();
    expect(find.text('Incoming Question'), findsNothing);
    expect(controller.activeGame.questions.last.isWaitingForAnswer, isFalse);

    controller.dispose();
  });

  testWidgets(
      'Hider sees Curse Cleared notification dialog when Seekers clear a synced curse',
      (WidgetTester tester) async {
    final roomMessages = <String>[];
    final sharedClient = MockClient((req) async {
      if (req.method == 'POST') {
        roomMessages.add(req.body);
        return http.Response('{"id":"m"}', 200);
      }
      final ndjson = roomMessages
          .asMap()
          .entries
          .map(
            (e) => jsonEncode({
              'event': 'message',
              'time': 5000 + e.key,
              'message': e.value,
            }),
          )
          .join('\n');
      return http.Response(ndjson, 200);
    });

    SharedPreferences.setMockInitialValues({
      'jetlag_default_relay_url_v1': 'https://ntfy.sh',
    });
    final hider = GameController(
      locationService: _FakeLocationService(),
      lobbySyncService: LobbySyncService(client: sharedClient),
    );
    await hider.initialize();
    await hider.setPresetCircleGameArea(const GeoPoint(47.3769, 8.5417), 8000);
    await hider.setRole(PlayerRole.hider);
    await hider.completeSetup();
    await hider.hostLobby(roomCode: 'JET-CRSE');

    await tester.pumpWidget(
      JetLagApp(
        key: const ValueKey('hider_app'),
        controller: hider,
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
            const SizedBox.shrink(),
      ),
    );
    await tester.pumpAndSettle();

    // Hider adds a curse; Seeker joins & clears it
    await hider.addCardFromCatalog(CardCatalog.curses.first);
    expect(hider.activeGame.activeCurses.length, 1);

    // Simulate separate phone storage for Seeker device
    SharedPreferences.setMockInitialValues({
      'jetlag_default_relay_url_v1': 'https://ntfy.sh',
    });
    final seeker = GameController(
      locationService: _FakeLocationService(),
      lobbySyncService: LobbySyncService(client: sharedClient),
    );
    await seeker.initialize();
    await seeker.joinLobbyAndPullSetup('JET-CRSE');
    await seeker.setRole(PlayerRole.seeker);
    await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    expect(seeker.activeGame.activeCurses.length, 1);

    await seeker.clearCurse(seeker.activeGame.activeCurses.single.id);
    expect(seeker.activeGame.activeCurses, isEmpty);

    await hider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    await tester.pumpAndSettle();

    expect(hider.activeGame.activeCurses, isEmpty);
    expect(find.text('Curse Cleared'), findsOneWidget);
    expect(
      find.textContaining('Seekers cleared "Curse of the Ransom Note".'),
      findsOneWidget,
    );
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(hider.pendingClearedCurseAlerts, isEmpty);

    seeker.dispose();
    hider.dispose();
  });

  testWidgets(
      'Matched Measuring Landmarks only matches asked types and renders landmark icons',
      (WidgetTester tester) async {
    final landmarkClient = MockClient((request) async {
      final urlAndBody = '${request.url} ${request.body}';
      if (urlAndBody.contains('aerodrome') ||
          urlAndBody.contains('aeroway')) {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode([
              {
                'name': 'Close Helipad Airport',
                'lat': '47.3772',
                'lon': '8.5425',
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
              'name': 'Zürich Hospital',
              'lat': '47.3810',
              'lon': '8.5500',
            },
          ]),
        ),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });

    final controller = GameController(
      locationService: _FakeLocationService(),
      landmarkService: LandmarkSearchService(client: landmarkClient),
    );
    await controller.initialize();
    controller.setDebugDisableQuestionWait(true);
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      10000,
    );
    await controller.fetchMeasuringLandmarks(
      category: MeasuringCategory.commercialAirport,
      seekerPosition: const GeoPoint(47.3769, 8.5417),
    );
    await controller.fetchMeasuringLandmarks(
      category: MeasuringCategory.hospital,
      seekerPosition: const GeoPoint(47.3769, 8.5417),
    );
    controller.clearDraftMeasuringLandmarks();
    await controller.updateLobbyConfig(
      enabled: true,
      roomCode: 'JET-MAT1',
      hideHiderPinFromSeeker: true,
    );
    await controller.setRole(PlayerRole.seeker);
    await controller.setGroupGpsManual(
      team: PlayerRole.seeker,
      location: const GeoPoint(47.3769, 8.5417),
    );
    await controller.setGroupGpsManual(
      team: PlayerRole.hider,
      location: const GeoPoint(47.3771, 8.5423),
    );
    controller.setDebugRevealHiderToSeeker(true);
    controller.setShowLandmarkPreviewsOnMap(false);
    await controller.completeSetup();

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
          capturedPolylines = polylines;
          return Stack(
            key: const Key('mock_osm_map_stack'),
            children: [
              Container(
                key: const Key('mock_osm_map'),
                color: Colors.grey.shade200,
              ),
              for (final m in markers)
                Positioned(
                  left: 0,
                  top: 0,
                  width: m.width,
                  height: m.height,
                  child: m.child,
                ),
            ],
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    // No Measuring question has been asked yet -> no matched lines or landmark icons
    expect(controller.askedMeasuringCandidateLandmarksForMap, isEmpty);
    expect(capturedPolylines, isEmpty);
    expect(find.byIcon(Icons.local_hospital), findsNothing);
    expect(find.byIcon(Icons.flight), findsNothing);
    expect(find.textContaining('S nearest:'), findsNothing);
    expect(find.textContaining('H nearest:'), findsNothing);

    // Ask a Hospital Measuring question -> only Hospital type is matched & icon shown
    await controller.addMeasuringQuestion(
      seekerPosition: const GeoPoint(47.3769, 8.5417),
      landmarks: const [GeoPoint(47.3810, 8.5500)],
      category: MeasuringCategory.hospital,
      isCloser: true,
    );
    await tester.pumpAndSettle();

    expect(
      controller.askedMeasuringCandidateLandmarksForMap
          .every((lm) => lm.category == MeasuringCategory.hospital),
      isTrue,
    );
    expect(find.byIcon(Icons.local_hospital), findsWidgets);
    expect(find.text('Zürich Hospital'), findsOneWidget);
    expect(find.textContaining('L1'), findsNothing);
    expect(find.byIcon(Icons.flight), findsNothing);
    expect(find.textContaining('H nearest:'), findsOneWidget);
    // Seeker stayed at S1, so no duplicate S nearest line over S1 -> L1
    expect(find.textContaining('S nearest:'), findsNothing);
    expect(capturedPolylines.length, 2); // S1->L1 and H nearest

    // When Seeker moves away from S1, S nearest matches only Hospital (not closer Airport)
    await controller.setGroupGpsManual(
      team: PlayerRole.seeker,
      location: const GeoPoint(47.3700, 8.5417),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('S nearest:'), findsOneWidget);
    expect(find.byIcon(Icons.flight), findsNothing);
    expect(capturedPolylines.length, 3);

    // Ask a Thermometer question (#2) and a Park Measuring question (#3)
    await controller.addThermometerQuestion(
      start: const GeoPoint(47.3769, 8.5417),
      end: const GeoPoint(47.3790, 8.5460),
      isHotter: true,
    );
    await controller.addMeasuringQuestion(
      seekerPosition: const GeoPoint(47.3769, 8.5417),
      landmarks: const [GeoPoint(47.3750, 8.5400)],
      category: MeasuringCategory.park,
      isCloser: false,
    );
    await tester.pumpAndSettle();

    final mapFinder = find.byKey(const Key('mock_osm_map_stack'));
    expect(
      find.descendant(of: mapFinder, matching: find.text('A')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: mapFinder, matching: find.text('B')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: mapFinder,
        matching: find.byIcon(Icons.thermostat),
      ),
      findsNWidgets(2),
    );
    expect(
      find.descendant(of: mapFinder, matching: find.byIcon(Icons.park)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: mapFinder, matching: find.textContaining('L3')),
      findsNothing,
    );

    // Turning All Landmark Icons ON must NOT create a second overlapping icon on matched Hospital
    controller.setShowLandmarkPreviewsOnMap(true);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: mapFinder, matching: find.byIcon(Icons.local_hospital)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: mapFinder, matching: find.byIcon(Icons.flight)),
      findsOneWidget,
    );
    controller.setShowLandmarkPreviewsOnMap(false);
    await tester.pumpAndSettle();

    // Debug Menu stays hidden until Host enables Debug Mode; Undo/Redo live on Questions tab for Seekers
    expect(controller.activeGame.questions.length, 3);
    expect(find.byTooltip('Undo last question'), findsNothing);
    expect(find.byTooltip('Redo question'), findsNothing);
    expect(find.byTooltip('Debug Menu'), findsNothing);

    await tester.tap(find.text('Questions'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Undo last question'), findsOneWidget);
    expect(find.byTooltip('Redo question'), findsOneWidget);
    expect(find.byTooltip('Debug Menu'), findsNothing);

    await controller.updateLobbyConfig(
      enabled: true,
      isHost: true,
      debugModeEnabled: true,
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Undo last question'), findsOneWidget);
    expect(find.byTooltip('Redo question'), findsOneWidget);
    expect(find.byTooltip('Debug Menu'), findsOneWidget);

    await tester.tap(find.byTooltip('Undo last question'));
    await tester.pumpAndSettle();
    expect(controller.activeGame.questions.length, 2);
    expect(controller.canRedoQuestion, isTrue);

    await tester.tap(find.text('Map'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: mapFinder, matching: find.byIcon(Icons.park)),
      findsNothing,
    );

    await tester.tap(find.text('Questions'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Redo question'));
    await tester.pumpAndSettle();
    expect(controller.activeGame.questions.length, 3);
    expect(controller.canRedoQuestion, isFalse);

    await tester.tap(find.text('Map'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: mapFinder, matching: find.byIcon(Icons.park)),
      findsOneWidget,
    );

    // Undo all 3 questions in Questions tab -> Redo remains visible/enabled so even the last question can be restored
    await tester.tap(find.text('Questions'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byTooltip('Undo last question'));
      await tester.pumpAndSettle();
    }
    expect(controller.activeGame.questions, isEmpty);
    expect(controller.canRedoQuestion, isTrue);
    await tester.tap(find.byTooltip('Redo question'));
    await tester.pumpAndSettle();
    expect(controller.activeGame.questions.length, 1);

    // Open Debug Menu and verify the styled Group GPS cards
    await tester.tap(find.byTooltip('Debug Menu'));
    await tester.pumpAndSettle();
    expect(find.text('Team Group GPS Debug'), findsOneWidget);
    expect(find.text('Seeker Group GPS'), findsOneWidget);
    expect(find.text('Hider Group GPS'), findsOneWidget);
    expect(find.text('Use Mock'), findsNWidgets(2));
    expect(find.text('Pick Map'), findsNWidgets(2));
    expect(find.text('GPS'), findsNWidgets(2));
    expect(find.text('Your Role'), findsOneWidget);
    expect(find.text('Select Role'), findsOneWidget);
    expect(find.text('Mock -> Seeker'), findsNothing);
    expect(find.text('Pick Seeker Map'), findsNothing);

    final debugSelectRole = find.text('Select Role');
    await tester.ensureVisible(debugSelectRole);
    await tester.pumpAndSettle();
    await tester.tap(debugSelectRole);
    await tester.pumpAndSettle();
    expect(controller.activeGame.role, PlayerRole.hider);
    Navigator.of(tester.element(find.text('Team Group GPS Debug'))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Radar'), findsNothing);
    expect(find.text('Thermo'), findsNothing);
    expect(find.text('Measure'), findsNothing);
    expect(find.text('Matching'), findsNothing);

    controller.dispose();
  });

  testWidgets('Lobby onboarding flow routes Host/Join -> Host Game Setup -> Lobby Room -> Start Game',
      (WidgetTester tester) async {
    final controller = GameController(
      locationService: _FakeLocationService(),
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
        }) =>
            const SizedBox.shrink(),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Starts directly on Host or Join a Lobby (Solo, Import/Export, Saved Games, and Debug Menu hidden)
    expect(find.text('Jet Lag: Hide & Seek'), findsOneWidget);
    expect(find.text('Host or Join a Lobby?'), findsNothing);
    expect(find.text('Import Saved Setup (.json)'), findsNothing);
    expect(find.byTooltip('Import Game (.json)'), findsNothing);
    expect(find.byTooltip('Saved Games'), findsNothing);
    expect(find.byTooltip('Debug Menu'), findsNothing);
    expect(find.text('Solo'), findsNothing);
    expect(find.text('Host Lobby'), findsOneWidget);
    expect(find.text('Join Lobby'), findsOneWidget);

    // 2. Tapping Join opens Join Lobby page without mutating active game state, Back returns to Host/Join
    await tester.tap(find.text('Join Lobby'));
    await tester.pumpAndSettle();
    expect(find.text('Join Lobby'), findsOneWidget);
    expect(find.text('Join & Pull Setup'), findsOneWidget);
    expect(controller.lobby.isHost, isFalse);

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Jet Lag: Hide & Seek'), findsOneWidget);
    expect(find.text('Host or Join a Lobby?'), findsNothing);

    // 3. Tapping Host opens Game Setup directly (before Lobby Waiting Room)
    await tester.tap(find.text('Host Lobby'));
    await tester.pumpAndSettle();
    expect(find.text('Game Setup'), findsOneWidget);
    expect(find.text('Select Cities'), findsOneWidget);
    expect(find.text('Open Lobby'), findsOneWidget);
    expect(controller.lobby.enabled, isTrue);
    expect(controller.lobby.isHost, isTrue);

    // Hiding Time (min) and Hiding Zone Radius (m) appear for every scale,
    // auto-inserting preset values when switching Small/Medium/Large (no Custom scale).
    await tester.scrollUntilVisible(
      find.text('Large'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Custom'), findsNothing);
    expect(find.text('Hiding Time'), findsOneWidget);
    expect(find.text('Hiding Zone Radius'), findsOneWidget);
    await tester.tap(find.text('Large'));
    await tester.pumpAndSettle();
    expect(controller.activeGame.size, GameSize.large);
    expect(controller.activeGame.effectiveHidingPeriodMinutes, 180);
    expect(controller.activeGame.effectiveHidingZoneRadiusMeters, 1000);
    await tester.tap(find.text('Small'));
    await tester.pumpAndSettle();
    expect(controller.activeGame.size, GameSize.small);
    expect(controller.activeGame.effectiveHidingPeriodMinutes, 30);
    expect(controller.activeGame.effectiveHidingZoneRadiusMeters, 400);
    await tester.enterText(
      find.byKey(const Key('setup_hiding_time_field')),
      '45',
    );
    await tester.enterText(
      find.byKey(const Key('setup_hiding_zone_radius_field')),
      '750',
    );
    await tester.pumpAndSettle();
    expect(controller.activeGame.size, GameSize.small);
    expect(controller.activeGame.effectiveHidingPeriodMinutes, 45);
    expect(controller.activeGame.effectiveHidingZoneRadiusMeters, 750);

    // Cannot lock setup & open lobby while 0 train stations are loaded
    expect(find.textContaining('at least 1 train station'), findsOneWidget);
    await tester.tap(find.text('Open Lobby'));
    await tester.pumpAndSettle();
    expect(controller.phase, GamePhase.setup);
    expect(controller.isSetupLocked, isFalse);

    // Load train stations in Game Setup so Hider can pick a legal station zone
    await controller.setStationSourceMode(StationSourceMode.custom);
    await controller.importCustomStationsFromText(
      'Zurich HB, 47.3779, 8.5402\n'
      'Oerlikon, 47.4115, 8.5441',
    );
    await tester.pumpAndSettle();

    // 4. Lock Setup & Open Lobby enters the Lobby Waiting Room with Team Roster
    await tester.tap(find.text('Open Lobby'));
    await tester.pumpAndSettle();
    expect(controller.isSetupLocked, isTrue);
    expect(controller.phase, GamePhase.lobby);
    expect(
      RegExp(r'^[A-HJ-NP-Z2-9]{10}$').hasMatch(controller.lobby.roomCode),
      isTrue,
    );
    expect(find.text('Lobby'), findsOneWidget);
    expect(find.text('Locked Game Setup'), findsNothing);
    expect(find.byIcon(Icons.lock_outline), findsNothing);
    expect(find.text(controller.activeGame.name), findsOneWidget);
    expect(find.textContaining('districts'), findsNothing);
    expect(find.byIcon(Icons.qr_code_2), findsOneWidget);
    expect(find.text('Multiplayer Lobby & 2-Group GPS'), findsNothing);
    expect(find.text('Host & Publish'), findsNothing);
    expect(find.byTooltip('Generate New Room Code'), findsOneWidget);
    expect(find.text('Start Game'), findsOneWidget);

    // Pick Hider inside the separate Teams & Leaderboard panel, then Start Game
    await tester.scrollUntilVisible(
      find.text('Join Hiders'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Hider Team (0)'), findsOneWidget);
    expect(find.text('Seeker Team (1)'), findsOneWidget);
    await tester.tap(find.text('Join Hiders'));
    await tester.pumpAndSettle();
    expect(find.text('Hider Team (1)'), findsOneWidget);
    expect(find.text('Zone Picker'), findsOneWidget);

    // 5. Start Game button is red -> Hiding Timer -> Hiding Zone selection (train stations only) -> Confirm -> live Map
    final startGameBtn = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('Start Game'),
        matching: find.byType(FilledButton),
      ),
    );
    expect(
      startGameBtn.style?.backgroundColor?.resolve(<WidgetState>{}),
      Colors.red.shade700,
    );
    await tester.tap(find.text('Start Game'));
    await tester.pumpAndSettle();
    expect(find.text('Start Game?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller.phase, GamePhase.lobby);

    await tester.tap(find.text('Start Game'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Start Game'),
      ),
    );
    await tester.pump();
    expect(controller.phase, GamePhase.hiding);
    expect(controller.isTeamsLocked, isTrue);
    expect(find.byTooltip('Main Menu'), findsOneWidget);
    expect(find.byKey(const Key('hiding_period_banner')), findsOneWidget);
    expect(find.textContaining('Hiding Timer:'), findsOneWidget);
    // Skip? button is only visible when Debug Mode is enabled
    expect(find.text('Skip?'), findsNothing);

    await controller.updateLobbyConfig(debugModeEnabled: true);
    await tester.pumpAndSettle();
    expect(find.text('Skip?'), findsOneWidget);

    // Skip? confirmation dialog: Cancel stays in hiding; Skip Timer advances to selectingZone
    await tester.tap(find.text('Skip?'));
    await tester.pumpAndSettle();
    expect(find.text('Skip Hiding Timer?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller.phase, GamePhase.hiding);

    await tester.tap(find.text('Skip?'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Skip Timer'));
    await tester.pumpAndSettle();
    expect(controller.phase, GamePhase.selectingZone);
    expect(find.byTooltip('Main Menu'), findsOneWidget);
    expect(find.text('Select Hiding Zone'), findsOneWidget);
    expect(find.text('Use Current GPS'), findsNothing);
    final stationDropdown = find.text('Pick a train station');
    await tester.scrollUntilVisible(
      stationDropdown,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(stationDropdown);
    await tester.pumpAndSettle();
    await tester.tap(stationDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Zurich HB').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm Hiding Zone'));
    await tester.pumpAndSettle();

    expect(controller.phase, GamePhase.playing);
    expect(find.byTooltip('Main Menu'), findsOneWidget);
    expect(find.byTooltip('Game Setup (Region & Stations)'), findsNothing);
    expect(find.byIcon(Icons.tune), findsNothing);
    expect(find.text('Radar'), findsNothing); // Hider cannot ask questions
    await controller.setRole(PlayerRole.seeker);
    expect(controller.activeGame.role, PlayerRole.hider);
    await controller.setRole(PlayerRole.seeker, forceDebug: true);
    await tester.pumpAndSettle();
    expect(find.text('Radar'), findsOneWidget);
    expect(find.text('Measure'), findsOneWidget);
    expect(find.text('Matching'), findsOneWidget);

    await tester.tap(find.text('Matching'));
    await tester.pumpAndSettle();
    expect(find.text('Matching Question'), findsOneWidget);
    // Transit & Landmarks (Train Station) have loaded station data; District (no districts) is omitted
    expect(find.text('Transit'), findsOneWidget);
    expect(find.text('District'), findsNothing);
    expect(find.text('Landmarks'), findsOneWidget);
    await tester.tap(find.text('Landmarks'));
    await tester.pumpAndSettle();
    expect(find.text('Matching: Landmarks'), findsOneWidget);
    // Only Train Station has loaded data; unloaded Hospital is hidden
    expect(find.text('Hospital'), findsNothing);
    expect(find.text('SAME'), findsNothing);
    expect(find.text('DIFFERENT'), findsNothing);
    await tester.tap(find.byTooltip('Back to Categories'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Transit'));
    await tester.pumpAndSettle();
    expect(find.text('Matching: Transit'), findsOneWidget);
    // Commercial Airport is omitted when no airports were loaded; Station Name Length is selected
    expect(find.text('Commercial Airport'), findsNothing);
    expect(find.text('Station Name Length'), findsOneWidget);
    await tester.tap(find.byTooltip('Back to Categories'));
    await tester.pumpAndSettle();
    expect(find.text('Close'), findsNothing);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    // 6. Return to Home Screen is removed from Settings; top banner Main Menu keeps game locked & resumable
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Return to Home Screen'), findsNothing);
    expect(find.text('Session & Mode'), findsNothing);

    await tester.tap(find.byTooltip('Main Menu'));
    await tester.pumpAndSettle();
    expect(find.text('Return to Main Menu?'), findsOneWidget);
    await tester.tap(find.text('Main Menu').last);
    await tester.pumpAndSettle();

    expect(find.text('Jet Lag: Hide & Seek'), findsOneWidget);
    expect(find.text('Host or Join a Lobby?'), findsNothing);
    expect(find.textContaining('Resume:'), findsOneWidget);
    expect(controller.isSetupLocked, isTrue);
    expect(controller.lobby.enabled, isTrue);
    expect(controller.lobby.isHost, isTrue);

    controller.dispose();
  });

  testWidgets('Lobby shows End round for both Seekers and Hiders with confirmation dialog and returns to Round 2 Lobby',
      (WidgetTester tester) async {
    final controller = GameController(
      locationService: _FakeLocationService(),
    );
    await controller.initialize();
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      10000,
    );
    await controller.setStationSourceMode(StationSourceMode.custom);
    await controller.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
    await controller.updateLobbyConfig(playerName: 'Alice');
    await controller.setRole(PlayerRole.hider);
    await controller.finishHostSetupAndOpenLobby(
      roomCode: 'JET-RND1',
      publishSetup: false,
    );
    await controller.startGameFromLobby();
    await controller.completeHidingTimerNow();
    await controller.confirmHidingZoneAndStartPlaying(
      station: const GeoPoint(47.3779, 8.5402),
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
        }) =>
            const SizedBox.shrink(),
      ),
    );
    await tester.pumpAndSettle();

    // Neither Seeker nor Hider sees Round Over / End round in Settings anymore
    await controller.setRole(PlayerRole.seeker, forceDebug: true);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Round Over'), findsNothing);
    expect(find.text('End round'), findsNothing);

    await controller.setRole(PlayerRole.hider, forceDebug: true);
    await tester.pumpAndSettle();
    expect(find.text('Round Over'), findsNothing);
    expect(find.text('End round'), findsNothing);

    // Seekers and Hiders both see side-by-side Leave Lobby (left) and End round (right) stretching to the middle
    await controller.setRole(PlayerRole.seeker, forceDebug: true);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Lobby & Group GPS'));
    await tester.pumpAndSettle();
    final endRoundBtn = find.byKey(const Key('lobby_end_round_btn'));
    final leaveBtn = find.byKey(const Key('lobby_leave_btn'));
    await tester.scrollUntilVisible(
      endRoundBtn,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    expect(endRoundBtn, findsOneWidget);
    expect(leaveBtn, findsOneWidget);
    expect(find.text('End round'), findsOneWidget);
    expect(find.text('Leave Lobby'), findsOneWidget);
    final leaveRect = tester.getRect(leaveBtn);
    final endRoundRect = tester.getRect(endRoundBtn);
    expect(leaveRect.left, lessThan(endRoundRect.left));
    expect((leaveRect.width - endRoundRect.width).abs(), lessThan(2));
    expect((leaveRect.center.dy - endRoundRect.center.dy).abs(), lessThan(4));

    // Switch to Hider -> still sees End round, Cancel stays in Round 1, Confirm opens Add time bonus
    await controller.setRole(PlayerRole.hider, forceDebug: true);
    await tester.pumpAndSettle();
    expect(endRoundBtn, findsOneWidget);

    await tester.tap(endRoundBtn);
    await tester.pumpAndSettle();
    expect(find.text('End Round 1?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller.phase, GamePhase.playing);
    expect(controller.roundNumber, 1);

    await tester.tap(endRoundBtn);
    await tester.pumpAndSettle();
    final cancelCenter = tester.getCenter(find.text('Cancel'));
    final confirmFinder = find.text('Confirm');
    expect(confirmFinder, findsOneWidget);
    final confirmCenter = tester.getCenter(confirmFinder);
    expect(cancelCenter.dx, lessThan(confirmCenter.dx));
    expect((cancelCenter.dy - confirmCenter.dy).abs(), lessThan(4));
    await tester.tap(confirmFinder);
    await tester.pumpAndSettle();

    expect(find.text('Add time bonus'), findsOneWidget);
    expect(controller.phase, GamePhase.endingRound);
    expect(find.text('#1'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '5');
    await tester.pump();
    expect(find.textContaining('05:'), findsAtLeastNWidgets(1));
    await tester.tap(find.text('Finish Round'));
    await tester.pumpAndSettle();

    expect(controller.phase, GamePhase.lobby);
    expect(controller.roundNumber, 2);
    expect(controller.roundHistory.single.durationSeconds, greaterThanOrEqualTo(300));
    expect(controller.isSetupLocked, isTrue);
    expect(controller.isTeamsLocked, isFalse);
    expect(controller.activeGame.hidingStation, isNull);
    expect(find.text('Start Round 2'), findsOneWidget);
    expect(find.textContaining('hiding timer starts first'), findsNothing);
    expect(find.textContaining('Assign at least 1 Hider above'), findsNothing);
    expect(find.textContaining('waiting for Host to start'), findsNothing);

    controller.dispose();
  });

  testWidgets('Hiders cannot clear curses and Debug Mode is a Host-only lobby option',
      (WidgetTester tester) async {
    final controller = GameController(
      locationService: _FakeLocationService(),
    );
    await controller.initialize();
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      10000,
    );
    await controller.setStationSourceMode(StationSourceMode.custom);
    await controller.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
    await controller.setRole(PlayerRole.hider);
    await controller.finishHostSetupAndOpenLobby(
      roomCode: 'JET-CDBG',
      publishSetup: false,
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
        }) =>
            const SizedBox.shrink(),
      ),
    );
    await tester.pumpAndSettle();

    // Debug Menu is hidden by default; Debug Mode lives in Settings (not Lobby) for the Host
    expect(find.byTooltip('Debug Menu'), findsNothing);
    expect(find.text('Debug Mode'), findsNothing);

    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    final debugSwitch = find.text('Debug Mode');
    await tester.scrollUntilVisible(
      debugSwitch,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(debugSwitch);
    await tester.pumpAndSettle();
    expect(debugSwitch, findsOneWidget);

    // Turning Debug Mode ON reveals Debug Menu for everyone
    await tester.tap(debugSwitch);
    await tester.pumpAndSettle();
    expect(controller.isDebugModeEnabled, isTrue);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byTooltip('Debug Menu'), findsOneWidget);

    // Non-host guest does not see the Debug Mode toggle in Settings, but sees Debug Menu when enabled
    await controller.updateLobbyConfig(isHost: false);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Debug Menu'), findsOneWidget);
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Debug Mode'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();

    // Enter playing phase as Hider and add a curse -> Hider sees no Clear button
    await controller.updateLobbyConfig(isHost: true);
    await controller.startGameFromLobby();
    await controller.completeHidingTimerNow();
    await controller.confirmHidingZoneAndStartPlaying(
      station: const GeoPoint(47.3779, 8.5402),
    );
    await controller.addCardFromCatalog(CardCatalog.curses.first);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Curses'));
    await tester.pumpAndSettle();
    expect(find.text('Curse of the Ransom Note'), findsOneWidget);
    expect(find.text('Clear'), findsNothing);
    expect(find.text('Only Seekers can clear active curses.'), findsNothing);

    // Seeker sees Clear button and can clear the curse
    await controller.setRole(PlayerRole.seeker, forceDebug: true);
    await tester.pumpAndSettle();
    expect(find.text('Clear'), findsOneWidget);
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    expect(controller.activeGame.activeCurses, isEmpty);

    controller.dispose();
  });

  testWidgets(
      'Matching Transit supports Commercial Airport and Station Name Length with closest station letter count',
      (WidgetTester tester) async {
    final mockLandmarkClient = MockClient((request) async {
      if (request.url.queryParameters['q'] == '[aeroway=aerodrome]') {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode([
              {
                'name': 'Zurich Airport',
                'lat': '47.4582',
                'lon': '8.5555',
              },
              {
                'name': 'Dübendorf Air Base',
                'lat': '47.3986',
                'lon': '8.6481',
              },
            ]),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response('[]', 200);
    });

    final controller = GameController(
      locationService: _FakeLocationService(),
      landmarkService: LandmarkSearchService(client: mockLandmarkClient),
    );
    await controller.initialize();
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.40, 8.55),
      20000,
    );
    await controller.setStationSourceMode(StationSourceMode.custom);
    await controller.importCustomStationsFromText(
      'Zurich HB, 47.3779, 8.5402\n'
      'Oerlikon, 47.4115, 8.5441\n'
      'Alt-Stett, 47.3915, 8.4889',
    );
    await controller.preloadLandmarkCategories(
      [MeasuringCategory.commercialAirport],
    );
    await controller.completeSetup();
    await controller.updateLobbyConfig(enabled: true, roomCode: 'JET-TRNS');
    controller.setDebugDisableQuestionWait(true);
    await controller.setGroupGpsManual(
      team: PlayerRole.seeker,
      location: const GeoPoint(47.3780, 8.5405), // nearest: Zurich HB (9)
    );
    await controller.setGroupGpsManual(
      team: PlayerRole.hider,
      location: const GeoPoint(47.4112, 8.5440), // nearest: Oerlikon (8)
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
        }) =>
            Container(key: const Key('mock_osm_map')),
      ),
    );
    await tester.pumpAndSettle();

    // Open Matching -> Landmarks first to verify no manual pin adding button
    await tester.tap(find.text('Matching'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Landmarks'));
    await tester.pumpAndSettle();
    expect(find.text('Matching: Landmarks'), findsOneWidget);
    expect(find.text('Tap Map to Add'), findsNothing);
    await tester.tap(find.byTooltip('Back to Categories'));
    await tester.pumpAndSettle();

    // Open Matching -> Transit (uses dropdown menu & no manual pin adding)
    await tester.tap(find.text('Transit'));
    await tester.pumpAndSettle();

    expect(find.text('Matching: Transit'), findsOneWidget);
    expect(find.text('Transit Category'), findsOneWidget);
    expect(find.text('Commercial Airport'), findsOneWidget);
    expect(find.text('Tap Map to Add'), findsNothing);
    expect(find.text('Transit Line'), findsNothing);
    expect(find.text('Street or Path'), findsNothing);
    expect(
      find.textContaining('Seeker nearest Commercial Airport:'),
      findsOneWidget,
    );

    // Switch to Station Name Length via dropdown
    await tester.tap(find.text('Commercial Airport'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Station Name Length').last);
    await tester.pumpAndSettle();

    expect(find.textContaining('Nearest Station: Zurich HB'), findsOneWidget);
    expect(find.text('Name length: 9'), findsOneWidget);
    expect(find.text('2/3 stations with 9 letters'), findsOneWidget);

    // Map preview button sits below the text as a bordered pill button
    final nearestStationRect = tester.getRect(
      find.textContaining('Nearest Station: Zurich HB'),
    );
    expect(
      find.descendant(
        of: find.byType(QuestionMapPreviewButton),
        matching: find.byType(OutlinedButton),
      ),
      findsOneWidget,
    );
    final previewBtnRect = tester.getRect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Map'),
      ),
    );
    expect(previewBtnRect.top, greaterThanOrEqualTo(nearestStationRect.bottom));

    // Going back to categories does not leave Transit marked as selected
    await tester.tap(find.byTooltip('Back to Categories'));
    await tester.pumpAndSettle();
    final transitCard = tester.widget<Card>(
      find.ancestor(of: find.text('Transit'), matching: find.byType(Card)).first,
    );
    final transitShape = transitCard.shape! as RoundedRectangleBorder;
    expect(
      transitShape.side.color,
      isNot(Theme.of(tester.element(find.text('Transit'))).colorScheme.primary),
    );
    await tester.tap(find.text('Transit'));
    await tester.pumpAndSettle();

    // Must confirm at station & off transit before sending (no distance block)
    expect(
      find.text('I am at Zurich HB and off transit'),
      findsOneWidget,
    );
    await tester.tap(find.text('Send Question'));
    await tester.pumpAndSettle();
    expect(controller.activeGame.questions, isEmpty);

    // Confirm at station & off transit -> Send succeeds (Oerlikon 8 != 9 -> NO)
    await tester.tap(find.text('I am at Zurich HB and off transit'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Send Question'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send Question'));
    await tester.pumpAndSettle();

    expect(controller.activeGame.questions.length, 1);
    final q = controller.activeGame.questions.single as MatchingQuestion;
    expect(q.isStationNameLength, isTrue);
    expect(q.targetStationNameLength, 9);
    expect(q.isSame, isFalse);

    // Clear SnackBar before tapping Matching again
    ScaffoldMessenger.of(tester.element(find.text('Matching'))).clearSnackBars();
    await tester.pumpAndSettle();

    // Reopen Matching -> Transit -> Commercial Airport and send it too
    await tester.tap(find.text('Matching'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Transit'));
    await tester.pumpAndSettle();
    final sendBtn = find.text('Send Question');
    await tester.scrollUntilVisible(
      sendBtn,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.ensureVisible(sendBtn);
    await tester.pumpAndSettle();
    await tester.tap(sendBtn);
    await tester.pumpAndSettle();

    expect(controller.activeGame.questions.length, 2);
    final airportQ = controller.activeGame.questions.last as MatchingQuestion;
    expect(airportQ.isStationNameLength, isFalse);
    expect(airportQ.category, MeasuringCategory.commercialAirport);

    controller.dispose();
  });

  testWidgets(
      'GameSize presets adjust Thermometer list and Custom opens dedicated Configure Questions page',
      (WidgetTester tester) async {
    final controller = GameController(locationService: _FakeLocationService());
    await controller.initialize();
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      15000,
    );
    await controller.setStationSourceMode(StationSourceMode.custom);
    await controller.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');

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

    await tester.tap(find.text('Host Lobby'));
    await tester.pumpAndSettle();

    // Configure Questions button is shown for every scale (Small/Medium/Large), no Custom scale
    await tester.scrollUntilVisible(
      find.textContaining('Configure Questions'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Custom'), findsNothing);
    expect(find.textContaining('Configure Questions'), findsOneWidget);
    expect(find.text('80.0 km (50 mi)'), findsNothing);

    // Open dedicated Configure Questions page
    await tester.tap(find.textContaining('Configure Questions'));
    await tester.pumpAndSettle();
    expect(find.text('Configure Questions'), findsOneWidget);
    expect(find.text('Small Preset'), findsOneWidget);
    expect(find.text('Large Preset'), findsOneWidget);

    // Apply Small Preset -> disables 16 km and 80 km Thermometer
    expect(find.text('Free Distance'), findsNothing);
    await tester.tap(find.text('Small Preset'));
    await tester.pumpAndSettle();
    expect(controller.activeGame.enabledThermometerPresetsMeters, [800, 5000]);

    // Verify Photo question requirements are explained in Configure Questions
    await tester.scrollUntilVisible(
      find.text(PhotoCategory.aTree.label),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text(PhotoCategory.aTree.specification), findsOneWidget);

    // Disable Measuring category entirely via its master switch
    await controller.setCustomQuestionTypeEnabled(QuestionType.measuring, false);
    await tester.pumpAndSettle();

    // Navigate back to Game Setup and verify count updated
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(
      find.textContaining(
        'Configure Questions (${controller.activeGame.enabledQuestionCount}/${QuestionCatalog.items.length} enabled)',
      ),
      findsOneWidget,
    );

    // Enter playing phase as Seeker -> Measure button is hidden, Thermo only shows Small distances
    await controller.completeSetup();
    await controller.setRole(PlayerRole.seeker, forceDebug: true);
    await tester.pumpAndSettle();

    expect(find.text('Radar'), findsOneWidget);
    expect(find.text('Thermo'), findsOneWidget);
    expect(find.text('Measure'), findsNothing);
    expect(find.text('Matching'), findsOneWidget);

    await tester.tap(find.text('Thermo'));
    await tester.pumpAndSettle();
    expect(find.text('800 m'), findsOneWidget);
    expect(find.text('5.00 km'), findsOneWidget);
    expect(find.text('16.0 km'), findsNothing);
    expect(find.text('80.0 km'), findsNothing);
    expect(find.text('Free'), findsNothing);

    controller.dispose();
  });

  testWidgets(
      'Tentacles hidden in Small, available in Medium, and answers Place Name or Not in range',
      (WidgetTester tester) async {
    final mockLandmarkClient = MockClient((request) async {
      if (request.url.queryParameters['q'] == '[tourism=museum]') {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode([
              {
                'name': 'Kunsthaus',
                'lat': '47.3703',
                'lon': '8.5482',
              },
              {
                'name': 'Landesmuseum',
                'lat': '47.3790',
                'lon': '8.5407',
              },
            ]),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response('[]', 200);
    });

    final controller = GameController(
      locationService: _FakeLocationService(),
      landmarkService: LandmarkSearchService(client: mockLandmarkClient),
    );
    await controller.initialize();
    await controller.setGameSize(GameSize.small);
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      15000,
    );
    await controller.setStationSourceMode(StationSourceMode.custom);
    await controller.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
    await controller.preloadLandmarkCategories([MeasuringCategory.museum]);
    await controller.completeSetup();
    await controller.updateLobbyConfig(enabled: true, roomCode: 'JET-TNUI');
    controller.setDebugDisableQuestionWait(true);
    await controller.setGroupGpsManual(
      team: PlayerRole.seeker,
      location: const GeoPoint(47.3769, 8.5417),
    );
    await controller.setGroupGpsManual(
      team: PlayerRole.hider,
      location: const GeoPoint(47.3705, 8.5480), // near Kunsthaus (< 1.6 km)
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
        }) =>
            Container(key: const Key('mock_osm_map')),
      ),
    );
    await tester.pumpAndSettle();

    // Small game hides Tentacles button
    expect(find.text('Tentacles'), findsNothing);

    // Switch to a Medium game -> Tentacles button appears
    await controller.createGame(name: 'Med Game', size: GameSize.medium);
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      15000,
    );
    await controller.setStationSourceMode(StationSourceMode.custom);
    await controller.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
    await controller.preloadLandmarkCategories([MeasuringCategory.museum]);
    await controller.completeSetup();
    await controller.updateLobbyConfig(enabled: true, roomCode: 'JET-TNM2');
    controller.setDebugDisableQuestionWait(true);
    await controller.setGroupGpsManual(
      team: PlayerRole.seeker,
      location: const GeoPoint(47.3769, 8.5417),
    );
    await controller.setGroupGpsManual(
      team: PlayerRole.hider,
      location: const GeoPoint(47.3705, 8.5480),
    );
    await tester.pumpAndSettle();

    expect(find.text('Tentacles'), findsOneWidget);
    await tester.tap(find.text('Tentacles'));
    await tester.pumpAndSettle();

    expect(find.text('Tentacles Question'), findsOneWidget);
    expect(find.text('Museums (1.60 km)'), findsOneWidget);
    expect(find.textContaining('2 museums within 1.60 km'), findsOneWidget);
    final tentacleChips = tester
        .widgetList<QuestionDistanceChip>(find.byType(QuestionDistanceChip))
        .toList();
    expect(tentacleChips.length, 2);
    expect(
      tentacleChips[0].distanceMeters!,
      lessThanOrEqualTo(tentacleChips[1].distanceMeters!),
    );
    final tentaclesSummaryRect = tester.getRect(
      find.textContaining('2 museums within 1.60 km'),
    );
    final tentaclesMapRect = tester.getRect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Map'),
      ),
    );
    expect(
      tentaclesMapRect.top,
      greaterThanOrEqualTo(tentaclesSummaryRect.bottom),
    );

    // Send -> answers Kunsthaus
    await tester.tap(find.text('Send Question'));
    await tester.pumpAndSettle();
    expect(controller.activeGame.questions.length, 1);
    final q1 = controller.activeGame.questions.single as TentacleQuestion;
    expect(q1.answerLabel, 'Kunsthaus');

    // Move Hider outside 1.6 km and send again -> answers "Not in range"
    ScaffoldMessenger.of(tester.element(find.text('Tentacles'))).clearSnackBars();
    await controller.setGroupGpsManual(
      team: PlayerRole.hider,
      location: const GeoPoint(47.4200, 8.5417),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tentacles'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send Question'));
    await tester.pumpAndSettle();

    expect(controller.activeGame.questions.length, 2);
    final q2 = controller.activeGame.questions.last as TentacleQuestion;
    expect(q2.answerLabel, 'Not in range');

    controller.dispose();
  });

  testWidgets(
      'Seeker sees Answer Arrived in-app popup dialog when a pending question is answered',
      (WidgetTester tester) async {
    final controller = GameController(
      locationService: _FakeLocationService(),
    );
    await controller.initialize();
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      10000,
    );
    await controller.setRole(PlayerRole.seeker);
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

    await controller.addRadarQuestion(
      center: const GeoPoint(47.3769, 8.5417),
      radiusMeters: 2000,
      isHit: true,
      answerAvailableAtEpochMs: DateTime.now()
          .add(const Duration(minutes: 5))
          .millisecondsSinceEpoch,
    );
    await tester.pumpAndSettle();
    expect(find.text('Answer Arrived'), findsNothing);

    await controller.revealPendingQuestionAnswersNow();
    await tester.pumpAndSettle();

    expect(find.text('Answer Arrived'), findsOneWidget);
    expect(find.textContaining('Radar (2.00 km)'), findsOneWidget);
    expect(find.text('Answer: INSIDE'), findsOneWidget);
    expect(find.textContaining('The map has been updated'), findsNothing);
    // Answer popup only has an OK button (no Questions shortcut button)
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Questions'),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('OK'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Answer Arrived'), findsNothing);

    controller.dispose();
  });

  testWidgets(
      'Accidental Host or Join tap from Main Menu preserves running game until Open Lobby',
      (WidgetTester tester) async {
    final controller = GameController(
      locationService: _FakeLocationService(),
    );
    await controller.initialize();
    await controller.renameActiveGame('Active Zurich Run');
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      8000,
    );
    await controller.setStationSourceMode(StationSourceMode.custom);
    await controller.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
    await controller.completeSetup();
    final runningGameId = controller.activeGame.id;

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

    // Return to Main Menu -> Resume card is visible
    await tester.tap(find.byTooltip('Main Menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Main Menu'));
    await tester.pumpAndSettle();
    expect(find.text('Resume: Active Zurich Run'), findsOneWidget);

    // Tap Host Lobby by accident -> see Open Lobby button -> tap Back -> running game intact
    await tester.tap(find.text('Host Lobby'));
    await tester.pumpAndSettle();
    expect(find.text('Open Lobby'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();

    expect(controller.activeGame.id, runningGameId);
    expect(controller.activeGame.phase, GamePhase.playing);
    expect(find.text('Resume: Active Zurich Run'), findsOneWidget);

    // Tap Join Lobby by accident -> tap Back -> running game still intact
    await tester.ensureVisible(find.text('Join Lobby'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Join Lobby'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();

    expect(controller.activeGame.id, runningGameId);
    expect(controller.activeGame.phase, GamePhase.playing);
    expect(find.text('Resume: Active Zurich Run'), findsOneWidget);

    // Tap Host Lobby -> add a station -> tap Open Lobby -> confirmation dialog asks before aborting running game
    await tester.tap(find.text('Host Lobby'));
    await tester.pumpAndSettle();
    await controller.setStationSourceMode(StationSourceMode.custom);
    await controller.importCustomStationsFromText('Bern, 46.9480, 7.4474');
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Lobby'));
    await tester.pumpAndSettle();
    expect(find.text('Abort current game?'), findsOneWidget);
    expect(find.textContaining('Active Zurich Run'), findsOneWidget);

    // Cancelling keeps us in setup and leaves the running game stashed & intact
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Abort current game?'), findsNothing);
    expect(controller.hasStashedRunningGame, isTrue);

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(controller.activeGame.id, runningGameId);
    expect(controller.activeGame.phase, GamePhase.playing);
    expect(find.text('Resume: Active Zurich Run'), findsOneWidget);

    // Confirming "Open Lobby" in the dialog commits the new lobby
    await tester.tap(find.text('Host Lobby'));
    await tester.pumpAndSettle();
    await controller.setStationSourceMode(StationSourceMode.custom);
    await controller.importCustomStationsFromText('Bern, 46.9480, 7.4474');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open Lobby'));
    await tester.pumpAndSettle();
    expect(find.text('Abort current game?'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Open Lobby'),
      ),
    );
    await tester.pumpAndSettle();
    expect(controller.activeGame.id, isNot(runningGameId));
    expect(controller.activeGame.phase, GamePhase.lobby);
    expect(controller.hasStashedRunningGame, isFalse);

    controller.dispose();
  });

  testWidgets(
      'App displays animated loading screen while GameController initializes',
      (WidgetTester tester) async {
    final controller = GameController(
      locationService: _FakeLocationService(),
    );
    await tester.pumpWidget(JetLagApp(controller: controller));
    expect(find.text('Loading game...'), findsOneWidget);
    final loadingImg = tester.widget<Image>(find.byType(Image).first);
    expect(
      (loadingImg.image as AssetImage).assetName,
      'assets/images/jetlag_emblem.png',
    );

    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('Loading game...'), findsNothing);

    controller.dispose();
  });

  testWidgets(
      'Seeker receives push notification and Curse Played popup with OK button when Hider plays a curse',
      (WidgetTester tester) async {
    final db = <String, dynamic>{};
    var pushCounter = 0;

    void setAt(List<String> segs, dynamic val) {
      var cur = db;
      for (var i = 0; i < segs.length - 1; i++) {
        cur = (cur.putIfAbsent(segs[i], () => <String, dynamic>{}))
            as Map<String, dynamic>;
      }
      cur[segs.last] = val;
    }

    dynamic getAt(List<String> segs) {
      dynamic cur = db;
      for (final s in segs) {
        if (cur is Map<String, dynamic> && cur.containsKey(s)) {
          cur = cur[s];
        } else {
          return null;
        }
      }
      return cur;
    }

    final sharedClient = MockClient((req) async {
      var path = req.url.path;
      if (path.endsWith('.json')) path = path.substring(0, path.length - 5);
      final segs = path.split('/').where((s) => s.isNotEmpty).toList();
      if (req.method == 'PUT') {
        setAt(segs, jsonDecode(req.body));
        return http.Response(req.body, 200);
      }
      if (req.method == 'POST') {
        pushCounter++;
        setAt([...segs, 'p$pushCounter'], jsonDecode(req.body));
        return http.Response(jsonEncode({'name': 'p$pushCounter'}), 200);
      }
      if (req.method == 'GET') {
        return http.Response(jsonEncode(getAt(segs)), 200);
      }
      return http.Response('null', 200);
    });

    final hider = GameController(
      locationService: _FakeLocationService(),
      lobbySyncService: LobbySyncService(client: sharedClient),
    );
    await hider.initialize();
    await hider.setDefaultRelayBaseUrl('https://test-rtdb.firebasedatabase.app');
    await hider.setPresetCircleGameArea(const GeoPoint(47.3769, 8.5417), 8000);
    await hider.setStationSourceMode(StationSourceMode.custom);
    await hider.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
    await hider.setRole(PlayerRole.hider);
    await hider.finishHostSetupAndOpenLobby(roomCode: '7777');

    SharedPreferences.setMockInitialValues({});
    final seekerNotifs = _RecordingNotificationService();
    final seeker = GameController(
      locationService: _FakeLocationService(),
      lobbySyncService: LobbySyncService(client: sharedClient),
      notificationService: seekerNotifs,
    );
    await seeker.initialize();
    await seeker.setDefaultRelayBaseUrl('https://test-rtdb.firebasedatabase.app');
    await seeker.joinLobbyAndPullSetup('7777');
    await seeker.setRole(PlayerRole.seeker);
    await hider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);

    // Host starts game -> skip hiding timer -> confirm hiding zone -> both enter GamePhase.playing
    await hider.startGameFromLobby();
    await hider.completeHidingTimerNow();
    await hider.confirmHidingZoneAndStartPlaying(
      station: const GeoPoint(47.3779, 8.5402),
    );
    await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    expect(seeker.phase, GamePhase.playing);

    await tester.pumpWidget(
      JetLagApp(
        controller: seeker,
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

    // Hider plays a curse
    final curse = CardCatalog.curses.first;
    await hider.addCardFromCatalog(curse);

    // Seeker syncs -> gets push notification AND Curse Played popup with only OK
    await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    await tester.pumpAndSettle();

    expect(
      seekerNotifs.sent.any((n) => n.title.contains(curse.name)),
      isTrue,
    );
    expect(find.text('Curse Played'), findsOneWidget);
    expect(find.text(curse.name), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byKey(const Key('curse_blocks_questions_icon')),
      ),
      curse.effectiveBlocksQuestions ? findsOneWidget : findsNothing,
    );
    expect(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('OK')),
      findsOneWidget,
    );

    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Curse Played'), findsNothing);

    // Curse that forbids asking questions displays the crossed-A icon in the popup
    final blockingCurse = CardCatalog.curses.firstWhere(
      (c) => c.effectiveBlocksQuestions,
    );
    await hider.addCardFromCatalog(blockingCurse);
    await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    await tester.pumpAndSettle();
    expect(find.text('Curse Played'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byKey(const Key('curse_blocks_questions_icon')),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    hider.dispose();
    seeker.dispose();
  });

  testWidgets(
      'Host can show invite QR code and guest opening jetlag://join link joins lobby automatically',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final db = <String, dynamic>{};
    final client = MockClient((req) async {
      var path = req.url.path;
      if (path.endsWith('.json')) {
        path = path.substring(0, path.length - 5);
      }
      final segs = path.split('/').where((s) => s.isNotEmpty).toList();
      dynamic getAt() {
        dynamic cur = db;
        for (final s in segs) {
          if (cur is Map<String, dynamic>) {
            cur = cur[s];
          } else {
            return null;
          }
        }
        return cur;
      }

      void setAt(dynamic val) {
        dynamic cur = db;
        for (var i = 0; i < segs.length - 1; i++) {
          final next = cur[segs[i]];
          if (next is Map<String, dynamic>) {
            cur = next;
          } else {
            final created = <String, dynamic>{};
            cur[segs[i]] = created;
            cur = created;
          }
        }
        cur[segs.last] = val;
      }

      if (req.method == 'PUT') {
        setAt(jsonDecode(req.body));
        return http.Response(req.body, 200);
      }
      if (req.method == 'GET') {
        return http.Response(jsonEncode(getAt()), 200);
      }
      return http.Response('ok', 200);
    });

    final host = GameController(
      locationService: _FakeLocationService(),
      lobbySyncService: LobbySyncService(client: client),
    );
    await host.initialize();
    await host.setDefaultRelayBaseUrl('https://test-rtdb.firebasedatabase.app');
    await host.setStationSourceMode(StationSourceMode.custom);
    await host.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
    await host.finishHostSetupAndOpenLobby();
    final roomCode = host.lobby.roomCode;
    expect(RegExp(r'^[A-HJ-NP-Z2-9]{10}$').hasMatch(roomCode), isTrue);

    // Host opens the QR invite sheet from the Lobby Waiting Room
    await tester.pumpWidget(
      JetLagApp(key: const ValueKey('host_app'), controller: host),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Show Invite QR Code').first);
    await tester.pumpAndSettle();
    expect(find.text('Invite Players'), findsOneWidget);
    expect(find.byType(QrImageView), findsOneWidget);
    expect(find.byTooltip('Increase brightness'), findsOneWidget);
    String? sharedText;
    const shareChannel = MethodChannel('dev.fluttercommunity.plus/share');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(shareChannel, (call) async {
      if (call.method == 'share') {
        sharedText = (call.arguments as Map?)?['text'] as String?;
      }
      return 'dev.fluttercommunity.plus/share/success';
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(shareChannel, null);
    });

    await tester.tap(find.byTooltip('Increase brightness'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Reset brightness'), findsOneWidget);
    expect(find.text(roomCode), findsWidgets);
    await tester.ensureVisible(find.text('Share'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();
    expect(
      sharedText,
      LobbyInvite(
        roomCode: roomCode,
        relayBaseUrl: 'https://test-rtdb.firebasedatabase.app',
        lobbyName: host.activeGame.name,
      ).toShareLink(),
    );
    await tester.tap(find.byTooltip('Close').last);
    await tester.pumpAndSettle();

    // Guest receives the jetlag://join?room=<CODE>&relay=... deep link on cold/main menu
    final guest = GameController(
      locationService: _FakeLocationService(),
      lobbySyncService: LobbySyncService(client: client),
    );
    await guest.initialize();
    final linkStream = StreamController<Uri>();

    await tester.pumpWidget(
      JetLagApp(
        key: const ValueKey('guest_app'),
        controller: guest,
        startOnMainMenu: true,
        inviteUriStream: linkStream.stream,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Host Lobby'), findsOneWidget);

    linkStream.add(
      LobbyInvite(
        roomCode: roomCode,
        relayBaseUrl: 'https://test-rtdb.firebasedatabase.app',
      ).toUri(),
    );
    await tester.pumpAndSettle();

    expect(guest.lobby.enabled, isTrue);
    expect(guest.lobby.roomCode, roomCode);
    expect(guest.phase, GamePhase.lobby);
    expect(guest.activeGame.activeStations.length, 1);
    expect(find.text('Locked Game Setup'), findsNothing);
    expect(find.text(guest.activeGame.name), findsOneWidget);
    expect(find.textContaining('districts'), findsNothing);

    await linkStream.close();
    host.dispose();
    guest.dispose();
  });

  testWidgets(
      'Radar & Thermo previews disappear on dismiss, Measure preview shows pins with Go Back, and Matching District outlines current district while hiding panel & layers',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final seedGame = JetLagGame.createDefault(
      id: 'preview-test-g1',
      name: 'Preview Test',
      size: GameSize.medium,
    ).copyWith(
      gameAreaPoints: const [
        GeoPoint(47.350, 8.480),
        GeoPoint(47.350, 8.580),
        GeoPoint(47.400, 8.580),
        GeoPoint(47.400, 8.480),
      ],
      districts: const [
        DistrictBoundary(
          id: 'd1',
          name: 'Kreis 1',
          points: [
            GeoPoint(47.370, 8.530),
            GeoPoint(47.370, 8.555),
            GeoPoint(47.385, 8.555),
            GeoPoint(47.385, 8.530),
          ],
        ),
        DistrictBoundary(
          id: 'd2',
          name: 'Kreis 2',
          points: [
            GeoPoint(47.350, 8.520),
            GeoPoint(47.350, 8.545),
            GeoPoint(47.369, 8.545),
            GeoPoint(47.369, 8.520),
          ],
        ),
      ],
      cachedLandmarks: const {
        'hospital': [
          LandmarkPin(
            name: 'Universitätsspital Zürich Very Long Hospital Name That Truncates',
            location: GeoPoint(47.3777, 8.5508),
          ),
          LandmarkPin(
            name: 'Stadtspital Triemli',
            location: GeoPoint(47.3679, 8.4979),
          ),
        ],
      },
      elevationGrid: const ElevationGrid(
        minLat: 47.35,
        maxLat: 47.40,
        minLng: 8.48,
        maxLng: 8.58,
        rows: 3,
        cols: 3,
        elevationsMeters: [400, 410, 420, 405, 415, 425, 410, 420, 430],
      ),
      isSetupComplete: true,
      phase: GamePhase.playing,
    );
    final controller = GameController(
      locationService: _FakeLocationService(),
    );
    await controller.initialize();
    await controller.importGamesFromJson(
      GameTransferService().encodeGame(seedGame),
    );
    await controller.fetchCurrentLocation();
    await controller.updateLobbyConfig(enabled: true, isHost: true);
    await controller.setGroupGpsManual(
      team: PlayerRole.seeker,
      location: const GeoPoint(47.3769, 8.5417),
    );

    var capturedPolygons = <dynamic>[];
    var capturedPolylines = <dynamic>[];
    var capturedCircles = <dynamic>[];
    var capturedMarkers = <dynamic>[];

    dynamic capturedOnTap;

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
          capturedPolygons = polygons;
          capturedPolylines = polylines;
          capturedCircles = circles;
          capturedMarkers = markers;
          capturedOnTap = onTap;
          return Container(key: const Key('mock_osm_map'));
        },
      ),
    );
    await tester.pumpAndSettle();

    // Terrain layers button & questions panel visible initially
    expect(find.byTooltip('Terrain layers'), findsOneWidget);
    expect(find.text('Thermo'), findsOneWidget);

    // 0. Radar: selecting preset draws preview ring; dismissing sheet clears it
    await tester.tap(find.text('Radar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1.60 km'));
    await tester.pumpAndSettle();
    expect(controller.draftRadarRadiusMeters, 1600.0);
    expect(capturedCircles.any((c) => c.radius == 1600.0), isTrue);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(controller.draftRadarRadiusMeters, isNull);
    expect(controller.draftRadarCenter, isNull);
    expect(capturedCircles, isEmpty);

    // 1. Thermometer: setting A, then dismissing sheet clears preview
    await tester.tap(find.text('Thermo'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Use current GPS').first);
    await tester.pumpAndSettle();
    expect(controller.draftThermoStart, isNotNull);
    expect(find.textContaining('Thermometer Preview ('), findsOneWidget);
    expect(capturedCircles.isNotEmpty, isTrue);

    await tester.tap(find.descendant(
      of: find.byType(BottomSheet),
      matching: find.text('Map'),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('Previewing Thermometer ('), findsOneWidget);
    expect(find.textContaining('Previewing Thermo ('), findsNothing);
    await tester.tap(find.byTooltip('Return'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(controller.draftThermoStart, isNull);
    expect(controller.draftThermoTargetMeters, isNull);
    expect(capturedCircles, isEmpty);

    // Submitting Thermometer while preview is active clears preview & restores Question Panel
    controller.setDraftThermoStart(const GeoPoint(47.3769, 8.5417));
    controller.setDraftThermoEnd(const GeoPoint(47.3820, 8.5520));
    controller.startQuestionPreview(QuestionMapPreviewType.thermometer);
    await tester.pumpAndSettle();
    expect(find.text('Thermo'), findsNothing);
    await controller.addThermometerQuestion(
      start: const GeoPoint(47.3769, 8.5417),
      end: const GeoPoint(47.3820, 8.5520),
      isHotter: true,
    );
    await tester.pumpAndSettle();
    expect(controller.activeQuestionPreview, isNull);
    expect(find.text('Thermo'), findsOneWidget);

    // 2. Measure: Preview on Map shows all Hospital pins even with showLandmarkPreviewsOnMap == false,
    // hides Questions Panel & Terrain Layers, and Go Back reopens Measure on Hospital.
    expect(controller.showLandmarkPreviewsOnMap, isFalse);
    await tester.tap(find.text('Measure'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('measuring_category_selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hospital').last);
    await tester.pumpAndSettle();
    // Distance text is rendered in its own non-truncating Text widget inside the chip
    expect(find.textContaining('Universitätsspital Zürich'), findsWidgets);
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is Text &&
            w.softWrap == false &&
            (w.data ?? '').contains('m)') &&
            w.overflow == null,
      ),
      findsWidgets,
    );
    await tester.tap(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Map'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('Return'), findsOneWidget);
    expect(find.text('Close'), findsNothing);
    expect(find.byTooltip('Terrain layers'), findsNothing);
    expect(find.text('Radar'), findsNothing);
    expect(
      capturedMarkers.any((m) => (m.point.latitude - 47.3777).abs() < 1e-4),
      isTrue,
    );
    expect(
      capturedMarkers.any((m) => (m.point.latitude - 47.3679).abs() < 1e-4),
      isTrue,
    );
    // Measure preview draws radius around EACH landmark equal to distance to closest pin
    final expectedRadius = GeoMath.haversineMeters(
      const GeoPoint(47.3769, 8.5417),
      const GeoPoint(47.3777, 8.5508),
    );
    expect(
      capturedCircles.any(
        (c) =>
            (c.point.latitude - 47.3777).abs() < 1e-4 &&
            (c.radius - expectedRadius).abs() < 1.0,
      ),
      isTrue,
    );
    expect(
      capturedCircles.any(
        (c) =>
            (c.point.latitude - 47.3679).abs() < 1e-4 &&
            (c.radius - expectedRadius).abs() < 1.0,
      ),
      isTrue,
    );

    await tester.tap(find.byTooltip('Return'));
    await tester.pumpAndSettle();
    expect(find.text('Measuring Question'), findsOneWidget);
    expect(find.text('Hospital'), findsWidgets);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    // 3. Matching District: outlines current district ("Kreis 1"), hides panel & layers, Return returns to District
    await tester.tap(find.text('Matching'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('District'));
    await tester.pumpAndSettle();
    expect(find.text('Matching: District'), findsOneWidget);
    expect(find.textContaining('Seeker district: Kreis 1'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Map'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Previewing Matching: Kreis 1'), findsOneWidget);
    expect(find.byTooltip('Return'), findsOneWidget);
    expect(find.byTooltip('Terrain layers'), findsNothing);
    expect(find.text('Radar'), findsNothing);
    expect(capturedPolygons.any((p) => p.points.length == 4), isTrue);
    expect(capturedPolylines.isNotEmpty, isTrue);

    await tester.tap(find.byTooltip('Return'));
    await tester.pumpAndSettle();
    expect(find.text('Matching: District'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(controller.draftPreviewDistrict, isNull);

    // 4. Matching Landmarks: renders Voronoi cell polygon for nearest landmark (no Measuring circles)
    await tester.tap(find.text('Matching'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Landmarks'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Map'),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      capturedPolygons.any(
        (p) => p.borderColor == Colors.teal.shade700 && p.points.length >= 3,
      ),
      isTrue,
    );
    expect(
      capturedCircles.any(
        (c) => (c.radius - expectedRadius).abs() < 1.0,
      ),
      isFalse,
    );
    await tester.tap(find.byTooltip('Return'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    // 5. Tentacles: has Preview on Map even when category has no preloaded pins
    await tester.tap(find.text('Tentacles'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Map'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Previewing Tentacles'), findsOneWidget);
    expect(find.byTooltip('Return'), findsOneWidget);
    await tester.tap(find.byTooltip('Return'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    // 6. Radar Tap Map: tapping map moves center & stays on map preview until Return icon is pressed
    await tester.tap(find.text('Radar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tap Map'));
    await tester.pumpAndSettle();
    expect(controller.activeTool, MapPlacementTool.radarCenter);
    expect(find.byTooltip('Return'), findsOneWidget);

    capturedOnTap(capturedCircles.first.point);
    await tester.pumpAndSettle();
    // Still in preview / placement on the map (Radar sheet did not auto-reopen)
    expect(find.text('Radar Question'), findsNothing);
    expect(controller.activeTool, MapPlacementTool.radarCenter);

    await tester.tap(find.byTooltip('Return'));
    await tester.pumpAndSettle();
    expect(find.text('Radar Question'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    expect(find.byTooltip('Terrain layers'), findsOneWidget);
    expect(find.text('Radar'), findsOneWidget);

    controller.dispose();
  });

  testWidgets(
      'Measuring loaded landmarks and water features sort closest-first by distance',
      (tester) async {
    final mockClient = MockClient((request) async {
      final q = request.url.queryParameters['q'] ?? '';
      if (q == '[amenity=hospital]') {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode([
              {
                'name': 'Far Hospital',
                'lat': '47.4100',
                'lon': '8.5417',
              },
              {
                'name': 'Close Hospital',
                'lat': '47.3775',
                'lon': '8.5417',
              },
              {
                'name': 'Mid Hospital',
                'lat': '47.3900',
                'lon': '8.5417',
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
                'type': 'way',
                'id': 1,
                'tags': {'waterway': 'river', 'name': 'Far River'},
                'geometry': [
                  {'lat': 47.4200, 'lon': 8.5400},
                  {'lat': 47.4200, 'lon': 8.5500},
                ],
              },
              {
                'type': 'way',
                'id': 2,
                'tags': {'waterway': 'stream', 'name': 'Close Creek'},
                'geometry': [
                  {'lat': 47.3772, 'lon': 8.5400},
                  {'lat': 47.3772, 'lon': 8.5500},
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
      landmarkService: LandmarkSearchService(client: mockClient),
    );
    await controller.initialize();
    await controller.setRole(PlayerRole.seeker);
    await controller.fetchCurrentLocation();
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      15000,
    );
    await controller.preloadLandmarkCategories(const [
      MeasuringCategory.hospital,
    ]);
    await controller.preloadLandmarkCategories(const [
      MeasuringCategory.coastlineOrWater,
    ]);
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
            const SizedBox(key: Key('mock_osm_map')),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Measure'));
    await tester.pumpAndSettle();

    // Pick Hospital category -> chips appear closest-first: Close, Mid, Far
    await tester.tap(find.byKey(const Key('measuring_category_selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hospital').last);
    await tester.pumpAndSettle();

    final hospitalChips = tester
        .widgetList<QuestionDistanceChip>(find.byType(QuestionDistanceChip))
        .toList();
    expect(
      hospitalChips.map((c) => c.name).toList(),
      const ['Close Hospital', 'Mid Hospital', 'Far Hospital'],
    );
    expect(hospitalChips.every((c) => c.distanceMeters != null), isTrue);
    final hospitalChipFinder = find.byType(QuestionDistanceChip);
    final chipRect0 = tester.getRect(hospitalChipFinder.at(0));
    final chipRect1 = tester.getRect(hospitalChipFinder.at(1));
    final chipRect2 = tester.getRect(hospitalChipFinder.at(2));
    expect(chipRect1.top, greaterThanOrEqualTo(chipRect0.bottom));
    expect(chipRect2.top, greaterThanOrEqualTo(chipRect1.bottom));

    // Move Seeker north -> Measuring list dynamically re-sorts Far Hospital first
    controller.setDraftMeasuringSeeker(const GeoPoint(47.4105, 8.5417));
    await tester.pumpAndSettle();
    final northHospitalChips = tester
        .widgetList<QuestionDistanceChip>(find.byType(QuestionDistanceChip))
        .toList();
    expect(
      northHospitalChips.map((c) => c.name).toList(),
      const ['Far Hospital', 'Mid Hospital', 'Close Hospital'],
    );

    // Switch to Coastline / Water -> closest to north Seeker first: Far River, Close Creek
    await tester.tap(find.byKey(const Key('measuring_category_selector')));
    await tester.pumpAndSettle();
    final waterMenuItem =
        find.text(MeasuringCategory.coastlineOrWater.label).last;
    await tester.ensureVisible(waterMenuItem);
    await tester.pumpAndSettle();
    await tester.tap(waterMenuItem);
    await tester.pumpAndSettle();

    final waterChips = tester
        .widgetList<QuestionDistanceChip>(find.byType(QuestionDistanceChip))
        .toList();
    expect(
      waterChips.map((c) => c.name).toList(),
      const ['Far River', 'Close Creek'],
    );
    expect(waterChips.every((c) => c.distanceMeters != null), isTrue);

    // Move Seeker back south -> Close Creek sorts first
    controller.setDraftMeasuringSeeker(const GeoPoint(47.3769, 8.5417));
    await tester.pumpAndSettle();
    final southWaterChips = tester
        .widgetList<QuestionDistanceChip>(find.byType(QuestionDistanceChip))
        .toList();
    expect(
      southWaterChips.map((c) => c.name).toList(),
      const ['Close Creek', 'Far River'],
    );

    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    controller.dispose();
  });

  testWidgets(
      'Settings Landmark Icons lists multi-select category tags with All toggle',
      (tester) async {
    final mockClient = MockClient((request) async {
      final q = request.url.queryParameters['q'] ?? '';
      if (q == '[amenity=hospital]') {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode([
              {'name': 'H1', 'lat': '47.381', 'lon': '8.550'},
              {'name': 'H2', 'lat': '47.382', 'lon': '8.551'},
            ]),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response.bytes(
        utf8.encode(
          jsonEncode([
            {'name': 'M1', 'lat': '47.383', 'lon': '8.552'},
          ]),
        ),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    var capturedMarkers = const <Object>[];
    final controller = GameController(
      locationService: _FakeLocationService(),
      landmarkService: LandmarkSearchService(client: mockClient),
    );
    await controller.initialize();
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      15000,
    );
    await controller.preloadLandmarkCategories(const [
      MeasuringCategory.hospital,
    ]);
    await controller.preloadLandmarkCategories(const [
      MeasuringCategory.museum,
    ]);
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
          capturedMarkers = markers;
          return const SizedBox(key: Key('mock_osm_map'));
        },
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();

    final landmarkIconsBtn = find.text('Landmark Icons');
    await tester.scrollUntilVisible(
      landmarkIconsBtn,
      200,
      scrollable: find
          .descendant(
            of: find.byType(SettingsTab),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.ensureVisible(landmarkIconsBtn);
    await tester.pumpAndSettle();
    expect(landmarkIconsBtn, findsOneWidget);
    await tester.tap(landmarkIconsBtn);
    await tester.pumpAndSettle();

    expect(find.text('All'), findsOneWidget);
    expect(find.text('Hospital (2)'), findsOneWidget);
    expect(find.text('Museum (1)'), findsOneWidget);
    expect(controller.isAllLandmarkIconsSelected, isTrue);
    expect(capturedMarkers.length, 3);

    // Untoggle Museum -> only Hospital (2) stays visible, All unselects
    await tester.tap(find.text('Museum (1)'));
    await tester.pumpAndSettle();
    expect(controller.isAllLandmarkIconsSelected, isFalse);
    expect(
      controller.isLandmarkIconCategorySelected(MeasuringCategory.hospital),
      isTrue,
    );
    expect(
      controller.isLandmarkIconCategorySelected(MeasuringCategory.museum),
      isFalse,
    );
    expect(capturedMarkers.length, 2);

    // Tap All -> reactivates all categories
    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    expect(controller.isAllLandmarkIconsSelected, isTrue);
    expect(capturedMarkers.length, 3);

    // Tap All when all active -> deactivates all categories
    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    expect(controller.isAllLandmarkIconsSelected, isFalse);
    expect(
      controller.isLandmarkIconCategorySelected(MeasuringCategory.hospital),
      isFalse,
    );
    expect(
      controller.isLandmarkIconCategorySelected(MeasuringCategory.museum),
      isFalse,
    );
    expect(capturedMarkers, isEmpty);

    controller.dispose();
  });

  testWidgets(
      'Removing all questions keeps undo/redo enabled and restores them',
      (WidgetTester tester) async {
    final offlineElevation = ElevationService(
      client: MockClient((_) async => http.Response('', 404)),
    );
    final controller = GameController(
      locationService: _FakeLocationService(),
      elevationService: offlineElevation,
    );
    await controller.initialize();
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      15000,
    );
    await controller.completeSetup();
    await controller.addRadarQuestion(
      center: const GeoPoint(47.3769, 8.5417),
      radiusMeters: 1600,
      isHit: true,
    );
    await controller.addRadarQuestion(
      center: const GeoPoint(47.3800, 8.5450),
      radiusMeters: 3200,
      isHit: false,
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
          return const SizedBox(key: Key('mock_osm_map'));
        },
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Questions'));
    await tester.pumpAndSettle();
    expect(controller.activeGame.questions.length, 2);

    // Seekers can delete, undo, and redo questions without Debug Mode
    expect(find.byIcon(Icons.delete_outline), findsNWidgets(2));
    expect(find.byTooltip('Undo last question'), findsOneWidget);
    expect(find.byTooltip('Redo question'), findsOneWidget);

    // Delete every question using the per-card trash icon until empty (Debug Mode off)
    await tester.tap(find.byIcon(Icons.delete_outline).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.delete_outline).first);
    await tester.pumpAndSettle();
    expect(controller.activeGame.questions, isEmpty);

    // Undo remains enabled when all questions were removed so user can restore them
    final undoAfterDeleteAll = tester.widget<IconButton>(
      find.ancestor(
        of: find.byIcon(Icons.undo),
        matching: find.byType(IconButton),
      ),
    );
    expect(undoAfterDeleteAll.onPressed, isNotNull);

    // Tap Undo twice -> restores both deleted questions
    await tester.tap(find.byIcon(Icons.undo));
    await tester.pumpAndSettle();
    expect(controller.activeGame.questions.length, 1);

    // Redo is also enabled now to re-apply the deletion
    final redoAfterUndo = tester.widget<IconButton>(
      find.ancestor(
        of: find.byIcon(Icons.redo),
        matching: find.byType(IconButton),
      ),
    );
    expect(redoAfterUndo.onPressed, isNotNull);

    await tester.tap(find.byIcon(Icons.undo));
    await tester.pumpAndSettle();
    expect(controller.activeGame.questions.length, 2);

    // Undo both questions down to empty -> Redo remains enabled and puts them back
    await tester.tap(find.byIcon(Icons.undo));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.undo));
    await tester.pumpAndSettle();
    expect(controller.activeGame.questions, isEmpty);

    await tester.tap(find.byIcon(Icons.redo));
    await tester.pumpAndSettle();
    expect(controller.activeGame.questions.length, 1);
    await tester.tap(find.byIcon(Icons.redo));
    await tester.pumpAndSettle();
    expect(controller.activeGame.questions.length, 2);

    controller.dispose();
  });

  testWidgets(
      'Hider uses Veto/Randomize tokens with two-tap Sure? on popup and card, and Seeker sees outcome popups',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final db = <String, dynamic>{};
    var pushCounter = 0;

    void setAt(List<String> segs, dynamic val) {
      if (segs.isEmpty) return;
      var cur = db;
      for (var i = 0; i < segs.length - 1; i++) {
        cur = (cur.putIfAbsent(segs[i], () => <String, dynamic>{}))
            as Map<String, dynamic>;
      }
      cur[segs.last] = val;
    }

    dynamic getAt(List<String> segs) {
      dynamic cur = db;
      for (final s in segs) {
        if (cur is Map<String, dynamic> && cur.containsKey(s)) {
          cur = cur[s];
        } else {
          return null;
        }
      }
      return cur;
    }

    final sharedClient = MockClient((req) async {
      var path = req.url.path;
      if (path.endsWith('.json')) path = path.substring(0, path.length - 5);
      final segs = path.split('/').where((s) => s.isNotEmpty).toList();
      if (req.method == 'PUT') {
        setAt(segs, jsonDecode(req.body));
        return http.Response(req.body, 200);
      }
      if (req.method == 'POST') {
        pushCounter++;
        setAt([...segs, 'p$pushCounter'], jsonDecode(req.body));
        return http.Response(jsonEncode({'name': 'p$pushCounter'}), 200);
      }
      if (req.method == 'GET') {
        return http.Response(jsonEncode(getAt(segs)), 200);
      }
      return http.Response('null', 200);
    });

    final hider = GameController(
      locationService: _FakeLocationService(),
      lobbySyncService: LobbySyncService(client: sharedClient),
      notificationService: _RecordingNotificationService(),
    );
    await hider.initialize();
    await hider.setDefaultRelayBaseUrl('https://test-rtdb.firebasedatabase.app');
    await hider.setPresetCircleGameArea(const GeoPoint(47.3769, 8.5417), 8000);
    await hider.setStationSourceMode(StationSourceMode.custom);
    await hider.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
    await hider.setRole(PlayerRole.hider);
    await hider.finishHostSetupAndOpenLobby(roomCode: '8888');

    SharedPreferences.setMockInitialValues({});
    final seeker = GameController(
      locationService: _FakeLocationService(),
      lobbySyncService: LobbySyncService(client: sharedClient),
      notificationService: _RecordingNotificationService(),
    );
    await seeker.initialize();
    await seeker.setDefaultRelayBaseUrl('https://test-rtdb.firebasedatabase.app');
    await seeker.joinLobbyAndPullSetup('8888');
    await seeker.setRole(PlayerRole.seeker);
    await hider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);

    await hider.startGameFromLobby();
    await hider.completeHidingTimerNow();
    await hider.confirmHidingZoneAndStartPlaying(
      station: const GeoPoint(47.3779, 8.5402),
    );
    await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);

    await tester.pumpWidget(
      JetLagApp(
        key: const ValueKey('hider_app'),
        controller: hider,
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

    // Open Curses tab: full-width Veto/Randomize card above Active Curses + Add Curse card
    await tester.tap(find.text('Curses'));
    await tester.pumpAndSettle();
    final activeCursesCard = find.ancestor(
      of: find.text('Active Curses'),
      matching: find.byType(Card),
    );
    expect(
      find.descendant(of: activeCursesCard, matching: find.text('Add Curse')),
      findsOneWidget,
    );
    expect(
      tester.getTopLeft(find.text('Active Curses')).dy,
      greaterThan(tester.getBottomLeft(find.text('Randomize')).dy),
    );
    await tester.tap(find.byKey(const Key('veto_token_plus')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('randomize_token_plus')));
    await tester.pumpAndSettle();
    expect(hider.vetoTokens, 1);
    expect(hider.randomizeTokens, 1);

    // Stay off the Questions tab so Incoming Question popups appear for q1 & q2
    // Seeker sends first Radar question -> Hider Incoming Question popup shows Veto & Randomize
    await seeker.addRadarQuestion(
      center: const GeoPoint(47.3769, 8.5417),
      radiusMeters: 400,
      isHit: true,
      answerAvailableAtEpochMs: DateTime.now()
          .add(const Duration(minutes: 5))
          .millisecondsSinceEpoch,
    );
    await hider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    await tester.pumpAndSettle();

    final q1Id = hider.activeGame.questions.single.id;
    expect(find.text('Incoming Question'), findsOneWidget);
    final popupVeto = find.byKey(Key('popup_veto_$q1Id'));
    final popupRandomize = find.byKey(Key('popup_randomize_$q1Id'));
    expect(popupVeto, findsOneWidget);
    expect(popupRandomize, findsOneWidget);

    // Popup Row 1 has Answer then Wait; Row 2 below it has Veto then Randomize
    final sendPos = tester.getTopLeft(find.text('Answer'));
    final waitPos = tester.getTopLeft(find.text('Wait'));
    final vetoPos = tester.getTopLeft(popupVeto);
    final randPos = tester.getTopLeft(popupRandomize);
    expect((sendPos.dy - waitPos.dy).abs(), lessThan(8));
    expect(sendPos.dx, lessThan(waitPos.dx));
    expect(vetoPos.dy, greaterThan(sendPos.dy + 12));
    expect((vetoPos.dy - randPos.dy).abs(), lessThan(8));
    expect(vetoPos.dx, lessThan(randPos.dx));

    // Option 4: tapping Veto opens confirmation dialog with "Confirm" and token count
    await tester.tap(popupVeto);
    await tester.pumpAndSettle();
    expect(find.text('Veto Question?'), findsOneWidget);
    expect(
      find.text('You have 1 Veto left'),
      findsOneWidget,
    );
    expect(find.text('Confirm'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(hider.vetoTokens, 1);

    await tester.tap(popupVeto);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm_veto_dialog_btn')));
    await tester.pumpAndSettle();
    expect(find.text('Incoming Question'), findsNothing);
    expect(hider.vetoTokens, 0);
    expect(hider.activeGame.questions.single.isVetoed, isTrue);

    // Seeker receives the Veto update before asking the second question
    await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    expect(seeker.activeGame.questions.single.isVetoed, isTrue);

    // Seeker sends second Radar question -> Hider dismisses popup with Wait, then Randomizes on card
    await seeker.addRadarQuestion(
      center: const GeoPoint(47.3769, 8.5417),
      radiusMeters: 800,
      isHit: false,
      answerAvailableAtEpochMs: DateTime.now()
          .add(const Duration(minutes: 5))
          .millisecondsSinceEpoch,
    );
    await hider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    await tester.pumpAndSettle();

    expect(find.text('Incoming Question'), findsOneWidget);
    await tester.tap(find.text('Wait'));
    await tester.pumpAndSettle();

    // Switch to Questions tab: Veto/Randomize sit below Answer and use Option 4 confirm dialog
    await tester.tap(find.text('Questions'));
    await tester.pumpAndSettle();

    final q2Id = hider.activeGame.questions.last.id;
    final cardRandomize = find.byKey(Key('card_randomize_$q2Id'));
    expect(find.byKey(Key('card_veto_$q2Id')), findsNothing);
    expect(cardRandomize, findsOneWidget);
    expect(
      tester.getTopLeft(cardRandomize).dy,
      greaterThan(tester.getTopLeft(find.text('Answer')).dy + 12),
    );

    await tester.tap(cardRandomize);
    await tester.pumpAndSettle();
    expect(find.text('Randomize Question?'), findsOneWidget);
    expect(
      find.text('You have 1 Randomize left'),
      findsOneWidget,
    );
    expect(find.text('Confirm'), findsOneWidget);
    await tester.tap(find.byKey(const Key('confirm_randomize_dialog_btn')));
    await tester.pumpAndSettle();

    // Replacement renders right above initial question linked by intertwined orange arrows,
    // without "Replaced by random question" text, keeping Radar icons and omitting Veto/Randomize buttons.
    await hider.adjustVetoTokens(1);
    await hider.adjustRandomizeTokens(1);
    await tester.pumpAndSettle();
    expect(hider.randomizeTokens, 1);
    final replacement = hider.activeGame.questions.last;
    expect(replacement.isRandomizedReplacement, isTrue);
    expect(replacement.canBeVetoedOrRandomized, isFalse);
    expect(
      find.byKey(Key('randomized_link_arrow_${replacement.id}')),
      findsOneWidget,
    );
    expect(find.textContaining('Replaced by random question'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(CircleAvatar),
        matching: find.byIcon(Icons.radar),
      ),
      findsNWidgets(2),
    );
    expect(
      find.descendant(
        of: find.byType(CircleAvatar),
        matching: find.byIcon(Icons.block),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(CircleAvatar),
        matching: find.byIcon(Icons.shuffle),
      ),
      findsNothing,
    );
    expect(find.byKey(Key('card_veto_${replacement.id}')), findsNothing);
    expect(find.byKey(Key('card_randomize_${replacement.id}')), findsNothing);

    // Randomizing from an incoming popup opens the next replacement with "Randomized Question" header
    await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    await tester.tap(find.text('Curses'));
    await tester.pumpAndSettle();
    await seeker.addRadarQuestion(
      center: const GeoPoint(47.3769, 8.5417),
      radiusMeters: 400,
      isHit: true,
      answerAvailableAtEpochMs: DateTime.now()
          .add(const Duration(minutes: 5))
          .millisecondsSinceEpoch,
    );
    await hider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    await tester.pumpAndSettle();
    final q3Id = hider.activeGame.questions.last.id;
    expect(find.text('Incoming Question'), findsOneWidget);
    await tester.tap(find.byKey(Key('popup_randomize_$q3Id')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm_randomize_dialog_btn')));
    await tester.pumpAndSettle();
    expect(find.text('Randomized Question'), findsOneWidget);
    await tester.tap(find.text('Wait'));
    await tester.pumpAndSettle();

    // Pump Seeker UI -> Seeker sees Question Vetoed popup followed by Question Randomized popup
    await tester.pumpWidget(
      JetLagApp(
        key: const ValueKey('seeker_app'),
        controller: seeker,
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
    await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    await tester.pumpAndSettle();

    expect(find.text('Question Vetoed'), findsOneWidget);
    expect(find.text('Vetoed by Hiders  •  Next ask costs 2x'), findsOneWidget);
    expect(find.textContaining('No answer was given'), findsNothing);
    // Tapping OK on push notification also dismisses the in-app Question Vetoed popup
    final vetoQId = hider.activeGame.questions.first.id;
    await seeker.handleNotificationAction(
      payload: 'vetoed:$vetoQId',
      actionId: LocalNotificationService.dismissVetoActionId,
    );
    await tester.pumpAndSettle();
    expect(find.text('Question Vetoed'), findsNothing);

    expect(find.text('Question Randomized'), findsOneWidget);
    expect(find.text('Replaced: Radar (800 m)'), findsOneWidget);
    expect(find.textContaining('Cannot be vetoed/randomized'), findsNothing);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    expect(find.text('Question Randomized'), findsOneWidget);
    expect(find.text('Replaced: Radar (400 m)'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    expect(find.text('Question Randomized'), findsNothing);

    // Seeker (or Hider) pressing End round moves Seekers to the Time Bonus waiting page
    // and Hiders to the Add Time Bonus screen, then finishing advances everyone to Round 2 Lobby.
    await seeker.beginRoundOverTimeBonus(baseElapsedSeconds: 90);
    await tester.pumpAndSettle();
    expect(seeker.phase, GamePhase.endingRound);
    expect(find.text('Round 1 Over'), findsOneWidget);
    expect(
      find.text('Waiting for Hiders to add time bonus...'),
      findsOneWidget,
    );
    await hider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    expect(hider.phase, GamePhase.endingRound);

    await hider.endRoundAndPrepareNextRound(
      bonusMinutes: 3,
      baseElapsedSeconds: 90,
    );
    await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    await tester.pumpAndSettle();
    expect(seeker.phase, GamePhase.lobby);
    expect(seeker.roundNumber, 2);

    hider.dispose();
    seeker.dispose();
  });

  testWidgets(
      'Non-host Main Menu remembers joined room code, shows room in Resume card, and syncs stale round to Host Lobby on Resume',
      (WidgetTester tester) async {
    final roomMessages = <String>[];
    final sharedClient = MockClient((req) async {
      if (req.method == 'POST') {
        roomMessages.add(req.body);
        return http.Response('{"id":"ok"}', 200);
      }
      final ndjson = roomMessages
          .asMap()
          .entries
          .map(
            (e) => jsonEncode({
              'event': 'message',
              'time': 98000 + e.key,
              'message': e.value,
            }),
          )
          .join('\n');
      return http.Response(ndjson, 200);
    });

    SharedPreferences.setMockInitialValues({
      'jetlag_default_relay_url_v1': GameLobbyState.legacyNtfyRelayBaseUrl,
    });
    final host = GameController(
      locationService: _FakeLocationService(),
      lobbySyncService: LobbySyncService(client: sharedClient),
    );
    await host.initialize();
    await host.renameActiveGame('Zurich Test');
    await host.setPresetCircleGameArea(const GeoPoint(47.3769, 8.5417), 8000);
    await host.setStationSourceMode(StationSourceMode.custom);
    await host.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
    await host.setRole(PlayerRole.hider);
    await host.finishHostSetupAndOpenLobby(roomCode: 'JOIN99');

    final joiner = GameController(
      locationService: _FakeLocationService(),
      lobbySyncService: LobbySyncService(client: sharedClient),
    );
    await joiner.initialize();
    await joiner.joinLobbyFromCode('JOIN99');

    // Move into Round 1 playing, then Host ends Round 1 while joiner stays at Playing locally
    await host.startGameFromLobby();
    await host.completeHidingTimerNow(broadcastToLobby: true);
    await host.confirmHidingZoneAndStartPlaying(
      station: const GeoPoint(47.3779, 8.5402),
    );
    await joiner.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    expect(joiner.phase, GamePhase.playing);

    await host.endRoundAndPrepareNextRound(
      bonusMinutes: 1,
      baseElapsedSeconds: 60,
    );
    expect(host.phase, GamePhase.lobby);

    await tester.pumpWidget(
      JetLagApp(
        controller: joiner,
        startOnMainMenu: true,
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

    // Main Menu Resume card displays last joined game and its room code
    expect(find.text('Resume: Zurich Test'), findsOneWidget);
    expect(find.textContaining('JOIN99'), findsOneWidget);

    // Tapping Join Lobby prefills the non-host's last room code instead of clearing it
    await tester.tap(find.text('Join Lobby'));
    await tester.pumpAndSettle();
    expect(find.text('JOIN99'), findsOneWidget);

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();

    // Tapping Resume syncs with Host and lands directly in Round 2 Lobby (not stale Active Round)
    await tester.tap(find.text('Resume: Zurich Test'));
    await tester.pumpAndSettle();
    expect(joiner.phase, GamePhase.lobby);
    expect(joiner.roundNumber, 2);
    expect(find.text('Waiting for host to start game'), findsOneWidget);

    host.dispose();
    joiner.dispose();
  });

  testWidgets(
      'Host sees End Game panel under GPS in Lobby, confirms dialog, views Top 3 Siegertreppchen podium, and returns cleanly',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final deletedPaths = <String>[];
    final fbUrl =
        'https://jetlag-podium-default-rtdb.europe-west1.firebasedatabase.app';
    final fbClient = MockClient((req) async {
      if (req.method == 'DELETE') {
        deletedPaths.add(req.url.path);
        return http.Response('null', 200);
      }
      if (req.method == 'GET') {
        return http.Response('null', 200);
      }
      return http.Response('{"ok":true}', 200);
    });

    final controller = GameController(
      locationService: _FakeLocationService(),
      lobbySyncService: LobbySyncService(client: fbClient),
    );
    await controller.initialize();
    await controller.renameActiveGame('Swiss Finale');
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      8000,
    );
    await controller.setStationSourceMode(StationSourceMode.custom);
    await controller.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
    await controller.updateLobbyConfig(
      playerName: 'Alice',
      relayBaseUrl: fbUrl,
    );
    await controller.setRole(PlayerRole.hider);
    await controller.finishHostSetupAndOpenLobby(roomCode: 'PODIUM1');

    // Play 4 rounds so we test Top 3 podium + 4th run overflow
    for (var i = 0; i < 4; i++) {
      await controller.startGameFromLobby(hidingDurationSecondsOverride: 0);
      await controller.confirmHidingZoneAndStartPlaying(
        station: const GeoPoint(47.3779, 8.5402),
      );
      await controller.endRoundAndPrepareNextRound(
        bonusMinutes: 0,
        baseElapsedSeconds: (i + 1) * 300, // 5m, 10m, 15m, 20m
      );
    }

    tester.view.physicalSize = const Size(1080, 2220);
    tester.view.devicePixelRatio = 3.0;
    tester.platformDispatcher.textScaleFactorTestValue = 1.25;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });

    await tester.pumpWidget(
      JetLagApp(
        controller: controller,
        startOnMainMenu: false,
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

    // Between rounds: End Game (with distinct stop icon) and Start Round X sit side-by-side
    // stretching evenly to the middle, while Leave Lobby remains available in Lobby.
    final endGameBtn = find.byKey(const Key('lobby_end_game_btn'));
    final startRoundBtn = find.byKey(const Key('lobby_start_round_btn'));
    final endGameFinder = find.text('End Game');
    expect(find.text('GPS'), findsNothing);
    expect(endGameBtn, findsOneWidget);
    expect(startRoundBtn, findsOneWidget);
    expect(endGameFinder, findsOneWidget);
    expect(
      find.descendant(
        of: endGameBtn,
        matching: find.byIcon(Icons.stop_circle_outlined),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: endGameBtn,
        matching: find.byIcon(Icons.flag),
      ),
      findsNothing,
    );
    final endGameRect = tester.getRect(endGameBtn);
    final startRoundRect = tester.getRect(startRoundBtn);
    expect(endGameRect.left, lessThan(startRoundRect.left));
    expect((endGameRect.width - startRoundRect.width).abs(), lessThan(2));
    expect(
      (endGameRect.center.dy - startRoundRect.center.dy).abs(),
      lessThan(4),
    );
    // Top Game Info panel shows "Round X" (not "RX") plus HIDING TIME, ZONE RADIUS (under AREA), and EXPERT (under STATIONS)
    expect(find.text('Round ${controller.roundNumber}'), findsOneWidget);
    expect(find.text('R${controller.roundNumber}'), findsNothing);
    expect(find.text('HIDING TIME'), findsOneWidget);
    expect(find.text('ZONE RADIUS'), findsOneWidget);
    expect(find.text('EXPERT'), findsOneWidget);
    expect(
      (tester.getCenter(find.text('ZONE RADIUS')).dx -
              tester.getCenter(find.text('AREA')).dx)
          .abs(),
      lessThan(20),
    );
    expect(
      tester.getCenter(find.text('ZONE RADIUS')).dx,
      lessThan(tester.getCenter(find.text('EXPERT')).dx),
    );

    // Lobby settings panel sits separate from Team Select & Leaderboard panel
    final lobbySettingsPanel = find.byKey(const Key('lobby_settings_panel'));
    expect(lobbySettingsPanel, findsOneWidget);
    final leaveBetweenRounds = find.byKey(const Key('lobby_leave_btn'));
    await tester.scrollUntilVisible(
      leaveBetweenRounds,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(leaveBetweenRounds, findsOneWidget);
    expect(
      find.descendant(
        of: lobbySettingsPanel,
        matching: leaveBetweenRounds,
      ),
      findsOneWidget,
    );

    // Team Select and Leaderboard sit together on their own panel separate from Lobby settings
    final gamePanel = find.byKey(const Key('lobby_teams_leaderboard_panel'));
    await tester.scrollUntilVisible(
      gamePanel,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(gamePanel, findsOneWidget);
    expect(
      find.descendant(
        of: gamePanel,
        matching: find.byType(LobbyTeamRosterSection),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: gamePanel,
        matching: find.byType(LobbyRoundHistorySection),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: gamePanel, matching: find.text('Room Code')),
      findsNothing,
    );

    // Tapping End Game shows safety confirmation dialog without mentioning Firebase; Cancel stays in Lobby
    await tester.tap(endGameFinder);
    await tester.pumpAndSettle();
    expect(find.text('End Game?'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining('Firebase'),
      ),
      findsNothing,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller.phase, GamePhase.lobby);

    // Confirm End Game -> shows Top 3 Siegertreppchen podium
    await tester.tap(endGameFinder);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('End Game'),
      ),
    );
    await tester.pumpAndSettle();

    expect(controller.phase, GamePhase.gameOver);
    expect(find.text('Game Over'), findsOneWidget);
    expect(find.text('#1'), findsOneWidget);
    expect(find.text('#2'), findsOneWidget);
    expect(find.text('#3'), findsOneWidget);
    expect(find.text('00:20:00'), findsOneWidget); // Round 4 (1st place)
    expect(find.text('00:15:00'), findsOneWidget); // Round 3 (2nd place)
    expect(find.text('00:10:00'), findsOneWidget); // Round 2 (3rd place)
    expect(find.text('Other Runs'), findsOneWidget);
    expect(find.text('00:05:00'), findsOneWidget); // Round 1 (4th place)

    // Tapping Main Menu triggers Firebase DELETE and leaves no Resume for ended game
    await tester.tap(find.text('Main Menu'));
    await tester.pumpAndSettle();
    expect(deletedPaths, contains('/rooms/jetlag-hs-podium1.json'));
    expect(controller.phase, GamePhase.setup);
    expect(find.textContaining('Resume:'), findsNothing);

    controller.dispose();
  });

  testWidgets(
      'Custom Game allows editing question costs, toggling Expert Mode, and stacks negative-answer 2x with repeat 2x across sheet and Questions tab',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = GameController(
      locationService: _FakeLocationService(),
    );
    await controller.initialize();
    await controller.setPresetCircleGameArea(const GeoPoint(47.3769, 8.5417), 8000);
    await controller.setStationSourceMode(StationSourceMode.custom);
    await controller.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');

    await tester.pumpWidget(
      JetLagApp(
        controller: controller,
        startOnMainMenu: false,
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

    // Open Setup via Host Lobby
    await tester.tap(find.text('Host Lobby'));
    await tester.pumpAndSettle();

    // Toggle Expert Mode ON directly on Medium scale (no Custom scale needed)
    final expertSwitch = find.byKey(const Key('expert_mode_switch'));
    await tester.scrollUntilVisible(
      expertSwitch,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(expertSwitch);
    await tester.pumpAndSettle();
    expect(controller.isExpertModeEnabled, isTrue);

    // Open Configure Questions and increment Radar Draw (2 -> 3) & Keep (1 -> 2)
    final cfgQuestionsBtn = find.textContaining('Configure Questions');
    await tester.scrollUntilVisible(
      cfgQuestionsBtn,
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(cfgQuestionsBtn);
    await tester.pumpAndSettle();
    expect(find.textContaining('Draw 2, Keep 1'), findsWidgets);

    await tester.tap(find.byKey(const Key('cost_draw_inc_radar')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cost_keep_inc_radar')));
    await tester.pumpAndSettle();
    expect(controller.effectiveBaseDrawCount(QuestionType.radar), 3);
    expect(controller.effectiveBaseKeepCount(QuestionType.radar), 2);
    expect(find.textContaining('Draw 3, Keep 2'), findsOneWidget);
    // Draw, Keep, and Reset remain aligned on a single horizontal row
    final drawCenterY =
        tester.getCenter(find.byKey(const Key('cost_draw_inc_radar'))).dy;
    final keepCenterY =
        tester.getCenter(find.byKey(const Key('cost_keep_inc_radar'))).dy;
    final resetCenterY =
        tester.getCenter(find.byKey(const Key('cost_reset_radar'))).dy;
    expect((drawCenterY - keepCenterY).abs(), lessThan(2));
    expect((drawCenterY - resetCenterY).abs(), lessThan(2));

    // Test Reset button restores Draw 2, Keep 1, then customize again to 3 / 2
    await tester.tap(find.byKey(const Key('cost_reset_radar')));
    await tester.pumpAndSettle();
    expect(controller.effectiveBaseDrawCount(QuestionType.radar), 2);
    expect(controller.effectiveBaseKeepCount(QuestionType.radar), 1);

    await tester.tap(find.byKey(const Key('cost_draw_inc_radar')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cost_keep_inc_radar')));
    await tester.pumpAndSettle();

    await tester.pageBack();
    await tester.pumpAndSettle();

    // Complete setup into Lobby -> Start Game as Seeker -> Hiding Zone -> Playing
    await controller.setRole(PlayerRole.hider);
    await controller.finishHostSetupAndOpenLobby(
      roomCode: 'EXPERT',
      publishSetup: false,
    );
    await controller.startGameFromLobby(hidingDurationSecondsOverride: 0);
    await controller.confirmHidingZoneAndStartPlaying(
      station: const GeoPoint(47.3779, 8.5402),
    );
    await controller.setRole(PlayerRole.seeker, forceDebug: true);
    controller.setDebugDisableQuestionWait(true);
    await tester.pumpAndSettle();

    // Open Radar sheet -> shows Custom cost Draw 3, Keep 2
    await tester.tap(find.text('Radar'));
    await tester.pumpAndSettle();
    expect(find.text('Draw 3, Keep 2'), findsOneWidget);
    Navigator.of(tester.element(find.text('Radar Question'))).pop();
    await tester.pumpAndSettle();

    // Ask 1st 400m Radar (Miss) & 2nd 400m Radar (Miss)
    await controller.addRadarQuestion(
      center: const GeoPoint(47.3769, 8.5417),
      radiusMeters: 400,
      isHit: false,
    );
    await controller.addRadarQuestion(
      center: const GeoPoint(47.3769, 8.5417),
      radiusMeters: 400,
      isHit: false,
    );
    await tester.pumpAndSettle();

    // Questions tab displays Draw 6, Keep 4 (2x) for 1st miss and Draw 12, Keep 8 (4x) for 2nd miss
    await tester.tap(find.text('Questions'));
    await tester.pumpAndSettle();
    expect(find.text('Draw 6, Keep 4 (2x)'), findsOneWidget);
    expect(find.text('Draw 12, Keep 8 (4x)'), findsOneWidget);

    controller.dispose();
  });

  testWidgets(
      'Switching bottom tabs does not animate theme transitions or blink',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = GameController(
      locationService: _FakeLocationService(),
    );
    await controller.initialize();
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      5000,
    );
    await controller.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
    await controller.setSetupComplete(true);

    await tester.pumpWidget(
      JetLagApp(
        controller: controller,
        startOnMainMenu: false,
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
            const SizedBox.expand(),
      ),
    );
    await tester.pumpAndSettle();

    final appWidget = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(appWidget.themeAnimationDuration, Duration.zero);
    expect(find.byType(TransitCommandNavBar), findsOneWidget);
    final initialTheme = appWidget.theme;

    for (final label in ['Questions', 'Curses', 'Settings', 'Map']) {
      await tester.tap(find.text(label));
      await tester.pump();
    }

    final afterAppWidget =
        tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(identical(afterAppWidget.theme, initialTheme), isTrue);

    // Back button pops through tab history instead of closing the app
    await tester.tap(find.text('Questions'));
    await tester.pump();
    await tester.tap(find.text('Curses'));
    await tester.pump();
    expect(
      tester
          .widget<TransitCommandNavBar>(find.byType(TransitCommandNavBar))
          .selectedIndex,
      2,
    );
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(
      tester
          .widget<TransitCommandNavBar>(find.byType(TransitCommandNavBar))
          .selectedIndex,
      1,
    );
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(
      tester
          .widget<TransitCommandNavBar>(find.byType(TransitCommandNavBar))
          .selectedIndex,
      0,
    );

    controller.dispose();
  });

  testWidgets(
      'Draft question note persists across map preview & dismiss until sent, and entire preview banner returns to sheet',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = GameController(
      locationService: _FakeLocationService(),
    );
    await controller.initialize();
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      5000,
    );
    await controller.setStationSourceMode(StationSourceMode.custom);
    await controller.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
    await controller.setSetupComplete(true);
    await controller.fetchCurrentLocation();
    controller.setDebugDisableQuestionWait(true);

    await tester.pumpWidget(
      JetLagApp(
        controller: controller,
        startOnMainMenu: false,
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
            const SizedBox.expand(),
      ),
    );
    await tester.pumpAndSettle();

    // Open Radar sheet & type a note
    await tester.tap(find.text('Radar'));
    await tester.pumpAndSettle();
    const noteLabel = 'Optional note (e.g. station name)';
    await tester.enterText(
      find.widgetWithText(TextField, noteLabel),
      'Check clocktower',
    );
    await tester.pump();

    // Tap Map preview button
    await tester.tap(find.text('Map').last);
    await tester.pumpAndSettle();
    final previewBannerText = find.textContaining('Previewing Radar');
    expect(previewBannerText, findsOneWidget);

    // Tapping anywhere on the preview banner text returns to the question sheet
    await tester.tap(previewBannerText);
    await tester.pumpAndSettle();
    expect(find.text('Radar Question'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.widgetWithText(TextField, noteLabel))
          .controller
          ?.text,
      'Check clocktower',
    );

    // Dismiss without sending -> note still persists on reopen
    Navigator.of(tester.element(find.text('Radar Question'))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Radar'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.widgetWithText(TextField, noteLabel))
          .controller
          ?.text,
      'Check clocktower',
    );

    // Send question -> note is sent and cleared for the next question
    final sendFinder = find.text('INSIDE');
    await tester.scrollUntilVisible(
      sendFinder,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(sendFinder);
    await tester.pumpAndSettle();
    expect(controller.activeGame.questions.single.notes, 'Check clocktower');

    await tester.tap(find.text('Radar'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.widgetWithText(TextField, noteLabel))
          .controller
          ?.text,
      isEmpty,
    );

    controller.dispose();
  });

  testWidgets(
      'Multi-city region shows Matching: City, formats pin info as [City]-[District], and hides City for single city',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = GameController(
      locationService: _FakeLocationService(),
    );
    await controller.initialize();
    await controller.createGame(name: 'Ruhr Test', size: GameSize.medium);
    controller.setDebugDisableQuestionWait(true);
    await controller.updateLobbyConfig(enabled: true, roomCode: 'JET-CITY');

    const essenPoly = [
      GeoPoint(51.40, 6.95),
      GeoPoint(51.40, 7.08),
      GeoPoint(51.50, 7.08),
      GeoPoint(51.50, 6.95),
    ];
    const bochumPoly = [
      GeoPoint(51.40, 7.12),
      GeoPoint(51.40, 7.26),
      GeoPoint(51.50, 7.26),
      GeoPoint(51.50, 7.12),
    ];
    const frohnPoly = [
      GeoPoint(51.43, 6.97),
      GeoPoint(51.43, 7.01),
      GeoPoint(51.46, 7.01),
      GeoPoint(51.46, 6.97),
    ];

    // Single city: Matching: City must NOT be offered
    await controller.applyRegionPlace(
      const RegionPlace(
        id: 'essen_only',
        name: 'Essen',
        displayName: 'Essen',
        placeType: 'city',
        center: GeoPoint(51.45, 7.01),
        boundaryPolygon: essenPoly,
        hasExactPolygon: true,
      ),
    );
    await controller.setStationsAndDistrictsForTest(
      districts: const [
        DistrictBoundary(id: 'd_frohn', name: 'Frohnhausen', points: frohnPoly),
      ],
    );
    expect(controller.activeGame.hasCityMatchingData, isFalse);

    // Add a second city (Bochum) -> Matching: City becomes available
    await controller.applyRegionPlace(
      const RegionPlace(
        id: 'c_bochum',
        name: 'Bochum',
        displayName: 'Bochum',
        placeType: 'city',
        center: GeoPoint(51.45, 7.19),
        boundaryPolygon: bochumPoly,
        hasExactPolygon: true,
      ),
    );
    await controller.setStationsAndDistrictsForTest(
      stations: const [
        TrainStation(
          id: 's_frohn',
          name: 'Essen-Frohnhausen',
          location: GeoPoint(51.445, 6.99),
          source: StationSource.api,
        ),
      ],
      districts: const [
        DistrictBoundary(id: 'd_frohn', name: 'Frohnhausen', points: frohnPoly),
      ],
    );
    await controller.completeSetup();
    controller.setDraftMeasuringSeeker(const GeoPoint(51.445, 6.99));

    var capturedPolygonCount = 0;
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
          capturedPolygonCount = polygons.length;
          return const SizedBox.expand();
        },
      ),
    );
    await tester.pumpAndSettle();

    // Pin info inside Ruhrgebiet resolves to Essen-Frohnhausen, not Ruhrgebiet-Frohnhausen
    final info = controller.localLocationInfo(const GeoPoint(51.445, 6.99));
    expect(info.placeLabel, 'Essen-Frohnhausen');

    // Open Matching sheet -> District (1 entry) is omitted so card shows City only -> Preview on Map shows City outline & title
    await tester.tap(find.text('Matching'));
    await tester.pumpAndSettle();
    expect(find.text('District & City'), findsNothing);
    expect(find.text('District'), findsNothing);
    expect(find.text('City'), findsOneWidget);
    await tester.tap(find.text('City'));
    await tester.pumpAndSettle();
    expect(find.text('Matching: City'), findsOneWidget);
    expect(find.text('Seeker city: Essen'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Map'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Previewing Matching: Essen'), findsOneWidget);
    expect(capturedPolygonCount, greaterThan(0));

    await tester.tap(find.text('Previewing Matching: Essen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send Question'));
    await tester.pumpAndSettle();

    final submitted = controller.activeGame.questions.single as MatchingQuestion;
    expect(submitted.isCityBoundaryMatch, isTrue);
    expect(submitted.title, 'Matching: City (Essen)');

    controller.dispose();
  });

  testWidgets(
      'Player can join an active mid-round lobby with chosen name and team and immediately enter the round',
      (WidgetTester tester) async {
    final db = <String, dynamic>{};
    var pushCounter = 0;
    void setAt(List<String> segs, dynamic val) {
      if (segs.isEmpty) return;
      dynamic cur = db;
      for (var i = 0; i < segs.length - 1; i++) {
        final k = segs[i];
        cur = (cur as Map<String, dynamic>)
            .putIfAbsent(k, () => <String, dynamic>{});
      }
      (cur as Map<String, dynamic>)[segs.last] = val;
    }

    dynamic getAt(List<String> segs) {
      dynamic cur = db;
      for (final s in segs) {
        if (cur is Map<String, dynamic> && cur.containsKey(s)) {
          cur = cur[s];
        } else {
          return null;
        }
      }
      return cur;
    }

    final client = MockClient((req) async {
      var path = req.url.path;
      if (path.endsWith('.json')) {
        path = path.substring(0, path.length - 5);
      }
      final segs = path.split('/').where((s) => s.isNotEmpty).toList();
      if (req.method == 'PUT') {
        setAt(segs, jsonDecode(req.body));
        return http.Response(req.body, 200);
      }
      if (req.method == 'POST') {
        pushCounter++;
        final key = 'push_$pushCounter';
        setAt([...segs, key], jsonDecode(req.body));
        return http.Response(jsonEncode({'name': key}), 200);
      }
      if (req.method == 'GET') {
        return http.Response(jsonEncode(getAt(segs)), 200);
      }
      return http.Response('null', 200);
    });

    SharedPreferences.setMockInitialValues({});
    final host = GameController(
      locationService: _FakeLocationService(),
      lobbySyncService: LobbySyncService(client: client),
    );
    await host.initialize();
    await host.setDefaultRelayBaseUrl('https://test-rtdb.firebasedatabase.app');
    await host.setPresetCircleGameArea(const GeoPoint(47.3769, 8.5417), 5000);
    await host.setStationSourceMode(StationSourceMode.custom);
    await host.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
    await host.setRole(PlayerRole.hider);
    await host.updateLobbyConfig(playerName: 'Alice');
    await host.finishHostSetupAndOpenLobby(roomCode: 'MIDR1');
    await host.startGameFromLobby();
    await host.completeHidingTimerNow(broadcastToLobby: true);
    await host.confirmHidingZoneAndStartPlaying(
      station: const GeoPoint(47.3779, 8.5402),
    );
    await host.addRadarQuestion(
      center: const GeoPoint(47.3769, 8.5417),
      radiusMeters: 800,
      isHit: true,
    );
    expect(host.phase, GamePhase.playing);

    // Late joiner starts fresh on Setup/Main Menu and enters the running mid-round lobby
    SharedPreferences.setMockInitialValues({});
    final lateJoiner = GameController(
      locationService: _FakeLocationService(),
      lobbySyncService: LobbySyncService(client: client),
    );
    await lateJoiner.initialize();
    await lateJoiner.setDefaultRelayBaseUrl(
      'https://test-rtdb.firebasedatabase.app',
    );

    await tester.pumpWidget(
      JetLagApp(
        controller: lateJoiner,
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
            const SizedBox.expand(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Join Lobby'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Room Code'),
      'MIDR1',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Your Player Name'),
      'Dave',
    );
    await tester.tap(find.text('Hider Team'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Join & Pull Setup'));
    await tester.pumpAndSettle();

    expect(lateJoiner.phase, GamePhase.playing);
    expect(lateJoiner.activeGame.role, PlayerRole.hider);
    expect(lateJoiner.lobby.playerName, 'Dave');
    expect(lateJoiner.isRoundTimerRunning, isTrue);
    expect(lateJoiner.activeGame.questions.length, 1);
    expect(lateJoiner.activeGame.hidingStation, isNotNull);
    expect(lateJoiner.pendingSeekerAnswerAlerts, isEmpty);

    await host.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    expect(host.hiderPlayers.map((p) => p.name).toList(), ['Alice', 'Dave']);

    host.dispose();
    lateJoiner.dispose();
  });

  testWidgets(
      'Main Menu Cached Data page groups region data, edits & deletes items/regions, and clears all cached data',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = GameController(locationService: _FakeLocationService());
    await controller.initialize();
    await controller.applyRegionPlace(
      const RegionPlace(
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
      ),
    );
    await controller.setStationsAndDistrictsForTest(
      stations: const [
        TrainStation(
          id: 'st_ehbf',
          name: 'Essen Hbf',
          location: GeoPoint(51.451, 7.014),
          source: StationSource.api,
        ),
        TrainStation(
          id: 'st_west',
          name: 'Essen West',
          location: GeoPoint(51.454, 6.985),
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
    await controller.applyRegionPlace(
      const RegionPlace(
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
      ),
      replaceExisting: true,
    );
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

    await tester.pumpWidget(
      JetLagApp(
        controller: controller,
        startOnMainMenu: true,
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
            const SizedBox.expand(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Cached Data & Lobbies'), findsOneWidget);
    await tester.tap(find.text('Cached Data & Lobbies'));
    await tester.pumpAndSettle();

    expect(find.text('Essen'), findsOneWidget);
    expect(find.text('Bochum'), findsOneWidget);
    expect(find.text('Clear All Cached Data'), findsOneWidget);

    // Expand Essen -> expand Train Stations (2) -> edit Essen Hbf & delete Essen West
    await tester.tap(find.text('Essen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Train Stations (2)'));
    await tester.pumpAndSettle();
    expect(find.text('Essen Hbf'), findsOneWidget);
    expect(find.text('Essen West'), findsOneWidget);

    await tester.tap(find.byTooltip('Edit item').first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Name'),
      'Essen Central',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Essen Central'), findsOneWidget);

    await tester.tap(find.byTooltip('Delete item').last);
    await tester.pumpAndSettle();
    expect(find.text('Essen West'), findsNothing);
    expect(find.text('Train Stations (1)'), findsOneWidget);

    // Delete Bochum city
    await tester.tap(find.byTooltip('Delete city data').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    // Clear all cached data from anchored bottom button
    await tester.tap(find.text('Clear All Cached Data'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear All'));
    await tester.pumpAndSettle();

    expect(controller.cachedRegions, isEmpty);
    expect(find.text('No cached cities yet.'), findsOneWidget);

    controller.dispose();
  });

  testWidgets(
      'Main menu GitHub link, non-host Leave Lobby, single-city setup order, and Thermometer GPS lock/preview',
      (WidgetTester tester) async {
    // 1. Main menu renders GitHub link
    final menuCtrl = GameController(locationService: _FakeLocationService());
    await menuCtrl.initialize();
    await tester.pumpWidget(
      JetLagApp(
        key: const ValueKey('gh_menu_app'),
        controller: menuCtrl,
        startOnMainMenu: true,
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
            const SizedBox.expand(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('main_menu_github_link')),
      150,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const Key('main_menu_github_link')), findsOneWidget);
    expect(find.text('github.com/Cago2000/JetLagApp'), findsOneWidget);

    // 2. Single-city region puts Select Play Region first and hides Matching -> City in Custom Questions
    await menuCtrl.applyRegionPlace(
      const RegionPlace(
        id: 'city_single',
        name: 'Zurich',
        displayName: 'Zurich',
        placeType: 'city',
        center: GeoPoint(47.3769, 8.5417),
        boundaryPolygon: [
          GeoPoint(47.35, 8.50),
          GeoPoint(47.40, 8.50),
          GeoPoint(47.40, 8.58),
          GeoPoint(47.35, 8.58),
        ],
        hasExactPolygon: true,
      ),
      replaceExisting: true,
    );
    await menuCtrl.setCustomGameSizeSettings(hidingMinutes: 45);
    await menuCtrl.setGameSize(GameSize.custom);

    await tester.tap(find.text('Host Lobby'));
    await tester.pumpAndSettle();
    final regionTop = tester.getTopLeft(find.text('Select Cities')).dy;
    await tester.scrollUntilVisible(
      find.text('Game Scale'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Select Cities'), findsOneWidget);
    expect(regionTop, lessThan(250));

    await tester.scrollUntilVisible(
      find.textContaining('Configure Questions'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.textContaining('Configure Questions'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Configure Questions'));
    await tester.pumpAndSettle();
    expect(find.byType(CustomQuestionsScreen), findsOneWidget);

    final qScroll = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.text('Matching'), 300, scrollable: qScroll);
    await tester.scrollUntilVisible(
      find.widgetWithText(SwitchListTile, 'District'),
      200,
      scrollable: qScroll,
    );
    expect(find.widgetWithText(SwitchListTile, 'District'), findsOneWidget);
    expect(find.text('City'), findsNothing);

    await tester.pageBack();
    await tester.pumpAndSettle();
    menuCtrl.dispose();

    // 3. Thermometer locks Point A after GPS set, shows preview GPS locator, and Tap Map does not lock
    final playCtrl = GameController(locationService: _FakeLocationService());
    await playCtrl.initialize();
    await playCtrl.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      15000,
    );
    await playCtrl.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
    await playCtrl.completeSetup();
    await playCtrl.setRole(PlayerRole.seeker, forceDebug: true);

    await tester.pumpWidget(
      JetLagApp(
        key: const ValueKey('thermo_play_app'),
        controller: playCtrl,
        startOnMainMenu: false,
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
            const SizedBox.expand(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Thermo'));
    await tester.pumpAndSettle();

    // Set Point A via GPS -> Point A locks and preview shows GPS locator
    await tester.tap(find.byTooltip('Use current GPS').first);
    await tester.pumpAndSettle();
    expect(playCtrl.isDraftThermoStartLocked, isTrue);
    expect(find.byKey(const Key('point_unlock_btn')), findsOneWidget);

    await tester.tap(find.text('Map').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('preview_refresh_gps_btn')), findsOneWidget);
    await tester.tap(find.byKey(const Key('preview_refresh_gps_btn')));
    await tester.pumpAndSettle();
    expect(playCtrl.currentLocation, isNotNull);
    expect(playCtrl.draftThermoEnd, isNull); // Does NOT auto-set Point B

    // Return to Thermometer sheet, unlock Point A, clear, and place via Tap Map -> not locked, no preview locator
    await tester.tap(find.byTooltip('Return'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('point_unlock_btn')));
    await tester.pumpAndSettle();
    expect(playCtrl.isDraftThermoStartLocked, isFalse);

    playCtrl.clearDraftThermo();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tap Map').first);
    await tester.pumpAndSettle();
    playCtrl.handleMapTap(const GeoPoint(47.3769, 8.5417));
    await tester.pumpAndSettle();
    expect(playCtrl.isDraftThermoStartLocked, isFalse);
    await tester.tap(find.byTooltip('Return'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Map').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('preview_refresh_gps_btn')), findsNothing);
    playCtrl.dispose();

    // 4. Non-host Leave Lobby button in Lobby room returns cleanly to Main Menu
    SharedPreferences.setMockInitialValues({});
    final guestCtrl = GameController(locationService: _FakeLocationService());
    await guestCtrl.initialize();
    await guestCtrl.setStationSourceMode(StationSourceMode.custom);
    await guestCtrl.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
    await guestCtrl.finishHostSetupAndOpenLobby(
      roomCode: 'JOIN99',
      publishSetup: false,
    );
    await guestCtrl.updateLobbyConfig(
      isHost: false,
      liveSyncEnabled: false,
      playerName: 'Guest',
    );

    await tester.pumpWidget(
      JetLagApp(
        key: const ValueKey('guest_leave_app'),
        controller: guestCtrl,
        startOnMainMenu: false,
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
            const SizedBox.expand(),
      ),
    );
    await tester.pumpAndSettle();

    final leaveFinder = find.byKey(const Key('lobby_leave_btn'));
    await tester.scrollUntilVisible(
      leaveFinder,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(leaveFinder);
    await tester.pumpAndSettle();
    expect(find.text('Leave Lobby'), findsOneWidget);
    await tester.tap(leaveFinder);
    await tester.pumpAndSettle();
    expect(find.text('Leave Lobby?'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Leave Lobby'),
      ),
    );
    await tester.pumpAndSettle();

    expect(guestCtrl.phase, GamePhase.setup);
    expect(guestCtrl.lobby.enabled, isFalse);
    expect(find.text('Host Lobby'), findsOneWidget);
    expect(find.textContaining('Resume:'), findsNothing);
    guestCtrl.dispose();

    // Host also sees icon-only Leave Lobby button at bottom-left in Lobby room
    SharedPreferences.setMockInitialValues({});
    final hostCtrl = GameController(locationService: _FakeLocationService());
    await hostCtrl.initialize();
    await hostCtrl.setStationSourceMode(StationSourceMode.custom);
    await hostCtrl.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
    await hostCtrl.finishHostSetupAndOpenLobby(
      roomCode: 'HOST77',
      publishSetup: false,
    );

    await tester.pumpWidget(
      JetLagApp(
        key: const ValueKey('host_leave_app'),
        controller: hostCtrl,
        startOnMainMenu: false,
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
            const SizedBox.expand(),
      ),
    );
    await tester.pumpAndSettle();

    final hostLeaveBtn = find.byKey(const Key('lobby_leave_btn'));
    await tester.scrollUntilVisible(
      hostLeaveBtn,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(hostLeaveBtn);
    await tester.pumpAndSettle();
    // Host sees expanded Leave Lobby button with text, and End Game is hidden before Round 1 starts
    expect(hostLeaveBtn, findsOneWidget);
    expect(find.text('Leave Lobby'), findsOneWidget);
    expect(find.text('Current Lobby'), findsNothing);
    expect(find.text('Leave while keeping this room active.'), findsNothing);
    expect(find.text('End Game'), findsNothing);
    expect(tester.getSize(hostLeaveBtn).width, greaterThan(220));

    await tester.tap(hostLeaveBtn);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Leave Lobby'),
      ),
    );
    await tester.pumpAndSettle();
    expect(hostCtrl.phase, GamePhase.setup);
    expect(hostCtrl.lobby.enabled, isFalse);
    expect(find.text('Host Lobby'), findsOneWidget);
    hostCtrl.dispose();
  });

  testWidgets(
      'Station Start endgame de-eliminates hiding zone, single-entry matching categories hide, and Custom Radar picks 2nd point on map & preview',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    const stationLoc = GeoPoint(47.3779, 8.5402);
    const insideWestHalf = GeoPoint(47.3779, 8.5365); // ~280m west of Zurich HB

    final seed = JetLagGame.createDefault(
      id: 'g_endgame',
      name: 'Endgame & Matching & Custom Radar',
      size: GameSize.medium, // 500m hiding zone
    ).copyWith(
      role: PlayerRole.seeker,
      gameAreaPoints: const [
        GeoPoint(47.365, 8.525),
        GeoPoint(47.365, 8.560),
        GeoPoint(47.390, 8.560),
        GeoPoint(47.390, 8.525),
      ],
      stationSourceMode: StationSourceMode.custom,
      customStations: const [
        TrainStation(
          id: 'st1',
          name: 'Zurich HB', // 9 letters
          location: stationLoc,
          source: StationSource.custom,
        ),
        TrainStation(
          id: 'st2',
          name: 'Alt-Stett', // also 9 letters -> uniform length; overlaps 500m zone
          location: GeoPoint(47.3779, 8.5495), // ~700m east of Zurich HB
          source: StationSource.custom,
        ),
      ],
      districts: const [
        DistrictBoundary(
          id: 'd1',
          name: 'Only District',
          points: [
            GeoPoint(47.365, 8.525),
            GeoPoint(47.365, 8.560),
            GeoPoint(47.390, 8.560),
            GeoPoint(47.390, 8.525),
          ],
        ),
      ],
      cachedLandmarks: const {
        'hospital': [
          LandmarkPin(name: 'Only Hospital', location: GeoPoint(47.377, 8.550)),
        ],
        'commercialAirport': [
          LandmarkPin(name: 'Only Airport', location: GeoPoint(47.385, 8.545)),
        ],
      },
      elevationGrid: const ElevationGrid(
        minLat: 47.36,
        maxLat: 47.40,
        minLng: 8.52,
        maxLng: 8.56,
        rows: 3,
        cols: 3,
        elevationsMeters: [400, 410, 420, 405, 415, 425, 410, 420, 430],
      ),
      isSetupComplete: true,
      phase: GamePhase.playing,
    );

    final controller = GameController(locationService: _FakeLocationService());
    await controller.initialize();
    await controller.importGamesFromJson(GameTransferService().encodeGame(seed));
    await controller.fetchCurrentLocation();

    // Eliminate west half of Zurich HB's 500m hiding zone via an east-hitting Radar.
    const outsideEndgamePoint = GeoPoint(47.3779, 8.5480); // ~590m east (valid before endgame)
    await controller.addRadarQuestion(
      center: outsideEndgamePoint,
      radiusMeters: 600,
      isHit: true,
    );
    expect(controller.validActiveStationCount, 2);
    expect(
      controller.isStationPointInValidRegion(
        const TrainStation(
          id: 'chk',
          name: 'chk',
          location: insideWestHalf,
          source: StationSource.custom,
        ),
      ),
      isFalse,
    );
    expect(
      controller.isStationPointInValidRegion(
        const TrainStation(
          id: 'chk_out',
          name: 'chk_out',
          location: outsideEndgamePoint,
          source: StationSource.custom,
        ),
      ),
      isTrue,
    );

    // Matching single-entry / uniform-length checks
    expect(controller.activeGame.hasDistrictMatchingData, isFalse);
    expect(controller.activeGame.hasCommercialAirportMatchingData, isFalse);
    expect(controller.activeGame.hasStationNameLengthMatchingData, isFalse);
    expect(
      controller.activeGame.hasDataForMatchingLandmarkCategory(
        MeasuringCategory.hospital,
      ),
      isFalse,
    );
    expect(
      controller.activeGame.hasDataForMatchingLandmarkCategory(
        MeasuringCategory.railStation,
      ),
      isTrue, // 2 distinct stations
    );

    void Function(LatLng)? capturedTap;
    List<Marker> capturedMarkers = const [];
    await tester.pumpWidget(
      JetLagApp(
        controller: controller,
        startOnMainMenu: false,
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
          capturedTap = onTap;
          capturedMarkers = markers;
          return const SizedBox.expand();
        },
      ),
    );
    await tester.pumpAndSettle();

    // 1. Open station pin -> click "Start endgame" -> restores west half of 500m circle
    final stationMarker = capturedMarkers.firstWhere(
      (m) =>
          (m.point.latitude - stationLoc.latitude).abs() < 1e-5 &&
          (m.point.longitude - stationLoc.longitude).abs() < 1e-5,
    );
    (stationMarker.child as GestureDetector).onTap?.call();
    await tester.pumpAndSettle();

    expect(find.text('Zurich HB'), findsOneWidget);
    expect(find.text('Valid'), findsOneWidget);
    expect(find.textContaining('Choose as Hiding Zone'), findsNothing);
    expect(find.text('Radar Center'), findsNothing);
    expect(find.text('Landmark'), findsNothing);
    expect(find.text('Center Map'), findsNothing);
    expect(find.text('Start endgame'), findsOneWidget);
    await tester.tap(find.text('Start endgame'));
    await tester.pumpAndSettle();

    expect(find.text('Endgame Started!'), findsNothing);
    expect(controller.activeGame.endgameStation, stationLoc);
    // Everything outside the 500m endgame circle is eliminated, all other stations invalid,
    // and previously eliminated area inside the endgame circle is restored.
    expect(
      controller.analysis.remainingAreaSqKm,
      closeTo(0.785, 0.08),
    );
    expect(controller.validActiveStationCount, 1);
    expect(find.text('1/2 stations'), findsOneWidget);
    expect(
      controller.isStationPointInValidRegion(
        const TrainStation(
          id: 'chk',
          name: 'chk',
          location: insideWestHalf,
          source: StationSource.custom,
        ),
      ),
      isTrue,
    );
    expect(
      controller.isStationPointInValidRegion(
        const TrainStation(
          id: 'chk_out',
          name: 'chk_out',
          location: outsideEndgamePoint,
          source: StationSource.custom,
        ),
      ),
      isFalse,
    );

    // Subsequent endgame Radar narrows down inside the restored circle
    await controller.addRadarQuestion(
      center: stationLoc,
      radiusMeters: 200,
      isHit: true,
    );
    await tester.pumpAndSettle();
    expect(
      controller.isStationPointInValidRegion(
        const TrainStation(
          id: 'chk',
          name: 'chk',
          location: insideWestHalf,
          source: StationSource.custom,
        ),
      ),
      isFalse,
    );

    // 2. Single-entry Matching categories are omitted in Matching sheet
    await tester.tap(find.text('Matching'));
    await tester.pumpAndSettle();
    expect(find.text('Transit'), findsNothing);
    expect(find.text('District & City'), findsNothing);
    expect(find.text('Landmarks'), findsOneWidget); // 2 Train Stations
    await tester.tap(find.text('Landmarks'));
    await tester.pumpAndSettle();
    expect(find.text('Rail Station'), findsOneWidget);
    expect(find.text('Hospital'), findsNothing);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    // 3. Custom Radar: pick radius via 2nd point Tap Map & adjust in Map preview
    await tester.tap(find.text('Radar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Custom'));
    await tester.pumpAndSettle();
    expect(find.text('Size by 2nd Point'), findsOneWidget);
    await tester.tap(find.byKey(const Key('radar_custom_edge_tap_btn')));
    await tester.pumpAndSettle();

    expect(controller.activeTool, MapPlacementTool.radarEdge);
    expect(find.textContaining('Tap map to set radar size'), findsOneWidget);
    capturedTap!(const LatLng(47.3869, 8.5402)); // ~1 km north of station
    await tester.pumpAndSettle();
    expect(controller.draftRadarRadiusMeters, inInclusiveRange(800, 1200));

    // Return to Radar sheet -> switch to Preview Map -> tap again to resize
    await tester.tap(find.byTooltip('Return'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Map'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('tap map to resize'), findsOneWidget);

    capturedTap!(const LatLng(47.3959, 8.5402)); // ~2.1 km north of GPS
    await tester.pumpAndSettle();
    expect(controller.draftRadarRadiusMeters, inInclusiveRange(1800, 2300));

    // Reopen station detail to verify Exit endgame matches Start endgame style (minus extra text, Icons.close icon) and restores pre-endgame state
    await tester.tap(find.textContaining('tap map to resize'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    (stationMarker.child as GestureDetector).onTap?.call();
    await tester.pumpAndSettle();
    expect(find.textContaining('Endgame active'), findsNothing);
    expect(find.text('Exit endgame'), findsOneWidget);
    expect(find.byIcon(Icons.close), findsOneWidget);
    final exitButton = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('Exit endgame'),
        matching: find.byType(FilledButton),
      ),
    );
    expect(
      exitButton.style?.backgroundColor?.resolve(<WidgetState>{}),
      Colors.deepOrange.shade700,
    );
    await tester.tap(find.text('Exit endgame'));
    await tester.pumpAndSettle();
    expect(find.text('Endgame Ended'), findsNothing);
    expect(controller.activeGame.endgameStation, isNull);

    controller.dispose();
  });

  testWidgets(
      'Cached Data & Lobbies lists active lobbies, marks most recent, and leaves them cleanly',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final client = MockClient((req) async => http.Response('null', 200));

    final older = JetLagGame.createDefault(
      id: 'lobby-alpha',
      name: 'Alpha Lobby',
    ).copyWith(
      updatedAt: DateTime(2026, 6, 1, 9, 0),
      phase: GamePhase.lobby,
      role: PlayerRole.seeker,
      lobby: const GameLobbyState(
        enabled: true,
        liveSyncEnabled: true,
        roomCode: 'ALPH01',
        localPlayerId: 'dev-1',
      ),
    );
    final newer = JetLagGame.createDefault(
      id: 'lobby-zeta',
      name: 'Zeta Lobby',
    ).copyWith(
      updatedAt: DateTime(2026, 6, 1, 11, 30),
      phase: GamePhase.playing,
      role: PlayerRole.hider,
      lobby: const GameLobbyState(
        enabled: true,
        liveSyncEnabled: true,
        roomCode: 'ZETA02',
        localPlayerId: 'dev-1',
      ),
    );

    final store = GameStorageService();
    await store.saveAll([older, newer], newer.id);

    final controller = GameController(
      storage: store,
      locationService: _FakeLocationService(),
      lobbySyncService: LobbySyncService(client: client),
    );
    await controller.initialize();

    await tester.pumpWidget(
      MaterialApp(
        home: CachedDataScreen(controller: controller),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Cached Data & Lobbies'), findsOneWidget);
    expect(find.text('Active Lobbies'), findsOneWidget);
    expect(find.text('Zeta Lobby'), findsOneWidget);
    expect(find.text('Alpha Lobby'), findsOneWidget);
    expect(find.text('Most Recent'), findsOneWidget);
    // Zeta Lobby is newer so its top coordinate is above Alpha Lobby
    expect(
      tester.getTopLeft(find.text('Zeta Lobby')).dy,
      lessThan(tester.getTopLeft(find.text('Alpha Lobby')).dy),
    );

    // Leave Alpha Lobby (the second item)
    final leaveButtons = find.text('Leave');
    expect(leaveButtons, findsNWidgets(2));
    await tester.tap(leaveButtons.at(1));
    await tester.pumpAndSettle();
    expect(find.text('Leave Lobby?'), findsOneWidget);
    await tester.tap(find.text('Leave Lobby'));
    await tester.pumpAndSettle();

    expect(find.text('Alpha Lobby'), findsNothing);
    expect(find.text('Zeta Lobby'), findsOneWidget);
    expect(find.text('Most Recent'), findsOneWidget);

    // Leave Zeta Lobby (the most recent / current lobby)
    await tester.tap(find.text('Leave'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Leave Lobby'));
    await tester.pumpAndSettle();

    expect(find.text('Zeta Lobby'), findsNothing);
    expect(find.text('No active lobbies on this device.'), findsOneWidget);
    expect(controller.activeLobbyGames, isEmpty);

    controller.dispose();
  });

  testWidgets(
      '1-second round clock ticks and modal keyboard viewInsets do not rebuild Map canvas',
      (WidgetTester tester) async {
    final controller = GameController(locationService: _FakeLocationService());
    await controller.initialize();
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      6000,
    );
    await controller.setStationSourceMode(StationSourceMode.custom);
    await controller.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
    await controller.completeSetup();
    await controller.confirmHidingZoneAndStartPlaying(
      station: const GeoPoint(47.3779, 8.5402),
    );
    expect(controller.isRoundTimerRunning, isTrue);

    var mapBuilds = 0;
    await tester.pumpWidget(
      JetLagApp(
        controller: controller,
        startOnMainMenu: false,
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
          mapBuilds++;
          return const SizedBox.expand();
        },
      ),
    );
    await tester.pumpAndSettle();
    final baselineBuilds = mapBuilds;

    // 3 seconds of live round clock ticks must update timer text without rebuilding the map canvas
    await tester.pump(const Duration(seconds: 3));
    expect(mapBuilds, baselineBuilds);

    // Open Radar sheet -> Custom radius -> simulate keyboard viewInsets resizing to 320px
    await tester.tap(find.text('Radar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Custom'));
    await tester.pumpAndSettle();

    final buildsBeforeKeyboard = mapBuilds;
    tester.view.viewInsets = const FakeViewPadding(bottom: 960);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(mapBuilds, buildsBeforeKeyboard);

    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    controller.dispose();
  });

  testWidgets(
      'Main Menu shows Resume card for most recent saved active lobby even when active slot is setup',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final savedActive = JetLagGame.createDefault(
      id: 'saved-lobby-1',
      name: 'Saved Zurich Lobby',
    ).copyWith(
      updatedAt: DateTime(2026, 6, 1, 14),
      phase: GamePhase.lobby,
      role: PlayerRole.seeker,
      isSetupComplete: true,
      lobby: const GameLobbyState(
        enabled: true,
        liveSyncEnabled: true,
        roomCode: 'ZURICH1',
      ),
    );
    final setupPlaceholder = JetLagGame.createDefault(
      id: 'setup-slot',
      name: 'Game 1 (Medium)',
    );
    final store = GameStorageService();
    await store.saveAll([setupPlaceholder, savedActive], setupPlaceholder.id);

    final controller = GameController(
      storage: store,
      locationService: _FakeLocationService(),
      lobbySyncService: LobbySyncService(
        client: MockClient((_) async => http.Response('null', 200)),
      ),
    );
    await controller.initialize();
    expect(controller.phase, GamePhase.setup);
    expect(controller.resumableGame?.id, 'saved-lobby-1');

    await tester.pumpWidget(
      JetLagApp(
        controller: controller,
        startOnMainMenu: true,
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
            const SizedBox.expand(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Resume: Saved Zurich Lobby'), findsOneWidget);
    await tester.tap(find.text('Resume: Saved Zurich Lobby'));
    await tester.pumpAndSettle();

    expect(controller.activeGame.id, 'saved-lobby-1');
    expect(controller.phase, GamePhase.lobby);
    expect(find.text('ZURICH1'), findsWidgets);

    controller.dispose();
  });

  testWidgets(
      'Tentacles sheet greys out and disables unloaded or out-of-range categories',
      (WidgetTester tester) async {
    final mockLandmarkClient = MockClient((request) async {
      final q = request.url.queryParameters['q'] ?? '';
      if (q == '[tourism=museum]') {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode([
              {
                'name': 'Nearby Museum',
                'lat': '47.3775',
                'lon': '8.5425',
              },
            ]),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      if (q == '[amenity=library]') {
        // Inside the 15 km city region, but outside the 1.6 km Tentacles range from seeker
        return http.Response.bytes(
          utf8.encode(
            jsonEncode([
              {
                'name': 'Far Library',
                'lat': '47.4500',
                'lon': '8.5417',
              },
            ]),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response('[]', 200);
    });

    final controller = GameController(
      locationService: _FakeLocationService(),
      landmarkService: LandmarkSearchService(client: mockLandmarkClient),
    );
    await controller.initialize();
    await controller.setGameSize(GameSize.medium);
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      15000,
    );
    await controller.setStationSourceMode(StationSourceMode.custom);
    await controller.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
    await controller.preloadLandmarkCategories([MeasuringCategory.museum]);
    await controller.preloadLandmarkCategories([MeasuringCategory.library]);
    await controller.completeSetup();
    await controller.updateLobbyConfig(enabled: true, roomCode: 'JET-TNDA');
    await controller.setGroupGpsManual(
      team: PlayerRole.seeker,
      location: const GeoPoint(47.3769, 8.5417),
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
        }) =>
            Container(key: const Key('mock_osm_map')),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Tentacles'));
    await tester.pumpAndSettle();

    final pickerFinder = find.byType(QuestionOptionPickerField<TentacleCategory>);
    expect(pickerFinder, findsOneWidget);
    final picker = tester
        .widget<QuestionOptionPickerField<TentacleCategory>>(pickerFinder);

    // Museums has a nearby landmark -> enabled
    expect(picker.itemEnabledBuilder?.call(TentacleCategory.museums), isTrue);
    // Libraries has a landmark in region, but none within 1.6 km of Seeker -> disabled
    expect(picker.itemEnabledBuilder?.call(TentacleCategory.libraries), isFalse);
    // Movie Theaters has no landmarks loaded -> disabled
    expect(
      picker.itemEnabledBuilder?.call(TentacleCategory.movieTheaters),
      isFalse,
    );

    // Opening the picker shows clear disabled reasons for unavailable categories
    await tester.tap(pickerFinder);
    await tester.pumpAndSettle();
    expect(find.text('None in range'), findsWidgets);
    expect(find.text('No data loaded'), findsWidgets);

    controller.dispose();
  });

  testWidgets(
      'Map HUD Sync Lobby icon stays still on automatic updates and spins only when pressed',
      (tester) async {
    Completer<http.Response>? pendingPoll;
    final client = MockClient((req) async {
      final active = pendingPoll;
      if (active != null && !active.isCompleted) {
        return active.future;
      }
      return http.Response('{}', 200);
    });
    final controller = GameController(
      locationService: _MockBackgroundLocationService(),
      lobbySyncService: LobbySyncService(client: client),
    );
    await controller.initialize();
    await controller.updateLobbyConfig(
      relayBaseUrl: 'https://test-proj.firebasedatabase.app',
    );
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      5000,
    );
    await controller.hostLobby(roomCode: 'SYNCHUD');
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

    final syncBtnFinder = find.byTooltip('Sync Lobby');
    expect(syncBtnFinder, findsOneWidget);
    expect(
      find.descendant(of: syncBtnFinder, matching: find.byIcon(Icons.sync)),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: syncBtnFinder,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsNothing,
    );

    // Automatic background poll leaves the Sync Lobby icon stationary and enabled.
    pendingPoll = Completer<http.Response>();
    final autoFuture = controller.syncLobbyNow(fetchLocationFirst: false);
    await tester.pump();
    expect(
      find.descendant(of: syncBtnFinder, matching: find.byIcon(Icons.sync)),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: syncBtnFinder,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsNothing,
    );
    pendingPoll.complete(http.Response('{}', 200));
    await autoFuture;
    await tester.pump();

    // Tapping the Sync Lobby button yourself shows the progress spinner until finished.
    pendingPoll = Completer<http.Response>();
    await tester.tap(syncBtnFinder);
    await tester.pump();
    expect(
      find.descendant(
        of: syncBtnFinder,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: syncBtnFinder, matching: find.byIcon(Icons.sync)),
      findsNothing,
    );

    pendingPoll.complete(http.Response('{}', 200));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: syncBtnFinder, matching: find.byIcon(Icons.sync)),
      findsOneWidget,
    );

    controller.dispose();
  });

  testWidgets(
      'Settings Sync Server card saves, validates, and clears Firebase Database URL',
      (tester) async {
    final controller = GameController(locationService: _FakeLocationService());
    await controller.initialize();
    expect(controller.defaultRelayBaseUrl, '');

    await tester.pumpWidget(
      JetLagApp(
        controller: controller,
        startOnMainMenu: true,
      ),
    );
    await tester.pumpAndSettle();

    // Open Settings from Main Menu
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();

    final urlField = find.byKey(const Key('settings_firebase_url_field'));
    final saveBtn = find.byKey(const Key('settings_save_firebase_url_btn'));
    await tester.scrollUntilVisible(
      saveBtn,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(urlField, findsOneWidget);

    await tester.enterText(
      urlField,
      'https://custom-db-default-rtdb.firebasedatabase.app/',
    );
    await tester.ensureVisible(saveBtn);
    await tester.pumpAndSettle();
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();

    expect(
      controller.defaultRelayBaseUrl,
      'https://custom-db-default-rtdb.firebasedatabase.app',
    );
    expect(controller.hasConfiguredRelayUrl, isTrue);

    await tester.tap(find.byTooltip('Clear URL'));
    await tester.pumpAndSettle();
    expect(controller.defaultRelayBaseUrl, '');
    expect(controller.hasConfiguredRelayUrl, isFalse);

    controller.dispose();
  });

  testWidgets('GPS pin popup displays Last updated X seconds ago row',
      (tester) async {
    final controller = GameController(locationService: _FakeLocationService());
    await controller.initialize();

    expect(
      formatGpsUpdatedAgo(
        DateTime(2026, 12, 24, 5, 0, 0),
        now: DateTime(2026, 12, 24, 5, 0, 12),
      ),
      '12 seconds ago',
    );
    expect(
      formatGpsUpdatedAgo(
        DateTime(2026, 12, 24, 5, 0, 0),
        now: DateTime(2026, 12, 24, 5, 0, 1),
      ),
      '1 second ago',
    );
    expect(
      formatGpsUpdatedAgo(
        DateTime(2026, 12, 24, 5, 0, 0),
        now: DateTime(2026, 12, 24, 5, 2, 10),
      ),
      '2 minutes ago',
    );

    var liveUpdatedAt = DateTime.now().subtract(const Duration(seconds: 18));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => showGpsInfoPopup(
                ctx,
                controller,
                position: const GeoPoint(47.3769, 8.5417),
                title: 'Alex (Seeker)',
                updatedAt: liveUpdatedAt,
                updatedAtProvider: () => liveUpdatedAt,
              ),
              child: const Text('Open GPS Info'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open GPS Info'));
    await tester.pumpAndSettle();

    expect(find.text('Alex (Seeker)'), findsOneWidget);
    expect(find.text('Last updated'), findsOneWidget);
    expect(find.textContaining('seconds ago'), findsOneWidget);

    // When controller notifies with a fresh GPS update, the open popup refreshes live.
    liveUpdatedAt = DateTime.now();
    await controller.setGroupGpsManual(
      team: PlayerRole.seeker,
      location: const GeoPoint(47.3769, 8.5417),
      sender: 'Alex',
      publishIfLive: false,
    );
    await tester.pump();
    expect(
      find.text('0 seconds ago').evaluate().isNotEmpty ||
          find.text('1 second ago').evaluate().isNotEmpty,
      isTrue,
    );

    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    controller.dispose();
  });

  testWidgets(
    'Unloaded Sea Level is removed from Measuring, Thermometer requires target range to submit, and QR invite embeds Firebase URL',
    (tester) async {
      final controller = GameController(locationService: _FakeLocationService());
      await controller.initialize();
      await controller.setPresetCircleGameArea(
        const GeoPoint(47.3769, 8.5417),
        8000,
      );
      await controller.setStationsAndDistrictsForTest(
        stations: const [
          TrainStation(
            id: 's1',
            name: 'Zurich HB',
            location: GeoPoint(47.3779, 8.5402),
            source: StationSource.api,
          ),
        ],
      );
      await controller.completeSetup();
      await controller.setRole(PlayerRole.seeker, forceDebug: true);

      // 1. Sea Level is NOT available in Measuring when elevationGrid is not loaded
      expect(controller.activeGame.hasElevationGrid, isFalse);
      expect(
        controller.activeGame.availableMeasuringCategories,
        isNot(contains(MeasuringCategory.seaLevel)),
      );

      await tester.pumpWidget(
        JetLagApp(
          controller: controller,
          startOnMainMenu: false,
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
              const SizedBox.expand(),
        ),
      );
      await tester.pumpAndSettle();

      // Open Measuring sheet -> open category selector -> Sea Level is absent
      await tester.tap(find.text('Measure'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('measuring_category_selector')));
      await tester.pumpAndSettle();
      expect(find.text('Sea Level'), findsNothing);
      await tester.tap(find.byTooltip('Close').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Close').last);
      await tester.pumpAndSettle();

      // 2. Thermometer requires A->B distance >= target range to submit
      const pointA = GeoPoint(47.3769, 8.5417);
      // ~300 m north (less than 800 m minimum preset!)
      final shortPointB = GeoMath.destinationPoint(pointA, 300, 0);
      // ~900 m north (meets 800 m minimum preset!)
      final validPointB = GeoMath.destinationPoint(pointA, 900, 0);
      controller.setDraftThermoStart(pointA);
      controller.setDraftThermoEnd(shortPointB);

      await tester.tap(find.text('Thermo'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Need'), findsOneWidget);

      final hotterDisabled = tester.widget<FilledButton>(
        find.ancestor(
          of: find.text('HOTTER (Near B)'),
          matching: find.byType(FilledButton),
        ),
      );
      final colderDisabled = tester.widget<FilledButton>(
        find.ancestor(
          of: find.text('COLDER (Near A)'),
          matching: find.byType(FilledButton),
        ),
      );
      expect(hotterDisabled.onPressed, isNull);
      expect(colderDisabled.onPressed, isNull);

      // Once B meets the 800 m target range, HOTTER/COLDER submit buttons become enabled
      controller.setDraftThermoEnd(validPointB);
      await tester.pumpAndSettle();
      final hotterEnabled = tester.widget<FilledButton>(
        find.ancestor(
          of: find.text('HOTTER (Near B)'),
          matching: find.byType(FilledButton),
        ),
      );
      expect(hotterEnabled.onPressed, isNotNull);
      await tester.tap(find.byTooltip('Close').last);
      await tester.pumpAndSettle();

      // 3. QR code invite always embeds the active Firebase URL
      const fbUrl =
          'https://demo-proj-default-rtdb.europe-west1.firebasedatabase.app';
      await controller.updateLobbyConfig(
        enabled: true,
        isHost: true,
        roomCode: 'QRTEST1234',
        relayBaseUrl: fbUrl,
      );
      await tester.pumpAndSettle();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showLobbyInviteSheet(ctx, controller),
                child: const Text('Open QR'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open QR'));
      await tester.pumpAndSettle();

      final builtInvite = buildLobbyInviteForController(controller);
      expect(builtInvite.relayBaseUrl, fbUrl);
      final parsedQr = LobbyInvite.tryParse(Uri.parse(builtInvite.toString()));
      expect(parsedQr, isNotNull);
      expect(parsedQr!.roomCode, 'QRTEST1234');
      expect(parsedQr.relayBaseUrl, fbUrl);

      final qrWidget = tester.widget<QrImageView>(find.byType(QrImageView));
      expect(qrWidget, isNotNull);
      expect(find.text('QRTEST1234'), findsOneWidget);

      await tester.tap(find.byTooltip('Close').last);
      await tester.pumpAndSettle();
      controller.dispose();
    },
  );

  testWidgets(
    'Matched rail station landmark icon is hidden when station GPS pins are enabled and Thermometer shows A/B badges',
    (tester) async {
      final controller = GameController(locationService: _FakeLocationService());
      await controller.initialize();
      const stationLoc = GeoPoint(47.3779, 8.5402);
      const seekerLoc = GeoPoint(47.3769, 8.5417);
      const thermoEnd = GeoPoint(47.3860, 8.5490);
      await controller.setPresetCircleGameArea(seekerLoc, 8000);
      await controller.setStationsAndDistrictsForTest(
        stations: const [
          TrainStation(
            id: 'st_hb',
            name: 'Zurich HB',
            location: stationLoc,
            source: StationSource.api,
          ),
        ],
      );
      await controller.completeSetup();
      await controller.setRole(PlayerRole.seeker, forceDebug: true);
      await controller.addMeasuringQuestion(
        seekerPosition: seekerLoc,
        landmarks: const [stationLoc],
        category: MeasuringCategory.railStation,
        isCloser: true,
      );
      await controller.addThermometerQuestion(
        start: seekerLoc,
        end: thermoEnd,
        isHotter: true,
      );

      List<Polyline> capturedPolylines = const [];
      List<Marker> capturedMarkers = const [];
      await tester.pumpWidget(
        JetLagApp(
          controller: controller,
          startOnMainMenu: false,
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
            capturedPolylines = polylines;
            capturedMarkers = markers;
            return Stack(
              key: const Key('thermo_station_test_map'),
              children: [for (final m in markers) m.child],
            );
          },
        ),
      );
      await tester.pumpAndSettle();

      final mapFinder = find.byKey(const Key('thermo_station_test_map'));
      // Station GPS pins are enabled -> only the station GPS pin (size 15) is shown;
      // the purple matched rail-station landmark icon ('Rail Station: Zurich HB') is suppressed
      expect(controller.activeGame.showStationsOnMap, isTrue);
      expect(
        find.descendant(
          of: mapFinder,
          matching: find.byTooltip('Rail Station: Zurich HB'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: mapFinder, matching: find.byIcon(Icons.train)),
        findsOneWidget,
      );
      // Dashed match line to nearest station is still drawn
      expect(
        capturedPolylines.any(
          (p) =>
              p.points.length == 2 &&
              (p.points.last.latitude - stationLoc.latitude).abs() < 1e-5,
        ),
        isTrue,
      );

      // Thermometer shows thermostat icon + A and B badges with plain A->B line (no arrowhead)
      expect(
        find.descendant(of: mapFinder, matching: find.byIcon(Icons.thermostat)),
        findsNWidgets(2),
      );
      expect(find.descendant(of: mapFinder, matching: find.text('A')), findsOneWidget);
      expect(find.descendant(of: mapFinder, matching: find.text('B')), findsOneWidget);
      expect(
        capturedPolylines.any((p) => p.points.length == 3),
        isFalse,
      );
      expect(capturedMarkers, isNotEmpty);

      // Turning station GPS pins OFF restores the purple matched rail-station landmark marker
      await controller.setShowStationsOnMap(false);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: mapFinder,
          matching: find.byTooltip('Rail Station: Zurich HB'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: mapFinder, matching: find.byIcon(Icons.train)),
        findsOneWidget,
      );

      controller.dispose();
    },
  );

  testWidgets(
    'Settings GPS card offers Off, Only while using app, and Background GPS, defaults to Off, and persists selection',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = GameController(locationService: _FakeLocationService());
      await controller.initialize();
      expect(controller.gpsTrackingMode, GpsTrackingMode.off);
      expect(controller.gpsSharingEnabled, isFalse);
      expect(controller.backgroundGpsEnabled, isFalse);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsTab(controller: controller, designOnly: true),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final offFinder = find.byKey(const Key('settings_gps_mode_off'));
      final whileUsingFinder = find.byKey(
        const Key('settings_gps_mode_while_using'),
      );
      final bgFinder = find.byKey(const Key('settings_gps_mode_background'));
      await tester.scrollUntilVisible(
        bgFinder,
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('GPS'), findsOneWidget);
      expect(offFinder, findsOneWidget);
      expect(whileUsingFinder, findsOneWidget);
      expect(bgFinder, findsOneWidget);
      expect(find.text('Off'), findsOneWidget);
      expect(find.text('Only while using app'), findsOneWidget);
      expect(find.text('Background GPS'), findsOneWidget);

      // Select "Only while using app"
      await tester.tap(whileUsingFinder);
      await tester.pumpAndSettle();
      expect(controller.gpsTrackingMode, GpsTrackingMode.whileUsingApp);
      expect(controller.gpsSharingEnabled, isTrue);
      expect(controller.backgroundGpsEnabled, isFalse);

      final reloadedWhileUsing = GameController(
        locationService: _FakeLocationService(),
      );
      await reloadedWhileUsing.initialize();
      expect(reloadedWhileUsing.gpsTrackingMode, GpsTrackingMode.whileUsingApp);
      reloadedWhileUsing.dispose();

      // Select "Background GPS"
      await tester.tap(bgFinder);
      await tester.pumpAndSettle();
      expect(controller.gpsTrackingMode, GpsTrackingMode.background);
      expect(controller.gpsSharingEnabled, isTrue);
      expect(controller.backgroundGpsEnabled, isTrue);

      // Verify 1-tap Phone Settings shortcuts appear on Android and invoke native intents
      final invokedMethods = <String>[];
      const lobbyChannel = MethodChannel('com.example.jetlag_app/lobby_sync');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        lobbyChannel,
        (call) async {
          invokedMethods.add(call.method);
          return true;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          lobbyChannel,
          null,
        ),
      );

      final appPermBtn = find.byKey(
        const Key('settings_open_app_permissions_btn'),
      );
      final batteryBtn = find.byKey(
        const Key('settings_open_battery_settings_btn'),
      );
      final gpsBtn = find.byKey(const Key('settings_open_gps_settings_btn'));
      await tester.scrollUntilVisible(
        gpsBtn,
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(appPermBtn, findsOneWidget);
      expect(batteryBtn, findsOneWidget);
      expect(gpsBtn, findsOneWidget);

      await tester.tap(appPermBtn);
      await tester.tap(batteryBtn);
      await tester.tap(gpsBtn);
      await tester.pump();
      expect(
        invokedMethods,
        containsAllInOrder([
          'openAppSettings',
          'openBatterySettings',
          'openLocationSourceSettings',
        ]),
      );

      // Verify Background GPS persisted across fresh controller instance
      final reloadedBg = GameController(locationService: _FakeLocationService());
      await reloadedBg.initialize();
      expect(reloadedBg.gpsTrackingMode, GpsTrackingMode.background);
      expect(reloadedBg.backgroundGpsEnabled, isTrue);
      reloadedBg.dispose();

      // Select "Off" and verify persisted
      await tester.scrollUntilVisible(
        offFinder,
        -150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(offFinder);
      await tester.pumpAndSettle();
      expect(controller.gpsTrackingMode, GpsTrackingMode.off);

      final reloadedOff = GameController(locationService: _FakeLocationService());
      await reloadedOff.initialize();
      expect(reloadedOff.gpsTrackingMode, GpsTrackingMode.off);
      reloadedOff.dispose();

      controller.dispose();
    },
  );

  testWidgets(
    'Player GPS pin popup shows metric Distance from you and omits it for own dot',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = GameController(locationService: _FakeLocationService());
      await controller.initialize();
      const myPos = GeoPoint(47.3769, 8.5417);
      final targetPos = GeoMath.destinationPoint(myPos, 1500, 0);
      controller.setMockGpsEnabled(true, initialLocation: myPos);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Column(
                children: [
                  ElevatedButton(
                    onPressed: () => showGpsInfoPopup(
                      ctx,
                      controller,
                      position: targetPos,
                      title: 'Alex (Seeker)',
                      pinRole: PlayerRole.seeker,
                    ),
                    child: const Text('Open Other Pin'),
                  ),
                  ElevatedButton(
                    onPressed: () => showGpsInfoPopup(
                      ctx,
                      controller,
                      position: myPos,
                      title: 'Your Position (Seeker)',
                      isOwnPosition: true,
                      pinRole: PlayerRole.seeker,
                    ),
                    child: const Text('Open Own Pin'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Other Pin'));
      await tester.pumpAndSettle();
      expect(find.text('Distance from you'), findsOneWidget);
      expect(find.text('1.50 km'), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Own Pin'));
      await tester.pumpAndSettle();
      expect(find.text('Distance from you'), findsNothing);

      controller.dispose();
    },
  );

  testWidgets(
    'Curse casting cost shows in custom curse dialog, popup, push notification, and cursed question panel',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final db = <String, dynamic>{};
      var pushCounter = 0;
      final client = MockClient((req) async {
        var path = req.url.path;
        if (path.endsWith('.json')) {
          path = path.substring(0, path.length - 5);
        }
        final segs = path.split('/').where((s) => s.isNotEmpty).toList();
        dynamic getAt() {
          dynamic cur = db;
          for (final s in segs) {
            if (cur is Map<String, dynamic>) {
              cur = cur[s];
            } else {
              return null;
            }
          }
          return cur;
        }

        void setAtPath(List<String> targetSegs, dynamic val) {
          if (targetSegs.isEmpty) return;
          var cur = db;
          for (var i = 0; i < targetSegs.length - 1; i++) {
            cur = cur.putIfAbsent(targetSegs[i], () => <String, dynamic>{})
                as Map<String, dynamic>;
          }
          cur[targetSegs.last] = val;
        }

        if (req.method == 'GET') {
          return http.Response(jsonEncode(getAt()), 200);
        }
        if (req.method == 'PUT') {
          setAtPath(segs, jsonDecode(req.body));
          return http.Response(req.body, 200);
        }
        if (req.method == 'POST') {
          pushCounter++;
          setAtPath([...segs, 'p$pushCounter'], jsonDecode(req.body));
          return http.Response(jsonEncode({'name': 'p$pushCounter'}), 200);
        }
        if (req.method == 'PATCH') {
          final incoming = jsonDecode(req.body) as Map<String, dynamic>;
          final existing = getAt();
          final merged = <String, dynamic>{
            if (existing is Map<String, dynamic>) ...existing,
            ...incoming,
          };
          setAtPath(segs, merged);
          return http.Response(jsonEncode(merged), 200);
        }
        return http.Response('null', 200);
      });

      const fbUrl = 'https://jetlag-test.europe-west1.firebasedatabase.app';
      final hider = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await hider.initialize();
      await hider.setDefaultRelayBaseUrl(fbUrl);
      await hider.setPresetCircleGameArea(
        const GeoPoint(47.3769, 8.5417),
        5000,
      );
      await hider.setStationSourceMode(StationSourceMode.custom);
      await hider.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
      await hider.setRole(PlayerRole.hider);
      await hider.finishHostSetupAndOpenLobby(roomCode: 'COST01');

      SharedPreferences.setMockInitialValues({});
      final seekerNotifs = _RecordingNotificationService();
      final seeker = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
        notificationService: seekerNotifs,
      );
      await seeker.initialize();
      await seeker.setDefaultRelayBaseUrl(fbUrl);
      await seeker.joinLobbyAndPullSetup('COST01');
      await seeker.setRole(PlayerRole.seeker);
      await hider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);

      await hider.startGameFromLobby();
      await hider.completeHidingTimerNow();
      await hider.confirmHidingZoneAndStartPlaying(
        station: const GeoPoint(47.3779, 8.5402),
      );
      await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(seeker.phase, GamePhase.playing);

      // 1. Hider adds a custom curse with an informational casting cost via UI
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: TimersAndCardsTab(controller: hider)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add Curse'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Custom'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextField, 'Curse Name'),
        'Curse of the Coffee Break',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Clear Requirement / Effect'),
        'Drink an espresso before asking another question.',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Casting Cost (optional)'),
        'Discard 1 card.',
      );
      await tester.tap(find.text('Cannot ask questions until cleared'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();

      expect(find.text('Curse of the Coffee Break'), findsOneWidget);
      expect(find.text('Casting Cost'), findsOneWidget);
      expect(find.text('Discard 1 card.'), findsOneWidget);

      // 2. Seeker receives push notification, Curse Played popup, and sees casting cost on cursed question panel
      await tester.pumpWidget(
        JetLagApp(
          controller: seeker,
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

      await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      await tester.pumpAndSettle();

      // Push notification includes casting cost
      expect(
        seekerNotifs.sent.any(
          (n) =>
              n.title == 'Curse Played: Curse of the Coffee Break' &&
              n.body.contains('Casting cost: Discard 1 card.'),
        ),
        isTrue,
      );

      // Curse Played popup shows casting cost box
      expect(find.text('Curse Played'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Casting Cost'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Discard 1 card.'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      // Cursed question panel on the Map tab stays clean without casting cost
      expect(find.text('Cursed! Cannot send questions'), findsOneWidget);
      expect(find.text('Casting Cost'), findsNothing);
      expect(find.text('Discard 1 card.'), findsNothing);

      hider.dispose();
      seeker.dispose();
    },
  );

  testWidgets(
    'Game Setup autofills Firebase URL from Settings default, Host can edit it in Lobby until Round 1 starts, and joiner hides it',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      const defaultUrl =
          'https://settings-default-rtdb.europe-west1.firebasedatabase.app';
      const customSetupUrl =
          'https://setup-lobby-rtdb.europe-west1.firebasedatabase.app';
      const updatedLobbyUrl =
          'https://updated-lobby-rtdb.europe-west1.firebasedatabase.app';

      final mockClient = MockClient((req) async {
        if (req.method == 'PUT') {
          return http.Response(req.body, 200);
        }
        if (req.method == 'POST') {
          return http.Response(jsonEncode({'name': 'k1'}), 200);
        }
        if (req.method == 'GET') {
          return http.Response('null', 200);
        }
        return http.Response('null', 200);
      });

      final controller = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: mockClient),
      );
      await controller.initialize();
      await controller.setDefaultRelayBaseUrl(defaultUrl);
      await controller.beginHostSetupDraft();
      await controller.setPresetCircleGameArea(
        const GeoPoint(47.3769, 8.5417),
        5000,
      );
      await controller.setStationSourceMode(StationSourceMode.custom);
      await controller.importCustomStationsFromText(
        'Zurich HB, 47.3779, 8.5402',
      );

      // 1. GameSetupScreen Step 4 autofills from Settings default & allows overriding per-lobby
      await tester.pumpWidget(
        MaterialApp(
          home: GameSetupScreen(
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
                Container(key: const Key('mock_setup_map')),
            onSetupFinished: () async {
              await controller.finishHostSetupAndOpenLobby(
                roomCode: 'UIURL01',
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      final setupFieldFinder = find.byKey(const Key('setup_firebase_url_field'));
      await tester.scrollUntilVisible(
        setupFieldFinder,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(setupFieldFinder).controller!.text,
        defaultUrl,
      );

      await tester.enterText(setupFieldFinder, customSetupUrl);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open Lobby'));
      await tester.pumpAndSettle();

      expect(controller.phase, GamePhase.lobby);
      expect(controller.lobby.relayBaseUrl, customSetupUrl);
      expect(controller.defaultRelayBaseUrl, defaultUrl);

      // 2. Host LobbyPanel shows editable Firebase URL before Round 1 starts
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: controller,
              builder: (_, _) => SingleChildScrollView(
                child: LobbyPanel(controller: controller),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final lobbyFieldFinder = find.byKey(const Key('lobby_firebase_url_field'));
      final lobbySaveBtn = find.byKey(const Key('lobby_save_firebase_url_btn'));
      expect(lobbyFieldFinder, findsOneWidget);
      expect(lobbySaveBtn, findsOneWidget);
      expect(tester.widget<TextField>(lobbyFieldFinder).enabled, isTrue);
      expect(
        tester.widget<TextField>(lobbyFieldFinder).controller!.text,
        customSetupUrl,
      );

      await tester.enterText(lobbyFieldFinder, updatedLobbyUrl);
      await tester.tap(lobbySaveBtn);
      await tester.pumpAndSettle();

      expect(controller.lobby.relayBaseUrl, updatedLobbyUrl);
      expect(controller.defaultRelayBaseUrl, defaultUrl);
      expect(
        buildLobbyInviteForController(controller).relayBaseUrl,
        updatedLobbyUrl,
      );

      // 3. Once Round 1 starts, Host's Lobby Firebase URL field is removed completely
      await controller.setRole(PlayerRole.hider);
      await controller.startGameFromLobby();
      await tester.pumpAndSettle();

      expect(controller.isRelayUrlLocked, isTrue);
      expect(lobbyFieldFinder, findsNothing);
      expect(lobbySaveBtn, findsNothing);

      // 4. Non-host joiner does not see the Host Firebase URL field and QR invite never leaks joiner default URL
      SharedPreferences.setMockInitialValues({});
      final joiner = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: mockClient),
      );
      await joiner.initialize();
      await joiner.setDefaultRelayBaseUrl('https://joiner-only.firebasedatabase.app');
      await joiner.updateLobbyConfig(
        enabled: true,
        isHost: false,
        roomCode: 'UIURL01',
        relayBaseUrl: updatedLobbyUrl,
        liveSyncEnabled: false,
      );

      expect(
        buildLobbyInviteForController(joiner).relayBaseUrl,
        updatedLobbyUrl,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: LobbyPanel(
                key: const ValueKey('joiner_lobby_panel'),
                controller: joiner,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('lobby_firebase_url_field')), findsNothing);

      controller.dispose();
      joiner.dispose();
    },
  );

  testWidgets(
    'Curse popup renders description without purple background and curses show only active size values (all 3 in Custom)',
    (tester) async {
      final rawBridge = CardCatalog.curses.firstWhere(
        (c) => c.id == 'curse_bridge_troll',
      );
      final rawBird = CardCatalog.curses.firstWhere(
        (c) => c.id == 'curse_bird',
      );

      // 1. Curse Played popup: description has no purple-tinted Container behind it, and resolves for Medium game
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showCurseReceivedPopup(
                  ctx,
                  rawBird,
                  gameSize: GameSize.medium,
                ),
                child: const Text('Show Medium Curse'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Show Medium Curse'));
      await tester.pumpAndSettle();

      final descFinder = find.byKey(const Key('curse_popup_description'));
      expect(descFinder, findsOneWidget);
      final descText = tester.widget<Text>(descFinder).data!;
      expect(descText, contains('up to 10 minutes straight'));
      expect(descText, isNot(contains('(S:')));

      // Verify no ancestor Container between AlertDialog and description has a deepPurple tint
      final ancestorContainers = tester.widgetList<Container>(
        find.ancestor(of: descFinder, matching: find.byType(Container)),
      );
      for (final c in ancestorContainers) {
        final dec = c.decoration;
        final bg = dec is BoxDecoration ? dec.color : c.color;
        if (bg != null) {
          expect(
            bg.toARGB32() & 0x00FFFFFF,
            isNot(Colors.deepPurple.toARGB32() & 0x00FFFFFF),
            reason: 'Curse popup description must not sit on a purple box',
          );
        }
      }
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      // 2. Curse Played popup in Custom game keeps all 3 S/M/L tiers visible
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showCurseReceivedPopup(
                  ctx,
                  rawBridge,
                  gameSize: GameSize.custom,
                ),
                child: const Text('Show Custom Curse'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Show Custom Curse'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('(S: 1.6 km / M: 8 km / L: 48 km)'),
        findsOneWidget,
      );
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      // 3. TimersAndCardsTab resolves active & catalog curses for Small/Large vs Custom
      for (final entry in [
        (size: GameSize.small, expected: '1.6 km', expectAllThree: false),
        (size: GameSize.large, expected: '48 km', expectAllThree: false),
        (
          size: GameSize.custom,
          expected: '(S: 1.6 km / M: 8 km / L: 48 km)',
          expectAllThree: true,
        ),
      ]) {
        SharedPreferences.setMockInitialValues({});
        final ctrl = GameController(locationService: _FakeLocationService());
        await ctrl.initialize();
        await ctrl.setGameSize(entry.size);
        await ctrl.setRole(PlayerRole.hider);
        await ctrl.addCardFromCatalog(rawBridge);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: TimersAndCardsTab(controller: ctrl)),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining(entry.expected), findsOneWidget);
        if (!entry.expectAllThree) {
          expect(find.textContaining('(S:'), findsNothing);
        }

        ctrl.dispose();
      }
    },
  );

  testWidgets(
    'Default Sync Server setting is renamed, always shown in Main Menu, and omitted for non-hosts in game',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = GameController(locationService: _FakeLocationService());
      await controller.initialize();
      await controller.updateLobbyConfig(
        enabled: true,
        isHost: false,
        roomCode: 'NONHST01',
        liveSyncEnabled: false,
      );

      // 1. Main Menu Settings (designOnly: true, showDebugModeSetting: false) ALWAYS shows Default Sync Server even for non-host
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsTab(
              controller: controller,
              designOnly: true,
              showDebugModeSetting: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Default Sync Server'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Default Sync Server'), findsOneWidget);
      expect(find.text('Sync Server'), findsNothing);

      // 2. In-game Settings omits Default Sync Server for non-host
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsTab(controller: controller),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Default Sync Server'), findsNothing);

      // 3. In-game Settings shows Default Sync Server for Host
      await controller.updateLobbyConfig(isHost: true);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Default Sync Server'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Default Sync Server'), findsOneWidget);

      controller.dispose();
    },
  );

  testWidgets(
    'Timed curse shows countdown on Active Curses list, auto-clears, and notifies Seeker via Curse Expired popup',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final seeker = GameController(
        locationService: _FakeLocationService(),
        notificationService: _RecordingNotificationService(),
      );
      await seeker.initialize();
      await seeker.setGameSize(GameSize.small);
      await seeker.setPresetCircleGameArea(const GeoPoint(47.3769, 8.5417), 5000);
      await seeker.setStationSourceMode(StationSourceMode.custom);
      await seeker.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
      await seeker.completeSetup();
      await seeker.setRole(PlayerRole.seeker);

      final gamblerTpl = CardCatalog.curses.firstWhere(
        (c) => c.id == 'curse_gambler',
      );
      await seeker.addCardFromCatalog(gamblerTpl);
      final activeCurse = seeker.activeGame.activeCurses.single;
      expect(activeCurse.hasTimer, isTrue);
      expect(activeCurse.durationMinutes, 20);

      // 1. TimersAndCardsTab displays the clean countdown timer badge without "left • auto-clears"
      //    and hides the Clear button for timed curses unless Debug Mode is enabled.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: TimersAndCardsTab(controller: seeker)),
        ),
      );
      await tester.pump();
      expect(find.byKey(Key('curse_timer_${activeCurse.id}')), findsOneWidget);
      expect(find.textContaining('auto-clears'), findsNothing);
      expect(find.text('Clear'), findsNothing);

      // Manual clearCurse is blocked for timed curses outside Debug Mode
      await seeker.clearCurse(activeCurse.id);
      expect(seeker.activeGame.activeCurses.length, 1);

      // Enabling Debug Mode exposes the Clear button on timed curses
      await seeker.updateLobbyConfig(debugModeEnabled: true);
      await tester.pump();
      expect(find.text('Clear'), findsOneWidget);
      await seeker.updateLobbyConfig(debugModeEnabled: false);
      await tester.pump();
      expect(find.text('Clear'), findsNothing);

      // 1b. In-app Curse Played popup shows the live countdown timer banner for timed curses
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showCurseReceivedPopup(
                  ctx,
                  activeCurse,
                  controller: seeker,
                  gameSize: GameSize.small,
                ),
                child: const Text('Open Timed Curse Popup'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Timed Curse Popup'));
      await tester.pump();
      expect(find.byKey(const Key('curse_popup_timer')), findsOneWidget);
      expect(find.textContaining('Time left:'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      // 2. When timer expires, JetLagApp clears the curse and displays the Curse Expired popup to Seeker
      await tester.pumpWidget(
        JetLagApp(
          controller: seeker,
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
      await tester.pump();

      await seeker.expireTimedCursesNow(
        now: DateTime.fromMillisecondsSinceEpoch(
          activeCurse.expiresAtEpochMs! + 1000,
        ),
      );
      await tester.pumpAndSettle();

      expect(seeker.activeGame.activeCurses, isEmpty);
      expect(find.text('Curse Expired'), findsOneWidget);
      expect(
        find.textContaining('has expired'),
        findsOneWidget,
      );
      expect(find.textContaining('has ended'), findsNothing);
      expect(
        find.textContaining('no longer afflicted'),
        findsOneWidget,
      );
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      // 3. Add Custom Curse dialog supports optional timer duration in minutes and starts auto-clearing countdown
      await seeker.setRole(PlayerRole.hider);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: TimersAndCardsTab(controller: seeker)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add Curse'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Custom'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextField, 'Curse Name'),
        'Curse of the Silent Sprint',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Clear Requirement / Effect'),
        'No speaking for 15 minutes.',
      );
      await tester.enterText(
        find.byKey(const Key('custom_curse_timer_field')),
        '15',
      );
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();

      expect(seeker.activeGame.activeCurses.length, 1);
      final customTimed = seeker.activeGame.activeCurses.single;
      expect(customTimed.name, 'Curse of the Silent Sprint');
      expect(customTimed.durationMinutes, 15);
      expect(customTimed.hasTimer, isTrue);
      expect(find.byKey(Key('curse_timer_${customTimed.id}')), findsOneWidget);

      // 4. Debug Menu "Skip All Timers" toggle skips all active timed curses while leaving untimed curses active
      await seeker.addCardFromCatalog(
        CardCatalog.curses.firstWhere((c) => c.id == 'curse_ransom'),
      );
      await seeker.setRole(PlayerRole.seeker);
      expect(seeker.activeTimedCurseCount, 1);
      expect(seeker.activeGame.activeCurses.length, 2);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showDebugMenuSheet(ctx, seeker),
                child: const Text('Open Debug Menu'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Debug Menu'));
      await tester.pumpAndSettle();

      final skipSwitch = find.byKey(const Key('debug_skip_all_timers_switch'));
      expect(skipSwitch, findsOneWidget);
      expect(find.text('Skip All Timers'), findsOneWidget);
      await tester.tap(skipSwitch);
      await tester.pumpAndSettle();

      expect(seeker.debugSkipAllTimers, isTrue);
      expect(seeker.activeTimedCurseCount, 0);
      expect(seeker.activeGame.activeCurses.length, 1);
      expect(
        seeker.activeGame.activeCurses.single.name,
        'Curse of the Ransom Note',
      );
      expect(
        seeker.pendingExpiredCurseAlerts
            .any((c) => c.name == 'Curse of the Silent Sprint'),
        isTrue,
      );

      // Adding another timed curse while Skip All Timers is ON also expires it immediately
      await seeker.addCardFromCatalog(gamblerTpl);
      expect(seeker.activeTimedCurseCount, 0);
      expect(seeker.activeGame.activeCurses.length, 1);
      expect(seeker.activeGame.clearedCurses.length, 3);

      // Close Debug Menu before checking cleared curses on TimersAndCardsTab
      await tester.tap(find.byIcon(Icons.close).last);
      await tester.pumpAndSettle();

      // Expired / cleared curses remain visible on TimersAndCardsTab marked as Cleared
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: TimersAndCardsTab(controller: seeker)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Curse of the Ransom Note'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Curse of the Silent Sprint'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Curse of the Silent Sprint'), findsOneWidget);
      expect(find.text('Cleared'), findsWidgets);
      expect(
        find.byKey(Key('curse_cleared_badge_${customTimed.id}')),
        findsOneWidget,
      );
      expect(find.byKey(Key('curse_timer_${customTimed.id}')), findsNothing);

      seeker.dispose();
    },
  );

  testWidgets(
    'Cleared curses section & individual cards collapse without checkmarks, and Hiders can delete & undo/redo curses',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = GameController(locationService: _FakeLocationService());
      await controller.initialize();
      await controller.setRole(PlayerRole.hider);

      final ransomTpl = CardCatalog.curses.firstWhere(
        (c) => c.id == 'curse_ransom',
      );
      final bridgeTpl = CardCatalog.curses.firstWhere(
        (c) => c.id == 'curse_bridge_troll',
      );
      await controller.addCardFromCatalog(ransomTpl);
      await controller.addCardFromCatalog(bridgeTpl);
      final ransomId = controller.activeGame.activeCurses.first.id;
      final bridgeId = controller.activeGame.activeCurses.last.id;

      // Clear ransom as Seeker
      await controller.setRole(PlayerRole.seeker);
      await controller.clearCurse(ransomId);
      expect(controller.activeGame.activeCurses.length, 1);
      expect(controller.activeGame.clearedCurses.length, 1);

      // 1. As Seeker: no undo/redo or delete controls; cleared curse sits under Cleared Curses (1), collapsed by default, with NO checkmarks
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: TimersAndCardsTab(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('undo_curse_btn')), findsNothing);
      expect(find.byKey(const Key('redo_curse_btn')), findsNothing);
      expect(find.byKey(Key('delete_curse_$bridgeId')), findsNothing);
      expect(find.text('Cleared Curses (1)'), findsOneWidget);

      final clearedCard = find.byKey(Key('cleared_curse_card_$ransomId'));
      expect(clearedCard, findsOneWidget);
      // Collapsed cleared card shows icon + name + "Cleared", hides description & has NO checkmarks
      expect(
        find.descendant(
          of: clearedCard,
          matching: find.text('Curse of the Ransom Note'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: clearedCard, matching: find.text('Cleared')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: clearedCard,
          matching: find.byIcon(Icons.auto_fix_high),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: clearedCard, matching: find.byIcon(Icons.check)),
        findsNothing,
      );
      expect(
        find.descendant(
          of: clearedCard,
          matching: find.byIcon(Icons.check_circle_outline),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: clearedCard,
          matching: find.textContaining('cut out of any printed material'),
        ),
        findsNothing,
      );

      // Tapping individual cleared curse expands description; tapping again collapses it
      await tester.tap(clearedCard);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: clearedCard,
          matching: find.textContaining('cut out of any printed material'),
        ),
        findsOneWidget,
      );
      await tester.tap(clearedCard);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: clearedCard,
          matching: find.textContaining('cut out of any printed material'),
        ),
        findsNothing,
      );

      // Tapping Cleared Curses section header collapses and re-expands the entire section
      final sectionHeader =
          find.byKey(const Key('cleared_curses_section_header'));
      await tester.tap(sectionHeader);
      await tester.pumpAndSettle();
      expect(clearedCard, findsNothing);
      await tester.tap(sectionHeader);
      await tester.pumpAndSettle();
      expect(clearedCard, findsOneWidget);

      // Seekers cannot delete or undo curses programmatically either
      await controller.removeCurse(bridgeId);
      await controller.undoLastCurse();
      expect(controller.activeGame.activeCurses.length, 1);

      // 2. As Hider: can delete active & cleared curses and undo/redo cleanly
      await controller.setRole(PlayerRole.hider);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('undo_curse_btn')), findsOneWidget);
      expect(find.byKey(const Key('redo_curse_btn')), findsOneWidget);

      // Delete active curse (Bridge Troll)
      await tester.tap(find.byKey(Key('delete_curse_$bridgeId')));
      await tester.pumpAndSettle();
      expect(controller.activeGame.activeCurses, isEmpty);
      expect(controller.canUndoCurse, isTrue);

      // Undo restores Bridge Troll
      await tester.tap(find.byKey(const Key('undo_curse_btn')));
      await tester.pumpAndSettle();
      expect(controller.activeGame.activeCurses.length, 1);
      expect(
        controller.activeGame.activeCurses.single.name,
        'Curse of the Bridge Troll',
      );
      expect(controller.canRedoCurse, isTrue);

      // Redo re-deletes Bridge Troll
      await tester.tap(find.byKey(const Key('redo_curse_btn')));
      await tester.pumpAndSettle();
      expect(controller.activeGame.activeCurses, isEmpty);

      // Expand cleared curse as Hider -> delete it -> Undo restores it
      await tester.tap(clearedCard);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('delete_curse_$ransomId')));
      await tester.pumpAndSettle();
      expect(controller.activeGame.clearedCurses, isEmpty);
      expect(controller.canUndoCurse, isTrue);

      await tester.tap(find.byKey(const Key('undo_curse_btn')));
      await tester.pumpAndSettle();
      expect(controller.activeGame.clearedCurses.length, 1);

      controller.dispose();
    },
  );

  testWidgets(
    'Measuring Hospital/Zoo ignores loaded ElevationGrid when answering and Sea Level formats LOWER/HIGHER than X m',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      const seekerPos = GeoPoint(47.3700, 8.5400);
      const hiderPos = GeoPoint(47.3900, 8.5400);
      // Hospital is right next to the Hider (far from Seeker) -> Hider is CLOSER.
      const hospitalPos = GeoPoint(47.3902, 8.5401);
      // Elevation grid increases monotonically going north, so Hider is at
      // HIGHER elevation (~600 m) than Seeker (~200 m). Previously, passing
      // _activeGame.elevationGrid to evaluateMeasuring inverted Hospital/Zoo!
      final elevGrid = ElevationGrid(
        minLat: 47.35,
        maxLat: 47.41,
        minLng: 8.52,
        maxLng: 8.56,
        rows: 5,
        cols: 5,
        elevationsMeters: [
          for (var r = 0; r < 5; r++)
            for (var c = 0; c < 5; c++) 100 + r * 150,
        ],
      );
      final game = JetLagGame.createDefault(
        id: 'g-measure-elev-bug',
        name: 'Measure Fix',
        size: GameSize.medium,
      ).copyWith(
        phase: GamePhase.playing,
        isSetupComplete: true,
        role: PlayerRole.hider,
        gameAreaPoints: const [
          GeoPoint(47.35, 8.52),
          GeoPoint(47.41, 8.52),
          GeoPoint(47.41, 8.56),
          GeoPoint(47.35, 8.56),
        ],
        elevationGrid: elevGrid,
        cachedLandmarks: {
          MeasuringCategory.hospital.name: const [
            LandmarkPin(name: 'North Hospital', location: hospitalPos),
          ],
          MeasuringCategory.zoo.name: const [
            LandmarkPin(name: 'North Zoo', location: hospitalPos),
          ],
        },
        lobby: GameLobbyState(
          enabled: true,
          roomCode: 'MEASURE123',
          seekerGroupGps: GroupGpsReading(
            location: seekerPos,
            updatedAt: DateTime(2026),
            updatedBy: 'Seeker',
          ),
          hiderGroupGps: GroupGpsReading(
            location: hiderPos,
            updatedAt: DateTime(2026),
            updatedBy: 'Hider',
          ),
        ),
      );
      final storage = GameStorageService();
      await storage.saveAll([game], game.id);

      final controller = GameController(
        storage: storage,
        locationService: _FakeLocationService(),
      );
      await controller.initialize();
      controller.setDebugDisableQuestionWait(false);

      // 1. Hospital Measuring question sent while waiting for answer
      final hospEval = await controller.autoAnswerMeasuring(
        seekerPosition: seekerPos,
        landmarks: const [hospitalPos],
        category: MeasuringCategory.hospital,
      );
      expect(hospEval, isNotNull);
      expect(hospEval!.isCloser, isTrue);

      final hospQ = controller.activeGame.questions.single as MeasuringQuestion;
      expect(hospQ.isWaitingForAnswer, isTrue);
      // Live preview & early answer must STILL evaluate CLOSER (not HIGHER/FURTHER from elevation!)
      expect(controller.livePendingAnswerLabel(hospQ), 'CLOSER');
      final answered = await controller.answerQuestionEarly(hospQ.id);
      expect(answered, isTrue);
      final answeredHosp =
          controller.activeGame.questions.single as MeasuringQuestion;
      expect(answeredHosp.isCloser, isTrue);
      expect(answeredHosp.answerLabel, 'CLOSER');

      // 2. Zoo Measuring question revealed via timer expiration also stays CLOSER
      await controller.autoAnswerMeasuring(
        seekerPosition: seekerPos,
        landmarks: const [hospitalPos],
        category: MeasuringCategory.zoo,
      );
      await controller.revealPendingQuestionAnswersNow(publishToLobby: false);
      final answeredZoo =
          controller.activeGame.questions.last as MeasuringQuestion;
      expect(answeredZoo.isCloser, isTrue);
      expect(answeredZoo.answerLabel, 'CLOSER');

      // 3. Sea Level Measuring question DOES use elevation and formats "LOWER/HIGHER than X m"
      await controller.addMeasuringQuestion(
        seekerPosition: seekerPos,
        landmarks: const [],
        category: MeasuringCategory.seaLevel,
        seekerElevationMeters: 250.0,
        elevationGrid: elevGrid,
        isCloser: true,
      );
      final seaQ = controller.activeGame.questions.last as MeasuringQuestion;
      expect(seaQ.answerLabel, 'LOWER than 250 m');
      expect(seaQ.copyWith(positiveOutcome: false).answerLabel, 'HIGHER than 250 m');

      controller.dispose();
    },
  );

  testWidgets(
    'Tentacles helper omits seeker nearest, map icons match question type+number, Questions tab jumps to pin with bottom-right buttons, and layer menu opens upwards',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const seekerPos = GeoPoint(47.3769, 8.5417);
      const museumNearSeeker = GeoPoint(47.3775, 8.5420);
      const museumMatched = GeoPoint(47.3820, 8.5450);
      const radarPos = GeoPoint(47.3710, 8.5320);
      final elevGrid = ElevationGrid(
        minLat: 47.35,
        maxLat: 47.41,
        minLng: 8.51,
        maxLng: 8.57,
        rows: 4,
        cols: 4,
        elevationsMeters: List<int>.filled(16, 400),
      );
      final game = JetLagGame.createDefault(
        id: 'g-map-ux-polish',
        name: 'Map UX Polish',
        size: GameSize.medium,
      ).copyWith(
        phase: GamePhase.playing,
        isSetupComplete: true,
        role: PlayerRole.seeker,
        gameAreaPoints: const [
          GeoPoint(47.35, 8.51),
          GeoPoint(47.41, 8.51),
          GeoPoint(47.41, 8.57),
          GeoPoint(47.35, 8.57),
        ],
        elevationGrid: elevGrid,
        cachedLandmarks: {
          MeasuringCategory.museum.name: const [
            LandmarkPin(name: 'Near Seeker Museum', location: museumNearSeeker),
            LandmarkPin(name: 'Matched Museum', location: museumMatched),
          ],
        },
      );
      final storage = GameStorageService();
      await storage.saveAll([game], game.id);

      final controller = GameController(
        storage: storage,
        locationService: _FakeLocationService(),
      );
      await controller.initialize();
      controller.setDebugDisableQuestionWait(true);

      // Q1: Radar at radarPos
      await controller.addRadarQuestion(
        center: radarPos,
        radiusMeters: 1000,
        isHit: true,
      );
      // Q2: Tentacles matched to museumMatched (NOT museumNearSeeker)
      await controller.addTentacleQuestion(
        seekerPosition: seekerPos,
        category: TentacleCategory.museums,
        inRangeCandidates: const [
          LandmarkPin(name: 'Near Seeker Museum', location: museumNearSeeker),
          LandmarkPin(name: 'Matched Museum', location: museumMatched),
        ],
        matchedCandidateIndex: 1,
      );
      // Q3: Photo question (no GPS origin)
      await controller.addPhotoQuestion(category: PhotoCategory.values.first);

      final radarQ = controller.activeGame.questions[0];
      final tentacleQ = controller.activeGame.questions[1];
      final photoQ = controller.activeGame.questions[2];

      // Tentacles must NOT feed into askedMeasuringCandidateLandmarksForMap
      expect(controller.askedMeasuringCandidateLandmarksForMap, isEmpty);

      LatLng? latestMapCenter;
      await tester.pumpWidget(
        JetLagApp(
          controller: controller,
          startOnMainMenu: false,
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
            latestMapCenter = initialCenter;
            return Stack(
              key: const Key('mock_ux_map_stack'),
              children: [
                for (final m in markers)
                  SizedBox(width: m.width, height: m.height, child: m.child),
              ],
            );
          },
        ),
      );
      await tester.pumpAndSettle();

      final mapFinder = find.byKey(const Key('mock_ux_map_stack'));

      // Map visual badges use question-type icon + small number (no R1/TN2 text)
      expect(find.descendant(of: mapFinder, matching: find.text('R1')), findsNothing);
      expect(find.descendant(of: mapFinder, matching: find.text('TN2')), findsNothing);

      final radarBadge = find.byKey(Key('map_q_badge_${radarQ.id}'));
      expect(radarBadge, findsOneWidget);
      expect(
        find.descendant(of: radarBadge, matching: find.byIcon(Icons.radar)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: radarBadge, matching: find.text('1')),
        findsOneWidget,
      );

      final tentacleBadge = find.byKey(Key('map_q_badge_${tentacleQ.id}'));
      expect(tentacleBadge, findsOneWidget);
      expect(
        find.descendant(of: tentacleBadge, matching: find.byIcon(Icons.hub)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: tentacleBadge, matching: find.text('2')),
        findsOneWidget,
      );

      // Tentacles marks ONLY the matched landmark, NOT the Seeker's nearest museum
      expect(
        find.descendant(of: mapFinder, matching: find.text('Matched Museum')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: mapFinder,
          matching: find.text('Near Seeker Museum'),
        ),
        findsNothing,
      );
      expect(find.textContaining('S nearest:'), findsNothing);

      // Terrain layer dropdown opens UPWARDS above its button (clear of Questions panel)
      final layerBtnFinder = find.byType(TerrainLayerButton);
      expect(layerBtnFinder, findsOneWidget);
      final layerBtnRect = tester.getRect(layerBtnFinder);
      final questionsBarRect = tester.getRect(
        find.ancestor(of: find.text('Radar'), matching: find.byType(Card)).first,
      );
      await tester.tap(layerBtnFinder);
      await tester.pumpAndSettle();
      final seaLevelMenuItem = find.text('Sea Level');
      expect(seaLevelMenuItem, findsOneWidget);
      final menuItemRect = tester.getRect(seaLevelMenuItem);
      expect(
        menuItemRect.bottom,
        lessThanOrEqualTo(layerBtnRect.top + 1.0),
        reason: 'Layer dropdown must open upwards above the TerrainLayerButton',
      );
      expect(
        menuItemRect.bottom,
        lessThanOrEqualTo(questionsBarRect.top),
        reason: 'Layer dropdown must not overlap the bottom questions panel',
      );
      // Dismiss popup menu
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Switch to Questions tab and verify bottom-right [Locate][Delete] layout & jump-to-pin
      await tester.tap(find.text('Questions'));
      await tester.pumpAndSettle();

      final locateRadar = find.byKey(Key('locate_question_${radarQ.id}'));
      final deleteRadar = find.byKey(Key('delete_question_${radarQ.id}'));
      expect(locateRadar, findsOneWidget);
      expect(deleteRadar, findsOneWidget);
      // Photo question has Delete but no GPS locate button
      expect(find.byKey(Key('locate_question_${photoQ.id}')), findsNothing);
      expect(find.byKey(Key('delete_question_${photoQ.id}')), findsOneWidget);

      final locateRect = tester.getRect(locateRadar);
      final deleteRect = tester.getRect(deleteRadar);
      final titleRect = tester.getRect(find.text(radarQ.popupTitle));
      expect(
        locateRect.right,
        lessThanOrEqualTo(deleteRect.left + 1.0),
        reason: 'GPS locate button must be directly to the left of Delete',
      );
      expect(
        deleteRect.top,
        greaterThan(titleRect.top),
        reason: 'Delete button must be at the bottom-right below the title row',
      );

      // Toggling question visibility OFF dims card info, but keeps GPS locate & Delete buttons at full opacity and usable
      await controller.toggleQuestionActive(radarQ.id);
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<Opacity>(
              find.ancestor(
                of: find.text(radarQ.popupTitle),
                matching: find.byType(Opacity),
              ),
            )
            .any((o) => o.opacity < 1.0),
        isTrue,
      );
      expect(
        tester
            .widgetList<Opacity>(
              find.ancestor(
                of: locateRadar,
                matching: find.byType(Opacity),
              ),
            )
            .any((o) => o.opacity < 1.0),
        isFalse,
      );
      expect(
        tester
            .widgetList<Opacity>(
              find.ancestor(
                of: deleteRadar,
                matching: find.byType(Opacity),
              ),
            )
            .any((o) => o.opacity < 1.0),
        isFalse,
      );

      // Tapping GPS locate even while toggled OFF switches back to Map tab and centers on radarPos
      await tester.tap(locateRadar);
      await tester.pumpAndSettle();
      expect(latestMapCenter, isNotNull);
      expect(latestMapCenter!.latitude, closeTo(radarPos.latitude, 1e-5));
      expect(latestMapCenter!.longitude, closeTo(radarPos.longitude, 1e-5));
      expect(find.byKey(const Key('mock_ux_map_stack')), findsOneWidget);

      controller.dispose();
    },
  );

  testWidgets(
    'Join Lobby room code field defaults to uppercase keyboard and uppercases typed room codes while preserving invite URLs',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = GameController(locationService: _FakeLocationService());
      await controller.initialize();

      await tester.pumpWidget(
        JetLagApp(
          controller: controller,
          startOnMainMenu: true,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Join Lobby'));
      await tester.pumpAndSettle();

      final roomFieldFinder = find.widgetWithText(TextField, 'Room Code');
      expect(roomFieldFinder, findsOneWidget);
      final roomField = tester.widget<TextField>(roomFieldFinder);
      expect(roomField.keyboardType, TextInputType.text);
      expect(roomField.textCapitalization, TextCapitalization.characters);

      await tester.enterText(roomFieldFinder, 'k7m2qx9tpa');
      await tester.pump();
      expect(roomField.controller!.text, 'K7M2QX9TPA');

      const inviteUrl =
          'https://my-app.web.app/join?room=K7M2QX9TPA&relay=https%3A%2F%2Fmy-db.firebasedatabase.app';
      await tester.enterText(roomFieldFinder, inviteUrl);
      await tester.pump();
      expect(roomField.controller!.text, inviteUrl);

      controller.dispose();
    },
  );

  testWidgets(
    'Tapping any question map pin opens pin info with question ID, answer, metrics, cost, and notes',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = GameController(locationService: _FakeLocationService());
      await controller.initialize();
      await controller.setPresetCircleGameArea(
        const GeoPoint(47.3769, 8.5417),
        10000,
      );
      await controller.setStationSourceMode(StationSourceMode.custom);
      await controller.importCustomStationsFromText(
        'Zurich HB, 47.3779, 8.5402\nOerlikon, 47.4115, 8.5441',
      );
      await controller.completeSetup();
      await controller.setRole(PlayerRole.seeker);
      controller.setDebugDisableQuestionWait(true);

      // 1. Radar question
      await controller.addRadarQuestion(
        center: const GeoPoint(47.3769, 8.5417),
        radiusMeters: 1000,
        isHit: true,
        notes: 'Near main station',
      );
      // 2. Thermometer question
      await controller.addThermometerQuestion(
        start: const GeoPoint(47.3700, 8.5350),
        end: const GeoPoint(47.3850, 8.5500),
        isHotter: false,
        targetDistanceMeters: 1000,
        notes: 'Walked northeast',
      );
      // 3. Measuring question
      await controller.addMeasuringQuestion(
        seekerPosition: const GeoPoint(47.3800, 8.5420),
        landmarks: const [GeoPoint(47.3765, 8.5505)],
        category: MeasuringCategory.hospital,
        isCloser: true,
        notes: 'Hospital check',
      );
      // 4. Matching question (district)
      await controller.addDistrictMatchingQuestion(
        seekerPosition: const GeoPoint(47.3790, 8.5460),
        district: const DistrictBoundary(
          id: 'dist_kreis_1',
          name: 'Kreis 1',
          points: [
            GeoPoint(47.37, 8.53),
            GeoPoint(47.38, 8.53),
            GeoPoint(47.38, 8.55),
            GeoPoint(47.37, 8.55),
          ],
        ),
        isSame: false,
      );
      // 5. Tentacles question
      await controller.addTentacleQuestion(
        seekerPosition: const GeoPoint(47.3750, 8.5450),
        category: TentacleCategory.museums,
        inRangeCandidates: const [
          LandmarkPin(
            location: GeoPoint(47.3702, 8.5485),
            name: 'Kunsthaus',
          ),
          LandmarkPin(
            location: GeoPoint(47.3790, 8.5405),
            name: 'Landesmuseum',
          ),
        ],
        matchedCandidateIndex: 0,
      );
      // 6. Second Thermometer question (should get subscript 2, while Q2 gets subscript 1)
      await controller.addThermometerQuestion(
        start: const GeoPoint(47.3720, 8.5380),
        end: const GeoPoint(47.3820, 8.5480),
        isHotter: true,
        targetDistanceMeters: 500,
      );

      final questions = controller.activeGame.questions;
      final radarQ = questions[0] as RadarQuestion;
      final thermoQ = questions[1] as ThermometerQuestion;
      final measureQ = questions[2] as MeasuringQuestion;
      final matchQ = questions[3] as MatchingQuestion;
      final tentacleQ = questions[4] as TentacleQuestion;
      final thermoQ2 = questions[5] as ThermometerQuestion;

      await tester.pumpWidget(
        JetLagApp(
          controller: controller,
          startOnMainMenu: false,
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
              Center(
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final m in markers)
                  SizedBox(width: m.width, height: m.height, child: m.child),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify Thermometer badges show thermometer count subscript (1st thermo -> '1', 2nd -> '2'), NOT global question ID
      final thermo1A = find.byKey(Key('map_q_badge_a_${thermoQ.id}'));
      final thermo1B = find.byKey(Key('map_q_badge_b_${thermoQ.id}'));
      final thermo2A = find.byKey(Key('map_q_badge_a_${thermoQ2.id}'));
      expect(find.descendant(of: thermo1A, matching: find.text('1')), findsOneWidget);
      expect(find.descendant(of: thermo1A, matching: find.text('2')), findsNothing);
      expect(find.descendant(of: thermo1B, matching: find.text('1')), findsOneWidget);
      expect(find.descendant(of: thermo2A, matching: find.text('2')), findsOneWidget);

      // 1. Tap Radar pin -> header "1# Radar (1.00 km)", no Question/Distance rows, shows INSIDE, cost, notes
      await tester.tap(find.byKey(Key('map_q_badge_${radarQ.id}')));
      await tester.pumpAndSettle();
      final radarSheet = find.byKey(Key('question_pin_info_sheet_${radarQ.id}'));
      expect(radarSheet, findsOneWidget);
      expect(find.descendant(of: radarSheet, matching: find.text('1# Radar (1.00 km)')), findsOneWidget);
      expect(find.descendant(of: radarSheet, matching: find.text('Question')), findsNothing);
      expect(find.descendant(of: radarSheet, matching: find.text('Distance')), findsNothing);
      expect(find.descendant(of: radarSheet, matching: find.text('INSIDE')), findsOneWidget);
      expect(find.descendant(of: radarSheet, matching: find.text('Draw 2, Keep 1')), findsOneWidget);
      expect(find.descendant(of: radarSheet, matching: find.text('Near main station')), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      // 2. Tap Thermometer A & B pins -> header "2# Thermometer (1.00 km)", pin label, COLDER, cost, notes
      await tester.tap(thermo1A);
      await tester.pumpAndSettle();
      final thermoSheetA = find.byKey(Key('question_pin_info_sheet_${thermoQ.id}'));
      expect(thermoSheetA, findsOneWidget);
      expect(find.descendant(of: thermoSheetA, matching: find.text('2# Thermometer (1.00 km)')), findsOneWidget);
      expect(find.descendant(of: thermoSheetA, matching: find.text('Start Point (A)')), findsOneWidget);
      expect(find.descendant(of: thermoSheetA, matching: find.text('COLDER')), findsOneWidget);
      expect(find.descendant(of: thermoSheetA, matching: find.text('Draw 2, Keep 1')), findsOneWidget);
      expect(find.descendant(of: thermoSheetA, matching: find.text('Walked northeast')), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      await tester.tap(thermo1B);
      await tester.pumpAndSettle();
      final thermoSheetB = find.byKey(Key('question_pin_info_sheet_${thermoQ.id}'));
      expect(thermoSheetB, findsOneWidget);
      expect(find.descendant(of: thermoSheetB, matching: find.text('2# Thermometer (1.00 km)')), findsOneWidget);
      expect(find.descendant(of: thermoSheetB, matching: find.text('End Point (B)')), findsOneWidget);
      expect(find.descendant(of: thermoSheetB, matching: find.text('COLDER')), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      // 3. Tap Measuring pin -> header "3# Measuring: Hospital", CLOSER, cost, notes
      await tester.tap(find.byKey(Key('map_q_badge_${measureQ.id}')));
      await tester.pumpAndSettle();
      final measureSheet = find.byKey(Key('question_pin_info_sheet_${measureQ.id}'));
      expect(measureSheet, findsOneWidget);
      expect(find.descendant(of: measureSheet, matching: find.text('3# Measuring: Hospital')), findsOneWidget);
      expect(find.descendant(of: measureSheet, matching: find.text('CLOSER')), findsOneWidget);
      expect(find.descendant(of: measureSheet, matching: find.text('Draw 3, Keep 1')), findsOneWidget);
      expect(find.descendant(of: measureSheet, matching: find.text('Hospital check')), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      // 4. Tap Matching pin -> header "4# Matching: District (Kreis 1)", DIFFERENT, cost
      await tester.tap(find.byKey(Key('map_q_badge_${matchQ.id}')));
      await tester.pumpAndSettle();
      final matchSheet = find.byKey(Key('question_pin_info_sheet_${matchQ.id}'));
      expect(matchSheet, findsOneWidget);
      expect(find.descendant(of: matchSheet, matching: find.text('4# Matching: District (Kreis 1)')), findsOneWidget);
      expect(find.descendant(of: matchSheet, matching: find.text('DIFFERENT')), findsOneWidget);
      expect(find.descendant(of: matchSheet, matching: find.text('Draw 3, Keep 1')), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      // 5. Tap Tentacles pin -> header "5# Tentacles: Museums (1.60 km)", Kunsthaus, 2 places, cost
      await tester.tap(find.byKey(Key('map_q_badge_${tentacleQ.id}')));
      await tester.pumpAndSettle();
      final tentacleSheet = find.byKey(Key('question_pin_info_sheet_${tentacleQ.id}'));
      expect(tentacleSheet, findsOneWidget);
      expect(find.descendant(of: tentacleSheet, matching: find.textContaining('5# Tentacles: Museums')), findsOneWidget);
      expect(find.descendant(of: tentacleSheet, matching: find.text('Kunsthaus')), findsOneWidget);
      expect(find.descendant(of: tentacleSheet, matching: find.text('2 places')), findsOneWidget);
      expect(find.descendant(of: tentacleSheet, matching: find.text('Draw 4, Keep 2')), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      controller.dispose();
    },
  );

  testWidgets(
    'v1.6 Main Menu label, Lobby Game Information popup, non-stacking blocking curses, Hiding Map previews, and Seeker/Hider GPS center buttons',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = GameController(locationService: _FakeLocationService());
      await controller.initialize();

      // 1. Main Menu bottom-left displays dev default version v0.0
      await tester.pumpWidget(
        JetLagApp(
          controller: controller,
          startOnMainMenu: true,
        ),
      );
      await tester.pumpAndSettle();
      final versionFinder = find.byKey(const Key('main_menu_version_label'));
      expect(versionFinder, findsOneWidget);
      expect(find.text('v0.0'), findsOneWidget);
      final menuSize = tester.getSize(find.byType(Scaffold).first);
      final versionRect = tester.getRect(versionFinder);
      expect(versionRect.left, lessThan(menuSize.width * 0.25));
      expect(versionRect.bottom, greaterThan(menuSize.height * 0.8));

      // Setup game and open Lobby
      await controller.setPresetCircleGameArea(
        const GeoPoint(47.3769, 8.5417),
        10000,
      );
      await controller.setStationSourceMode(StationSourceMode.custom);
      await controller.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
      await controller.finishHostSetupAndOpenLobby(
        roomCode: 'INFO1601',
        publishSetup: false,
      );

      // 2. Lobby header has a small clickable info icon to the right of "Lobby" opening Game Information
      await tester.pumpWidget(
        JetLagApp(
          key: const ValueKey('lobby_room_app'),
          controller: controller,
          startOnMainMenu: false,
        ),
      );
      await tester.pumpAndSettle();
      final gameInfoBtn = find.byKey(const Key('lobby_game_info_btn'));
      expect(gameInfoBtn, findsOneWidget);
      expect(
        find.descendant(of: gameInfoBtn, matching: find.text('Game Info')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: gameInfoBtn,
          matching: find.byIcon(Icons.info_outline),
        ),
        findsOneWidget,
      );
      final gameNameRect = tester.getRect(find.text(controller.activeGame.name).first);
      final infoBtnRect = tester.getRect(gameInfoBtn);
      final scaleLabelRect = tester.getRect(find.text('SCALE').first);
      expect(infoBtnRect.top, greaterThanOrEqualTo(gameNameRect.bottom));
      expect(infoBtnRect.bottom, lessThanOrEqualTo(scaleLabelRect.top));
      await tester.tap(gameInfoBtn);
      await tester.pumpAndSettle();
      final infoSheet = find.byKey(const Key('game_info_popup_sheet'));
      expect(infoSheet, findsOneWidget);
      expect(find.descendant(of: infoSheet, matching: find.text('Game Information')), findsOneWidget);
      expect(find.descendant(of: infoSheet, matching: find.text('1 station')), findsOneWidget);
      expect(find.descendant(of: infoSheet, matching: find.text('Enabled Questions')), findsOneWidget);
      // Expand Photo category inside Game Information and verify photo requirements are explained
      final photoTile = find.byKey(const Key('game_info_questions_photo'));
      await tester.ensureVisible(photoTile);
      await tester.tap(photoTile);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: infoSheet,
          matching: find.text(PhotoCategory.aTree.specification),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      // 3. Start game -> Hiding Period shows normal Map (with question preview, blocked sending, debug-only Skip?)
      await controller.setRole(PlayerRole.hider);
      await controller.startGameFromLobby();
      expect(controller.phase, GamePhase.hiding);

      const seekerLoc = GeoPoint(47.3900, 8.5600);
      const hiderLoc = GeoPoint(47.3779, 8.5402);
      await controller.setGroupGpsManual(
        team: PlayerRole.seeker,
        location: seekerLoc,
        publishIfLive: false,
      );
      await controller.setGroupGpsManual(
        team: PlayerRole.hider,
        location: hiderLoc,
        publishIfLive: false,
      );

      LatLng? latestCenter;
      await tester.pumpWidget(
        JetLagApp(
          controller: controller,
          startOnMainMenu: false,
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
            latestCenter = initialCenter;
            return Container(key: const Key('mock_hiding_map'));
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('mock_hiding_map')), findsOneWidget);
      expect(find.byKey(const Key('hiding_period_banner')), findsOneWidget);
      expect(find.byKey(const Key('hiding_question_notch')), findsOneWidget);
      expect(find.text('Hiding Period — cannot send questions'), findsOneWidget);
      expect(find.byKey(const Key('hiding_skip_btn')), findsNothing);

      // Opening Radar during Hiding Period works for checking/previewing, while sending is blocked
      await tester.tap(find.text('Radar'));
      await tester.pumpAndSettle();
      expect(find.text('Radar Question'), findsOneWidget);
      expect(find.text('Hiding Period — cannot send questions yet'), findsOneWidget);
      Navigator.of(tester.element(find.text('Radar Question'))).pop();
      await tester.pumpAndSettle();

      // 4. Hider sees BOTH Hider & Seeker GPS center buttons; Seeker sees ONLY Seeker button
      final hiderCenterBtn = find.byKey(const Key('map_center_hider_gps_btn'));
      final seekerCenterBtn = find.byKey(const Key('map_center_seeker_gps_btn'));
      expect(hiderCenterBtn, findsOneWidget);
      expect(seekerCenterBtn, findsOneWidget);
      expect(
        find.descendant(
          of: hiderCenterBtn,
          matching: find.byIcon(Icons.my_location),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: hiderCenterBtn, matching: find.text('H')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: seekerCenterBtn,
          matching: find.byIcon(Icons.my_location),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: seekerCenterBtn, matching: find.text('S')),
        findsOneWidget,
      );

      await tester.tap(seekerCenterBtn);
      await tester.pumpAndSettle();
      expect(latestCenter, isNotNull);
      expect(latestCenter!.latitude, closeTo(seekerLoc.latitude, 1e-4));
      expect(latestCenter!.longitude, closeTo(seekerLoc.longitude, 1e-4));

      await controller.setRole(PlayerRole.seeker, forceDebug: true);
      await tester.pumpAndSettle();
      expect(seekerCenterBtn, findsOneWidget);
      expect(hiderCenterBtn, findsNothing);

      // 5. Question-blocking curses cannot be stacked while another question-blocking curse is active
      await controller.completeHidingTimerNow();
      await controller.setHidingStation(hiderLoc);
      await controller.confirmHidingZoneAndStartPlaying();
      await controller.setRole(PlayerRole.hider, forceDebug: true);

      final bird = CardCatalog.curses.firstWhere((c) => c.id == 'curse_bird');
      final bridge = CardCatalog.curses.firstWhere((c) => c.id == 'curse_bridge_troll');
      final gambler = CardCatalog.curses.firstWhere((c) => c.id == 'curse_gambler');

      expect(await controller.addCardFromCatalog(bird), isTrue);
      expect(await controller.addCardFromCatalog(bridge), isFalse);
      expect(
        await controller.addCustomCard(
          name: 'Custom Blocker',
          type: DeckCardType.curse,
          description: 'Cannot ask questions.',
          blocksQuestions: true,
        ),
        isFalse,
      );
      // Non-blocking curse is still allowed
      expect(await controller.addCardFromCatalog(gambler), isTrue);
      expect(controller.activeGame.activeCurses.length, 2);

      // Verify sleep-mode notification vibration channels configured
      expect(LocalNotificationService.alertVibrationPattern.length, greaterThanOrEqualTo(4));
      expect(LocalNotificationService.pendingQuestionsChannelId, endsWith('_v2'));
      expect(LocalNotificationService.gameEventsChannelId, endsWith('_v2'));

      controller.dispose();
    },
  );

  testWidgets(
    'Matching preview renders Voronoi cell polygon for nearest landmark (no Measuring circles) and highlights matching-length station zones',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      const hospNear = GeoPoint(47.3750, 8.5350);
      const hospFar = GeoPoint(47.3850, 8.5650);
      const seekerPos = GeoPoint(47.3760, 8.5380);

      final seededGame = JetLagGame.createDefault(
        id: 'matching_voronoi_preview_test',
        name: 'Matching Preview Test',
        size: GameSize.medium,
      ).copyWith(
        phase: GamePhase.playing,
        isSetupComplete: true,
        role: PlayerRole.seeker,
        showStationsOnMap: false,
        showStationHidingZones: false,
        stationSourceMode: StationSourceMode.custom,
        customStations: const [
          TrainStation(
            id: 'st_zhb',
            name: 'Zurich HB',
            location: GeoPoint(47.3779, 8.5402),
            source: StationSource.custom,
          ),
          TrainStation(
            id: 'st_stad',
            name: 'Stadelhof',
            location: GeoPoint(47.3666, 8.5485),
            source: StationSource.custom,
          ),
          TrainStation(
            id: 'st_oerl',
            name: 'Oerlikon',
            location: GeoPoint(47.4115, 8.5441),
            source: StationSource.custom,
          ),
        ],
        gameAreaPoints: const [
          GeoPoint(47.34, 8.50),
          GeoPoint(47.43, 8.50),
          GeoPoint(47.43, 8.60),
          GeoPoint(47.34, 8.60),
        ],
        cachedLandmarks: {
          MeasuringCategory.hospital.name: const [
            LandmarkPin(name: 'Near Hospital', location: hospNear),
            LandmarkPin(name: 'Far Hospital', location: hospFar),
          ],
          MeasuringCategory.museum.name: const [
            LandmarkPin(name: 'Museum North', location: GeoPoint(47.3795, 8.5380)),
            LandmarkPin(name: 'Museum South', location: GeoPoint(47.3715, 8.5380)),
          ],
        },
      );
      final storage = GameStorageService();
      await storage.saveAll([seededGame], seededGame.id);

      final controller = GameController(
        storage: storage,
        locationService: _FakeLocationService(),
      );
      await controller.initialize();
      controller.setMockGpsLocation(seekerPos);

      // 1. Voronoi geometry unit check: cell for hospNear contains hospNear, excludes hospFar
      final voronoi = MapGeometryEngine.matchingVoronoiPreviewPolygons(
        gameAreaPolygons: controller.activeGame.effectiveRegionPolygons,
        landmarks: const [hospNear, hospFar],
        targetIndex: 0,
      );
      expect(voronoi, isNotEmpty);
      expect(
        voronoi.any((p) => MapGeometryEngine.isPointInPolygon(hospNear, p)),
        isTrue,
      );
      expect(
        voronoi.any((p) => MapGeometryEngine.isPointInPolygon(hospFar, p)),
        isFalse,
      );

      // 2. Matching (Landmarks) map preview shows Voronoi polygon + Match label and NO equal-distance circles
      controller.setDraftMatchingContext(
        mode: MatchingPreviewMode.landmarks,
        landmarkCategory: MeasuringCategory.hospital,
      );
      controller.setPreviewLandmarkCategory(MeasuringCategory.hospital);
      controller.setDraftMeasuringSeeker(seekerPos);
      controller.startQuestionPreview(QuestionMapPreviewType.matching);

      var capturedPolygons = <Polygon>[];
      var capturedCircles = <CircleMarker>[];
      var capturedMarkers = <Marker>[];
      await tester.pumpWidget(
        JetLagApp(
          controller: controller,
          startOnMainMenu: false,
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
            capturedPolygons = polygons;
            capturedCircles = circles;
            capturedMarkers = markers;
            return Stack(
              children: [
                for (final m in markers)
                  SizedBox(width: m.width, height: m.height, child: m.child),
              ],
            );
          },
        ),
      );
      await tester.pumpAndSettle();

      final activeVoronoiPolys = capturedPolygons
          .where((p) =>
              p.borderColor == Colors.teal.shade700 && p.points.length >= 3)
          .toList();
      final otherVoronoiPolys = capturedPolygons
          .where((p) =>
              p.borderColor == Colors.indigo.shade500.withValues(alpha: 0.65) &&
              p.points.length >= 3)
          .toList();
      expect(
        activeVoronoiPolys,
        isNotEmpty,
        reason: 'Matching landmark preview must highlight the Seeker Voronoi cell in teal',
      );
      expect(
        otherVoronoiPolys,
        isNotEmpty,
        reason: 'Matching landmark preview must render non-seeker Voronoi cells in a distinct color',
      );
      expect(
        capturedPolygons.lastIndexOf(activeVoronoiPolys.first),
        greaterThan(capturedPolygons.indexOf(otherVoronoiPolys.first)),
        reason: 'Active Seeker Voronoi cell must draw on top of non-seeker cells',
      );
      expect(
        capturedCircles,
        isEmpty,
        reason: 'Matching landmark preview must not render Measuring distance circles',
      );
      expect(find.text('Match: Near Hospital'), findsOneWidget);
      expect(capturedMarkers, isNotEmpty);

      // Moving the Seeker into the other Voronoi cell flips which cell is highlighted
      controller.setDraftMeasuringSeeker(hospFar);
      await tester.pumpAndSettle();
      expect(find.text('Match: Far Hospital'), findsOneWidget);
      expect(
        capturedPolygons.any((p) =>
            p.borderColor == Colors.teal.shade700 && p.points.length >= 3),
        isTrue,
      );
      expect(
        capturedPolygons.any((p) =>
            p.borderColor == Colors.indigo.shade500.withValues(alpha: 0.65) &&
            p.points.length >= 3),
        isTrue,
      );

      // 3. Matching (Station Name Length) highlights the 2 stations matching length 9 with nametags (excludes 8-char Oerlikon)
      controller.setDraftMatchingContext(
        mode: MatchingPreviewMode.transitStationNameLength,
      );
      controller.setDraftMeasuringSeeker(const GeoPoint(47.3779, 8.5402));
      await tester.pumpAndSettle();

      expect(capturedCircles.length, 2);
      expect(find.text('Zurich HB (9 • 2 stations)'), findsOneWidget);
      expect(find.text('Zurich HB'), findsOneWidget);
      expect(find.text('Stadelhof'), findsOneWidget);
      expect(find.text('Oerlikon'), findsNothing);

      // Returning to the Matching: Transit sheet lists the matching stations under "2/3 stations..."
      await tester.tap(find.byTooltip('Return'));
      await tester.pumpAndSettle();
      expect(find.text('2/3 stations with 9 letters'), findsOneWidget);
      expect(find.text('Zurich HB'), findsOneWidget);
      expect(find.text('Stadelhof'), findsOneWidget);
      expect(find.text('Oerlikon'), findsNothing);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      // 4. Tentacles preview renders Voronoi cells clipped to the range circle (Seeker's cell in teal, others in indigo)
      controller.setDraftMeasuringSeeker(seekerPos);
      controller.setDraftTentacleCategory(TentacleCategory.museums);
      controller.startQuestionPreview(QuestionMapPreviewType.tentacles);
      await tester.pumpAndSettle();

      expect(capturedCircles.length, 1);
      expect(
        capturedPolygons.any(
          (p) => p.borderColor == Colors.teal.shade700 && p.points.length >= 3,
        ),
        isTrue,
        reason: 'Tentacles preview must highlight Seeker Voronoi cell in teal',
      );
      expect(
        capturedPolygons.any(
          (p) =>
              p.borderColor == Colors.indigo.shade500.withValues(alpha: 0.65) &&
              p.points.length >= 3,
        ),
        isTrue,
        reason: 'Tentacles preview must draw other candidate Voronoi cells in indigo',
      );

      controller.dispose();
    },
  );
}

class _MockBackgroundLocationService extends _FakeLocationService {
  @override
  Future<bool> hasLocationPermission() async => true;

  @override
  Future<LocationResult> getBackgroundLocation() => getCurrentLocation();
}
