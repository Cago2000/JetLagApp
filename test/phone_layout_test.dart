import 'dart:convert';

import 'package:flutter/rendering.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jetlag_app/main.dart';
import 'package:jetlag_app/models/game_models.dart';
import 'package:jetlag_app/models/geo_models.dart';
import 'package:jetlag_app/models/lobby_models.dart';
import 'package:jetlag_app/models/map_layer_models.dart';
import 'package:jetlag_app/services/elevation_service.dart';
import 'package:jetlag_app/services/game_storage_service.dart';
import 'package:jetlag_app/services/landmark_search_service.dart';
import 'package:jetlag_app/services/lobby_sync_service.dart';
import 'package:jetlag_app/widgets/map_hud_widgets.dart';
import 'package:jetlag_app/widgets/sea_level_overlay.dart';
import 'package:jetlag_app/models/question_models.dart';
import 'package:jetlag_app/models/station_models.dart';
import 'package:jetlag_app/services/location_service.dart';
import 'package:jetlag_app/services/region_search_service.dart';
import 'package:jetlag_app/state/game_controller.dart';
import 'package:jetlag_app/widgets/custom_questions_screen.dart';
import 'package:jetlag_app/widgets/debug_menu_sheet.dart';
import 'package:jetlag_app/widgets/game_setup_screen.dart';
import 'package:jetlag_app/widgets/hider_question_dialog.dart';
import 'package:jetlag_app/widgets/hiding_zone_select_screen.dart';
import 'package:jetlag_app/widgets/lobby_sheet.dart';
import 'package:jetlag_app/widgets/round_time_bonus_screen.dart';
import 'package:jetlag_app/widgets/settings_tab.dart';
import 'package:jetlag_app/widgets/station_sheet.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeLocationService extends LocationService {
  @override
  Future<LocationResult> getCurrentLocation() async =>
      const LocationResult.success(GeoPoint(47.3769, 8.5417));
}

Widget _mockMapBuilder(
  BuildContext context, {
  required MapController mapController,
  required LatLng initialCenter,
  required List<Polygon> polygons,
  required List<Polyline> polylines,
  required List<CircleMarker> circles,
  required List<Marker> markers,
  required void Function(LatLng position) onCameraCenterChanged,
  required void Function(LatLng position) onTap,
}) {
  return Container(
    key: const Key('mock_osm_map'),
    color: Colors.grey.shade200,
  );
}

