import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../models/lobby_models.dart';
import '../models/question_models.dart';
import 'game_transfer_service.dart';

class LobbyPublishResult {
  const LobbyPublishResult.success()
      : errorMessage = null,
        isRateLimited = false,
        retryAfterSeconds = null;

  const LobbyPublishResult.failure(
    this.errorMessage, {
    this.isRateLimited = false,
    this.retryAfterSeconds,
  });

  final String? errorMessage;
  final bool isRateLimited;
  final int? retryAfterSeconds;

  bool get isSuccess => errorMessage == null;
}

class LobbyPollResult {
  const LobbyPollResult.success({
    this.seekerGps,
    this.hiderGps,
    this.sharedGameJson,
    this.sharedQuestions,
    this.sharedCards,
    this.sharedQuestionsUpdatedAtMs,
    this.sharedQuestionsClientId,
    this.sharedQuestionsBatchId,
    this.latestServerEventTimeSeconds,
  })  : errorMessage = null,
        isRateLimited = false,
        retryAfterSeconds = null;

  const LobbyPollResult.failure(
    this.errorMessage, {
    this.isRateLimited = false,
    this.retryAfterSeconds,
  })  : seekerGps = null,
        hiderGps = null,
        sharedGameJson = null,
        sharedQuestions = null,
        sharedCards = null,
        sharedQuestionsUpdatedAtMs = null,
        sharedQuestionsClientId = null,
        sharedQuestionsBatchId = null,
        latestServerEventTimeSeconds = null;

  final GroupGpsReading? seekerGps;
  final GroupGpsReading? hiderGps;
  final String? sharedGameJson;
  final List<TrackedQuestion>? sharedQuestions;
  final List<HiderCard>? sharedCards;
  final int? sharedQuestionsUpdatedAtMs;
  final String? sharedQuestionsClientId;
  final String? sharedQuestionsBatchId;
  final int? latestServerEventTimeSeconds;
  final String? errorMessage;
  final bool isRateLimited;
  final int? retryAfterSeconds;

  bool get isSuccess => errorMessage == null;
}

/// Syncs Seeker & Hider group GPS coordinates and optional game config over a
/// room topic (defaults to ntfy.sh HTTP JSON pub/sub, or a custom relay URL).
class LobbySyncService {
  LobbySyncService({
    http.Client? client,
    GameTransferService? transferService,
  })  : _client = client ?? http.Client(),
        _transferService = transferService ?? GameTransferService();

  final http.Client _client;
  final GameTransferService _transferService;
  final Map<String, Map<String, dynamic>> _attachmentCache = {};

  static String generateRoomCode() {
    final rng = math.Random.secure();
    final digits = 1000 + rng.nextInt(9000);
    return 'JET-$digits';
  }

  static String topicForRoom(String roomCode) {
    final clean = roomCode
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    return 'jetlag-hs-${clean.isEmpty ? 'default' : clean}';
  }

  Uri _topicUri(String relayBaseUrl, String roomCode, {String suffix = ''}) {
    final base = relayBaseUrl.trim().isEmpty
        ? GameLobbyState.defaultRelayBaseUrl
        : relayBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final topic = topicForRoom(roomCode);
    return Uri.parse('$base/$topic$suffix');
  }

  int _parseRetryAfterSeconds(http.Response res) {
    final raw = int.tryParse(res.headers['retry-after'] ?? '');
    if (raw == null || raw <= 0) return 30;
    return raw.clamp(15, 180);
  }

  Future<LobbyPublishResult> publishGroupLocation({
    required String roomCode,
    required PlayerRole team,
    required GeoPoint location,
    String playerName = 'Player',
    String relayBaseUrl = GameLobbyState.defaultRelayBaseUrl,
  }) async {
    if (roomCode.trim().isEmpty) {
      return const LobbyPublishResult.failure('Enter a lobby room code first.');
    }
    try {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final payload = jsonEncode({
        'kind': 'group_gps',
        'team': team.name,
        'lat': location.latitude,
        'lng': location.longitude,
        'sender': playerName.trim().isEmpty ? team.label : playerName.trim(),
        'ts': nowMs,
      });

      final res = await _client
          .post(
            _topicUri(relayBaseUrl, roomCode),
            headers: const {'Content-Type': 'text/plain; charset=UTF-8'},
            body: payload,
          )
          .timeout(const Duration(seconds: 10));

      if (res.statusCode == 429) {
        final retry = _parseRetryAfterSeconds(res);
        return LobbyPublishResult.failure(
          'Lobby relay rate limit (HTTP 429). Retrying in ${retry}s.',
          isRateLimited: true,
          retryAfterSeconds: retry,
        );
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return LobbyPublishResult.failure(
          'Lobby sync returned HTTP ${res.statusCode}.',
        );
      }
      return const LobbyPublishResult.success();
    } catch (e) {
      return LobbyPublishResult.failure('Lobby publish failed: $e');
    }
  }

