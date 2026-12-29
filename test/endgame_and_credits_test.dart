import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jetlag_app/models/game_models.dart';
import 'package:jetlag_app/models/geo_models.dart';
import 'package:jetlag_app/models/question_models.dart';
import 'package:jetlag_app/models/station_models.dart';
import 'package:jetlag_app/services/elevation_service.dart';
import 'package:jetlag_app/services/firebase_security_service.dart';
import 'package:jetlag_app/services/game_storage_service.dart';
import 'package:jetlag_app/services/lobby_sync_service.dart';
import 'package:jetlag_app/services/local_notification_service.dart';
import 'package:jetlag_app/services/location_service.dart';
import 'package:jetlag_app/state/game_controller.dart';
import 'package:jetlag_app/widgets/credits_screen.dart';
import 'package:jetlag_app/widgets/hider_question_dialog.dart';
import 'package:jetlag_app/widgets/map_overlays_builder.dart';
import 'package:jetlag_app/widgets/question_history_tab.dart';
import 'package:jetlag_app/widgets/settings_tab.dart';
import 'package:jetlag_app/widgets/start_flow_screen.dart';
import 'package:jetlag_app/widgets/station_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _InMemoryGameStorage extends GameStorageService {
  List<JetLagGame> _games = [];
  String? _activeGameId;
  Set<String> _seenEndgameIds = {};
  Set<String> _seenSeekerCurseIds = {};
  Set<String> _seenClearedCurseIds = {};

  @override
  Future<({List<JetLagGame> games, String? activeGameId})> loadAll() async =>
      (games: List<JetLagGame>.from(_games), activeGameId: _activeGameId);

  @override
  Future<void> saveAll(List<JetLagGame> games, String activeGameId) async {
    _games = List<JetLagGame>.from(games);
    _activeGameId = activeGameId;
  }

  @override
  Future<Set<String>> loadSeenEndgameEventIds() async =>
      Set<String>.from(_seenEndgameIds);

  @override
  Future<void> saveSeenEndgameEventIds(Set<String> ids) async {
    _seenEndgameIds = Set<String>.from(ids);
  }

  @override
  Future<Set<String>> loadSeenSeekerCurseIds() async =>
      Set<String>.from(_seenSeekerCurseIds);

  @override
  Future<void> saveSeenSeekerCurseIds(Set<String> ids) async {
    _seenSeekerCurseIds = Set<String>.from(ids);
  }

  @override
  Future<Set<String>> loadSeenClearedCurseIds() async =>
      Set<String>.from(_seenClearedCurseIds);

  @override
  Future<void> saveSeenClearedCurseIds(Set<String> ids) async {
    _seenClearedCurseIds = Set<String>.from(ids);
  }
}

class _FakeLocationService extends LocationService {
  @override
  Future<bool> hasLocationPermission() async => true;

  @override
  Future<LocationResult> getCurrentLocation() async =>
      const LocationResult.success(GeoPoint(47.3779, 8.5402));
}

class _RecordingNotificationService extends LocalNotificationService {
  final List<({int id, String title, String body, String? payload})> sent = [];
  final List<int> cancelled = [];

  @override
  Future<void> initialize() async {}

  @override
  Future<void> cancelAll() async {}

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
  Future<void> cancel(int id) async {
    cancelled.add(id);
  }
}

