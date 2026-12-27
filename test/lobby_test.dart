import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jetlag_app/geometry/map_geometry_engine.dart';
import 'package:jetlag_app/models/game_models.dart';
import 'package:jetlag_app/models/geo_models.dart';
import 'package:jetlag_app/models/lobby_invite.dart';
import 'package:jetlag_app/models/lobby_models.dart';
import 'package:jetlag_app/models/question_models.dart';
import 'package:jetlag_app/models/station_models.dart';
import 'package:jetlag_app/services/background_lobby_service.dart';
import 'package:jetlag_app/services/elevation_service.dart';
import 'package:jetlag_app/services/firebase_security_service.dart';
import 'package:jetlag_app/services/game_storage_service.dart';
import 'package:jetlag_app/services/game_transfer_service.dart';
import 'package:jetlag_app/services/landmark_search_service.dart';
import 'package:jetlag_app/services/lobby_sync_service.dart';
import 'package:jetlag_app/services/local_notification_service.dart';
import 'package:jetlag_app/services/location_service.dart';
import 'package:jetlag_app/services/notification_action_bridge.dart';
import 'package:jetlag_app/services/region_search_service.dart';
import 'package:jetlag_app/state/game_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeLocationService extends LocationService {
  @override
  Future<bool> hasLocationPermission() async => true;

  @override
  Future<LocationResult> getCurrentLocation() async =>
      const LocationResult.success(GeoPoint(47.3769, 8.5417));
}

class _FakeNotificationService extends LocalNotificationService {
  final List<
      ({
        int id,
        String title,
        String body,
        bool ongoing,
        bool autoCancel,
        bool includeAnswerAction,
        bool includeVetoAction,
        bool vetoArmed,
        bool includeRandomizeAction,
        bool randomizeArmed,
        bool includeDismissAction,
        int? countdownToEpochMs,
        String? payload,
      })> sent = [];
  final List<int> cancelled = [];
  int cancelAllCalls = 0;

  @override
  Future<void> cancelAll() async {
    cancelAllCalls++;
  }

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
    sent.add((
      id: id,
      title: title,
      body: body,
      ongoing: ongoing,
      autoCancel: autoCancel ?? !ongoing,
      includeAnswerAction: includeAnswerAction,
      includeVetoAction: includeVetoAction,
      vetoArmed: vetoArmed,
      includeRandomizeAction: includeRandomizeAction,
      randomizeArmed: randomizeArmed,
      includeDismissAction: includeDismissAction,
      countdownToEpochMs: countdownToEpochMs,
      payload: payload,
    ));
  }

  @override
  Future<void> cancel(int id) async {
    cancelled.add(id);
  }
}

class _StreamingLocationService extends LocationService {
  final StreamController<GeoPoint> streamController =
      StreamController<GeoPoint>.broadcast();
  int watchCalls = 0;

  @override
  Future<bool> hasLocationPermission() async => true;

  @override
  Future<LocationResult> getCurrentLocation() async =>
      const LocationResult.success(GeoPoint(47.3769, 8.5417));

  @override
  Future<Stream<GeoPoint>?> watchPositionStream({
    bool enableBackground = true,
    bool requestPermissionIfDenied = false,
  }) async {
    watchCalls++;
    return streamController.stream;
  }
}

void _resetMockPrefsForLegacyNtfy() {
  SharedPreferences.setMockInitialValues({
    'jetlag_default_relay_url_v1': GameLobbyState.legacyNtfyRelayBaseUrl,
  });
}