  Future<LobbyPublishResult> publishGameSetup({
    required String roomCode,
    required JetLagGame game,
    String relayBaseUrl = GameLobbyState.defaultRelayBaseUrl,
  }) async {
    if (roomCode.trim().isEmpty) {
      return const LobbyPublishResult.failure('Enter a lobby room code first.');
    }
    try {
      final setupJson = _transferService.encodeGame(
        game,
        settingsAndStationsOnly: true,
      );
      final payload = jsonEncode({
        'kind': 'game_setup',
        'ts': DateTime.now().millisecondsSinceEpoch,
        'data': setupJson,
      });

      final res = await _client
          .post(
            _topicUri(relayBaseUrl, roomCode),
            headers: const {'Content-Type': 'text/plain; charset=UTF-8'},
            body: payload,
          )
          .timeout(const Duration(seconds: 15));

      if (res.statusCode == 429) {
        final retry = _parseRetryAfterSeconds(res);
        return LobbyPublishResult.failure(
          'Lobby relay rate limit (HTTP 429). Retrying in ${retry}s.',
          isRateLimited: true,
          retryAfterSeconds: retry,
        );
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return LobbyPublishResult.failure(
          'Lobby setup publish returned HTTP ${res.statusCode}.',
        );
      }
      return const LobbyPublishResult.success();
    } catch (e) {
      return LobbyPublishResult.failure('Lobby setup publish failed: $e');
    }
  }

  Future<LobbyPublishResult> publishQuestions({
    required String roomCode,
    required List<TrackedQuestion> questions,
    List<HiderCard> cards = const [],
    String clientId = '',
    String batchId = '',
    String relayBaseUrl = GameLobbyState.defaultRelayBaseUrl,
  }) async {
    if (roomCode.trim().isEmpty) {
      return const LobbyPublishResult.failure('Enter a lobby room code first.');
    }
    try {
      final payload = jsonEncode({
        'kind': 'questions_sync',
        'ts': DateTime.now().millisecondsSinceEpoch,
        if (clientId.isNotEmpty) 'clientId': clientId,
        if (batchId.isNotEmpty) 'batchId': batchId,
        'questions': questions.map((q) => q.toJson()).toList(),
        'cards': cards.map((c) => c.toJson()).toList(),
      });

      final res = await _client
          .post(
            _topicUri(relayBaseUrl, roomCode),
            headers: const {'Content-Type': 'text/plain; charset=UTF-8'},
            body: payload,
          )
          .timeout(const Duration(seconds: 12));

      if (res.statusCode == 429) {
        final retry = _parseRetryAfterSeconds(res);
        return LobbyPublishResult.failure(
          'Lobby relay rate limit (HTTP 429). Retrying in ${retry}s.',
          isRateLimited: true,
          retryAfterSeconds: retry,
        );
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return LobbyPublishResult.failure(
          'Lobby questions publish returned HTTP ${res.statusCode}.',
        );
      }
      return const LobbyPublishResult.success();
    } catch (e) {
      return LobbyPublishResult.failure('Lobby questions publish failed: $e');
    }
  }

