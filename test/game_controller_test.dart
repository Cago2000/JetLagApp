import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jetlag_app/geometry/map_geometry_engine.dart';
import 'package:jetlag_app/models/game_models.dart';
import 'package:jetlag_app/models/geo_models.dart';
import 'package:jetlag_app/models/question_models.dart';
import 'package:jetlag_app/models/station_models.dart';
import 'package:jetlag_app/services/game_storage_service.dart';
import 'package:jetlag_app/services/game_transfer_service.dart';
import 'package:jetlag_app/services/lobby_sync_service.dart';
import 'package:jetlag_app/services/location_service.dart';
import 'package:jetlag_app/state/game_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

LobbySyncService _offlineLobbyService() => LobbySyncService(
      client: MockClient((_) async => http.Response('', 200)),
    );

class _FakeLocationService extends LocationService {
  @override
  Future<LocationResult> getCurrentLocation() async =>
      const LocationResult.success(GeoPoint(47.3769, 8.5417));
}

class _CountingLocationService extends LocationService {
  int currentLocationCalls = 0;
  int backgroundLocationCalls = 0;
  int watchStreamCalls = 0;
  bool streamCanceled = false;
  StreamController<GeoPoint>? _controller;

  @override
  Future<bool> hasLocationPermission() async => true;

  @override
  Future<LocationResult> getCurrentLocation() async {
    currentLocationCalls++;
    return const LocationResult.success(GeoPoint(47.3769, 8.5417));
  }

  @override
  Future<LocationResult> getBackgroundLocation() async {
    backgroundLocationCalls++;
    return const LocationResult.success(GeoPoint(47.3769, 8.5417));
  }

  @override
  Future<Stream<GeoPoint>?> watchPositionStream({
    bool enableBackground = true,
    bool requestPermissionIfDenied = false,
  }) async {
    watchStreamCalls++;
    streamCanceled = false;
    _controller?.close();
    _controller = StreamController<GeoPoint>(
      onCancel: () {
        streamCanceled = true;
      },
    );
    return _controller!.stream;
  }

  void dispose() {
    _controller?.close();
  }
}

class _ThrowingStorageService extends GameStorageService {
  @override
  Future<({List<JetLagGame> games, String? activeGameId})> loadAll() async {
    throw StateError('Simulated storage failure');
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('GameController persists game area, questions, and undo/redo history across reload',
      () async {
    final controller = GameController(locationService: _FakeLocationService());
    await controller.initialize();

    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      10000,
    );
    expect(controller.analysis.totalAreaSqKm, greaterThan(250));

    await controller.addRadarQuestion(
      center: const GeoPoint(47.3769, 8.5417),
      radiusMeters: 3000,
      isHit: true,
    );
    await controller.addRadarQuestion(
      center: const GeoPoint(47.3800, 8.5450),
      radiusMeters: 1600,
      isHit: false,
    );
    expect(controller.activeGame.questions.length, 2);

    // Reload from SharedPreferences preserves area & questions
    final reloaded = GameController(locationService: _FakeLocationService());
    await reloaded.initialize();
    expect(reloaded.activeGame.questions.length, 2);
    expect(reloaded.analysis.remainingAreaSqKm, lessThan(28.5));

    await reloaded.undoLastQuestion();
    await reloaded.undoLastQuestion();
    expect(reloaded.activeGame.questions, isEmpty);
    expect(reloaded.canRedoQuestion, isTrue);
    controller.dispose();
    reloaded.dispose();

    // Reopen app -> Redo stack persists and restores both questions
    final reopened = GameController(locationService: _FakeLocationService());
    await reopened.initialize();
    expect(reopened.activeGame.questions, isEmpty);
    expect(reopened.canRedoQuestion, isTrue);
    await reopened.redoLastQuestion();
    expect(reopened.activeGame.questions.length, 1);
    await reopened.redoLastQuestion();
    expect(reopened.activeGame.questions.length, 2);

    // Delete all questions -> reopen app -> Undo stack persists and restores them
    await reopened.removeQuestion(reopened.activeGame.questions.first.id);
    await reopened.removeQuestion(reopened.activeGame.questions.single.id);
    expect(reopened.activeGame.questions, isEmpty);
    reopened.dispose();

    final reopenedAfterDelete =
        GameController(locationService: _FakeLocationService());
    await reopenedAfterDelete.initialize();
    expect(reopenedAfterDelete.activeGame.questions, isEmpty);
    expect(reopenedAfterDelete.canUndoQuestion, isTrue);
    await reopenedAfterDelete.undoLastQuestion();
    await reopenedAfterDelete.undoLastQuestion();
    expect(reopenedAfterDelete.activeGame.questions.length, 2);
    reopenedAfterDelete.dispose();
  });

