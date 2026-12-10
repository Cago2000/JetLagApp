import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jetlag_app/models/game_models.dart';
import 'package:jetlag_app/models/geo_models.dart';
import 'package:jetlag_app/models/lobby_models.dart';
import 'package:jetlag_app/models/question_models.dart';
import 'package:jetlag_app/models/station_models.dart';
import 'package:jetlag_app/services/game_transfer_service.dart';
import 'package:jetlag_app/services/lobby_sync_service.dart';
import 'package:jetlag_app/services/local_notification_service.dart';
import 'package:jetlag_app/services/location_service.dart';
import 'package:jetlag_app/state/game_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeLocationService extends LocationService {
  @override
  Future<LocationResult> getCurrentLocation() async =>
      const LocationResult.success(GeoPoint(47.3769, 8.5417));
}

class _FakeNotificationService extends LocalNotificationService {
  final List<({int id, String title, String body})> sent = [];

  @override
  Future<void> initialize() async {}

  @override
  Future<void> showPush({
    required int id,
    required String title,
    required String body,
  }) async {
    sent.add((id: id, title: title, body: body));
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('AutoAnswerEngine', () {
    test('evaluateRadar detects inside vs outside radius', () {
      const center = GeoPoint(47.3769, 8.5417); // Zurich HB
      const near = GeoPoint(47.3782, 8.5400); // ~190 m away
      const far = GeoPoint(47.4100, 8.5417); // ~3.68 km away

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
    });

    test('evaluateThermometer determines Hotter vs Colder accurately', () {
      const start = GeoPoint(47.3769, 8.5417); // Zurich HB
      const end = GeoPoint(47.3900, 8.5500); // North-East of HB
      const hiderNearEnd = GeoPoint(47.3920, 8.5510);
      const hiderNearStart = GeoPoint(47.3750, 8.5400);

      final hotter = AutoAnswerEngine.evaluateThermometer(
        start: start,
        end: end,
        hiderPosition: hiderNearEnd,
      );
      expect(hotter.isHotter, isTrue);
      expect(hotter.endDistanceMeters, lessThan(hotter.startDistanceMeters));

      final colder = AutoAnswerEngine.evaluateThermometer(
        start: start,
        end: end,
        hiderPosition: hiderNearStart,
      );
      expect(colder.isHotter, isFalse);
      expect(colder.startDistanceMeters, lessThan(colder.endDistanceMeters));
    });

    test('evaluateMeasuring compares nearest hospital distance correctly', () {
      const uszHospital = GeoPoint(47.3765, 8.5495);
      const triemliHospital = GeoPoint(47.3659, 8.4979);
      const hospitals = [uszHospital, triemliHospital];

      const seeker = GeoPoint(47.3769, 8.5417); // ~590 m from USZ
      const hiderCloser = GeoPoint(47.3767, 8.5488); // ~55 m from USZ
      const hiderFurther = GeoPoint(47.3860, 8.5300); // >1.7 km from USZ

      final closerRes = AutoAnswerEngine.evaluateMeasuring(
        seekerPosition: seeker,
        hiderPosition: hiderCloser,
        landmarks: hospitals,
      );
      expect(closerRes, isNotNull);
      expect(closerRes!.isCloser, isTrue);
      expect(closerRes.hiderMinMeters, lessThan(closerRes.seekerMinMeters));

      final furtherRes = AutoAnswerEngine.evaluateMeasuring(
        seekerPosition: seeker,
        hiderPosition: hiderFurther,
        landmarks: hospitals,
      );
      expect(furtherRes, isNotNull);
      expect(furtherRes!.isCloser, isFalse);
      expect(furtherRes.hiderMinMeters, greaterThan(furtherRes.seekerMinMeters));

      expect(
        AutoAnswerEngine.evaluateMeasuring(
          seekerPosition: seeker,
          hiderPosition: hiderCloser,
          landmarks: const [],
        ),
        isNull,
      );
    });

    test('evaluateMatchingLandmark detects same vs different nearest landmark',
        () {
      const uszHospital = GeoPoint(47.3765, 8.5495);
      const triemliHospital = GeoPoint(47.3659, 8.4979);
      const hospitals = [uszHospital, triemliHospital];

      const seeker = GeoPoint(47.3769, 8.5417); // nearest USZ
      const hiderSame = GeoPoint(47.3767, 8.5488); // nearest USZ
      const hiderDiff = GeoPoint(47.3665, 8.4990); // nearest Triemli

      final sameRes = AutoAnswerEngine.evaluateMatchingLandmark(
        seekerPosition: seeker,
        hiderPosition: hiderSame,
        landmarks: hospitals,
      );
      expect(sameRes, isNotNull);
      expect(sameRes!.isSame, isTrue);

      final diffRes = AutoAnswerEngine.evaluateMatchingLandmark(
        seekerPosition: seeker,
        hiderPosition: hiderDiff,
        landmarks: hospitals,
      );
      expect(diffRes, isNotNull);
      expect(diffRes!.isSame, isFalse);
    });

    test('evaluateMatchingDistrict detects same vs different district', () {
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

      const seeker = GeoPoint(47.38, 8.54);
      const hiderSame = GeoPoint(47.385, 8.545);
      const hiderDiff = GeoPoint(47.36, 8.54);

      final sameRes = AutoAnswerEngine.evaluateMatchingDistrict(
        seekerPosition: seeker,
        hiderPosition: hiderSame,
        districts: const [districtA, districtB],
      );
      expect(sameRes, isNotNull);
      expect(sameRes!.isSame, isTrue);
      expect(sameRes.seekerDistrict.name, 'District A');

      final diffRes = AutoAnswerEngine.evaluateMatchingDistrict(
        seekerPosition: seeker,
        hiderPosition: hiderDiff,
        districts: const [districtA, districtB],
      );
      expect(diffRes, isNotNull);
      expect(diffRes!.isSame, isFalse);
      expect(diffRes.hiderDistrict?.name, 'District B');
    });
  });

  group('LobbySyncService', () {
    test('publishGroupLocation posts expected JSON payload and parses NDJSON pollRoom',
        () async {
      final capturedBodies = <String>[];
      final capturedUris = <Uri>[];

      final client = MockClient((req) async {
        capturedUris.add(req.url);
        if (req.method == 'POST') {
          capturedBodies.add(req.body);
          return http.Response('{"id":"ok"}', 200);
        }
        // Simulate ntfy.sh NDJSON poll response with open + keepalive + multiple GPS updates
        final lines = [
          jsonEncode({'event': 'open', 'time': 1000}),
          jsonEncode({
            'event': 'message',
            'time': 1001,
            'message': jsonEncode({
              'kind': 'group_gps',
              'team': 'seeker',
              'lat': 47.3700,
              'lng': 8.5400,
              'sender': 'Seekers Old',
              'ts': 1001000,
            }),
          }),
          jsonEncode({
            'event': 'message',
            'time': 1005,
            'message': jsonEncode({
              'kind': 'group_gps',
              'team': 'seeker',
              'lat': 47.3769,
              'lng': 8.5417,
              'sender': 'Seekers Live',
              'ts': 1005000,
            }),
          }),
          jsonEncode({
            'event': 'message',
            'time': 1003,
            'message': jsonEncode({
              'kind': 'group_gps',
              'team': 'hider',
              'lat': 47.3765,
              'lng': 8.5495,
              'sender': 'Hider Crew',
              'ts': 1003000,
            }),
          }),
        ].join('\n');
        return http.Response(lines, 200);
      });

      final service = LobbySyncService(client: client);
      final pub = await service.publishGroupLocation(
        roomCode: '4242',
        team: PlayerRole.seeker,
        location: const GeoPoint(47.3769, 8.5417),
        playerName: 'Seekers Live',
      );
      expect(pub.isSuccess, isTrue);
      expect(capturedUris.first.toString(), 'https://ntfy.sh/jetlag-hs-4242');
      final posted = jsonDecode(capturedBodies.first) as Map<String, dynamic>;
      expect(posted['kind'], 'group_gps');
      expect(posted['team'], 'seeker');
      expect(posted['lat'], 47.3769);
      expect(posted['lng'], 8.5417);
      expect(posted['sender'], 'Seekers Live');

      final poll = await service.pollRoom(roomCode: '4242');
      expect(poll.isSuccess, isTrue);
      expect(poll.seekerGps?.updatedBy, 'Seekers Live');
      expect(poll.seekerGps?.location.latitude, 47.3769);
      expect(poll.hiderGps?.updatedBy, 'Hider Crew');
      expect(poll.hiderGps?.location.longitude, 8.5495);
    });

    test('publishGameSetup and pollRoom roundtrip setup JSON while stripping transient GPS',
        () async {
      String? savedMessage;
      final client = MockClient((req) async {
        if (req.method == 'POST') {
          savedMessage = req.body;
          return http.Response('{"id":"setup"}', 200);
        }
        final ndjson = jsonEncode({
          'event': 'message',
          'time': 2000,
          'message': savedMessage,
        });
        return http.Response(ndjson, 200);
      });

      final service = LobbySyncService(client: client);
      final game = JetLagGame.createDefault(
        id: 'g1',
        name: 'Zurich Run',
        size: GameSize.small,
      ).copyWith(
        role: PlayerRole.hider,
        lobby: GameLobbyState(
          enabled: true,
          roomCode: 'JET-9999',
          seekerGroupGps: GroupGpsReading(
            location: const GeoPoint(47.3769, 8.5417),
            updatedAt: DateTime(2026, 1, 1),
          ),
        ),
      );

      final pub = await service.publishGameSetup(
        roomCode: 'JET-9999',
        game: game,
      );
      expect(pub.isSuccess, isTrue);

      final poll = await service.pollRoom(roomCode: 'JET-9999');
      expect(poll.isSuccess, isTrue);
      expect(poll.sharedGameJson, isNotNull);

      final imported = GameTransferService().decodeGames(
        poll.sharedGameJson!,
        idGenerator: () => 'imported-1',
      );
      expect(imported.isSuccess, isTrue);
      expect(imported.games.single.lobby.roomCode, '9999');
      expect(imported.games.single.lobby.seekerGroupGps, isNull);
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

    test('handles HTTP 429 rate limiting with backoff and deduplicates unchanged GPS posts',
        () async {
      var getCount = 0;
      var postCount = 0;
      var return429OnGet = true;

      final client = MockClient((req) async {
        if (req.method == 'POST') {
          postCount += 1;
          return http.Response('{"id":"p"}', 200);
        }
        getCount += 1;
        if (return429OnGet) {
          return http.Response(
            '{"error":"too many requests"}',
            429,
            headers: const {'retry-after': '45'},
          );
        }
        return http.Response('', 200);
      });

      final controller = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await controller.initialize();
      await controller.updateLobbyConfig(
        enabled: true,
        roomCode: 'JET-4290',
      );
      controller.setMockGpsLocation(const GeoPoint(47.3769, 8.5417));

      // First sync posts GPS (1 POST) and receives HTTP 429 on GET (1 GET)
      final first = await controller.syncLobbyNow(fetchLocationFirst: true);
      expect(first.isSuccess, isFalse);
      expect(first.isRateLimited, isTrue);
      expect(first.retryAfterSeconds, 45);
      expect(postCount, 1);
      expect(getCount, 1);

      // Routine poll while backed off skips network calls completely
      final backedOff = await controller.syncLobbyNow(fetchLocationFirst: true);
      expect(backedOff.isRateLimited, isTrue);
      expect(postCount, 1);
      expect(getCount, 1);

      // Forced poll when server recovers does not re-POST identical stationary GPS
      return429OnGet = false;
      final recovered = await controller.syncLobbyNow(
        fetchLocationFirst: true,
        forcePoll: true,
      );
      expect(recovered.isSuccess, isTrue);
      expect(postCount, 1);
      expect(getCount, 2);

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

    test('downloads >4KB attachment payloads from ntfy.sh and retries failed question publishes',
        () async {
      final bigQuestionsPayload = jsonEncode({
        'kind': 'questions_sync',
        'ts': 9000000,
        'clientId': 'other-device',
        'batchId': 'batch-att-1',
        'questions': [
          RadarQuestion(
            id: 'att-q1',
            createdAt: DateTime(2026, 1, 1),
            isActive: true,
            center: const GeoPoint(47.3769, 8.5417),
            radiusMeters: 2000,
            isHit: true,
          ).toJson(),
        ],
      });

      var attachmentFetchCount = 0;
      var failFirstQuestionPost = true;
      var questionPostAttempts = 0;

      final client = MockClient((req) async {
        if (req.url.toString() == 'https://ntfy.sh/file/big-payload') {
          attachmentFetchCount += 1;
          return http.Response(bigQuestionsPayload, 200);
        }
        if (req.method == 'POST') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          if (body['kind'] == 'questions_sync') {
            questionPostAttempts += 1;
            if (failFirstQuestionPost) {
              failFirstQuestionPost = false;
              return http.Response('err', 503);
            }
          }
          return http.Response('{"id":"ok"}', 200);
        }
        final ndjson = jsonEncode({
          'event': 'message',
          'time': 9000,
          'message': 'You received a file: attachment.txt',
          'attachment': {'url': 'https://ntfy.sh/file/big-payload'},
        });
        return http.Response(ndjson, 200);
      });

      // 1. Attachment poll fallback + cache reuse
      final service = LobbySyncService(client: client);
      final poll1 = await service.pollRoom(roomCode: 'JET-ATT');
      expect(poll1.isSuccess, isTrue);
      expect(poll1.sharedQuestions?.length, 1);
      expect(poll1.sharedQuestions?.single.id, 'att-q1');
      expect(attachmentFetchCount, 1);

      final poll2 = await service.pollRoom(roomCode: 'JET-ATT');
      expect(poll2.sharedQuestions?.single.id, 'att-q1');
      expect(attachmentFetchCount, 1);

      // 2. Failed publishQuestions retries automatically on next syncLobbyNow
      final controller = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: service,
      );
      await controller.initialize();
      controller.setDebugDisableQuestionWait(true);
      await controller.updateLobbyConfig(enabled: true, roomCode: 'JET-DIST');
      await controller.updateLobbyConfig(enabled: true, roomCode: 'JET-RETRY');

      await controller.addRadarQuestion(
        center: const GeoPoint(47.3769, 8.5417),
        radiusMeters: 1500,
        isHit: false,
      );
      expect(questionPostAttempts, 1);

      await controller.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(questionPostAttempts, 2);

      controller.dispose();
    });

    test('Deleting a question automatically syncs removal to other lobby devices',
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
                'time': 2000 + e.key,
                'message': e.value,
              }),
            )
            .join('\n');
        return http.Response(ndjson, 200);
      });

      final seeker = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: sharedClient),
      );
      await seeker.initialize();
      seeker.setDebugDisableQuestionWait(true);
      await seeker.setPresetCircleGameArea(const GeoPoint(47.3769, 8.5417), 8000);
      await seeker.setRole(PlayerRole.seeker);
      await seeker.hostLobby(roomCode: 'JET-DEL1');

      final hider = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: sharedClient),
      );
      await hider.initialize();
      hider.setDebugDisableQuestionWait(true);
      await hider.joinLobbyAndPullSetup('JET-DEL1');
      await hider.setRole(PlayerRole.hider);

      // Seeker adds a question -> Hider receives it
      await seeker.addRadarQuestion(
        center: const GeoPoint(47.3769, 8.5417),
        radiusMeters: 1500,
        isHit: true,
      );
      await hider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(hider.activeGame.questions.length, 1);

      // Seeker deletes the question -> automatically published & synced to Hider
      await seeker.removeQuestion(seeker.activeGame.questions.single.id);
      expect(seeker.activeGame.questions, isEmpty);

      await hider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(hider.activeGame.questions, isEmpty);

      seeker.dispose();
      hider.dispose();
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

      // Seeker asks a waiting Radar question -> Hider receives push notification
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
      expect(hiderNotifs.sent.single.body, contains('Radar 1.50 km'));
      expect(seekerNotifs.sent, isEmpty);

      // Hider answers early -> Seeker syncs -> Seeker receives push notification
      await hider.answerQuestionEarly(hider.activeGame.questions.single.id);
      await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);

      expect(seekerNotifs.sent.length, 1);
      expect(seekerNotifs.sent.single.title, 'Answer Arrived');
      expect(seekerNotifs.sent.single.body, contains('Radar 1.50 km'));
      expect(seekerNotifs.sent.single.body, contains('YES (Inside)'));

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
      SharedPreferences.setMockInitialValues({});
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
      SharedPreferences.setMockInitialValues({});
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

      // Host starts game -> all devices enter hiding timer phase and teams lock
      final startRes = await host.startGameFromLobby();
      expect(startRes.isSuccess, isTrue);
      expect(host.phase, GamePhase.hiding);
      expect(host.activeGame.hidingTimer.isRunning, isTrue);
      expect(host.isTeamsLocked, isTrue);

      await guestHider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      await guestSeeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(guestHider.phase, GamePhase.hiding);
      expect(guestHider.activeGame.hidingTimer.isRunning, isTrue);
      expect(guestSeeker.phase, GamePhase.hiding);
      expect(guestSeeker.activeGame.hidingTimer.isRunning, isTrue);
      expect(guestSeeker.leadHider?.name, 'Alice');

      // Teams cannot be changed after game starts
      await guestSeeker.setRole(PlayerRole.hider);
      expect(guestSeeker.activeGame.role, PlayerRole.seeker);

      // Once hiding timer completes, devices advance to selectingZone
      await host.completeHidingTimerNow();
      await guestHider.completeHidingTimerNow();
      await guestSeeker.completeHidingTimerNow();
      expect(host.phase, GamePhase.selectingZone);
      expect(guestHider.phase, GamePhase.selectingZone);
      expect(guestSeeker.phase, GamePhase.selectingZone);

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
      expect(guestSeeker.activeGame.questions, isEmpty);
      expect(guestSeeker.activeGame.cards, isEmpty);

      expect(guestHider.phase, GamePhase.lobby);
      expect(guestHider.roundNumber, 2);
      expect(guestHider.activeGame.role, PlayerRole.seeker);
      expect(guestHider.isLeadHider, isFalse);
      expect(guestHider.activeGame.hidingStation, isNull);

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

      SharedPreferences.setMockInitialValues({});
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

    test('rate-limited control events queue and retry cleanly on next sync',
        () async {
      final roomMessages = <String>[];
      var rateLimitControlOnce = true;

      final client = MockClient((req) async {
        if (req.method == 'POST') {
          final decoded = jsonDecode(req.body) as Map<String, dynamic>;
          if (decoded['kind'] == 'game_control' && rateLimitControlOnce) {
            rateLimitControlOnce = false;
            return http.Response(
              '{"error":"too many requests"}',
              429,
              headers: const {'retry-after': '30'},
            );
          }
          roomMessages.add(req.body);
          return http.Response('{"id":"ok"}', 200);
        }
        final ndjson = roomMessages
            .asMap()
            .entries
            .map(
              (e) => jsonEncode({
                'event': 'message',
                'time': 60000 + e.key,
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
      await host.finishHostSetupAndOpenLobby(roomCode: 'JET-RETRY');

      SharedPreferences.setMockInitialValues({});
      final guest = GameController(
        locationService: _FakeLocationService(),
        lobbySyncService: LobbySyncService(client: client),
      );
      await guest.initialize();
      await guest.setRole(PlayerRole.seeker);
      await guest.updateLobbyConfig(playerName: 'GuestB');
      await guest.joinLobbyAndPullSetup('JET-RETRY');

      // Start Game hits HTTP 429 -> locally transitions & queues control event.
      final startRes = await host.startGameFromLobby(
        hidingDurationSecondsOverride: 600,
      );
      expect(startRes.isRateLimited, isTrue);
      expect(host.phase, GamePhase.hiding);

      // Before host retries, guest is still in lobby.
      await guest.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(guest.phase, GamePhase.lobby);

      // Host syncs once backoff clears -> queued start_game is flushed automatically!
      final retryPoll =
          await host.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(retryPoll.isSuccess, isTrue);

      // Guest now receives start_game cleanly and stays Seeker.
      await guest.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
      expect(guest.phase, GamePhase.hiding);
      expect(guest.activeGame.role, PlayerRole.seeker);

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

      SharedPreferences.setMockInitialValues({});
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

      SharedPreferences.setMockInitialValues({});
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

    test('generates 4-digit room codes and auto-publishes/migrates guests when Host changes room code',
        () async {
      for (var i = 0; i < 10; i++) {
        final code = LobbySyncService.generateRoomCode();
        expect(RegExp(r'^\d{4}$').hasMatch(code), isTrue);
        expect(code.startsWith('JET-'), isFalse);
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

      SharedPreferences.setMockInitialValues({});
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
      SharedPreferences.setMockInitialValues({});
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

      SharedPreferences.setMockInitialValues({});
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
  });
}