void main() {
  setUp(() {
    // Legacy lobby mock tests simulate ntfy.sh NDJSON payloads unless overridden.
    _resetMockPrefsForLegacyNtfy();
  });

  group('AutoAnswerEngine', () {
    test('evaluates Radar, Thermometer, Measuring, Matching, and Tentacles accurately', () {
      // Radar: inside vs outside radius
      const center = GeoPoint(47.3769, 8.5417);
      const near = GeoPoint(47.3782, 8.5400);
      const far = GeoPoint(47.4100, 8.5417);
      final hit = AutoAnswerEngine.evaluateRadar(
        center: center,
        radiusMeters: 1000,
        hiderPosition: near,
      );
      expect(hit.isHit, isTrue);
      expect(hit.distanceMeters, lessThan(1000));
      final miss = AutoAnswerEngine.evaluateRadar(
        center: center,
        radiusMeters: 1000,
        hiderPosition: far,
      );
      expect(miss.isHit, isFalse);
      expect(miss.distanceMeters, greaterThan(1000));

      // Thermometer: Hotter vs Colder
      const end = GeoPoint(47.3900, 8.5500);
      final hotter = AutoAnswerEngine.evaluateThermometer(
        start: center,
        end: end,
        hiderPosition: const GeoPoint(47.3920, 8.5510),
      );
      expect(hotter.isHotter, isTrue);
      expect(hotter.endDistanceMeters, lessThan(hotter.startDistanceMeters));
      final colder = AutoAnswerEngine.evaluateThermometer(
        start: center,
        end: end,
        hiderPosition: const GeoPoint(47.3750, 8.5400),
      );
      expect(colder.isHotter, isFalse);
      expect(colder.startDistanceMeters, lessThan(colder.endDistanceMeters));

      // Measuring & Matching Landmark: nearest hospital comparison
      const hospitals = [
        GeoPoint(47.3765, 8.5495), // USZ
        GeoPoint(47.3659, 8.4979), // Triemli
      ];
      final closer = AutoAnswerEngine.evaluateMeasuring(
        seekerPosition: center,
        hiderPosition: const GeoPoint(47.3767, 8.5488),
        landmarks: hospitals,
      );
      expect(closer!.isCloser, isTrue);
      final further = AutoAnswerEngine.evaluateMeasuring(
        seekerPosition: center,
        hiderPosition: const GeoPoint(47.3860, 8.5300),
        landmarks: hospitals,
      );
      expect(further!.isCloser, isFalse);
      expect(
        AutoAnswerEngine.evaluateMeasuring(
          seekerPosition: center,
          hiderPosition: const GeoPoint(47.3767, 8.5488),
          landmarks: const [],
        ),
        isNull,
      );
      expect(
        AutoAnswerEngine.evaluateMatchingLandmark(
          seekerPosition: center,
          hiderPosition: const GeoPoint(47.3767, 8.5488),
          landmarks: hospitals,
        )!
            .isSame,
        isTrue,
      );
      expect(
        AutoAnswerEngine.evaluateMatchingLandmark(
          seekerPosition: center,
          hiderPosition: const GeoPoint(47.3665, 8.4990),
          landmarks: hospitals,
        )!
            .isSame,
        isFalse,
      );

      // Matching District: same vs different district
      const districtA = DistrictBoundary(
        id: 'd1',
        name: 'District A',
        points: [
          GeoPoint(47.37, 8.53),
          GeoPoint(47.37, 8.55),
          GeoPoint(47.39, 8.55),
          GeoPoint(47.39, 8.53),
        ],
      );
      const districtB = DistrictBoundary(
        id: 'd2',
        name: 'District B',
        points: [
          GeoPoint(47.35, 8.53),
          GeoPoint(47.35, 8.55),
          GeoPoint(47.37, 8.55),
          GeoPoint(47.37, 8.53),
        ],
      );
      final sameDist = AutoAnswerEngine.evaluateMatchingDistrict(
        seekerPosition: const GeoPoint(47.38, 8.54),
        hiderPosition: const GeoPoint(47.385, 8.545),
        districts: const [districtA, districtB],
      );
      expect(sameDist!.isSame, isTrue);
      expect(sameDist.seekerDistrict.name, 'District A');
      final diffDist = AutoAnswerEngine.evaluateMatchingDistrict(
        seekerPosition: const GeoPoint(47.38, 8.54),
        hiderPosition: const GeoPoint(47.36, 8.54),
        districts: const [districtA, districtB],
      );
      expect(diffDist!.isSame, isFalse);
      expect(diffDist.hiderDistrict?.name, 'District B');

      // Matching Station Name Length (includes spaces & hyphens)
      const locs = [
        GeoPoint(47.3779, 8.5402),
        GeoPoint(47.3915, 8.4889),
        GeoPoint(47.4115, 8.5441),
      ];
      const names = ['Zurich HB', 'Alt-Stett', 'Oerlikon'];
      final sameLen = AutoAnswerEngine.evaluateMatchingStationNameLength(
        seekerPosition: const GeoPoint(47.3780, 8.5405),
        hiderPosition: const GeoPoint(47.3910, 8.4890),
        stationLocations: locs,
        stationNames: names,
      );
      expect(sameLen!.isSame, isTrue);
      expect(sameLen.seekerLength, 9);
      final diffLen = AutoAnswerEngine.evaluateMatchingStationNameLength(
        seekerPosition: const GeoPoint(47.3780, 8.5405),
        hiderPosition: const GeoPoint(47.4110, 8.5440),
        stationLocations: locs,
        stationNames: names,
      );
      expect(diffLen!.isSame, isFalse);
      expect(diffLen.hiderLength, 8);

      // Tentacles: nearest in-range place name vs Not in range
      const tentacleLocs = [
        GeoPoint(47.3703, 8.5482),
        GeoPoint(47.3790, 8.5407),
      ];
      const tentacleNames = ['Kunsthaus', 'Landesmuseum'];
      final tentacleHit = AutoAnswerEngine.evaluateTentacles(
        seekerPosition: center,
        hiderPosition: const GeoPoint(47.3705, 8.5480),
        radiusMeters: 1600,
        candidateLocations: tentacleLocs,
        candidateNames: tentacleNames,
      );
      expect(tentacleHit.isInRange, isTrue);
      expect(tentacleHit.matchedName, 'Kunsthaus');
      final tentacleMiss = AutoAnswerEngine.evaluateTentacles(
        seekerPosition: center,
        hiderPosition: const GeoPoint(47.4115, 8.5441),
        radiusMeters: 1600,
        candidateLocations: tentacleLocs,
        candidateNames: tentacleNames,
      );
      expect(tentacleMiss.isInRange, isFalse);
      expect(tentacleMiss.matchedName, isNull);
    });
  });

  group('GameController lobby & auto-answer integration', () {
    test('enforces Hider pin privacy and auto-answers Radar, Thermometer & Measuring',
        () async {
      final controller = GameController(locationService: _FakeLocationService());
      await controller.initialize();
      await controller.setPresetCircleGameArea(
        const GeoPoint(47.3769, 8.5417),
        10000,
      );
      await controller.completeSetup();

      await controller.updateLobbyConfig(
        enabled: true,
        roomCode: 'JET-1001',
        autoAnswerEnabled: true,
        hideHiderPinFromSeeker: true,
      );
      await controller.setGroupGpsManual(
        team: PlayerRole.seeker,
        location: const GeoPoint(47.3769, 8.5417),
      );
      await controller.setGroupGpsManual(
        team: PlayerRole.hider,
        location: const GeoPoint(47.3765, 8.5495), // USZ Hospital (~590 m E of HB)
      );

      // Seeker should NOT see Hider pin when hideHiderPinFromSeeker is true
      expect(controller.activeGame.role, PlayerRole.seeker);
      expect(controller.shouldShowHiderGroupPinOnMap, isFalse);

      // Hider role DOES see Hider pin
      await controller.setRole(PlayerRole.hider, forceDebug: true);
      expect(controller.shouldShowHiderGroupPinOnMap, isTrue);
      await controller.setRole(PlayerRole.seeker, forceDebug: true);
      expect(controller.shouldShowHiderGroupPinOnMap, isFalse);

      // Auto-answer Radar (1 km from Zurich HB -> Hider is ~590 m away -> HIT)
      final radar = await controller.autoAnswerRadar(
        center: const GeoPoint(47.3769, 8.5417),
        radiusMeters: 1000,
      );
      expect(radar, isNotNull);
      expect(radar!.isHit, isTrue);

      // Auto-answer Thermometer (HB -> Limmatquai South-West -> Hider near USZ East is Colder or Hotter)
      final thermo = await controller.autoAnswerThermometer(
        start: const GeoPoint(47.3769, 8.5417),
        end: const GeoPoint(47.3765, 8.5490), // practically on top of Hider
      );
      expect(thermo, isNotNull);
      expect(thermo!.isHotter, isTrue);

      // Auto-answer Measuring against Hospitals
      final measuring = await controller.autoAnswerMeasuring(
        seekerPosition: const GeoPoint(47.3769, 8.5417),
        landmarks: const [GeoPoint(47.3765, 8.5495)],
        category: MeasuringCategory.hospital,
      );
      expect(measuring, isNotNull);
      expect(measuring!.isCloser, isTrue);

      expect(controller.activeGame.questions.length, 3);
      expect(controller.activeGame.questions[0], isA<RadarQuestion>());
      expect(controller.activeGame.questions[1], isA<ThermometerQuestion>());
      expect(controller.activeGame.questions[2], isA<MeasuringQuestion>());

      controller.dispose();
    });

    test('hostLobby, joinLobbyAndPullSetup, and Mock GPS team debug tools work end-to-end',
        () async {
      final roomMessages = <String>[];
      final client = MockClient((req) async {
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

      final host = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await host.initialize();
      await host.renameActiveGame('Berlin Hide & Seek');
      await host.setPresetCircleGameArea(const GeoPoint(52.5200, 13.4050), 8000);
      await host.setRole(PlayerRole.hider);

      final hostRes = await host.hostLobby(roomCode: '4821');
      expect(hostRes.isSuccess, isTrue);
      expect(host.lobby.isHost, isTrue);
      expect(host.lobby.roomCode, '4821');

      // Apply Mock GPS to both Seeker & Hider teams on host for debug
      host.setMockGpsLocation(const GeoPoint(52.5210, 13.4100));
      await host.applyMockGpsToTeam(PlayerRole.hider);
      expect(host.effectiveHiderGroupLocation?.latitude, closeTo(52.5210, 1e-6));

      host.setActiveTool(MapPlacementTool.seekerGroupGps);
      host.handleMapTap(const GeoPoint(52.5150, 13.3900));
      expect(host.effectiveSeekerGroupLocation?.latitude, closeTo(52.5150, 1e-6));

      // Joiner joins the same room code, pulls host setup, picks Seekers role
      final joiner = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await joiner.initialize();
      await joiner.setRole(PlayerRole.seeker);

      final joinRes = await joiner.joinLobbyAndPullSetup('4821');
      expect(joinRes.isSuccess, isTrue);
      expect(joiner.lobby.isHost, isFalse);
      expect(joiner.activeGame.name, 'Berlin Hide & Seek');
      expect(joiner.activeGame.role, PlayerRole.seeker);
      expect(joiner.activeGame.hasGameArea, isTrue);

      // Host (Hider) tracks a curse -> Joiner (Seeker) syncs and clears it -> Host gets alert
      await host.addCardFromCatalog(CardCatalog.curses.first);
      expect(host.activeGame.activeCurses.length, 1);
      await joiner.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(joiner.activeGame.activeCurses.length, 1);

      await joiner.clearCurse(joiner.activeGame.activeCurses.single.id);
      expect(joiner.activeGame.activeCurses, isEmpty);

      await host.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(host.activeGame.activeCurses, isEmpty);
      expect(host.pendingClearedCurseAlerts.length, 1);
      expect(
        host.pendingClearedCurseAlerts.single.name,
        'Curse of the Ransom Note',
      );
      host.dismissClearedCurseAlert(host.pendingClearedCurseAlerts.single.id);
      expect(host.pendingClearedCurseAlerts, isEmpty);

      host.dispose();
      joiner.dispose();
    });

    test('debugRevealHiderToSeeker and previewLandmarksForMap expose debug previews cleanly',
        () async {
      final controller = GameController(locationService: _FakeLocationService());
      await controller.initialize();
      await controller.updateLobbyConfig(
        enabled: true,
        hideHiderPinFromSeeker: true,
      );
      await controller.setRole(PlayerRole.seeker);
      await controller.setGroupGpsManual(
        team: PlayerRole.hider,
        location: const GeoPoint(47.3765, 8.5495),
      );

      expect(controller.shouldShowHiderGroupPinOnMap, isFalse);
      controller.setDebugRevealHiderToSeeker(true);
      expect(controller.shouldShowHiderGroupPinOnMap, isTrue);
      expect(controller.lobby.hideHiderPinFromSeeker, isTrue);

      controller.setPreviewLandmarkCategory(MeasuringCategory.hospital);
      controller.addDraftMeasuringLandmark(
        const GeoPoint(47.3765, 8.5495),
        label: 'Universitätsspital Zürich',
      );
      // All Landmark Icons defaults to OFF
      expect(controller.showLandmarkPreviewsOnMap, isFalse);
      expect(controller.previewLandmarksForMap, isEmpty);

      controller.setShowLandmarkPreviewsOnMap(true);
      expect(controller.previewLandmarksForMap.length, 1);
      expect(
        controller.previewLandmarksForMap.single.name,
        'Universitätsspital Zürich',
      );
      expect(
        controller.previewLandmarksForMap.single.category,
        MeasuringCategory.hospital,
      );

      controller.setShowLandmarkPreviewsOnMap(false);
      expect(controller.previewLandmarksForMap, isEmpty);

      controller.dispose();
    });

    test('syncs asked questions to Hiders and enforces 5-min wait unless disabled in debug',
        () async {
      final roomMessages = <String>[];
      final client = MockClient((req) async {
        if (req.method == 'POST') {
          roomMessages.add(req.body);
          return http.Response('{"id":"q"}', 200);
        }
        final ndjson = roomMessages
            .asMap()
            .entries
            .map(
              (e) => jsonEncode({
                'event': 'message',
                'time': 6000 + e.key,
                'message': e.value,
              }),
            )
            .join('\n');
        return http.Response(ndjson, 200);
      });

      final hider = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await hider.initialize();
      await hider.setPresetCircleGameArea(
        const GeoPoint(47.3769, 8.5417),
        10000,
      );
      await hider.setRole(PlayerRole.hider);
      await hider.hostLobby(roomCode: 'JET-WAIT');
      await hider.setGroupGpsManual(
        team: PlayerRole.hider,
        location: const GeoPoint(47.3769, 8.5417),
      );

      final seeker = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await seeker.initialize();
      await seeker.setRole(PlayerRole.seeker);
      await seeker.joinLobbyAndPullSetup('JET-WAIT');
      await seeker.setGroupGpsManual(
        team: PlayerRole.seeker,
        location: const GeoPoint(47.3800, 8.5450),
      );
      await seeker.setGroupGpsManual(
        team: PlayerRole.hider,
        location: const GeoPoint(47.3769, 8.5417),
      );

      final initialArea = seeker.analysis.remainingAreaSqKm;

      // Default: 5-minute wait is enforced when auto-answering
      expect(seeker.debugDisableQuestionWait, isFalse);
      await seeker.autoAnswerRadar(
        center: const GeoPoint(47.3769, 8.5417),
        radiusMeters: 3000,
      );
      expect(seeker.activeGame.questions.length, 1);
      expect(seeker.activeGame.questions.single.isWaitingForAnswer, isTrue);
      expect(seeker.isQuestionWaitActive, isTrue);
      expect(seeker.questionWaitRemainingSeconds, greaterThan(250));
      // Area is NOT narrowed until answer wait resolves
      expect(
        seeker.analysis.remainingAreaSqKm,
        closeTo(initialArea, 0.5),
      );

      // Hider polls room and sees the incoming pending question
      await hider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(hider.activeGame.questions.length, 1);
      expect(hider.hasPendingQuestionAnswer, isTrue);
      expect(
        hider.analysis.remainingAreaSqKm,
        closeTo(initialArea, 0.5),
      );

      // Hider sends answer early -> both Hider & Seeker end wait timer and see narrowed area
      await hider.answerQuestionEarly(hider.activeGame.questions.single.id);
      expect(hider.activeGame.questions.single.isAnswerRevealed, isTrue);
      expect(hider.isQuestionWaitActive, isFalse);
      expect(hider.activeGame.questionTimer.isRunning, isFalse);
      expect(hider.analysis.remainingAreaSqKm, lessThan(40));

      await Future<void>.delayed(const Duration(milliseconds: 20));
      await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(seeker.activeGame.questions.single.isAnswerRevealed, isTrue);
      expect(seeker.isQuestionWaitActive, isFalse);
      expect(seeker.activeGame.questionTimer.isRunning, isFalse);
      expect(seeker.analysis.remainingAreaSqKm, lessThan(40));

      // Debug option disables the 5-minute waiting period cleanly
      seeker.setDebugDisableQuestionWait(true);
      await seeker.autoAnswerRadar(
        center: const GeoPoint(47.3769, 8.5417),
        radiusMeters: 1500,
      );
      expect(seeker.activeGame.questions.length, 2);
      expect(seeker.activeGame.questions.last.isAnswerRevealed, isTrue);
      expect(seeker.isQuestionWaitActive, isFalse);

      hider.dispose();
      seeker.dispose();
    });

    test('Sends push notifications to Hiders on new question and Seekers on answer arrival',
        () async {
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
                'time': 3000 + e.key,
                'message': e.value,
              }),
            )
            .join('\n');
        return http.Response(ndjson, 200);
      });

      final seekerNotifs = _FakeNotificationService();
      final hiderNotifs = _FakeNotificationService();

      final seeker = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: sharedClient),
        notificationService: seekerNotifs,
      );
      await seeker.initialize();
      await seeker.setPresetCircleGameArea(const GeoPoint(47.3769, 8.5417), 8000);
      await seeker.setRole(PlayerRole.seeker);
      await seeker.hostLobby(roomCode: 'JET-PUSH');

      final hider = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: sharedClient),
        notificationService: hiderNotifs,
      );
      await hider.initialize();
      await hider.joinLobbyAndPullSetup('JET-PUSH');
      await hider.setRole(PlayerRole.hider);

      // Seeker asks a waiting Radar question -> Hider receives persistent push notification
      await seeker.addRadarQuestion(
        center: const GeoPoint(47.3769, 8.5417),
        radiusMeters: 1500,
        isHit: true,
        answerAvailableAtEpochMs: DateTime.now()
            .add(const Duration(minutes: 5))
            .millisecondsSinceEpoch,
      );
      await hider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);

      expect(hiderNotifs.sent.length, 1);
      expect(hiderNotifs.sent.single.title, 'New Question');
      expect(hiderNotifs.sent.single.body, 'Radar (1.50 km)');
      expect(hiderNotifs.sent.single.ongoing, isTrue);
      expect(hiderNotifs.sent.single.autoCancel, isFalse);
      expect(hiderNotifs.sent.single.includeAnswerAction, isTrue);
      expect(hiderNotifs.sent.single.countdownToEpochMs, isNotNull);
      expect(hiderNotifs.cancelled, isEmpty);
      expect(seekerNotifs.sent, isEmpty);

      // Tapping "Wait" on the push notification acknowledges wait without answering
      // or cancelling the persistent pending notification
      final qId = hider.activeGame.questions.single.id;
      registerMainNotificationActionHandler(
        (payload, actionId) => hider.handleNotificationAction(
          payload: payload,
          actionId: actionId,
        ),
      );
      addTearDown(unregisterMainNotificationActionHandler);
      final waitHandled = await dispatchNotificationActionToMainIsolate(
        hiderNotifs.sent.single.payload!,
        LocalNotificationService.waitQuestionActionId,
      );
      expect(waitHandled, isTrue);
      expect(hider.isQuestionWaitAcknowledged(qId), isTrue);
      expect(hider.activeGame.questions.single.isWaitingForAnswer, isTrue);
      expect(hiderNotifs.cancelled, isEmpty);

      // Tapping the notification's "Send Answer" action button silently dispatches
      // through the background-action bridge to answer without opening the app
      final actionHandled = await dispatchNotificationActionToMainIsolate(
        hiderNotifs.sent.single.payload!,
        LocalNotificationService.answerQuestionActionId,
      );
      expect(actionHandled, isTrue);
      expect(hider.activeGame.questions.single.isWaitingForAnswer, isFalse);
      expect(
        hiderNotifs.cancelled,
        contains(GameController.pendingQuestionNotificationId(qId)),
      );
      await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);

      // Seeker receives swipe-to-dismiss persistent Answer Arrived push notification
      expect(seekerNotifs.sent.length, 1);
      expect(seekerNotifs.sent.single.title, 'Answer Arrived');
      expect(seekerNotifs.sent.single.body, contains('Radar (1.50 km)'));
      expect(seekerNotifs.sent.single.body, contains('YES (Inside)'));
      expect(seekerNotifs.sent.single.ongoing, isFalse);
      expect(seekerNotifs.sent.single.autoCancel, isFalse);
      expect(seekerNotifs.sent.single.includeAnswerAction, isFalse);

      // Second question auto-answers when timer completes -> Hider pending push cancelled
      // AND Hider gets Question Answered push + in-app alert
      await seeker.addRadarQuestion(
        center: const GeoPoint(47.3769, 8.5417),
        radiusMeters: 2500,
        isHit: false,
        answerAvailableAtEpochMs: DateTime.now()
            .add(const Duration(minutes: 5))
            .millisecondsSinceEpoch,
      );
      await hider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      final q2Id = hider.activeGame.questions.last.id;
      expect(hiderNotifs.sent.length, 2);
      expect(hiderNotifs.sent.last.ongoing, isTrue);

      await hider.revealPendingQuestionAnswersNow();
      expect(
        hiderNotifs.cancelled,
        contains(GameController.pendingQuestionNotificationId(q2Id)),
      );
      expect(hiderNotifs.sent.length, 3);
      expect(hiderNotifs.sent.last.title, 'Question Answered');
      expect(hiderNotifs.sent.last.ongoing, isFalse);
      expect(hider.pendingHiderAnswerAlerts.map((q) => q.id), contains(q2Id));

      seeker.dispose();
      hider.dispose();
    });

    test('autoAnswerDistrictMatching evaluates Seeker and Hider GPS automatically',
        () async {
      final controller = GameController(
        locationService: _FakeLocationService(),
      );
      await controller.initialize();
      controller.setDebugDisableQuestionWait(true);
      await controller.updateLobbyConfig(enabled: true, roomCode: 'JET-DIST');

      await controller.setStationsAndDistrictsForTest(
        districts: const [
          DistrictBoundary(
            id: 'd1',
            name: 'Südviertel',
            points: [
              GeoPoint(51.43, 7.00),
              GeoPoint(51.43, 7.03),
              GeoPoint(51.45, 7.03),
              GeoPoint(51.45, 7.00),
            ],
          ),
          DistrictBoundary(
            id: 'd2',
            name: 'Rüttenscheid',
            points: [
              GeoPoint(51.41, 7.00),
              GeoPoint(51.41, 7.03),
              GeoPoint(51.43, 7.03),
              GeoPoint(51.43, 7.00),
            ],
          ),
        ],
      );

      await controller.setGroupGpsManual(
        team: PlayerRole.seeker,
        location: const GeoPoint(51.44, 7.015),
      );
      await controller.setGroupGpsManual(
        team: PlayerRole.hider,
        location: const GeoPoint(51.445, 7.02),
      );

      final sameEval = await controller.autoAnswerDistrictMatching(
        seekerPosition: const GeoPoint(51.44, 7.015),
      );
      expect(sameEval, isNotNull);
      expect(sameEval!.isSame, isTrue);
      expect(sameEval.seekerDistrict.name, 'Südviertel');

      await controller.setGroupGpsManual(
        team: PlayerRole.hider,
        location: const GeoPoint(51.42, 7.015),
      );
      final diffEval = await controller.autoAnswerDistrictMatching(
        seekerPosition: const GeoPoint(51.44, 7.015),
      );
      expect(diffEval, isNotNull);
      expect(diffEval!.isSame, isFalse);
      expect(diffEval.hiderDistrict?.name, 'Rüttenscheid');

      controller.dispose();
    });

    test(
        'autoAnswerStationNameLengthMatching evaluates nearest station length, clips area, and round-trips JSON',
        () async {
      final controller = GameController(
        locationService: _FakeLocationService(),
      );
      await controller.initialize();
      await controller.setPresetCircleGameArea(
        const GeoPoint(47.39, 8.53),
        10000,
      );
      await controller.setStationSourceMode(StationSourceMode.custom);
      await controller.importCustomStationsFromText(
        'Zurich HB, 47.3779, 8.5402\n'
        'Alt-Stett, 47.3915, 8.4889\n'
        'Oerlikon, 47.4115, 8.5441',
      );
      await controller.completeSetup();
      controller.setDebugDisableQuestionWait(true);
      await controller.updateLobbyConfig(enabled: true, roomCode: 'JET-STNL');

      await controller.setGroupGpsManual(
        team: PlayerRole.seeker,
        location: const GeoPoint(47.3780, 8.5405), // nearest: Zurich HB (9)
      );
      await controller.setGroupGpsManual(
        team: PlayerRole.hider,
        location: const GeoPoint(47.3914, 8.4890), // nearest: Alt-Stett (9)
      );

      final sameEval = await controller.autoAnswerStationNameLengthMatching(
        seekerPosition: const GeoPoint(47.3780, 8.5405),
      );
      expect(sameEval, isNotNull);
      expect(sameEval!.isSame, isTrue);
      expect(sameEval.seekerStationName, 'Zurich HB');
      expect(sameEval.seekerLength, 9);

      final q = controller.activeGame.questions.single as MatchingQuestion;
      expect(q.isStationNameLength, isTrue);
      expect(q.targetStationNameLength, 9);
      expect(q.title, 'Matching: Station Name Length (9)');
      expect(
        MatchingQuestion(
          id: 'md1',
          createdAt: DateTime(2026),
          isActive: true,
          seekerPosition: const GeoPoint(51.45, 7.0),
          landmarks: const [],
          category: MeasuringCategory.custom,
          districtName: 'Frohnhausen',
          isSame: true,
        ).title,
        'Matching: District (Frohnhausen)',
      );
      expect(
        MatchingQuestion(
          id: 'ml1',
          createdAt: DateTime(2026),
          isActive: true,
          seekerPosition: const GeoPoint(51.45, 7.0),
          category: MeasuringCategory.hospital,
          landmarks: const [GeoPoint(51.45, 7.0)],
          landmarkNames: const ['Alfried Krupp Hospital'],
          isSame: true,
        ).title,
        'Matching: Hospital (Alfried Krupp Hospital)',
      );
      expect(
        controller.nextQuestionCostMultiplier(
          TrackedQuestion.stationNameLengthMatchingCostKey(),
        ),
        2,
      );

      // JSON round-trip preserves station name length metadata
      final decoded = TrackedQuestion.fromJson(q.toJson()) as MatchingQuestion;
      expect(decoded.isStationNameLength, isTrue);
      expect(decoded.landmarkNames, q.landmarkNames);
      expect(decoded.targetStationNameLength, 9);

      // Oerlikon (length 8) is eliminated while Zurich HB & Alt-Stett (length 9) remain valid
      final oerlikon = controller.activeStations
          .firstWhere((s) => s.name == 'Oerlikon');
      final altStett = controller.activeStations
          .firstWhere((s) => s.name == 'Alt-Stett');
      expect(controller.isStationInValidRegion(oerlikon), isFalse);
      expect(controller.isStationInValidRegion(altStett), isTrue);
      // Same -> everything outside 9-letter stations' hiding zones (including Oerlikon) is eliminated
      expect(
        MapGeometryEngine.isPointInValidRegion(
          GeoMath.destinationPoint(oerlikon.location, 800, 0),
          controller.analysis,
        ),
        isFalse,
      );

      // Station Name Length continues evaluating against the Hider's closest station (GPS)
      await controller.setHidingStation(altStett.location);
      await controller.setGroupGpsManual(
        team: PlayerRole.hider,
        location: oerlikon.location,
      );
      final gpsClosestEval = await controller.autoAnswerStationNameLengthMatching(
        seekerPosition: const GeoPoint(47.3780, 8.5405),
      );
      expect(gpsClosestEval, isNotNull);
      expect(gpsClosestEval!.hiderStationName, 'Oerlikon');
      expect(gpsClosestEval.hiderLength, 8);
      expect(gpsClosestEval.isSame, isFalse);

      controller.dispose();
    });

    test(
        'autoAnswerTentacles evaluates in-range place name vs Not in range, scales Draw 4 Keep 2 cost, and round-trips JSON',
        () async {
      final controller = GameController(
        locationService: _FakeLocationService(),
      );
      await controller.initialize();
      await controller.setGameSize(GameSize.medium);
      await controller.setPresetCircleGameArea(
        const GeoPoint(47.3769, 8.5417),
        10000,
      );
      await controller.completeSetup();
      controller.setDebugDisableQuestionWait(true);
      await controller.updateLobbyConfig(enabled: true, roomCode: 'JET-TENT');

      const seeker = GeoPoint(47.3769, 8.5417);
      const candidates = [
        LandmarkPin(name: 'Kunsthaus', location: GeoPoint(47.3703, 8.5482)),
        LandmarkPin(name: 'Landesmuseum', location: GeoPoint(47.3790, 8.5407)),
      ];

      // 1. Hider in range near Landesmuseum
      await controller.setGroupGpsManual(
        team: PlayerRole.hider,
        location: const GeoPoint(47.3792, 8.5405),
      );
      final hitEval = await controller.autoAnswerTentacles(
        seekerPosition: seeker,
        category: TentacleCategory.museums,
        inRangeCandidates: candidates,
      );
      expect(hitEval, isNotNull);
      expect(hitEval!.isInRange, isTrue);
      expect(hitEval.matchedName, 'Landesmuseum');

      final q1 = controller.activeGame.questions.single as TentacleQuestion;
      expect(q1.answerLabel, 'Landesmuseum');
      expect(
        controller.formatQuestionCost(
          QuestionType.tentacles,
          controller.questionCostMultiplierAt(0),
        ),
        'Draw 4, Keep 2',
      );
      expect(
        controller.formatQuestionCost(
          QuestionType.tentacles,
          controller.nextQuestionCostMultiplier(q1.costKey),
        ),
        'Draw 8, Keep 4 (2x)',
      );

      // JSON round-trip
      final decoded = TrackedQuestion.fromJson(q1.toJson()) as TentacleQuestion;
      expect(decoded.answerLabel, 'Landesmuseum');
      expect(decoded.category, TentacleCategory.museums);
      expect(decoded.candidateNames, ['Kunsthaus', 'Landesmuseum']);

      // 2. Hider moves outside 1.6 km -> Not in range
      await controller.setGroupGpsManual(
        team: PlayerRole.hider,
        location: const GeoPoint(47.4115, 8.5441),
      );
      final missEval = await controller.autoAnswerTentacles(
        seekerPosition: seeker,
        category: TentacleCategory.museums,
        inRangeCandidates: candidates,
      );
      expect(missEval, isNotNull);
      expect(missEval!.isInRange, isFalse);
      final q2 = controller.activeGame.questions.last as TentacleQuestion;
      expect(q2.answerLabel, 'Not in range');

      controller.dispose();
    });

    test('Lobby syncs multi-player team rosters, identifies 1st Hider, and broadcasts Host Start Game',
        () async {
      final roomMessages = <String>[];
      final client = MockClient((req) async {
        if (req.method == 'POST') {
          roomMessages.add(req.body);
          return http.Response('{"id":"m${roomMessages.length}"}', 200);
        }
        final ndjson = roomMessages
            .asMap()
            .entries
            .map(
              (e) => jsonEncode({
                'event': 'message',
                'time': 9000 + e.key,
                'message': e.value,
              }),
            )
            .join('\n');
        return http.Response(ndjson, 200);
      });

      final host = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await host.initialize();
      await host.setPresetCircleGameArea(const GeoPoint(47.3769, 8.5417), 8000);
      await host.setStationSourceMode(StationSourceMode.custom);
      await host.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
      await host.updateLobbyConfig(playerName: 'Alice');
      await host.setRole(PlayerRole.hider);
      await host.finishHostSetupAndOpenLobby(
        roomCode: 'JET-ROST',
        publishSetup: false,
      );
      await host.publishGameSetupToLobby();
      await host.publishLobbyPresence(force: true);

      // Simulate separate phone storage for Guest 1 (Bob)
      _resetMockPrefsForLegacyNtfy();
      final guestHider = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await guestHider.initialize();
      await guestHider.updateLobbyConfig(playerName: 'Bob');
      await guestHider.setRole(PlayerRole.hider);
      final joinBob = await guestHider.joinLobbyAndPullSetup('JET-ROST');
      expect(joinBob.isSuccess, isTrue);
      expect(guestHider.phase, GamePhase.lobby);

      // Simulate separate phone storage for Guest 2 (Cara)
      _resetMockPrefsForLegacyNtfy();
      final guestSeeker = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await guestSeeker.initialize();
      await guestSeeker.updateLobbyConfig(playerName: 'Cara');
      await guestSeeker.setRole(PlayerRole.seeker);
      final joinCara = await guestSeeker.joinLobbyAndPullSetup('JET-ROST');
      expect(joinCara.isSuccess, isTrue);
      expect(guestSeeker.phase, GamePhase.lobby);

      // Sync all devices so everyone sees the full 3-player team roster
      await host.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      await guestHider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      await guestSeeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);

      expect(host.hiderPlayers.map((p) => p.name).toList(), ['Alice', 'Bob']);
      expect(host.seekerPlayers.map((p) => p.name).toList(), ['Cara']);
      expect(host.leadHider?.name, 'Alice');
      expect(host.isLeadHider, isTrue);
      expect(guestHider.isLeadHider, isFalse);

      // Non-host player updates their name via updateLobbyConfig (without
      // pressing Submit) -> next sync automatically publishes updated name to Host & peers
      await guestHider.updateLobbyConfig(playerName: 'Bobby');
      await guestHider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      await host.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      await guestSeeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(host.hiderPlayers.map((p) => p.name).toList(), ['Alice', 'Bobby']);
      expect(
        guestSeeker.hiderPlayers.map((p) => p.name).toList(),
        ['Alice', 'Bobby'],
      );
      await guestHider.updateLobbyConfig(playerName: 'Bob');
      await guestHider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      await host.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);

      // Debug Mode is host-only and syncs to all players when enabled
      expect(host.isDebugModeEnabled, isFalse);
      expect(guestHider.isDebugModeEnabled, isFalse);
      final guestDbgAttempt = await guestHider.setLobbyDebugMode(true);
      expect(guestDbgAttempt.isSuccess, isFalse);
      expect(guestHider.isDebugModeEnabled, isFalse);

      final hostDbgRes = await host.setLobbyDebugMode(true);
      expect(hostDbgRes.isSuccess, isTrue);
      expect(host.isDebugModeEnabled, isTrue);
      await guestHider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      await guestSeeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(guestHider.isDebugModeEnabled, isTrue);
      expect(guestSeeker.isDebugModeEnabled, isTrue);

      // Host starts game -> all devices enter hiding timer phase and teams + names lock;
      // round timer remains paused at 00:00 until hiding countdown finishes.
      expect(host.isPlayerNameLocked, isFalse);
      final startRes = await host.startGameFromLobby();
      expect(startRes.isSuccess, isTrue);
      expect(host.phase, GamePhase.hiding);
      expect(host.activeGame.hidingTimer.isRunning, isTrue);
      expect(host.isRoundTimerRunning, isFalse);
      expect(host.effectiveRunElapsedSeconds, 0);
      expect(host.isTeamsLocked, isTrue);
      expect(host.isPlayerNameLocked, isTrue);
      expect(host.isRoomCodeLocked, isTrue);
      await host.updateLobbyConfig(playerName: 'ChangedAlice');
      expect(host.lobby.playerName, 'Alice');
      final lockedCodeRes = await host.changeHostRoomCode('9999');
      expect(lockedCodeRes.isSuccess, isFalse);
      expect(host.lobby.roomCode, 'ROST');

      await guestHider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      await guestSeeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(guestHider.phase, GamePhase.hiding);
      expect(guestHider.activeGame.hidingTimer.isRunning, isTrue);
      expect(guestHider.isRoundTimerRunning, isFalse);
      expect(guestSeeker.phase, GamePhase.hiding);
      expect(guestSeeker.activeGame.hidingTimer.isRunning, isTrue);
      expect(guestSeeker.isRoundTimerRunning, isFalse);
      expect(guestSeeker.isPlayerNameLocked, isTrue);
      expect(guestSeeker.leadHider?.name, 'Alice');

      // Teams cannot be changed after game starts
      await guestSeeker.setRole(PlayerRole.hider);
      expect(guestSeeker.activeGame.role, PlayerRole.seeker);

      // Once hiding timer completes, devices advance to selectingZone and round timer begins
      await host.completeHidingTimerNow();
      await guestHider.completeHidingTimerNow();
      await guestSeeker.completeHidingTimerNow();
      expect(host.phase, GamePhase.selectingZone);
      expect(host.isRoundTimerRunning, isTrue);
      expect(guestHider.phase, GamePhase.selectingZone);
      expect(guestHider.isRoundTimerRunning, isTrue);
      expect(guestSeeker.phase, GamePhase.selectingZone);
      expect(guestSeeker.isRoundTimerRunning, isTrue);

      // Non-lead hider and seeker cannot confirm the hiding zone
      final bobAttempt = await guestHider.confirmHidingZoneAndStartPlaying(
        station: const GeoPoint(47.3779, 8.5402),
      );
      expect(bobAttempt.isSuccess, isFalse);
      final caraAttempt = await guestSeeker.confirmHidingZoneAndStartPlaying(
        station: const GeoPoint(47.3779, 8.5402),
      );
      expect(caraAttempt.isSuccess, isFalse);

      // 1st Hider (Alice) confirms zone -> everyone enters playing, zone stays secret from Seekers
      const chosenZone = GeoPoint(47.3779, 8.5402);
      final confirmRes =
          await host.confirmHidingZoneAndStartPlaying(station: chosenZone);
      expect(confirmRes.isSuccess, isTrue);
      expect(host.phase, GamePhase.playing);
      expect(host.activeGame.hidingStation, chosenZone);

      await guestHider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      await guestSeeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(guestHider.phase, GamePhase.playing);
      expect(guestHider.activeGame.hidingStation, chosenZone);
      expect(guestSeeker.phase, GamePhase.playing);
      expect(guestSeeker.activeGame.hidingStation, isNull);

      // Add a question and curse in Round 1, then verify Seeker cannot trigger Round Over
      await guestSeeker.addRadarQuestion(
        center: const GeoPoint(47.3769, 8.5417),
        radiusMeters: 2000,
        isHit: true,
      );
      await host.addCardFromCatalog(CardCatalog.curses.first);
      // Hiders cannot clear curses (only Seekers can)
      await host.clearCurse(host.activeGame.activeCurses.single.id);
      expect(host.activeGame.activeCurses.length, 1);

      final seekerEndAttempt = await guestSeeker.endRoundAndPrepareNextRound();
      expect(seekerEndAttempt.isSuccess, isFalse);
      expect(guestSeeker.phase, GamePhase.playing);

      // Hider triggers Round Over -> Round 2 Lobby, round-robin rotation preserving 2 Hiders
      final endRes = await host.endRoundAndPrepareNextRound();
      expect(endRes.isSuccess, isTrue);
      expect(host.phase, GamePhase.lobby);
      expect(host.roundNumber, 2);
      expect(host.isSetupLocked, isTrue);
      expect(host.isTeamsLocked, isFalse);
      expect(host.isPlayerNameLocked, isTrue);
      expect(host.isRoomCodeLocked, isTrue);
      await host.updateLobbyConfig(playerName: 'NewNameIgnored');
      expect(host.lobby.playerName, 'Alice');
      final r2CodeRes = await host.changeHostRoomCode('8888');
      expect(r2CodeRes.isSuccess, isFalse);
      expect(host.lobby.roomCode, 'ROST');
      expect(host.isRoundTimerRunning, isFalse);
      expect(host.effectiveRunElapsedSeconds, 0);
      expect(host.roundHistory.length, 1);
      expect(host.roundHistory.single.roundNumber, 1);
      expect(host.roundHistory.single.hiderTeamNames, ['Alice', 'Bob']);
      expect(host.roundHistory.single.durationSeconds, greaterThanOrEqualTo(0));
      expect(host.activeGame.questions, isEmpty);
      expect(host.activeGame.cards, isEmpty);
      expect(host.activeGame.hidingStation, isNull);
      expect(host.hiderPlayers.map((p) => p.name).toList(), ['Cara', 'Alice']);
      expect(host.seekerPlayers.map((p) => p.name).toList(), ['Bob']);
      expect(host.leadHider?.name, 'Cara');

      // Guests sync -> automatically move to Round 2 Lobby with rotated roles & cleared state
      await guestHider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      await guestSeeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);

      expect(guestSeeker.phase, GamePhase.lobby);
      expect(guestSeeker.roundNumber, 2);
      expect(guestSeeker.activeGame.role, PlayerRole.hider);
      expect(guestSeeker.isLeadHider, isTrue);
      expect(guestSeeker.isRoundTimerRunning, isFalse);
      expect(guestSeeker.isPlayerNameLocked, isTrue);
      expect(guestSeeker.roundHistory.length, 1);
      expect(guestSeeker.roundHistory.single.hiderTeamNames, ['Alice', 'Bob']);
      expect(guestSeeker.activeGame.questions, isEmpty);
      expect(guestSeeker.activeGame.cards, isEmpty);

      expect(guestHider.phase, GamePhase.lobby);
      expect(guestHider.roundNumber, 2);
      expect(guestHider.activeGame.role, PlayerRole.seeker);
      expect(guestHider.isLeadHider, isFalse);
      expect(guestHider.isRoundTimerRunning, isFalse);
      expect(guestHider.roundHistory.length, 1);
      expect(guestHider.activeGame.hidingStation, isNull);
      expect(JetLagGame.formatRoundDuration(0), '00:00');
      expect(JetLagGame.formatRoundDuration(65), '01:05');
      expect(JetLagGame.formatRoundDuration(3661), '1:01:01');
      expect(
        JetLagGame.formatRoundDuration(0, alwaysIncludeHours: true),
        '00:00:00',
      );
      expect(
        JetLagGame.formatRoundDuration(65, alwaysIncludeHours: true),
        '00:01:05',
      );
      expect(
        JetLagGame.formatRoundDuration(3661, alwaysIncludeHours: true),
        '01:01:01',
      );

      host.dispose();
      guestHider.dispose();
      guestSeeker.dispose();
    });

    test('GameLobbyState.rotateTeamsRoundRobin preserves Hider team size across full cycles',
        () {
      LobbyPlayer p(String id, String name, PlayerRole role) => LobbyPlayer(
            id: id,
            name: name,
            role: role,
          );

      // 3 players, 1 Hider -> A -> B -> C -> A
      var r = [
        p('1', 'A', PlayerRole.hider),
        p('2', 'B', PlayerRole.seeker),
        p('3', 'C', PlayerRole.seeker),
      ];
      r = GameLobbyState.rotateTeamsRoundRobin(r);
      expect(r.where((x) => x.role == PlayerRole.hider).map((x) => x.name), ['B']);
      r = GameLobbyState.rotateTeamsRoundRobin(r);
      expect(r.where((x) => x.role == PlayerRole.hider).map((x) => x.name), ['C']);
      r = GameLobbyState.rotateTeamsRoundRobin(r);
      expect(r.where((x) => x.role == PlayerRole.hider).map((x) => x.name), ['A']);

      // 5 players, 2 Hiders -> [A, B] -> [C, D] -> [E, A] -> [B, C]
      var five = [
        p('1', 'A', PlayerRole.hider),
        p('2', 'B', PlayerRole.hider),
        p('3', 'C', PlayerRole.seeker),
        p('4', 'D', PlayerRole.seeker),
        p('5', 'E', PlayerRole.seeker),
      ];
      five = GameLobbyState.rotateTeamsRoundRobin(five);
      expect(
        five.where((x) => x.role == PlayerRole.hider).map((x) => x.name),
        ['C', 'D'],
      );
      five = GameLobbyState.rotateTeamsRoundRobin(five);
      expect(
        five.where((x) => x.role == PlayerRole.hider).map((x) => x.name),
        ['E', 'A'],
      );
      five = GameLobbyState.rotateTeamsRoundRobin(five);
      expect(
        five.where((x) => x.role == PlayerRole.hider).map((x) => x.name),
        ['B', 'C'],
      );
    });

    test('stale start_game and hiding_timer_aborted events never overwrite a Seeker into Hiders',
        () async {
      final roomMessages = <String>[];
      final client = MockClient((req) async {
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
                'time': 50000 + e.key,
                'message': e.value,
              }),
            )
            .join('\n');
        return http.Response(ndjson, 200);
      });

      final host = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await host.initialize();
      await host.setStationSourceMode(StationSourceMode.custom);
      await host.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
      await host.setRole(PlayerRole.hider);
      await host.updateLobbyConfig(playerName: 'Alice');
      await host.finishHostSetupAndOpenLobby(roomCode: 'JET-TEAM');

      _resetMockPrefsForLegacyNtfy();
      final guest = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await guest.initialize();
      await guest.setRole(PlayerRole.seeker);
      await guest.updateLobbyConfig(playerName: 'Bob');
      await guest.joinLobbyAndPullSetup('JET-TEAM');

      // Inject a stale start_game event from Host that mistakenly lists Bob as Hider,
      // followed by a hiding_timer_aborted event that also carries stale players.
      roomMessages.add(
        jsonEncode(
          LobbyControlEvent(
            action: 'start_game',
            phase: GamePhase.hiding,
            roundNumber: 1,
            ts: DateTime.now().millisecondsSinceEpoch + 1000,
            eventId: 'evt-start-stale',
            senderId: host.localPlayerId,
            players: [
              LobbyPlayer(
                id: host.localPlayerId,
                name: 'Alice',
                role: PlayerRole.hider,
                isHost: true,
              ),
              LobbyPlayer(
                id: guest.localPlayerId,
                name: 'Bob',
                role: PlayerRole.hider, // Stale! Bob is actually Seeker
              ),
            ],
            hidingEndsAtEpochMs:
                DateTime.now().millisecondsSinceEpoch + 600000,
          ).toJson(),
        ),
      );
      roomMessages.add(
        jsonEncode(
          LobbyControlEvent(
            action: 'hiding_timer_aborted',
            phase: GamePhase.selectingZone,
            roundNumber: 1,
            ts: DateTime.now().millisecondsSinceEpoch + 2000,
            eventId: 'evt-skip-stale',
            senderId: host.localPlayerId,
            players: [
              LobbyPlayer(
                id: host.localPlayerId,
                name: 'Alice',
                role: PlayerRole.hider,
                isHost: true,
              ),
              LobbyPlayer(
                id: guest.localPlayerId,
                name: 'Bob',
                role: PlayerRole.hider, // Stale!
              ),
            ],
          ).toJson(),
        ),
      );

      await guest.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);

      // Guest advances to selectingZone, stays Seeker, and is NOT put in Hider team.
      expect(guest.phase, GamePhase.selectingZone);
      expect(guest.activeGame.role, PlayerRole.seeker);
      expect(guest.isLeadHider, isFalse);
      expect(guest.hiderPlayers.map((p) => p.name).toList(), ['Alice']);
      expect(guest.seekerPlayers.map((p) => p.name).toList(), ['Bob']);

      host.dispose();
      guest.dispose();
    });

    test('control events apply reliably even when sender clock is behind receiver clock',
        () async {
      final roomMessages = <String>[];
      final client = MockClient((req) async {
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
                'time': 70000 + e.key,
                'message': e.value,
              }),
            )
            .join('\n');
        return http.Response(ndjson, 200);
      });

      final host = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await host.initialize();
      await host.setStationSourceMode(StationSourceMode.custom);
      await host.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
      await host.setRole(PlayerRole.hider);
      await host.updateLobbyConfig(playerName: 'HostA');
      await host.finishHostSetupAndOpenLobby(roomCode: 'JET-SKEW');

      _resetMockPrefsForLegacyNtfy();
      final guest = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await guest.initialize();
      await guest.setRole(PlayerRole.seeker);
      await guest.updateLobbyConfig(playerName: 'GuestB');
      await guest.joinLobbyAndPullSetup('JET-SKEW');

      // Phone A starts game with a clock 60 seconds AHEAD of Phone B.
      final futureTs = DateTime.now().millisecondsSinceEpoch + 60000;
      roomMessages.add(
        jsonEncode(
          LobbyControlEvent(
            action: 'start_game',
            phase: GamePhase.hiding,
            roundNumber: 1,
            ts: futureTs,
            eventId: 'evt-skew-start',
            senderId: host.localPlayerId,
            hidingEndsAtEpochMs: futureTs + 600000,
          ).toJson(),
        ),
      );
      await guest.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(guest.phase, GamePhase.hiding);

      // Phone B (clock 60 seconds BEHIND) skips the hiding timer -> ts < futureTs!
      final earlierTs = futureTs - 60000;
      roomMessages.add(
        jsonEncode(
          LobbyControlEvent(
            action: 'hiding_timer_aborted',
            phase: GamePhase.selectingZone,
            roundNumber: 1,
            ts: earlierTs,
            eventId: 'evt-skew-skip',
            senderId: host.localPlayerId,
          ).toJson(),
        ),
      );
      await guest.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(guest.phase, GamePhase.selectingZone);

      // Lead Hider selects a zone with an even earlier skewed clock -> still applies!
      roomMessages.add(
        jsonEncode(
          LobbyControlEvent(
            action: 'zone_selected',
            phase: GamePhase.playing,
            roundNumber: 1,
            ts: earlierTs - 5000,
            eventId: 'evt-skew-zone',
            senderId: host.localPlayerId,
            hidingStation: const GeoPoint(47.3769, 8.5417),
          ).toJson(),
        ),
      );
      await guest.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(guest.phase, GamePhase.playing);
      // Secret hiding station remains hidden from Seeker
      expect(guest.activeGame.hidingStation, isNull);
      expect(guest.activeGame.role, PlayerRole.seeker);

      host.dispose();
      guest.dispose();
    });

    test('allows sending questions without Hider GPS, holds after 5-min timer, and resolves once Hider GPS arrives',
        () async {
      final roomMessages = <String>[];
      final client = MockClient((req) async {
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
                'time': 80000 + e.key,
                'message': e.value,
              }),
            )
            .join('\n');
        return http.Response(ndjson, 200);
      });

      final hider = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await hider.initialize();
      await hider.setPresetCircleGameArea(
        const GeoPoint(47.3769, 8.5417),
        10000,
      );
      await hider.setStationSourceMode(StationSourceMode.custom);
      await hider.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
      await hider.setRole(PlayerRole.hider);
      await hider.hostLobby(roomCode: 'JET-NGPS');

      _resetMockPrefsForLegacyNtfy();
      final seeker = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await seeker.initialize();
      await seeker.setRole(PlayerRole.seeker);
      await seeker.joinLobbyAndPullSetup('JET-NGPS');
      await seeker.setGroupGpsManual(
        team: PlayerRole.seeker,
        location: const GeoPoint(47.3800, 8.5450),
      );

      // Confirm Hider GPS is missing on both devices
      expect(seeker.effectiveHiderGroupLocation, isNull);
      expect(hider.effectiveHiderGroupLocation, isNull);
      final initialArea = seeker.analysis.remainingAreaSqKm;

      // 1. Seeker can still send a Radar question even without Hider GPS
      final res = await seeker.autoAnswerRadar(
        center: const GeoPoint(47.3769, 8.5417),
        radiusMeters: 2000,
      );
      expect(res, isNull);
      expect(seeker.activeGame.questions.length, 1);
      final q1 = seeker.activeGame.questions.single;
      expect(q1.isAwaitingHiderGps, isTrue);
      expect(q1.isWaitingForAnswer, isTrue);
      expect(q1.isAnswerRevealed, isFalse);
      expect(q1.isHeldForMissingGps, isFalse);
      expect(seeker.isQuestionWaitActive, isTrue);
      expect(seeker.analysis.remainingAreaSqKm, closeTo(initialArea, 0.5));

      // 2. Timer runs out while Hider GPS is STILL missing -> question is HELD
      await seeker.revealPendingQuestionAnswersNow();
      final heldQ = seeker.activeGame.questions.single;
      expect(heldQ.isAwaitingHiderGps, isTrue);
      expect(heldQ.isHeldForMissingGps, isTrue);
      expect(heldQ.isWaitingForAnswer, isTrue);
      expect(heldQ.isAnswerRevealed, isFalse);
      expect(seeker.hasQuestionHeldForGps, isTrue);
      expect(seeker.isQuestionWaitActive, isFalse);
      // Area is STILL not narrowed until Hider GPS evaluates the true answer
      expect(seeker.analysis.remainingAreaSqKm, closeTo(initialArea, 0.5));

      // 3. Hider pulls the held question, then enables GPS inside the 2km radar
      await hider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(hider.activeGame.questions.single.isHeldForMissingGps, isTrue);

      await hider.setGroupGpsManual(
        team: PlayerRole.hider,
        location: const GeoPoint(47.3775, 8.5420),
        publishIfLive: true,
      );

      // Held question auto-evaluates & reveals immediately on Hider (YES / Inside)
      final hiderResolved = hider.activeGame.questions.single as RadarQuestion;
      expect(hiderResolved.isAwaitingHiderGps, isFalse);
      expect(hiderResolved.isAnswerRevealed, isTrue);
      expect(hiderResolved.isHit, isTrue);

      // Seeker syncs and receives the evaluated answer & narrowed map area
      await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      final seekerResolved =
          seeker.activeGame.questions.single as RadarQuestion;
      expect(seekerResolved.isAwaitingHiderGps, isFalse);
      expect(seekerResolved.isAnswerRevealed, isTrue);
      expect(seekerResolved.isHit, isTrue);
      expect(seeker.hasQuestionHeldForGps, isFalse);
      expect(seeker.analysis.remainingAreaSqKm, lessThan(20));

      hider.dispose();
      seeker.dispose();
    });

    test('generates unguessable room codes and auto-publishes/migrates guests when Host changes room code',
        () async {
      for (var i = 0; i < 10; i++) {
        final code = LobbySyncService.generateRoomCode();
        expect(RegExp(r'^[A-HJ-NP-Z2-9]{10}$').hasMatch(code), isTrue);
        expect(code.startsWith('JET-'), isFalse);
        expect(
          RegExp(r'^jetlag-hs-[a-z0-9]{10,}$')
              .hasMatch(LobbySyncService.topicForRoom(code)),
          isTrue,
        );
      }
      expect(LobbySyncService.normalizeRoomCode('JET-4821'), '4821');
      expect(LobbySyncService.normalizeRoomCode(' 4821 '), '4821');

      final topics = <String, List<String>>{};
      final client = MockClient((req) async {
        final topic = req.url.pathSegments.first;
        final list = topics.putIfAbsent(topic, () => <String>[]);
        if (req.method == 'POST') {
          list.add(req.body);
          return http.Response('{"id":"ok"}', 200);
        }
        final ndjson = list
            .asMap()
            .entries
            .map(
              (e) => jsonEncode({
                'event': 'message',
                'time': 90000 + e.key,
                'message': e.value,
              }),
            )
            .join('\n');
        return http.Response(ndjson, 200);
      });

      final host = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await host.initialize();
      await host.setStationSourceMode(StationSourceMode.custom);
      await host.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
      await host.setRole(PlayerRole.hider);
      await host.finishHostSetupAndOpenLobby(
        roomCode: '1234',
        publishSetup: false,
      );
      await host.publishGameSetupToLobby();
      expect(host.lobby.roomCode, '1234');

      _resetMockPrefsForLegacyNtfy();
      final guest = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await guest.initialize();
      await guest.setRole(PlayerRole.seeker);
      final joined = await guest.joinLobbyAndPullSetup('1234');
      expect(joined.isSuccess, isTrue);
      expect(guest.lobby.roomCode, '1234');

      // Host changes room code -> notifies old room & auto-publishes setup on new room
      final changeRes = await host.changeHostRoomCode('5678');
      expect(changeRes.isSuccess, isTrue);
      expect(host.lobby.roomCode, '5678');

      // Connected guest syncs on old room -> automatically migrates to 5678
      await guest.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(guest.lobby.roomCode, '5678');

      // A newly joining player can pull the auto-published setup directly from 5678
      _resetMockPrefsForLegacyNtfy();
      final lateGuest = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await lateGuest.initialize();
      final lateJoin = await lateGuest.joinLobbyAndPullSetup('5678');
      expect(lateJoin.isSuccess, isTrue);
      expect(lateGuest.activeGame.activeStations.length, 1);

      host.dispose();
      guest.dispose();
      lateGuest.dispose();
    });

    test('GPS arriving during 5-min timer does not answer early and evaluates from Hider position when answered or expired',
        () async {
      final roomMessages = <String>[];
      final client = MockClient((req) async {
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
                'time': 95000 + e.key,
                'message': e.value,
              }),
            )
            .join('\n');
        return http.Response(ndjson, 200);
      });

      final hider = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await hider.initialize();
      await hider.setPresetCircleGameArea(
        const GeoPoint(47.3769, 8.5417),
        10000,
      );
      await hider.setStationSourceMode(StationSourceMode.custom);
      await hider.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
      await hider.setRole(PlayerRole.hider);
      await hider.hostLobby(roomCode: '4321');

      _resetMockPrefsForLegacyNtfy();
      final seeker = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await seeker.initialize();
      await seeker.setRole(PlayerRole.seeker);
      await seeker.joinLobbyAndPullSetup('4321');

      // 1. Seeker asks a 1 km Radar while Hider GPS is missing
      await seeker.autoAnswerRadar(
        center: const GeoPoint(47.3769, 8.5417),
        radiusMeters: 1000,
      );
      await hider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(hider.activeGame.questions.single.isWaitingForAnswer, isTrue);
      expect(hider.activeGame.questions.single.isAwaitingHiderGps, isTrue);

      // 2. Hider GPS arrives DURING the 5-min timer (initially INSIDE 1 km circle)
      await hider.setGroupGpsManual(
        team: PlayerRole.hider,
        location: const GeoPoint(47.3772, 8.5420),
        publishIfLive: true,
      );
      // Must NOT auto-answer early while timer is still running!
      expect(hider.activeGame.questions.single.isWaitingForAnswer, isTrue);
      expect(hider.activeGame.questions.single.isAnswerRevealed, isFalse);
      expect(
        hider.livePendingAnswerLabel(hider.activeGame.questions.single),
        'YES (Inside)',
      );

      // 3. Hider moves OUTSIDE the 1 km circle before the timer runs out
      await hider.setGroupGpsManual(
        team: PlayerRole.hider,
        location: const GeoPoint(47.4100, 8.5417), // ~3.68 km away -> Outside
        publishIfLive: true,
      );
      expect(hider.activeGame.questions.single.isAnswerRevealed, isFalse);
      expect(
        hider.livePendingAnswerLabel(hider.activeGame.questions.single),
        'NO (Outside)',
      );

      // 4. 5-min timer runs out -> evaluates automatically from the Hider's NEW position!
      await hider.revealPendingQuestionAnswersNow();
      final answered = hider.activeGame.questions.single as RadarQuestion;
      expect(answered.isAnswerRevealed, isTrue);
      expect(answered.isAwaitingHiderGps, isFalse);
      expect(answered.isHit, isFalse);

      // Seeker syncs and receives NO (Outside)
      await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      final seekerQ = seeker.activeGame.questions.single as RadarQuestion;
      expect(seekerQ.isAnswerRevealed, isTrue);
      expect(seekerQ.isHit, isFalse);

      hider.dispose();
      seeker.dispose();
    });

    test('Hider cannot delete questions and can toggle pending question preview using live Hider GPS',
        () async {
      final controller = GameController(locationService: _FakeLocationService());
      await controller.initialize();
      await controller.setPresetCircleGameArea(
        const GeoPoint(47.3769, 8.5417),
        10000,
      );
      await controller.updateLobbyConfig(enabled: true, roomCode: '4999');
      await controller.setRole(PlayerRole.hider);
      await controller.setGroupGpsManual(
        team: PlayerRole.hider,
        location: const GeoPoint(47.3772, 8.5420), // Inside 2 km radar
      );

      final baselineArea = controller.analysis.remainingAreaSqKm;

      // Add a pending 2 km Radar question (5-min timer running)
      await controller.autoAnswerRadar(
        center: const GeoPoint(47.3769, 8.5417),
        radiusMeters: 2000,
      );
      final q = controller.activeGame.questions.single;
      expect(q.isWaitingForAnswer, isTrue);
      expect(controller.analysis.remainingAreaSqKm, closeTo(baselineArea, 0.5));

      // Hider cannot delete, undo, or clear questions
      await controller.removeQuestion(q.id);
      await controller.undoLastQuestion();
      await controller.clearAllQuestions();
      expect(controller.activeGame.questions.length, 1);

      // Hider toggles pending question ON -> preview narrows area to ~2 km circle (HIT)
      await controller.toggleQuestionActive(q.id);
      expect(controller.isPendingQuestionPreviewEnabled(q.id), isTrue);
      final hitPreviewArea = controller.analysis.remainingAreaSqKm;
      expect(hitPreviewArea, lessThan(20));

      // Hider moves OUTSIDE the 2 km circle -> preview recomputes live to MISS (huge area)
      await controller.setGroupGpsManual(
        team: PlayerRole.hider,
        location: const GeoPoint(47.4100, 8.5417), // ~3.7 km away -> Outside
      );
      final missPreviewArea = controller.analysis.remainingAreaSqKm;
      expect(missPreviewArea, greaterThan(200));
      expect(missPreviewArea, lessThan(baselineArea));

      // Hider toggles pending question OFF -> returns to baseline area
      await controller.toggleQuestionActive(q.id);
      expect(controller.isPendingQuestionPreviewEnabled(q.id), isFalse);
      expect(controller.analysis.remainingAreaSqKm, closeTo(baselineArea, 0.5));

      controller.dispose();
    });

    test(
        'live background GPS stream starts during active lobby game, updates group GPS, and stops on round end or mock GPS',
        () async {
      final locService = _StreamingLocationService();
      final mockClient = MockClient((req) async {
        if (req.method == 'POST') {
          return http.Response('{"id":"ok"}', 200);
        }
        return http.Response('', 200);
      });

      final controller = GameController(
        locationService: locService,
        lobbySyncService: LobbySyncService(client: mockClient),
      );
      await controller.initialize();
      await controller.setPresetCircleGameArea(
        const GeoPoint(47.3769, 8.5417),
        8000,
      );
      await controller.hostLobby(roomCode: 'JET-BGLOC');
      // GPS sharing off by default -> no background tracking in lobby or active round
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(controller.isBackgroundTrackingActive, isFalse);

      await controller.completeSetup();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(controller.isBackgroundTrackingActive, isFalse);

      // Turning GPS sharing on starts live background tracking and updates group GPS
      await controller.setGpsSharingEnabled(true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(locService.watchCalls, greaterThanOrEqualTo(1));
      expect(controller.isBackgroundTrackingActive, isTrue);

      // Emitting a background GPS reading updates currentLocation and group GPS
      const moved = GeoPoint(47.3910, 8.5520);
      locService.streamController.add(moved);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(controller.currentLocation, moved);
      expect(controller.effectiveHiderGroupLocation ?? controller.effectiveSeekerGroupLocation, moved);

      // Round over returns to Lobby phase; GPS sharing stays active until turned off or Mock GPS is used
      await controller.setRole(PlayerRole.hider, forceDebug: true);
      await controller.endRoundAndPrepareNextRound();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(controller.isBackgroundTrackingActive, isTrue);

      controller.setMockGpsEnabled(true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(controller.gpsSharingEnabled, isFalse);
      expect(controller.isBackgroundTrackingActive, isFalse);

      // Disabling Mock GPS leaves Live GPS off until toggled back on
      controller.setMockGpsEnabled(false);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(controller.isBackgroundTrackingActive, isFalse);
      await controller.setGpsSharingEnabled(true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(controller.isBackgroundTrackingActive, isTrue);
      await controller.setGpsSharingEnabled(false);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(controller.isBackgroundTrackingActive, isFalse);

      await locService.streamController.close();
      controller.dispose();
    });

    test(
        'autoAnswerMeasuring with City Border evaluates exact border distance and round-trips JSON',
        () async {
      const center = GeoPoint(47.3769, 8.5417);
      final controller = GameController(
        locationService: _FakeLocationService(),
      );
      await controller.initialize();
      await controller.setPresetCircleGameArea(center, 5000);
      controller.setDebugDisableQuestionWait(true);
      await controller.updateLobbyConfig(enabled: true, roomCode: 'JET-BORD');

      // Seeker 3 km from center (~2 km from border), Hider 4.5 km from center (~500 m from border) -> CLOSER
      final seekerPos = GeoMath.destinationPoint(center, 3000, 0);
      final hiderNearBorder = GeoMath.destinationPoint(center, 4500, 1.57);
      await controller.setGroupGpsManual(
        team: PlayerRole.seeker,
        location: seekerPos,
      );
      await controller.setGroupGpsManual(
        team: PlayerRole.hider,
        location: hiderNearBorder,
      );

      final closerEval = await controller.autoAnswerMeasuring(
        seekerPosition: seekerPos,
        landmarks: const [],
        category: MeasuringCategory.border,
      );
      expect(closerEval, isNotNull);
      expect(closerEval!.isCloser, isTrue);
      expect(closerEval.hiderMinMeters, lessThan(closerEval.seekerMinMeters));

      final q = controller.activeGame.questions.single as MeasuringQuestion;
      expect(q.isBorderMeasuring, isTrue);
      expect(q.title, 'Measuring: City Border');
      expect(q.borderPolygons.length, 1);

      // JSON round-trip preserves borderPolygons
      final decoded = TrackedQuestion.fromJson(q.toJson()) as MeasuringQuestion;
      expect(decoded.isBorderMeasuring, isTrue);
      expect(decoded.borderPolygons.single.length, q.borderPolygons.single.length);

      // Move Hider to center (~5 km from border) -> FURTHER
      await controller.setGroupGpsManual(
        team: PlayerRole.hider,
        location: center,
      );
      final furtherEval = await controller.autoAnswerMeasuring(
        seekerPosition: seekerPos,
        landmarks: const [],
        category: MeasuringCategory.border,
      );
      expect(furtherEval, isNotNull);
      expect(furtherEval!.isCloser, isFalse);

      controller.dispose();
    });

    test(
        'autoAnswerMeasuring with Coastline / Major Body of Water evaluates river polyline distance and round-trips JSON',
        () async {
      const center = GeoPoint(47.3769, 8.5417);
      // Horizontal river 2 km north of center
      final riverWest = GeoMath.destinationPoint(
        GeoMath.destinationPoint(center, 2000, 0),
        4000,
        4.71238898,
      );
      final riverEast = GeoMath.destinationPoint(
        GeoMath.destinationPoint(center, 2000, 0),
        4000,
        1.57079633,
      );

      final waterClient = MockClient((req) async {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'elements': [
                {
                  'type': 'way',
                  'id': 501,
                  'tags': {'name': 'River Limmat', 'waterway': 'river'},
                  'geometry': [
                    {'lat': riverWest.latitude, 'lon': riverWest.longitude},
                    {'lat': riverEast.latitude, 'lon': riverEast.longitude},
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
        landmarkService: LandmarkSearchService(client: waterClient),
      );
      await controller.initialize();
      await controller.setPresetCircleGameArea(center, 5000);
      controller.setDebugDisableQuestionWait(true);
      await controller.updateLobbyConfig(enabled: true, roomCode: 'JET-WATR');

      final preloadRes = await controller.preloadLandmarkCategories([
        MeasuringCategory.coastlineOrWater,
      ]);
      expect(preloadRes[MeasuringCategory.coastlineOrWater]?.isSuccess, isTrue);
      expect(controller.activeGame.waterFeatures.single.name, 'River Limmat');

      // Seeker at center (2 km from river), Hider 1.5 km N of center (500 m from river) -> CLOSER
      final hiderNearRiver = GeoMath.destinationPoint(center, 1500, 0);
      await controller.setGroupGpsManual(
        team: PlayerRole.seeker,
        location: center,
      );
      await controller.setGroupGpsManual(
        team: PlayerRole.hider,
        location: hiderNearRiver,
      );

      final closerEval = await controller.autoAnswerMeasuring(
        seekerPosition: center,
        landmarks: const [],
        category: MeasuringCategory.coastlineOrWater,
      );
      expect(closerEval, isNotNull);
      expect(closerEval!.isCloser, isTrue);
      expect(closerEval.hiderMinMeters, closeTo(500, 60));
      expect(closerEval.seekerMinMeters, closeTo(2000, 60));

      final q = controller.activeGame.questions.single as MeasuringQuestion;
      expect(q.isWaterMeasuring, isTrue);
      expect(q.waterPolylines.length, 1);

      // JSON round-trip preserves waterPolylines
      final decoded = TrackedQuestion.fromJson(q.toJson()) as MeasuringQuestion;
      expect(decoded.isWaterMeasuring, isTrue);
      expect(decoded.waterPolylines.single.length, q.waterPolylines.single.length);

      // Move Hider 2 km south of center (4 km from river) -> FURTHER
      await controller.setGroupGpsManual(
        team: PlayerRole.hider,
        location: GeoMath.destinationPoint(center, 2000, 3.14159265),
      );
      final furtherEval = await controller.autoAnswerMeasuring(
        seekerPosition: center,
        landmarks: const [],
        category: MeasuringCategory.coastlineOrWater,
      );
      expect(furtherEval, isNotNull);
      expect(furtherEval!.isCloser, isFalse);

      // GameTransferService round-trip preserves waterFeatures
      final transfer = GameTransferService();
      final encoded = transfer.encodeGame(
        controller.activeGame,
        options: const GameExportOptions.setupTemplate(),
      );
      final imported = transfer.decodeGames(encoded, idGenerator: () => 'w-1');
      expect(imported.isSuccess, isTrue);
      expect(imported.games.single.waterFeatures.length, 1);
      expect(imported.games.single.waterFeatures.single.name, 'River Limmat');

      controller.dispose();
    });

    test(
        'autoAnswerMeasuring with Sea Level lazily loads elevation grid, evaluates exact elevations, updates map, and round-trips JSON',
        () async {
      const center = GeoPoint(47.3769, 8.5417);
      // Terrain rises steeply toward the north: elevation = 400 + (lat - 47.3769) * 10000
      final elevClient = MockClient((req) async {
        final lats = req.url.queryParameters['latitude']!.split(',');
        final elevs = [
          for (final latStr in lats)
            400.0 + (double.parse(latStr) - center.latitude) * 10000.0,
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
          client: elevClient,
          useTerrariumTiles: false,
        ),
      );
      await controller.initialize();
      await controller.setPresetCircleGameArea(center, 4000);
      controller.setDebugDisableQuestionWait(true);
      await controller.updateLobbyConfig(enabled: true, roomCode: 'JET-SEAL');

      // Elevation grid NOT preloaded yet -> should auto-load lazily
      expect(controller.activeGame.hasElevationGrid, isFalse);

      // Seeker at center (400 m), Hider 2 km south (~220 m -> LOWER)
      final hiderLower = GeoMath.destinationPoint(center, 2000, 3.14159265);
      await controller.setGroupGpsManual(
        team: PlayerRole.seeker,
        location: center,
      );
      await controller.setGroupGpsManual(
        team: PlayerRole.hider,
        location: hiderLower,
      );

      final closerEval = await controller.autoAnswerMeasuring(
        seekerPosition: center,
        landmarks: const [],
        category: MeasuringCategory.seaLevel,
      );
      expect(closerEval, isNotNull);
      expect(closerEval!.isCloser, isTrue);
      expect(closerEval.seekerMinMeters, closeTo(400, 2));
      expect(closerEval.hiderMinMeters, lessThan(300));
      expect(controller.activeGame.hasElevationGrid, isTrue);

      // Map analysis actually clipped the game area (~50% remaining!)
      expect(controller.analysis.remainingPercent, closeTo(50.0, 8.0));

      final q = controller.activeGame.questions.single as MeasuringQuestion;
      expect(q.isSeaLevelMeasuring, isTrue);
      expect(q.answerLabel, 'LOWER than ${q.seekerElevationMeters!.round()} m');
      expect(q.seaLevelPolygons, isNotEmpty);

      // Question JSON round-trip preserves seekerElevationMeters & compact seaLevelPolygons
      final decoded = TrackedQuestion.fromJson(q.toJson()) as MeasuringQuestion;
      expect(decoded.isSeaLevelMeasuring, isTrue);
      expect(
        decoded.answerLabel,
        'LOWER than ${q.seekerElevationMeters!.round()} m',
      );
      expect(decoded.seekerElevationMeters, closeTo(400, 2));
      expect(decoded.seaLevelPolygons, isNotEmpty);

      // Move Hider 2 km north (~580 m -> HIGHER)
      await controller.setGroupGpsManual(
        team: PlayerRole.hider,
        location: GeoMath.destinationPoint(center, 2000, 0),
      );
      final furtherEval = await controller.autoAnswerMeasuring(
        seekerPosition: center,
        landmarks: const [],
        category: MeasuringCategory.seaLevel,
      );
      expect(furtherEval, isNotNull);
      expect(furtherEval!.isCloser, isFalse);
      final higherQ = controller.activeGame.questions.last as MeasuringQuestion;
      expect(
        higherQ.answerLabel,
        'HIGHER than ${higherQ.seekerElevationMeters!.round()} m',
      );

      // GameTransferService preserves elevationGrid in setup templates
      final transfer = GameTransferService();
      final encoded = transfer.encodeGame(
        controller.activeGame,
        options: const GameExportOptions.setupTemplate(),
      );
      final imported = transfer.decodeGames(encoded, idGenerator: () => 'sl-1');
      expect(imported.isSuccess, isTrue);
      expect(imported.games.single.hasElevationGrid, isTrue);

      controller.dispose();
    });

    test(
        'Firebase Realtime Database REST sync round-trips GPS, setup, presence, questions, and round_over cleanup',
        () async {
      SharedPreferences.setMockInitialValues({});
      expect(GameLobbyState.defaultRelayBaseUrl, '');
      final defaultCtrl = GameController(locationService: _FakeLocationService());
      await defaultCtrl.initialize();
      expect(defaultCtrl.hasConfiguredRelayUrl, isFalse);
      expect(defaultCtrl.isUsingFirebaseRelay, isFalse);
      expect(defaultCtrl.defaultRelayBaseUrl, '');

      await defaultCtrl.setDefaultRelayBaseUrl(
        'https://jetlag-test-default-rtdb.europe-west1.firebasedatabase.app',
      );
      expect(defaultCtrl.hasConfiguredRelayUrl, isTrue);
      expect(defaultCtrl.isUsingFirebaseRelay, isTrue);
      defaultCtrl.dispose();

      const fbUrl =
          'https://jetlag-test-default-rtdb.europe-west1.firebasedatabase.app';
      expect(LobbySyncService.isFirebaseUrl(fbUrl), isTrue);
      expect(
        LobbySyncService.isFirebaseUrl('https://my-db.firebaseio.com'),
        isTrue,
      );
      expect(LobbySyncService.isFirebaseUrl('https://ntfy.sh'), isFalse);

      final fbDb = _FakeFirebaseDb(
        expectedHost: 'jetlag-test-default-rtdb.europe-west1.firebasedatabase.app',
      );
      final client = fbDb.createClient();

      final service = LobbySyncService(client: client);
      final game = JetLagGame.createDefault(
        id: 'fb-g1',
        name: 'Essen Run',
        size: GameSize.medium,
      ).copyWith(
        lobby: const GameLobbyState(
          enabled: true,
          roomCode: '5511',
          relayBaseUrl: fbUrl,
        ),
      );

      expect(
        (await service.publishGameSetup(
          roomCode: '5511',
          game: game,
          relayBaseUrl: fbUrl,
        ))
            .isSuccess,
        isTrue,
      );
      expect(
        (await service.publishGroupLocation(
          roomCode: '5511',
          team: PlayerRole.seeker,
          location: const GeoPoint(51.4556, 7.0116),
          playerName: 'Alice',
          relayBaseUrl: fbUrl,
        ))
            .isSuccess,
        isTrue,
      );
      expect(
        (await service.publishPlayerPresence(
          roomCode: '5511',
          player: const LobbyPlayer(
            id: 'p1',
            name: 'Alice',
            role: PlayerRole.seeker,
            isHost: true,
          ),
          relayBaseUrl: fbUrl,
        ))
            .isSuccess,
        isTrue,
      );
      expect(
        (await service.publishQuestions(
          roomCode: '5511',
          questions: [
            RadarQuestion(
              id: 'r1',
              createdAt: DateTime(2026),
              isActive: true,
              center: const GeoPoint(51.4556, 7.0116),
              radiusMeters: 1000,
              isHit: true,
            ),
          ],
          clientId: 'c1',
          batchId: 'b1',
          relayBaseUrl: fbUrl,
        ))
            .isSuccess,
        isTrue,
      );

      final poll1 = await service.pollRoom(
        roomCode: '5511',
        relayBaseUrl: fbUrl,
      );
      expect(poll1.isSuccess, isTrue);
      expect(poll1.sharedGameJson, isNotNull);
      expect(poll1.seekerGps?.updatedBy, 'Alice');
      expect(poll1.playerUpdates?.single.name, 'Alice');
      expect(poll1.sharedQuestions?.length, 1);

      // Publishing round_over cleans stale questions & players on Firebase RTDB
      expect(
        (await service.publishGameControl(
          roomCode: '5511',
          event: LobbyControlEvent(
            action: 'round_over',
            phase: GamePhase.lobby,
            roundNumber: 2,
            ts: DateTime.now().millisecondsSinceEpoch + 1000,
          ),
          relayBaseUrl: fbUrl,
        ))
            .isSuccess,
        isTrue,
      );

      final poll2 = await service.pollRoom(
        roomCode: '5511',
        relayBaseUrl: fbUrl,
      );
      expect(poll2.isSuccess, isTrue);
      expect(poll2.controlEvent?.action, 'round_over');
      expect(poll2.sharedQuestions, isNull);
      expect(poll2.playerUpdates, isNull);

      // Verify default Firebase URL persists across GameController reload
      final c1 = GameController(locationService: _FakeLocationService());
      await c1.initialize();
      await c1.setDefaultRelayBaseUrl(fbUrl);
      expect(c1.isUsingFirebaseRelay, isTrue);
      c1.dispose();

      final c2 = GameController(locationService: _FakeLocationService());
      await c2.initialize();
      expect(c2.defaultRelayBaseUrl, fbUrl);
      expect(c2.activeGame.lobby.relayBaseUrl, fbUrl);
      c2.dispose();
    });

    test(
        'LobbyInvite encodes and parses jetlag://join and HTTPS share links with optional relay',
        () {
      const invite = LobbyInvite(roomCode: 'K7M2QX9TPA');
      final uri = invite.toUri();
      expect(uri.toString(), 'jetlag://join?room=K7M2QX9TPA');
      expect(
        invite.toShareLink(),
        'https://your-project.web.app/join?room=K7M2QX9TPA',
      );

      final parsed = LobbyInvite.tryParse(uri);
      expect(parsed, isNotNull);
      expect(parsed!.roomCode, 'K7M2QX9TPA');
      expect(parsed.relayBaseUrl, isNull);

      final parsedWeb = LobbyInvite.tryParseString(
        'Join lobby: https://your-project.web.app/join?ROOM=K7M2QX9TPA',
      );
      expect(parsedWeb, isNotNull);
      expect(parsedWeb!.roomCode, 'K7M2QX9TPA');

      const customInvite = LobbyInvite(
        roomCode: 'ABCD2345EF',
        relayBaseUrl: 'https://custom-rtdb.firebaseio.com',
      );
      expect(
        customInvite.toShareLink(),
        'https://custom-rtdb.web.app/join?room=ABCD2345EF&relay=https%3A%2F%2Fcustom-rtdb.firebaseio.com',
      );
      const regionalRtdbInvite = LobbyInvite(
        roomCode: 'ABCD2345EF',
        relayBaseUrl:
            'https://demo-proj-default-rtdb.europe-west1.firebasedatabase.app',
      );
      expect(
        LobbyInvite.hostingHostFromRelayUrl(regionalRtdbInvite.relayBaseUrl),
        'demo-proj.web.app',
      );
      expect(
        regionalRtdbInvite.toShareLink(),
        'https://demo-proj.web.app/join?room=ABCD2345EF&relay=https%3A%2F%2Fdemo-proj-default-rtdb.europe-west1.firebasedatabase.app',
      );
      final parsedCrossBuild = LobbyInvite.tryParseString(
        'https://another-proj.web.app/join?room=ABCD2345EF&relay=https%3A%2F%2Fanother-proj-default-rtdb.europe-west1.firebasedatabase.app',
      );
      expect(parsedCrossBuild, isNotNull);
      expect(parsedCrossBuild!.roomCode, 'ABCD2345EF');
      expect(
        parsedCrossBuild.relayBaseUrl,
        'https://another-proj-default-rtdb.europe-west1.firebasedatabase.app',
      );
      final parsedCustom =
          LobbyInvite.tryParseString(customInvite.toString());
      expect(parsedCustom, isNotNull);
      expect(parsedCustom!.roomCode, 'ABCD2345EF');
      expect(
        parsedCustom.relayBaseUrl,
        'https://custom-rtdb.firebaseio.com',
      );
      final parsedCustomWeb =
          LobbyInvite.tryParseString(customInvite.toShareLink());
      expect(parsedCustomWeb, isNotNull);
      expect(parsedCustomWeb!.roomCode, 'ABCD2345EF');
      expect(
        parsedCustomWeb.relayBaseUrl,
        'https://custom-rtdb.firebaseio.com',
      );

      const namedInvite = LobbyInvite(
        roomCode: 'K7M2QX9TPA',
        lobbyName: 'Essen Hunt',
      );
      expect(
        namedInvite.toShareMessage(),
        'Join Lobby: Essen Hunt\nhttps://your-project.web.app/join?room=K7M2QX9TPA&name=Essen+Hunt',
      );
      final parsedNamed = LobbyInvite.tryParseString(namedInvite.toShareMessage());
      expect(parsedNamed, isNotNull);
      expect(parsedNamed!.roomCode, 'K7M2QX9TPA');
      expect(parsedNamed.lobbyName, 'Essen Hunt');

      expect(LobbyInvite.tryParse(Uri.parse('https://example.com')), isNull);
      expect(LobbyInvite.tryParse(Uri.parse('jetlag://join')), isNull);
      expect(LobbyInvite.tryParseString('K7M2QX9TPA'), isNull);
    });

    test(
        'Veto push action requires two-tap confirmation, charges 2x repeat cost without map elimination, and resets on Round Over',
        () async {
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
                'time': 5000 + e.key,
                'message': e.value,
              }),
            )
            .join('\n');
        return http.Response(ndjson, 200);
      });

      final seekerNotifs = _FakeNotificationService();
      final hiderNotifs = _FakeNotificationService();

      final seeker = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: sharedClient),
        notificationService: seekerNotifs,
      );
      await seeker.initialize();
      await seeker.setPresetCircleGameArea(const GeoPoint(47.3769, 8.5417), 8000);
      await seeker.setStationSourceMode(StationSourceMode.custom);
      await seeker.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
      await seeker.setRole(PlayerRole.seeker);
      await seeker.hostLobby(roomCode: 'JET-VETO');

      final hider = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: sharedClient),
        notificationService: hiderNotifs,
      );
      await hider.initialize();
      await hider.joinLobbyAndPullSetup('JET-VETO');
      await hider.setRole(PlayerRole.hider);
      await hider.adjustVetoTokens(-1);
      expect(hider.vetoTokens, 0);
      await hider.adjustVetoTokens(1);
      expect(hider.vetoTokens, 1);

      await seeker.addRadarQuestion(
        center: const GeoPoint(47.3769, 8.5417),
        radiusMeters: 1500,
        isHit: false,
        answerAvailableAtEpochMs: DateTime.now()
            .add(const Duration(minutes: 5))
            .millisecondsSinceEpoch,
      );
      await hider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);

      final q1 = hider.activeGame.questions.single;
      expect(hiderNotifs.sent.last.includeVetoAction, isTrue);
      expect(hiderNotifs.sent.last.vetoArmed, isFalse);
      expect(hiderNotifs.sent.last.includeRandomizeAction, isFalse);

      registerMainNotificationActionHandler(
        (payload, actionId) => hider.handleNotificationAction(
          payload: payload,
          actionId: actionId,
        ),
      );
      addTearDown(unregisterMainNotificationActionHandler);

      // Tap 1: arms Veto on notification (Option 1 body swap + action swap) without cancelling
      final armedOk = await dispatchNotificationActionToMainIsolate(
        hiderNotifs.sent.last.payload!,
        LocalNotificationService.vetoQuestionActionId,
      );
      expect(armedOk, isTrue);
      expect(hider.activeGame.questions.single.isWaitingForAnswer, isTrue);
      expect(hider.activeGame.questions.single.isVetoed, isFalse);
      expect(hider.vetoTokens, 1);
      expect(hiderNotifs.sent.last.vetoArmed, isTrue);
      expect(hiderNotifs.sent.last.title, 'Veto Question?');
      expect(
        hiderNotifs.sent.last.body,
        'Confirm veto for Radar (1.50 km) (1 Veto left)',
      );

      // Tapping Cancel restores normal notification without spending token
      final cancelOk = await dispatchNotificationActionToMainIsolate(
        hiderNotifs.sent.last.payload!,
        LocalNotificationService.cancelPowerupActionId,
      );
      expect(cancelOk, isTrue);
      expect(hider.vetoTokens, 1);
      expect(hiderNotifs.sent.last.vetoArmed, isFalse);
      expect(hiderNotifs.sent.last.body, 'Radar (1.50 km)');

      // Re-arm and tap Confirm Veto -> cancels question, preserves full map, spends token
      expect(
        await dispatchNotificationActionToMainIsolate(
          hiderNotifs.sent.last.payload!,
          LocalNotificationService.vetoQuestionActionId,
        ),
        isTrue,
      );
      final confirmOk = await dispatchNotificationActionToMainIsolate(
        hiderNotifs.sent.last.payload!,
        LocalNotificationService.confirmVetoQuestionActionId,
      );
      expect(confirmOk, isTrue);
      expect(hider.vetoTokens, 0);
      expect(hider.activeGame.questions.single.isVetoed, isTrue);
      expect(hider.activeGame.questions.single.isWaitingForAnswer, isFalse);
      expect(hider.activeGame.questions.single.isAnswerRevealed, isFalse);
      expect(hider.activeGame.questions.single.isActive, isFalse);
      expect(hider.analysis.eliminatedAreaSqKm, 0);
      expect(
        hiderNotifs.cancelled,
        contains(GameController.pendingQuestionNotificationId(q1.id)),
      );

      // Seeker syncs -> gets Veto push notification & popup alert, and repeat costs 2x
      await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(seeker.activeGame.questions.single.isVetoed, isTrue);
      expect(seeker.activeGame.questions.single.isAnswerRevealed, isFalse);
      expect(seeker.analysis.eliminatedAreaSqKm, 0);
      expect(seeker.pendingSeekerVetoAlerts.map((q) => q.id), [q1.id]);
      expect(seekerNotifs.sent.last.title, 'Question Vetoed');
      expect(seekerNotifs.sent.last.payload, 'vetoed:${q1.id}');
      expect(seekerNotifs.sent.last.includeDismissAction, isTrue);

      // Tapping OK on Seeker's Question Vetoed notification clears popup & notification
      final vetoOkHandled = await seeker.handleNotificationAction(
        payload: 'vetoed:${q1.id}',
        actionId: LocalNotificationService.dismissVetoActionId,
      );
      expect(vetoOkHandled, isTrue);
      expect(seeker.isVetoPopupDismissed(q1.id), isTrue);
      expect(
        seekerNotifs.cancelled,
        contains(GameController.answeredQuestionNotificationId(q1.id)),
      );

      await seeker.addRadarQuestion(
        center: const GeoPoint(47.3769, 8.5417),
        radiusMeters: 1500,
        isHit: true,
        answerAvailableAtEpochMs: DateTime.now()
            .add(const Duration(minutes: 5))
            .millisecondsSinceEpoch,
      );
      final q2 = seeker.activeGame.questions.last;
      expect(seeker.questionCostMultiplierById(q2.id), 2);

      // Round Over resets veto and randomize tokens back to 0
      SharedPreferences.setMockInitialValues({});
      final roundHider = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: sharedClient),
      );
      await roundHider.initialize();
      await roundHider.setPresetCircleGameArea(
        const GeoPoint(47.3769, 8.5417),
        8000,
      );
      await roundHider.setStationSourceMode(StationSourceMode.custom);
      await roundHider.importCustomStationsFromText(
        'Zurich HB, 47.3779, 8.5402',
      );
      await roundHider.setRole(PlayerRole.hider);
      await roundHider.finishHostSetupAndOpenLobby(
        roomCode: 'JET-RST',
        publishSetup: false,
      );
      await roundHider.startGameFromLobby();
      await roundHider.completeHidingTimerNow();
      await roundHider.confirmHidingZoneAndStartPlaying(
        station: const GeoPoint(47.3779, 8.5402),
      );
      expect(roundHider.phase, GamePhase.playing);
      await roundHider.adjustVetoTokens(2);
      await roundHider.adjustRandomizeTokens(3);
      final endRes = await roundHider.endRoundAndPrepareNextRound();
      expect(endRes.isSuccess, isTrue);
      expect(roundHider.vetoTokens, 0);
      expect(roundHider.randomizeTokens, 0);
      roundHider.dispose();

      hider.dispose();
      seeker.dispose();
    });

    test(
        'Randomize replaces pending question with same-category non-vetoable question and notifies Seekers',
        () async {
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
                'time': 6000 + e.key,
                'message': e.value,
              }),
            )
            .join('\n');
        return http.Response(ndjson, 200);
      });

      final seekerNotifs = _FakeNotificationService();
      final hiderNotifs = _FakeNotificationService();

      final seeker = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: sharedClient),
        notificationService: seekerNotifs,
      );
      await seeker.initialize();
      await seeker.setPresetCircleGameArea(const GeoPoint(47.3769, 8.5417), 8000);
      await seeker.setRole(PlayerRole.seeker);
      await seeker.hostLobby(roomCode: 'JET-RAND');

      final hider = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: sharedClient),
        notificationService: hiderNotifs,
      );
      await hider.initialize();
      await hider.joinLobbyAndPullSetup('JET-RAND');
      await hider.setRole(PlayerRole.hider);
      await hider.adjustVetoTokens(2);
      await hider.adjustRandomizeTokens(2);

      await seeker.addRadarQuestion(
        center: const GeoPoint(47.3769, 8.5417),
        radiusMeters: 1600,
        isHit: false,
        answerAvailableAtEpochMs: DateTime.now()
            .add(const Duration(minutes: 5))
            .millisecondsSinceEpoch,
      );
      await hider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      final original = hider.activeGame.questions.single;
      expect(hiderNotifs.sent.last.includeVetoAction, isTrue);
      expect(hiderNotifs.sent.last.includeRandomizeAction, isTrue);
      expect(hiderNotifs.sent.last.randomizeArmed, isFalse);

      registerMainNotificationActionHandler(
        (payload, actionId) => hider.handleNotificationAction(
          payload: payload,
          actionId: actionId,
        ),
      );
      addTearDown(unregisterMainNotificationActionHandler);

      // Tap 1: arms Randomize (Option 1 body swap)
      final armOk = await dispatchNotificationActionToMainIsolate(
        hiderNotifs.sent.last.payload!,
        LocalNotificationService.randomizeQuestionActionId,
      );
      expect(armOk, isTrue);
      expect(hider.activeGame.questions.length, 1);
      expect(hiderNotifs.sent.last.randomizeArmed, isTrue);
      expect(hiderNotifs.sent.last.title, 'Randomize Question?');
      expect(
        hiderNotifs.sent.last.body,
        contains('Confirm randomize for Radar'),
      );
      expect(hiderNotifs.sent.last.body, contains('2 Randomizes left'));

      // Tap 2: executes Randomize -> old replaced, new Radar pending with no Veto/Randomize
      final execOk = await dispatchNotificationActionToMainIsolate(
        hiderNotifs.sent.last.payload!,
        LocalNotificationService.confirmRandomizeQuestionActionId,
      );
      expect(execOk, isTrue);
      expect(hider.randomizeTokens, 1);
      expect(hider.vetoTokens, 2);
      expect(hider.activeGame.questions.length, 2);

      final updatedOriginal = hider.activeGame.questions.first;
      final replacement = hider.activeGame.questions.last;
      expect(updatedOriginal.id, original.id);
      expect(updatedOriginal.isRandomizedReplaced, isTrue);
      expect(replacement.id, isNot(original.id));
      expect(replacement.type, QuestionType.radar);
      expect(replacement.popupTitle, isNot(original.popupTitle));
      expect(replacement.isRandomizedReplacement, isTrue);
      expect(replacement.canBeVetoedOrRandomized, isFalse);
      expect(replacement.isWaitingForAnswer, isTrue);

      // Replacement cannot be vetoed or randomized again
      expect(await hider.vetoQuestion(replacement.id), isFalse);
      expect(await hider.randomizeQuestion(replacement.id), isNull);
      final replacementPush = hiderNotifs.sent.last;
      expect(replacementPush.title, 'Randomized Question');
      expect(replacementPush.payload, 'pending:${replacement.id}');
      expect(replacementPush.includeVetoAction, isFalse);
      expect(replacementPush.includeRandomizeAction, isFalse);

      // Seeker syncs -> gets Randomized alert & push, and original does not trigger 2x repeat cost
      await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(seeker.pendingSeekerRandomizedAlerts.length, 1);
      expect(seeker.pendingSeekerRandomizedAlerts.single.original?.id,
          original.id);
      expect(seeker.pendingSeekerRandomizedAlerts.single.replacement.id,
          replacement.id);
      expect(
        seekerNotifs.sent.any((n) => n.title == 'Question Randomized'),
        isTrue,
      );
      expect(
        seeker.nextQuestionCostMultiplier(original.costKey),
        1,
      );

      hider.dispose();
      seeker.dispose();
    });

    test(
        'joinLobbyAndPullSetup mid-hiding & mid-round keeps live hidingTimer, round timer, and Custom duration running',
        () async {
      final roomMessages = <String>[];
      final client = MockClient((req) async {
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
                'time': 90000 + e.key,
                'message': e.value,
              }),
            )
            .join('\n');
        return http.Response(ndjson, 200);
      });

      final hostStorage = _MemoryStorageService();
      final guestStorage = _MemoryStorageService();

      final host = GameController(
        storage: hostStorage,
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await host.initialize();
      await host.setGameSize(GameSize.custom);
      await host.setCustomGameSizeSettings(hidingMinutes: 45);
      await host.setPresetCircleGameArea(const GeoPoint(47.3769, 8.5417), 8000);
      await host.setStationSourceMode(StationSourceMode.custom);
      await host.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
      await host.setRole(PlayerRole.hider);
      await host.updateLobbyConfig(playerName: 'HostA');
      await host.finishHostSetupAndOpenLobby(roomCode: 'JET-H1D3');

      // Host starts game BEFORE guest pulls setup (phase = GamePhase.hiding, 45 min)
      await host.startGameFromLobby();
      expect(host.phase, GamePhase.hiding);
      expect(host.activeGame.hidingTimer.isRunning, isTrue);
      expect(host.activeGame.hidingTimer.totalSeconds, 45 * 60);

      // Guest joins while starting from a different local default size (Medium = 30m)
      final guest = GameController(
        storage: guestStorage,
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await guest.initialize();
      await guest.updateLobbyConfig(playerName: 'GuestB');
      final joinRes = await guest.joinLobbyAndPullSetup('JET-H1D3');
      expect(joinRes.isSuccess, isTrue);
      expect(guest.phase, GamePhase.hiding);
      expect(guest.activeGame.size, GameSize.custom);
      expect(guest.activeGame.effectiveHidingPeriodMinutes, 45);
      expect(guest.activeGame.hidingTimer.totalSeconds, 45 * 60);
      expect(guest.activeGame.hidingTimer.isRunning, isTrue);
      expect(guest.activeGame.hidingTimer.effectiveRemainingSeconds(),
          greaterThan(40 * 60));

      // Host finishes hiding timer and selects zone -> round 1 active playing
      await host.completeHidingTimerNow(broadcastToLobby: true);
      await host.confirmHidingZoneAndStartPlaying(
        station: const GeoPoint(47.3779, 8.5402),
      );
      expect(host.phase, GamePhase.playing);

      // Late joiner pulls setup while game is actively playing -> stays playing with running round timer
      final lateGuestStorage = _MemoryStorageService();
      final lateGuest = GameController(
        storage: lateGuestStorage,
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await lateGuest.initialize();
      final lateRes = await lateGuest.joinLobbyAndPullSetup('JET-H1D3');
      expect(lateRes.isSuccess, isTrue);
      expect(lateGuest.phase, GamePhase.playing);
      expect(lateGuest.isRoundTimerRunning, isTrue);

      host.dispose();
      guest.dispose();
      lateGuest.dispose();
    });

    test(
        'reopening app syncs stale Active Round back to Host Lobby, handles round_over + Round 2 start_game batch, and safe-joins same/failed rooms',
        () async {
      final roomsByTopic = <String, List<String>>{};
      final client = MockClient((req) async {
        final topic = req.url.pathSegments.isNotEmpty
            ? req.url.pathSegments.first
            : 'default';
        final msgs = roomsByTopic.putIfAbsent(topic, () => <String>[]);
        if (req.method == 'POST') {
          msgs.add(req.body);
          return http.Response('{"id":"ok"}', 200);
        }
        final ndjson = msgs
            .asMap()
            .entries
            .map(
              (e) => jsonEncode({
                'event': 'message',
                'time': 95000 + e.key,
                'message': e.value,
              }),
            )
            .join('\n');
        return http.Response(ndjson, 200);
      });

      final hostStorage = _MemoryStorageService();
      final guestStorage = _MemoryStorageService();

      final host = GameController(
        storage: hostStorage,
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await host.initialize();
      await host.setPresetCircleGameArea(const GeoPoint(47.3769, 8.5417), 8000);
      await host.setStationSourceMode(StationSourceMode.custom);
      await host.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
      await host.setRole(PlayerRole.hider);
      await host.updateLobbyConfig(playerName: 'HostA');
      await host.finishHostSetupAndOpenLobby(roomCode: 'JET-RSYNC');

      final guest = GameController(
        storage: guestStorage,
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await guest.initialize();
      await guest.updateLobbyConfig(playerName: 'GuestB');
      await guest.joinLobbyFromCode('JET-RSYNC');
      expect(guest.phase, GamePhase.lobby);
      final savedGuestGameId = guest.activeGame.id;

      // Failed join to an empty room leaves existing joined game untouched
      final failRes = await guest.joinLobbyFromCode('JET-EMPTY');
      expect(failRes.isSuccess, isFalse);
      expect(guest.activeGame.id, savedGuestGameId);
      expect(guest.phase, GamePhase.lobby);
      expect(guest.lobby.roomCode, 'RSYNC');

      // Re-joining the SAME room code stays on the same game without creating a new temp game
      final sameRoomRes = await guest.joinLobbyFromCode('RSYNC');
      expect(sameRoomRes.isSuccess, isTrue);
      expect(guest.activeGame.id, savedGuestGameId);

      // Host starts Round 1 and enters active gameplay; Guest syncs to Playing, then "closes app"
      await host.startGameFromLobby();
      await host.completeHidingTimerNow(broadcastToLobby: true);
      await host.confirmHidingZoneAndStartPlaying(
        station: const GeoPoint(47.3779, 8.5402),
      );
      await guest.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(guest.phase, GamePhase.playing);
      expect(guest.roundNumber, 1);
      guest.dispose(); // app closed while Guest was in Active Round

      // While Guest is closed, Host ends Round 1 -> returns to Lobby (Round 2)
      await host.endRoundAndPrepareNextRound(
        bonusMinutes: 2,
        baseElapsedSeconds: 120,
      );
      expect(host.phase, GamePhase.lobby);
      expect(host.roundNumber, 2);

      // Guest reopens app -> initialize() immediately syncs Guest from Playing -> Round 2 Lobby!
      final reopenedGuest = GameController(
        storage: guestStorage,
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await reopenedGuest.initialize();
      await Future<void>.delayed(Duration.zero);
      expect(reopenedGuest.phase, GamePhase.lobby);
      expect(reopenedGuest.roundNumber, 2);
      expect(reopenedGuest.lobby.roomCode, 'RSYNC');
      reopenedGuest.dispose();

      // Host starts Round 2 -> even a fresh late-joiner seeing both round_over + Round 2 start_game
      // receives a running HidingTimer (not clobbered by round_over reset) and keeps name/team
      await host.startGameFromLobby();
      expect(host.phase, GamePhase.hiding);
      final lateRound2Storage = _MemoryStorageService();
      final lateRound2 = GameController(
        storage: lateRound2Storage,
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await lateRound2.initialize();
      final r2Res = await lateRound2.joinLobbyFromCode(
        'RSYNC',
        playerName: 'LateDave',
        role: PlayerRole.seeker,
      );
      expect(r2Res.isSuccess, isTrue);
      expect(lateRound2.phase, GamePhase.hiding);
      expect(lateRound2.roundNumber, 2);
      expect(lateRound2.lobby.playerName, 'LateDave');
      expect(lateRound2.activeGame.role, PlayerRole.seeker);
      expect(lateRound2.activeGame.hidingTimer.isRunning, isTrue);
      expect(lateRound2.activeGame.hidingTimer.effectiveRemainingSeconds(),
          greaterThan(25 * 60));

      host.dispose();
      lateRound2.dispose();
    });

    test(
        'Host reopening/resuming in Round 3 is not rewound to Round 3 Lobby by earlier Round 2 round_over',
        () async {
      final roomsByTopic = <String, List<String>>{};
      final client = MockClient((req) async {
        final topic = req.url.pathSegments.isNotEmpty
            ? req.url.pathSegments.first
            : 'default';
        final msgs = roomsByTopic.putIfAbsent(topic, () => <String>[]);
        if (req.method == 'POST') {
          msgs.add(req.body);
          return http.Response('{"id":"ok"}', 200);
        }
        final ndjson = msgs
            .asMap()
            .entries
            .map(
              (e) => jsonEncode({
                'event': 'message',
                'time': 99000 + e.key,
                'message': e.value,
              }),
            )
            .join('\n');
        return http.Response(ndjson, 200);
      });

      final hostStorage = _MemoryStorageService();
      final playerBStorage = _MemoryStorageService();

      final host = GameController(
        storage: hostStorage,
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await host.initialize();
      await host.setPresetCircleGameArea(const GeoPoint(47.3769, 8.5417), 8000);
      await host.setStationSourceMode(StationSourceMode.custom);
      await host.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
      await host.setRole(PlayerRole.hider);
      await host.updateLobbyConfig(playerName: 'HostA');
      await host.finishHostSetupAndOpenLobby(roomCode: 'HOST3');

      final playerB = GameController(
        storage: playerBStorage,
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await playerB.initialize();
      await playerB.updateLobbyConfig(playerName: 'PlayerB');
      await playerB.joinLobbyFromCode('HOST3');

      // Round 1: HostA is Hider -> plays and ends Round 1 -> rotated teams so PlayerB becomes Hider
      await host.startGameFromLobby(hidingDurationSecondsOverride: 0);
      await host.confirmHidingZoneAndStartPlaying(
        station: const GeoPoint(47.3779, 8.5402),
      );
      await host.endRoundAndPrepareNextRound(
        bonusMinutes: 0,
        baseElapsedSeconds: 60,
      );
      await playerB.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(host.phase, GamePhase.lobby);
      expect(host.roundNumber, 2);
      expect(host.activeGame.role, PlayerRole.seeker);
      expect(playerB.activeGame.role, PlayerRole.hider);

      // Round 2: Host starts Round 2, PlayerB confirms zone and later ends Round 2 -> Round 3 Lobby
      await host.startGameFromLobby(hidingDurationSecondsOverride: 0);
      await playerB.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      await playerB.confirmHidingZoneAndStartPlaying(
        station: const GeoPoint(47.3779, 8.5402),
      );
      await playerB.endRoundAndPrepareNextRound(
        bonusMinutes: 1,
        baseElapsedSeconds: 90,
      );
      await host.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(host.phase, GamePhase.lobby);
      expect(host.roundNumber, 3);
      expect(host.activeGame.role, PlayerRole.hider);

      // Round 3: Host starts Round 3 and enters active gameplay (Playing)
      await host.startGameFromLobby(hidingDurationSecondsOverride: 0);
      await host.confirmHidingZoneAndStartPlaying(
        station: const GeoPoint(47.3779, 8.5402),
      );
      expect(host.phase, GamePhase.playing);
      expect(host.roundNumber, 3);
      host.dispose();

      // Host closes app while Round 3 is running, reopens app -> syncs -> MUST stay in Round 3 Playing!
      final reopenedHost = GameController(
        storage: hostStorage,
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await reopenedHost.initialize();
      await reopenedHost.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(reopenedHost.phase, GamePhase.playing);
      expect(reopenedHost.roundNumber, 3);
      expect(reopenedHost.activeGame.lobby.isHost, isTrue);

      reopenedHost.dispose();
      playerB.dispose();
    });

    test(
        'Host endGameAndDeleteFromRelay broadcasts game_over and deletes Firebase room',
        () async {
      final controlsPosted = <Map<String, dynamic>>[];
      var deletedRoomPaths = <String>[];
      final firebaseUrl =
          'https://jetlag-test-default-rtdb.europe-west1.firebasedatabase.app';

      final firebaseClient = MockClient((req) async {
        final path = req.url.path;
        if (req.method == 'DELETE') {
          deletedRoomPaths.add(path);
          return http.Response('null', 200);
        }
        if (req.method == 'PUT' && path.endsWith('/setup.json')) {
          return http.Response('{"ok":true}', 200);
        }
        if (req.method == 'PUT' && path.contains('/players/')) {
          return http.Response('{"ok":true}', 200);
        }
        if (req.method == 'POST' && path.endsWith('/controls.json')) {
          controlsPosted.add(jsonDecode(req.body) as Map<String, dynamic>);
          return http.Response('{"name":"-ctrl1"}', 200);
        }
        if (req.method == 'GET') {
          final deleted = deletedRoomPaths.any((p) => p == path);
          if (deleted) {
            return http.Response('null', 200);
          }
          return http.Response(
            jsonEncode({
              'controls': {
                for (var i = 0; i < controlsPosted.length; i++)
                  'k$i': controlsPosted[i],
              },
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      });

      final hostStorage = _MemoryStorageService()
        ..saveDefaultRelayUrl(firebaseUrl);
      final guestStorage = _MemoryStorageService()
        ..saveDefaultRelayUrl(firebaseUrl);

      final host = GameController(
        storage: hostStorage,
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: firebaseClient),
      );
      await host.initialize();
      await host.setPresetCircleGameArea(const GeoPoint(47.3769, 8.5417), 8000);
      await host.setStationSourceMode(StationSourceMode.custom);
      await host.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
      await host.setRole(PlayerRole.hider);
      await host.updateLobbyConfig(playerName: 'HostA', relayBaseUrl: firebaseUrl);
      await host.finishHostSetupAndOpenLobby(roomCode: 'FBEND1');

      await host.startGameFromLobby(hidingDurationSecondsOverride: 0);
      await host.confirmHidingZoneAndStartPlaying(
        station: const GeoPoint(47.3779, 8.5402),
      );
      await host.endRoundAndPrepareNextRound(
        bonusMinutes: 2,
        baseElapsedSeconds: 180,
      );

      final guest = GameController(
        storage: guestStorage,
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: firebaseClient),
      );
      await guest.initialize();
      await guest.updateLobbyConfig(
        enabled: true,
        isHost: false,
        roomCode: 'FBEND1',
        relayBaseUrl: firebaseUrl,
        liveSyncEnabled: true,
      );
      await guest.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(guest.phase, GamePhase.lobby);
      expect(guest.roundHistory.length, 1);

      // Non-host cannot end game
      final guestEnd = await guest.endGameAndDeleteFromRelay(
        firebaseDeleteDelay: Duration.zero,
      );
      expect(guestEnd.isSuccess, isFalse);
      expect(
        deletedRoomPaths,
        isNot(contains('/rooms/jetlag-hs-fbend1.json')),
      );

      // Host ends game (scheduled delay so guest can pull game_over first)
      final hostEnd = await host.endGameAndDeleteFromRelay(
        firebaseDeleteDelay: const Duration(seconds: 5),
      );
      expect(hostEnd.isSuccess, isTrue);
      expect(host.phase, GamePhase.gameOver);
      expect(controlsPosted.any((c) => c['action'] == 'game_over'), isTrue);

      // Guest pulls game_over cleanly
      await guest.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(guest.phase, GamePhase.gameOver);
      expect(guest.roundHistory.length, 1);

      // Returning to Main Menu immediately flushes Firebase room deletion and resets phase
      await host.finishEndedGameAndReturnToMenu();
      expect(host.phase, GamePhase.setup);
      expect(deletedRoomPaths, contains('/rooms/jetlag-hs-fbend1.json'));

      host.dispose();
      guest.dispose();
    });

    test('Firebase curses sync independently of pending questions and push notifications fire for phase transitions and cleared curses',
        () async {
      const fbUrl =
          'https://jetlag-test-default-rtdb.europe-west1.firebasedatabase.app';
      final fbDb = _FakeFirebaseDb(applyDeletes: false);
      final client = fbDb.createClient();

      final hostNotifs = _FakeNotificationService();
      final guestNotifs = _FakeNotificationService();
      final host = GameController(
        storage: _MemoryStorageService(),
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
        notificationService: hostNotifs,
      );
      final guestStorage = _MemoryStorageService();
      final guest = GameController(
        storage: guestStorage,
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
        notificationService: guestNotifs,
      );

      await host.initialize();
      await guest.initialize();
      await host.updateLobbyConfig(relayBaseUrl: fbUrl);
      await host.setPresetCircleGameArea(const GeoPoint(47.3769, 8.5417), 5000);
      await host.setStationSourceMode(StationSourceMode.custom);
      await host.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
      await host.setRole(PlayerRole.hider);
      await host.finishHostSetupAndOpenLobby(roomCode: 'CURSE1');

      await guest.joinLobbyFromCode('CURSE1', relayBaseUrl: fbUrl);
      await guest.setRole(PlayerRole.seeker);
      await host.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);

      // Start game -> phase transitions notify guest in background/closed simulation
      await host.startGameFromLobby(hidingDurationSecondsOverride: 0);
      await guest.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(guest.phase, GamePhase.selectingZone);
      expect(
        guestNotifs.sent.any((n) => n.title == 'Hiding Time Ended'),
        isTrue,
      );

      await host.confirmHidingZoneAndStartPlaying(
        station: const GeoPoint(47.3779, 8.5402),
      );
      await guest.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(guest.phase, GamePhase.playing);
      expect(
        guestNotifs.sent.any((n) => n.title == 'Seeking Started'),
        isTrue,
      );

      // Seeker asks a pending (unanswered) question
      await guest.addRadarQuestion(
        center: const GeoPoint(47.3769, 8.5417),
        radiusMeters: 2000,
        isHit: false,
        answerAvailableAtEpochMs:
            DateTime.now().add(const Duration(minutes: 5)).millisecondsSinceEpoch,
      );
      await host.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(host.activeGame.questions.single.isWaitingForAnswer, isTrue);

      // Hider plays a curse WHILE question is still waiting (never answered yet)
      await host.addCardFromCatalog(CardCatalog.curses.first);
      expect(fbDb.read(['rooms', 'jetlag-hs-curse1', 'cards']), isNotNull);

      // Seeker asks a second question concurrently -> must NOT overwrite /cards node!
      await guest.addRadarQuestion(
        center: const GeoPoint(47.3769, 8.5417),
        radiusMeters: 1000,
        isHit: false,
        answerAvailableAtEpochMs:
            DateTime.now().add(const Duration(minutes: 5)).millisecondsSinceEpoch,
      );
      expect(fbDb.read(['rooms', 'jetlag-hs-curse1', 'cards']), isNotNull);

      // Seeker syncs -> curse arrives IMMEDIATELY before any question is answered!
      await guest.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(guest.activeGame.activeCurses.length, 1);
      expect(guest.pendingSeekerCurseAlerts.length, 1);
      expect(
        guestNotifs.sent.any((n) => n.title.startsWith('Curse Played:')),
        isTrue,
      );
      expect(
        guest.activeGame.questions.every((q) => q.isWaitingForAnswer),
        isTrue,
      );

      // Seeker clears curse -> Hider gets push notification for Curse Cleared
      await guest.clearCurse(guest.activeGame.activeCurses.single.id);
      await host.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(host.activeGame.activeCurses, isEmpty);
      expect(
        hostNotifs.sent.any((n) => n.title == 'Curse Cleared'),
        isTrue,
      );

      // Reentering lobby on a fresh restarted controller must NOT replay
      // already-seen Curse Played or Curse Cleared popups
      final secondCurseNotifs = _FakeNotificationService();
      await host.addCardFromCatalog(CardCatalog.curses.first);
      final guestRestarted = GameController(
        storage: guestStorage,
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
        notificationService: secondCurseNotifs,
      );
      await guestRestarted.initialize();
      await guestRestarted.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(guestRestarted.pendingSeekerCurseAlerts.length, 1);
      guestRestarted.dismissSeekerCurseAlert(
        guestRestarted.pendingSeekerCurseAlerts.single.id,
      );

      final guestRejoin = GameController(
        storage: guestStorage,
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
        notificationService: _FakeNotificationService(),
      );
      await guestRejoin.initialize();
      await guestRejoin.joinLobbyFromCode('CURSE1', relayBaseUrl: fbUrl);
      expect(guestRejoin.pendingSeekerCurseAlerts, isEmpty);
      guestRestarted.dispose();
      guestRejoin.dispose();

      host.dispose();
      guest.dispose();
    });

    test(
        'leaveLobby removes Firebase presence, persists empty room, and headless background pushes curse alerts',
        () async {
      const fbUrl = 'https://jetlag-test-default-rtdb.europe-west1.firebasedatabase.app';
      final fbDb = _FakeFirebaseDb();
      final client = fbDb.createClient();

      final hostNotifs = _FakeNotificationService();
      final host = GameController(
        storage: _MemoryStorageService(),
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
        notificationService: hostNotifs,
      );
      final guestStorage = _MemoryStorageService();
      final guest = GameController(
        storage: guestStorage,
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
        notificationService: _FakeNotificationService(),
      );
      await host.initialize();
      await guest.initialize();
      await host.updateLobbyConfig(relayBaseUrl: fbUrl);
      await guest.updateLobbyConfig(relayBaseUrl: fbUrl);

      await host.setPresetCircleGameArea(const GeoPoint(47.3769, 8.5417), 5000);
      await host.setStationSourceMode(StationSourceMode.custom);
      await host.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
      await host.updateLobbyConfig(playerName: 'Host', isHost: true);
      await host.setRole(PlayerRole.hider);
      await host.finishHostSetupAndOpenLobby(roomCode: 'LEAVE1');
      await host.publishGameSetupToLobby();

      await guest.joinLobbyFromCode(
        'LEAVE1',
        relayBaseUrl: fbUrl,
        playerName: 'GuestOne',
        role: PlayerRole.seeker,
      );
      await host.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(host.lobby.players.any((p) => p.name == 'GuestOne'), isTrue);

      // Guest leaves lobby -> Firebase player node removed & host drops GuestOne
      final guestIdBeforeLeave = guest.localPlayerId;
      await guest.leaveLobby();
      await pumpEventQueue();
      expect(guest.phase, GamePhase.setup);
      expect(guest.lobby.enabled, isFalse);
      expect(
        fbDb.read([
          'rooms',
          'jetlag-hs-leave1',
          'players',
          guestIdBeforeLeave,
        ]),
        isNull,
      );

      await host.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(host.lobby.players.any((p) => p.name == 'GuestOne'), isFalse);

      // Host also leaves while empty -> room setup persists cleanly with 0 players,
      // and notifications on the left host controller are cancelled & stopped.
      final hostNotifsCountBefore = hostNotifs.cancelAllCalls;
      await host.leaveLobby();
      await pumpEventQueue();
      expect(host.phase, GamePhase.setup);
      expect(host.lobby.enabled, isFalse);
      expect(hostNotifs.cancelAllCalls, greaterThan(hostNotifsCountBefore));
      expect(fbDb.read(['rooms', 'jetlag-hs-leave1', 'setup']), isNotNull);
      final remainingPlayers = fbDb.read(['rooms', 'jetlag-hs-leave1', 'players']);
      expect(remainingPlayers == null || (remainingPlayers as Map).isEmpty, isTrue);

      // Calling syncLobbyNow on left host does not pull or notify anything
      final notifsBeforePostLeaveSync = hostNotifs.sent.length;
      await host.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(hostNotifs.sent.length, notifsBeforePostLeaveSync);

      // Re-join persisted room (empty lobby -> active round): first joiner automatically gets Host role
      await host.joinLobbyFromCode(
        'LEAVE1',
        relayBaseUrl: fbUrl,
        playerName: 'NewHost',
        role: PlayerRole.hider,
      );
      expect(host.lobby.isHost, isTrue);
      await guest.joinLobbyFromCode(
        'LEAVE1',
        relayBaseUrl: fbUrl,
        playerName: 'GuestTwo',
        role: PlayerRole.seeker,
      );
      expect(guest.lobby.isHost, isFalse);
      await host.startGameFromLobby(hidingDurationSecondsOverride: 0);
      await host.setHidingStation(const GeoPoint(47.3779, 8.5402));
      await host.confirmHidingZoneAndStartPlaying();
      await guest.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(guest.phase, GamePhase.playing);

      final spyLoc = _StreamingLocationService();
      final bgNotifs = _FakeNotificationService();
      final headless = GameController(
        storage: guestStorage,
        locationService: spyLoc,
        lobbySyncService: LobbySyncService(client: client),
        notificationService: bgNotifs,
        isHeadlessBackground: true,
      );
      await headless.initialize();

      // Headless background delivers curse push alerts while in an active lobby
      await host.addCardFromCatalog(CardCatalog.curses.first);
      await headless.syncLobbyNow(fetchLocationFirst: true, forcePoll: true);
      expect(
        bgNotifs.sent.any((n) => n.title.startsWith('Curse Played:')),
        isTrue,
      );

      // Once no longer in an active lobby (left lobby -> setup), a freshly
      // initialized headless controller never starts GPS tracking.
      await headless.leaveLobby();
      expect(headless.isBackgroundTrackingActive, isFalse);

      final spyOut = _StreamingLocationService();
      final outHeadless = GameController(
        storage: guestStorage,
        locationService: spyOut,
        lobbySyncService: LobbySyncService(client: client),
        notificationService: bgNotifs,
        isHeadlessBackground: true,
      );
      await outHeadless.initialize();
      await pumpEventQueue();
      expect(spyOut.watchCalls, 0);
      outHeadless.dispose();

      headless.dispose();
      host.dispose();
      guest.dispose();
    });

    test(
        'host transfer elects longest-present remaining player and first joiner into an empty lobby becomes host',
        () async {
      const fbUrl =
          'https://jetlag-test-default-rtdb.europe-west1.firebasedatabase.app';
      final client = _FakeFirebaseDb().createClient();

      Future<GameController> makePlayer() async {
        final c = GameController(
          storage: _MemoryStorageService(),
          locationService: _FakeLocationService(),
          lobbySyncService: LobbySyncService(client: client),
          notificationService: _FakeNotificationService(),
        );
        await c.initialize();
        await c.updateLobbyConfig(relayBaseUrl: fbUrl);
        return c;
      }

      final host = await makePlayer();
      final playerA = await makePlayer();
      final playerB = await makePlayer();
      final playerC = await makePlayer();

      await host.setPresetCircleGameArea(const GeoPoint(47.3769, 8.5417), 5000);
      await host.setStationSourceMode(StationSourceMode.custom);
      await host.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
      await host.updateLobbyConfig(playerName: 'Host', isHost: true);
      await host.setRole(PlayerRole.hider);
      await host.finishHostSetupAndOpenLobby(roomCode: 'HOSTTR');
      await pumpEventQueue();

      await playerA.joinLobbyFromCode(
        'HOSTTR',
        relayBaseUrl: fbUrl,
        playerName: 'PlayerA',
        role: PlayerRole.seeker,
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await playerB.joinLobbyFromCode(
        'HOSTTR',
        relayBaseUrl: fbUrl,
        playerName: 'PlayerB',
        role: PlayerRole.seeker,
      );
      expect(host.lobby.isHost, isTrue);
      expect(playerA.lobby.isHost, isFalse);
      expect(playerB.lobby.isHost, isFalse);

      await host.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      await host.startGameFromLobby(hidingDurationSecondsOverride: 0);
      await host.setHidingStation(const GeoPoint(47.3779, 8.5402));
      await host.confirmHidingZoneAndStartPlaying();
      await playerA.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      await playerB.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(playerA.phase, GamePhase.playing);
      expect(playerB.phase, GamePhase.playing);

      // Host leaves -> PlayerA (oldest remaining) inherits host status
      await host.leaveLobby();
      await playerB.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(playerB.lobby.isHost, isFalse);
      expect(
        playerB.lobby.players.where((p) => p.isHost).single.name,
        'PlayerA',
      );
      await playerA.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(playerA.lobby.isHost, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 5));

      // Original host rejoins while PlayerA & PlayerB are still active -> stays non-host
      await host.joinLobbyFromCode(
        'HOSTTR',
        relayBaseUrl: fbUrl,
        playerName: 'RejoinedHost',
        role: PlayerRole.seeker,
      );
      expect(host.phase, GamePhase.playing);
      expect(host.lobby.isHost, isFalse);

      // PlayerA leaves -> PlayerB (joined earlier than RejoinedHost) becomes host
      await playerA.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      await playerA.leaveLobby();
      await playerB.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      await host.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(playerB.lobby.isHost, isTrue);
      expect(host.lobby.isHost, isFalse);

      // Remaining players leave -> lobby becomes empty
      await playerB.leaveLobby();
      await host.leaveLobby();

      // First player joining the empty lobby (same client instance rejoining) gets Host role
      await host.joinLobbyFromCode(
        'HOSTTR',
        relayBaseUrl: fbUrl,
        playerName: 'FirstBack',
        role: PlayerRole.hider,
      );
      expect(host.phase, GamePhase.playing);
      expect(host.lobby.isHost, isTrue);

      // Next joiner sees FirstBack as Host and joins as regular player
      await playerC.joinLobbyFromCode(
        'HOSTTR',
        relayBaseUrl: fbUrl,
        playerName: 'PlayerC',
        role: PlayerRole.seeker,
      );
      expect(playerC.lobby.isHost, isFalse);

      host.dispose();
      playerA.dispose();
      playerB.dispose();
      playerC.dispose();
    });

    test(
        'closed-app headless background controller notifies Seeker with Answer Arrived push when answer arrives',
        () async {
      const fbUrl =
          'https://jetlag-test-default-rtdb.europe-west1.firebasedatabase.app';
      final client = _FakeFirebaseDb(applyDeletes: false).createClient();

      final hider = GameController(
        storage: _MemoryStorageService(),
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
        notificationService: _FakeNotificationService(),
      );
      await hider.initialize();
      await hider.updateLobbyConfig(relayBaseUrl: fbUrl);
      await hider.setPresetCircleGameArea(const GeoPoint(47.3769, 8.5417), 5000);
      await hider.setStationSourceMode(StationSourceMode.custom);
      await hider.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
      await hider.setRole(PlayerRole.hider);
      await hider.finishHostSetupAndOpenLobby(roomCode: 'ANSBG1');
      await pumpEventQueue();
      await hider.setGroupGpsManual(
        team: PlayerRole.hider,
        location: const GeoPoint(47.3779, 8.5402),
        publishIfLive: true,
      );

      final seekerStorage = _MemoryStorageService();
      final seeker = GameController(
        storage: seekerStorage,
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
        notificationService: _FakeNotificationService(),
      );
      await seeker.initialize();
      await seeker.joinLobbyFromCode(
        'ANSBG1',
        relayBaseUrl: fbUrl,
        playerName: 'Seeker1',
        role: PlayerRole.seeker,
      );

      await hider.startGameFromLobby(hidingDurationSecondsOverride: 0);
      await hider.setHidingStation(const GeoPoint(47.3779, 8.5402));
      await hider.confirmHidingZoneAndStartPlaying();
      await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(seeker.phase, GamePhase.playing);

      // Seeker asks a Radar question, then closes the foreground app.
      await seeker.autoAnswerRadar(
        center: const GeoPoint(47.3769, 8.5417),
        radiusMeters: 1000,
      );
      final q = seeker.activeGame.questions.single;
      expect(q.isWaitingForAnswer, isTrue);
      seeker.dispose();

      // Headless background engine starts while app is closed.
      final bgNotifs = _FakeNotificationService();
      final headless = GameController(
        storage: seekerStorage,
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
        notificationService: bgNotifs,
        isHeadlessBackground: true,
      );
      await headless.initialize(restorePendingNotifications: true);
      await pumpEventQueue();

      // Hider sends answer early while Seeker's app is closed -> headless receives Answer Arrived push.
      await hider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      final answered = await hider.answerQuestionEarly(q.id);
      expect(answered, isTrue);
      await headless.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);

      expect(headless.activeGame.questions.single.isAnswerRevealed, isTrue);
      expect(
        bgNotifs.sent.any((n) => n.title == 'Answer Arrived'),
        isTrue,
      );
      expect(
        bgNotifs.cancelled,
        contains(GameController.pendingQuestionNotificationId(q.id)),
      );

      headless.dispose();
      hider.dispose();
    });

    test(
        'activeLobbyGames sorts active lobbies newest-first and leaveLobbyByGameId leaves background and current lobbies cleanly',
        () async {
      const fbUrl =
          'https://jetlag-test-default-rtdb.europe-west1.firebasedatabase.app';
      final deletedPaths = <String>[];
      final postedControls = <Map<String, dynamic>>[];
      final client = MockClient((req) async {
        if (req.method == 'DELETE') {
          deletedPaths.add(req.url.path);
          return http.Response('null', 200);
        }
        if (req.method == 'POST' && req.url.path.contains('/controls')) {
          postedControls.add(jsonDecode(req.body) as Map<String, dynamic>);
          return http.Response('{"name":"k1"}', 200);
        }
        if (req.method == 'PUT') {
          return http.Response(req.body, 200);
        }
        return http.Response('null', 200);
      });

      final older = JetLagGame.createDefault(
        id: 'older-id',
        name: 'Older Lobby',
      ).copyWith(
        updatedAt: DateTime(2026, 6, 1, 10, 0),
        phase: GamePhase.playing,
        role: PlayerRole.hider,
        lobby: GameLobbyState(
          enabled: true,
          liveSyncEnabled: true,
          roomCode: 'OLDR01',
          relayBaseUrl: fbUrl,
          isHost: true,
          localPlayerId: 'me',
          players: [
            LobbyPlayer(
              id: 'me',
              name: 'Me',
              role: PlayerRole.hider,
              isHost: true,
              joinedAtEpochMs: 1000,
              updatedAtEpochMs: 2000,
            ),
            LobbyPlayer(
              id: 'ally',
              name: 'Ally',
              role: PlayerRole.seeker,
              isHost: false,
              joinedAtEpochMs: 1500,
              updatedAtEpochMs: 2500,
            ),
          ],
        ),
      );
      final newer = JetLagGame.createDefault(
        id: 'newer-id',
        name: 'Newer Lobby',
      ).copyWith(
        updatedAt: DateTime(2026, 6, 1, 12, 0),
        phase: GamePhase.lobby,
        role: PlayerRole.seeker,
        lobby: GameLobbyState(
          enabled: true,
          liveSyncEnabled: true,
          roomCode: 'NEWR02',
          relayBaseUrl: fbUrl,
          isHost: false,
          localPlayerId: 'me',
        ),
      );
      final ended = JetLagGame.createDefault(
        id: 'ended-id',
        name: 'Finished Lobby',
      ).copyWith(
        updatedAt: DateTime(2026, 6, 1, 13, 0),
        phase: GamePhase.gameOver,
        lobby: const GameLobbyState(
          enabled: true,
          liveSyncEnabled: true,
          roomCode: 'DONE99',
          relayBaseUrl: fbUrl,
        ),
      );
      final draftSetup = JetLagGame.createDefault(
        id: 'setup-id',
        name: 'Setup Draft',
      ).copyWith(
        updatedAt: DateTime(2026, 6, 1, 14, 0),
        phase: GamePhase.setup,
        lobby: const GameLobbyState(
          enabled: true,
          liveSyncEnabled: true,
          roomCode: 'DRFT88',
          relayBaseUrl: fbUrl,
        ),
      );

      final store = _MemoryStorageService();
      await store.saveAll([older, newer, ended, draftSetup], 'newer-id');

      final controller = GameController(
        storage: store,
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
        notificationService: _FakeNotificationService(),
      );
      await controller.initialize();

      expect(
        controller.activeLobbyGames.map((g) => g.id).toList(),
        ['newer-id', 'older-id'],
      );

      // Leave background (non-active) lobby first without leaving current game
      await controller.leaveLobbyByGameId('older-id');
      expect(controller.activeGame.id, 'newer-id');
      expect(
        controller.activeLobbyGames.map((g) => g.id).toList(),
        ['newer-id'],
      );
      expect(
        deletedPaths.any(
          (p) => p.contains('${LobbySyncService.topicForRoom('OLDR01')}/players/me.json'),
        ),
        isTrue,
      );
      expect(
        postedControls.any(
          (e) =>
              e['action'] == 'player_left' &&
              e['leftPlayerId'] == 'me' &&
              e['newHostId'] == 'ally',
        ),
        isTrue,
      );

      // Now leave the current active lobby via leaveLobbyByGameId
      await controller.leaveLobbyByGameId('newer-id');
      expect(controller.activeLobbyGames, isEmpty);
      expect(controller.phase, GamePhase.setup);
      expect(
        deletedPaths.any(
          (p) => p.contains('${LobbySyncService.topicForRoom('NEWR02')}/players/me.json'),
        ),
        isTrue,
      );

      controller.dispose();
    });

    test(
        'Firebase empty-array stripping & closed Hider app startup do not resurrect questions deleted by Seeker',
        () async {
      const fbUrl =
          'https://jetlag-test-default-rtdb.europe-west1.firebasedatabase.app';
      final client =
          _FakeFirebaseDb(stripEmpty: true, applyDeletes: false).createClient();

      final hiderStore = _MemoryStorageService();
      final hiderNotifs = _FakeNotificationService();
      final hider = GameController(
        storage: hiderStore,
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
        notificationService: hiderNotifs,
      );
      await hider.initialize();
      await hider.updateLobbyConfig(relayBaseUrl: fbUrl);
      await hider.setPresetCircleGameArea(const GeoPoint(47.3769, 8.5417), 5000);
      await hider.setStationSourceMode(StationSourceMode.custom);
      await hider.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
      await hider.setRole(PlayerRole.hider);
      await hider.finishHostSetupAndOpenLobby(roomCode: 'FDEL01');
      await hider.setGroupGpsManual(
        team: PlayerRole.hider,
        location: const GeoPoint(47.3779, 8.5402),
        publishIfLive: true,
      );

      final seeker = GameController(
        storage: _MemoryStorageService(),
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
        notificationService: _FakeNotificationService(),
      );
      await seeker.initialize();
      await seeker.joinLobbyFromCode(
        'FDEL01',
        relayBaseUrl: fbUrl,
        playerName: 'Seeker1',
        role: PlayerRole.seeker,
      );

      await hider.startGameFromLobby(hidingDurationSecondsOverride: 0);
      await hider.setHidingStation(const GeoPoint(47.3779, 8.5402));
      await hider.confirmHidingZoneAndStartPlaying();
      await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);

      // Seeker asks a question whose wait expires while Hider app is closed
      final dueAt = DateTime.now().millisecondsSinceEpoch - 5000;
      await seeker.addRadarQuestion(
        center: const GeoPoint(47.3769, 8.5417),
        radiusMeters: 1500,
        isHit: true,
        answerAvailableAtEpochMs: dueAt,
      );
      // Hider receives it while open and persists it, then closes app
      await hider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(hider.activeGame.questions.length, 1);
      final qId = hider.activeGame.questions.single.id;
      hider.dispose();

      // Seeker deletes the question while Hider app is closed (Firebase drops empty `questions: []`)
      await seeker.removeQuestion(qId);
      expect(seeker.activeGame.questions, isEmpty);

      // Hider reopens app (cold start) OR headless background isolate wakes up
      final reopenedHider = GameController(
        storage: hiderStore,
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
        notificationService: hiderNotifs,
        isHeadlessBackground: true,
      );
      await reopenedHider.initialize(restorePendingNotifications: true);
      await reopenedHider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);

      // Hider cleanly syncs empty questions and cancels stale pending notification
      expect(reopenedHider.activeGame.questions, isEmpty);
      expect(
        hiderNotifs.cancelled,
        contains(GameController.pendingQuestionNotificationId(qId)),
      );

      // Seeker remains clean with 0 questions (deleted question was NOT resurrected)
      await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(seeker.activeGame.questions, isEmpty);

      reopenedHider.dispose();
      seeker.dispose();
    });

    test(
        'beginRoundOverTimeBonus skips time bonus wait page cleanly when no Hider is present',
        () async {
      final mockClient = MockClient((_) async => http.Response('{}', 200));
      final controller = GameController(
        storage: _MemoryStorageService(),
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: mockClient),
        notificationService: _FakeNotificationService(),
      );
      await controller.initialize();
      await controller.setPresetCircleGameArea(const GeoPoint(47.3769, 8.5417), 5000);
      await controller.setStationSourceMode(StationSourceMode.custom);
      await controller.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
      await controller.updateLobbyConfig(playerName: 'Solo', debugModeEnabled: true);
      await controller.setRole(PlayerRole.hider);
      await controller.finishHostSetupAndOpenLobby(
        roomCode: 'SOLO01',
        publishSetup: false,
      );
      await controller.startGameFromLobby(hidingDurationSecondsOverride: 0);
      await controller.confirmHidingZoneAndStartPlaying(
        station: const GeoPoint(47.3779, 8.5402),
      );

      // Debug-switch to Seeker so there is no Hider left in the lobby
      await controller.setRole(PlayerRole.seeker, forceDebug: true);
      expect(controller.phase, GamePhase.playing);

      final res = await controller.beginRoundOverTimeBonus(baseElapsedSeconds: 120);
      expect(res.isSuccess, isTrue);
      // Skipped GamePhase.endingRound and jumped straight to Round 2 Lobby
      expect(controller.phase, GamePhase.lobby);
      expect(controller.roundNumber, 2);
      expect(controller.roundHistory.length, 1);
      expect(controller.roundHistory.single.durationSeconds, 120);

      controller.dispose();
    });

    test(
        'closed-app background process streams GPS, uses silent background fix without prompting, pushes SSE questions & curses, and stops GPS after leaving lobby',
        () async {
      const fbUrl =
          'https://jetlag-test-default-rtdb.europe-west1.firebasedatabase.app';
      final restClient = _FakeFirebaseDb().createClient();

      final sseController = StreamController<List<int>>.broadcast();
      final sseClient = MockClient.streaming((req, bodyStream) async {
        return http.StreamedResponse(sseController.stream, 200);
      });

      final bgGpsService = _HeadlessBgTestLocationService();
      final hiderStore = _MemoryStorageService();
      final fgHider = GameController(
        storage: hiderStore,
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: restClient),
        notificationService: _FakeNotificationService(),
      );
      await fgHider.initialize();
      await fgHider.updateLobbyConfig(relayBaseUrl: fbUrl);
      await fgHider.setPresetCircleGameArea(
        const GeoPoint(47.3769, 8.5417),
        5000,
      );
      await fgHider.setStationSourceMode(StationSourceMode.custom);
      await fgHider.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
      await fgHider.setRole(PlayerRole.hider);
      await fgHider.finishHostSetupAndOpenLobby(roomCode: 'BGALL1');
      await fgHider.setBackgroundGpsEnabled(true);
      await fgHider.setGpsSharingEnabled(true);
      await fgHider.startGameFromLobby(hidingDurationSecondsOverride: 0);
      await fgHider.setHidingStation(const GeoPoint(47.3779, 8.5402));
      await fgHider.confirmHidingZoneAndStartPlaying();

      final seeker = GameController(
        storage: _MemoryStorageService(),
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: restClient),
        notificationService: _FakeNotificationService(),
      );
      await seeker.initialize();
      await seeker.joinLobbyFromCode(
        'BGALL1',
        relayBaseUrl: fbUrl,
        playerName: 'Seeker1',
        role: PlayerRole.seeker,
      );
      expect(seeker.phase, GamePhase.playing);

      // Simulate user closing the Hider app -> headless background isolate launches
      fgHider.dispose();
      final bgNotifs = _FakeNotificationService();
      final headlessHider = GameController(
        storage: hiderStore,
        locationService: bgGpsService,
        lobbySyncService: LobbySyncService(
          client: restClient,
          streamClientFactory: () => sseClient,
        ),
        notificationService: bgNotifs,
        isHeadlessBackground: true,
      );
      await headlessHider.initialize(restorePendingNotifications: true);
      await pumpEventQueue(times: 30);

      // 1. Background stream attaches in closed-app mode without calling UI getCurrentLocation
      expect(bgGpsService.watchCalls, greaterThanOrEqualTo(1));
      expect(bgGpsService.interactiveCalls, 0);

      // 2. Closed-app continuous GPS stream publishes moved fix -> Seeker sees it on Firebase
      const movedFix1 = GeoPoint(47.3810, 8.5455);
      bgGpsService.streamController.add(movedFix1);
      await pumpEventQueue(times: 30);
      await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(seeker.lobby.hiderGroupGps, isNotNull);
      expect(
        seeker.lobby.hiderGroupGps!.location.latitude,
        closeTo(movedFix1.latitude, 1e-5),
      );

      // 3. Closed-app silent getBackgroundLocation refresh works without UI prompt
      const movedFix2 = GeoPoint(47.3850, 8.5500);
      bgGpsService.backgroundFix = movedFix2;
      bgGpsService.lastFetched = DateTime.now();
      await headlessHider.fetchCurrentLocation(silent: true);
      await pumpEventQueue(times: 20);
      expect(bgGpsService.backgroundCalls, greaterThanOrEqualTo(1));
      expect(bgGpsService.interactiveCalls, 0);
      await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(
        seeker.lobby.hiderGroupGps!.location.latitude,
        closeTo(movedFix2.latitude, 1e-5),
      );

      // 4. Seeker asks auto-answer question -> Firebase SSE wakes closed Hider app -> pushes "New Question" with Send Answer action
      await seeker.autoAnswerRadar(
        center: const GeoPoint(47.3769, 8.5417),
        radiusMeters: 2500,
      );
      sseController.add(utf8.encode('event: keep-alive\ndata: null\n\n'));
      sseController.add(utf8.encode('event: put\ndata: {"path":"/questions"}\n\n'));
      await Future<void>.delayed(const Duration(milliseconds: 350));
      await pumpEventQueue(times: 30);

      expect(headlessHider.activeGame.questions.length, 1);
      expect(headlessHider.activeGame.questions.single.isWaitingForAnswer, isTrue);
      expect(
        bgNotifs.sent.any(
          (n) => n.title == 'New Question' && n.includeAnswerAction,
        ),
        isTrue,
      );

      // 5. Leaving lobby stops closed-app GPS tracking cleanly (privacy rule)
      await headlessHider.leaveLobby();
      expect(headlessHider.isBackgroundTrackingActive, isFalse);
      final countBeforeExtraGps = bgGpsService.backgroundCalls;
      bgGpsService.streamController.add(const GeoPoint(48.0, 9.0));
      await pumpEventQueue(times: 10);
      expect(bgGpsService.backgroundCalls, countBeforeExtraGps);
      expect(headlessHider.currentLocation, isNot(const GeoPoint(48.0, 9.0)));

      await sseController.close();
      headlessHider.dispose();
      seeker.dispose();
    });

    test(
        'BackgroundLocationReadiness parses native state and native location updates stream cleanly into controller',
        () async {
      final ready = BackgroundLocationReadiness.fromMap({
        'hasLocationPermission': true,
        'hasBackgroundLocationPermission': true,
        'ignoringBatteryOptimizations': true,
        'locationServiceEnabled': true,
        'foregroundLocationServiceActive': true,
      });
      expect(ready, isNotNull);
      expect(ready!.isFullyReadyForClosedAppGps, isTrue);

      final missingBg = BackgroundLocationReadiness.fromMap({
        'hasLocationPermission': true,
        'hasBackgroundLocationPermission': false,
        'ignoringBatteryOptimizations': false,
        'locationServiceEnabled': true,
        'foregroundLocationServiceActive': false,
      });
      expect(missingBg, isNotNull);
      expect(missingBg!.isFullyReadyForClosedAppGps, isFalse);
      expect(missingBg.needsBackgroundPermission, isTrue);
      expect(missingBg.needsBatteryExemption, isTrue);

      final client = MockClient((req) async {
        if (req.method == 'PUT' && req.url.path.endsWith('/group_gps.json')) {
          return http.Response('{}', 200);
        }
        return http.Response('{}', 200);
      });

      final bgGpsService = _HeadlessBgTestLocationService();
      final controller = GameController(
        lobbySyncService: LobbySyncService(client: client),
        locationService: bgGpsService,
        storage: _MemoryStorageService(),
        notificationService: _FakeNotificationService(),
        isHeadlessBackground: true,
      );
      await controller.initialize();
      await controller.setPresetCircleGameArea(
        const GeoPoint(47.3769, 8.5417),
        5000,
      );
      await controller.hostLobby(roomCode: 'NATV1');
      await controller.completeSetup();
      await controller.setRole(PlayerRole.hider, forceDebug: true);
      await controller.setBackgroundGpsEnabled(true);
      await controller.setGpsSharingEnabled(true);
      await pumpEventQueue(times: 20);
      expect(controller.isBackgroundTrackingActive, isTrue);

      // Stream error pauses stream and retries automatically instead of dying silently
      bgGpsService.streamController.addError(StateError('transient gps error'));
      await pumpEventQueue(times: 10);
      expect(controller.locationError, contains('transient gps error'));

      // Leaving lobby stops accepting any further background fixes
      await controller.leaveLobby();
      expect(controller.isBackgroundTrackingActive, isFalse);
      controller.dispose();
    });

    test(
        'background GPS continues broadcasting to an open Firebase lobby even when active slot is on Main Menu/setup',
        () async {
      final publishedUrls = <Uri>[];
      final client = MockClient((req) async {
        if (req.method == 'PUT' && req.url.path.contains('/gps/')) {
          publishedUrls.add(req.url);
        }
        return http.Response('{}', 200);
      });

      final bgGpsService = _HeadlessBgTestLocationService();
      final controller = GameController(
        lobbySyncService: LobbySyncService(client: client),
        locationService: bgGpsService,
        storage: _MemoryStorageService(),
        notificationService: _FakeNotificationService(),
      );
      await controller.initialize();
      await controller.updateLobbyConfig(
        relayBaseUrl: 'https://test-proj.firebasedatabase.app',
      );
      await controller.setPresetCircleGameArea(
        const GeoPoint(47.3769, 8.5417),
        5000,
      );
      await controller.hostLobby(roomCode: 'MULTI1');
      await controller.completeSetup();
      await controller.setRole(PlayerRole.hider, forceDebug: true);
      await controller.setGpsSharingEnabled(true);

      // Simulate starting another setup slot while MULTI1 stays open
      await controller.beginHostSetupDraft();
      expect(controller.phase, GamePhase.setup);
      expect(controller.isBackgroundTrackingActive, isTrue);

      publishedUrls.clear();
      bgGpsService.streamController.add(const GeoPoint(47.3900, 8.5550));
      await pumpEventQueue(times: 25);
      expect(
        publishedUrls.any(
          (u) => u.path.endsWith('/rooms/jetlag-hs-multi1/gps/hider.json'),
        ),
        isTrue,
      );

      await controller.leaveLobbyByGameId(controller.activeLobbyGames.single.id);
      expect(controller.isBackgroundTrackingActive, isFalse);
      controller.dispose();
    });

    test(
        'late-joiner entering mid-round can edit player name until the round finishes',
        () async {
      final roomMessages = <String>[];
      final client = MockClient((req) async {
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
                'time': 95000 + e.key,
                'message': e.value,
              }),
            )
            .join('\n');
        return http.Response(ndjson, 200);
      });

      final host = GameController(
        storage: _MemoryStorageService(),
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await host.initialize();
      await host.setPresetCircleGameArea(const GeoPoint(47.3769, 8.5417), 8000);
      await host.setStationSourceMode(StationSourceMode.custom);
      await host.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
      await host.setRole(PlayerRole.hider);
      await host.updateLobbyConfig(playerName: 'HostA');
      await host.finishHostSetupAndOpenLobby(roomCode: 'JET-LATE');
      await host.startGameFromLobby();
      await host.completeHidingTimerNow();
      await host.confirmHidingZoneAndStartPlaying(
        station: const GeoPoint(47.3779, 8.5402),
      );
      expect(host.phase, GamePhase.playing);
      expect(host.isPlayerNameLocked, isTrue);

      final lateJoiner = GameController(
        storage: _MemoryStorageService(),
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await lateJoiner.initialize();
      final pulled = await lateJoiner.joinLobbyAndPullSetup(
        'JET-LATE',
        playerName: 'TempName',
      );
      expect(pulled.isSuccess, isTrue);
      expect(lateJoiner.phase, GamePhase.playing);
      expect(lateJoiner.lobby.joinedMidRound, isTrue);
      expect(lateJoiner.isPlayerNameLocked, isFalse);

      await lateJoiner.updateLobbyConfig(playerName: 'ChosenName');
      expect(lateJoiner.lobby.playerName, 'ChosenName');

      // Once the Hider ends the round and late-joiner syncs round_over, the name locks for future rounds.
      await host.endRoundAndPrepareNextRound();
      await lateJoiner.syncLobbyNow();
      expect(lateJoiner.lobby.joinedMidRound, isFalse);
      expect(lateJoiner.isPlayerNameLocked, isTrue);

      host.dispose();
      lateJoiner.dispose();
    });

    test(
        'automatic syncLobbyNow keeps isManualSyncingLobby false while manual sync sets it true',
        () async {
      Completer<http.Response>? pendingPoll;
      final client = MockClient((req) async {
        final active = pendingPoll;
        if (active != null && !active.isCompleted) {
          return active.future;
        }
        return http.Response('{}', 200);
      });
      final controller = GameController(
        storage: _MemoryStorageService(),
        locationService: _FakeLocationService(),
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
      await controller.hostLobby(roomCode: 'SYNC1');
      await controller.completeSetup();

      pendingPoll = Completer<http.Response>();
      final autoFuture = controller.syncLobbyNow(fetchLocationFirst: false);
      await pumpEventQueue(times: 5);
      expect(controller.isSyncingLobby, isTrue);
      expect(controller.isManualSyncingLobby, isFalse);

      pendingPoll.complete(http.Response('{}', 200));
      await autoFuture;
      expect(controller.isSyncingLobby, isFalse);
      expect(controller.isManualSyncingLobby, isFalse);

      pendingPoll = Completer<http.Response>();
      final manualFuture = controller.syncLobbyNow(
        fetchLocationFirst: false,
        forcePoll: true,
        manual: true,
      );
      await pumpEventQueue(times: 5);
      expect(controller.isSyncingLobby, isTrue);
      expect(controller.isManualSyncingLobby, isTrue);

      pendingPoll.complete(http.Response('{}', 200));
      await manualFuture;
      expect(controller.isSyncingLobby, isFalse);
      expect(controller.isManualSyncingLobby, isFalse);

      controller.dispose();
    });

    test(
        'FirebaseSecurityService attaches auth & App Check tokens, hostUid, members/<uid>, and cleans membership on leave',
        () async {
      // Unconfigured SDK fails open cleanly in tests / before google-services.json.
      final defaultSecurity = FirebaseSecurityService();
      await defaultSecurity.initialize();
      expect(defaultSecurity.isSdkConfigured, isFalse);
      expect(await defaultSecurity.getAuthIdToken(), isNull);
      expect(await defaultSecurity.getAppCheckToken(), isNull);

      final recordedReqs = <({
        String method,
        Uri url,
        Map<String, String> headers,
        String body,
      })>[];
      const fbUrl = 'https://secure-test-default-rtdb.europe-west1.firebasedatabase.app';
      final client = MockClient((req) async {
        recordedReqs.add((
          method: req.method,
          url: req.url,
          headers: Map<String, String>.from(req.headers),
          body: req.body,
        ));
        return http.Response('{}', 200);
      });

      final hostSecurity = FirebaseSecurityService.fake(
        uid: 'uid-host-1',
        authTokenProvider: ({bool forceRefresh = false}) async => 'jwt-host-1',
        appCheckTokenProvider: ({bool forceRefresh = false}) async =>
            'appcheck-host-1',
      );
      final hostSync = LobbySyncService(
        client: client,
        firebaseSecurityService: hostSecurity,
      );
      final hostController = GameController(
        storage: _MemoryStorageService(),
        locationService: _FakeLocationService(),
        firebaseSecurityService: hostSecurity,
        lobbySyncService: hostSync,
        notificationService: _FakeNotificationService(),
      );
      await hostController.initialize();
      await hostController.updateLobbyConfig(relayBaseUrl: fbUrl);
      await hostController.setPresetCircleGameArea(
        const GeoPoint(47.3769, 8.5417),
        5000,
      );
      await hostController.hostLobby(roomCode: 'SECROOM123');
      await hostController.completeSetup();

      expect(
        recordedReqs.any(
          (r) =>
              r.method == 'PUT' &&
              r.url.path == '/rooms/jetlag-hs-secroom123/hostUid.json' &&
              r.url.queryParameters['auth'] == 'jwt-host-1' &&
              r.headers['X-Firebase-AppCheck'] == 'appcheck-host-1' &&
              jsonDecode(r.body) == 'uid-host-1',
        ),
        isTrue,
      );
      expect(
        recordedReqs.any(
          (r) =>
              r.method == 'PUT' &&
              r.url.path ==
                  '/rooms/jetlag-hs-secroom123/members/uid-host-1.json' &&
              r.url.queryParameters['auth'] == 'jwt-host-1' &&
              r.headers['X-Firebase-AppCheck'] == 'appcheck-host-1' &&
              r.body == 'true',
        ),
        isTrue,
      );
      expect(
        recordedReqs.any(
          (r) =>
              r.method == 'PUT' &&
              r.url.path == '/rooms/jetlag-hs-secroom123/setup.json' &&
              r.url.queryParameters['auth'] == 'jwt-host-1' &&
              r.headers['X-Firebase-AppCheck'] == 'appcheck-host-1',
        ),
        isTrue,
      );

      // Guest poll registers /members/<guestUid> before polling /rooms/<room>.json.
      recordedReqs.clear();
      final guestSecurity = FirebaseSecurityService.fake(
        uid: 'uid-guest-2',
        authTokenProvider: ({bool forceRefresh = false}) async => 'jwt-guest-2',
        appCheckTokenProvider: ({bool forceRefresh = false}) async =>
            'appcheck-guest-2',
      );
      final guestSync = LobbySyncService(
        client: client,
        firebaseSecurityService: guestSecurity,
      );
      final pollRes = await guestSync.pollRoom(
        roomCode: 'SECROOM123',
        relayBaseUrl: fbUrl,
      );
      expect(pollRes.isSuccess, isTrue);
      final memberIdx = recordedReqs.indexWhere(
        (r) =>
            r.method == 'PUT' &&
            r.url.path == '/rooms/jetlag-hs-secroom123/members/uid-guest-2.json',
      );
      final getIdx = recordedReqs.indexWhere(
        (r) =>
            r.method == 'GET' &&
            r.url.path == '/rooms/jetlag-hs-secroom123.json',
      );
      expect(memberIdx, greaterThanOrEqualTo(0));
      expect(getIdx, greaterThan(memberIdx));
      expect(recordedReqs[memberIdx].url.queryParameters['auth'], 'jwt-guest-2');
      expect(
        recordedReqs[memberIdx].headers['X-Firebase-AppCheck'],
        'appcheck-guest-2',
      );
      expect(recordedReqs[getIdx].url.queryParameters['auth'], 'jwt-guest-2');
      expect(
        recordedReqs[getIdx].headers['X-Firebase-AppCheck'],
        'appcheck-guest-2',
      );

      // Leaving removes host membership node with auth & App Check headers.
      recordedReqs.clear();
      await hostController.leaveLobby();
      expect(
        recordedReqs.any(
          (r) =>
              r.method == 'DELETE' &&
              r.url.path ==
                  '/rooms/jetlag-hs-secroom123/members/uid-host-1.json' &&
              r.url.queryParameters['auth'] == 'jwt-host-1' &&
              r.headers['X-Firebase-AppCheck'] == 'appcheck-host-1',
        ),
        isTrue,
      );

      hostController.dispose();
    });

    test(
        'fresh stationary GPS updates refresh lastLocationFetchedAt without overwriting another team member pin',
        () async {
      final gpsPutCount = <String, int>{};
      final client = MockClient((req) async {
        if (req.method == 'PUT' && req.url.path.contains('/gps/')) {
          gpsPutCount[req.url.path] = (gpsPutCount[req.url.path] ?? 0) + 1;
        }
        return http.Response('{}', 200);
      });

      final streamLoc = _HeadlessBgTestLocationService();
      final controller = GameController(
        storage: _MemoryStorageService(),
        locationService: streamLoc,
        lobbySyncService: LobbySyncService(client: client),
        notificationService: _FakeNotificationService(),
      );
      await controller.initialize();
      await controller.updateLobbyConfig(
        relayBaseUrl: 'https://test-proj.firebasedatabase.app',
      );
      await controller.setPresetCircleGameArea(
        const GeoPoint(47.3769, 8.5417),
        5000,
      );
      await controller.hostLobby(roomCode: 'STN01');
      await controller.completeSetup();
      await controller.setRole(PlayerRole.hider, forceDebug: true);
      await controller.setGpsSharingEnabled(true);

      // 1. Fresh GPS fix at same coordinate updates lastLocationFetchedAt regardless of movement
      const samePoint = GeoPoint(47.3769, 8.5417);
      streamLoc.streamController.add(samePoint);
      await pumpEventQueue(times: 20);
      final firstAt = controller.lastLocationFetchedAt;
      expect(firstAt, isNotNull);
      expect(
        gpsPutCount['/rooms/jetlag-hs-stn01/gps/hider.json'],
        1,
      );

      await Future<void>.delayed(const Duration(milliseconds: 20));
      streamLoc.streamController.add(samePoint);
      await pumpEventQueue(times: 20);
      final secondAt = controller.lastLocationFetchedAt;
      expect(secondAt, isNotNull);
      expect(secondAt!.isAfter(firstAt!), isTrue);

      // 2. If another teammate or Mock Debug owns the team pin elsewhere, a stationary
      // device's identical GPS tick does NOT overwrite it.
      await controller.setGroupGpsManual(
        team: PlayerRole.hider,
        location: const GeoPoint(47.3900, 8.5600),
        sender: 'Mock Debug',
        publishIfLive: true,
      );
      await pumpEventQueue(times: 20);
      final putsBeforeStationary =
          gpsPutCount['/rooms/jetlag-hs-stn01/gps/hider.json'] ?? 0;
      streamLoc.streamController.add(samePoint);
      await pumpEventQueue(times: 20);
      expect(
        gpsPutCount['/rooms/jetlag-hs-stn01/gps/hider.json'] ?? 0,
        putsBeforeStationary,
      );
      expect(controller.lobby.hiderGroupGps!.location.latitude, closeTo(47.3900, 1e-4));

      controller.dispose();
    });

    test(
        'open-app stationary GPS reclaims opposing-team Pick Map override after 4s but defers to active same-team teammate',
        () async {
      final putPayloads = <Map<String, dynamic>>[];
      Map<String, dynamic> remoteRoom = <String, dynamic>{};
      final client = MockClient((req) async {
        if (req.method == 'PUT' && req.url.path.contains('/gps/seeker.json')) {
          putPayloads.add(jsonDecode(req.body) as Map<String, dynamic>);
          return http.Response('{}', 200);
        }
        if (req.method == 'GET') {
          final path = req.url.path;
          if (path.endsWith('/jetlag-hs-fg01.json')) {
            return http.Response(jsonEncode(remoteRoom), 200);
          }
          const prefix = '/rooms/jetlag-hs-fg01/';
          if (path.startsWith(prefix) && path.endsWith('.json')) {
            final sub = path.substring(prefix.length, path.length - 5);
            dynamic cur = remoteRoom;
            for (final seg in sub.split('/')) {
              if (cur is Map<String, dynamic>) {
                cur = cur[seg];
              } else {
                cur = null;
                break;
              }
            }
            return http.Response(jsonEncode(cur), 200);
          }
        }
        return http.Response('{}', 200);
      });

      final streamLoc = _HeadlessBgTestLocationService();
      final controller = GameController(
        storage: _MemoryStorageService(),
        locationService: streamLoc,
        lobbySyncService: LobbySyncService(client: client),
        notificationService: _FakeNotificationService(),
      );
      await controller.initialize();
      await controller.updateLobbyConfig(
        relayBaseUrl: 'https://test-proj.firebasedatabase.app',
      );
      await controller.setPresetCircleGameArea(
        const GeoPoint(47.3769, 8.5417),
        5000,
      );
      await controller.hostLobby(roomCode: 'FG01');
      await controller.completeSetup();
      await controller.setRole(PlayerRole.seeker, forceDebug: true);
      await controller.setGpsSharingEnabled(true);

      // 1. Initial live fix publishes Seeker position.
      const realPos = GeoPoint(47.3769, 8.5417);
      streamLoc.streamController.add(realPos);
      await pumpEventQueue(times: 20);
      expect(putPayloads.length, 1);

      // 2. Opposing-team device (e.g. Linux Hider) overrides Seeker pin with Pick Map.
      await controller.setGroupGpsManual(
        team: PlayerRole.seeker,
        location: const GeoPoint(47.4100, 8.5900),
        sender: 'Mock Debug',
        publishIfLive: false,
      );
      await pumpEventQueue(times: 10);
      expect(controller.lobby.seekerGroupGps!.location.latitude, closeTo(47.4100, 1e-4));

      // After 4s, a fresh stationary live GPS fix from the Seeker phone reclaims the pin!
      await Future<void>.delayed(const Duration(milliseconds: 4100));
      streamLoc.streamController.add(realPos);
      await pumpEventQueue(times: 20);
      expect(putPayloads.length, 2);
      expect(controller.lobby.seekerGroupGps!.location.latitude, closeTo(47.3769, 1e-4));

      // 3. If a REAL teammate on the SAME team (Seeker) freshly updated the pin,
      // a stationary Seeker defers and does NOT overwrite that teammate.
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      remoteRoom = {
        'players': {
          'teammate-seeker-2': {
            'id': 'teammate-seeker-2',
            'name': 'Sam',
            'role': 'seeker',
            'hasGps': true,
            'updatedAtEpochMs': nowMs,
          },
        },
        'gps': {
          'seeker': {
            'kind': 'group_gps',
            'team': 'seeker',
            'lat': 47.4200,
            'lng': 8.6000,
            'sender': 'Sam',
            'senderId': 'teammate-seeker-2',
            'ts': nowMs + 100,
          },
        },
      };
      await controller.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(controller.lobby.seekerGroupGps!.senderId, 'teammate-seeker-2');
      expect(controller.lobby.seekerGroupGps!.location.latitude, closeTo(47.4200, 1e-4));

      await Future<void>.delayed(const Duration(milliseconds: 4100));
      streamLoc.streamController.add(realPos);
      await pumpEventQueue(times: 20);
      expect(putPayloads.length, 2);
      expect(controller.lobby.seekerGroupGps!.location.latitude, closeTo(47.4200, 1e-4));

      controller.dispose();
    });

    test(
        'Firebase bandwidth optimization: compact setup, zero setup re-downloads, direct live-subpath SSE deltas, and compact question geometry hydration',
        () async {
      const fbUrl =
          'https://jetlag-test-default-rtdb.europe-west1.firebasedatabase.app';
      final fbDb = _FakeFirebaseDb();
      final getPaths = <String>[];
      final putBodiesByPath = <String, String>{};
      final innerClient = fbDb.createClient();
      final trackingClient = MockClient((req) async {
        if (req.method == 'GET') {
          getPaths.add(req.url.path);
        } else if (req.method == 'PUT') {
          putBodiesByPath[req.url.path] = req.body;
        }
        final forwarded = http.Request(req.method, req.url)
          ..headers.addAll(req.headers)
          ..bodyBytes = req.bodyBytes;
        return innerClient.send(forwarded).then(http.Response.fromStream);
      });

      final regionPoly = [
        const GeoPoint(51.40, 6.95),
        const GeoPoint(51.40, 7.12),
        const GeoPoint(51.52, 7.12),
        const GeoPoint(51.52, 6.95),
      ];
      final riverLine = [
        const GeoPoint(51.41, 6.96),
        const GeoPoint(51.46, 7.04),
        const GeoPoint(51.50, 7.10),
      ];
      final hospitalPins = [
        for (var i = 0; i < 20; i++)
          LandmarkPin(
            name: 'Hospital $i',
            location: GeoPoint(51.41 + i * 0.004, 6.97 + i * 0.005),
          ),
      ];

      final host = GameController(
        storage: _MemoryStorageService(),
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: trackingClient),
        notificationService: _FakeNotificationService(),
      );
      await host.initialize();
      await host.updateLobbyConfig(relayBaseUrl: fbUrl);
      await host.applyRegionPlace(
        RegionPlace(
          id: 'rel_essen',
          name: 'Essen',
          displayName: 'Essen',
          placeType: 'city',
          center: const GeoPoint(51.46, 7.03),
          boundaryPolygon: regionPoly,
          hasExactPolygon: true,
        ),
      );
      await host.setStationsAndDistrictsForTest(
        stations: const [
          TrainStation(
            id: 'st_ehbf',
            name: 'Essen Hbf',
            location: GeoPoint(51.451, 7.014),
            source: StationSource.api,
          ),
        ],
        districts: [
          DistrictBoundary(
            id: 'd_mitte',
            name: 'Mitte',
            points: regionPoly,
          ),
        ],
        cachedLandmarks: {MeasuringCategory.hospital.name: hospitalPins},
        waterFeatures: [
          WaterFeature(
            id: 'wf_ruhr',
            name: 'Ruhr',
            polylines: [riverLine],
          ),
        ],
      );
      await host.setRole(PlayerRole.hider);
      await host.hostLobby(roomCode: 'BWOPT1');

      // 1. Setup payload is compact (not pretty-printed with newlines/indentation).
      final setupBody =
          putBodiesByPath['/rooms/jetlag-hs-bwopt1/setup.json'] ?? '';
      expect(setupBody, isNotEmpty);
      final setupDataStr =
          (jsonDecode(setupBody) as Map<String, dynamic>)['data'] as String;
      expect(setupDataStr, isNot(contains('\n  ')));
      expect(host.lobby.lastSetupSyncedAtMs, isNotNull);

      // 2. Host polls NEVER download /setup or the room root.
      getPaths.clear();
      await host.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(
        getPaths.any(
          (p) =>
              p == '/rooms/jetlag-hs-bwopt1.json' ||
              p == '/rooms/jetlag-hs-bwopt1/setup.json',
        ),
        isFalse,
      );

      // 3. Guest joins -> downloads setup once & records lastSetupSyncedAtMs.
      getPaths.clear();
      final guestSsePaths = <String>[];
      final sseControllers = <String, StreamController<List<int>>>{};
      final sseClient = MockClient.streaming((req, _) async {
        guestSsePaths.add(req.url.path);
        final ctrl = StreamController<List<int>>.broadcast();
        sseControllers[req.url.path] = ctrl;
        return http.StreamedResponse(ctrl.stream, 200);
      });

      final guest = GameController(
        storage: _MemoryStorageService(),
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(
          client: trackingClient,
          streamClientFactory: () => sseClient,
        ),
        notificationService: _FakeNotificationService(),
      );
      await guest.initialize();
      await guest.joinLobbyFromCode(
        'BWOPT1',
        relayBaseUrl: fbUrl,
        playerName: 'Seeker1',
        role: PlayerRole.seeker,
      );
      expect(guest.lobby.lastSetupSyncedAtMs, isNotNull);

      // Subsequent Guest polls ONLY touch live subpaths + 13-byte /setup/ts.json (never /setup.json or room root!).
      getPaths.clear();
      await guest.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(
        getPaths.any(
          (p) =>
              p == '/rooms/jetlag-hs-bwopt1.json' ||
              p == '/rooms/jetlag-hs-bwopt1/setup.json',
        ),
        isFalse,
      );
      expect(getPaths, contains('/rooms/jetlag-hs-bwopt1/setup/ts.json'));
      expect(getPaths, contains('/rooms/jetlag-hs-bwopt1/gps.json'));

      // 4. SSE live stream subscribes ONLY to the 5 live subpaths (never /setup or room root)
      // and applies GPS & card updates directly with ZERO follow-up REST GETs!
      await pumpEventQueue(times: 20);
      expect(
        guestSsePaths.toSet(),
        {
          '/rooms/jetlag-hs-bwopt1/gps.json',
          '/rooms/jetlag-hs-bwopt1/players.json',
          '/rooms/jetlag-hs-bwopt1/questions.json',
          '/rooms/jetlag-hs-bwopt1/cards.json',
          '/rooms/jetlag-hs-bwopt1/controls.json',
        },
      );
      getPaths.clear();
      // Emit initial empty/current snapshots for all 5 subpaths
      for (final path in guestSsePaths) {
        sseControllers[path]!.add(
          utf8.encode('event: put\ndata: {"path":"/","data":null}\n\n'),
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 180));
      // Push incremental live GPS delta on /gps.json
      final liveTs = DateTime.now().millisecondsSinceEpoch + 5000;
      sseControllers['/rooms/jetlag-hs-bwopt1/gps.json']!.add(
        utf8.encode(
          'event: put\ndata: ${jsonEncode({
                'path': '/hider',
                'data': {
                  'kind': 'group_gps',
                  'team': 'hider',
                  'lat': 51.4812,
                  'lng': 7.0511,
                  'sender': 'Host',
                  'senderId': host.localPlayerId,
                  'ts': liveTs,
                },
              })}\n\n',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 180));
      await pumpEventQueue(times: 20);
      expect(guest.lobby.hiderGroupGps, isNotNull);
      expect(
        guest.lobby.hiderGroupGps!.location.latitude,
        closeTo(51.4812, 1e-4),
      );
      // ZERO follow-up REST GETs triggered by the SSE delta!
      expect(getPaths, isEmpty);

      // 5. Question geometry deduplication: border/water/landmark geometry is
      // stripped on /questions upload and seamlessly hydrated on the receiver.
      final borderQ = MeasuringQuestion(
        id: 'q_border',
        createdAt: DateTime(2026, 12, 25),
        isActive: true,
        seekerPosition: const GeoPoint(51.45, 7.01),
        landmarks: const [],
        borderPolygons: guest.activeGame.effectiveRegionPolygons,
        category: MeasuringCategory.border,
        isCloser: true,
      );
      final waterQ = MeasuringQuestion(
        id: 'q_water',
        createdAt: DateTime(2026, 12, 25),
        isActive: true,
        seekerPosition: const GeoPoint(51.45, 7.01),
        landmarks: const [],
        waterPolylines: [riverLine],
        category: MeasuringCategory.coastlineOrWater,
        isCloser: true,
      );
      final hospQ = MeasuringQuestion(
        id: 'q_hosp',
        createdAt: DateTime(2026, 12, 25),
        isActive: true,
        seekerPosition: const GeoPoint(51.45, 7.01),
        landmarks: [for (final p in hospitalPins) p.location],
        category: MeasuringCategory.hospital,
        isCloser: true,
      );
      final districtQ = MatchingQuestion(
        id: 'q_dist',
        createdAt: DateTime(2026, 12, 25),
        isActive: true,
        seekerPosition: const GeoPoint(51.45, 7.01),
        landmarks: const [],
        category: MeasuringCategory.custom,
        isSame: true,
        districtName: 'Mitte',
        districtPolygon: regionPoly,
      );

      final compacted = LobbySyncService.compactQuestionsForSync(
        [borderQ, waterQ, hospQ, districtQ],
        guest.activeGame,
      );
      expect((compacted[0] as MeasuringQuestion).borderPolygons, isEmpty);
      expect((compacted[1] as MeasuringQuestion).waterPolylines, isEmpty);
      expect((compacted[2] as MeasuringQuestion).landmarks, isEmpty);
      expect((compacted[3] as MatchingQuestion).districtPolygon, isEmpty);

      final hydrated = LobbySyncService.hydrateQuestionsFromGame(
        compacted,
        host.activeGame,
      );
      expect(
        (hydrated[0] as MeasuringQuestion).borderPolygons,
        equals(borderQ.borderPolygons),
      );
      expect(
        (hydrated[1] as MeasuringQuestion).waterPolylines,
        equals(waterQ.waterPolylines),
      );
      expect(
        (hydrated[2] as MeasuringQuestion).landmarks,
        equals(hospQ.landmarks),
      );
      expect(
        (hydrated[3] as MatchingQuestion).districtPolygon,
        equals(districtQ.districtPolygon),
      );

      // 6. When Host publishes an updated setup (newer ts), Guest detects it via
      // /setup/ts.json and re-fetches /setup.json once.
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await host.renameActiveGame('Essen Updated');
      await host.publishGameSetupToLobby(manual: true);
      getPaths.clear();
      await guest.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(getPaths, contains('/rooms/jetlag-hs-bwopt1/setup/ts.json'));
      expect(getPaths, contains('/rooms/jetlag-hs-bwopt1/setup.json'));
      expect(guest.activeGame.name, 'Essen Updated');

      // And subsequent poll skips /setup.json again!
      getPaths.clear();
      await guest.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(getPaths, isNot(contains('/rooms/jetlag-hs-bwopt1/setup.json')));

      for (final c in sseControllers.values) {
        await c.close();
      }
      host.dispose();
      guest.dispose();
    });

    test(
        'GPS sharing turned off sends zero GPS data to lobby across fetch, sync, and live stream',
        () async {
      final gpsPuts = <String>[];
      final fbDb = _FakeFirebaseDb();
      final innerClient = fbDb.createClient();
      final client = MockClient((req) async {
        if (req.method == 'PUT' && req.url.path.contains('/gps/')) {
          gpsPuts.add(req.url.path);
        }
        final forwarded = http.Request(req.method, req.url)
          ..headers.addAll(req.headers)
          ..bodyBytes = req.bodyBytes;
        return innerClient.send(forwarded).then(http.Response.fromStream);
      });

      const fbUrl =
          'https://jetlag-test-default-rtdb.europe-west1.firebasedatabase.app';
      final streamLoc = _HeadlessBgTestLocationService();
      final controller = GameController(
        storage: _MemoryStorageService(),
        locationService: streamLoc,
        lobbySyncService: LobbySyncService(client: client),
        notificationService: _FakeNotificationService(),
      );
      await controller.initialize();
      await controller.updateLobbyConfig(relayBaseUrl: fbUrl);
      await controller.setPresetCircleGameArea(
        const GeoPoint(47.3769, 8.5417),
        5000,
      );
      await controller.hostLobby(roomCode: 'GPSOFF01');
      await controller.completeSetup();
      await controller.setRole(PlayerRole.hider, forceDebug: true);

      // GPS sharing is OFF by default -> local fetch works, but ZERO lobby GPS publishes!
      expect(controller.gpsSharingEnabled, isFalse);
      expect(controller.isBackgroundTrackingActive, isFalse);
      final localFix = await controller.fetchCurrentLocation();
      expect(localFix, isNotNull);
      expect(controller.currentLocation, localFix);
      expect(gpsPuts, isEmpty);
      expect(controller.lobby.hiderGroupGps, isNull);

      // Periodic lobby sync with fetchLocationFirst: true ALSO sends zero GPS!
      await controller.syncLobbyNow(fetchLocationFirst: true, forcePoll: true);
      expect(gpsPuts, isEmpty);
      expect(controller.lobby.hiderGroupGps, isNull);

      // Turning GPS sharing ON starts tracking and publishes GPS
      await controller.setGpsSharingEnabled(true);
      await pumpEventQueue(times: 20);
      expect(controller.isBackgroundTrackingActive, isTrue);
      expect(gpsPuts, isNotEmpty);

      // Turning GPS sharing OFF immediately stops tracking and blocks all further publishes
      gpsPuts.clear();
      await controller.setGpsSharingEnabled(false);
      await pumpEventQueue(times: 20);
      expect(controller.isBackgroundTrackingActive, isFalse);

      streamLoc.backgroundFix = const GeoPoint(47.3900, 8.5600);
      await controller.fetchCurrentLocation();
      await controller.syncLobbyNow(fetchLocationFirst: true, forcePoll: true);
      streamLoc.streamController.add(const GeoPoint(47.3950, 8.5650));
      await pumpEventQueue(times: 20);
      expect(gpsPuts, isEmpty);

      // Double-encoded relay URL in jetlag:// QR invite parses cleanly
      final doubleEncoded = LobbyInvite.tryParse(
        Uri.parse(
          'jetlag://join?room=GPSOFF01&relay=https%253A%252F%252Fjetlag-test-default-rtdb.europe-west1.firebasedatabase.app',
        ),
      );
      expect(doubleEncoded, isNotNull);
      expect(doubleEncoded!.roomCode, 'GPSOFF01');
      expect(doubleEncoded.relayBaseUrl, fbUrl);

      controller.dispose();
    });

    test(
        'Firebase room limit keeps at most 5 rooms and deletes older rooms when new ones are created',
        () async {
      const fbUrl =
          'https://jetlag-test-default-rtdb.europe-west1.firebasedatabase.app';
      final fbDb = _FakeFirebaseDb();
      final sync = LobbySyncService(client: fbDb.createClient());
      final sampleGame = JetLagGame.createDefault(
        id: 'g_limit',
        name: 'Ruhrgebiet',
        size: GameSize.medium,
      );

      Set<String> activeRoomTopics() {
        final rooms = fbDb.read(const ['rooms']) as Map<String, dynamic>? ?? {};
        return rooms.keys.toSet();
      }

      Map<String, dynamic> metadataMap() =>
          fbDb.read([LobbySyncService.firebaseRoomMetadataNode])
              as Map<String, dynamic>? ??
          {};

      // Create 5 rooms -> all 5 remain intact under /rooms, tracked in /room-metadata
      const codes = [
        'ROOM22222A',
        'ROOM22222B',
        'ROOM22222C',
        'ROOM22222D',
        'ROOM22222E',
      ];
      for (final code in codes) {
        final res = await sync.publishGameSetup(
          roomCode: code,
          game: sampleGame,
          relayBaseUrl: fbUrl,
        );
        expect(res.isSuccess, isTrue);
      }
      expect(activeRoomTopics().length, 5);
      expect(metadataMap().keys.toSet(), activeRoomTopics());

      // Republishing an existing room refreshes it and does NOT evict anything
      final repub = await sync.publishGameSetup(
        roomCode: 'ROOM22222A',
        game: sampleGame,
        relayBaseUrl: fbUrl,
      );
      expect(repub.isSuccess, isTrue);
      expect(activeRoomTopics().length, 5);

      // Creating a 6th room deletes the oldest room (ROOM22222B, since A was refreshed)
      final r6 = await sync.publishGameSetup(
        roomCode: 'ROOM22222F',
        game: sampleGame,
        relayBaseUrl: fbUrl,
      );
      expect(r6.isSuccess, isTrue);
      expect(activeRoomTopics().length, 5);
      expect(activeRoomTopics(), isNot(contains('jetlag-hs-room22222b')));
      expect(metadataMap().containsKey('jetlag-hs-room22222b'), isFalse);
      expect(activeRoomTopics(), contains('jetlag-hs-room22222a'));
      expect(activeRoomTopics(), contains('jetlag-hs-room22222f'));

      // Creating a 7th room deletes the next oldest (ROOM22222C)
      final r7 = await sync.publishGameSetup(
        roomCode: 'ROOM22222G',
        game: sampleGame,
        relayBaseUrl: fbUrl,
      );
      expect(r7.isSuccess, isTrue);
      expect(activeRoomTopics().length, 5);
      expect(activeRoomTopics(), isNot(contains('jetlag-hs-room22222c')));
      expect(activeRoomTopics(), contains('jetlag-hs-room22222g'));

      // Ending / deleting a room frees a slot in /room-metadata so the next create evicts nothing
      final del = await sync.deleteFirebaseRoom(
        roomCode: 'ROOM22222D',
        relayBaseUrl: fbUrl,
      );
      expect(del.isSuccess, isTrue);
      expect(activeRoomTopics().length, 4);
      expect(metadataMap().containsKey('jetlag-hs-room22222d'), isFalse);

      final r8 = await sync.publishGameSetup(
        roomCode: 'ROOM22222H',
        game: sampleGame,
        relayBaseUrl: fbUrl,
      );
      expect(r8.isSuccess, isTrue);
      expect(activeRoomTopics(), {
        'jetlag-hs-room22222a',
        'jetlag-hs-room22222e',
        'jetlag-hs-room22222f',
        'jetlag-hs-room22222g',
        'jetlag-hs-room22222h',
      });
      expect(metadataMap().keys.toSet(), activeRoomTopics());
    });

    test(
        'Unified 3-mode GPS setting defaults to off, enforces foreground-only in whileUsingApp, and enables closed-app tracking in background mode',
        () async {
      const fbUrl =
          'https://jetlag-test-default-rtdb.europe-west1.firebasedatabase.app';
      final gpsPuts = <String>[];
      final fbDb = _FakeFirebaseDb();
      final innerClient = fbDb.createClient();
      final client = MockClient((req) async {
        if (req.method == 'PUT' && req.url.path.contains('/gps/')) {
          gpsPuts.add(req.url.path);
        }
        final forwarded = http.Request(req.method, req.url)
          ..headers.addAll(req.headers)
          ..bodyBytes = req.bodyBytes;
        return innerClient.send(forwarded).then(http.Response.fromStream);
      });

      final store = _MemoryStorageService();
      final loc = _HeadlessBgTestLocationService();
      final fg = GameController(
        storage: store,
        locationService: loc,
        lobbySyncService: LobbySyncService(client: client),
        notificationService: _FakeNotificationService(),
      );
      await fg.initialize();
      // Fresh install default: GPS mode is OFF
      expect(fg.gpsTrackingMode, GpsTrackingMode.off);
      expect(fg.gpsSharingEnabled, isFalse);
      expect(fg.backgroundGpsEnabled, isFalse);

      await fg.updateLobbyConfig(relayBaseUrl: fbUrl);
      await fg.setPresetCircleGameArea(const GeoPoint(47.3769, 8.5417), 5000);
      await fg.hostLobby(roomCode: 'BGSET001');
      await fg.completeSetup();
      await fg.setRole(PlayerRole.hider, forceDebug: true);
      await pumpEventQueue(times: 20);
      expect(fg.isBackgroundTrackingActive, isFalse);
      expect(gpsPuts, isEmpty);

      // Selecting "Only while using app" tracks and sends GPS while open
      await fg.setGpsTrackingMode(GpsTrackingMode.whileUsingApp);
      await pumpEventQueue(times: 20);
      expect(fg.gpsTrackingMode, GpsTrackingMode.whileUsingApp);
      expect(fg.gpsSharingEnabled, isTrue);
      expect(fg.backgroundGpsEnabled, isFalse);
      expect(fg.isBackgroundTrackingActive, isTrue);
      expect(gpsPuts, isNotEmpty);

      // Minimizing / backgrounding suspends GPS immediately in whileUsingApp mode
      gpsPuts.clear();
      fg.onAppPaused();
      await pumpEventQueue(times: 20);
      expect(fg.isBackgroundTrackingActive, isFalse);

      loc.backgroundFix = const GeoPoint(47.3900, 8.5600);
      await fg.syncLobbyNow(fetchLocationFirst: true, forcePoll: true);
      loc.streamController.add(const GeoPoint(47.3950, 8.5650));
      await pumpEventQueue(times: 20);
      expect(gpsPuts, isEmpty);

      // Closed-app headless isolate with whileUsingApp does NOT track or send GPS
      fg.dispose();
      final bgLoc = _HeadlessBgTestLocationService();
      final headless = GameController(
        storage: store,
        locationService: bgLoc,
        lobbySyncService: LobbySyncService(client: client),
        notificationService: _FakeNotificationService(),
        isHeadlessBackground: true,
      );
      await headless.initialize();
      await pumpEventQueue(times: 20);
      expect(headless.gpsTrackingMode, GpsTrackingMode.whileUsingApp);
      expect(headless.backgroundGpsEnabled, isFalse);
      expect(headless.isBackgroundTrackingActive, isFalse);
      expect(bgLoc.watchCalls, 0);
      await headless.syncLobbyNow(fetchLocationFirst: true, forcePoll: true);
      expect(gpsPuts, isEmpty);

      // Switching to "Background GPS" persists and immediately activates background tracking
      await headless.setGpsTrackingMode(GpsTrackingMode.background);
      await pumpEventQueue(times: 20);
      expect(headless.gpsTrackingMode, GpsTrackingMode.background);
      expect(headless.backgroundGpsEnabled, isTrue);
      expect(headless.isBackgroundTrackingActive, isTrue);
      bgLoc.streamController.add(const GeoPoint(47.4010, 8.5710));
      await pumpEventQueue(times: 20);
      expect(gpsPuts, isNotEmpty);

      // Switching to "Off" stops GPS everywhere immediately
      gpsPuts.clear();
      await headless.setGpsTrackingMode(GpsTrackingMode.off);
      await pumpEventQueue(times: 20);
      expect(headless.gpsTrackingMode, GpsTrackingMode.off);
      expect(headless.gpsSharingEnabled, isFalse);
      expect(headless.backgroundGpsEnabled, isFalse);
      expect(headless.isBackgroundTrackingActive, isFalse);
      bgLoc.streamController.add(const GeoPoint(47.4100, 8.5800));
      await pumpEventQueue(times: 20);
      expect(gpsPuts, isEmpty);

      headless.dispose();
    });

    test(
        'per-lobby Firebase URL autofills from Settings default, edits before Round 1 only, and ignores joiner default URL',
        () async {
      SharedPreferences.setMockInitialValues({});
      const defaultHostUrl =
          'https://host-default-rtdb.europe-west1.firebasedatabase.app';
      const lobbyUrlA =
          'https://lobby-a-rtdb.europe-west1.firebasedatabase.app';
      const lobbyUrlB =
          'https://lobby-b-rtdb.europe-west1.firebasedatabase.app';
      const joinerDefaultUrl =
          'https://joiner-personal-rtdb.europe-west1.firebasedatabase.app';
      const newHostDefaultUrl =
          'https://host-future-default-rtdb.europe-west1.firebasedatabase.app';

      final dbsByHost = <String, _FakeFirebaseDb>{
        Uri.parse(defaultHostUrl).host: _FakeFirebaseDb(),
        Uri.parse(lobbyUrlA).host: _FakeFirebaseDb(),
        Uri.parse(lobbyUrlB).host: _FakeFirebaseDb(),
        Uri.parse(joinerDefaultUrl).host: _FakeFirebaseDb(),
        Uri.parse(newHostDefaultUrl).host: _FakeFirebaseDb(),
      };
      MockClient makeMultiHostClient() => MockClient((req) async {
            final db = dbsByHost[req.url.host];
            if (db == null) {
              return http.Response('Unknown host ${req.url.host}', 404);
            }
            final segs =
                req.url.pathSegments.where((s) => s.isNotEmpty).toList();
            if (segs.isNotEmpty && segs.last.endsWith('.json')) {
              segs[segs.length - 1] =
                  segs.last.substring(0, segs.last.length - 5);
            }
            if (req.method == 'PUT') {
              db.write(segs, jsonDecode(req.body));
              return http.Response(req.body, 200);
            }
            if (req.method == 'POST') {
              final key = 'k${db._seq++}';
              db.write([...segs, key], jsonDecode(req.body));
              return http.Response(jsonEncode({'name': key}), 200);
            }
            if (req.method == 'DELETE') {
              db.delete(segs);
              return http.Response('null', 200);
            }
            if (req.method == 'GET') {
              return http.Response(jsonEncode(db.read(segs)), 200);
            }
            return http.Response('Method Not Allowed', 405);
          });

      // 1. Host sets default Firebase URL in Settings -> new setup drafts autofill to it
      final host = GameController(
        storage: _MemoryStorageService()..saveDefaultRelayUrl(''),
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: makeMultiHostClient()),
        notificationService: _FakeNotificationService(),
      );
      await host.initialize();
      await host.setDefaultRelayBaseUrl(defaultHostUrl);
      expect(host.defaultRelayBaseUrl, defaultHostUrl);

      await host.beginHostSetupDraft();
      expect(host.lobby.relayBaseUrl, defaultHostUrl);

      // 2. Host overrides lobby URL during setup without mutating Settings default
      await host.setPresetCircleGameArea(
        const GeoPoint(47.3769, 8.5417),
        5000,
      );
      await host.setStationSourceMode(StationSourceMode.custom);
      await host.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
      await host.setDraftLobbyRelayBaseUrl('$lobbyUrlA/');
      expect(host.lobby.relayBaseUrl, lobbyUrlA);
      expect(host.defaultRelayBaseUrl, defaultHostUrl);

      final openRes = await host.finishHostSetupAndOpenLobby(
        roomCode: 'URLTST01',
      );
      await pumpEventQueue(times: 20);
      expect(openRes.isSuccess, isTrue);
      expect(host.lobby.relayBaseUrl, lobbyUrlA);
      expect(host.defaultRelayBaseUrl, defaultHostUrl);
      expect(host.isRelayUrlLocked, isFalse);
      expect(
        dbsByHost[Uri.parse(lobbyUrlA).host]!.data['rooms'],
        isNotNull,
      );

      // 3. Changing Settings default URL after lobby is open does NOT alter the open lobby
      await host.setDefaultRelayBaseUrl(newHostDefaultUrl);
      expect(host.defaultRelayBaseUrl, newHostDefaultUrl);
      expect(host.lobby.relayBaseUrl, lobbyUrlA);

      // 4. Before Round 1 starts, Host edits the lobby URL to lobbyUrlB -> republishes to B, Settings default untouched
      final changeRes = await host.changeHostRelayBaseUrl('$lobbyUrlB/.json');
      expect(changeRes.isSuccess, isTrue);
      expect(host.lobby.relayBaseUrl, lobbyUrlB);
      expect(host.defaultRelayBaseUrl, newHostDefaultUrl);
      expect(
        dbsByHost[Uri.parse(lobbyUrlB).host]!.data['rooms'],
        isNotNull,
      );

      // 5. Joiner with a DIFFERENT Settings default URL joins via host invite -> connects to lobbyUrlB only
      final joinerWithDifferentDefault = GameController(
        storage: _MemoryStorageService()..saveDefaultRelayUrl(''),
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: makeMultiHostClient()),
        notificationService: _FakeNotificationService(),
      );
      await joinerWithDifferentDefault.initialize();
      await joinerWithDifferentDefault
          .setDefaultRelayBaseUrl(joinerDefaultUrl);
      expect(joinerWithDifferentDefault.defaultRelayBaseUrl, joinerDefaultUrl);

      final invite = LobbyInvite(
        roomCode: host.lobby.roomCode,
        relayBaseUrl: host.lobby.relayBaseUrl,
        lobbyName: host.activeGame.name,
      );
      final joinRes1 =
          await joinerWithDifferentDefault.joinLobbyFromInvite(invite);
      expect(joinRes1.isSuccess, isTrue);
      expect(joinerWithDifferentDefault.lobby.relayBaseUrl, lobbyUrlB);
      expect(joinerWithDifferentDefault.defaultRelayBaseUrl, joinerDefaultUrl);
      expect(joinerWithDifferentDefault.isRelayUrlLocked, isTrue);
      expect(
        dbsByHost[Uri.parse(joinerDefaultUrl).host]!.data,
        isEmpty,
      );

      // Non-host cannot change lobby Firebase URL
      final nonHostChange = await joinerWithDifferentDefault
          .changeHostRelayBaseUrl(joinerDefaultUrl);
      expect(nonHostChange.isSuccess, isFalse);
      expect(joinerWithDifferentDefault.lobby.relayBaseUrl, lobbyUrlB);

      // Changing joiner's Settings default later never modifies their joined lobby
      await joinerWithDifferentDefault.setDefaultRelayBaseUrl(defaultHostUrl);
      expect(joinerWithDifferentDefault.defaultRelayBaseUrl, defaultHostUrl);
      expect(joinerWithDifferentDefault.lobby.relayBaseUrl, lobbyUrlB);

      // 6. Joiner with EMPTY Settings default URL also joins cleanly via host invite without mutating Settings default
      final joinerWithEmptyDefault = GameController(
        storage: _MemoryStorageService()..saveDefaultRelayUrl(''),
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: makeMultiHostClient()),
        notificationService: _FakeNotificationService(),
      );
      await joinerWithEmptyDefault.initialize();
      expect(joinerWithEmptyDefault.defaultRelayBaseUrl, '');
      final joinRes2 =
          await joinerWithEmptyDefault.joinLobbyFromInvite(invite);
      expect(joinRes2.isSuccess, isTrue);
      expect(joinerWithEmptyDefault.lobby.relayBaseUrl, lobbyUrlB);
      expect(joinerWithEmptyDefault.defaultRelayBaseUrl, '');

      // 7. Once Round 1 starts, Host's lobby Firebase URL locks permanently for this game
      await host.setRole(PlayerRole.hider);
      final startRes = await host.startGameFromLobby();
      expect(startRes.isSuccess, isTrue);
      expect(host.hasFirstRoundStarted, isTrue);
      expect(host.isRelayUrlLocked, isTrue);

      final lockedChangeRes = await host.changeHostRelayBaseUrl(lobbyUrlA);
      expect(lockedChangeRes.isSuccess, isFalse);
      expect(host.lobby.relayBaseUrl, lobbyUrlB);

      host.dispose();
      joinerWithDifferentDefault.dispose();
      joinerWithEmptyDefault.dispose();
    });

    test(
        'timed curses sync expiresAtEpochMs, auto-clear on expiry, and notify Seekers without false Hider clear popups',
        () async {
      SharedPreferences.setMockInitialValues({});
      const fbUrl =
          'https://timed-curse-rtdb.europe-west1.firebasedatabase.app';
      final db = _FakeFirebaseDb(expectedHost: Uri.parse(fbUrl).host);

      final hiderNotifs = _FakeNotificationService();
      final seekerNotifs = _FakeNotificationService();
      final hider = GameController(
        storage: _MemoryStorageService()..saveDefaultRelayUrl(fbUrl),
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: db.createClient()),
        notificationService: hiderNotifs,
      );
      final seeker = GameController(
        storage: _MemoryStorageService()..saveDefaultRelayUrl(fbUrl),
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: db.createClient()),
        notificationService: seekerNotifs,
      );
      await hider.initialize();
      await seeker.initialize();

      await hider.setGameSize(GameSize.medium);
      await hider.setPresetCircleGameArea(const GeoPoint(47.3769, 8.5417), 5000);
      await hider.setStationSourceMode(StationSourceMode.custom);
      await hider.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
      await hider.setRole(PlayerRole.hider);
      await hider.finishHostSetupAndOpenLobby(roomCode: 'TMRCUR01');
      await pumpEventQueue(times: 20);

      await seeker.joinLobbyAndPullSetup('TMRCUR01', relayBaseUrl: fbUrl);
      await seeker.setRole(PlayerRole.seeker);
      await hider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      await hider.startGameFromLobby();
      await hider.completeHidingTimerNow();
      await hider.confirmHidingZoneAndStartPlaying(
        station: const GeoPoint(47.3779, 8.5402),
      );
      await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);

      // 1. Hider plays Curse of the Gambler's Feet (Medium = 40 min) -> synced with timer to Seeker
      final gamblerTpl = CardCatalog.curses.firstWhere(
        (c) => c.id == 'curse_gambler',
      );
      await hider.addCardFromCatalog(gamblerTpl);
      await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);

      expect(hider.activeGame.activeCurses.length, 1);
      final hiderCurse = hider.activeGame.activeCurses.single;
      expect(hiderCurse.hasTimer, isTrue);
      expect(hiderCurse.durationMinutes, 40);
      expect(hiderCurse.expiresAtEpochMs, isNotNull);

      expect(seeker.activeGame.activeCurses.length, 1);
      final seekerCurse = seeker.activeGame.activeCurses.single;
      expect(seekerCurse.hasTimer, isTrue);
      expect(seekerCurse.expiresAtEpochMs, hiderCurse.expiresAtEpochMs);
      final cursePush = seekerNotifs.sent.lastWhere(
        (n) => n.title == "Curse Played: Curse of the Gambler's Feet",
      );
      expect(cursePush.ongoing, isTrue);
      expect(cursePush.autoCancel, isFalse);
      expect(cursePush.countdownToEpochMs, seekerCurse.expiresAtEpochMs);

      // 2. When timer reaches expiry on Seeker, it cancels the countdown push, auto-clears, and alerts Seeker once
      final afterExpiry = DateTime.fromMillisecondsSinceEpoch(
        seekerCurse.expiresAtEpochMs! + 1000,
      );
      await seeker.expireTimedCursesNow(now: afterExpiry);
      expect(
        seekerNotifs.cancelled,
        contains(GameController.curseReceivedNotificationId(seekerCurse.id)),
      );
      expect(seeker.activeGame.activeCurses, isEmpty);
      expect(seeker.activeGame.cards.single.wasAutoExpired, isTrue);
      expect(seeker.pendingExpiredCurseAlerts.length, 1);
      expect(
        seeker.pendingExpiredCurseAlerts.single.name,
        "Curse of the Gambler's Feet",
      );
      expect(
        seekerNotifs.sent.any(
          (n) =>
              n.title == 'Curse Expired' &&
              n.body.contains('no longer afflicted'),
        ),
        isTrue,
      );

      // Calling expire again does not duplicate alerts
      await seeker.expireTimedCursesNow(now: afterExpiry);
      expect(seeker.pendingExpiredCurseAlerts.length, 1);

      // Hider polls auto-cleared curse -> disappears cleanly and ALSO receives Curse Expired alert (not manual Curse Cleared)
      await hider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(hider.activeGame.activeCurses, isEmpty);
      expect(hider.pendingClearedCurseAlerts, isEmpty);
      expect(hider.pendingExpiredCurseAlerts.length, 1);
      expect(
        hider.pendingExpiredCurseAlerts.single.name,
        "Curse of the Gambler's Feet",
      );
      expect(
        hiderNotifs.sent.any(
          (n) =>
              n.title == 'Curse Expired' &&
              n.body.contains('has expired') &&
              n.body.contains('Seekers are no longer afflicted'),
        ),
        isTrue,
      );

      // 3. Reverse race: Hider expires a 2nd timed curse first -> BOTH Hider and Seeker receive Curse Expired alert
      final rightTurnTpl = CardCatalog.curses.firstWhere(
        (c) => c.id == 'curse_right_turn',
      );
      await hider.addCardFromCatalog(rightTurnTpl);
      await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(seeker.activeGame.activeCurses.length, 1);
      final rightTurn = hider.activeGame.activeCurses.single;

      await hider.expireTimedCursesNow(
        now: DateTime.fromMillisecondsSinceEpoch(
          rightTurn.expiresAtEpochMs! + 1000,
        ),
      );
      expect(hider.activeGame.activeCurses, isEmpty);
      expect(
        hider.pendingExpiredCurseAlerts
            .any((c) => c.name == 'Curse of the Right Turn'),
        isTrue,
      );

      await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(seeker.activeGame.activeCurses, isEmpty);
      expect(
        seeker.pendingExpiredCurseAlerts
            .any((c) => c.name == 'Curse of the Right Turn'),
        isTrue,
      );

      hider.dispose();
      seeker.dispose();
    });
  });
}

