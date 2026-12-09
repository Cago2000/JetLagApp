import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jetlag_app/models/game_models.dart';
import 'package:jetlag_app/models/geo_models.dart';
import 'package:jetlag_app/models/lobby_models.dart';
import 'package:jetlag_app/models/question_models.dart';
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
        roomCode: 'JET-4242',
        team: PlayerRole.seeker,
        location: const GeoPoint(47.3769, 8.5417),
        playerName: 'Seekers Live',
      );
      expect(pub.isSuccess, isTrue);
      expect(capturedUris.first.toString(), 'https://ntfy.sh/jetlag-hs-jet-4242');
      final posted = jsonDecode(capturedBodies.first) as Map<String, dynamic>;
      expect(posted['kind'], 'group_gps');
      expect(posted['team'], 'seeker');
      expect(posted['lat'], 47.3769);
      expect(posted['lng'], 8.5417);
      expect(posted['sender'], 'Seekers Live');

      final poll = await service.pollRoom(roomCode: 'JET-4242');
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
      expect(imported.games.single.lobby.roomCode, 'JET-9999');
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
      await controller.setRole(PlayerRole.hider);
      expect(controller.shouldShowHiderGroupPinOnMap, isTrue);
      await controller.setRole(PlayerRole.seeker);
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

      final hostRes = await host.hostLobby(roomCode: 'JET-BER1');
      expect(hostRes.isSuccess, isTrue);
      expect(host.lobby.isHost, isTrue);
      expect(host.lobby.roomCode, 'JET-BER1');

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

      final joinRes = await joiner.joinLobbyAndPullSetup('JET-BER1');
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
  });
}