  test('GameController updates timers and hiding zone when game size changes',
      () async {
    final controller = GameController(locationService: _FakeLocationService());
    await controller.initialize();

    await controller.setGameSize(GameSize.large);
    expect(controller.activeGame.size, GameSize.large);
    expect(controller.activeGame.hidingTimer.totalSeconds, 180 * 60);
    expect(controller.activeGame.effectiveHidingZoneRadiusMeters, 1000);

    // Custom GameSize supports custom hiding minutes & hiding zone radius in meters
    await controller.setGameSize(GameSize.custom);
    await controller.setCustomGameSizeSettings(
      hidingMinutes: 45,
      hidingZoneRadiusMeters: 750,
    );
    expect(controller.activeGame.size, GameSize.custom);
    expect(controller.activeGame.effectiveHidingPeriodMinutes, 45);
    expect(controller.activeGame.effectiveHidingZoneRadiusMeters, 750);
    expect(controller.activeGame.hidingTimer.totalSeconds, 45 * 60);

    final reloadedCustom =
        GameController(locationService: _FakeLocationService());
    await reloadedCustom.initialize();
    expect(reloadedCustom.activeGame.size, GameSize.custom);
    expect(reloadedCustom.activeGame.effectiveHidingPeriodMinutes, 45);
    expect(reloadedCustom.activeGame.effectiveHidingZoneRadiusMeters, 750);
    reloadedCustom.dispose();

    await controller.addCardFromCatalog(CardCatalog.templates.first);
    expect(controller.activeGame.totalBonusMinutes, 2);

    controller.dispose();
  });

  test('GameController Mock GPS simulates location and metric movement',
      () async {
    final controller = GameController(locationService: _FakeLocationService());
    await controller.initialize();

    const start = GeoPoint(47.3769, 8.5417);
    controller.setMockGpsEnabled(true, initialLocation: start);
    expect(controller.useMockGps, isTrue);
    expect(await controller.fetchCurrentLocation(), start);

    controller.moveMockGps(meters: 1000, bearingRadians: 0);
    final moved = await controller.fetchCurrentLocation();
    expect(moved, isNotNull);
    expect(GeoMath.haversineMeters(start, moved!), closeTo(1000, 2.0));

    controller.setMockGpsEnabled(false);
    expect(controller.useMockGps, isFalse);

    controller.dispose();
  });

  test('GameController locks setup once completed until a new game is started',
      () async {
    final controller = GameController(locationService: _FakeLocationService());
    await controller.initialize();
    expect(controller.activeGame.isSetupComplete, isFalse);
    expect(controller.isSetupLocked, isFalse);

    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      15000,
    );
    await controller.setGameSize(GameSize.small);
    await controller.completeSetup();
    expect(controller.activeGame.isSetupComplete, isTrue);
    expect(controller.isSetupLocked, isTrue);

    // Setup mutations and unlocking are ignored once setup is locked
    await controller.setSetupComplete(false);
    expect(controller.activeGame.isSetupComplete, isTrue);
    await controller.setGameSize(GameSize.large);
    expect(controller.activeGame.size, GameSize.small);
    await controller.clearGameArea();
    expect(controller.activeGame.hasGameArea, isTrue);

    final reloaded = GameController(
      locationService: _FakeLocationService(),
      lobbySyncService: _offlineLobbyService(),
    );
    await reloaded.initialize();
    expect(reloaded.activeGame.isSetupComplete, isTrue);
    expect(reloaded.isSetupLocked, isTrue);

    // Starting a new game unlocks setup for the new game
    await reloaded.createGame(name: 'Second Game', size: GameSize.medium);
    expect(reloaded.activeGame.isSetupComplete, isFalse);
    expect(reloaded.isSetupLocked, isFalse);
    expect(reloaded.phase, GamePhase.setup);
    expect(reloaded.roundNumber, 1);

    // Host setup -> Lobby -> Start Game transitions phases cleanly and persists
    await reloaded.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      10000,
    );
    // Cannot finalize Game Setup without at least 1 train station
    final noStationRes = await reloaded.finishHostSetupAndOpenLobby(
      roomCode: 'JET-7777',
      publishSetup: false,
    );
    expect(noStationRes.isSuccess, isFalse);
    expect(reloaded.isSetupLocked, isFalse);
    expect(reloaded.phase, GamePhase.setup);

    await reloaded.setStationSourceMode(StationSourceMode.custom);
    await reloaded.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
    final openRes = await reloaded.finishHostSetupAndOpenLobby(
      roomCode: '7777',
      publishSetup: false,
    );
    expect(openRes.isSuccess, isTrue);
    expect(reloaded.isSetupLocked, isTrue);
    expect(reloaded.phase, GamePhase.lobby);
    expect(reloaded.lobby.enabled, isTrue);
    expect(reloaded.lobby.isHost, isTrue);
    expect(reloaded.lobby.roomCode, '7777');

    final reloadedLobby = GameController(
      locationService: _FakeLocationService(),
      lobbySyncService: _offlineLobbyService(),
    );
    await reloadedLobby.initialize();
    expect(reloadedLobby.phase, GamePhase.lobby);
    expect(reloadedLobby.isSetupLocked, isTrue);
    expect(reloadedLobby.roundNumber, 1);

    // Host cannot start with 0 Hiders assigned
    final blocked = await reloadedLobby.startGameFromLobby();
    expect(blocked.isSuccess, isFalse);
    expect(reloadedLobby.phase, GamePhase.lobby);

    await reloadedLobby.setRole(PlayerRole.hider);
    expect(reloadedLobby.canHostStartGame, isTrue);
    expect(reloadedLobby.isLeadHider, isTrue);

    await reloadedLobby.startGameFromLobby();
    expect(reloadedLobby.phase, GamePhase.hiding);
    expect(reloadedLobby.activeGame.hidingTimer.isRunning, isTrue);
    expect(reloadedLobby.isTeamsLocked, isTrue);