class _FakeFirebaseDb {
  _FakeFirebaseDb({
    this.stripEmpty = false,
    this.applyDeletes = true,
    this.expectedHost,
  });

  final bool stripEmpty;
  final bool applyDeletes;
  final String? expectedHost;
  final Map<String, dynamic> data = <String, dynamic>{};
  int _seq = 0;

  dynamic _clean(dynamic v) {
    if (!stripEmpty) return v;
    if (v is List) {
      final mapped = [
        for (final e in v)
          if (_clean(e) != null) _clean(e),
      ];
      return mapped.isEmpty ? null : mapped;
    }
    if (v is Map<String, dynamic>) {
      final out = <String, dynamic>{};
      for (final entry in v.entries) {
        final cleaned = _clean(entry.value);
        if (cleaned != null) out[entry.key] = cleaned;
      }
      return out.isEmpty ? null : out;
    }
    return v;
  }

  dynamic read(List<String> segs) {
    dynamic cur = data;
    for (final s in segs) {
      if (cur is Map<String, dynamic>) {
        cur = cur[s];
      } else {
        return null;
      }
    }
    return cur;
  }

  void write(List<String> segs, dynamic val) {
    var cur = data;
    for (var i = 0; i < segs.length - 1; i++) {
      cur = cur.putIfAbsent(segs[i], () => <String, dynamic>{})
          as Map<String, dynamic>;
    }
    cur[segs.last] = _clean(val);
  }