/// Minimal in-memory Firebase RTDB mock supporting `rooms/<room>/...json`.
MockClient _createInMemoryFirebaseClient(Map<String, dynamic> db) {
  var postSeq = 0;
  return MockClient((req) async {
    final path = req.url.path.replaceFirst(RegExp(r'^/'), '');
    final cleanPath =
        path.endsWith('.json') ? path.substring(0, path.length - 5) : path;
    final segments =
        cleanPath.split('/').where((s) => s.isNotEmpty).toList();

    dynamic readAt(List<String> segs) {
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

    void writeAt(List<String> segs, dynamic val) {
      if (segs.isEmpty) return;
      Map<String, dynamic> cur = db;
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

    if (req.method == 'GET') {
      return http.Response(jsonEncode(readAt(segments)), 200);
    }
    if (req.method == 'PUT') {
      final decoded = req.body.isEmpty ? null : jsonDecode(req.body);
      writeAt(segments, decoded);
      return http.Response(jsonEncode(decoded), 200);
    }
    if (req.method == 'POST') {
      final decoded = req.body.isEmpty ? null : jsonDecode(req.body);
      final key = 'k_${++postSeq}';
      writeAt([...segments, key], decoded);
      return http.Response(jsonEncode({'name': key}), 200);
    }
    if (req.method == 'PATCH') {
      final decoded = jsonDecode(req.body) as Map<String, dynamic>;
      final existing = readAt(segments);
      final map = existing is Map<String, dynamic>
          ? Map<String, dynamic>.from(existing)
          : <String, dynamic>{};
      map.addAll(decoded);
      writeAt(segments, map);
      return http.Response(jsonEncode(map), 200);
    }
    if (req.method == 'DELETE') {
      writeAt(segments, null);
      return http.Response('null', 200);
    }
    return http.Response('null', 200);
  });
}

void main() {
  const firebaseBase = 'https://jetlag-test-default-rtdb.firebaseio.com';
  const stationA = GeoPoint(47.3779, 8.5402); // Zurich HB
  const stationB = GeoPoint(47.4115, 8.5441); // Zurich Oerlikon
  const areaPolygon = [
    GeoPoint(47.35, 8.50),
    GeoPoint(47.35, 8.58),
    GeoPoint(47.43, 8.58),
    GeoPoint(47.43, 8.50),
  ];

  test('LobbyControlEvent serializes and deserializes endgame metadata', () {
    const started = LobbyControlEvent(
      action: 'endgame_started',
      phase: GamePhase.playing,
      roundNumber: 2,
      ts: 1700000100000,
      eventId: 'ev-eg-1',
      senderId: 'seeker-1',
      endgameStation: stationA,
      endgameStationName: 'Zurich HB',
      endgameBeforeQuestionIds: {'q1', 'q2'},
    );
    final decoded = LobbyControlEvent.fromJson(
      started.toJson(),
      fallbackTs: 0,
    );
    expect(decoded, isNotNull);
    expect(decoded!.action, 'endgame_started');
    expect(decoded.endgameStation, stationA);
    expect(decoded.endgameStationName, 'Zurich HB');
    expect(decoded.endgameBeforeQuestionIds, {'q1', 'q2'});

    const cleared = LobbyControlEvent(
      action: 'endgame_cleared',
      phase: GamePhase.playing,
      roundNumber: 2,
      ts: 1700000200000,
      eventId: 'ev-eg-2',
      senderId: 'seeker-1',
      endgameStationName: 'Zurich HB',
    );
    final decodedCleared = LobbyControlEvent.fromJson(
      cleared.toJson(),
      fallbackTs: 0,
    );
    expect(decodedCleared, isNotNull);
    expect(decodedCleared!.action, 'endgame_cleared');
    expect(decodedCleared.endgameStation, isNull);
    expect(decodedCleared.endgameStationName, 'Zurich HB');
  });

  test(
      'Endgame trigger and untrigger adjust area for both teams while sending popup and push alerts only to Hiders (Seekers-only control)',
      () async {
    final db = <String, dynamic>{};
    final hiderNotifs = _RecordingNotificationService();
    final seeker1Notifs = _RecordingNotificationService();
    final seeker2Notifs = _RecordingNotificationService();

    // 1. Host (Hider) sets up the game and opens the Firebase lobby
    SharedPreferences.setMockInitialValues({
      'jetlag_default_relay_url_v1': firebaseBase,
    });
    final hiderCtrl = GameController(
      locationService: _FakeLocationService(),
      lobbySyncService: LobbySyncService(
        client: _createInMemoryFirebaseClient(db),
      ),
      firebaseSecurityService: FirebaseSecurityService(
        skipSdkInitialization: true,
      ),
      notificationService: hiderNotifs,
    );
    await hiderCtrl.initialize();
    await hiderCtrl.setGameSize(GameSize.small);
    await hiderCtrl.setGameAreaPoints(areaPolygon);
    await hiderCtrl.setStationSourceMode(StationSourceMode.custom);
    await hiderCtrl.addCustomStation(name: 'Zurich HB', location: stationA);
    await hiderCtrl.addCustomStation(
      name: 'Zurich Oerlikon',
      location: stationB,
    );
    await hiderCtrl.setRole(PlayerRole.hider);
    await hiderCtrl.updateLobbyConfig(
      roomCode: 'EG01',
      relayBaseUrl: firebaseBase,
      playerName: 'HiderHost',
      isHost: true,
    );
    final openRes = await hiderCtrl.finishHostSetupAndOpenLobby(
      roomCode: 'EG01',
    );
    expect(openRes.isSuccess, isTrue);

    // 2. Seeker 1 & Seeker 2 join on separate devices
    SharedPreferences.setMockInitialValues({
      'jetlag_default_relay_url_v1': firebaseBase,
    });
    final seeker1Ctrl = GameController(
      locationService: _FakeLocationService(),
      lobbySyncService: LobbySyncService(
        client: _createInMemoryFirebaseClient(db),
      ),
      firebaseSecurityService: FirebaseSecurityService(
        skipSdkInitialization: true,
      ),
      notificationService: seeker1Notifs,
    );
    await seeker1Ctrl.initialize();
    await seeker1Ctrl.updateLobbyConfig(
      playerName: 'Seeker1',
      relayBaseUrl: firebaseBase,
    );
    await seeker1Ctrl.setRole(PlayerRole.seeker);
    final join1 = await seeker1Ctrl.joinLobbyAndPullSetup(
      'EG01',
      relayBaseUrl: firebaseBase,
    );
    expect(join1.isSuccess, isTrue);

    SharedPreferences.setMockInitialValues({
      'jetlag_default_relay_url_v1': firebaseBase,
    });
    final seeker2Ctrl = GameController(
      locationService: _FakeLocationService(),
      lobbySyncService: LobbySyncService(
        client: _createInMemoryFirebaseClient(db),
      ),
      firebaseSecurityService: FirebaseSecurityService(
        skipSdkInitialization: true,
      ),
      notificationService: seeker2Notifs,
    );
    await seeker2Ctrl.initialize();
    await seeker2Ctrl.updateLobbyConfig(
      playerName: 'Seeker2',
      relayBaseUrl: firebaseBase,
    );
    await seeker2Ctrl.setRole(PlayerRole.seeker);
    final join2 = await seeker2Ctrl.joinLobbyAndPullSetup(
      'EG01',
      relayBaseUrl: firebaseBase,
    );
    expect(join2.isSuccess, isTrue);

    addTearDown(() {
      hiderCtrl.dispose();
      seeker1Ctrl.dispose();
      seeker2Ctrl.dispose();
    });

    // Advance all three devices cleanly into GamePhase.playing
    expect((await hiderCtrl.startGameFromLobby()).isSuccess, isTrue);
    await seeker1Ctrl.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    await seeker2Ctrl.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    await hiderCtrl.completeHidingTimerNow();
    await seeker1Ctrl.completeHidingTimerNow();
    await seeker2Ctrl.completeHidingTimerNow();
    final confirmRes =
        await hiderCtrl.confirmHidingZoneAndStartPlaying(station: stationB);
    expect(confirmRes.isSuccess, isTrue);
    await seeker1Ctrl.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    await seeker2Ctrl.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    expect(hiderCtrl.phase, GamePhase.playing);
    expect(seeker1Ctrl.phase, GamePhase.playing);
    expect(seeker2Ctrl.phase, GamePhase.playing);

    // Pre-endgame radar question narrows the map before endgame begins.
    await seeker1Ctrl.addRadarQuestion(
      center: stationA,
      radiusMeters: 2000,
      isHit: true,
    );
    await hiderCtrl.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    await seeker2Ctrl.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);

    final preEndgameSeekerArea = seeker1Ctrl.analysis.remainingAreaSqKm;
    final preEndgameHiderArea = hiderCtrl.analysis.remainingAreaSqKm;
    expect(preEndgameSeekerArea, greaterThan(5.0));
    expect(preEndgameHiderArea, closeTo(preEndgameSeekerArea, 0.05));

    // Hider is NOT allowed to trigger endgame.
    await hiderCtrl.startEndgameAtStation(stationA);
    expect(hiderCtrl.activeGame.endgameStation, isNull);
    expect(hiderCtrl.pendingEndgameAlerts, isEmpty);

    seeker1Notifs.sent.clear();
    seeker2Notifs.sent.clear();
    hiderNotifs.sent.clear();

    // 3. Seeker 1 triggers Endgame at Zurich HB.
    await seeker1Ctrl.startEndgameAtStation(stationA);

    expect(seeker1Ctrl.activeGame.endgameStation, stationA);
    expect(seeker1Ctrl.analysis.remainingAreaSqKm, closeTo(0.785, 0.08));
    expect(seeker1Ctrl.validActiveStationCount, 1);
    // Seekers do NOT get popup or push notifications since they trigger it.
    expect(seeker1Ctrl.pendingEndgameAlerts, isEmpty);
    expect(
      seeker1Notifs.sent.any((n) => n.title == 'Endgame Started'),
      isFalse,
    );

    // Hider & Seeker 2 sync: both adjust map area, only Hider gets popup + push.
    await hiderCtrl.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    await seeker2Ctrl.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);

    for (final ctrl in [hiderCtrl, seeker2Ctrl]) {
      expect(ctrl.activeGame.endgameStation, stationA);
      expect(ctrl.analysis.remainingAreaSqKm, closeTo(0.785, 0.08));
      expect(ctrl.validActiveStationCount, 1);
    }
    expect(seeker2Ctrl.pendingEndgameAlerts, isEmpty);
    expect(
      seeker2Notifs.sent.any((n) => n.title == 'Endgame Started'),
      isFalse,
    );
    expect(hiderCtrl.pendingEndgameAlerts, hasLength(1));
    expect(hiderCtrl.pendingEndgameAlerts.first.isStarted, isTrue);
    expect(hiderCtrl.pendingEndgameAlerts.first.stationName, 'Zurich HB');
    expect(
      hiderNotifs.sent.any(
        (n) =>
            n.title == 'Endgame Started' &&
            n.body == 'Endgame was started at: Zurich HB',
      ),
      isTrue,
    );

    // Toggling Endgame area marking OFF lets players see pre-endgame remaining
    // area & stations without exiting Endgame; toggling back ON restores Endgame.
    expect(seeker1Ctrl.showEndgameAreaMarking, isTrue);
    seeker1Ctrl.toggleEndgameAreaMarking(false);
    expect(seeker1Ctrl.isInEndgame, isTrue);
    expect(seeker1Ctrl.showEndgameAreaMarking, isFalse);
    expect(seeker1Ctrl.effectiveEndgameStationForMap, isNull);
    expect(
      seeker1Ctrl.analysis.remainingAreaSqKm,
      closeTo(preEndgameSeekerArea, 0.05),
    );
    seeker1Ctrl.toggleEndgameAreaMarking(true);
    expect(seeker1Ctrl.showEndgameAreaMarking, isTrue);
    expect(seeker1Ctrl.effectiveEndgameStationForMap, stationA);
    expect(seeker1Ctrl.analysis.remainingAreaSqKm, closeTo(0.785, 0.08));

    // Hider station pins highlight the active Endgame station in deep orange.
    final hiderPins = buildMainMapStationPins(hiderCtrl);
    final zurichPin =
        hiderPins.firstWhere((p) => p.station.name == 'Zurich HB');
    expect(zurichPin.borderColor, Colors.deepOrange.shade500);

    // Repeated sync does not duplicate alerts or pushes.
    final hiderPushCountBefore = hiderNotifs.sent.length;
    await hiderCtrl.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    expect(hiderCtrl.pendingEndgameAlerts, hasLength(1));
    expect(hiderNotifs.sent.length, hiderPushCountBefore);

    // Hider is NOT allowed to untrigger / clear endgame.
    await hiderCtrl.clearEndgame();
    expect(hiderCtrl.activeGame.endgameStation, stationA);

    // 4. Seeker 1 untrigs / exits Endgame.
    hiderCtrl.dismissEndgameAlert(hiderCtrl.pendingEndgameAlerts.first.eventId);
    seeker1Notifs.sent.clear();
    seeker2Notifs.sent.clear();
    hiderNotifs.sent.clear();

    await seeker1Ctrl.clearEndgame();
    expect(seeker1Ctrl.activeGame.endgameStation, isNull);
    expect(
      seeker1Ctrl.analysis.remainingAreaSqKm,
      closeTo(preEndgameSeekerArea, 0.05),
    );
    expect(seeker1Ctrl.pendingEndgameAlerts, isEmpty);
    expect(
      seeker1Notifs.sent.any((n) => n.title == 'Endgame Ended'),
      isFalse,
    );

    // Hider & Seeker 2 sync: both restore full area, only Hider gets untrigger popup/push.
    await hiderCtrl.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    await seeker2Ctrl.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);

    for (final ctrl in [hiderCtrl, seeker2Ctrl]) {
      expect(ctrl.activeGame.endgameStation, isNull);
      expect(
        ctrl.analysis.remainingAreaSqKm,
        closeTo(preEndgameHiderArea, 0.05),
      );
    }
    expect(seeker2Ctrl.pendingEndgameAlerts, isEmpty);
    expect(
      seeker2Notifs.sent.any((n) => n.title == 'Endgame Ended'),
      isFalse,
    );
    expect(hiderCtrl.pendingEndgameAlerts, hasLength(1));
    expect(hiderCtrl.pendingEndgameAlerts.first.isStarted, isFalse);
    expect(hiderCtrl.pendingEndgameAlerts.first.stationName, 'Zurich HB');
    expect(
      hiderNotifs.sent.any(
        (n) =>
            n.title == 'Endgame Ended' &&
            n.body == 'Endgame was aborted at: Zurich HB',
      ),
      isTrue,
    );

    // Notification payload roundtrip + OK dismiss action work cleanly.
    final endPayload = hiderNotifs.sent.last.payload!;
    final parsed = GameController.parseEndgameNotificationPayload(endPayload);
    expect(parsed, isNotNull);
    expect(parsed!.isStarted, isFalse);
    expect(parsed.stationName, 'Zurich HB');
    final handled = await hiderCtrl.handleNotificationAction(
      payload: endPayload,
      actionId: LocalNotificationService.dismissVetoActionId,
    );
    expect(handled, isTrue);
    expect(hiderCtrl.pendingEndgameAlerts, isEmpty);
    expect(
      hiderNotifs.cancelled,
      contains(GameController.endgameNotificationId(parsed.eventId)),
    );
  });

  testWidgets(
      'Endgame status popups and Hider station sheet indicator render cleanly',
      (WidgetTester tester) async {
    final db = <String, dynamic>{};

    SharedPreferences.setMockInitialValues({
      'jetlag_default_relay_url_v1': firebaseBase,
    });
    final hiderCtrl = GameController(
      locationService: _FakeLocationService(),
      elevationService: ElevationService(
        client: MockClient((_) async => http.Response('', 404)),
      ),
      lobbySyncService: LobbySyncService(
        client: _createInMemoryFirebaseClient(db),
      ),
      firebaseSecurityService: FirebaseSecurityService(
        skipSdkInitialization: true,
      ),
    );
    await hiderCtrl.initialize();
    await hiderCtrl.setGameSize(GameSize.small);
    await hiderCtrl.setGameAreaPoints(areaPolygon);
    await hiderCtrl.setStationSourceMode(StationSourceMode.custom);
    await hiderCtrl.addCustomStation(name: 'Zurich HB', location: stationA);
    await hiderCtrl.setRole(PlayerRole.hider);
    await hiderCtrl.updateLobbyConfig(
      roomCode: 'EG02',
      relayBaseUrl: firebaseBase,
      playerName: 'Hider',
      isHost: true,
    );
    await hiderCtrl.finishHostSetupAndOpenLobby(roomCode: 'EG02');

    SharedPreferences.setMockInitialValues({
      'jetlag_default_relay_url_v1': firebaseBase,
    });
    final seekerCtrl = GameController(
      locationService: _FakeLocationService(),
      lobbySyncService: LobbySyncService(
        client: _createInMemoryFirebaseClient(db),
      ),
      firebaseSecurityService: FirebaseSecurityService(
        skipSdkInitialization: true,
      ),
    );
    await seekerCtrl.initialize();
    await seekerCtrl.updateLobbyConfig(
      playerName: 'Seeker',
      relayBaseUrl: firebaseBase,
    );
    await seekerCtrl.setRole(PlayerRole.seeker);
    await seekerCtrl.joinLobbyAndPullSetup('EG02', relayBaseUrl: firebaseBase);
    addTearDown(() {
      hiderCtrl.dispose();
      seekerCtrl.dispose();
    });

    await hiderCtrl.startGameFromLobby();
    await seekerCtrl.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    await hiderCtrl.completeHidingTimerNow();
    await seekerCtrl.completeHidingTimerNow();
    await hiderCtrl.confirmHidingZoneAndStartPlaying(station: stationA);
    await seekerCtrl.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    await seekerCtrl.startEndgameAtStation(stationA);
    await hiderCtrl.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);

    final station = hiderCtrl.activeGame.activeStations.first;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Column(
              children: [
                ElevatedButton(
                  onPressed: () => showEndgameStatusPopup(
                    ctx,
                    (
                      eventId: 'ev1',
                      isStarted: true,
                      stationName: 'Zurich HB',
                    ),
                  ),
                  child: const Text('Open Start Popup'),
                ),
                ElevatedButton(
                  onPressed: () => showEndgameStatusPopup(
                    ctx,
                    (
                      eventId: 'ev2',
                      isStarted: false,
                      stationName: 'Zurich HB',
                    ),
                  ),
                  child: const Text('Open End Popup'),
                ),
                ElevatedButton(
                  onPressed: () => showStationDetailSheet(
                    ctx,
                    hiderCtrl,
                    station,
                  ),
                  child: const Text('Open Station Sheet'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    // Trigger popup
    await tester.tap(find.text('Open Start Popup'));
    await tester.pumpAndSettle();
    expect(find.text('Endgame Started'), findsOneWidget);
    expect(find.text('Endgame was started at: Zurich HB'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    // Untrigger popup
    await tester.tap(find.text('Open End Popup'));
    await tester.pumpAndSettle();
    expect(find.text('Endgame Ended'), findsOneWidget);
    expect(find.text('Endgame was aborted at: Zurich HB'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    // Hider station detail sheet shows read-only Active Endgame Zone without Start/Exit buttons
    await tester.tap(find.text('Open Station Sheet'));
    await tester.pumpAndSettle();
    expect(find.text('Active Endgame Zone (500 m)'), findsOneWidget);
    expect(find.text('Start endgame'), findsNothing);
    expect(find.text('Exit endgame'), findsNothing);
  });

  testWidgets(
      'Main Menu bottom-right Credits button opens CreditsScreen with all attributions',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = GameController(locationService: _FakeLocationService());
    addTearDown(controller.dispose);
    await controller.initialize();

    await tester.pumpWidget(
      MaterialApp(
        home: StartFlowScreen(controller: controller),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('main_menu_github_link')), findsOneWidget);
    expect(find.byKey(const Key('main_menu_version_label')), findsOneWidget);
    expect(find.text('v1.7'), findsOneWidget);
    expect(find.byKey(const Key('main_menu_unofficial_label')), findsOneWidget);
    expect(find.text('unofficial'), findsOneWidget);

    // 2x2 grid: Active Game (grey placeholder) | Host Lobby / Join Lobby | Credits
    final activePlaceholder = find.byKey(
      const Key('main_menu_active_game_placeholder'),
    );
    final hostTile = find.ancestor(
      of: find.text('Host Lobby'),
      matching: find.byType(Card),
    ).first;
    final joinTile = find.ancestor(
      of: find.text('Join Lobby'),
      matching: find.byType(Card),
    ).first;
    final creditsTile = find.byKey(const Key('main_menu_credits_button'));
    expect(activePlaceholder, findsOneWidget);
    expect(find.text('Active Game'), findsOneWidget);
    expect(find.text('Currently no active game.'), findsOneWidget);
    expect(creditsTile, findsOneWidget);

    final activeRect = tester.getRect(activePlaceholder);
    final hostRect = tester.getRect(hostTile);
    final joinRect = tester.getRect(joinTile);
    final creditsRect = tester.getRect(creditsTile);
    expect(activeRect.left, lessThan(hostRect.left));
    expect((activeRect.top - hostRect.top).abs(), lessThan(2));
    expect(joinRect.left, lessThan(creditsRect.left));
    expect((joinRect.top - creditsRect.top).abs(), lessThan(2));
    expect(activeRect.bottom, lessThan(joinRect.top));
    expect(hostRect.bottom, lessThan(creditsRect.top));

    await tester.tap(creditsTile);
    await tester.pumpAndSettle();

    expect(find.byType(CreditsScreen), findsOneWidget);
    expect(find.text('Credits'), findsOneWidget);
    expect(find.byKey(const Key('credits_jetlag_card')), findsOneWidget);
    expect(find.byKey(const Key('credits_jetlag_emblem')), findsOneWidget);
    expect(find.byIcon(Icons.emoji_events_outlined), findsNothing);
    expect(find.byKey(const Key('credits_youtube_icon')), findsOneWidget);
    expect(find.text('Jet Lag: The Game'), findsWidgets);

    await tester.scrollUntilVisible(
      find.byKey(const Key('credits_osm_card')),
      200,
    );
    expect(find.textContaining('OpenStreetMap contributors'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.byKey(const Key('credits_testers_card')),
      200,
    );
    expect(find.text('Marlon'), findsOneWidget);
    expect(find.text('Tim'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.byKey(const Key('credits_developer_card')),
      200,
    );
    expect(find.textContaining('Cago2000'), findsWidgets);
    expect(find.text('github.com/Cago2000/JetLagApp'), findsOneWidget);
    expect(find.text('GNU GPL-3.0'), findsOneWidget);
  });

  testWidgets(
      'Questions tab shows fixed top Endgame section only in endgame and toggles area marking visibility',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = GameController(locationService: _FakeLocationService());
    addTearDown(controller.dispose);
    await controller.initialize();
    await controller.setRole(PlayerRole.seeker);
    await controller.setGameSize(GameSize.small);
    await controller.setGameAreaPoints(areaPolygon);
    await controller.setStationSourceMode(StationSourceMode.custom);
    await controller.addCustomStation(name: 'Zurich HB', location: stationA);
    await controller.addCustomStation(
      name: 'Zurich Oerlikon',
      location: stationB,
    );
    await controller.addRadarQuestion(
      center: stationA,
      radiusMeters: 2000,
      isHit: true,
    );
    final preEndgameArea = controller.analysis.remainingAreaSqKm;

    GeoPoint? locatedPoint;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: QuestionHistoryTab(
            controller: controller,
            onLocateOnMap: (p) => locatedPoint = p,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Hidden when not in Endgame
    expect(
      find.byKey(const Key('questions_endgame_fixed_section')),
      findsNothing,
    );

    // Start Endgame -> fixed section appears at top of Questions tab
    await controller.startEndgameAtStation(stationA);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('questions_endgame_fixed_section')),
      findsOneWidget,
    );
    expect(find.text('Endgame'), findsOneWidget);
    expect(find.textContaining('Zurich HB'), findsOneWidget);
    expect(controller.analysis.remainingAreaSqKm, closeTo(0.785, 0.08));

    // Toggle OFF -> reveals remaining pre-endgame area while staying in Endgame
    await tester.tap(find.byKey(const Key('questions_endgame_area_switch')));
    await tester.pumpAndSettle();
    expect(controller.isInEndgame, isTrue);
    expect(controller.showEndgameAreaMarking, isFalse);
    expect(
      controller.analysis.remainingAreaSqKm,
      closeTo(preEndgameArea, 0.05),
    );

    // Locate button remains usable even while area marking is toggled off
    await tester.tap(find.byKey(const Key('questions_endgame_locate_btn')));
    await tester.pumpAndSettle();
    expect(locatedPoint, stationA);

    // Toggle ON -> re-applies Endgame hiding-zone area
    await tester.tap(find.byKey(const Key('questions_endgame_area_switch')));
    await tester.pumpAndSettle();
    expect(controller.showEndgameAreaMarking, isTrue);
    expect(controller.analysis.remainingAreaSqKm, closeTo(0.785, 0.08));

    // Exit Endgame -> fixed section disappears
    await controller.clearEndgame();
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('questions_endgame_fixed_section')),
      findsNothing,
    );
  });

  test(
      'Reopening the app after multiple historical Endgame start/abort events does not replay old popups or push notifications',
      () async {
    final db = <String, dynamic>{};
    final hiderNotifs1 = _RecordingNotificationService();

    // 1. Setup live playing room with Hider (Host) and Seeker on isolated device storage
    SharedPreferences.setMockInitialValues({
      'jetlag_default_relay_url_v1': firebaseBase,
    });
    final hiderStorage = _InMemoryGameStorage();
    final seekerStorage = _InMemoryGameStorage();
    final hider1 = GameController(
      storage: hiderStorage,
      locationService: _FakeLocationService(),
      lobbySyncService: LobbySyncService(
        client: _createInMemoryFirebaseClient(db),
      ),
      firebaseSecurityService: FirebaseSecurityService(
        skipSdkInitialization: true,
      ),
      notificationService: hiderNotifs1,
    );
    await hider1.initialize();
    await hider1.setGameSize(GameSize.small);
    await hider1.setGameAreaPoints(areaPolygon);
    await hider1.setStationSourceMode(StationSourceMode.custom);
    await hider1.addCustomStation(name: 'Zurich HB', location: stationA);
    await hider1.addCustomStation(name: 'Zurich Oerlikon', location: stationB);
    await hider1.setRole(PlayerRole.hider);
    await hider1.updateLobbyConfig(
      roomCode: 'EG99',
      relayBaseUrl: firebaseBase,
      playerName: 'HiderHost',
      isHost: true,
    );
    expect(
      (await hider1.finishHostSetupAndOpenLobby(roomCode: 'EG99')).isSuccess,
      isTrue,
    );

    final seeker = GameController(
      storage: seekerStorage,
      locationService: _FakeLocationService(),
      lobbySyncService: LobbySyncService(
        client: _createInMemoryFirebaseClient(db),
      ),
      firebaseSecurityService: FirebaseSecurityService(
        skipSdkInitialization: true,
      ),
    );
    await seeker.initialize();
    await seeker.updateLobbyConfig(
      playerName: 'Seeker1',
      relayBaseUrl: firebaseBase,
    );
    await seeker.setRole(PlayerRole.seeker);
    expect(
      (await seeker.joinLobbyAndPullSetup('EG99', relayBaseUrl: firebaseBase))
          .isSuccess,
      isTrue,
    );

    // Advance both into playing.
    await hider1.startGameFromLobby();
    await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    await hider1.completeHidingTimerNow();
    await seeker.completeHidingTimerNow();
    await hider1.confirmHidingZoneAndStartPlaying(station: stationB);
    await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);

    // Seeker starts & aborts Endgame 3 times, then starts Endgame at stationA.
    await seeker.startEndgameAtStation(stationA);
    await seeker.clearEndgame();
    await seeker.startEndgameAtStation(stationB);
    await seeker.clearEndgame();
    await seeker.startEndgameAtStation(stationA);

    // Hider syncs all 5 historical control events in a single poll:
    // ONLY the single latest Endgame Started alert should fire (not all 5!).
    hiderNotifs1.sent.clear();
    await hider1.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    expect(hider1.activeGame.endgameStation, stationA);
    expect(hider1.pendingEndgameAlerts, hasLength(1));
    expect(hider1.pendingEndgameAlerts.first.isStarted, isTrue);
    expect(hider1.pendingEndgameAlerts.first.stationName, 'Zurich HB');
    expect(
      hiderNotifs1.sent.where((n) => n.title.startsWith('Endgame')),
      hasLength(1),
    );
    hider1.dismissEndgameAlert(hider1.pendingEndgameAlerts.first.eventId);

    // Simulate a COLD APP RESTART on the Hider's phone (new GameController
    // reading hiderStorage & syncing against the same Firebase DB).
    hider1.dispose();
    final hiderNotifs2 = _RecordingNotificationService();
    final hiderRestarted = GameController(
      storage: hiderStorage,
      locationService: _FakeLocationService(),
      lobbySyncService: LobbySyncService(
        client: _createInMemoryFirebaseClient(db),
      ),
      firebaseSecurityService: FirebaseSecurityService(
        skipSdkInitialization: true,
      ),
      notificationService: hiderNotifs2,
    );
    addTearDown(() {
      seeker.dispose();
      hiderRestarted.dispose();
    });

    await hiderRestarted.initialize();
    await hiderRestarted.syncLobbyNow(
      fetchLocationFirst: false,
      forcePoll: true,
    );
    // ZERO replayed popups or push notifications on app reopen!
    expect(hiderRestarted.activeGame.endgameStation, stationA);
    expect(hiderRestarted.pendingEndgameAlerts, isEmpty);
    expect(
      hiderNotifs2.sent.where((n) => n.title.startsWith('Endgame')),
      isEmpty,
    );

    // And if Seeker now aborts Endgame while reopened, Hider gets 1 fresh alert.
    await seeker.clearEndgame();
    await hiderRestarted.syncLobbyNow(
      fetchLocationFirst: false,
      forcePoll: true,
    );
    expect(hiderRestarted.activeGame.endgameStation, isNull);
    expect(hiderRestarted.pendingEndgameAlerts, hasLength(1));
    expect(hiderRestarted.pendingEndgameAlerts.first.isStarted, isFalse);
    expect(
      hiderRestarted.pendingEndgameAlerts.first.stationName,
      'Zurich HB',
    );
  });

  testWidgets(
      'Settings Default Name sits at the top, persists across restarts, and autofills when hosting or joining lobbies',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = GameController(locationService: _FakeLocationService());
    addTearDown(controller.dispose);
    await controller.initialize();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsTab(controller: controller, designOnly: true),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final nameField = find.byKey(const Key('settings_default_name_field'));
    expect(nameField, findsOneWidget);
    expect(find.text('Default Name'), findsOneWidget);
    expect(
      tester.getRect(nameField).bottom,
      lessThan(tester.getRect(find.text('Appearance')).top),
    );

    await tester.enterText(nameField, 'Marlon');
    await tester.pumpAndSettle();
    expect(controller.defaultPlayerName, 'Marlon');
    // Replaces default 'Player' placeholder on existing unstarted setup slot too
    expect(controller.lobby.playerName, 'Marlon');

    // Also verify hosting directly on the existing setup slot (where playerName started as 'Player')
    await controller.beginHostSetupDraft();
    await controller.setStationSourceMode(StationSourceMode.custom);
    await controller.addCustomStation(name: 'Zurich HB', location: stationA);
    final directHostRes = await controller.finishHostSetupAndOpenLobby(
      roomCode: 'NAME00',
      publishSetup: false,
    );
    expect(directHostRes.isSuccess, isTrue);
    expect(controller.lobby.playerName, 'Marlon');

    // Verify persistence on a fresh controller instance
    final reloaded = GameController(locationService: _FakeLocationService());
    addTearDown(reloaded.dispose);
    await reloaded.initialize();
    expect(reloaded.defaultPlayerName, 'Marlon');

    // Verify Host draft autofills playerName from Default Name
    await reloaded.beginHostSetupDraft();
    await reloaded.setStationSourceMode(StationSourceMode.custom);
    await reloaded.addCustomStation(name: 'Zurich HB', location: stationA);
    final openRes = await reloaded.finishHostSetupAndOpenLobby(
      roomCode: 'NAME01',
      publishSetup: false,
    );
    expect(openRes.isSuccess, isTrue);
    expect(reloaded.lobby.playerName, 'Marlon');

    // Verify Join Lobby screen prefills Your Player Name with Default Name
    await tester.pumpWidget(
      MaterialApp(
        home: StartFlowScreen(controller: reloaded),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Join Lobby'));
    await tester.pumpAndSettle();
    final joinNameField = find.widgetWithText(TextField, 'Your Player Name');
    expect(
      tester.widget<TextField>(joinNameField).controller?.text,
      'Marlon',
    );
  });
}
