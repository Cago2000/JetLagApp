import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jetlag_app/geometry/map_geometry_engine.dart';
import 'package:jetlag_app/main.dart';
import 'package:jetlag_app/models/cached_region_models.dart';
import 'package:jetlag_app/models/game_models.dart';
import 'package:jetlag_app/models/geo_models.dart';
import 'package:jetlag_app/models/lobby_models.dart';
import 'package:jetlag_app/models/question_models.dart';
import 'package:jetlag_app/models/station_models.dart';
import 'package:jetlag_app/services/api_cache.dart';
import 'package:jetlag_app/services/elevation_service.dart';
import 'package:jetlag_app/services/game_storage_service.dart';
import 'package:jetlag_app/services/landmark_search_service.dart';
import 'package:jetlag_app/services/lobby_sync_models.dart';
import 'package:jetlag_app/services/lobby_sync_service.dart';
import 'package:jetlag_app/services/local_notification_service.dart';
import 'package:jetlag_app/services/location_service.dart';
import 'package:jetlag_app/services/region_search_service.dart';
import 'package:jetlag_app/state/game_controller.dart';
import 'package:jetlag_app/widgets/cached_data_screen.dart';
import 'package:jetlag_app/widgets/game_podium_screen.dart';
import 'package:jetlag_app/widgets/hiding_zone_select_screen.dart';
import 'package:jetlag_app/widgets/question_history_tab.dart';
import 'package:jetlag_app/widgets/question_pin_info_popup.dart';
import 'package:jetlag_app/widgets/question_sheets/question_sheet_common.dart';
import 'package:jetlag_app/widgets/round_time_bonus_screen.dart';
import 'package:jetlag_app/widgets/start_flow_screen.dart';
import 'package:jetlag_app/widgets/station_sheet.dart';
import 'package:jetlag_app/widgets/ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoGpsLocationService extends LocationService {
  @override
  Future<bool> hasLocationPermission() async => false;

  @override
  Future<LocationResult> getCurrentLocation() async =>
      const LocationResult.failure('No GPS');

  @override
  Future<LocationResult> getBackgroundLocation() async =>
      const LocationResult.failure('No GPS');
}

class _FixedLocationService extends LocationService {
  _FixedLocationService(this.point);

  final GeoPoint point;

  @override
  Future<bool> hasLocationPermission() async => true;

  @override
  Future<LocationResult> getCurrentLocation() async =>
      LocationResult.success(point);

  @override
  Future<LocationResult> getBackgroundLocation() async =>
      LocationResult.success(point);
}

