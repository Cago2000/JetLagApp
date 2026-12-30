import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jetlag_app/models/game_models.dart';
import 'package:jetlag_app/services/firebase_security_service.dart';
import 'package:jetlag_app/services/lobby_sync_service.dart';

class _SyntheticSseClient extends http.BaseClient {
  _SyntheticSseClient(this.handlers);

  final Map<String, StreamController<List<int>>> handlers;
  final List<Uri> requestedUris = [];
  int statusCodeOverride = 200;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requestedUris.add(request.url);
    final subpath = _subpathFrom(request.url.path);
    if (statusCodeOverride != 200) {
      return http.StreamedResponse(
        const Stream<List<int>>.empty(),
        statusCodeOverride,
        request: request,
      );
    }
    final ctrl = handlers.putIfAbsent(
      subpath,
      () => StreamController<List<int>>.broadcast(),
    );
    return http.StreamedResponse(
      ctrl.stream,
      200,
      request: request,
      headers: const {'content-type': 'text/event-stream'},
    );
  }

  static String _subpathFrom(String path) {
    final clean = path.endsWith('.json')
        ? path.substring(0, path.length - 5)
        : path;
    final parts = clean.split('/').where((s) => s.isNotEmpty).toList();
    return parts.isEmpty ? '' : parts.last;
  }

  @override
  void close() {
    for (final c in handlers.values) {
      if (!c.isClosed) {
        unawaited(c.close());
      }
    }
  }
}

