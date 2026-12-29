import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jetlag_app/models/game_models.dart';
import 'package:jetlag_app/models/geo_models.dart';
import 'package:jetlag_app/models/lobby_models.dart';
import 'package:jetlag_app/services/firebase_security_service.dart';
import 'package:jetlag_app/services/game_storage_service.dart';
import 'package:jetlag_app/services/lobby_sync_service.dart';
import 'package:jetlag_app/services/location_service.dart';
import 'package:jetlag_app/state/game_controller.dart';
import 'package:jetlag_app/widgets/cached_data_screen.dart';
import 'package:jetlag_app/widgets/start_flow_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeLocationService extends LocationService {
  @override
  Future<bool> hasLocationPermission() async => true;

  @override
  Future<LocationResult> getCurrentLocation() async =>
      const LocationResult.success(GeoPoint(47.3779, 8.5402));
}

void main() {
  const firebaseBase = 'https://jetlag-test-default-rtdb.firebaseio.com';

  test(
      'checkFirebaseRoomExists distinguishes live rooms, deleted rooms, GPS-only ghosts, and network errors',
      () async {
    final rooms = <String, dynamic>{
      LobbySyncService.topicForRoom('LIVE01'): {'setup': true, 'players': true},
      LobbySyncService.topicForRoom('GHOST1'): {'gps': true},
      LobbySyncService.topicForRoom('EMPTY1'): <String, dynamic>{},
    };
    var failServer = false;
    final seenShallowQueries = <bool>[];

    final service = LobbySyncService(
      client: MockClient((req) async {
        seenShallowQueries.add(req.url.queryParameters['shallow'] == 'true');
        if (failServer) {
          return http.Response('Internal Server Error', 500);
        }
        final path = req.url.path.replaceFirst(RegExp(r'^/'), '');
        final clean =
            path.endsWith('.json') ? path.substring(0, path.length - 5) : path;
        final parts = clean.split('/');
        if (parts.length == 2 && parts[0] == 'rooms') {
          final topic = parts[1];
          if (!rooms.containsKey(topic)) {
            return http.Response('null', 200);
          }
          return http.Response(jsonEncode(rooms[topic]), 200);
        }
        return http.Response('null', 404);
      }),
    );

    expect(
      await service.checkFirebaseRoomExists(
        roomCode: 'LIVE01',
        relayBaseUrl: firebaseBase,
      ),
      isTrue,
    );
    expect(
      await service.checkFirebaseRoomExists(
        roomCode: 'GONE01',
        relayBaseUrl: firebaseBase,
      ),
      isFalse,
    );
    expect(
      await service.checkFirebaseRoomExists(
        roomCode: 'GHOST1',
        relayBaseUrl: firebaseBase,
      ),
      isFalse,
    );
    expect(
      await service.checkFirebaseRoomExists(
        roomCode: 'EMPTY1',
        relayBaseUrl: firebaseBase,
      ),
      isFalse,
    );
    expect(seenShallowQueries, everyElement(isTrue));

    // Network/server errors return null (indeterminate) -> never purge offline
    failServer = true;
    expect(
      await service.checkFirebaseRoomExists(
        roomCode: 'LIVE01',
        relayBaseUrl: firebaseBase,
      ),
      isNull,
    );

    // Non-Firebase URLs return null
    failServer = false;
    expect(
      await service.checkFirebaseRoomExists(
        roomCode: 'LIVE01',
        relayBaseUrl: '',
      ),
      isNull,
    );
  });

  test(
      'syncActiveLobbiesWithFirebase prunes deleted Firebase rooms without writing back and keeps live or offline rooms',
      () async {
    SharedPreferences.setMockInitialValues({});
    final liveRooms = <String, dynamic>{
      LobbySyncService.topicForRoom('LIVE01'): {'setup': true, 'players': true},
    };
    final writeRequests = <String>[];
    var offline = false;

    final client = MockClient((req) async {
      if (req.method != 'GET') {
        writeRequests.add('${req.method} ${req.url.path}');
        return http.Response('null', 200);
      }
      if (offline) {
        return http.Response('Service Unavailable', 503);
      }
      final path = req.url.path.replaceFirst(RegExp(r'^/'), '');
      final clean =
          path.endsWith('.json') ? path.substring(0, path.length - 5) : path;
      final parts = clean.split('/');
      if (parts.length == 2 && parts[0] == 'rooms') {
        final node = liveRooms[parts[1]];
        return http.Response(jsonEncode(node), 200);
      }
      return http.Response('null', 200);
    });

    final liveGame = JetLagGame.createDefault(
      id: 'lobby-live',
      name: 'Live Lobby',
    ).copyWith(
      updatedAt: DateTime(2026, 6, 1, 9, 0),
      phase: GamePhase.lobby,
      role: PlayerRole.seeker,
      lobby: const GameLobbyState(
        enabled: true,
        liveSyncEnabled: true,
        roomCode: 'LIVE01',
        relayBaseUrl: firebaseBase,
        localPlayerId: 'dev-1',
      ),
    );
    final deletedBackground = JetLagGame.createDefault(
      id: 'lobby-deleted-bg',
      name: 'Deleted Background Lobby',
    ).copyWith(
      updatedAt: DateTime(2026, 6, 1, 10, 0),
      phase: GamePhase.lobby,
      role: PlayerRole.hider,
      lobby: const GameLobbyState(
        enabled: true,
        liveSyncEnabled: true,
        roomCode: 'DELBG1',
        relayBaseUrl: firebaseBase,
        localPlayerId: 'dev-1',
      ),
    );
    final deletedCurrent = JetLagGame.createDefault(
      id: 'lobby-deleted-cur',
      name: 'Deleted Current Lobby',
    ).copyWith(
      updatedAt: DateTime(2026, 6, 1, 12, 0),
      phase: GamePhase.playing,
      role: PlayerRole.seeker,
      lobby: const GameLobbyState(
        enabled: true,
        liveSyncEnabled: true,
        roomCode: 'DELCUR',
        relayBaseUrl: firebaseBase,
        localPlayerId: 'dev-1',
      ),
    );

    final store = GameStorageService();
    await store.saveAll(
      [liveGame, deletedBackground, deletedCurrent],
      deletedCurrent.id,
    );

    final controller = GameController(
      storage: store,
      locationService: _FakeLocationService(),
      lobbySyncService: LobbySyncService(client: client),
      firebaseSecurityService: FirebaseSecurityService(
        skipSdkInitialization: true,
      ),
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    // While offline, nothing is purged.
    offline = true;
    final offlineRemoved = await controller.syncActiveLobbiesWithFirebase();
    expect(offlineRemoved, 0);
    expect(controller.activeLobbyGames, hasLength(3));

    // When online, both deleted lobbies (background + current) are removed
    // without issuing any writes back into Firebase, and Live Lobby remains.
    offline = false;
    writeRequests.clear();
    final removed = await controller.syncActiveLobbiesWithFirebase();
    expect(removed, 2);
    expect(writeRequests, isEmpty);
    expect(
      controller.activeLobbyGames.map((g) => g.id).toList(),
      ['lobby-live'],
    );
    expect(controller.resumableGame?.id, 'lobby-live');
  });

  testWidgets(
      'CachedDataScreen and Main Menu automatically sync and prune lobbies deleted in Firebase',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final liveRooms = <String, dynamic>{
      LobbySyncService.topicForRoom('LIVE02'): {'setup': true, 'players': true},
      LobbySyncService.topicForRoom('KEEP03'): {'setup': true, 'players': true},
    };

    final client = MockClient((req) async {
      final path = req.url.path.replaceFirst(RegExp(r'^/'), '');
      final clean =
          path.endsWith('.json') ? path.substring(0, path.length - 5) : path;
      final parts = clean.split('/');
      if (parts.length == 2 && parts[0] == 'rooms') {
        return http.Response(jsonEncode(liveRooms[parts[1]]), 200);
      }
      return http.Response('null', 200);
    });

    final deletedLobby = JetLagGame.createDefault(
      id: 'lobby-gone',
      name: 'Deleted In Firebase',
    ).copyWith(
      updatedAt: DateTime(2026, 6, 1, 13, 0),
      phase: GamePhase.lobby,
      role: PlayerRole.seeker,
      lobby: const GameLobbyState(
        enabled: true,
        liveSyncEnabled: true,
        roomCode: 'GONE99',
        relayBaseUrl: firebaseBase,
        localPlayerId: 'dev-1',
      ),
    );
    final liveLobby = JetLagGame.createDefault(
      id: 'lobby-live-2',
      name: 'Still Alive Lobby',
    ).copyWith(
      updatedAt: DateTime(2026, 6, 1, 11, 0),
      phase: GamePhase.playing,
      role: PlayerRole.hider,
      lobby: const GameLobbyState(
        enabled: true,
        liveSyncEnabled: true,
        roomCode: 'LIVE02',
        relayBaseUrl: firebaseBase,
        localPlayerId: 'dev-1',
      ),
    );
    final setupPlaceholder = JetLagGame.createDefault(
      id: 'setup-slot',
      name: 'Game 1',
    );

    final store = GameStorageService();
    await store.saveAll(
      [setupPlaceholder, liveLobby, deletedLobby],
      setupPlaceholder.id,
    );

    final controller = GameController(
      storage: store,
      locationService: _FakeLocationService(),
      lobbySyncService: LobbySyncService(client: client),
      firebaseSecurityService: FirebaseSecurityService(
        skipSdkInitialization: true,
      ),
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    // Opening CachedDataScreen automatically prunes the deleted Firebase lobby.
    await tester.pumpWidget(
      MaterialApp(
        home: CachedDataScreen(controller: controller),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Deleted In Firebase'), findsNothing);
    expect(find.text('Still Alive Lobby'), findsOneWidget);
    expect(find.byKey(const Key('active_lobbies_sync_button')), findsOneWidget);

    // Delete the remaining room remotely in Firebase, then tap manual Sync button.
    liveRooms.remove(LobbySyncService.topicForRoom('LIVE02'));
    await tester.tap(find.byKey(const Key('active_lobbies_sync_button')));
    await tester.pumpAndSettle();

    expect(find.text('Still Alive Lobby'), findsNothing);
    expect(find.text('No active lobbies on this device.'), findsOneWidget);

    // Also verify Main Menu auto-sync drops a deleted resumable lobby on mount.
    final deletedOnMenu = JetLagGame.createDefault(
      id: 'lobby-menu-gone',
      name: 'Gone Menu Lobby',
    ).copyWith(
      updatedAt: DateTime(2026, 6, 1, 15, 0),
      phase: GamePhase.lobby,
      role: PlayerRole.seeker,
      lobby: const GameLobbyState(
        enabled: true,
        liveSyncEnabled: true,
        roomCode: 'KEEP03',
        relayBaseUrl: firebaseBase,
        localPlayerId: 'dev-1',
      ),
    );
    await store.saveAll([setupPlaceholder, deletedOnMenu], setupPlaceholder.id);
    final menuController = GameController(
      storage: store,
      locationService: _FakeLocationService(),
      lobbySyncService: LobbySyncService(client: client),
      firebaseSecurityService: FirebaseSecurityService(
        skipSdkInitialization: true,
      ),
    );
    addTearDown(menuController.dispose);
    await menuController.initialize();
    expect(menuController.resumableGame?.id, 'lobby-menu-gone');

    // Delete KEEP03 in Firebase before opening Main Menu.
    liveRooms.remove(LobbySyncService.topicForRoom('KEEP03'));
    await tester.pumpWidget(
      MaterialApp(
        home: StartFlowScreen(controller: menuController),
      ),
    );
    await tester.pumpAndSettle();

    expect(menuController.activeLobbyGames, isEmpty);
    expect(menuController.resumableGame, isNull);
    expect(find.text('Gone Menu Lobby'), findsNothing);
  });
}
