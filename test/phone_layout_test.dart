import 'package:flutter/rendering.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_app/main.dart';
import 'package:jetlag_app/models/game_models.dart';
import 'package:jetlag_app/models/geo_models.dart';
import 'package:jetlag_app/models/question_models.dart';
import 'package:jetlag_app/models/station_models.dart';
import 'package:jetlag_app/services/location_service.dart';
import 'package:jetlag_app/state/game_controller.dart';
import 'package:jetlag_app/widgets/custom_questions_screen.dart';
import 'package:jetlag_app/widgets/debug_menu_sheet.dart';
import 'package:jetlag_app/widgets/hider_question_dialog.dart';
import 'package:jetlag_app/widgets/lobby_sheet.dart';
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

    final controller = GameController(locationService: _FakeLocationService());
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

    // AppBar title & subtitle stay single-line
    expectSingleLineText(tester, find.text('Game Setup'));
    expectSingleLineText(
      tester,
      find.text('Configure region & stations before opening lobby'),
    );

    // All 4 GameSize segments stay single-line
    for (final s in GameSize.values) {
      expectSingleLineText(tester, find.text(s.label));
    }

    // Switch to Custom size and verify button stays single-line
    await tester.tap(find.text('Custom'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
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

    // Scroll to Step 2 and check Region mode SegmentedButton
    await tester.scrollUntilVisible(
      find.text('Select Play Region'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expectSingleLineText(tester, find.text('City / Region'));
    expectSingleLineText(tester, find.text('Radius'));
    expectSingleLineText(tester, find.text('Polygon'));

    // Switch to Radius mode and verify quick circle button stays single-line
    await tester.tap(find.text('Radius'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expectSingleLineText(tester, find.textContaining('Circle ('));
    expectSingleLineText(tester, find.text('Pick Circle Center on Map'));

    // Scroll to Step 3 and check StationSourceMode SegmentedButton
    await tester.scrollUntilVisible(
      find.text('Station Source'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    for (final m in StationSourceMode.values) {
      expectSingleLineText(tester, find.text(m.label));
    }
    expect(tester.takeException(), isNull);

    controller.dispose();
  });

  testWidgets('Playing tabs, HUD, sheets, and dialogs stay clean on 360dp phone',
      (WidgetTester tester) async {
    await setPhoneViewport(tester);

    final controller = GameController(locationService: _FakeLocationService());
    await controller.initialize();
    await controller.setGameSize(GameSize.medium);
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      15000,
    );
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
    expect(tester.takeException(), isNull);
    expectSingleLineText(tester, find.text('Thermometer Question'));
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
    expectSingleLineText(tester, find.textContaining('Active Questions'));

    // Curses tab (with active curse + Clear button)
    await tester.tap(find.text('Curses'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expectSingleLineText(tester, find.text('Add Curse'));
    expectSingleLineText(tester, find.text('Clear'));

    // Settings tab (Hider shows Round Over card too)
    await controller.setRole(PlayerRole.hider, forceDebug: true);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expectSingleLineText(tester, find.text('Map Visuals & Previews'));

    // Open Lobby sheet, Debug Menu sheet, Stations sheet, and Question popups
    await controller.updateLobbyConfig(enabled: true, isHost: true);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.byTooltip('Sync Lobby'),
      ),
      findsOneWidget,
    );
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
    expect(find.byTooltip('Generate New Room Code'), findsOneWidget);
    expect(find.text('Debug Mode'), findsOneWidget);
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
}