  void delete(List<String> segs) {
    if (!applyDeletes) return;
    dynamic cur = data;
    for (var i = 0; i < segs.length - 1; i++) {
      if (cur is! Map<String, dynamic>) return;
      cur = cur[segs[i]];
    }
    if (cur is Map<String, dynamic> && segs.isNotEmpty) {
      cur.remove(segs.last);
    }
  }

  MockClient createClient() => MockClient((req) async {
        if (expectedHost != null) {
          expect(req.url.host, expectedHost);
        }
        final segs = req.url.pathSegments.where((s) => s.isNotEmpty).toList();
        if (segs.isNotEmpty && segs.last.endsWith('.json')) {
          segs[segs.length - 1] =
              segs.last.substring(0, segs.last.length - 5);
        }
        if (req.method == 'PUT') {
          write(segs, jsonDecode(req.body));
          return http.Response(req.body, 200);
        }
        if (req.method == 'POST') {
          final key = 'k${_seq++}';
          write([...segs, key], jsonDecode(req.body));
          return http.Response(jsonEncode({'name': key}), 200);
        }
        if (req.method == 'DELETE') {
          delete(segs);
          return http.Response('null', 200);
        }
        if (req.method == 'GET') {
          return http.Response(jsonEncode(read(segs)), 200);
        }
        return http.Response('Method Not Allowed', 405);
      });
}