void main() {
  const firebaseBase = 'https://jetlag-sse-test-default-rtdb.firebaseio.com';

  group('Firebase SSE streaming & auth resilience', () {
    test(
        'openFirebaseRoomStream merges put, patch, and null-delete deltas into live snapshots',
        () async {
      final sseControllers = <String, StreamController<List<int>>>{
        'gps': StreamController<List<int>>.broadcast(),
        'players': StreamController<List<int>>.broadcast(),
        'questions': StreamController<List<int>>.broadcast(),
        'cards': StreamController<List<int>>.broadcast(),
        'controls': StreamController<List<int>>.broadcast(),
      };
      final sseClient = _SyntheticSseClient(sseControllers);

      final restClient = MockClient((req) async => http.Response('true', 200));
      final security = FirebaseSecurityService(
        skipSdkInitialization: true,
        uidOverride: () => 'uid-sse-1',
        authTokenOverride: ({bool forceRefresh = false}) async => 'tok-1',
        appCheckTokenOverride: ({bool forceRefresh = false}) async => 'ac-1',
      );
      final service = LobbySyncService(
        client: restClient,
        firebaseSecurityService: security,
        streamClientFactory: () => sseClient,
      );

      final snapshots = <LobbyPollResult>[];
      final sub = service
          .openFirebaseRoomStream(
            roomCode: 'SSE1',
            relayBaseUrl: firebaseBase,
          )
          .listen((event) {
        if (event.hasSnapshot) {
          snapshots.add(event.snapshot!);
        }
      });

      void emit(String subpath, String event, String path, dynamic data) {
        final payload = jsonEncode({'path': path, 'data': data});
        sseControllers[subpath]!.add(
          utf8.encode('event: $event\ndata: $payload\n\n'),
        );
      }

      // Let stream subscribe
      await Future<void>.delayed(const Duration(milliseconds: 30));

      // Initial puts across all 5 subpaths
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      emit('gps', 'put', '/', {
        'seeker': {
          'kind': 'group_gps',
          'team': 'seeker',
          'lat': 51.4556,
          'lng': 7.0116,
          'sender': 'Alice',
          'senderId': 'p1',
          'ts': nowMs,
        },
      });
      emit('players', 'put', '/', {
        'p1': {
          'id': 'p1',
          'name': 'Alice',
          'role': 'seeker',
          'isHost': true,
          'hasGps': true,
          'updatedAtEpochMs': nowMs,
        },
      });
      emit('questions', 'put', '/', null);
      emit('cards', 'put', '/', null);
      emit('controls', 'put', '/', {
        'ev1': LobbyControlEvent(
          action: 'start_game',
          phase: GamePhase.hiding,
          roundNumber: 1,
          ts: nowMs,
          eventId: 'ev1',
          senderId: 'p1',
        ).toJson(),
      });

      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(snapshots, isNotEmpty);
      expect(snapshots.last.seekerGps?.location.latitude, closeTo(51.4556, 1e-4));
      expect(snapshots.last.playerUpdates?.length, 1);
      expect(snapshots.last.controlEvents?.first.action, 'start_game');

      // Patch adds a second player & updates seeker GPS
      emit('players', 'patch', '/', {
        'p2': {
          'id': 'p2',
          'name': 'Bob',
          'role': 'hider',
          'isHost': false,
          'hasGps': false,
          'updatedAtEpochMs': nowMs + 10,
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(snapshots.last.playerUpdates?.map((p) => p.name).toSet(), {
        'Alice',
        'Bob',
      });

      // Null delete removes player p2
      emit('players', 'put', '/p2', null);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(snapshots.last.playerUpdates?.map((p) => p.name).toList(), [
        'Alice',
      ]);

      await sub.cancel();
    });

    test('auth_revoked SSE event triggers forceRefresh on auth and App Check tokens',
        () async {
      final sseControllers = <String, StreamController<List<int>>>{
        'gps': StreamController<List<int>>.broadcast(),
        'players': StreamController<List<int>>.broadcast(),
        'questions': StreamController<List<int>>.broadcast(),
        'cards': StreamController<List<int>>.broadcast(),
        'controls': StreamController<List<int>>.broadcast(),
      };
      final sseClient = _SyntheticSseClient(sseControllers);
      var authForceRefreshes = 0;
      var appCheckForceRefreshes = 0;
      final security = FirebaseSecurityService(
        skipSdkInitialization: true,
        uidOverride: () => 'uid-sse-2',
        authTokenOverride: ({bool forceRefresh = false}) async {
          if (forceRefresh) authForceRefreshes++;
          return 'tok-$authForceRefreshes';
        },
        appCheckTokenOverride: ({bool forceRefresh = false}) async {
          if (forceRefresh) appCheckForceRefreshes++;
          return 'ac-$appCheckForceRefreshes';
        },
      );
      final service = LobbySyncService(
        client: MockClient((req) async => http.Response('true', 200)),
        firebaseSecurityService: security,
        streamClientFactory: () => sseClient,
      );

      final done = Completer<void>();
      final sub = service
          .openFirebaseRoomStream(
            roomCode: 'AUTH1',
            relayBaseUrl: firebaseBase,
          )
          .listen(
            (_) {},
            onDone: () {
              if (!done.isCompleted) done.complete();
            },
          );

      await Future<void>.delayed(const Duration(milliseconds: 30));
      sseControllers['gps']!.add(utf8.encode('event: auth_revoked\ndata: null\n\n'));
      await done.future.timeout(const Duration(seconds: 2));

      expect(authForceRefreshes, greaterThanOrEqualTo(1));
      expect(appCheckForceRefreshes, greaterThanOrEqualTo(1));
      await sub.cancel();
    });

    test('checkFirebaseRoomExists treats members-only zombie node as deleted',
        () async {
      final service = LobbySyncService(
        client: MockClient((req) async {
          if (req.url.path.contains('zombie1')) {
            return http.Response(jsonEncode({'members': true}), 200);
          }
          if (req.url.path.contains('real01')) {
            return http.Response(
              jsonEncode({'members': true, 'setup': true}),
              200,
            );
          }
          return http.Response('null', 200);
        }),
      );

      expect(
        await service.checkFirebaseRoomExists(
          roomCode: 'ZOMBIE1',
          relayBaseUrl: firebaseBase,
        ),
        isFalse,
      );
      expect(
        await service.checkFirebaseRoomExists(
          roomCode: 'REAL01',
          relayBaseUrl: firebaseBase,
        ),
        isTrue,
      );
    });
  });
}