    // Teams cannot be changed once game starts (during hiding period too)
    await reloadedLobby.setRole(PlayerRole.seeker);
    expect(reloadedLobby.activeGame.role, PlayerRole.hider);

    // Finishing the hiding timer advances to Hiding Zone selection
    await reloadedLobby.completeHidingTimerNow();
    expect(reloadedLobby.phase, GamePhase.selectingZone);
    expect(reloadedLobby.activeGame.hidingTimer.isRunning, isFalse);

    // Arbitrary non-station GPS coordinates are rejected for Hiding Zone
    final invalidZone = await reloadedLobby.confirmHidingZoneAndStartPlaying(
      station: const GeoPoint(47.3000, 8.5000),
    );
    expect(invalidZone.isSuccess, isFalse);
    expect(reloadedLobby.phase, GamePhase.selectingZone);

    // Confirming a loaded train station transitions to playing
    final confirmRes = await reloadedLobby.confirmHidingZoneAndStartPlaying(
      station: const GeoPoint(47.3779, 8.5402),
    );
    expect(confirmRes.isSuccess, isTrue);
    expect(reloadedLobby.phase, GamePhase.playing);
    expect(reloadedLobby.activeGame.hidingStation?.latitude, closeTo(47.3779, 1e-4));

    controller.dispose();
    reloaded.dispose();
    reloadedLobby.dispose();
  });

  test('GameController initialize recovers cleanly if storage throws',
      () async {
    final controller = GameController(
      storage: _ThrowingStorageService(),
      locationService: _FakeLocationService(),
    );
    await controller.initialize();
    expect(controller.isInitialized, isTrue);
    expect(controller.games, isNotEmpty);
    controller.dispose();
  });

  test('Repeated questions scale draw/keep cost by 2x, 3x, etc.', () async {
    final controller = GameController(locationService: _FakeLocationService());
    await controller.initialize();

    expect(
      controller.nextQuestionCostMultiplier(TrackedQuestion.radarCostKey(400)),
      1,
    );
    expect(
      controller.formatQuestionCost(QuestionType.radar, 1),
      'Draw 2, Keep 1',
    );

    // 1st 400m Radar -> 1x (Draw 2, Keep 1)
    await controller.addRadarQuestion(
      center: const GeoPoint(47.3769, 8.5417),
      radiusMeters: 400,
      isHit: false,
    );
    expect(controller.questionCostMultiplierAt(0), 1);
    expect(
      controller.nextQuestionCostMultiplier(TrackedQuestion.radarCostKey(400)),
      2,
    );
    expect(
      controller.formatQuestionCost(QuestionType.radar, 2),
      'Draw 4, Keep 2 (2x)',
    );

    // 1st 800m Radar -> different radius, still 1x
    await controller.addRadarQuestion(
      center: const GeoPoint(47.3769, 8.5417),
      radiusMeters: 800,
      isHit: true,
    );
    expect(controller.questionCostMultiplierAt(1), 1);

    // 2nd 400m Radar -> 2x (Draw 4, Keep 2)
    await controller.addRadarQuestion(
      center: const GeoPoint(47.3780, 8.5430),
      radiusMeters: 400,
      isHit: false,
    );
    expect(controller.questionCostMultiplierAt(2), 2);
    expect(
      QuestionType.radar.cardDrawRuleForMultiplier(
        controller.questionCostMultiplierAt(2),
      ),
      'Draw 4, Keep 2',
    );

    // 3rd 400m Radar -> 3x (Draw 6, Keep 3)
    await controller.addRadarQuestion(
      center: const GeoPoint(47.3790, 8.5440),
      radiusMeters: 400,
      isHit: true,
    );
    expect(controller.questionCostMultiplierAt(3), 3);
    expect(
      QuestionType.radar.cardDrawRuleForMultiplier(
        controller.questionCostMultiplierAt(3),
      ),
      'Draw 6, Keep 3',
    );

    // 2nd Measuring: Hospital -> 2x (Draw 6, Keep 2)
    await controller.addMeasuringQuestion(
      seekerPosition: const GeoPoint(47.3769, 8.5417),
      landmarks: const [GeoPoint(47.3765, 8.5495)],
      category: MeasuringCategory.hospital,
      isCloser: true,
    );
    await controller.addMeasuringQuestion(
      seekerPosition: const GeoPoint(47.3780, 8.5420),
      landmarks: const [GeoPoint(47.3765, 8.5495)],
      category: MeasuringCategory.hospital,
      isCloser: false,
    );
    expect(controller.questionCostMultiplierAt(4), 1);
    expect(controller.questionCostMultiplierAt(5), 2);
    expect(
      QuestionType.measuring.cardDrawRuleForMultiplier(
        controller.questionCostMultiplierAt(5),
      ),
      'Draw 6, Keep 2',
    );

    // Custom Radars share the internal `radar:custom` key even with different radii
    await controller.addRadarQuestion(
      center: const GeoPoint(47.3769, 8.5417),
      radiusMeters: 2500,
      isHit: false,
      isCustomRadius: true,
    );
    await controller.addRadarQuestion(
      center: const GeoPoint(47.3780, 8.5430),
      radiusMeters: 700,
      isHit: true,
      isCustomRadius: true,
    );
    expect(controller.questionCostMultiplierAt(6), 1);
    expect(controller.questionCostMultiplierAt(7), 2);
    expect(
      controller.nextQuestionCostMultiplier(TrackedQuestion.customRadarCostKey),
      3,
    );
    expect(
      QuestionType.radar.cardDrawRuleForMultiplier(
        controller.questionCostMultiplierAt(7),
      ),
      'Draw 4, Keep 2',
    );

    // Free / Custom Thermometers share `thermometer:custom` even with different distances
    await controller.addThermometerQuestion(
      start: const GeoPoint(47.3700, 8.5400),
      end: const GeoPoint(47.3800, 8.5400),
      isHotter: true,
    );
    await controller.addThermometerQuestion(
      start: const GeoPoint(47.3700, 8.5400),
      end: const GeoPoint(47.3950, 8.5400),
      isHotter: false,
    );
    expect(controller.questionCostMultiplierAt(8), 1);
    expect(controller.questionCostMultiplierAt(9), 2);

    controller.dispose();
  });

  test(
      'GameSize presets adjust available Thermometer questions and Custom toggles persist & export',
      () async {
    final controller = GameController(locationService: _FakeLocationService());
    await controller.initialize();

    // Small: only 800 m & 5 km Thermometer (no 16 km, no 80 km) and no Tentacles
    await controller.setGameSize(GameSize.small);
    expect(controller.activeGame.enabledThermometerPresetsMeters, [800, 5000]);
    expect(controller.activeGame.enabledTentacleCategories, isEmpty);
    expect(
      controller.activeGame.hasAnyEnabledQuestion(QuestionType.tentacles),
      isFalse,
    );

    // Medium: adds 16 km Thermometer and 4 Medium (1.6 km) Tentacles
    await controller.setGameSize(GameSize.medium);
    expect(
      controller.activeGame.enabledThermometerPresetsMeters,
      [800, 5000, 16000],
    );
    expect(controller.activeGame.enabledTentacleCategories, [
      TentacleCategory.museums,
      TentacleCategory.libraries,
      TentacleCategory.movieTheaters,
      TentacleCategory.hospitals,
    ]);

    // Large: adds 80 km Thermometer and 3 Large (24 km) Tentacles
    await controller.setGameSize(GameSize.large);
    expect(
      controller.activeGame.enabledThermometerPresetsMeters,
      [800, 5000, 16000, 80000],
    );
    expect(
      controller.activeGame.enabledTentacleCategories,
      TentacleCategory.values,
    );

    // Custom: all questions enabled by default & individually toggleable
    await controller.setGameSize(GameSize.custom);
    expect(
      controller.activeGame.enabledQuestionCount,
      QuestionCatalog.items.length,
    );

    await controller.setCustomQuestionEnabled('thermometer:80000', false);
    await controller.setCustomQuestionTypeEnabled(QuestionType.measuring, false);
    expect(
      controller.activeGame.enabledThermometerPresetsMeters,
      [800, 5000, 16000],
    );
    expect(
      controller.activeGame.hasAnyEnabledQuestion(QuestionType.measuring),
      isFalse,
    );

    // Persists across reload
    final reloaded = GameController(locationService: _FakeLocationService());
    await reloaded.initialize();
    expect(reloaded.activeGame.size, GameSize.custom);
    expect(
      reloaded.activeGame.enabledThermometerPresetsMeters,
      [800, 5000, 16000],
    );
    expect(
      reloaded.activeGame.hasAnyEnabledQuestion(QuestionType.measuring),
      isFalse,
    );

    // Preserved through Setup Template export/import
    final exportedJson =
        reloaded.exportGameJson(settingsAndStationsOnly: true);
    final importRes = await reloaded.importGamesFromJson(exportedJson);
    expect(importRes.isSuccess, isTrue);
    expect(
      reloaded.activeGame.hasAnyEnabledQuestion(QuestionType.measuring),
      isFalse,
    );
    expect(
      reloaded.activeGame.isQuestionKeyEnabled('thermometer:80000'),
      isFalse,
    );

    controller.dispose();
    reloaded.dispose();
  });

  test(
      'Custom question cost overrides persist, clamp keep <= draw, and stack with Expert Mode negative-answer 2x penalty and repeat 2x',
      () async {
    final controller = GameController(locationService: _FakeLocationService());
    await controller.initialize();
    await controller.setGameSize(GameSize.custom);

    // Edit Radar & Thermometer base costs in Custom game
    await controller.setCustomQuestionCost(
      QuestionType.radar,
      drawCount: 5,
      keepCount: 2,
    );
    // Reducing drawCount below keepCount clamps keepCount safely
    await controller.setCustomQuestionCost(
      QuestionType.thermometer,
      drawCount: 2,
      keepCount: 4,
    );
    expect(controller.effectiveBaseDrawCount(QuestionType.radar), 5);
    expect(controller.effectiveBaseKeepCount(QuestionType.radar), 2);
    expect(controller.effectiveBaseDrawCount(QuestionType.thermometer), 2);
    expect(controller.effectiveBaseKeepCount(QuestionType.thermometer), 2);

    // Toggle Expert Mode on & verify reload/template persistence
    await controller.setExpertModeEnabled(true);
    expect(controller.isExpertModeEnabled, isTrue);

    final reloaded = GameController(locationService: _FakeLocationService());
    await reloaded.initialize();
    expect(reloaded.isExpertModeEnabled, isTrue);
    expect(reloaded.effectiveBaseDrawCount(QuestionType.radar), 5);
    expect(reloaded.effectiveBaseKeepCount(QuestionType.radar), 2);

    final templateJson =
        reloaded.exportGameJson(settingsAndStationsOnly: true);
    final imported = await reloaded.importGamesFromJson(templateJson);
    expect(imported.isSuccess, isTrue);
    expect(reloaded.isExpertModeEnabled, isTrue);
    expect(reloaded.effectiveBaseDrawCount(QuestionType.radar), 5);
    expect(reloaded.effectiveBaseKeepCount(QuestionType.radar), 2);

    // Resetting Thermometer cost restores default Draw 2, Keep 1
    await reloaded.resetCustomQuestionCost(QuestionType.thermometer);
    expect(reloaded.effectiveBaseDrawCount(QuestionType.thermometer), 2);
    expect(reloaded.effectiveBaseKeepCount(QuestionType.thermometer), 1);

    await reloaded.setPresetCircleGameArea(const GeoPoint(47.3769, 8.5417), 8000);
    await reloaded.completeSetup();
    await reloaded.setRole(PlayerRole.seeker);
    final futureMs =
        DateTime.now().add(const Duration(minutes: 5)).millisecondsSinceEpoch;

    // 1) While pending, Radar Miss does not reveal Expert 2x cost early to Seeker
    await reloaded.addRadarQuestion(
      center: const GeoPoint(47.3769, 8.5417),
      radiusMeters: 800,
      isHit: false,
      answerAvailableAtEpochMs: futureMs,
    );
    expect(reloaded.effectiveQuestionCostMultiplierAt(0), 1);
    expect(
      reloaded.formatQuestionCost(
        QuestionType.radar,
        reloaded.effectiveQuestionCostMultiplierAt(0),
      ),
      'Draw 5, Keep 2',
    );

    // Once revealed as Outside (negative), cost doubles (2x)
    await reloaded.revealPendingQuestionAnswersNow();
    expect(reloaded.effectiveQuestionCostMultiplierAt(0), 2);
    expect(
      reloaded.formatQuestionCost(
        QuestionType.radar,
        reloaded.effectiveQuestionCostMultiplierAt(0),
      ),
      'Draw 10, Keep 4 (2x)',
    );

    // 2) Repeat ask of same Radar 800m:
    //    - Positive (Inside) -> repeat 2x only (Draw 10, Keep 4 (2x))
    reloaded.setDebugDisableQuestionWait(true);
    await reloaded.addRadarQuestion(
      center: const GeoPoint(47.3769, 8.5417),
      radiusMeters: 800,
      isHit: true,
    );
    expect(reloaded.questionCostMultiplierAt(1), 2);
    expect(reloaded.effectiveQuestionCostMultiplierAt(1), 2);
    expect(
      reloaded.formatQuestionCost(
        QuestionType.radar,
        reloaded.effectiveQuestionCostMultiplierAt(1),
      ),
      'Draw 10, Keep 4 (2x)',
    );

    //    - 3rd ask (repeat 3x) with Outside (negative) -> 3 * 2 = 6x
    await reloaded.addRadarQuestion(
      center: const GeoPoint(47.3769, 8.5417),
      radiusMeters: 800,
      isHit: false,
    );
    expect(reloaded.questionCostMultiplierAt(2), 3);
    expect(reloaded.effectiveQuestionCostMultiplierAt(2), 6);

    // Repeat 2x + Negative 2x on fresh costKey (400m Radar) -> 1st Miss (2x), 2nd Miss (4x)
    await reloaded.addRadarQuestion(
      center: const GeoPoint(47.3769, 8.5417),
      radiusMeters: 400,
      isHit: false,
    );
    await reloaded.addRadarQuestion(
      center: const GeoPoint(47.3769, 8.5417),
      radiusMeters: 400,
      isHit: false,
    );
    expect(reloaded.effectiveQuestionCostMultiplierAt(3), 2);
    expect(reloaded.effectiveQuestionCostMultiplierAt(4), 4);
    expect(
      reloaded.formatQuestionCost(
        QuestionType.radar,
        reloaded.effectiveQuestionCostMultiplierAt(4),
      ),
      'Draw 20, Keep 8 (4x)',
    );

    // 3) Thermometer Colder -> 2x; Hotter -> 1x
    await reloaded.addThermometerQuestion(
      start: const GeoPoint(47.3769, 8.5417),
      end: const GeoPoint(47.3869, 8.5417),
      isHotter: false,
      targetDistanceMeters: 800,
    );
    expect(reloaded.effectiveQuestionCostMultiplierAt(5), 2);
    await reloaded.addThermometerQuestion(
      start: const GeoPoint(47.3769, 8.5417),
      end: const GeoPoint(47.3869, 8.5417),
      isHotter: true,
      targetDistanceMeters: 1600,
    );
    expect(reloaded.effectiveQuestionCostMultiplierAt(6), 1);

    // 4) Matching No -> 2x; Yes -> 1x
    await reloaded.addDistrictMatchingQuestion(
      seekerPosition: const GeoPoint(47.3769, 8.5417),
      district: const DistrictBoundary(
        id: 'd1',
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
    expect(reloaded.effectiveQuestionCostMultiplierAt(7), 2);
    await reloaded.addStationNameLengthMatchingQuestion(
      seekerPosition: const GeoPoint(47.3769, 8.5417),
      stations: const [
        TrainStation(
          id: 's1',
          name: 'Zurich',
          location: GeoPoint(47.377, 8.54),
          source: StationSource.custom,
        ),
      ],
      isSame: true,
    );
    expect(reloaded.effectiveQuestionCostMultiplierAt(8), 1);

    // 5) Measuring negative (Further) does NOT double in Expert Mode
    await reloaded.addMeasuringQuestion(
      seekerPosition: const GeoPoint(47.3769, 8.5417),
      landmarks: const [GeoPoint(47.38, 8.55)],
      category: MeasuringCategory.hospital,
      isCloser: false,
    );
    expect(reloaded.effectiveQuestionCostMultiplierAt(9), 1);

    controller.dispose();
    reloaded.dispose();
  });

  test('Matching: City persists cleanly, auto-answers, and eliminates map zones separately from District',
      () async {
    SharedPreferences.setMockInitialValues({});
    final controller = GameController(locationService: _FakeLocationService());
    await controller.initialize();
    await controller.createGame(
      name: 'Ruhr Area',
      size: GameSize.medium,
    );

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
    await controller.setGameAreaPoints(const [
      GeoPoint(51.38, 6.90),
      GeoPoint(51.38, 7.30),
      GeoPoint(51.52, 7.30),
      GeoPoint(51.52, 6.90),
    ]);
    await controller.setStationsAndDistrictsForTest(
      cities: const [
        DistrictBoundary(id: 'essen', name: 'Essen', points: essenPoly),
        DistrictBoundary(id: 'bochum', name: 'Bochum', points: bochumPoly),
      ],
    );

    await controller.addCityMatchingQuestion(
      seekerPosition: const GeoPoint(51.45, 7.00),
      city: const DistrictBoundary(id: 'essen', name: 'Essen', points: essenPoly),
      isSame: false,
    );

    final added = controller.activeGame.questions.single as MatchingQuestion;
    expect(added.isCityBoundaryMatch, isTrue);
    expect(added.isDistrictMatch, isFalse);
    expect(added.isAdministrativeBoundaryMatch, isTrue);
    expect(added.costKey, 'matching:city');
    expect(added.title, 'Matching: City (Essen)');
    expect(added.summary, 'City (Essen) -> Different');

    // Essen eliminated, Bochum remains valid
    expect(
      MapGeometryEngine.isPointInValidRegion(
        const GeoPoint(51.45, 7.01),
        controller.analysis,
      ),
      isFalse,
    );
    expect(
      MapGeometryEngine.isPointInValidRegion(
        const GeoPoint(51.45, 7.18),
        controller.analysis,
      ),
      isTrue,
    );

    controller.dispose();

    // Persistence round-trip preserves isCityMatch & cities
    final reloaded = GameController(locationService: _FakeLocationService());
    await reloaded.initialize();
    final reloadedQ = reloaded.activeGame.questions.single as MatchingQuestion;
    expect(reloadedQ.isCityBoundaryMatch, isTrue);
    expect(reloadedQ.isDistrictMatch, isFalse);
    expect(reloadedQ.costKey, 'matching:city');
    expect(reloaded.activeGame.cities.length, 2);
    reloaded.dispose();
  });

  test('GameStorageService cached serialization accurately persists multiple updated games',
      () async {
    SharedPreferences.setMockInitialValues({});
    final store = GameStorageService();
    final g1 = JetLagGame.createDefault(id: 'g1', name: 'Untouched Alpha').copyWith(
      updatedAt: DateTime(2026, 6, 1, 10),
      gameAreaPoints: const [
        GeoPoint(47.37, 8.53),
        GeoPoint(47.38, 8.53),
        GeoPoint(47.38, 8.55),
      ],
    );
    var g2 = JetLagGame.createDefault(id: 'g2', name: 'Updated Beta').copyWith(
      updatedAt: DateTime(2026, 6, 1, 11),
    );

    await store.saveAll([g1, g2], g2.id);
    g2 = g2.copyWith(
      name: 'Updated Beta v2',
      updatedAt: DateTime(2026, 6, 1, 12),
    );
    await store.saveAll([g1, g2], g2.id);

    final loaded = await store.loadAll();
    expect(loaded.activeGameId, 'g2');
    expect(loaded.games.length, 2);
    expect(loaded.games.first.id, 'g2');
    expect(loaded.games.first.name, 'Updated Beta v2');
    expect(loaded.games.last.id, 'g1');
    expect(loaded.games.last.gameAreaPoints.length, 3);
  });

  test('Thermometer questions cannot be randomized', () async {
    final controller = GameController(locationService: _FakeLocationService());
    await controller.initialize();
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      10000,
    );
    controller.setDebugDisableQuestionWait(true);
    await controller.setRole(PlayerRole.hider);
    await controller.addThermometerQuestion(
      start: const GeoPoint(47.3769, 8.5417),
      end: const GeoPoint(47.3869, 8.5417),
      isHotter: true,
      targetDistanceMeters: 800,
      isAwaitingHiderGps: true,
    );
    final thermo = controller.activeGame.questions.single;
    expect(controller.canRandomizeQuestion(thermo), isFalse);
    final replacement = await controller.randomizeQuestion(thermo.id);
    expect(replacement, isNull);
    controller.dispose();
  });

  test('GameTransferService setup JSON round-trips setup data and rejects invalid JSON',
      () {
    final svc = GameTransferService();
    final game = JetLagGame.createDefault(
      id: 'g_orig',
      name: 'Zurich Setup',
      size: GameSize.custom,
    ).copyWith(
      customHidingPeriodMinutes: 42,
      customHidingZoneRadiusMeters: 650,
      gameAreaPoints: const [
        GeoPoint(47.36, 8.53),
        GeoPoint(47.36, 8.56),
        GeoPoint(47.39, 8.56),
      ],
      apiStations: const [
        TrainStation(
          id: 's1',
          name: 'Zurich HB',
          location: GeoPoint(47.3779, 8.5402),
          source: StationSource.api,
        ),
      ],
      questions: [
        RadarQuestion(
          id: 'q1',
          createdAt: DateTime(2026),
          isActive: true,
          center: const GeoPoint(47.3769, 8.5417),
          radiusMeters: 2000,
          isHit: true,
        ),
      ],
      isSetupComplete: true,
      phase: GamePhase.playing,
    );

    final encoded = svc.encodeGame(
      game,
      options: const GameExportOptions.setupTemplate(),
    );
    final decoded = svc.decodeGames(encoded, idGenerator: () => 'g_new');
    expect(decoded.isSuccess, isTrue);
    final out = decoded.games.single;
    expect(out.id, 'g_new');
    expect(out.name, 'Zurich Setup');
    expect(out.effectiveHidingPeriodMinutes, 42);
    expect(out.effectiveHidingZoneRadiusMeters, 650);
    expect(out.apiStations.length, 1);
    expect(out.questions, isEmpty);
    expect(out.phase, GamePhase.setup);

    expect(svc.decodeGames('{not json', idGenerator: () => 'x').isSuccess, isFalse);
    expect(svc.decodeGames('{"foo":"bar"}', idGenerator: () => 'x').isSuccess, isFalse);
  });

  test(
      'CardCatalog includes all 24 lifack.ch curses in metric with accurate blocking tags and size resolution',
      () {
    final curses = CardCatalog.curses;
    expect(curses.length, 24);
    expect(curses.map((c) => c.id).toSet().length, 24);
    expect(curses.first.id, 'curse_ransom');

    // Every curse uses metric units only (no feet/miles/inches/yards/pounds/gallons)
    final imperialPattern = RegExp(
      r'\b(foot|feet|ft|mile|miles|mi|inch|inches|yard|yards|pound|pounds|gallon|gallons)\b',
      caseSensitive: false,
    );
    for (final c in curses) {
      expect(
        imperialPattern.hasMatch('${c.description} ${c.castingCost ?? ''}'),
        isFalse,
        reason: '${c.name} must not contain imperial units',
      );
      expect(
        (c.castingCost ?? '').trim(),
        isNotEmpty,
        reason: '${c.name} should include its casting cost',
      );
      // JSON round-trip preserves castingCost and blocksQuestions
      final rt = HiderCard.fromJson(c.toJson());
      expect(rt.castingCost, c.castingCost);
      expect(rt.blocksQuestions, c.blocksQuestions);
      expect(rt.effectiveBlocksQuestions, c.effectiveBlocksQuestions);
    }

    // Exact blocking vs non-blocking classification across all 24 curses
    const expectedBlockingIds = {
      'curse_bird',
      'curse_bridge_troll',
      'curse_cairn',
      'curse_distant_cuisine',
      'curse_egg_partner',
      'curse_endless_tumble',
      'curse_hangman',
      'curse_impressionable_consumer',
      'curse_labyrinth',
      'curse_lemon_phylactery',
      'curse_luxury_car',
      'curse_mediocre_travel_agent',
      'curse_unguided_tourist',
      'curse_water_weight',
      'curse_zoologist',
    };
    const expectedNonBlockingIds = {
      'curse_ransom',
      'curse_drained_brain',
      'curse_gambler',
      'curse_jammed_door',
      'curse_chalice',
      'curse_right_turn',
      'curse_spotty_memory',
      'curse_uturn',
      'curse_urban_explorer',
    };
    expect(
      curses
          .where((c) => c.effectiveBlocksQuestions)
          .map((c) => c.id)
          .toSet(),
      expectedBlockingIds,
    );
    expect(
      curses
          .where((c) => !c.effectiveBlocksQuestions)
          .map((c) => c.id)
          .toSet(),
      expectedNonBlockingIds,
    );

    // S / M / L resolution picks concrete metric values without leaving tier syntax
    for (final size in [GameSize.small, GameSize.medium, GameSize.large]) {
      final resolved = CardCatalog.cursesForSize(size);
      expect(resolved.length, 24);
      for (final c in resolved) {
        expect(c.description, isNot(contains('(S:')));
        expect(c.castingCost ?? '', isNot(contains('(S:')));
      }
    }

    final smallBridge = CardCatalog.cursesForSize(GameSize.small)
        .firstWhere((c) => c.id == 'curse_bridge_troll');
    expect(smallBridge.castingCost, contains('1.6 km'));
    final medBridge = CardCatalog.cursesForSize(GameSize.medium)
        .firstWhere((c) => c.id == 'curse_bridge_troll');
    expect(medBridge.castingCost, contains('8 km'));
    final largeBridge = CardCatalog.cursesForSize(GameSize.large)
        .firstWhere((c) => c.id == 'curse_bridge_troll');
    expect(largeBridge.castingCost, contains('48 km'));

    final smallHangman = CardCatalog.cursesForSize(GameSize.small)
        .firstWhere((c) => c.id == 'curse_hangman');
    expect(smallHangman.description, contains('After 1 loss,'));
    final largeAgent = CardCatalog.cursesForSize(GameSize.large)
        .firstWhere((c) => c.id == 'curse_mediocre_travel_agent');
    expect(largeAgent.description, contains('800 meters'));

    // Custom keeps S/M/L labels visible
    final customBridge = CardCatalog.cursesForSize(GameSize.custom)
        .firstWhere((c) => c.id == 'curse_bridge_troll');
    expect(customBridge.castingCost, contains('(S: 1.6 km / M: 8 km / L: 48 km)'));

    // Timed curses resolve exact durations per game size (and stay open in Custom)
    expect(
      CardCatalog.cursesForSize(GameSize.small)
          .firstWhere((c) => c.id == 'curse_gambler')
          .durationMinutes,
      20,
    );
    expect(
      CardCatalog.cursesForSize(GameSize.medium)
          .firstWhere((c) => c.id == 'curse_gambler')
          .durationMinutes,
      40,
    );
    expect(
      CardCatalog.cursesForSize(GameSize.large)
          .firstWhere((c) => c.id == 'curse_gambler')
          .durationMinutes,
      60,
    );
    expect(
      CardCatalog.cursesForSize(GameSize.small)
          .firstWhere((c) => c.id == 'curse_jammed_door')
          .durationMinutes,
      30,
    );
    expect(
      CardCatalog.cursesForSize(GameSize.medium)
          .firstWhere((c) => c.id == 'curse_jammed_door')
          .durationMinutes,
      60,
    );
    expect(
      CardCatalog.cursesForSize(GameSize.large)
          .firstWhere((c) => c.id == 'curse_jammed_door')
          .durationMinutes,
      180,
    );
    expect(
      CardCatalog.cursesForSize(GameSize.medium)
          .firstWhere((c) => c.id == 'curse_right_turn')
          .durationMinutes,
      40,
    );
    expect(
      CardCatalog.cursesForSize(GameSize.custom)
          .firstWhere((c) => c.id == 'curse_gambler')
          .durationMinutes,
      isNull,
    );
    expect(
      CardCatalog.cursesForSize(GameSize.medium)
          .firstWhere((c) => c.id == 'curse_ransom')
          .durationMinutes,
      isNull,
    );
    expect(CardCatalog.formatDurationMinutes(40), '40m');
    expect(CardCatalog.formatDurationMinutes(60), '1h');
    expect(CardCatalog.formatDurationMinutes(180), '3h');
    expect(CardCatalog.formatCountdownSeconds(125), '02:05');
    expect(CardCatalog.formatCountdownSeconds(3661), '1:01:01');
  });

  test(
    'GPS mode Off and Only while using app prevent background GPS hardware reads and cancel stream on pause',
    () async {
      final locService = _CountingLocationService();
      final controller = GameController(
        locationService: locService,
        lobbySyncService: _offlineLobbyService(),
      );
      await controller.initialize();
      expect(controller.gpsTrackingMode, GpsTrackingMode.off);
      expect(controller.backgroundGpsEnabled, isFalse);

      await controller.setPresetCircleGameArea(
        const GeoPoint(47.3769, 8.5417),
        10000,
      );
      await controller.setStationSourceMode(StationSourceMode.custom);
      await controller.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
      await controller.updateLobbyConfig(
        relayBaseUrl: 'https://demo-default-rtdb.firebasedatabase.app',
      );
      await controller.finishHostSetupAndOpenLobby(
        roomCode: 'BGGPS12345',
        publishSetup: false,
      );

      // In Off mode, silent fetch and lobby sync never wake up LocationService.
      expect(await controller.fetchCurrentLocation(silent: true), isNull);
      await controller.syncLobbyNow(fetchLocationFirst: true, forcePoll: true);
      expect(
        locService.currentLocationCalls + locService.backgroundLocationCalls,
        0,
      );
      expect(locService.watchStreamCalls, 0);

      // Switching to Only while using app starts foreground GPS stream.
      await controller.setGpsTrackingMode(GpsTrackingMode.whileUsingApp);
      await Future<void>.delayed(Duration.zero);
      expect(controller.isBackgroundTrackingActive, isTrue);
      expect(locService.watchStreamCalls, 1);

      // App goes to background in Only while using app mode:
      // stream must cancel immediately and silent background reads must not
      // wake up LocationService at all.
      final callsBeforeBg =
          locService.currentLocationCalls + locService.backgroundLocationCalls;
      controller.onAppPaused();
      await Future<void>.delayed(Duration.zero);

      expect(controller.isBackgroundTrackingActive, isFalse);
      expect(locService.streamCanceled, isTrue);

      final silentBg = await controller.fetchCurrentLocation(silent: true);
      expect(silentBg, isNull);
      await controller.syncLobbyNow(fetchLocationFirst: true, forcePoll: true);
      expect(
        locService.currentLocationCalls + locService.backgroundLocationCalls,
        callsBeforeBg,
      );
      expect(locService.watchStreamCalls, 1);

      controller.dispose();
      locService.dispose();
    },
  );
}