/// Asserts that a rendered [Text] widget fits on a single line (no unwanted line wrap).
void expectSingleLineText(WidgetTester tester, Finder finder) {
  expect(finder, findsWidgets, reason: 'Expected to find text for $finder');
  for (final element in finder.evaluate()) {
    final renderObj = element.renderObject;
    if (renderObj is RenderParagraph) {
      final plainText = renderObj.text.toPlainText();
      final boxes = renderObj.getBoxesForSelection(
        TextSelection(baseOffset: 0, extentOffset: plainText.length),
      );
      final distinctLines = boxes.map((b) => b.top.round()).toSet();
      expect(
        distinctLines.length,
        lessThanOrEqualTo(1),
        reason:
            'Text "$plainText" wrapped onto ${distinctLines.length} lines at phone width.',
      );
    }
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> setPhoneViewport(
    WidgetTester tester, {
    double width = 360,
    double height = 800,
    double textScale = 1.15,
  }) async {
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
  }

  testWidgets('Game Setup & Configure Questions stay single-line on 360dp phone',
      (WidgetTester tester) async {
    await setPhoneViewport(tester);

    var controller = GameController(locationService: _FakeLocationService());
    await controller.initialize();
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      15000,
    );
    await controller.importCustomStationsFromText(
      'Zürich Hauptbahnhof Gleis 1, 47.3779, 8.5402\nWinterthur, 47.5003, 8.7239',
    );

    await tester.pumpWidget(
      JetLagApp(
        controller: controller,
        mapBuilder: _mockMapBuilder,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // Enter Host Setup
    await tester.tap(find.text('Host Lobby'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // AppBar title stays single-line without subtitle
    expectSingleLineText(tester, find.text('Game Setup'));
    expect(
      find.text('Configure region & stations before opening lobby'),
      findsNothing,
    );

    // Step 1 (Select Play Region) appears first without City/Radius/Polygon selector
    expectSingleLineText(tester, find.text('Select Play Region'));
    expect(find.text('City / Region'), findsNothing);
    expect(find.text('Radius'), findsNothing);
    expect(find.text('Polygon'), findsNothing);
    expectSingleLineText(tester, find.text('Find'));

    // Scroll to Step 2 (Game Scale) and verify all 4 GameSize segments stay single-line
    await tester.scrollUntilVisible(
      find.text('Custom'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    for (final s in GameSize.values) {
      expectSingleLineText(tester, find.text(s.label));
    }

    // Switch to Custom size and verify button stays single-line
    await tester.tap(find.text('Custom'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.textContaining('Configure Questions'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expectSingleLineText(tester, find.textContaining('Configure Questions'));

    // Open Configure Questions page and verify no overflow / wrapping
    await tester.tap(find.textContaining('Configure Questions'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(CustomQuestionsScreen), findsOneWidget);
    expectSingleLineText(tester, find.text('Configure Questions'));

    // Pop back to Game Setup
    await tester.pageBack();
    await tester.pumpAndSettle();

    // Scroll to Step 3 and verify Station Source selector is removed (API-only in Setup)
    await tester.scrollUntilVisible(
      find.text('Load Region Data'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Station Source'), findsNothing);
    expect(find.text('Custom List'), findsNothing);
    expectSingleLineText(tester, find.text('Train Stations'));
    expect(tester.takeException(), isNull);

    controller.dispose();
  });

  testWidgets('Playing tabs, HUD, sheets, and dialogs stay clean on 360dp phone',
      (WidgetTester tester) async {
    await setPhoneViewport(tester);

    final mockLandmarks = MockClient((request) async {
      final q = request.url.queryParameters['q'] ?? '';
      return http.Response.bytes(
        utf8.encode(
          jsonEncode([
            {
              'name': q.contains('museum') ? 'Kunsthaus Zürich' : 'Hospital Zürich',
              'lat': '47.3777',
              'lon': '8.5508',
            },
          ]),
        ),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    var controller = GameController(
      locationService: _FakeLocationService(),
      landmarkService: LandmarkSearchService(client: mockLandmarks),
    );
    await controller.initialize();
    await controller.setGameSize(GameSize.medium);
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
    await controller.setStationSourceMode(StationSourceMode.custom);
    await controller.importCustomStationsFromText(
      'Zürich Hauptbahnhof, 47.3779, 8.5402\nOerlikon, 47.4115, 8.5441',
    );
    await controller.addRadarQuestion(
      center: const GeoPoint(47.3769, 8.5417),
      radiusMeters: 1600,
      isHit: true,
    );
    await controller.addCardFromCatalog(CardCatalog.curses.first);
    await controller.completeSetup();

    await tester.pumpWidget(
      JetLagApp(
        controller: controller,
        mapBuilder: _mockMapBuilder,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // Map HUD and all 6 bottom action buttons stay single-line
    expectSingleLineText(tester, find.textContaining('km² area left'));
    expect(find.textContaining('filters'), findsNothing);
    expect(find.text('1/2 stations'), findsOneWidget);
    for (final label in const [
      'Radar',
      'Thermo',
      'Measure',
      'Matching',
      'Tentacles',
      'Photo',
    ]) {
      expectSingleLineText(tester, find.text(label));
    }

    // Radar sheet (manual mode with side-by-side YES / NO buttons)
    await tester.tap(find.text('Radar'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expectSingleLineText(tester, find.text('Radar Question'));
    expectSingleLineText(tester, find.text('YES (Inside)'));
    expectSingleLineText(tester, find.text('NO (Outside)'));
    expectSingleLineText(tester, find.text('Tap Map'));
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    // Thermometer sheet (side-by-side HOTTER / COLDER buttons)
    await tester.tap(find.text('Thermo'));
    await tester.pumpAndSettle();
    controller.setDraftThermoStart(const GeoPoint(47.3769, 8.5417));
    controller.setDraftThermoEnd(const GeoPoint(47.3869, 8.5417));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expectSingleLineText(tester, find.text('Thermometer Question'));
    expect(find.textContaining('Distance A to B: '), findsOneWidget);
    expect(find.textContaining(' / '), findsOneWidget);
    expect(find.textContaining('Ready'), findsNothing);
    expectSingleLineText(tester, find.text('HOTTER (Near B)'));
    expectSingleLineText(tester, find.text('COLDER (Near A)'));
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    // Measuring sheet (dropdown + CLOSER / FURTHER)
    await tester.tap(find.text('Measure'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expectSingleLineText(tester, find.text('Measuring Question'));
    expectSingleLineText(tester, find.text('CLOSER'));
    expectSingleLineText(tester, find.text('FURTHER'));
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    // Matching sheet -> Landmarks sub-builder
    await tester.tap(find.text('Matching'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Landmarks'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expectSingleLineText(tester, find.text('Matching: Landmarks'));
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    // Tentacles sheet
    await tester.tap(find.text('Tentacles'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expectSingleLineText(tester, find.text('Tentacles Question'));
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    // Questions tab
    await tester.tap(find.text('Questions'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Active Questions'), findsNothing);

    // Curses tab (with active curse + Clear button)
    await tester.tap(find.text('Curses'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expectSingleLineText(tester, find.text('Add Curse'));
    expectSingleLineText(tester, find.text('Clear'));
    final curseCard = tester.widget<Card>(
      find.ancestor(of: find.text('Clear'), matching: find.byType(Card)).first,
    );
    expect(curseCard.color, const Color(0xFF202F40));
    final addCurseBtn = tester.widget<FilledButton>(
      find
          .ancestor(
            of: find.text('Add Curse'),
            matching: find.byType(FilledButton),
          )
          .first,
    );
    expect(
      addCurseBtn.style?.backgroundColor?.resolve({}),
      Colors.deepPurple.shade600,
    );
    final clearCurseBtn = tester.widget<FilledButton>(
      find
          .ancestor(
            of: find.text('Clear'),
            matching: find.byType(FilledButton),
          )
          .first,
    );
    expect(
      clearCurseBtn.style?.backgroundColor?.resolve({}),
      Colors.deepPurple.shade500,
    );
    final curseCardFinder =
        find.ancestor(of: find.text('Clear'), matching: find.byType(Card)).first;
    final wandAvatar = tester.widget<CircleAvatar>(
      find.descendant(
        of: curseCardFinder,
        matching: find.byType(CircleAvatar),
      ),
    );
    expect(wandAvatar.backgroundColor, Colors.deepPurple.shade500);

    // Settings tab (JetLag panels are dark blue)
    await controller.setRole(PlayerRole.hider, forceDebug: true);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expectSingleLineText(tester, find.text('Map Visuals & Previews'));
    final settingsAppearanceCard = tester.widget<Card>(
      find
          .ancestor(
            of: find.text('Appearance'),
            matching: find.byType(Card),
          )
          .first,
    );
    expect(settingsAppearanceCard.color, const Color(0xFF202F40));

    // Open Map tab, Lobby sheet, Debug Menu sheet, Stations sheet, and Question popups
    await controller.updateLobbyConfig(enabled: true, isHost: true);
    await tester.tap(find.text('Map'));
    await tester.pumpAndSettle();
    final syncBtn = find.descendant(
      of: find.byType(AreaStatusCard),
      matching: find.byTooltip('Sync Lobby'),
    );
    expect(syncBtn, findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.byTooltip('Sync Lobby'),
      ),
      findsNothing,
    );
    expect(
      tester.getCenter(syncBtn).dx,
      lessThan(tester.getCenter(find.byTooltip('Point North')).dx),
    );
    for (final txt in tester.widgetList<Text>(
      find.descendant(
        of: find.byType(AreaStatusCard),
        matching: find.byType(Text),
      ),
    )) {
      expect(txt.overflow, isNot(TextOverflow.ellipsis));
    }
    final ctx = tester.element(find.byType(Scaffold).first);
    showLobbySheet(ctx, controller);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expectSingleLineText(tester, find.text('Lobby'));
    expect(find.text('Sync Now'), findsNothing);
    expect(find.text('Live HTTP Room Sync (every 20s)'), findsNothing);
    expect(find.text('Hide Hider Pin from Seekers'), findsNothing);
    expect(find.text('GPS Question Evaluation'), findsNothing);
    expect(find.byTooltip('Copy Room Code'), findsNothing);
    expect(find.byTooltip('Apply Room Code'), findsNothing);
    expect(find.byTooltip('Show Invite QR Code'), findsOneWidget);
    expect(find.byTooltip('Generate New Room Code'), findsNothing);
    expect(find.text('Debug Mode'), findsNothing);
    Navigator.of(ctx).pop();
    await tester.pumpAndSettle();

    showDebugMenuSheet(ctx, controller);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expectSingleLineText(tester, find.text('Debug Menu'));
    expectSingleLineText(tester, find.text('Seeker'));
    expectSingleLineText(tester, find.text('Hider'));
    Navigator.of(ctx).pop();
    await tester.pumpAndSettle();

    showStationsSheet(
      ctx,
      controller,
      fallbackCenter: const GeoPoint(47.3769, 8.5417),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    Navigator.of(ctx).pop();
    await tester.pumpAndSettle();

    showAnsweredQuestionPopup(
      ctx,
      controller,
      controller.activeGame.questions.first,
      isHider: false,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expectSingleLineText(tester, find.text('Answer Arrived'));
    Navigator.of(ctx).pop();
    await tester.pumpAndSettle();

    controller.dispose();
  });

  testWidgets('Select Hiding Zone preview map dynamically fills available space',
      (WidgetTester tester) async {
    await setPhoneViewport(tester, width: 360, height: 840, textScale: 1.0);

    var controller = GameController(locationService: _FakeLocationService());
    await controller.initialize();
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      15000,
    );
    await controller.setStationSourceMode(StationSourceMode.custom);
    await controller.importCustomStationsFromText(
      'Zurich HB, 47.3779, 8.5402\nOerlikon, 47.4115, 8.5441',
    );
    await controller.finishHostSetupAndOpenLobby();
    await controller.setRole(PlayerRole.hider);
    await controller.startGameFromLobby();
    await controller.completeHidingTimerNow();

    await tester.pumpWidget(
      JetLagApp(
        controller: controller,
        startOnMainMenu: false,
        mapBuilder: _mockMapBuilder,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Select Hiding Zone'), findsOneWidget);

    final mapRect = tester.getRect(find.byKey(const Key('mock_osm_map')));
    expect(
      mapRect.height,
      greaterThan(350),
      reason: 'Preview map should dynamically expand beyond 240px to fill space',
    );

    controller.dispose();
  });

  testWidgets(
      'Redmi Note 14 (Android 15 edge-to-edge 393x873dp) clears system bars and uses space cleanly',
      (WidgetTester tester) async {
    // Redmi Note 14 (24117RN76E): 1080x2400 px @ 2.75x DPR (~392.7 x 872.7 dp)
    // Android 15 mandatory edge-to-edge insets (~34 dp top cutout, ~48 dp bottom nav bar)
    const double dpr = 2.75;
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = dpr;
    tester.view.viewPadding = const FakeViewPadding(
      top: 94,
      bottom: 132,
    );
    tester.view.padding = const FakeViewPadding(
      top: 94,
      bottom: 132,
    );
    tester.platformDispatcher.textScaleFactorTestValue = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetViewPadding();
      tester.view.resetPadding();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });

    final viewport = tester.view.physicalSize / dpr;
    final usableBottom = viewport.height - (132 / dpr);

    // 1. Host / Join -> Join Lobby (Android 15 SafeArea check)
    final menuController = GameController(locationService: _FakeLocationService());
    await menuController.initialize();
    await tester.pumpWidget(
      JetLagApp(
        controller: menuController,
        startOnMainMenu: true,
        mapBuilder: _mockMapBuilder,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      tester.getRect(find.text('Host Lobby')).bottom,
      lessThanOrEqualTo(usableBottom),
    );
    expect(
      tester.getRect(find.text('Join Lobby')).bottom,
      lessThanOrEqualTo(usableBottom),
    );
    expect(
      tester.widget<Icon>(find.byIcon(Icons.login)).color,
      Colors.white,
      reason: 'Join Lobby icon should be white on JetLag dark navy card',
    );
    expect(
      tester.widget<Icon>(find.byIcon(Icons.dns_outlined)).color,
      Colors.white,
      reason: 'Host Lobby icon should be white on JetLag dark navy card',
    );
    expect(find.text('Host or Join a Lobby?'), findsNothing);
    expect(find.text('Jet Lag: Hide & Seek'), findsOneWidget);
    expect(
      tester.getRect(find.text('Jet Lag: Hide & Seek')).bottom,
      lessThan(tester.getRect(find.text('Host Lobby')).top),
    );
    expect(
      find.text(
        'Host sets up the game once and opens a room; other players join with the room code.',
      ),
      findsNothing,
    );
    final hostCard = tester.widget<Card>(
      find.ancestor(of: find.text('Host Lobby'), matching: find.byType(Card)).first,
    );
    expect(hostCard.color, const Color(0xFF202F40));
    final joinCard = tester.widget<Card>(
      find.ancestor(of: find.text('Join Lobby'), matching: find.byType(Card)).first,
    );
    expect(joinCard.color, const Color(0xFF202F40));

    expect(menuController.themeMode, AppThemeMode.jetLag);
    expect(find.byTooltip('Settings'), findsOneWidget);
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(SettingsTab), findsOneWidget);
    expect(find.text('Appearance'), findsOneWidget);
    expect(find.text('JetLag'), findsOneWidget);
    expect(find.text('Map Visuals & Previews'), findsNothing);
    expect(find.text('Return to Home Screen'), findsNothing);
    final menuSettingsTheme = Theme.of(tester.element(find.text('Appearance')));
    expect(menuSettingsTheme.scaffoldBackgroundColor, const Color(0xFF334B66));
    await tester.tap(find.byType(DropdownButtonFormField<AppThemeMode>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Light Mode').last);
    await tester.pumpAndSettle();
    expect(menuController.themeMode, AppThemeMode.light);
    await menuController.setThemeMode(AppThemeMode.jetLag);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Join Lobby'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final joinTheme = Theme.of(tester.element(find.text('Enter Host Room Code')));
    expect(joinTheme.scaffoldBackgroundColor, const Color(0xFF334B66));
    expect(joinTheme.colorScheme.surface, const Color(0xFF202F40));
    expect(
      tester.getRect(find.text('Join & Pull Setup')).bottom,
      lessThanOrEqualTo(usableBottom),
    );
    menuController.dispose();

    // 2. Game Setup screen & Configure Questions on Redmi Note 14
    final setupController = GameController(
      locationService: _FakeLocationService(),
      elevationService: _StubElevationService(),
    );
    await setupController.initialize();
    await tester.pumpWidget(
      JetLagApp(
        key: const ValueKey('setup_app'),
        controller: setupController,
        startOnMainMenu: false,
        mapBuilder: _mockMapBuilder,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Host Lobby'));
    await tester.pumpAndSettle();

    await setupController.setGameSize(GameSize.custom);
    await setupController.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      15000,
    );
    await setupController.ensureElevationGridLoaded();
    setupController.setTerrainLayer(MapTerrainLayer.seaLevel);
    await setupController.setStationSourceMode(StationSourceMode.custom);
    await setupController.importCustomStationsFromText(
      'Zürich HB, 47.3779, 8.5402\nOerlikon, 47.4115, 8.5441',
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // Responsive preview map should use extra vertical height (>= 200dp on 873dp)
    await tester.scrollUntilVisible(
      find.byKey(const Key('mock_osm_map')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byKey(const Key('mock_osm_map'))).height,
      greaterThanOrEqualTo(200),
    );
    expect(
      tester.getRect(find.text('Open Lobby')).bottom,
      lessThanOrEqualTo(usableBottom),
    );

    expect(GeoMath.defaultCenter, const GeoPoint(51.4556, 7.0116));
    await tester.scrollUntilVisible(
      find.text('Transit & Boundaries'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      tester.widget<Text>(find.text('Transit & Boundaries')).style?.color,
      Colors.white,
    );
    expect(
      tester.widget<Text>(find.text('Landmarks & Terrain')).style?.color,
      Colors.white,
    );
    expect(find.text('Station Source'), findsNothing);

    // Configure Questions scrolls cleanly without bottom bar collision
    await tester.scrollUntilVisible(
      find.text('Game Scale'),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    final setupTheme = Theme.of(tester.element(find.text('Game Scale')));
    expect(setupTheme.brightness, Brightness.dark);
    expect(setupTheme.scaffoldBackgroundColor, const Color(0xFF334B66));
    expect(setupTheme.cardTheme.color, const Color(0xFF202F40));
    await tester.scrollUntilVisible(
      find.textContaining('Configure Questions'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.textContaining('hiding period').first).style?.color,
      Colors.white,
    );
    final setupStatusHint = tester.widget<Text>(
      find.textContaining('lobby').last,
    );
    expect(setupStatusHint.style?.color, Colors.white);

    await tester.tap(find.textContaining('Configure Questions'));
    await tester.pumpAndSettle();
    expect(find.byType(CustomQuestionsScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
    final customQTheme = Theme.of(tester.element(find.text('Quick Presets')));
    expect(customQTheme.brightness, Brightness.dark);
    expect(customQTheme.scaffoldBackgroundColor, const Color(0xFF334B66));
    expect(customQTheme.cardTheme.color, const Color(0xFF202F40));
    expect(
      tester.widget<Text>(find.text('Quick Presets')).style?.color,
      Colors.white,
    );
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Enable All')).selected,
      isTrue,
    );
    await tester.tap(find.text('Small Preset'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Small Preset')).selected,
      isTrue,
    );
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Enable All')).selected,
      isFalse,
    );
    final firstCustomCard = find
        .descendant(
          of: find.byType(CustomQuestionsScreen),
          matching: find.byType(Card),
        )
        .first;
    final groupSwitchRect = tester.getRect(
      find.descendant(of: firstCustomCard, matching: find.byType(Switch)).first,
    );
    final itemSwitchRect = tester.getRect(
      find
          .descendant(
            of: find
                .descendant(
                  of: firstCustomCard,
                  matching: find.byType(SwitchListTile),
                )
                .first,
            matching: find.byType(Switch),
          )
          .first,
    );
    expect(
      (groupSwitchRect.right - itemSwitchRect.right).abs(),
      lessThanOrEqualTo(1.0),
    );
    await tester.tap(
      find.descendant(of: firstCustomCard, matching: find.byType(SwitchListTile)).first,
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Small Preset')).selected,
      isFalse,
    );
    await tester.tap(find.text('Enable All'));
    await tester.pumpAndSettle();
    final customScrollable = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(CustomQuestionsScreen),
        matching: find.byType(Scrollable),
      ),
    );
    customScrollable.position.jumpTo(customScrollable.position.maxScrollExtent);
    await tester.pump();
    customScrollable.position.jumpTo(customScrollable.position.maxScrollExtent);
    await tester.pumpAndSettle();
    final lastCustomCard = find
        .descendant(
          of: find.byType(CustomQuestionsScreen),
          matching: find.byType(Card),
        )
        .last;
    expect(
      tester.getRect(lastCustomCard).bottom,
      lessThanOrEqualTo(usableBottom),
    );
    await tester.pageBack();
    await tester.pumpAndSettle();

    // 3. Playing Map HUD with Sea Level legend + Layer switcher + Seeker bar
    await setupController.completeSetup();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final seekerBarCardRect = tester.getRect(
      find.ancestor(of: find.text('Radar'), matching: find.byType(Card)).first,
    );
    final legendRect = tester.getRect(find.byType(SeaLevelLegend));
    final layerRect = tester.getRect(find.byType(TerrainLayerButton));
    expect(
      (legendRect.left - 16.0).abs(),
      lessThanOrEqualTo(1.0),
      reason: 'Sea level legend left margin should align with Seeker bar (16dp)',
    );
    expect(
      legendRect.bottom,
      lessThanOrEqualTo(seekerBarCardRect.top),
      reason: 'Sea level legend must clear Seeker bottom panel card completely',
    );
    expect(
      layerRect.bottom,
      lessThanOrEqualTo(seekerBarCardRect.top),
      reason: 'Terrain layer switcher must clear Seeker bottom panel card completely',
    );

    // Switching to Hider drops legend & layer button near bottom (no wasted 96dp gap)
    await setupController.setRole(PlayerRole.hider, forceDebug: true);
    await tester.pumpAndSettle();
    final hiderLegendRect = tester.getRect(find.byType(SeaLevelLegend));
    expect(hiderLegendRect.bottom, greaterThan(legendRect.bottom + 70.0));

    // Tap Map banners render on a single compact row in the bottom panel slot
    await setupController.setRole(PlayerRole.seeker, forceDebug: true);
    setupController.setDraftRadarRadius(1600);
    setupController.setActiveTool(MapPlacementTool.radarCenter);
    await tester.pumpAndSettle();
    expect(find.text('Tap map to set radar (1.60 km)'), findsOneWidget);
    expectSingleLineText(tester, find.text('Tap map to set radar (1.60 km)'));
    final radarBannerRect = tester.getRect(find.byType(PlacementBanner));
    expect(radarBannerRect.height, lessThan(72));
    expect(
      radarBannerRect.bottom,
      greaterThanOrEqualTo(seekerBarCardRect.top),
      reason: 'Placement banner should sit in the bottom question panel slot',
    );

    setupController.setDraftThermoTargetMeters(800);
    setupController.setActiveTool(MapPlacementTool.thermometerStart);
    await tester.pumpAndSettle();
    expect(find.text('Tap map to set point A (800 m)'), findsOneWidget);
    expectSingleLineText(tester, find.text('Tap map to set point A (800 m)'));
    expect(tester.getRect(find.byType(PlacementBanner)).height, lessThan(72));

    setupController.setActiveTool(MapPlacementTool.thermometerEnd);
    await tester.pumpAndSettle();
    expect(find.text('Tap map to set point B (800 m)'), findsOneWidget);
    expectSingleLineText(tester, find.text('Tap map to set point B (800 m)'));
    expect(tester.getRect(find.byType(PlacementBanner)).height, lessThan(72));

    setupController.setActiveTool(MapPlacementTool.measuringSeeker);
    await tester.pumpAndSettle();
    expect(find.text('Tap map to set seeker position'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(PlacementBanner),
        matching: find.byIcon(Icons.touch_app),
      ),
      findsOneWidget,
    );
    expectSingleLineText(tester, find.text('Tap map to set seeker position'));
    final seekerBannerRect = tester.getRect(find.byType(PlacementBanner));
    expect(seekerBannerRect.height, lessThan(72));
    expect(seekerBannerRect.bottom, greaterThanOrEqualTo(seekerBarCardRect.top));
    setupController.setActiveTool(MapPlacementTool.none);
    await tester.pumpAndSettle();

    // Preview banner also sits in the bottom question panel slot
    setupController.startQuestionPreview(QuestionMapPreviewType.radar);
    await tester.pumpAndSettle();
    final previewBannerRect = tester.getRect(
      find.byType(QuestionPreviewBanner),
    );
    expect(previewBannerRect.height, lessThan(72));
    expect(
      previewBannerRect.bottom,
      greaterThanOrEqualTo(seekerBarCardRect.top),
      reason: 'Preview banner should sit in the bottom question panel slot',
    );
    setupController.pauseQuestionPreviewForReopen();
    await tester.pumpAndSettle();

    // Non-blocking curse keeps question panel normal; question-blocking curse turns it purple
    await setupController.addCardFromCatalog(
      CardCatalog.curses.firstWhere((c) => c.id == 'curse_gambler'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Cursed! Cannot ask questions!'), findsNothing);
    var seekerPanelCard = tester.widget<Card>(
      find.ancestor(of: find.text('Radar'), matching: find.byType(Card)).first,
    );
    expect(seekerPanelCard.color, const Color(0xFF202F40));

    await setupController.addCardFromCatalog(
      CardCatalog.curses.firstWhere((c) => c.id == 'curse_bird'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Cursed! Cannot ask questions!'), findsOneWidget);
    expectSingleLineText(tester, find.text('Cursed! Cannot ask questions!'));
    final cursedHeaderRect =
        tester.getRect(find.text('Cursed! Cannot ask questions!'));
    final radarTextRect = tester.getRect(find.text('Radar'));
    final cursedPanelFinder =
        find.ancestor(of: find.text('Radar'), matching: find.byType(Card)).first;
    seekerPanelCard = tester.widget<Card>(cursedPanelFinder);
    expect(seekerPanelCard.color, Colors.deepPurple.shade700);
    expect(cursedHeaderRect.bottom, lessThanOrEqualTo(radarTextRect.top));
    expect(
      tester.getRect(find.byType(SeaLevelLegend)).bottom,
      lessThanOrEqualTo(tester.getRect(cursedPanelFinder).top),
      reason: 'Sea level legend must clear taller purple cursed panel cleanly',
    );
    final actionButtons = tester
        .widgetList<MapActionButton>(find.byType(MapActionButton))
        .toList();
    for (final btn in actionButtons) {
      expect(btn.onPressed, isNull);
      expect(btn.foregroundColor, Colors.white);
      expect(btn.isBlocked, isTrue);
    }
    expect(
      find.descendant(
        of: cursedPanelFinder,
        matching: find.byIcon(Icons.block),
      ),
      findsNWidgets(actionButtons.length),
    );
    await tester.tap(find.text('Radar'));
    await tester.pumpAndSettle();
    expect(find.text('Radar Question'), findsNothing);
    final qCountBeforeBlockedSend = setupController.activeGame.questions.length;
    await setupController.addRadarQuestion(
      center: const GeoPoint(47.3769, 8.5417),
      radiusMeters: 1600,
      isHit: true,
    );
    expect(setupController.activeGame.questions.length, qCountBeforeBlockedSend);

    // On Curses tab, question-blocking curse displays top-right crossed-out A badge cleanly without text overlap
    await tester.tap(find.text('Curses'));
    await tester.pumpAndSettle();
    const blockedIconKey = Key('curse_blocks_questions_icon');
    expect(find.byKey(blockedIconKey), findsOneWidget);
    final blockedIconRect = tester.getRect(find.byKey(blockedIconKey));
    final birdCard = find.ancestor(
      of: find.text('Curse of the Bird Guide'),
      matching: find.byType(Card),
    );
    final gamblerCard = find.ancestor(
      of: find.text('Curse of the Gambler'),
      matching: find.byType(Card),
    );
    expect(
      find.descendant(of: birdCard, matching: find.byKey(blockedIconKey)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: gamblerCard, matching: find.byKey(blockedIconKey)),
      findsNothing,
    );
    expect(
      blockedIconRect.left,
      greaterThanOrEqualTo(
        tester.getRect(find.text('Curse of the Bird Guide')).right,
      ),
    );
    await tester.tap(find.text('Map'));
    await tester.pumpAndSettle();

    final birdCurseId = setupController.activeGame.activeCurses
        .firstWhere((c) => c.name == 'Curse of the Bird Guide')
        .id;
    await setupController.clearCurse(birdCurseId);
    await tester.pumpAndSettle();
    expect(find.text('Cursed! Cannot ask questions!'), findsNothing);
    expect(find.byIcon(Icons.block), findsNothing);
    seekerPanelCard = tester.widget<Card>(cursedPanelFinder);
    expect(seekerPanelCard.color, const Color(0xFF202F40));
    for (final btn in tester.widgetList<MapActionButton>(
      find.byType(MapActionButton),
    )) {
      expect(btn.onPressed, isNotNull);
      expect(btn.foregroundColor, Colors.white);
      expect(btn.isBlocked, isFalse);
    }

    // Bottom sheets clear Android 15 nav bar cleanly
    final ctx = tester.element(find.byType(Scaffold).first);
    showStationsSheet(
      ctx,
      setupController,
      fallbackCenter: const GeoPoint(47.3769, 8.5417),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    Navigator.of(ctx).pop();
    await tester.pumpAndSettle();

    // Settings theme dropdown switches JetLag / Light / Dark cleanly with readable colors
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expectSingleLineText(tester, find.text('Appearance'));
    expect(find.text('JetLag'), findsOneWidget);

    await tester.tap(find.byType(DropdownButtonFormField<AppThemeMode>));
    await tester.pumpAndSettle();
    expect(find.text('Light Mode'), findsWidgets);
    expect(find.text('Dark Mode'), findsWidgets);
    expect(find.text('Colorful Mode'), findsNothing);
    await tester.tap(find.text('Light Mode').last);
    await tester.pumpAndSettle();
    expect(setupController.themeMode, AppThemeMode.light);

    await tester.tap(find.byType(DropdownButtonFormField<AppThemeMode>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dark Mode').last);
    await tester.pumpAndSettle();
    expect(setupController.themeMode, AppThemeMode.dark);
    final darkTheme = Theme.of(tester.element(find.text('Appearance')));
    expect(darkTheme.brightness, Brightness.dark);

    // Map overlays (e.g. Elevation above sea level legend) also follow Dark Mode
    await tester.tap(find.text('Map'));
    await tester.pumpAndSettle();
    final legendTitle = tester.widget<Text>(
      find.text('Elevation above sea level'),
    );
    expect(legendTitle.style?.color, darkTheme.colorScheme.onSurface);
    final legendBox = tester.widget<Container>(
      find
          .ancestor(
            of: find.text('Elevation above sea level'),
            matching: find.byType(Container),
          )
          .first,
    );
    final legendDeco = legendBox.decoration! as BoxDecoration;
    expect(
      legendDeco.color,
      darkTheme.colorScheme.surfaceContainer.withValues(alpha: 0.92),
    );
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(DropdownButtonFormField<AppThemeMode>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('JetLag').last);
    await tester.pumpAndSettle();
    expect(setupController.themeMode, AppThemeMode.jetLag);
    final jetLagTheme =
        Theme.of(tester.element(find.byType(Scaffold).first));
    expect(jetLagTheme.brightness, Brightness.light);
    expect(jetLagTheme.scaffoldBackgroundColor, const Color(0xFF334B66));
    expect(
      jetLagTheme.navigationBarTheme.backgroundColor,
      const Color(0xFF202F40),
    );
    expect(
      jetLagTheme.navigationBarTheme.indicatorColor,
      const Color(0xFFF57A3C),
    );
    expect(
      jetLagTheme.colorScheme.primary,
      const Color(0xFFF57A3C),
    );
    final appearancePanel = Theme.of(tester.element(find.text('Appearance')));
    expect(appearancePanel.brightness, Brightness.dark);
    expect(appearancePanel.colorScheme.surface, const Color(0xFF202F40));
    expect(
      appearancePanel.scaffoldBackgroundColor,
      const Color(0xFF334B66),
    );

    // Theme choice persists across controller reload
    final reloadedThemeController =
        GameController(locationService: _FakeLocationService());
    await reloadedThemeController.initialize();
    expect(reloadedThemeController.themeMode, AppThemeMode.jetLag);
    reloadedThemeController.dispose();

    setupController.dispose();
  });

  testWidgets(
      'JetLag theme colors team GPS pins orange/grey-black and distinguishes multiple cities by border and station colors',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    var controller = GameController(
      locationService: _FakeLocationService(),
      elevationService: _StubElevationService(),
    );
    await controller.initialize();
    expect(controller.themeMode, AppThemeMode.jetLag);

    const city1Center = GeoPoint(47.3769, 8.5417);
    const city2Center = GeoPoint(47.4988, 8.7237);
    await controller.applyRegionPlace(
      RegionPlace(
        id: 'city_1',
        name: 'Zurich',
        displayName: 'Zurich',
        placeType: 'city',
        center: city1Center,
        boundaryPolygon: const [
          GeoPoint(47.35, 8.50),
          GeoPoint(47.40, 8.50),
          GeoPoint(47.40, 8.58),
          GeoPoint(47.35, 8.58),
        ],
        hasExactPolygon: true,
      ),
    );
    await controller.applyRegionPlace(
      RegionPlace(
        id: 'city_2',
        name: 'Winterthur',
        displayName: 'Winterthur',
        placeType: 'city',
        center: city2Center,
        boundaryPolygon: const [
          GeoPoint(47.47, 8.69),
          GeoPoint(47.52, 8.69),
          GeoPoint(47.52, 8.76),
          GeoPoint(47.47, 8.76),
        ],
        hasExactPolygon: true,
      ),
    );
    await controller.setStationSourceMode(StationSourceMode.custom);
    await controller.importCustomStationsFromText(
      'Zurich HB, 47.3779, 8.5402\nWinterthur HB, 47.5002, 8.7235',
    );
    await controller.updateLobbyConfig(enabled: true, isHost: true);
    await controller.setGroupGpsManual(
      team: PlayerRole.seeker,
      location: city1Center,
    );
    await controller.setGroupGpsManual(
      team: PlayerRole.hider,
      location: city2Center,
    );
    controller.setDebugRevealHiderToSeeker(true);

    var capturedPolylines = const <Polyline>[];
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
          return ColoredBox(
            color: Colors.grey.shade200,
            child: Wrap(
              children: markers.map((marker) => marker.child).toList(),
            ),
          );
        },
      ),
    );
    await tester.pump();

    await controller.loadSelectedRegionData(
      includeStations: false,
      includeDistricts: false,
      landmarkCategories: [MeasuringCategory.seaLevel],
    );
    await controller.completeSetup();
    await tester.pump();

    // Verify top main HUD panel & terrain layer button use JetLag navy (not white)
    final areaCard = tester.widget<Card>(
      find.descendant(
        of: find.byType(AreaStatusCard),
        matching: find.byType(Card),
      ),
    );
    expect(areaCard.color, const Color(0xFF202F40));
    final layerMaterial = tester.widget<Material>(
      find
          .descendant(
            of: find.byType(TerrainLayerButton),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(layerMaterial.color, const Color(0xFF202F40));
    await tester.tap(find.byTooltip('Terrain layers'));
    await tester.pumpAndSettle();
    final seaLevelText = tester.widget<Text>(find.text('Sea Level'));
    expect(seaLevelText.style?.color, Colors.white);
    final layerMenuMaterial = tester.widget<Material>(
      find
          .ancestor(
            of: find.text('Sea Level'),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(layerMenuMaterial.color, const Color(0xFF202F40));
    await tester.tap(find.text('Sea Level'));
    await tester.pumpAndSettle();
    final legendTitle = tester.widget<Text>(
      find.text('Elevation above sea level'),
    );
    expect(legendTitle.style?.color, Colors.white);
    final legendBox = tester.widget<Container>(
      find
          .ancestor(
            of: find.text('Elevation above sea level'),
            matching: find.byType(Container),
          )
          .first,
    );
    final legendDeco = legendBox.decoration! as BoxDecoration;
    expect(legendDeco.color, const Color(0xFF202F40).withValues(alpha: 0.84));
    await tester.tap(find.byTooltip('Terrain layers'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Standard'));
    await tester.pumpAndSettle();
    final jetLagQuestionCard = tester.widget<Card>(
      find.ancestor(of: find.text('Radar'), matching: find.byType(Card)).first,
    );
    expect(jetLagQuestionCard.color, const Color(0xFF202F40));
    for (final btn in tester.widgetList<MapActionButton>(
      find.byType(MapActionButton),
    )) {
      expect(btn.foregroundColor, Colors.white);
    }

    // Verify team pins use JetLag orange (search icon) & navy (incognito icon) without SG/HG text
    expect(find.text('SG'), findsNothing);
    expect(find.text('HG'), findsNothing);
    final seekerPinContainer = tester.widget<Container>(
      find
          .ancestor(
            of: find.byIcon(Icons.search),
            matching: find.byType(Container),
          )
          .first,
    );
    final hiderPinContainer = tester.widget<Container>(
      find
          .ancestor(
            of: find.byKey(const Key('hider_incognito_icon')),
            matching: find.byType(Container),
          )
          .first,
    );
    expect(
      (seekerPinContainer.decoration! as BoxDecoration).color,
      Colors.blue.shade800,
    );
    expect(
      (hiderPinContainer.decoration! as BoxDecoration).color,
      Colors.green.shade700,
    );

    // Verify the 2 city border polylines & 2 city train stations have distinct colors per city
    final cityBorderColors =
        capturedPolylines.map((p) => p.color.toARGB32()).toSet();
    expect(cityBorderColors.length, 2);

    final trainIcons = find.byIcon(Icons.train);
    expect(trainIcons, findsNWidgets(2));
    final stationColors = <int>{};
    for (var i = 0; i < 2; i++) {
      final stationContainer = tester.widget<Container>(
        find
            .ancestor(of: trainIcons.at(i), matching: find.byType(Container))
            .first,
      );
      stationColors.add(
        (stationContainer.decoration! as BoxDecoration).color!.toARGB32(),
      );
    }
    expect(stationColors.length, 2);

    // Tapping a transit station pin opens dark-blue detail sheet with white text
    await tester.tap(trainIcons.first);
    await tester.pumpAndSettle();
    final stationSheet = tester.widget<BottomSheet>(find.byType(BottomSheet));
    expect(stationSheet.backgroundColor, const Color(0xFF202F40));
    final stationTitleWidget = tester.widget<Text>(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Zurich HB'),
      ),
    );
    expect(stationTitleWidget.style?.color, Colors.white);
    final validChipWidget = tester.widget<Text>(find.text('Valid'));
    expect(validChipWidget.style?.color, Colors.white);
    final sheetTrainAvatarRect = tester.getRect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(CircleAvatar),
      ),
    );
    final placeRect = tester.getRect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Place'),
      ),
    );
    expect(
      placeRect.top - sheetTrainAvatarRect.bottom,
      greaterThanOrEqualTo(16),
    );
    Navigator.of(tester.element(find.text('Zurich HB'))).pop();
    await tester.pumpAndSettle();

    // Tapping a player GPS pin opens dark-blue GPS info sheet with white text & icons
    final seekerPinGesture = tester.widget<GestureDetector>(
      find
          .ancestor(
            of: find.byIcon(Icons.search),
            matching: find.byType(GestureDetector),
          )
          .first,
    );
    seekerPinGesture.onTap!();
    await tester.pumpAndSettle();
    final gpsSheet = tester.widget<BottomSheet>(find.byType(BottomSheet));
    expect(gpsSheet.backgroundColor, const Color(0xFF202F40));
    final gpsLocIcon = tester.widget<Icon>(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byIcon(Icons.my_location),
      ),
    );
    expect(gpsLocIcon.color, Colors.white);
    final gpsTitle = tester.widget<Text>(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.textContaining('(Seeker)'),
      ),
    );
    expect(gpsTitle.style?.color, Colors.white);
    final gpsHeaderIconRect = tester.getRect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byIcon(Icons.my_location),
      ),
    );
    final gpsPlaceRect = tester.getRect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Place'),
      ),
    );
    expect(
      gpsPlaceRect.top - gpsHeaderIconRect.bottom,
      greaterThanOrEqualTo(16),
    );
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    // Verify Radar Question modal bottom sheet & Preview panel use JetLag dark blue + lighter tags
    await tester.tap(find.text('Radar'));
    await tester.pumpAndSettle();
    final sheetTheme = Theme.of(tester.element(find.text('Radar Question')));
    expect(sheetTheme.colorScheme.surface, const Color(0xFF202F40));
    expect(sheetTheme.chipTheme.backgroundColor, const Color(0xFF334B66));
    expect(sheetTheme.chipTheme.labelStyle?.color, Colors.white);

    await tester.tap(find.text('Map').last);
    await tester.pumpAndSettle();
    final previewCard = tester.widget<Card>(
      find
          .descendant(
            of: find.byType(QuestionPreviewBanner),
            matching: find.byType(Card),
          )
          .first,
    );
    expect(previewCard.color, const Color(0xFF202F40));
    await tester.tap(find.byTooltip('Return'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    // Verify Questions tab & Settings cards / landmark tags use dark blue & white fonts
    await tester.tap(find.text('Questions'));
    await tester.pumpAndSettle();
    final qSummaryTheme =
        Theme.of(tester.element(find.text('No questions tracked yet')));
    expect(qSummaryTheme.brightness, Brightness.dark);
    expect(qSummaryTheme.colorScheme.surface, const Color(0xFF202F40));

    await tester.tap(find.text('Curses'));
    await tester.pumpAndSettle();
    expect(find.text('No active curses right now'), findsOneWidget);
    expect(
      find.ancestor(
        of: find.text('No active curses right now'),
        matching: find.byType(Card),
      ),
      findsNothing,
    );

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    controller.setShowLandmarkPreviewsOnMap(true);
    await tester.pumpAndSettle();
    expect(find.text('Session & Mode'), findsNothing);
    expect(find.text('Return to Home Screen'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('Map Visuals & Previews'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    final visualsText =
        tester.widget<Text>(find.text('Map Visuals & Previews'));
    expect(visualsText.style?.color, Colors.white);
    final settingsTheme =
        Theme.of(tester.element(find.text('Map Visuals & Previews')));
    expect(
      settingsTheme.scaffoldBackgroundColor,
      const Color(0xFF334B66),
    );
    expect(settingsTheme.chipTheme.backgroundColor, const Color(0xFF334B66));
    expect(settingsTheme.chipTheme.labelStyle?.color, Colors.white);

    // Check Debug Menu dark-blue redesign
    await controller.updateLobbyConfig(
      enabled: true,
      isHost: true,
      roomCode: 'K7M2QX9TPA',
      debugModeEnabled: true,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Debug Menu'));
    await tester.pumpAndSettle();
    final debugTheme = Theme.of(tester.element(find.text('Debug Menu')));
    expect(debugTheme.brightness, Brightness.dark);
    expect(debugTheme.colorScheme.surface, const Color(0xFF202F40));
    final debugHeaderIcon = tester.widget<Icon>(
      find.descendant(
        of: find.ancestor(
          of: find.text('Debug Menu'),
          matching: find.byType(Row),
        ),
        matching: find.byIcon(Icons.bug_report),
      ),
    );
    expect(debugHeaderIcon.color, Colors.white);
    expect(
      DefaultTextStyle.of(tester.element(find.text('Debug Menu'))).style.color,
      Colors.white,
    );
    final gpsCoordFinder = find.descendant(
      of: find.byType(LobbyGroupGpsTile).first,
      matching: find.textContaining(','),
    );
    expect(gpsCoordFinder, findsOneWidget);
    expect(
      tester.widget<Text>(gpsCoordFinder).style?.color,
      Colors.white,
    );
    await tester.tap(find.byIcon(Icons.close).last);
    await tester.pumpAndSettle();

    // Check Lobby sheet (dark-blue background, white Lobby text, no outer Card) & QR Invite sheet
    await tester.tap(find.byTooltip('Lobby & Group GPS'));
    await tester.pumpAndSettle();
    final lobbyBottomSheet = tester.widget<BottomSheet>(find.byType(BottomSheet).last);
    expect(lobbyBottomSheet.backgroundColor, const Color(0xFF202F40));
    expect(tester.widget<Text>(find.text('Lobby')).style?.color, Colors.white);
    expect(
      find.ancestor(
        of: find.byType(LobbyTeamRosterSection),
        matching: find.byType(Card),
      ),
      findsNothing,
    );
    final lobbyTheme = Theme.of(tester.element(find.text('Hider Team (0)')));
    expect(lobbyTheme.brightness, Brightness.dark);
    expect(lobbyTheme.colorScheme.surface, const Color(0xFF202F40));
    await tester.tap(find.byTooltip('Show Invite QR Code').first);
    await tester.pumpAndSettle();
    final qrTheme = Theme.of(tester.element(find.text('Invite Players')));
    expect(qrTheme.brightness, Brightness.dark);
    expect(qrTheme.colorScheme.surface, const Color(0xFF202F40));
    await tester.tap(find.byTooltip('Close').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.close).last);
    await tester.pumpAndSettle();

    // Check AlertDialog popups are dark-blue with white font and JetLag red-orange buttons
    await tester.tap(find.byTooltip('Main Menu'));
    await tester.pumpAndSettle();
    final dialogTheme = Theme.of(tester.element(find.text('Return to Main Menu?')));
    expect(dialogTheme.brightness, Brightness.dark);
    expect(dialogTheme.dialogTheme.backgroundColor, const Color(0xFF202F40));
    expect(dialogTheme.dialogTheme.titleTextStyle?.color, Colors.white);
    expect(dialogTheme.colorScheme.primary, const Color(0xFFF57A3C));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    controller.dispose();
  });

  testWidgets(
      'Game Setup styling, city search icon, and Hiding Zone Picker multi-city colors',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    var controller = GameController(
      locationService: _FakeLocationService(),
      regionSearchService: _StubRegionSearchService(),
      landmarkService: _EmptyLandmarkSearchService(),
    );
    await controller.initialize();
    expect(controller.themeMode, AppThemeMode.jetLag);

    const city1Center = GeoPoint(47.3769, 8.5417);
    const city2Center = GeoPoint(47.4988, 8.7237);
    await controller.applyRegionPlace(
      RegionPlace(
        id: 'city_1',
        name: 'Zurich',
        displayName: 'Zurich',
        placeType: 'city',
        center: city1Center,
        boundaryPolygon: const [
          GeoPoint(47.35, 8.50),
          GeoPoint(47.40, 8.50),
          GeoPoint(47.40, 8.58),
          GeoPoint(47.35, 8.58),
        ],
        hasExactPolygon: true,
      ),
    );
    await controller.applyRegionPlace(
      RegionPlace(
        id: 'city_2',
        name: 'Winterthur',
        displayName: 'Winterthur',
        placeType: 'city',
        center: city2Center,
        boundaryPolygon: const [
          GeoPoint(47.47, 8.69),
          GeoPoint(47.52, 8.69),
          GeoPoint(47.52, 8.76),
          GeoPoint(47.47, 8.76),
        ],
        hasExactPolygon: true,
      ),
    );
    await controller.setStationSourceMode(StationSourceMode.custom);
    await controller.importCustomStationsFromText(
      'Zurich HB, 47.3779, 8.5402\nWinterthur HB, 47.5002, 8.7235',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFFF57A3C),
          ).copyWith(
            primary: const Color(0xFFF57A3C),
            onPrimary: Colors.white,
          ),
          useMaterial3: true,
        ),
        home: GameSetupScreen(
          controller: controller,
          mapBuilder: _mockMapBuilder,
        ),
      ),
    );
    await tester.pump();

    // City/Radius/Polygon toggle removed; city search shown by default
    expect(find.text('City / Region'), findsNothing);
    expect(find.text('Radius'), findsNothing);
    expect(find.text('Polygon'), findsNothing);

    // Selected SegmentedButton & FilterChips use primary color (same as Switch slider)
    await tester.scrollUntilVisible(
      find.byType(SegmentedButton<GameSize>),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    final gameSizeBtn = tester.widget<SegmentedButton<GameSize>>(
      find.byType(SegmentedButton<GameSize>),
    );
    final selectedBg = gameSizeBtn.style?.backgroundColor?.resolve(
      {WidgetState.selected},
    );
    expect(selectedBg, const Color(0xFFF57A3C));

    await tester.scrollUntilVisible(
      find.text('Districts'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    final districtsChip = tester.widget<FilterChip>(
      find.widgetWithText(FilterChip, 'Districts'),
    );
    expect(districtsChip.selectedColor, const Color(0xFFF57A3C));

    // Loaded empty category (0) is visibly distinct from unloaded category
    await controller.loadSelectedRegionData(
      landmarkCategories: const [MeasuringCategory.aquarium],
    );
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilterChip, 'Aquarium (0)'), findsOneWidget);
    expect(find.widgetWithText(FilterChip, 'Library'), findsOneWidget);

    // Region search uses city icon for city-tagged entries (not polygon icon)
    await controller.searchRegions('Essen');
    await tester.pump();
    final cityTile = find.widgetWithText(ListTile, 'Essen');
    await tester.scrollUntilVisible(
      cityTile,
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    final stateTile = find.widgetWithText(ListTile, 'North Rhine');
    expect(
      find.descendant(of: cityTile, matching: find.byIcon(Icons.location_city)),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: cityTile,
        matching: find.byIcon(Icons.pentagon_outlined),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: stateTile,
        matching: find.byIcon(Icons.pentagon_outlined),
      ),
      findsOneWidget,
    );

    // Hiding Zone Picker applies multi-city border polylines & per-city station colors
    var zonePolylines = const <Polyline>[];
    await tester.pumpWidget(
      MaterialApp(
        home: HidingZoneSelectScreen(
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
            zonePolylines = polylines;
            return ColoredBox(
              color: Colors.grey.shade200,
              child: Wrap(
                children: markers.map((marker) => marker.child).toList(),
              ),
            );
          },
        ),
      ),
    );
    await tester.pump();

    final zoneTheme = Theme.of(tester.element(find.text('Select Hiding Zone')));
    expect(zoneTheme.brightness, Brightness.dark);
    expect(zoneTheme.scaffoldBackgroundColor, const Color(0xFF334B66));
    expect(zoneTheme.cardTheme.color, const Color(0xFF202F40));

    expect(
      zonePolylines.map((p) => p.color.toARGB32()).toSet().length,
      2,
    );
    final zoneTrains = find.byIcon(Icons.train);
    expect(zoneTrains, findsNWidgets(2));
    final zoneStationColors = <int>{};
    for (var i = 0; i < 2; i++) {
      final stationContainer = tester.widget<Container>(
        find
            .ancestor(of: zoneTrains.at(i), matching: find.byType(Container))
            .first,
      );
      zoneStationColors.add(
        (stationContainer.decoration! as BoxDecoration).color!.toARGB32(),
      );
    }
    expect(zoneStationColors.length, 2);

    // Tapping station picker opens capped bottom sheet with top space and X in top right
    await tester.tap(find.text('Pick a train station'));
    await tester.pumpAndSettle();
    final sheetFinder = find.byType(BottomSheet);
    expect(sheetFinder, findsOneWidget);
    final sheetRect = tester.getRect(sheetFinder);
    expect(sheetRect.top, greaterThan(100));
    final closeFinder = find.descendant(
      of: sheetFinder,
      matching: find.byIcon(Icons.close),
    );
    expect(closeFinder, findsOneWidget);
    expect(tester.getCenter(closeFinder).dx, greaterThan(sheetRect.center.dx));
    await tester.tap(closeFinder);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(controller.activeGame.hidingStation, isNull);

    controller.dispose();
  });

  testWidgets(
      'Game Setup keeps Subway & Light Rail chip text white in JetLag dark-blue theme',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    var controller = GameController(
      locationService: _FakeLocationService(),
      regionSearchService: _StubRegionSearchService(),
      landmarkService: _EmptyLandmarkSearchService(),
      elevationService: _StubElevationService(),
    );
    await controller.initialize();
    await controller.applyRegionPlace(
      RegionPlace(
        id: 'city_essen',
        name: 'Essen',
        displayName: 'Essen, Germany',
        placeType: 'city',
        center: const GeoPoint(51.4556, 7.0116),
        boundaryPolygon: const [
          GeoPoint(51.40, 6.95),
          GeoPoint(51.50, 6.95),
          GeoPoint(51.50, 7.08),
          GeoPoint(51.40, 7.08),
        ],
        hasExactPolygon: true,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: JetLagDarkBlueScope(
          child: GameSetupScreen(
            controller: controller,
            mapBuilder: _mockMapBuilder,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Include subway & light rail stations'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('Subway & Light Rail'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    final subwayTitleFinder = find.text('Subway & Light Rail');
    final subwayChip = tester.widget<FilterChip>(
      find.ancestor(
        of: subwayTitleFinder,
        matching: find.byType(FilterChip),
      ),
    );
    expect(subwayChip.labelStyle?.color, Colors.white);
    expect(
      Theme.of(tester.element(subwayTitleFinder)).disabledColor,
      const Color(0x99FFFFFF),
    );

    final allNoneSegmented = find.byType(SegmentedButton<bool>);
    await tester.ensureVisible(allNoneSegmented);
    await tester.pumpAndSettle();
    expect(allNoneSegmented, findsOneWidget);
    expect(
      find.descendant(of: allNoneSegmented, matching: find.text('All')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: allNoneSegmented, matching: find.text('None')),
      findsOneWidget,
    );
    expect(
      tester.widget<SegmentedButton<bool>>(allNoneSegmented).selected,
      const <bool>{},
    );
    await tester.tap(
      find.descendant(of: allNoneSegmented, matching: find.text('All')),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<SegmentedButton<bool>>(allNoneSegmented).selected,
      const <bool>{true},
    );
    await tester.tap(
      find.descendant(of: allNoneSegmented, matching: find.text('None')),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<SegmentedButton<bool>>(allNoneSegmented).selected,
      const <bool>{false},
    );
    await tester.tap(
      find.descendant(of: allNoneSegmented, matching: find.text('All')),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<SegmentedButton<bool>>(allNoneSegmented).selected,
      const <bool>{true},
    );

    controller.dispose();
  });

  testWidgets(
      'AreaStatusCard shows round timer next to station count and LobbyPanel lists Round Times',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(360, 780);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = GameStorageService();
    final starter = JetLagGame.createDefault(
      id: 'g_round_time',
      name: 'Round Timer Game',
    ).copyWith(
      isSetupComplete: true,
      role: PlayerRole.hider,
      phase: GamePhase.lobby,
      roundNumber: 3,
      apiStations: const [
        TrainStation(
          id: 's1',
          name: 'Essen Hbf',
          location: GeoPoint(51.4513, 7.0147),
          source: StationSource.api,
        ),
      ],
      roundHistory: const [
        RoundRecord(
          roundNumber: 1,
          hiderTeamNames: ['Alice', 'Bob'],
          durationSeconds: 125,
        ),
        RoundRecord(
          roundNumber: 2,
          hiderTeamNames: ['Cara'],
          durationSeconds: 3665,
        ),
      ],
      lobby: const GameLobbyState(
        enabled: true,
        isHost: true,
        liveSyncEnabled: false,
        roomCode: 'ROUND1',
        localPlayerId: 'p1',
        playerName: 'Alice',
        players: [
          LobbyPlayer(
            id: 'p1',
            name: 'Alice',
            role: PlayerRole.hider,
          ),
          LobbyPlayer(
            id: 'p2',
            name: 'Bob',
            role: PlayerRole.hider,
          ),
          LobbyPlayer(
            id: 'p3',
            name: 'Cara',
            role: PlayerRole.seeker,
          ),
        ],
      ),
    );
    await store.saveAll([starter], starter.id);

    var controller = GameController(
      storage: store,
      locationService: _FakeLocationService(),
      landmarkService: _EmptyLandmarkSearchService(),
      regionSearchService: _StubRegionSearchService(),
      elevationService: _StubElevationService(),
    );
    await controller.initialize();

    await tester.pumpWidget(
      MaterialApp(
        home: JetLagDarkBlueScope(
          child: Scaffold(
            body: Column(
              children: [
                AreaStatusCard(
                  gameAreaDefined: true,
                  analysis: const RegionAnalysis(
                    validPolygons: [],
                    eliminatedPolygons: [],
                    outsideMaskPolygons: [],
                    totalAreaSqKm: 25.0,
                    remainingAreaSqKm: 12.4,
                    eliminatedAreaSqKm: 12.6,
                  ),
                  totalStationCount: 12,
                  validStationCount: 4,
                  isFetchingStations: false,
                  mapRotationDegrees: 0,
                  onResetNorth: () {},
                  onCenterGps: () {},
                  useMockGps: false,
                  isLocating: false,
                  mockGpsLocation: const GeoPoint(51.4556, 7.0116),
                  mockGpsExpanded: false,
                  onToggleMockGpsExpanded: () {},
                  onTapMapToMoveMock: () {},
                  roundElapsedSeconds: 125,
                  showRoundTime: true,
                ),
                Expanded(
                  child: SingleChildScrollView(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: ListenableBuilder(
                        listenable: controller,
                        builder: (context, _) => LobbyPanel(
                          controller: controller,
                          embedInCard: false,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('4/12 stations'), findsOneWidget);
    expect(find.text('02:05'), findsNWidgets(2)); // AreaStatusCard + Round 1
    for (final txt in tester.widgetList<Text>(
      find.descendant(
        of: find.byType(AreaStatusCard),
        matching: find.byType(Text),
      ),
    )) {
      expect(txt.overflow, isNot(TextOverflow.ellipsis));
    }

    final leaderboard = find.byType(LobbyRoundHistorySection);
    final caraInLeaderboard = find.descendant(
      of: leaderboard,
      matching: find.text('Cara'),
    );
    expect(find.textContaining('Teams ('), findsNothing);
    expect(find.text('Leaderboard'), findsOneWidget);
    expect(find.text('2 rounds'), findsOneWidget);
    expect(find.text('#1'), findsOneWidget);
    expect(find.text('#2'), findsOneWidget);
    expect(find.byIcon(Icons.emoji_events), findsOneWidget);
    expect(find.byIcon(Icons.military_tech), findsOneWidget);
    expect(find.text('Round 2'), findsOneWidget);
    expect(find.text('Round 1'), findsOneWidget);
    expect(caraInLeaderboard, findsOneWidget);
    expect(find.text('Alice, Bob'), findsOneWidget);
    expect(find.text('1:01:05'), findsOneWidget);
    // Longest hiding time (Round 2) ranks above shorter time (Round 1),
    // players appear on a new line below Round N, and columns align vertically.
    expect(
      tester.getCenter(find.text('#1')).dy,
      lessThan(tester.getCenter(find.text('#2')).dy),
    );
    expect(
      tester.getCenter(find.text('1:01:05')).dy,
      lessThan(tester.getCenter(find.text('02:05').last).dy),
    );
    expect(
      tester.getTopLeft(find.text('Round 2')).dx,
      moreOrLessEquals(tester.getTopLeft(find.text('Round 1')).dx, epsilon: 0.5),
    );
    expect(
      tester.getTopLeft(caraInLeaderboard).dx,
      moreOrLessEquals(
        tester.getTopLeft(find.text('Alice, Bob')).dx,
        epsilon: 0.5,
      ),
    );
    expect(
      tester.getTopLeft(caraInLeaderboard).dy,
      greaterThan(tester.getBottomLeft(find.text('Round 2')).dy - 1),
    );
    expect(
      tester.getTopRight(find.text('1:01:05')).dx,
      moreOrLessEquals(
        tester.getTopRight(find.text('02:05').last).dx,
        epsilon: 0.5,
      ),
    );

    // Player name and room code inputs are locked (and regen hidden) once Round 1 has started
    // and visually greyed out compared to unlocked fields.
    final nameField = tester.widget<TextField>(
      find.widgetWithText(TextField, 'Your Player Name'),
    );
    expect(nameField.enabled, isFalse);
    expect(nameField.decoration?.fillColor, const Color(0xFF1A2634));
    expect(nameField.style?.color?.a, lessThan(0.6));
    final roomField = tester.widget<TextField>(
      find.widgetWithText(TextField, 'Room Code'),
    );
    expect(roomField.enabled, isFalse);
    expect(roomField.decoration?.fillColor, const Color(0xFF1A2634));
    expect(roomField.style?.color?.a, lessThan(0.6));
    expect(find.byTooltip('Generate New Room Code'), findsNothing);

    // Non-host in Lobby Room still sees the Room Code (greyed out) & Invite QR button.
    await controller.updateLobbyConfig(isHost: false);
    await tester.pump();
    final guestRoomField = tester.widget<TextField>(
      find.widgetWithText(TextField, 'Room Code'),
    );
    expect(guestRoomField.enabled, isFalse);
    expect(find.byTooltip('Show Invite QR Code'), findsOneWidget);
    await controller.updateLobbyConfig(isHost: true);
    await tester.pump();

    // When a 3rd round is live, the hint includes the live round ('3 rounds')
    // and the live round participates in ranking (#3 at 00:00, then overtakes #2 at 03:20).
    await controller.startGameFromLobby();
    await controller.completeHidingTimerNow();
    await tester.pump();
    expect(find.text('3 rounds'), findsOneWidget);
    expect(find.text('LIVE'), findsOneWidget);
    expect(find.text('#3'), findsOneWidget);
    expect(find.text('Round 3'), findsOneWidget);
    expect(
      tester.getCenter(find.text('Round 1')).dy,
      lessThan(tester.getCenter(find.text('Round 3')).dy),
    );
    expect(find.text('GPS'), findsOneWidget);
    expect(find.text('GPS Off'), findsNothing);
    expect(find.text('GPS On'), findsNothing);
    expect(find.text('GPS Paused'), findsNothing);

    // Seed live timer at 03:20 (200s) so Round 3 overtakes Round 1 (125s -> 02:05)
    final overtakenGame = controller.activeGame.copyWith(
      phase: GamePhase.playing,
      runElapsedSeconds: 200,
      runTimerRunning: true,
      runLastStartedAtEpochMs: DateTime.now().millisecondsSinceEpoch,
    );
    await store.saveAll([overtakenGame], overtakenGame.id);
    controller.dispose();
    controller = GameController(
      storage: store,
      locationService: _FakeLocationService(),
      landmarkService: _EmptyLandmarkSearchService(),
      regionSearchService: _StubRegionSearchService(),
      elevationService: _StubElevationService(),
    );
    await controller.initialize();
    await tester.pumpWidget(
      MaterialApp(
        home: JetLagDarkBlueScope(
          child: Scaffold(
            body: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: LobbyPanel(
                  controller: controller,
                  embedInCard: false,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(
      tester.getCenter(find.text('Round 2')).dy,
      lessThan(tester.getCenter(find.text('Round 3')).dy),
    );
    expect(
      tester.getCenter(find.text('Round 3')).dy,
      lessThan(tester.getCenter(find.text('Round 1')).dy),
    );

    // Verify RoundTimeBonusScreen live-updates round time & placement as bonus minutes change
    await tester.pumpWidget(
      MaterialApp(
        home: JetLagDarkBlueScope(
          child: RoundTimeBonusScreen(
            controller: controller,
            baseElapsedSeconds: 60,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Add time bonus'), findsOneWidget);
    expect(find.text('00:01:00'), findsOneWidget);
    expect(find.text('#3'), findsOneWidget);
    final timePanelFinder = find
        .ancestor(of: find.text('00:01:00'), matching: find.byType(Container))
        .first;
    final timePanelContainer = tester.widget<Container>(timePanelFinder);
    final initialPanelWidth = tester.getSize(timePanelFinder).width;
    expect(
      (timePanelContainer.decoration! as BoxDecoration).color,
      const Color(0xFF3E5A7A),
    );
    final rankPanelContainer = tester.widget<Container>(
      find.ancestor(of: find.text('#3'), matching: find.byType(Container)).first,
    );
    expect(identical(timePanelContainer, rankPanelContainer), isTrue);

    await tester.enterText(find.byType(TextField), '5');
    await tester.pump();
    expect(find.text('00:06:00'), findsOneWidget);
    expect(find.text('#2'), findsOneWidget);
    expect(find.textContaining('+ 5 min'), findsNothing);

    await tester.enterText(find.byType(TextField), '65');
    await tester.pump();
    expect(find.text('01:06:00'), findsOneWidget);
    expect(find.text('#1'), findsOneWidget);
    expect(
      tester.getSize(
        find
            .ancestor(
              of: find.text('01:06:00'),
              matching: find.byType(Container),
            )
            .first,
      ).width,
      moreOrLessEquals(initialPanelWidth, epsilon: 1.0),
    );

    await controller.endRoundAndPrepareNextRound(
      bonusMinutes: 65,
      baseElapsedSeconds: 60,
    );
    expect(controller.roundHistory.last.durationSeconds, 3960);

    // Leaderboard caps height to fit ~5 rounds and scrolls for additional rounds
    final sevenRoundGame = controller.activeGame.copyWith(
      roundHistory: [
        for (var i = 1; i <= 7; i++)
          RoundRecord(
            roundNumber: i,
            hiderTeamNames: ['Player $i'],
            durationSeconds: i * 100,
          ),
      ],
    );
    await store.saveAll([sevenRoundGame], sevenRoundGame.id);
    controller.dispose();
    controller = GameController(
      storage: store,
      locationService: _FakeLocationService(),
      landmarkService: _EmptyLandmarkSearchService(),
      regionSearchService: _StubRegionSearchService(),
      elevationService: _StubElevationService(),
    );
    await controller.initialize();
    await tester.pumpWidget(
      MaterialApp(
        home: JetLagDarkBlueScope(
          child: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(12),
              child: LobbyRoundHistorySection(controller: controller),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final leaderboardScrollView = find.descendant(
      of: find.byType(LobbyRoundHistorySection),
      matching: find.byType(SingleChildScrollView),
    );
    expect(leaderboardScrollView, findsOneWidget);
    expect(tester.getSize(leaderboardScrollView).height, lessThanOrEqualTo(260));
    final seventhRoundFinder = find.text('Round 1');
    await tester.scrollUntilVisible(
      seventhRoundFinder,
      100,
      scrollable: find.descendant(
        of: leaderboardScrollView,
        matching: find.byType(Scrollable),
      ),
    );
    expect(seventhRoundFinder, findsOneWidget);

    // Main menu design-only Settings never shows Debug Mode even while hosting;
    // full in-game Settings shows Debug Mode at the very bottom for the Host only.
    await tester.pumpWidget(
      MaterialApp(
        home: JetLagDarkBlueScope(
          child: Scaffold(
            body: SettingsTab(
              controller: controller,
              designOnly: true,
              showDebugModeSetting: false,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Debug Mode'), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        home: JetLagDarkBlueScope(
          child: Scaffold(
            body: SettingsTab(controller: controller),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final visualsHeader = find.text('Map Visuals & Previews');
    final debugHeader = find.text('Debug Mode');
    await tester.scrollUntilVisible(
      debugHeader,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(debugHeader, findsOneWidget);
    expect(find.text('Debug Options'), findsOneWidget);
    expect(find.text('Lobby Debug Options'), findsNothing);
    expect(
      tester.getCenter(debugHeader).dy,
      greaterThan(tester.getCenter(visualsHeader).dy),
    );

    await controller.updateLobbyConfig(isHost: false);
    await tester.pumpAndSettle();
    expect(find.text('Debug Mode'), findsNothing);

    controller.dispose();
  });

  testWidgets(
      'Game Setup places each API load tag on its own row and Hiding Zone Picker shows live GPS pin',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = GameController(
      locationService: _FakeLocationService(),
      regionSearchService: _StubRegionSearchService(),
      landmarkService: _EmptyLandmarkSearchService(),
      elevationService: _StubElevationService(),
      lobbySyncService: LobbySyncService(
        client: MockClient((_) async => http.Response('null', 200)),
      ),
    );
    await controller.initialize();
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      5000,
    );
    await controller.setStationSourceMode(StationSourceMode.custom);
    await controller.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');

    // 1. Game Setup Step 3: each API load tag sits on its own dedicated line
    await tester.pumpWidget(
      MaterialApp(
        home: GameSetupScreen(controller: controller),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Train Stations'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    final trainCenter = tester.getCenter(find.text('Train Stations'));
    final districtsCenter = tester.getCenter(find.text('Districts'));
    expect(districtsCenter.dy, greaterThan(trainCenter.dy + 16));

    await tester.scrollUntilVisible(
      find.text(MeasuringCategory.museum.label),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    final hospitalCenter =
        tester.getCenter(find.text(MeasuringCategory.hospital.label));
    final museumCenter =
        tester.getCenter(find.text(MeasuringCategory.museum.label));
    expect(museumCenter.dy, greaterThan(hospitalCenter.dy + 16));

    // 2. Hiding Zone Picker: shows live GPS pin alongside station pins
    await controller.fetchCurrentLocation();
    await controller.setRole(PlayerRole.hider);
    await controller.finishHostSetupAndOpenLobby(
      roomCode: 'ZGPS1',
      publishSetup: false,
    );
    await controller.startGameFromLobby(hidingDurationSecondsOverride: 0);

    await tester.pumpWidget(
      MaterialApp(
        home: HidingZoneSelectScreen(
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
              Wrap(
                children: markers.map((m) => m.child).toList(),
              ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('hiding_zone_live_gps_pin')), findsOneWidget);

    controller.dispose();
  });
}

class _EmptyLandmarkSearchService extends LandmarkSearchService {
  @override
  Future<LandmarkFetchResult> fetchLandmarks({
    required MeasuringCategory category,
    GeoPoint? seekerPosition,
    List<List<GeoPoint>> regionPolygons = const [],
    String customQuery = '',
    double? searchRadiusMeters,
  }) async =>
      const LandmarkFetchResult.success([]);
}

class _StubRegionSearchService extends RegionSearchService {
  @override
  Future<RegionSearchResult> searchPlaces(String query) async {
    return RegionSearchResult.success([
      RegionPlace(
        id: 'city_essen',
        name: 'Essen',
        displayName: 'Essen, Germany',
        placeType: 'city',
        center: const GeoPoint(51.4556, 7.0116),
        boundaryPolygon: const [
          GeoPoint(51.40, 6.95),
          GeoPoint(51.50, 6.95),
          GeoPoint(51.50, 7.08),
          GeoPoint(51.40, 7.08),
        ],
        hasExactPolygon: true,
      ),
      RegionPlace(
        id: 'state_nrw',
        name: 'North Rhine',
        displayName: 'North Rhine-Westphalia, Germany',
        placeType: 'state',
        center: const GeoPoint(51.43, 7.66),
        boundaryPolygon: const [
          GeoPoint(51.0, 6.0),
          GeoPoint(52.0, 6.0),
          GeoPoint(52.0, 8.5),
          GeoPoint(51.0, 8.5),
        ],
        hasExactPolygon: true,
      ),
    ]);
  }
}

class _StubElevationService extends ElevationService {
  @override
  Future<ElevationGridResult> fetchElevationGrid({
    required List<List<GeoPoint>> regionPolygons,
    int? gridSize,
  }) async {
    return const ElevationGridResult.success(
      ElevationGrid(
        minLat: 47.2,
        maxLat: 47.55,
        minLng: 8.3,
        maxLng: 8.8,
        rows: 3,
        cols: 3,
        elevationsMeters: [380, 410, 460, 405, 440, 510, 420, 490, 580],
      ),
    );
  }
}