void main() {
  group('Correctness & Reliability regressions', () {
    test(
        'background/headless answerQuestionEarly never publishes false dummy answer when Hider GPS is missing',
        () async {
      SharedPreferences.setMockInitialValues({});
      final controller = GameController(
        locationService: _NoGpsLocationService(),
        isHeadlessBackground: true,
      );
      await controller.initialize(restorePendingNotifications: false);
      await controller.setPresetCircleGameArea(
        const GeoPoint(51.4556, 7.0116),
        5000,
      );
      await controller.setRole(PlayerRole.hider, forceDebug: true);

      // Add a Radar question awaiting Hider GPS with dummy isHit: false
      await controller.addRadarQuestion(
        center: const GeoPoint(51.4556, 7.0116),
        radiusMeters: 1600,
        isHit: false,
        answerAvailableAtEpochMs:
            DateTime.now().add(const Duration(minutes: 5)).millisecondsSinceEpoch,
        isAwaitingHiderGps: true,
      );
      final q = controller.activeGame.questions.single;
      expect(q.isAwaitingHiderGps, isTrue);

      final answered = await controller.answerQuestionEarly(q.id);
      expect(answered, isFalse);
      final after = controller.activeGame.questions.single;
      expect(after.isAwaitingHiderGps, isTrue);
      expect(after.isAnswerRevealed, isFalse);

      controller.dispose();
    });

    test(
        'revealPendingQuestionAnswersNow(fromAutoTick: true) only reveals elapsed questions and keeps concurrent Photo countdown running',
        () async {
      SharedPreferences.setMockInitialValues({});
      final controller = GameController(
        locationService: _FixedLocationService(const GeoPoint(51.4556, 7.0116)),
      );
      await controller.initialize();
      await controller.setPresetCircleGameArea(
        const GeoPoint(51.4556, 7.0116),
        5000,
      );
      await controller.setGroupGpsManual(
        team: PlayerRole.hider,
        location: const GeoPoint(51.4556, 7.0116),
        sender: 'Hider',
        publishIfLive: false,
      );

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      // Elapsed Radar question
      await controller.addRadarQuestion(
        center: const GeoPoint(51.4556, 7.0116),
        radiusMeters: 1600,
        isHit: true,
        answerAvailableAtEpochMs: nowMs - 2000,
      );
      // Concurrent 10-min Photo question with 9 minutes still remaining
      final photoFutureMs = nowMs + 9 * 60 * 1000;
      await controller.addPhotoQuestion(
        category: PhotoCategory.aTree,
        answerAvailableAtEpochMs: photoFutureMs,
      );

      await controller.revealPendingQuestionAnswersNow(
        publishToLobby: false,
        fromAutoTick: true,
      );

      final radarAfter = controller.activeGame.questions.first as RadarQuestion;
      final photoAfter = controller.activeGame.questions.last as PhotoQuestion;
      expect(radarAfter.isAnswerRevealed, isTrue);
      expect(photoAfter.isWaitingForAnswer, isTrue);
      expect(photoAfter.answerWaitRemainingSeconds, greaterThan(400));
      expect(controller.activeGame.questionTimer.isRunning, isTrue);
      expect(controller.activeGame.questionTimer.totalSeconds, greaterThanOrEqualTo(600));

      controller.dispose();
    });

    test(
        'Station Name Length overlapping hiding zones keep overlap valid on DIFFERENT and AutoAnswerEngine respects hidingStation override',
        () {
      const center = GeoPoint(51.4556, 7.0116);
      final squareArea = GeoMath.circleRing(center, 5000, segments: 16);
      // Two stations 700 m apart with 500 m hiding zones -> 300 m overlap!
      final stationA = GeoMath.destinationPoint(center, 350, 0); // len 8 ("Oerlikon")
      final stationB = GeoMath.destinationPoint(center, 350, 3.14159265); // len 9 ("Zurich HB")
      final inOverlapNearA = GeoMath.destinationPoint(stationA, 250, 3.14159265);
      // 250m from A, 450m from B -> inside BOTH 500m hiding zones!
      final exclusiveA = GeoMath.destinationPoint(stationA, 350, 0);
      // 350m north of A, 1050m from B -> ONLY inside A's hiding zone!

      // 1. AutoAnswerEngine with hidingStation = stationB evaluates stationB (len 9),
      // NOT nearest stationA (len 8), even while standing closer to A inside overlap!
      final eval = AutoAnswerEngine.evaluateMatchingStationNameLength(
        seekerPosition: stationA,
        hiderPosition: inOverlapNearA,
        stationLocations: [stationA, stationB],
        stationNames: const ['Oerlikon', 'Zurich HB'],
        hiderStationLocationOverride: stationB,
      );
      expect(eval, isNotNull);
      expect(eval!.isSame, isFalse);
      expect(eval.hiderStationName, 'Zurich HB');

      // 2. MapGeometryEngine DIFFERENT keeps overlap valid and eliminates only A-exclusive area
      final diffQ = MatchingQuestion(
        id: 'overlap_diff',
        createdAt: DateTime(2026),
        isActive: true,
        seekerPosition: stationA,
        landmarks: [stationA, stationB],
        landmarkNames: const ['Oerlikon', 'Zurich HB'],
        category: MeasuringCategory.railStation,
        isStationNameLength: true,
        isSame: false,
      );
      final res = MapGeometryEngine.analyze(
        gameAreaOuter: squareArea,
        questions: [diffQ],
        hidingZoneRadiusMeters: 500,
      );
      expect(MapGeometryEngine.isPointInValidRegion(inOverlapNearA, res), isTrue);
      expect(MapGeometryEngine.isPointInValidRegion(stationB, res), isTrue);
      expect(MapGeometryEngine.isPointInValidRegion(exclusiveA, res), isFalse);
    });

    test(
        'GameStorageService loadAll and loadCachedRegions skip single corrupt entry without wiping valid items',
        () async {
      final goodGame = JetLagGame.createDefault(
        id: 'good-1',
        name: 'Surviving Game',
        size: GameSize.medium,
      );
      final goodRegion = CachedRegionData(
        id: 'reg-1',
        name: 'Essen',
        placeType: 'city',
        points: const [
          GeoPoint(51.44, 7.00),
          GeoPoint(51.44, 7.04),
          GeoPoint(51.48, 7.02),
        ],
        updatedAt: DateTime(2026, 5, 1),
      );

      SharedPreferences.setMockInitialValues({
        'jetlag_saved_games_v1': jsonEncode([
          goodGame.toJson(),
          {'id': 12345, 'questions': 'CORRUPTED_NOT_A_LIST'},
        ]),
        'jetlag_active_game_id_v1': 'good-1',
        'jetlag_cached_regions_v1': jsonEncode([
          goodRegion.toJson(),
          {'id': 'bad', 'points': 'NOT_A_LIST'},
        ]),
      });

      final storage = GameStorageService();
      final loaded = await storage.loadAll();
      expect(loaded.games.length, 1);
      expect(loaded.games.single.name, 'Surviving Game');
      expect(loaded.activeGameId, 'good-1');

      final regions = await storage.loadCachedRegions();
      expect(regions.length, 1);
      expect(regions.single.name, 'Essen');
    });

    test(
        'clearAllCachedData stays empty after subsequent geometry recompute (no resurrection)',
        () async {
      SharedPreferences.setMockInitialValues({});
      final controller = GameController(
        locationService: _FixedLocationService(const GeoPoint(51.4556, 7.0116)),
      );
      await controller.initialize();
      await controller.setPresetCircleGameArea(
        const GeoPoint(51.4556, 7.0116),
        5000,
      );
      await controller.addRadarQuestion(
        center: const GeoPoint(51.4556, 7.0116),
        radiusMeters: 1600,
        isHit: true,
      );
      await controller.clearAllCachedData();
      expect(controller.cachedRegions, isEmpty);

      // Recompute triggered by another question must NOT resurrect cachedRegions
      await controller.addRadarQuestion(
        center: const GeoPoint(51.46, 7.02),
        radiusMeters: 800,
        isHit: false,
      );
      expect(controller.cachedRegions, isEmpty);
      controller.dispose();
    });

    test(
        'LobbyControlEvent serializes runElapsedSeconds on round_ending and Overpass remark timeout falls through to backup mirror',
        () async {
      final ev = LobbyControlEvent(
        action: 'round_ending',
        phase: GamePhase.endingRound,
        roundNumber: 2,
        ts: 1700000000000,
        eventId: 'ev-re-1',
        runElapsedSeconds: 742,
      );
      final parsed = LobbyControlEvent.fromJson(ev.toJson(), fallbackTs: 0);
      expect(parsed, isNotNull);
      expect(parsed!.runElapsedSeconds, 742);

      // Overpass water mirror #1 returns HTTP 200 with timeout remark; mirror #2 returns river inside region
      var calls = 0;
      final regionPoly = [
        const GeoPoint(51.44, 7.00),
        const GeoPoint(51.44, 7.06),
        const GeoPoint(51.48, 7.06),
        const GeoPoint(51.48, 7.00),
      ];
      final service = LandmarkSearchService(
        client: MockClient((req) async {
          calls++;
          if (calls == 1) {
            return http.Response(
              jsonEncode({
                'elements': [],
                'remark': 'runtime error: Query timed out in "query" at line 1.',
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'elements': [
                {
                  'type': 'way',
                  'id': 10,
                  'tags': {'waterway': 'river', 'name': 'Ruhr'},
                  'geometry': [
                    {'lat': 51.45, 'lon': 7.01},
                    {'lat': 51.45, 'lon': 7.05},
                  ],
                },
                {
                  // Far outside region polygon -> must be filtered out
                  'type': 'way',
                  'id': 11,
                  'tags': {'waterway': 'river', 'name': 'Far River'},
                  'geometry': [
                    {'lat': 52.10, 'lon': 8.10},
                    {'lat': 52.15, 'lon': 8.20},
                  ],
                },
              ],
            }),
            200,
          );
        }),
      );
      final waterRes = await service.fetchWaterFeatures(
        regionPolygons: [regionPoly],
      );
      expect(calls, 2);
      expect(waterRes.isSuccess, isTrue);
      expect(waterRes.features.map((f) => f.name).toList(), ['Ruhr']);

      // RegionSearchService reports explicit errorMessage when Overpass fails
      final regService = RegionSearchService(
        client: MockClient((req) async => http.Response('Down', 503)),
      );
      final distRes = await regService.fetchDistrictsAndCitiesInRegions([
        regionPoly,
      ]);
      expect(distRes.errorMessage, isNotNull);
    });

    test('MapGeometryEngine.clipRingToRegion caches repeated calls and returns identical clipped result',
        () {
      final gameArea = [
        const GeoPoint(51.44, 7.00),
        const GeoPoint(51.44, 7.06),
        const GeoPoint(51.48, 7.06),
        const GeoPoint(51.48, 7.00),
      ];
      final district = [
        const GeoPoint(51.45, 7.01),
        const GeoPoint(51.45, 7.08), // extends outside gameArea
        const GeoPoint(51.47, 7.08),
        const GeoPoint(51.47, 7.01),
      ];
      final first = MapGeometryEngine.clipRingToRegion(
        ring: district,
        fallbackRegionPolygons: [gameArea],
      );
      final second = MapGeometryEngine.clipRingToRegion(
        ring: district,
        fallbackRegionPolygons: [gameArea],
      );
      expect(first, isNotEmpty);
      expect(identical(first, second), isTrue);
    });
  });

  group('UX & Theme Polish regressions', () {
    testWidgets(
        'JetLag theme error color has bright contrast and Dark RoundTimeBonusScreen renders dark card with Reset chip',
        (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = GameController(
        locationService: _FixedLocationService(const GeoPoint(51.4556, 7.0116)),
      );
      await controller.initialize();
      await controller.setThemeMode(AppThemeMode.dark);

      Color? jetLagErrorColor;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Builder(
            builder: (ctx) {
              jetLagErrorColor = jetLagDarkBlueTheme(ctx).colorScheme.error;
              return RoundTimeBonusScreen(
                controller: controller,
                baseElapsedSeconds: 600,
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // JetLag error color must be high-contrast light coral (#FF8A80)
      expect(jetLagErrorColor, const Color(0xFFFF8A80));

      // Tap +10 bonus -> Reset chip appears and clears bonus
      expect(find.byKey(const Key('round_bonus_reset_chip')), findsNothing);
      await tester.tap(find.text('+10'));
      await tester.pump();
      expect(find.text('00:20:00'), findsOneWidget);
      expect(find.byKey(const Key('round_bonus_reset_chip')), findsOneWidget);

      await tester.tap(find.byKey(const Key('round_bonus_reset_chip')));
      await tester.pump();
      expect(find.text('00:10:00'), findsOneWidget);
      expect(find.byKey(const Key('round_bonus_reset_chip')), findsNothing);

      controller.dispose();
    });

    testWidgets(
        'Questions tab supports filter chips, bulk Show/Hide all toggle, Undo SnackBar, and Pin Info visibility switch',
        (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = GameController(
        locationService: _FixedLocationService(const GeoPoint(51.4556, 7.0116)),
      );
      await controller.initialize();
      await controller.setPresetCircleGameArea(
        const GeoPoint(51.4556, 7.0116),
        5000,
      );
      await controller.addRadarQuestion(
        center: const GeoPoint(51.4556, 7.0116),
        radiusMeters: 800,
        isHit: true,
      );
      await controller.addRadarQuestion(
        center: const GeoPoint(51.4600, 7.0200),
        radiusMeters: 1600,
        isHit: false,
      );
      await controller.addThermometerQuestion(
        start: const GeoPoint(51.45, 7.01),
        end: const GeoPoint(51.46, 7.02),
        isHotter: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: QuestionHistoryTab(controller: controller),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Filter chips appear for >= 3 questions
      expect(find.byKey(const Key('question_filter_all')), findsOneWidget);
      expect(find.byKey(const Key('question_filter_radar')), findsOneWidget);
      expect(
        find.byKey(const Key('question_filter_thermometer')),
        findsOneWidget,
      );

      // Filter to Thermometer only
      await tester.tap(find.byKey(const Key('question_filter_thermometer')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Thermometer'), findsOneWidget);
      expect(find.textContaining('Radar (800 m)'), findsNothing);

      // Back to All and test bulk Hide All / Show All
      await tester.tap(find.byKey(const Key('question_filter_all')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('questions_toggle_all_visibility_btn')),
      );
      await tester.pumpAndSettle();
      expect(
        controller.activeGame.questions.every((q) => !q.isActive),
        isTrue,
      );

      await tester.tap(
        find.byKey(const Key('questions_toggle_all_visibility_btn')),
      );
      await tester.pumpAndSettle();
      expect(
        controller.activeGame.questions.every((q) => q.isActive),
        isTrue,
      );

      // Pin info sheet switch toggles individual question active state
      final firstQ = controller.activeGame.questions.first;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showQuestionPinInfoPopup(
                  ctx,
                  controller,
                  question: firstQ,
                  questionNumber: 1,
                ),
                child: const Text('Open Pin'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Pin'));
      await tester.pumpAndSettle();
      final sw = find.byKey(Key('pin_info_visibility_switch_${firstQ.id}'));
      expect(sw, findsOneWidget);
      await tester.tap(sw);
      await tester.pumpAndSettle();
      expect(controller.activeGame.questions.first.isActive, isFalse);

      controller.dispose();
    });

    testWidgets(
        'Station sheet shows Distance from you + Inside zone, Hiding Zone shows Nearest chip & searchable picker, and Lobby/Podium/CachedData improvements render cleanly',
        (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      const myPos = GeoPoint(51.4556, 7.0116);
      final silentMock = MockClient((_) async => http.Response('{}', 200));
      final controller = GameController(
        locationService: _FixedLocationService(myPos),
        elevationService: ElevationService(client: silentMock),
        regionSearchService: RegionSearchService(client: silentMock),
      );
      await controller.initialize();
      await controller.setPresetCircleGameArea(myPos, 5000);
      await controller.setStationSourceMode(StationSourceMode.custom);
      await controller.importCustomStationsFromText(
        'Essen Hbf, 51.4560, 7.0120\n'
        'Essen Süd, 51.4450, 7.0200\n'
        'Essen West, 51.4520, 6.9900',
      );
      await controller.fetchCurrentLocation();

      // 1. Station detail sheet displays Distance from you + Inside zone
      final nearest = controller.activeStations.first;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showStationDetailSheet(
                  ctx,
                  controller,
                  nearest,
                ),
                child: const Text('Open Station'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Station'));
      await tester.pumpAndSettle();
      expect(find.text('Distance from you'), findsOneWidget);
      expect(find.textContaining('Inside zone'), findsOneWidget);

      // 2. Hiding Zone select screen has Nearest chip and searchable picker
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('hiding_zone_app'),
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
                const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('hiding_zone_nearest_chip')), findsOneWidget);
      await tester.tap(find.text('Pick a train station'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('option_picker_search_field')),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const Key('option_picker_search_field')),
        'West',
      );
      await tester.pumpAndSettle();
      expect(find.text('Essen West'), findsOneWidget);
      expect(find.text('Essen Süd'), findsNothing);

      // 3. StartFlowScreen Join Lobby has Paste button & Lobby Room shows Hider Team hint
      await tester.pumpWidget(
        MaterialApp(
          home: StartFlowScreen(
            controller: controller,
            initialStep: StartFlowStep.lobbyJoin,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('join_paste_code_btn')), findsOneWidget);

      // 4. Podium screen shows Share button alongside Main Menu
      final podiumStore = GameStorageService();
      final finishedGame = JetLagGame.createDefault(
        id: 'podium-1',
        name: 'Podium Run',
        size: GameSize.medium,
      ).copyWith(
        phase: GamePhase.gameOver,
        roundHistory: const [
          RoundRecord(
            roundNumber: 1,
            hiderTeamNames: ['Alice'],
            durationSeconds: 600,
          ),
        ],
      );
      await podiumStore.saveAll([finishedGame], 'podium-1');
      final podiumCtrl = GameController(
        storage: podiumStore,
        locationService: _FixedLocationService(myPos),
      );
      await podiumCtrl.initialize();
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('podium_app'),
          home: GamePodiumScreen(
            controller: podiumCtrl,
            onReturnToMainMenu: () async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('podium_share_results_btn')), findsOneWidget);
      expect(find.text('Main Menu'), findsOneWidget);
      podiumCtrl.dispose();

      // 5. CachedDataScreen shows Copy code & Open switcher for secondary active lobby
      final store = GameStorageService();
      final g1 = JetLagGame.createDefault(
        id: 'act-1',
        name: 'Current Lobby',
        size: GameSize.medium,
      ).copyWith(
        phase: GamePhase.playing,
        updatedAt: DateTime(2026, 6, 2),
        lobby: const GameLobbyState(
          enabled: true,
          liveSyncEnabled: true,
          roomCode: 'CUR1',
        ),
      );
      final g2 = JetLagGame.createDefault(
        id: 'act-2',
        name: 'Other Lobby',
        size: GameSize.medium,
      ).copyWith(
        phase: GamePhase.playing,
        updatedAt: DateTime(2026, 6, 1),
        lobby: const GameLobbyState(
          enabled: true,
          liveSyncEnabled: true,
          roomCode: 'OTH2',
        ),
      );
      await store.saveAll([g1, g2], 'act-1');
      final multiCtrl = GameController(
        storage: store,
        locationService: _FixedLocationService(myPos),
      );
      await multiCtrl.initialize();
      await tester.pumpWidget(
        MaterialApp(
          home: CachedDataScreen(controller: multiCtrl),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('copy_lobby_code_CUR1')), findsOneWidget);
      expect(find.byKey(const Key('open_lobby_OTH2')), findsOneWidget);

      controller.dispose();
      multiCtrl.dispose();
    });

    test(
        'Compacted undoQuestionHistory persists without duplicated border polygons and hydrates on undo after reload',
        () async {
      SharedPreferences.setMockInitialValues({});
      final store = GameStorageService();
      final controller = GameController(
        storage: store,
        locationService: _FixedLocationService(const GeoPoint(51.4556, 7.0116)),
      );
      await controller.initialize();
      await controller.setPresetCircleGameArea(
        const GeoPoint(51.4556, 7.0116),
        3000,
      );
      await controller.addMeasuringQuestion(
        seekerPosition: const GeoPoint(51.4556, 7.0116),
        landmarks: const [],
        borderPolygons: controller.activeGame.effectiveRegionPolygons,
        category: MeasuringCategory.border,
        isCloser: true,
      );
      final qId = controller.activeGame.questions.first.id;
      await controller.removeQuestion(qId);
      expect(controller.activeGame.questions, isEmpty);

      // Verify raw persisted JSON compacted borderPolygons in undoQuestionHistory
      final loaded = await store.loadAll();
      final savedGame = loaded.games.first;
      expect(savedGame.undoQuestionHistory, isNotEmpty);
      final savedUndoQ = savedGame.undoQuestionHistory.last.first as MeasuringQuestion;
      expect(savedUndoQ.borderPolygons, isEmpty);

      // Reload fresh controller and undo -> borderPolygons re-hydrate cleanly!
      final reloaded = GameController(
        storage: store,
        locationService: _FixedLocationService(const GeoPoint(51.4556, 7.0116)),
      );
      await reloaded.initialize();
      await reloaded.undoLastQuestion();
      expect(reloaded.activeGame.questions, hasLength(1));
      final restored = reloaded.activeGame.questions.first as MeasuringQuestion;
      expect(restored.borderPolygons, isNotEmpty);

      controller.dispose();
      reloaded.dispose();
    });

    test(
        'resolveLocationInfo runs reverseGeocode and fetchSingleElevation concurrently and headless analysis computes lazily',
        () async {
      SharedPreferences.setMockInitialValues({});
      final geoStarted = Completer<void>();
      final elevStarted = Completer<void>();
      final releaseBoth = Completer<void>();

      final geoClient = MockClient((req) async {
        if (!geoStarted.isCompleted) geoStarted.complete();
        await releaseBoth.future;
        return http.Response(
          jsonEncode({
            'address': {
              'city': 'Essen',
              'suburb': 'Altendorf',
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final elevClient = MockClient((req) async {
        if (!elevStarted.isCompleted) elevStarted.complete();
        await releaseBoth.future;
        if (req.url.host.contains('open-meteo')) {
          return http.Response(
            jsonEncode({'elevation': [116.0]}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('', 500);
      });

      final controller = GameController(
        isHeadlessBackground: true,
        locationService: _FixedLocationService(const GeoPoint(51.4556, 7.0116)),
        regionSearchService: RegionSearchService(client: geoClient),
        elevationService: ElevationService(client: elevClient),
      );
      await controller.initialize();
      await controller.setPresetCircleGameArea(
        const GeoPoint(51.4556, 7.0116),
        3000,
      );

      // Headless analysis computes lazily on first read
      expect(controller.analysis.totalAreaSqKm, greaterThan(0));

      final base = controller.localLocationInfo(const GeoPoint(51.4556, 7.0116));
      final resolvedFuture = controller.resolveLocationInfo(base);

      // Both requests must be started BEFORE either one completes (proves concurrency!)
      await Future.wait([geoStarted.future, elevStarted.future]).timeout(
        const Duration(seconds: 2),
      );
      releaseBoth.complete();

      final resolved = await resolvedFuture;
      expect(resolved.city, 'Essen');
      expect(resolved.district, 'Altendorf');
      expect(resolved.elevationMeters, closeTo(116.0, 0.1));

      controller.dispose();
    });

    test(
        'onAppPaused/onAppResumed and handleNotificationAction dismiss veto, cleared curse, and endgame alerts cleanly',
        () async {
      SharedPreferences.setMockInitialValues({});
      final controller = GameController(
        locationService: _FixedLocationService(const GeoPoint(51.4556, 7.0116)),
        notificationService: LocalNotificationService(
          requestPermissionOnInit: false,
        ),
      );
      await controller.initialize();

      // Pause/resume lifecycle runs cleanly without throwing
      controller.onAppPaused();
      controller.onAppResumed();

      // Dismiss notification actions
      expect(
        await controller.handleNotificationAction(
          payload: 'vetoed:q-123',
          actionId: LocalNotificationService.dismissVetoActionId,
        ),
        isTrue,
      );
      expect(
        await controller.handleNotificationAction(
          payload: 'cleared:c-456',
          actionId: LocalNotificationService.dismissVetoActionId,
        ),
        isTrue,
      );
      expect(
        await controller.handleNotificationAction(
          payload: 'endgame:start|evt-789|Essen Hbf',
          actionId: LocalNotificationService.dismissVetoActionId,
        ),
        isTrue,
      );
      expect(
        await controller.handleNotificationAction(
          payload: null,
          actionId: LocalNotificationService.dismissVetoActionId,
        ),
        isFalse,
      );

      controller.dispose();
    });

    testWidgets(
        'QuestionOptionPickerField disables non-selectable items and displays disabled subtitle',
        (WidgetTester tester) async {
      String selected = 'Alpha';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (ctx, setState) => QuestionOptionPickerField<String>(
                labelText: 'Category',
                sheetTitle: 'Select Category',
                sheetIcon: Icons.hub,
                value: selected,
                items: const ['Alpha', 'Beta', 'Gamma'],
                displayLabel: selected,
                itemLabelBuilder: (s) => s,
                itemEnabledBuilder: (s) => s != 'Beta',
                itemSubtitleBuilder: (s) => s == 'Beta' ? 'None in range' : null,
                onSelected: (v) => setState(() => selected = v),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Alpha'));
      await tester.pumpAndSettle();
      expect(find.text('None in range'), findsOneWidget);

      // Tapping disabled item does not close sheet or change selection
      await tester.tap(find.text('Beta'));
      await tester.pumpAndSettle();
      expect(selected, 'Alpha');
      expect(find.text('Select Category'), findsOneWidget);

      // Tapping enabled item selects it and closes sheet
      await tester.tap(find.text('Gamma'));
      await tester.pumpAndSettle();
      expect(selected, 'Gamma');
      expect(find.text('Select Category'), findsNothing);
    });

    testWidgets(
        'Seekers stay on Map during selectingZone with preview access and lock banners instead of blocker UI',
        (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      const pos = GeoPoint(51.4556, 7.0116);
      final silentMock = MockClient((_) async => http.Response('{}', 200));
      final store = GameStorageService();
      final game = JetLagGame.createDefault(
        id: 'sel-zone-1',
        name: 'Zone Wait Test',
        size: GameSize.small,
      ).copyWith(
        phase: GamePhase.selectingZone,
        role: PlayerRole.seeker,
        isSetupComplete: true,
        customStations: const [
          TrainStation(
            id: 'st-1',
            name: 'Essen Hbf',
            location: pos,
            source: StationSource.custom,
          ),
        ],
        stationSourceMode: StationSourceMode.custom,
        lobby: const GameLobbyState(
          enabled: true,
          liveSyncEnabled: false,
          roomCode: 'ZONE1',
          playerName: 'SeekerSam',
          localPlayerId: 'p1',
          players: [
            LobbyPlayer(
              id: 'p1',
              name: 'SeekerSam',
              role: PlayerRole.seeker,
              isHost: true,
            ),
          ],
        ),
      );
      await store.saveAll([game], 'sel-zone-1');
      final controller = GameController(
        storage: store,
        locationService: _FixedLocationService(pos),
        elevationService: ElevationService(client: silentMock),
        regionSearchService: RegionSearchService(client: silentMock),
      );
      await controller.initialize();
      await controller.setPresetCircleGameArea(pos, 4000);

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
              const SizedBox.expand(key: Key('mock_selecting_zone_map')),
        ),
      );
      await tester.pumpAndSettle();

      // Seeker stays on the Map instead of the "Waiting for Hiding Zone" blocker UI
      expect(find.byKey(const Key('mock_selecting_zone_map')), findsOneWidget);
      expect(find.text('Waiting for Hiding Zone'), findsNothing);
      expect(find.byKey(const Key('selecting_zone_banner')), findsOneWidget);
      expect(find.text('Hider is selecting Hiding Zone…'), findsOneWidget);
      expect(
        find.byKey(const Key('selecting_zone_question_notch')),
        findsOneWidget,
      );
      expect(
        find.text('Selecting Hiding Zone — cannot send questions'),
        findsOneWidget,
      );
      expect(controller.isQuestionSendingLocked, isTrue);

      // Seeker can still open a question sheet to preview, while sending stays blocked
      await tester.tap(find.text('Radar'));
      await tester.pumpAndSettle();
      expect(find.text('Radar Question'), findsOneWidget);
      expect(
        find.text('Hider is selecting Hiding Zone — cannot send questions yet'),
        findsOneWidget,
      );
      final sendBtn = tester.widget<FilledButton>(
        find.ancestor(
          of: find.text('Send Question'),
          matching: find.byType(FilledButton),
        ),
      );
      expect(sendBtn.onPressed, isNull);
      Navigator.of(tester.element(find.text('Radar Question'))).pop();
      await tester.pumpAndSettle();

      // Hider still gets HidingZoneSelectScreen during selectingZone
      await controller.setRole(PlayerRole.hider, forceDebug: true);
      await tester.pumpAndSettle();
      expect(find.byType(HidingZoneSelectScreen), findsOneWidget);

      // Confirming Hiding Zone unlocks normal playing Map for Seekers cleanly
      await controller.confirmHidingZoneAndStartPlaying(station: pos);
      await controller.setRole(PlayerRole.seeker, forceDebug: true);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('mock_selecting_zone_map')), findsOneWidget);
      expect(find.byKey(const Key('selecting_zone_banner')), findsNothing);
      expect(
        find.byKey(const Key('selecting_zone_question_notch')),
        findsNothing,
      );
      expect(controller.isQuestionSendingLocked, isFalse);

      controller.dispose();
    });

    testWidgets(
        'CachedDataScreen nests cities under Country -> State -> City even for a single city, merges additional cities into matching country/state, and backfills legacy caches',
        (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final reverseClient = MockClient((req) async {
        if (req.url.host.contains('nominatim') &&
            req.url.path.contains('/reverse')) {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'display_name': 'Bochum, North Rhine-Westphalia, Germany',
                'address': {
                  'city': 'Bochum',
                  'state': 'North Rhine-Westphalia',
                  'country': 'Germany',
                },
              }),
            ),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('{}', 200);
      });

      final controller = GameController(
        locationService: _FixedLocationService(const GeoPoint(51.45, 7.01)),
        regionSearchService: RegionSearchService(client: reverseClient),
        apiCache: ApiCache(),
      );
      await controller.initialize();

      // 1. Load ONLY Essen -> must still appear nested under Germany / North Rhine-Westphalia / Essen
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

      await tester.pumpWidget(
        MaterialApp(home: CachedDataScreen(controller: controller)),
      );
      await tester.pumpAndSettle();

      final germanyCard = find.byKey(const Key('cached_country_card_germany'));
      final nrwCard = find.byKey(
        const Key('cached_state_card_germany_north rhine-westphalia'),
      );
      expect(germanyCard, findsOneWidget);
      expect(nrwCard, findsOneWidget);
      expect(find.text('Germany'), findsOneWidget);
      expect(find.text('1 state • 1 city'), findsOneWidget);
      expect(find.text('North Rhine-Westphalia'), findsOneWidget);
      expect(find.text('1 city'), findsOneWidget);
      expect(
        find.descendant(of: nrwCard, matching: find.text('Essen')),
        findsOneWidget,
      );

      // 2. Load Duisburg in the same country & state -> merges under the SAME Germany / NRW node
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
      await tester.pumpAndSettle();

      expect(germanyCard, findsOneWidget);
      expect(nrwCard, findsOneWidget);
      expect(find.text('1 state • 2 cities'), findsOneWidget);
      expect(find.text('2 cities'), findsOneWidget);
      expect(
        find.descendant(of: nrwCard, matching: find.text('Essen')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: nrwCard, matching: find.text('Duisburg')),
        findsOneWidget,
      );

      // 3. Load Munich (Germany / Bavaria) -> shares Germany card with a 2nd state folder
      await controller.applyRegionPlace(
        const RegionPlace(
          id: 'rel_munich',
          name: 'Munich',
          displayName: 'Munich, Bavaria, Germany',
          placeType: 'city',
          country: 'Germany',
          state: 'Bavaria',
          center: GeoPoint(48.135, 11.582),
          boundaryPolygon: [
            GeoPoint(48.08, 11.45),
            GeoPoint(48.08, 11.68),
            GeoPoint(48.20, 11.68),
            GeoPoint(48.20, 11.45),
          ],
          hasExactPolygon: true,
        ),
        replaceExisting: true,
      );
      await controller.setStationsAndDistrictsForTest(
        stations: const [
          TrainStation(
            id: 's_munich',
            name: 'München Hbf',
            location: GeoPoint(48.14, 11.558),
            source: StationSource.api,
          ),
        ],
      );
      await tester.pumpAndSettle();

      expect(germanyCard, findsOneWidget);
      expect(find.text('2 states • 3 cities'), findsOneWidget);
      expect(find.text('Bavaria'), findsOneWidget);
      expect(find.text('North Rhine-Westphalia'), findsOneWidget);

      // 4. Load Zurich (Switzerland / Zurich) -> adds separate Switzerland country folder
      await controller.applyRegionPlace(
        const RegionPlace(
          id: 'rel_zurich',
          name: 'Zurich',
          displayName: 'Zurich, Switzerland',
          placeType: 'city',
          country: 'Switzerland',
          state: 'Zurich',
          center: GeoPoint(47.376, 8.541),
          boundaryPolygon: [
            GeoPoint(47.34, 8.48),
            GeoPoint(47.34, 8.58),
            GeoPoint(47.41, 8.58),
            GeoPoint(47.41, 8.48),
          ],
          hasExactPolygon: true,
        ),
        replaceExisting: true,
      );
      await controller.setStationsAndDistrictsForTest(
        stations: const [
          TrainStation(
            id: 's_zh',
            name: 'Zürich HB',
            location: GeoPoint(47.377, 8.54),
            source: StationSource.api,
          ),
        ],
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('cached_country_card_germany')), findsOneWidget);
      expect(
        find.byKey(const Key('cached_country_card_switzerland')),
        findsOneWidget,
      );

      // 5. Legacy cached city without country/state gets backfilled into Germany / NRW
      await controller.applyRegionPlace(
        const RegionPlace(
          id: 'rel_bochum_legacy',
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
            id: 's_bochum',
            name: 'Bochum Hbf',
            location: GeoPoint(51.478, 7.22),
            source: StationSource.api,
          ),
        ],
      );
      await controller.backfillCachedRegionLocations();
      final backfilled = controller.cachedRegions
          .firstWhere((c) => c.id == 'rel_bochum_legacy');
      expect(backfilled.country, 'Germany');
      expect(backfilled.state, 'North Rhine-Westphalia');

      // 6. Deleting NRW removes Essen, Duisburg, and Bochum while keeping Munich & Zurich
      await controller.deleteCachedRegions([
        'rel_essen',
        'rel_duisburg',
        'rel_bochum_legacy',
      ]);
      expect(
        controller.cachedRegions.map((c) => c.name).toSet(),
        {'Munich', 'Zurich'},
      );

      controller.dispose();
    });
  });
}