class _HeadlessBgTestLocationService extends _StreamingLocationService {
  int interactiveCalls = 0;
  int backgroundCalls = 0;
  GeoPoint backgroundFix = const GeoPoint(47.3769, 8.5417);
  DateTime? lastFetched;

  @override
  Future<LocationResult> getCurrentLocation() async {
    interactiveCalls++;
    return LocationResult.success(backgroundFix);
  }

  @override
  Future<LocationResult> getBackgroundLocation() async {
    backgroundCalls++;
    return LocationResult.success(backgroundFix);
  }
}

class _MemoryStorageService extends GameStorageService {
  List<JetLagGame> _games = const [];
  String? _activeId;
  AppThemeMode _themeMode = AppThemeMode.jetLag;
  GpsTrackingMode _gpsTrackingMode = GpsTrackingMode.off;
  String? _defaultRelayUrl = GameLobbyState.legacyNtfyRelayBaseUrl;
  List<String> _recentCities = const [];
  Set<String> _seenSeekerCurses = <String>{};
  Set<String> _seenClearedCurses = <String>{};

  @override
  Future<Set<String>> loadSeenSeekerCurseIds() async =>
      Set<String>.from(_seenSeekerCurses);

  @override
  Future<void> saveSeenSeekerCurseIds(Set<String> ids) async {
    _seenSeekerCurses = Set<String>.from(ids);
  }

