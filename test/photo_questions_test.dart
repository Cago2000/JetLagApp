import 'dart:convert';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jetlag_app/main.dart';
import 'package:jetlag_app/models/game_models.dart';
import 'package:jetlag_app/models/geo_models.dart';
import 'package:jetlag_app/models/lobby_models.dart';
import 'package:jetlag_app/models/question_models.dart';
import 'package:jetlag_app/models/station_models.dart';
import 'package:jetlag_app/services/lobby_sync_service.dart';
import 'package:jetlag_app/services/local_notification_service.dart';
import 'package:jetlag_app/services/location_service.dart';
import 'package:jetlag_app/state/game_controller.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeLocationService extends LocationService {
  @override
  Future<LocationResult> getCurrentLocation() async =>
      const LocationResult.success(GeoPoint(47.3769, 8.5417));
}

class _RecordingNotificationService extends LocalNotificationService {
  final List<
      ({
        int id,
        String title,
        String body,
        bool ongoing,
        bool includeAnswerAction,
        int? countdownToEpochMs,
        String? payload,
      })> sent = [];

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
      includeAnswerAction: includeAnswerAction,
      countdownToEpochMs: countdownToEpochMs,
      payload: payload,
    ));
  }

  @override
  Future<void> cancel(int id) async {}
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

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('Photo catalog follows lifack.ch tiers, time limits, cost, and JSON roundtrip',
      () async {
    final controller = GameController(locationService: _FakeLocationService());
    await controller.initialize();

    await controller.setGameSize(GameSize.small);
    expect(controller.activeGame.enabledPhotoCategories.length, 6);
    expect(controller.activeGame.effectivePhotoTimeLimitMinutes, 10);

    await controller.setGameSize(GameSize.medium);
    expect(controller.activeGame.enabledPhotoCategories.length, 14);
    expect(controller.activeGame.effectivePhotoTimeLimitMinutes, 10);

    await controller.setGameSize(GameSize.large);
    expect(controller.activeGame.enabledPhotoCategories.length, 18);
    expect(controller.activeGame.effectivePhotoTimeLimitMinutes, 20);

    expect(QuestionType.photo.cardDrawRule, 'Draw 1, Keep 1');

    final q = await controller.addPhotoQuestion(
      category: PhotoCategory.theSky,
      notes: 'Include clouds if visible',
    );
    expect(q.timeLimitMinutes, 20);
    expect(q.isWaitingForAnswer, isTrue);
    expect(q.isAwaitingHiderGps, isFalse);

    final decoded = TrackedQuestion.fromJson(q.toJson());
    expect(decoded, isA<PhotoQuestion>());
    final decodedPhoto = decoded as PhotoQuestion;
    expect(decodedPhoto.category, PhotoCategory.theSky);
    expect(decodedPhoto.timeLimitMinutes, 20);
    expect(decodedPhoto.notes, 'Include clouds if visible');

    // Duplicate cost scales 2x
    expect(
      controller.nextQuestionCostMultiplier(
        TrackedQuestion.photoCostKey(PhotoCategory.theSky),
      ),
      2,
    );

    controller.dispose();
  });

  testWidgets(
      'Seeker sends Photo question, tracks it in Questions tab without map elimination, and gets time-ran-out push + popup',
      (WidgetTester tester) async {
    final notif = _RecordingNotificationService();
    final controller = GameController(
      locationService: _FakeLocationService(),
      notificationService: notif,
    );
    await controller.initialize();
    await controller.setGameSize(GameSize.small);
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      15000,
    );
    await controller.completeSetup();
    final areaBefore = controller.analysis.remainingAreaSqKm;

    await tester.pumpWidget(
      JetLagApp(
        controller: controller,
        mapBuilder: _mockMapBuilder,
      ),
    );
    await tester.pumpAndSettle();

    // Open Photo sheet from bottom bar and send a Photo question
    await tester.tap(find.text('Photo'));
    await tester.pumpAndSettle();
    expect(find.text('Photo Question'), findsOneWidget);
    expect(find.textContaining('10 min'), findsWidgets);

    await tester.tap(find.text('Send Photo Question'));
    await tester.pumpAndSettle();

    expect(controller.activeGame.questions.length, 1);
    final photoQ = controller.activeGame.questions.single as PhotoQuestion;
    expect(photoQ.category, PhotoCategory.aTree);
    expect(photoQ.isWaitingForAnswer, isTrue);
    // Remaining map area is completely unaffected
    expect(controller.analysis.remainingAreaSqKm, closeTo(areaBefore, 0.01));
    // Map banner shows Photo timer
    expect(find.textContaining('Photo timer:'), findsOneWidget);

    // Check Questions tab: shows Photo question with NO Switch and NO Send Answer button
    await tester.tap(find.text('Questions'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Photo: A Tree'), findsOneWidget);
    expect(find.textContaining('Send via chat'), findsOneWidget);
    expect(find.byType(Switch), findsNothing);
    expect(find.textContaining('Send Answer'), findsNothing);

    // Simulate timer running out -> Seeker gets push notification AND in-app popup
    await controller.revealPendingQuestionAnswersNow();
    await tester.pumpAndSettle();

    expect(
      notif.sent.any(
        (n) =>
            n.title == 'Photo Time Ran Out' &&
            n.body.contains('Photo: A Tree'),
      ),
      isTrue,
    );
    expect(find.text('Photo Time Ran Out'), findsOneWidget);
    expect(find.textContaining('Time ran out (10 min limit)'), findsOneWidget);

    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Photo Time Ran Out'), findsNothing);

    controller.dispose();
  });

  testWidgets(
      'Hider gets incoming Photo push + popup, can wait until timer expires, or mark answered early',
      (WidgetTester tester) async {
    final notif = _RecordingNotificationService();
    final controller = GameController(
      locationService: _FakeLocationService(),
      notificationService: notif,
    );
    await controller.initialize();
    await controller.setGameSize(GameSize.medium);
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      15000,
    );
    await controller.setRole(PlayerRole.hider);
    await controller.completeSetup();

    await tester.pumpWidget(
      JetLagApp(
        controller: controller,
        mapBuilder: _mockMapBuilder,
      ),
    );
    await tester.pumpAndSettle();

    // 1) Hider receives incoming Photo question and waits until timer runs out
    await controller.addPhotoQuestion(
      category: PhotoCategory.theSky,
      notes: 'No zoom',
    );
    await tester.pumpAndSettle();

    final incomingPush = notif.sent.where((n) => n.title == 'New Photo Question');
    expect(incomingPush.length, 1);
    expect(incomingPush.first.body, 'Photo: The Sky');
    expect(incomingPush.first.includeAnswerAction, isTrue);
    expect(incomingPush.first.countdownToEpochMs, isNotNull);

    expect(find.text('Incoming Photo Question'), findsOneWidget);
    expect(find.textContaining('Photo: The Sky'), findsOneWidget);
    expect(
      find.text(PhotoCategory.theSky.specification),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(OutlinedButton, 'Wait'),
      ),
      findsOneWidget,
    );
    expect(find.text('Photo sent'), findsOneWidget);
    expect(find.text('Cannot send photo'), findsOneWidget);

    // Tap Wait -> timer keeps running
    await tester.tap(find.text('Wait'));
    await tester.pumpAndSettle();
    expect(find.text('Incoming Photo Question'), findsNothing);
    expect(controller.isQuestionWaitActive, isTrue);

    // Timer expires -> Hider gets BOTH push notification AND in-app popup
    await controller.revealPendingQuestionAnswersNow();
    await tester.pumpAndSettle();

    expect(
      (controller.activeGame.questions.last as PhotoQuestion).isAnswered,
      isFalse,
    );
    expect(
      notif.sent.any(
        (n) =>
            n.title == 'Photo Time Ran Out' &&
            n.body.contains('Photo: The Sky'),
      ),
      isTrue,
    );
    expect(find.text('Photo Time Ran Out'), findsOneWidget);
    expect(find.textContaining('Time ran out (10 min limit)'), findsOneWidget);

    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    // 2) Second Photo question: Hider marks it Photo sent early from popup
    await controller.addPhotoQuestion(
      category: PhotoCategory.aTree,
    );
    await tester.pumpAndSettle();
    expect(find.text('Incoming Photo Question'), findsOneWidget);

    await tester.tap(find.text('Photo sent'));
    await tester.pumpAndSettle();

    final cleared = controller.activeGame.questions.last as PhotoQuestion;
    expect(cleared.isAnswered, isTrue);
    expect(cleared.cannotSend, isFalse);
    expect(cleared.isWaitingForAnswer, isFalse);
    expect(cleared.answerLabel, 'Photo sent');
    expect(controller.isQuestionWaitActive, isFalse);

    // 3) Third Photo question: Hider Wait -> answers "Cannot send photo" from Questions tab
    await controller.addPhotoQuestion(
      category: PhotoCategory.you,
    );
    await tester.pumpAndSettle();
    expect(find.text('Incoming Photo Question'), findsOneWidget);
    await tester.tap(find.text('Wait'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Questions'));
    await tester.pumpAndSettle();
    expect(find.text('Photo sent'), findsOneWidget);
    expect(find.text('Cannot send photo'), findsOneWidget);
    await tester.tap(find.text('Cannot send photo'));
    await tester.pumpAndSettle();

    final impossible = controller.activeGame.questions.last as PhotoQuestion;
    expect(impossible.isAnswered, isFalse);
    expect(impossible.cannotSend, isTrue);
    expect(impossible.isWaitingForAnswer, isFalse);
    expect(impossible.answerLabel, 'Cannot send photo');
    expect(find.textContaining('Time ran out'), findsOneWidget);

    controller.dispose();
  });

  testWidgets(
      'Photo prompt picker leaves headroom at top and has top-right X to close without selecting',
      (tester) async {
    final controller = GameController(
      locationService: _FakeLocationService(),
    );
    await controller.initialize();
    await controller.createGame(name: 'Large Photo Test', size: GameSize.large);
    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      15000,
    );
    await controller.completeSetup();
    await controller.setRole(PlayerRole.seeker);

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

    await tester.tap(find.text('Photo'));
    await tester.pumpAndSettle();

    expect(find.text('A Tree'), findsOneWidget);

    await tester.tap(find.byKey(const Key('photo_prompt_selector')));
    await tester.pumpAndSettle();

    expect(find.text('Select Photo Prompt'), findsOneWidget);
    final headerRect = tester.getRect(find.text('Select Photo Prompt'));
    expect(headerRect.top, greaterThan(100));

    final closeBtn = find.descendant(
      of: find.byType(BottomSheet).last,
      matching: find.byTooltip('Close'),
    );
    expect(closeBtn, findsOneWidget);
    expect(
      tester.getRect(closeBtn).left,
      greaterThan(headerRect.right - 4),
    );

    // Tapping top-right X dismisses without changing selection from A Tree
    await tester.tap(closeBtn);
    await tester.pumpAndSettle();
    expect(find.text('Select Photo Prompt'), findsNothing);
    expect(find.text('A Tree'), findsOneWidget);

    // Selecting another prompt updates the form cleanly
    await tester.tap(find.byKey(const Key('photo_prompt_selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('The Sky'));
    await tester.pumpAndSettle();
    expect(find.text('The Sky'), findsOneWidget);
    expect(find.text(PhotoCategory.theSky.specification), findsOneWidget);

    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    controller.dispose();
  });

  testWidgets(
      'Photo Answered push uses "Sent Photo of: [category]" and Photo Answered popup omits bottom text',
      (tester) async {
    final rooms = <String, List<String>>{};
    final sharedClient = MockClient((req) async {
      final topic = req.url.pathSegments.isNotEmpty
          ? req.url.pathSegments.first
          : 'default';
      final list = rooms.putIfAbsent(topic, () => <String>[]);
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
              'time': 10000 + e.key,
              'message': e.value,
            }),
          )
          .join('\n');
      return http.Response(ndjson, 200);
    });

    SharedPreferences.setMockInitialValues({
      'jetlag_default_relay_url_v1': GameLobbyState.legacyNtfyRelayBaseUrl,
    });
    final hider = GameController(
      locationService: _FakeLocationService(),
      lobbySyncService: LobbySyncService(client: sharedClient),
      notificationService: _RecordingNotificationService(),
    );
    await hider.initialize();
    await hider.setGameSize(GameSize.small);
    await hider.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      15000,
    );
    await hider.setStationSourceMode(StationSourceMode.custom);
    await hider.importCustomStationsFromText('Zurich HB, 47.3779, 8.5402');
    await hider.setRole(PlayerRole.hider);
    await hider.finishHostSetupAndOpenLobby(roomCode: 'PHOTO1');

    SharedPreferences.setMockInitialValues({
      'jetlag_default_relay_url_v1': GameLobbyState.legacyNtfyRelayBaseUrl,
    });
    final seekerNotifs = _RecordingNotificationService();
    final seeker = GameController(
      locationService: _FakeLocationService(),
      lobbySyncService: LobbySyncService(client: sharedClient),
      notificationService: seekerNotifs,
    );
    await seeker.initialize();
    await seeker.joinLobbyAndPullSetup('PHOTO1');
    await seeker.setRole(PlayerRole.seeker);
    await hider.startGameFromLobby(hidingDurationSecondsOverride: 0);
    await hider.confirmHidingZoneAndStartPlaying(
      station: const GeoPoint(47.3779, 8.5402),
    );
    await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    expect(seeker.phase, GamePhase.playing);

    await tester.pumpWidget(
      JetLagApp(
        controller: seeker,
        mapBuilder: _mockMapBuilder,
      ),
    );
    await tester.pumpAndSettle();

    final pending = await seeker.addPhotoQuestion(
      category: PhotoCategory.theSky,
    );
    await hider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    await hider.answerQuestionEarly(pending.id, outcome: true);

    await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    await tester.pumpAndSettle();

    expect(
      seekerNotifs.sent.any(
        (n) =>
            n.title == 'Photo Answered' && n.body == 'Sent Photo of: The Sky',
      ),
      isTrue,
    );
    expect(find.text('Photo Answered'), findsOneWidget);
    expect(find.text('Photo sent'), findsOneWidget);
    expect(
      find.text('The Hider marked this photo question as answered in chat.'),
      findsNothing,
    );
    expect(find.text('Marked as answered and synced to Seekers.'), findsNothing);

    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    // Also test "Cannot send photo" syncs push + popup to Seeker
    final pendingCannot = await seeker.addPhotoQuestion(
      category: PhotoCategory.aTree,
    );
    await hider.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    await hider.answerQuestionEarly(pendingCannot.id, cannotSendPhoto: true);

    await seeker.syncLobbyNow(fetchLocationFirst: false, forcePoll: true);
    await tester.pumpAndSettle();

    expect(
      seekerNotifs.sent.any(
        (n) =>
            n.title == 'Cannot Send Photo' &&
            n.body == 'Cannot send photo of: A Tree',
      ),
      isTrue,
    );
    expect(find.text('Cannot Send Photo'), findsOneWidget);
    expect(find.text('Cannot send photo'), findsOneWidget);

    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    hider.dispose();
    seeker.dispose();
  });
}
