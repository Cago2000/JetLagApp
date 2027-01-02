import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_app/models/game_models.dart';
import 'package:jetlag_app/models/geo_models.dart';
import 'package:jetlag_app/models/lobby_models.dart';
import 'package:jetlag_app/models/station_models.dart';
import 'package:jetlag_app/services/game_storage_service.dart';
import 'package:jetlag_app/state/game_controller.dart';
import 'package:jetlag_app/widgets/start_flow_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
      'Lobby Waiting Room shows GPS readiness banner and warns Host in Start Game confirmation when players lack GPS',
      (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = GameStorageService();
    final now = DateTime.now().millisecondsSinceEpoch;
    final game = JetLagGame.createDefault(id: 'lobby_ready_1').copyWith(
      phase: GamePhase.lobby,
      isSetupComplete: true,
      role: PlayerRole.hider,
      stationSourceMode: StationSourceMode.both,
      customStations: const [
        TrainStation(
          id: 's1',
          name: 'Essen Hbf',
          location: GeoPoint(51.4513, 7.0148),
          source: StationSource.custom,
        ),
      ],
      lobby: GameLobbyState(
        enabled: true,
        isHost: true,
        liveSyncEnabled: false,
        roomCode: 'RDY1',
        playerName: 'Host',
        localPlayerId: 'p1',
        players: [
          LobbyPlayer(
            id: 'p1',
            name: 'Host',
            role: PlayerRole.hider,
            isHost: true,
            hasGps: true,
            updatedAtEpochMs: now,
          ),
          LobbyPlayer(
            id: 'p2',
            name: 'Tim',
            role: PlayerRole.seeker,
            hasGps: false,
            updatedAtEpochMs: now,
          ),
        ],
      ),
    );
    await store.saveAll([game], 'lobby_ready_1');
    final controller = GameController(storage: store);
    await controller.initialize();

    await tester.pumpWidget(
      MaterialApp(
        home: StartFlowScreen(
          controller: controller,
          initialStep: StartFlowStep.lobbyRoom,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.byKey(const Key('lobby_readiness_banner')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('GPS off for: Tim'), findsOneWidget);

    // Tap Start Game -> confirmation dialog includes GPS heads-up for Tim & red confirm button
    await tester.tap(find.byKey(const Key('lobby_start_round_btn')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('GPS is currently off for: Tim.'),
      findsOneWidget,
    );
    final confirmBtn = tester.widget<FilledButton>(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(FilledButton),
      ),
    );
    expect(
      confirmBtn.style?.backgroundColor?.resolve(<WidgetState>{}),
      Colors.red.shade700,
    );

    // Dismiss dialog cleanly
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    controller.dispose();
  });
}