  @override
  Future<Set<String>> loadSeenClearedCurseIds() async =>
      Set<String>.from(_seenClearedCurses);

  @override
  Future<void> saveSeenClearedCurseIds(Set<String> ids) async {
    _seenClearedCurses = Set<String>.from(ids);
  }

  @override
  Future<({List<JetLagGame> games, String? activeGameId})> loadAll() async => (
        games: _games
            .map((g) => JetLagGame.fromJson(g.toJson()))
            .toList(),
        activeGameId: _activeId,
      );

  @override
  Future<void> saveAll(List<JetLagGame> games, String activeGameId) async {
    _games = games.map((g) => JetLagGame.fromJson(g.toJson())).toList();
    _activeId = activeGameId;
  }

  @override
  Future<AppThemeMode> loadThemeMode() async => _themeMode;

  @override
  Future<void> saveThemeMode(AppThemeMode mode) async {
    _themeMode = mode;
  }

  @override
  Future<GpsTrackingMode> loadGpsTrackingMode() async => _gpsTrackingMode;

  @override
  Future<void> saveGpsTrackingMode(GpsTrackingMode mode) async {
    _gpsTrackingMode = mode;
  }

  @override
  Future<bool> loadBackgroundGpsEnabled() async =>
      _gpsTrackingMode == GpsTrackingMode.background;

  @override
  Future<void> saveBackgroundGpsEnabled(bool enabled) async {
    _gpsTrackingMode =
        enabled ? GpsTrackingMode.background : GpsTrackingMode.off;
  }

  @override
  Future<String?> loadDefaultRelayUrl() async => _defaultRelayUrl;

  @override
  Future<void> saveDefaultRelayUrl(String url) async {
    _defaultRelayUrl = url.trim().isEmpty ? null : url.trim();
  }

  @override
  Future<List<String>> loadRecentRegionSearches() async => _recentCities;

  @override
  Future<void> saveRecentRegionSearches(List<String> cities) async {
    _recentCities = List<String>.from(cities);
  }
}