  Future<LobbyPollResult> pollRoom({
    required String roomCode,
    String relayBaseUrl = GameLobbyState.defaultRelayBaseUrl,
    String since = '15m',
  }) async {
    if (roomCode.trim().isEmpty) {
      return const LobbyPollResult.failure('Enter a lobby room code first.');
    }
    try {
      final uri = _topicUri(
        relayBaseUrl,
        roomCode,
        suffix: '/json?poll=1&since=$since',
      );
      final res = await _client.get(uri).timeout(const Duration(seconds: 10));
      if (res.statusCode == 429) {
        final retry = _parseRetryAfterSeconds(res);
        return LobbyPollResult.failure(
          'Lobby relay rate limit (HTTP 429). Retrying automatically in ${retry}s.',
          isRateLimited: true,
          retryAfterSeconds: retry,
        );
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return LobbyPollResult.failure(
          'Lobby poll returned HTTP ${res.statusCode}.',
        );
      }

      final body = utf8.decode(res.bodyBytes, allowMalformed: true);
      GroupGpsReading? latestSeeker;
      var latestSeekerTs = -1;
      GroupGpsReading? latestHider;
      var latestHiderTs = -1;
      String? latestSetupJson;
      var latestSetupTs = -1;
      List<TrackedQuestion>? latestQuestions;
      List<HiderCard>? latestCards;
      var latestQuestionsTs = -1;
      String? latestQuestionsClientId;
      String? latestQuestionsBatchId;
      int? latestServerEventTime;

      for (final rawLine in const LineSplitter().convert(body)) {
        final line = rawLine.trim();
        if (line.isEmpty) continue;
        try {
          final envelope = jsonDecode(line);
          if (envelope is! Map<String, dynamic>) continue;
          if (envelope['event'] != 'message') continue;
          final envTime = (envelope['time'] as num?)?.toInt();
          if (envTime != null &&
              (latestServerEventTime == null ||
                  envTime > latestServerEventTime)) {
            latestServerEventTime = envTime;
          }
          final msg = await _decodeMessagePayload(envelope);
          if (msg == null) continue;
          final kind = msg['kind'] as String?;
          final ts = (msg['ts'] as num?)?.toInt() ?? ((envTime ?? 0) * 1000);

          if (kind == 'group_gps') {
            final lat = (msg['lat'] as num?)?.toDouble();
            final lng = (msg['lng'] as num?)?.toDouble();
            final team = msg['team'] as String?;
            final sender = msg['sender'] as String? ?? '';
            if (lat == null || lng == null || team == null) continue;
            final reading = GroupGpsReading(
              location: GeoPoint(lat, lng),
              updatedAt: DateTime.fromMillisecondsSinceEpoch(ts),
              updatedBy: sender,
            );
            if (team == PlayerRole.seeker.name && ts >= latestSeekerTs) {
              latestSeekerTs = ts;
              latestSeeker = reading;
            } else if (team == PlayerRole.hider.name && ts >= latestHiderTs) {
              latestHiderTs = ts;
              latestHider = reading;
            }
          } else if (kind == 'game_setup' && ts >= latestSetupTs) {
            final data = msg['data'] as String?;
            if (data != null && data.isNotEmpty) {
              latestSetupTs = ts;
              latestSetupJson = data;
            }
          } else if (kind == 'questions_sync' && ts >= latestQuestionsTs) {
            final rawList = msg['questions'];
            if (rawList is List<dynamic>) {
              final parsed = <TrackedQuestion>[];
              for (final item in rawList) {
                if (item is Map<String, dynamic>) {
                  parsed.add(TrackedQuestion.fromJson(item));
                }
              }
              latestQuestionsTs = ts;
              latestQuestions = parsed;
              final rawCards = msg['cards'];
              if (rawCards is List<dynamic>) {
                latestCards = [
                  for (final c in rawCards)
                    if (c is Map<String, dynamic>) HiderCard.fromJson(c),
                ];
              } else {
                latestCards = null;
              }
              latestQuestionsClientId = msg['clientId'] as String?;
              latestQuestionsBatchId = msg['batchId'] as String?;
            }
          }
        } catch (_) {
          // Skip malformed lines
        }
      }

      return LobbyPollResult.success(
        seekerGps: latestSeeker,
        hiderGps: latestHider,
        sharedGameJson: latestSetupJson,
        sharedQuestions: latestQuestions,
        sharedCards: latestCards,
        sharedQuestionsUpdatedAtMs:
            latestQuestionsTs >= 0 ? latestQuestionsTs : null,
        sharedQuestionsClientId: latestQuestionsClientId,
        sharedQuestionsBatchId: latestQuestionsBatchId,
        latestServerEventTimeSeconds: latestServerEventTime,
      );
    } catch (e) {
      return LobbyPollResult.failure('Lobby sync failed: $e');
    }
  }

  /// Decodes the JSON payload either directly from `envelope['message']` or
  /// via `envelope['attachment']['url']` when ntfy.sh stores >4 KB payloads as attachments.
  Future<Map<String, dynamic>?> _decodeMessagePayload(
    Map<String, dynamic> envelope,
  ) async {
    final msgStr = envelope['message'] as String?;
    if (msgStr != null && msgStr.trim().startsWith('{')) {
      final decoded = jsonDecode(msgStr);
      if (decoded is Map<String, dynamic> && decoded['kind'] != null) {
        return decoded;
      }
    }
    final attachment = envelope['attachment'];
    if (attachment is Map<String, dynamic>) {
      final url = attachment['url'] as String?;
      if (url != null && url.isNotEmpty) {
        final cached = _attachmentCache[url];
        if (cached != null) return cached;
        final res =
            await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 12));
        if (res.statusCode >= 200 && res.statusCode < 300) {
          final body = utf8.decode(res.bodyBytes, allowMalformed: true);
          final decoded = jsonDecode(body);
          if (decoded is Map<String, dynamic> && decoded['kind'] != null) {
            _attachmentCache[url] = decoded;
            return decoded;
          }
        }
      }
    }
    return null;
  }
}
