import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import '../geometry/map_geometry_engine.dart';
import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../models/lobby_models.dart';
import '../models/question_models.dart';
import 'firebase_security_service.dart';
import 'game_transfer_service.dart';

class LobbyPublishResult {
  const LobbyPublishResult.success({this.setupTs})
      : errorMessage = null,
        isRateLimited = false,
        retryAfterSeconds = null;

  const LobbyPublishResult.failure(
    this.errorMessage, {
    this.isRateLimited = false,
    this.retryAfterSeconds,
  }) : setupTs = null;

  final String? errorMessage;
  final bool isRateLimited;
  final int? retryAfterSeconds;
  final int? setupTs;

  bool get isSuccess => errorMessage == null;
}

/// Event emitted by [LobbySyncService.openFirebaseRoomStream].
/// When [snapshot] is non-null it can be applied directly in memory without
/// issuing a follow-up REST `GET` request.
class FirebaseRoomStreamEvent {
  const FirebaseRoomStreamEvent.snapshot(this.snapshot);
  const FirebaseRoomStreamEvent.needsPoll() : snapshot = null;

  final LobbyPollResult? snapshot;
  bool get hasSnapshot => snapshot != null;
}

/// Authoritative lobby lifecycle event (Start Game, Zone Selected, Round Over).
class LobbyControlEvent {
  const LobbyControlEvent({
    required this.action,
    required this.phase,
    required this.roundNumber,
    required this.ts,
    this.eventId = '',
    this.senderId = '',
    this.players,
    this.hidingStation,
    this.hidingEndsAtEpochMs,
    this.roundStartedAtEpochMs,
    this.roundHistory,
    this.debugModeEnabled,
    this.newRoomCode,
    this.leftPlayerId,
    this.newHostId,
  });

  final String action;
  final GamePhase phase;
  final int roundNumber;
  final int ts;
  final String eventId;
  final String senderId;
  final List<LobbyPlayer>? players;
  final GeoPoint? hidingStation;
  final int? hidingEndsAtEpochMs;
  final int? roundStartedAtEpochMs;
  final List<RoundRecord>? roundHistory;
  final bool? debugModeEnabled;
  final String? newRoomCode;
  final String? leftPlayerId;
  final String? newHostId;

  String get effectiveEventId =>
      eventId.isNotEmpty ? eventId : '$action:$roundNumber:$ts:$senderId';

  Map<String, dynamic> toJson() => {
        'kind': 'game_control',
        'action': action,
        'phase': phase.name,
        'roundNumber': roundNumber,
        'ts': ts,
        if (eventId.isNotEmpty) 'eventId': eventId,
        if (senderId.isNotEmpty) 'senderId': senderId,
        if (players != null)
          'players': players!.map((p) => p.toJson()).toList(),
        if (hidingStation != null) 'hidingStation': hidingStation!.toJson(),
        if (hidingEndsAtEpochMs != null)
          'hidingEndsAtEpochMs': hidingEndsAtEpochMs,
        if (roundStartedAtEpochMs != null)
          'roundStartedAtEpochMs': roundStartedAtEpochMs,
        if (roundHistory != null)
          'roundHistory': roundHistory!.map((r) => r.toJson()).toList(),
        if (debugModeEnabled != null) 'debugModeEnabled': debugModeEnabled,
        if (newRoomCode != null && newRoomCode!.isNotEmpty)
          'newRoomCode': newRoomCode,
        if (leftPlayerId != null && leftPlayerId!.isNotEmpty)
          'leftPlayerId': leftPlayerId,
        if (newHostId != null && newHostId!.isNotEmpty)
          'newHostId': newHostId,
      };

  static LobbyControlEvent? fromJson(
    Map<String, dynamic> json, {
    required int fallbackTs,
  }) {
    final action = json['action'] as String?;
    final phaseName = json['phase'] as String?;
    if (action == null || phaseName == null) return null;
    final phase = GamePhase.values.firstWhere(
      (p) => p.name == phaseName,
      orElse: () => GamePhase.lobby,
    );
    final rawPlayers = json['players'];
    List<LobbyPlayer>? players;
    if (rawPlayers is List<dynamic>) {
      players = rawPlayers
          .whereType<Map<String, dynamic>>()
          .map(LobbyPlayer.fromJson)
          .where((p) => p.id.isNotEmpty)
          .toList();
    }
    final rawStation = json['hidingStation'];
    final hidingStation = rawStation is Map<String, dynamic>
        ? GeoPoint.fromJson(rawStation)
        : null;
    final roundNum = (json['roundNumber'] as num?)?.toInt() ?? 1;
    final hidingEndsAt = (json['hidingEndsAtEpochMs'] as num?)?.toInt();
    final roundStartedAt = (json['roundStartedAtEpochMs'] as num?)?.toInt();
    final rawHistory = json['roundHistory'];
    final roundHistory = rawHistory is List<dynamic>
        ? rawHistory
            .whereType<Map<String, dynamic>>()
            .map(RoundRecord.fromJson)
            .toList()
        : null;
    final debugMode = json['debugModeEnabled'] as bool?;
    return LobbyControlEvent(
      action: action,
      phase: phase,
      roundNumber: roundNum < 1 ? 1 : roundNum,
      ts: (json['ts'] as num?)?.toInt() ?? fallbackTs,
      eventId: json['eventId'] as String? ?? '',
      senderId: json['senderId'] as String? ?? '',
      players: players,
      hidingStation: hidingStation,
      hidingEndsAtEpochMs: hidingEndsAt,
      roundStartedAtEpochMs: roundStartedAt,
      roundHistory: roundHistory,
      debugModeEnabled: debugMode,
      newRoomCode: json['newRoomCode'] as String?,
      leftPlayerId: json['leftPlayerId'] as String?,
      newHostId: json['newHostId'] as String?,
    );
  }
}

class LobbyPollResult {
  const LobbyPollResult.success({
    this.seekerGps,
    this.hiderGps,
    this.sharedGameJson,
    this.sharedSetupTs,
    this.sharedQuestions,
    this.sharedCards,
    this.sharedQuestionsUpdatedAtMs,
    this.sharedQuestionsClientId,
    this.sharedQuestionsBatchId,
    this.sharedCardsUpdatedAtMs,
    this.sharedCardsClientId,
    this.sharedCardsBatchId,
    this.playerUpdates,
    this.controlEvent,
    this.controlEvents,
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
        sharedSetupTs = null,
        sharedQuestions = null,
        sharedCards = null,
        sharedQuestionsUpdatedAtMs = null,
        sharedQuestionsClientId = null,
        sharedQuestionsBatchId = null,
        sharedCardsUpdatedAtMs = null,
        sharedCardsClientId = null,
        sharedCardsBatchId = null,
        playerUpdates = null,
        controlEvent = null,
        controlEvents = null,
        latestServerEventTimeSeconds = null;

  final GroupGpsReading? seekerGps;
  final GroupGpsReading? hiderGps;
  final String? sharedGameJson;
  final int? sharedSetupTs;
  final List<TrackedQuestion>? sharedQuestions;
  final List<HiderCard>? sharedCards;
  final int? sharedQuestionsUpdatedAtMs;
  final String? sharedQuestionsClientId;
  final String? sharedQuestionsBatchId;
  final int? sharedCardsUpdatedAtMs;
  final String? sharedCardsClientId;
  final String? sharedCardsBatchId;
  final List<LobbyPlayer>? playerUpdates;
  final LobbyControlEvent? controlEvent;
  final List<LobbyControlEvent>? controlEvents;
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
    this.streamClientFactory,
    GameTransferService? transferService,
    this.firebaseSecurityService,
  })  : _client = client ?? http.Client(),
        _hasCustomClient = client != null,
        _transferService = transferService ?? GameTransferService();

  final http.Client _client;
  final bool _hasCustomClient;
  final http.Client Function()? streamClientFactory;
  final GameTransferService _transferService;
  final FirebaseSecurityService? firebaseSecurityService;
  final Map<String, Map<String, dynamic>> _attachmentCache = {};
  final Set<String> _claimedHostRoomKeys = <String>{};
  final Set<String> _joinedMemberRoomKeys = <String>{};
  int _lastSetupTs = 0;

  /// Maximum number of Firebase rooms kept at once; creating a newer room
  /// automatically deletes the oldest excess room(s) so heavy `/setup` geo data
  /// does not accumulate across abandoned lobbies.
  static const int maxFirebaseRooms = 5;

  /// Top-level Firebase RTDB folder storing lightweight `<topic>: <ts>` room
  /// timestamps so old rooms can be pruned without keeping metadata inside `/rooms`.
  static const String firebaseRoomMetadataNode = 'room-metadata';

  /// Whether opening a dedicated live SSE socket is supported (disabled when
  /// tests inject a custom mock `http.Client` without a `streamClientFactory`).
  bool get supportsRealtimeStream =>
      !_hasCustomClient || streamClientFactory != null;

  /// Length of generated room codes. Codes are the only thing protecting a
  /// room on the shared database, so they must be unguessable (~50 bits).
  static const int roomCodeLength = 10;

  /// Characters used in generated room codes (no 0/O/1/I to avoid mix-ups).
  static const String roomCodeAlphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

  static String generateRoomCode() {
    final rng = math.Random.secure();
    return String.fromCharCodes(
      List.generate(
        roomCodeLength,
        (_) => roomCodeAlphabet.codeUnitAt(rng.nextInt(roomCodeAlphabet.length)),
      ),
    );
  }

  /// Normalizes a user-entered or legacy room code, stripping any old `JET-` prefix.
  static String normalizeRoomCode(String raw) {
    var clean = raw.trim().toUpperCase();
    if (clean.startsWith('JET-')) {
      clean = clean.substring(4).trim();
    }
    return clean;
  }

  static String topicForRoom(String roomCode) {
    final clean = normalizeRoomCode(roomCode)
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    return 'jetlag-hs-${clean.isEmpty ? 'default' : clean}';
  }

  /// Returns `true` when [relayBaseUrl] points to a Firebase Realtime Database
  /// (`*.firebasedatabase.app` or `*.firebaseio.com`).
  static bool isFirebaseUrl(String relayBaseUrl) {
    final trimmed = relayBaseUrl.trim();
    if (trimmed.isEmpty) return false;
    final uri = Uri.tryParse(trimmed);
    final host = (uri?.host ?? trimmed).toLowerCase();
    return host.endsWith('.firebasedatabase.app') ||
        host.endsWith('.firebaseio.com');
  }

  static String _safeFirebaseKey(String raw) {
    final clean = raw.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return clean.isEmpty ? 'item' : clean;
  }

  Uri _firebasePathUri(
    String relayBaseUrl,
    String path,
  ) {
    var base = relayBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (base.endsWith('.json')) {
      base = base.substring(0, base.length - 5).replaceAll(RegExp(r'/+$'), '');
    }
    final cleanPath = path.replaceAll(RegExp(r'^/+|/+$'), '');
    return Uri.parse('$base/$cleanPath.json');
  }

  Uri _firebaseTopicUri(
    String relayBaseUrl,
    String topic, {
    String subpath = '',
  }) {
    final cleanSub = subpath.replaceAll(RegExp(r'^/+|/+$'), '');
    return _firebasePathUri(
      relayBaseUrl,
      cleanSub.isEmpty ? 'rooms/$topic' : 'rooms/$topic/$cleanSub',
    );
  }

  Future<Uri> _authenticatedFirebasePathUri(
    String relayBaseUrl,
    String path,
  ) async {
    final baseUri = _firebasePathUri(relayBaseUrl, path);
    final token = await firebaseSecurityService?.getAuthIdToken();
    if (token == null || token.isEmpty) return baseUri;
    return baseUri.replace(
      queryParameters: {
        ...baseUri.queryParameters,
        'auth': token,
      },
    );
  }

  Future<Uri> _authenticatedFirebaseMetadataUri(
    String relayBaseUrl, {
    String subpath = '',
  }) {
    final cleanSub = subpath.replaceAll(RegExp(r'^/+|/+$'), '');
    return _authenticatedFirebasePathUri(
      relayBaseUrl,
      cleanSub.isEmpty
          ? firebaseRoomMetadataNode
          : '$firebaseRoomMetadataNode/$cleanSub',
    );
  }

  String _roomCacheKey(String relayBaseUrl, String roomCode, String uid) {
    final base = relayBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    return '$base|${topicForRoom(roomCode)}|$uid';
  }

  void _invalidateRoomMembershipCache(String relayBaseUrl, String roomCode) {
    final prefix =
        '${relayBaseUrl.trim().replaceAll(RegExp(r'/+$'), '')}|${topicForRoom(roomCode)}|';
    _claimedHostRoomKeys.removeWhere((k) => k.startsWith(prefix));
    _joinedMemberRoomKeys.removeWhere((k) => k.startsWith(prefix));
  }

  Future<Uri> _authenticatedFirebaseTopicUri(
    String relayBaseUrl,
    String topic, {
    String subpath = '',
  }) async {
    final baseUri = _firebaseTopicUri(relayBaseUrl, topic, subpath: subpath);
    final token = await firebaseSecurityService?.getAuthIdToken();
    if (token == null || token.isEmpty) return baseUri;
    return baseUri.replace(
      queryParameters: {
        ...baseUri.queryParameters,
        'auth': token,
      },
    );
  }

  Future<Uri> _authenticatedFirebaseUri(
    String relayBaseUrl,
    String roomCode, {
    String subpath = '',
  }) =>
      _authenticatedFirebaseTopicUri(
        relayBaseUrl,
        topicForRoom(roomCode),
        subpath: subpath,
      );

  Future<Map<String, String>> _firebaseHeaders([
    Map<String, String> base = const <String, String>{},
  ]) async {
    final headers = Map<String, String>.from(base);
    final appCheckToken = await firebaseSecurityService?.getAppCheckToken();
    if (appCheckToken != null && appCheckToken.isNotEmpty) {
      headers['X-Firebase-AppCheck'] = appCheckToken;
    }
    return headers;
  }

  Future<String?> _resolvedFirebaseUid() async {
    final security = firebaseSecurityService;
    if (security == null) return null;
    await security.initialize();
    final uid = security.currentUid;
    if (uid != null && uid.isNotEmpty) return uid;
    await security.getAuthIdToken();
    return security.currentUid;
  }

  /// Claims [hostUid] and [members/<uid>] for the current authenticated user
  /// when hosting or taking over host role on Firebase RTDB.
  Future<LobbyPublishResult> claimFirebaseRoomAsHost({
    required String roomCode,
    String relayBaseUrl = GameLobbyState.defaultRelayBaseUrl,
  }) async {
    if (roomCode.trim().isEmpty || !isFirebaseUrl(relayBaseUrl)) {
      return const LobbyPublishResult.success();
    }
    final uid = await _resolvedFirebaseUid();
    if (uid == null || uid.isEmpty) {
      return const LobbyPublishResult.success();
    }
    final cacheKey = _roomCacheKey(relayBaseUrl, roomCode, uid);
    if (_claimedHostRoomKeys.contains(cacheKey) &&
        _joinedMemberRoomKeys.contains(cacheKey)) {
      return const LobbyPublishResult.success();
    }
    try {
      final hostHeaders = await _firebaseHeaders(const {
        'Content-Type': 'application/json; charset=UTF-8',
      });
      final hostUri = await _authenticatedFirebaseUri(
        relayBaseUrl,
        roomCode,
        subpath: 'hostUid',
      );
      final hostRes = await _client
          .put(hostUri, headers: hostHeaders, body: jsonEncode(uid))
          .timeout(const Duration(seconds: 8));
      if (hostRes.statusCode == 429) {
        final retry = _parseRetryAfterSeconds(hostRes);
        return LobbyPublishResult.failure(
          'Firebase rate-limited (HTTP 429). Retrying in ${retry}s.',
          isRateLimited: true,
          retryAfterSeconds: retry,
        );
      }
      if (hostRes.statusCode == 401 || hostRes.statusCode == 403) {
        _invalidateRoomMembershipCache(relayBaseUrl, roomCode);
        return const LobbyPublishResult.failure(
          'Firebase Database denied access (HTTP 401/403). Check your Realtime Database rules.',
        );
      }
      if (hostRes.statusCode < 200 || hostRes.statusCode >= 300) {
        return LobbyPublishResult.failure(
          'Firebase host claim returned HTTP ${hostRes.statusCode}.',
        );
      }
      _claimedHostRoomKeys.add(cacheKey);
      if (!_joinedMemberRoomKeys.contains(cacheKey)) {
        final memberRes = await _putMemberEntry(
          relayBaseUrl: relayBaseUrl,
          roomCode: roomCode,
          uid: uid,
          headers: hostHeaders,
        );
        if (!memberRes.isSuccess) return memberRes;
        _joinedMemberRoomKeys.add(cacheKey);
      }
      return const LobbyPublishResult.success();
    } catch (e) {
      return LobbyPublishResult.failure('Firebase host claim failed: $e');
    }
  }

  /// Registers the current authenticated user in `/rooms/<topic>/members/<uid>`
  /// before polling or opening the SSE stream.
  Future<LobbyPublishResult> ensureFirebaseRoomMembership({
    required String roomCode,
    String relayBaseUrl = GameLobbyState.defaultRelayBaseUrl,
  }) async {
    if (roomCode.trim().isEmpty || !isFirebaseUrl(relayBaseUrl)) {
      return const LobbyPublishResult.success();
    }
    final uid = await _resolvedFirebaseUid();
    if (uid == null || uid.isEmpty) {
      return const LobbyPublishResult.success();
    }
    final cacheKey = _roomCacheKey(relayBaseUrl, roomCode, uid);
    if (_joinedMemberRoomKeys.contains(cacheKey) ||
        _claimedHostRoomKeys.contains(cacheKey)) {
      return const LobbyPublishResult.success();
    }
    try {
      final headers = await _firebaseHeaders(const {
        'Content-Type': 'application/json; charset=UTF-8',
      });
      final res = await _putMemberEntry(
        relayBaseUrl: relayBaseUrl,
        roomCode: roomCode,
        uid: uid,
        headers: headers,
      );
      if (res.isSuccess) {
        _joinedMemberRoomKeys.add(cacheKey);
      }
      return res;
    } catch (e) {
      return LobbyPublishResult.failure('Firebase room join failed: $e');
    }
  }

  Future<LobbyPublishResult> _putMemberEntry({
    required String relayBaseUrl,
    required String roomCode,
    required String uid,
    required Map<String, String> headers,
  }) async {
    final memberUri = await _authenticatedFirebaseUri(
      relayBaseUrl,
      roomCode,
      subpath: 'members/${_safeFirebaseKey(uid)}',
    );
    final res = await _client
        .put(memberUri, headers: headers, body: 'true')
        .timeout(const Duration(seconds: 8));
    if (res.statusCode == 429) {
      final retry = _parseRetryAfterSeconds(res);
      return LobbyPublishResult.failure(
        'Firebase rate-limited (HTTP 429). Retrying in ${retry}s.',
        isRateLimited: true,
        retryAfterSeconds: retry,
      );
    }
    if (res.statusCode == 401 || res.statusCode == 403) {
      _invalidateRoomMembershipCache(relayBaseUrl, roomCode);
      return const LobbyPublishResult.failure(
        'Firebase Database denied access (HTTP 401/403). Check your Realtime Database rules.',
      );
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      return LobbyPublishResult.failure(
        'Firebase membership check returned HTTP ${res.statusCode}.',
      );
    }
    return const LobbyPublishResult.success();
  }

  /// Deletes the current authenticated user's `/members/<uid>` entry on leave.
  Future<LobbyPublishResult> removeRoomMembership({
    required String roomCode,
    String relayBaseUrl = GameLobbyState.defaultRelayBaseUrl,
  }) async {
    if (roomCode.trim().isEmpty || !isFirebaseUrl(relayBaseUrl)) {
      return const LobbyPublishResult.success();
    }
    _invalidateRoomMembershipCache(relayBaseUrl, roomCode);
    final uid = await _resolvedFirebaseUid();
    if (uid == null || uid.isEmpty) {
      return const LobbyPublishResult.success();
    }
    try {
      final headers = await _firebaseHeaders();
      final uri = await _authenticatedFirebaseUri(
        relayBaseUrl,
        roomCode,
        subpath: 'members/${_safeFirebaseKey(uid)}',
      );
      final res = await _client
          .delete(uri, headers: headers)
          .timeout(const Duration(seconds: 6));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        return const LobbyPublishResult.success();
      }
      return LobbyPublishResult.failure(
        'Member delete returned HTTP ${res.statusCode}.',
      );
    } catch (e) {
      return LobbyPublishResult.failure('Member delete failed: $e');
    }
  }

  static const List<String> _firebaseLiveSubpaths = <String>[
    'gps',
    'players',
    'questions',
    'cards',
    'controls',
  ];

  static bool _samePointList(List<GeoPoint> a, List<GeoPoint> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _sameStringList(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _samePolyList(List<List<GeoPoint>> a, List<List<GeoPoint>> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_samePointList(a[i], b[i])) return false;
    }
    return true;
  }

  static List<GeoPoint>? _findUniqueBoundaryPoints(
    JetLagGame game, {
    required bool isCity,
    required String name,
    required GeoPoint seekerPosition,
  }) {
    final target = name.trim().toLowerCase();
    if (target.isEmpty) return null;
    final candidates = <List<GeoPoint>>[];
    if (isCity) {
      for (final c in game.cities) {
        if (c.name.trim().toLowerCase() == target && c.points.length >= 3) {
          candidates.add(c.points);
        }
      }
      if (candidates.isEmpty) {
        for (final r in game.effectiveCityRegions) {
          if (r.name.trim().toLowerCase() == target && r.points.length >= 3) {
            candidates.add(r.points);
          }
        }
      }
    } else {
      for (final d in game.districts) {
        if (d.name.trim().toLowerCase() == target && d.points.length >= 3) {
          candidates.add(d.points);
        }
      }
    }
    if (candidates.isEmpty) return null;
    if (candidates.length == 1) return candidates.first;
    final containing = candidates
        .where((ring) => MapGeometryEngine.isPointInRing(seekerPosition, ring))
        .toList();
    return containing.length == 1 ? containing.first : null;
  }

  /// Strips static region/landmark geometry from [questions] when the exact
  /// same geometry already exists in [game] (synced once via `/setup`), saving
  /// hundreds of KB per Measuring/Matching question on Firebase sync.
  static List<TrackedQuestion> compactQuestionsForSync(
    List<TrackedQuestion> questions,
    JetLagGame game,
  ) =>
      [for (final q in questions) compactQuestionForSync(q, game)];

  static TrackedQuestion compactQuestionForSync(
    TrackedQuestion q,
    JetLagGame game,
  ) {
    if (q is MeasuringQuestion) {
      var borderPolys = q.borderPolygons;
      var waterLines = q.waterPolylines;
      var landmarks = q.landmarks;
      var changed = false;

      if (q.category == MeasuringCategory.border &&
          borderPolys.isNotEmpty &&
          _samePolyList(borderPolys, game.effectiveRegionPolygons)) {
        borderPolys = const [];
        changed = true;
      } else if (q.category == MeasuringCategory.coastlineOrWater &&
          waterLines.isNotEmpty) {
        final gameWater = [
          for (final wf in game.waterFeatures) ...wf.polylines,
        ];
        if (gameWater.isNotEmpty && _samePolyList(waterLines, gameWater)) {
          waterLines = const [];
          changed = true;
        }
      } else if (landmarks.isNotEmpty &&
          q.category != MeasuringCategory.custom &&
          q.category != MeasuringCategory.seaLevel &&
          q.category != MeasuringCategory.border &&
          q.category != MeasuringCategory.coastlineOrWater) {
        final gamePts = q.category == MeasuringCategory.railStation
            ? [for (final s in game.activeStations) s.location]
            : [for (final l in game.landmarksForCategory(q.category)) l.location];
        if (gamePts.isNotEmpty && _samePointList(landmarks, gamePts)) {
          landmarks = const [];
          changed = true;
        }
      }
      if (!changed) return q;
      return MeasuringQuestion(
        id: q.id,
        createdAt: q.createdAt,
        isActive: q.isActive,
        seekerPosition: q.seekerPosition,
        landmarks: landmarks,
        borderPolygons: borderPolys,
        waterPolylines: waterLines,
        seekerElevationMeters: q.seekerElevationMeters,
        elevationGrid: q.elevationGrid,
        seaLevelPolygons: q.seaLevelPolygons,
        category: q.category,
        isCloser: q.isCloser,
        customLabel: q.customLabel,
        notes: q.notes,
        answerAvailableAtEpochMs: q.answerAvailableAtEpochMs,
        isAwaitingHiderGps: q.isAwaitingHiderGps,
        isVetoed: q.isVetoed,
        isRandomizedReplaced: q.isRandomizedReplaced,
        isRandomizedReplacement: q.isRandomizedReplacement,
      );
    }

    if (q is MatchingQuestion) {
      var districtPoly = q.districtPolygon;
      var landmarks = q.landmarks;
      var landmarkNames = q.landmarkNames;
      var changed = false;

      if (q.isAdministrativeBoundaryMatch && districtPoly.isNotEmpty) {
        final localPts = _findUniqueBoundaryPoints(
          game,
          isCity: q.isCityBoundaryMatch,
          name: q.districtName,
          seekerPosition: q.seekerPosition,
        );
        if (localPts != null && _samePointList(districtPoly, localPts)) {
          districtPoly = const [];
          changed = true;
        }
      } else if (!q.isAdministrativeBoundaryMatch &&
          landmarks.isNotEmpty &&
          q.category != MeasuringCategory.custom) {
        final useStations =
            q.isStationNameLength || q.category == MeasuringCategory.railStation;
        final gamePts = useStations
            ? [for (final s in game.activeStations) s.location]
            : [for (final l in game.landmarksForCategory(q.category)) l.location];
        final gameNames = useStations
            ? [for (final s in game.activeStations) s.name]
            : [for (final l in game.landmarksForCategory(q.category)) l.name];
        final namesMatch = landmarkNames.isEmpty ||
            _sameStringList(landmarkNames, gameNames);
        if (gamePts.isNotEmpty &&
            _samePointList(landmarks, gamePts) &&
            namesMatch) {
          landmarks = const [];
          landmarkNames = const [];
          changed = true;
        }
      }
      if (!changed) return q;
      return MatchingQuestion(
        id: q.id,
        createdAt: q.createdAt,
        isActive: q.isActive,
        seekerPosition: q.seekerPosition,
        landmarks: landmarks,
        category: q.category,
        isSame: q.isSame,
        customLabel: q.customLabel,
        districtName: q.districtName,
        districtPolygon: districtPoly,
        landmarkNames: landmarkNames,
        isStationNameLength: q.isStationNameLength,
        isCityMatch: q.isCityMatch,
        notes: q.notes,
        answerAvailableAtEpochMs: q.answerAvailableAtEpochMs,
        isAwaitingHiderGps: q.isAwaitingHiderGps,
        questionKey: q.questionKey,
        isVetoed: q.isVetoed,
        isRandomizedReplaced: q.isRandomizedReplaced,
        isRandomizedReplacement: q.isRandomizedReplacement,
      );
    }
    return q;
  }

  /// Restores stripped static region/landmark geometry on received [questions]
  /// using the receiver's local [game] setup data.
  static List<TrackedQuestion> hydrateQuestionsFromGame(
    List<TrackedQuestion> questions,
    JetLagGame game,
  ) =>
      [for (final q in questions) hydrateQuestionFromGame(q, game)];

  static TrackedQuestion hydrateQuestionFromGame(
    TrackedQuestion q,
    JetLagGame game,
  ) {
    if (q is MeasuringQuestion) {
      var borderPolys = q.borderPolygons;
      var waterLines = q.waterPolylines;
      var landmarks = q.landmarks;
      var changed = false;

      if (q.category == MeasuringCategory.border &&
          borderPolys.isEmpty &&
          game.effectiveRegionPolygons.isNotEmpty) {
        borderPolys = game.effectiveRegionPolygons;
        changed = true;
      } else if (q.category == MeasuringCategory.coastlineOrWater &&
          waterLines.isEmpty &&
          game.waterFeatures.isNotEmpty) {
        waterLines = [for (final wf in game.waterFeatures) ...wf.polylines];
        if (waterLines.isNotEmpty) changed = true;
      } else if (landmarks.isEmpty &&
          q.category != MeasuringCategory.custom &&
          q.category != MeasuringCategory.seaLevel &&
          q.category != MeasuringCategory.border &&
          q.category != MeasuringCategory.coastlineOrWater) {
        final gamePts = q.category == MeasuringCategory.railStation
            ? [for (final s in game.activeStations) s.location]
            : [for (final l in game.landmarksForCategory(q.category)) l.location];
        if (gamePts.isNotEmpty) {
          landmarks = gamePts;
          changed = true;
        }
      }
      if (!changed) return q;
      return MeasuringQuestion(
        id: q.id,
        createdAt: q.createdAt,
        isActive: q.isActive,
        seekerPosition: q.seekerPosition,
        landmarks: landmarks,
        borderPolygons: borderPolys,
        waterPolylines: waterLines,
        seekerElevationMeters: q.seekerElevationMeters,
        elevationGrid: q.elevationGrid,
        seaLevelPolygons: q.seaLevelPolygons,
        category: q.category,
        isCloser: q.isCloser,
        customLabel: q.customLabel,
        notes: q.notes,
        answerAvailableAtEpochMs: q.answerAvailableAtEpochMs,
        isAwaitingHiderGps: q.isAwaitingHiderGps,
        isVetoed: q.isVetoed,
        isRandomizedReplaced: q.isRandomizedReplaced,
        isRandomizedReplacement: q.isRandomizedReplacement,
      );
    }

    if (q is MatchingQuestion) {
      var districtPoly = q.districtPolygon;
      var landmarks = q.landmarks;
      var landmarkNames = q.landmarkNames;
      var changed = false;

      if (q.isAdministrativeBoundaryMatch && districtPoly.isEmpty) {
        final localPts = _findUniqueBoundaryPoints(
          game,
          isCity: q.isCityBoundaryMatch,
          name: q.districtName,
          seekerPosition: q.seekerPosition,
        );
        if (localPts != null) {
          districtPoly = localPts;
          changed = true;
        }
      } else if (!q.isAdministrativeBoundaryMatch &&
          landmarks.isEmpty &&
          q.category != MeasuringCategory.custom) {
        final useStations =
            q.isStationNameLength || q.category == MeasuringCategory.railStation;
        final gamePts = useStations
            ? [for (final s in game.activeStations) s.location]
            : [for (final l in game.landmarksForCategory(q.category)) l.location];
        final gameNames = useStations
            ? [for (final s in game.activeStations) s.name]
            : [for (final l in game.landmarksForCategory(q.category)) l.name];
        if (gamePts.isNotEmpty) {
          landmarks = gamePts;
          landmarkNames = gameNames;
          changed = true;
        }
      }
      if (!changed) return q;
      return MatchingQuestion(
        id: q.id,
        createdAt: q.createdAt,
        isActive: q.isActive,
        seekerPosition: q.seekerPosition,
        landmarks: landmarks,
        category: q.category,
        isSame: q.isSame,
        customLabel: q.customLabel,
        districtName: q.districtName,
        districtPolygon: districtPoly,
        landmarkNames: landmarkNames,
        isStationNameLength: q.isStationNameLength,
        isCityMatch: q.isCityMatch,
        notes: q.notes,
        answerAvailableAtEpochMs: q.answerAvailableAtEpochMs,
        isAwaitingHiderGps: q.isAwaitingHiderGps,
        questionKey: q.questionKey,
        isVetoed: q.isVetoed,
        isRandomizedReplaced: q.isRandomizedReplaced,
        isRandomizedReplacement: q.isRandomizedReplacement,
      );
    }
    return q;
  }

  /// Applies a Firebase RTDB REST SSE `put` or `patch` mutation onto [root]
  /// under [subpath]. Returns `false` if the mutation cannot be merged safely
  /// in memory (triggering a lightweight live-subpath poll fallback).
  static bool _applyFirebasePathMutation(
    Map<String, dynamic> root,
    String subpath,
    String eventType,
    String eventPath,
    dynamic payload,
  ) {
    final segs = <String>[
      subpath,
      ...eventPath.split('/').where((s) => s.isNotEmpty),
    ];
    if (segs.isEmpty) return false;

    if (eventType == 'patch') {
      if (payload is! Map<String, dynamic>) return false;
      dynamic cur = root;
      for (final seg in segs) {
        if (cur is Map<String, dynamic>) {
          final next = cur[seg];
          if (next is Map<String, dynamic>) {
            cur = next;
          } else {
            final fresh = <String, dynamic>{};
            cur[seg] = fresh;
            cur = fresh;
          }
        } else {
          return false;
        }
      }
      if (cur is! Map<String, dynamic>) return false;
      payload.forEach((k, v) {
        if (v == null) {
          cur.remove(k);
        } else {
          cur[k] = v;
        }
      });
      return true;
    }

    // eventType == 'put'
    dynamic cur = root;
    for (var i = 0; i < segs.length - 1; i++) {
      final seg = segs[i];
      if (cur is Map<String, dynamic>) {
        final next = cur[seg];
        if (next is Map<String, dynamic> || next is List<dynamic>) {
          cur = next;
        } else {
          final fresh = <String, dynamic>{};
          cur[seg] = fresh;
          cur = fresh;
        }
      } else if (cur is List<dynamic>) {
        final idx = int.tryParse(seg);
        if (idx == null || idx < 0 || idx >= cur.length) return false;
        cur = cur[idx];
      } else {
        return false;
      }
    }

    final last = segs.last;
    if (cur is Map<String, dynamic>) {
      if (payload == null) {
        cur.remove(last);
      } else {
        cur[last] = payload;
      }
      return true;
    }
    if (cur is List<dynamic>) {
      final idx = int.tryParse(last);
      if (idx == null || idx < 0 || idx >= cur.length) return false;
      cur[idx] = payload;
      return true;
    }
    return false;
  }

  /// Opens Firebase Realtime Database Server-Sent Events (SSE) streams on ONLY
  /// the lightweight live subpaths (`gps`, `players`, `questions`, `cards`,
  /// `controls`)—never streaming the large `/setup` payload—and applies `put`
  /// and `patch` deltas in memory so updates require zero follow-up `GET`s.
  Stream<FirebaseRoomStreamEvent> openFirebaseRoomStream({
    required String roomCode,
    required String relayBaseUrl,
  }) {
    final controller = StreamController<FirebaseRoomStreamEvent>();
    http.Client? streamClient;
    final lineSubs = <StreamSubscription<String>>[];
    Timer? idleWatchdog;
    Timer? emitDebounce;
    var closed = false;
    final liveRoot = <String, dynamic>{};
    final initialReceived = <String>{};

    void closeAll() {
      if (closed) return;
      closed = true;
      idleWatchdog?.cancel();
      idleWatchdog = null;
      emitDebounce?.cancel();
      emitDebounce = null;
      for (final sub in lineSubs) {
        sub.cancel();
      }
      lineSubs.clear();
      streamClient?.close();
      if (!controller.isClosed) {
        controller.close();
      }
    }

    void resetWatchdog() {
      idleWatchdog?.cancel();
      idleWatchdog = Timer(const Duration(seconds: 50), closeAll);
    }

    void scheduleSnapshotEmit() {
      if (closed || initialReceived.length < _firebaseLiveSubpaths.length) {
        return;
      }
      emitDebounce?.cancel();
      emitDebounce = Timer(const Duration(milliseconds: 100), () {
        if (closed || controller.isClosed) return;
        controller.add(
          FirebaseRoomStreamEvent.snapshot(_parseFirebaseRoomMap(liveRoot)),
        );
      });
    }

    Future<void>(() async {
      try {
        if (!isFirebaseUrl(relayBaseUrl)) {
          closeAll();
          return;
        }
        final memberRes = await ensureFirebaseRoomMembership(
          roomCode: roomCode,
          relayBaseUrl: relayBaseUrl,
        );
        if (closed || !memberRes.isSuccess) {
          closeAll();
          return;
        }
        streamClient = streamClientFactory?.call() ?? http.Client();
        final headers = await _firebaseHeaders(const {
          'Accept': 'text/event-stream',
          'Cache-Control': 'no-cache',
        });

        final responses = await Future.wait(
          _firebaseLiveSubpaths.map((subpath) async {
            final uri = await _authenticatedFirebaseUri(
              relayBaseUrl,
              roomCode,
              subpath: subpath,
            );
            final req = http.Request('GET', uri)..headers.addAll(headers);
            final res = await streamClient!
                .send(req)
                .timeout(const Duration(seconds: 15));
            return (subpath: subpath, response: res);
          }),
        );
        if (closed) return;
        for (final entry in responses) {
          if (entry.response.statusCode < 200 ||
              entry.response.statusCode >= 300) {
            closeAll();
            return;
          }
        }
        resetWatchdog();

        for (final entry in responses) {
          final subpath = entry.subpath;
          var currentEvent = '';
          final sub = entry.response.stream
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .listen(
            (line) {
              if (closed) return;
              resetWatchdog();
              if (line.startsWith('event:')) {
                currentEvent = line.substring(6).trim();
              } else if (line.startsWith('data:')) {
                if (currentEvent == 'put' || currentEvent == 'patch') {
                  final rawData = line.substring(5).trim();
                  try {
                    final decoded = jsonDecode(rawData);
                    if (decoded is Map<String, dynamic> &&
                        decoded.containsKey('data')) {
                      final eventPath = decoded['path'] as String? ?? '/';
                      final merged = _applyFirebasePathMutation(
                        liveRoot,
                        subpath,
                        currentEvent,
                        eventPath,
                        decoded['data'],
                      );
                      if (merged) {
                        initialReceived.add(subpath);
                        scheduleSnapshotEmit();
                        return;
                      }
                    }
                  } catch (_) {
                    // Fall through to lightweight poll fallback
                  }
                  if (!controller.isClosed) {
                    controller.add(const FirebaseRoomStreamEvent.needsPoll());
                  }
                } else if (currentEvent == 'cancel' ||
                    currentEvent == 'auth_revoked') {
                  closeAll();
                }
              }
            },
            onError: (_) => closeAll(),
            onDone: closeAll,
            cancelOnError: true,
          );
          lineSubs.add(sub);
        }
      } catch (_) {
        closeAll();
      }
    });

    controller.onCancel = closeAll;
    return controller.stream;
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

  String? _validateRelayArgs(String roomCode, String relayBaseUrl) {
    if (roomCode.trim().isEmpty) {
      return 'Enter a lobby room code first.';
    }
    if (relayBaseUrl.trim().isEmpty) {
      return 'Set your Firebase Realtime Database URL in Settings first.';
    }
    return null;
  }

  Future<LobbyPublishResult> publishGroupLocation({
    required String roomCode,
    required PlayerRole team,
    required GeoPoint location,
    String playerName = 'Player',
    String senderId = '',
    String relayBaseUrl = GameLobbyState.defaultRelayBaseUrl,
  }) async {
    final argErr = _validateRelayArgs(roomCode, relayBaseUrl);
    if (argErr != null) {
      return LobbyPublishResult.failure(argErr);
    }
    try {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final bodyMap = {
        'kind': 'group_gps',
        'team': team.name,
        'lat': location.latitude,
        'lng': location.longitude,
        'sender': playerName.trim().isEmpty ? team.label : playerName.trim(),
        if (senderId.isNotEmpty) 'senderId': senderId,
        'ts': nowMs,
      };
      final payload = jsonEncode(bodyMap);

      final isFirebase = isFirebaseUrl(relayBaseUrl);
      final res = isFirebase
          ? await _client
              .put(
                await _authenticatedFirebaseUri(
                  relayBaseUrl,
                  roomCode,
                  subpath: 'gps/${team.name}',
                ),
                headers: await _firebaseHeaders(const {
                  'Content-Type': 'application/json; charset=UTF-8',
                }),
                body: payload,
              )
              .timeout(const Duration(seconds: 10))
          : await _client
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
    final argErr = _validateRelayArgs(roomCode, relayBaseUrl);
    if (argErr != null) {
      return LobbyPublishResult.failure(argErr);
    }
    try {
      final setupJson = _transferService.encodeGame(
        game,
        options: const GameExportOptions.setupTemplate(
          includeRoomCode: true,
          prettyPrint: false,
        ),
      );
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final setupTs = nowMs > _lastSetupTs ? nowMs : _lastSetupTs + 1;
      _lastSetupTs = setupTs;
      final payload = jsonEncode({
        'kind': 'game_setup',
        'ts': setupTs,
        'data': setupJson,
      });

      final isFirebase = isFirebaseUrl(relayBaseUrl);
      if (isFirebase) {
        final claimRes = await claimFirebaseRoomAsHost(
          roomCode: roomCode,
          relayBaseUrl: relayBaseUrl,
        );
        if (!claimRes.isSuccess) return claimRes;
      }

      final res = isFirebase
          ? await _client
              .put(
                await _authenticatedFirebaseUri(
                  relayBaseUrl,
                  roomCode,
                  subpath: 'setup',
                ),
                headers: await _firebaseHeaders(const {
                  'Content-Type': 'application/json; charset=UTF-8',
                }),
                body: payload,
              )
              .timeout(const Duration(seconds: 15))
          : await _client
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
      if (isFirebase) {
        await _registerAndPruneFirebaseRooms(
          relayBaseUrl: relayBaseUrl,
          roomCode: roomCode,
          setupTs: setupTs,
        );
      }
      return LobbyPublishResult.success(setupTs: setupTs);
    } catch (e) {
      return LobbyPublishResult.failure('Lobby setup publish failed: $e');
    }
  }

  /// Registers [roomCode] in `/room-metadata/<topic>` and deletes the oldest
  /// rooms whenever more than [maxFirebaseRooms] exist on the database.
  /// Best-effort: never fails room creation if pruning encounters an error.
  Future<void> _registerAndPruneFirebaseRooms({
    required String relayBaseUrl,
    required String roomCode,
    required int setupTs,
  }) async {
    final topic = topicForRoom(roomCode);
    if (!topic.startsWith('jetlag-hs-')) {
      return;
    }
    try {
      final putHeaders = await _firebaseHeaders(const {
        'Content-Type': 'application/json; charset=UTF-8',
      });
      final entryUri = await _authenticatedFirebaseMetadataUri(
        relayBaseUrl,
        subpath: topic,
      );
      final putRes = await _client
          .put(entryUri, headers: putHeaders, body: jsonEncode(setupTs))
          .timeout(const Duration(seconds: 8));
      if (putRes.statusCode < 200 || putRes.statusCode >= 300) {
        return;
      }

      final readHeaders = await _firebaseHeaders();
      final indexUri = await _authenticatedFirebaseMetadataUri(relayBaseUrl);
      final getRes = await _client
          .get(indexUri, headers: readHeaders)
          .timeout(const Duration(seconds: 8));
      if (getRes.statusCode < 200 || getRes.statusCode >= 300) {
        return;
      }
      final body = getRes.body.trim();
      if (body.isEmpty || body == 'null') return;
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) return;

      final others = <({String topic, int ts})>[];
      decoded.forEach((key, value) {
        if (key == topic || !key.startsWith('jetlag-hs-')) {
          return;
        }
        final ts = value is num ? value.toInt() : 0;
        others.add((topic: key, ts: ts));
      });
      final maxOthers = maxFirebaseRooms - 1;
      if (others.length <= maxOthers) return;

      others.sort((a, b) => b.ts.compareTo(a.ts));
      final toEvict = others.sublist(maxOthers);
      for (final old in toEvict) {
        final roomUri = await _authenticatedFirebaseTopicUri(
          relayBaseUrl,
          old.topic,
        );
        final delRes = await _client
            .delete(roomUri, headers: readHeaders)
            .timeout(const Duration(seconds: 8));
        if ((delRes.statusCode >= 200 && delRes.statusCode < 300) ||
            delRes.statusCode == 404) {
          final idxEntryUri = await _authenticatedFirebaseMetadataUri(
            relayBaseUrl,
            subpath: old.topic,
          );
          await _client
              .delete(idxEntryUri, headers: readHeaders)
              .timeout(const Duration(seconds: 8));
        }
      }
    } catch (_) {
      // Best-effort housekeeping; never fail host setup publish.
    }
  }

  Future<LobbyPublishResult> publishQuestions({
    required String roomCode,
    required List<TrackedQuestion> questions,
    List<HiderCard> cards = const [],
    String clientId = '',
    String batchId = '',
    int? roundNumber,
    String relayBaseUrl = GameLobbyState.defaultRelayBaseUrl,
  }) async {
    final argErr = _validateRelayArgs(roomCode, relayBaseUrl);
    if (argErr != null) {
      return LobbyPublishResult.failure(argErr);
    }
    try {
      final payload = jsonEncode({
        'kind': 'questions_sync',
        'ts': DateTime.now().millisecondsSinceEpoch,
        'roundNumber': ?roundNumber,
        if (clientId.isNotEmpty) 'clientId': clientId,
        if (batchId.isNotEmpty) 'batchId': batchId,
        'questions': questions.map((q) => q.toJson()).toList(),
        if (cards.isNotEmpty) 'cards': cards.map((c) => c.toJson()).toList(),
      });

      final res = isFirebaseUrl(relayBaseUrl)
          ? await _client
              .put(
                await _authenticatedFirebaseUri(
                  relayBaseUrl,
                  roomCode,
                  subpath: 'questions',
                ),
                headers: await _firebaseHeaders(const {
                  'Content-Type': 'application/json; charset=UTF-8',
                }),
                body: payload,
              )
              .timeout(const Duration(seconds: 12))
          : await _client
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

  Future<LobbyPublishResult> publishCards({
    required String roomCode,
    required List<HiderCard> cards,
    String clientId = '',
    String batchId = '',
    int? roundNumber,
    String relayBaseUrl = GameLobbyState.defaultRelayBaseUrl,
  }) async {
    final argErr = _validateRelayArgs(roomCode, relayBaseUrl);
    if (argErr != null) {
      return LobbyPublishResult.failure(argErr);
    }
    try {
      final payload = jsonEncode({
        'kind': 'cards_sync',
        'ts': DateTime.now().millisecondsSinceEpoch,
        'roundNumber': ?roundNumber,
        if (clientId.isNotEmpty) 'clientId': clientId,
        if (batchId.isNotEmpty) 'batchId': batchId,
        'cards': cards.map((c) => c.toJson()).toList(),
      });

      final res = isFirebaseUrl(relayBaseUrl)
          ? await _client
              .put(
                await _authenticatedFirebaseUri(
                  relayBaseUrl,
                  roomCode,
                  subpath: 'cards',
                ),
                headers: await _firebaseHeaders(const {
                  'Content-Type': 'application/json; charset=UTF-8',
                }),
                body: payload,
              )
              .timeout(const Duration(seconds: 12))
          : await _client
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
          'Lobby cards publish returned HTTP ${res.statusCode}.',
        );
      }
      return const LobbyPublishResult.success();
    } catch (e) {
      return LobbyPublishResult.failure('Lobby cards publish failed: $e');
    }
  }

  Future<LobbyPublishResult> publishPlayerPresence({
    required String roomCode,
    required LobbyPlayer player,
    String relayBaseUrl = GameLobbyState.defaultRelayBaseUrl,
  }) async {
    final argErr = _validateRelayArgs(roomCode, relayBaseUrl);
    if (argErr != null) {
      return LobbyPublishResult.failure(argErr);
    }
    try {
      final rawNowMs = DateTime.now().millisecondsSinceEpoch;
      final effectiveUpdatedMs =
          player.updatedAtEpochMs > rawNowMs ? player.updatedAtEpochMs : rawNowMs;
      final updatedPlayer =
          player.copyWith(updatedAtEpochMs: effectiveUpdatedMs);
      final payload = jsonEncode({
        'kind': 'player_presence',
        'ts': effectiveUpdatedMs,
        'player': updatedPlayer.toJson(),
      });

      final res = isFirebaseUrl(relayBaseUrl)
          ? await _client
              .put(
                await _authenticatedFirebaseUri(
                  relayBaseUrl,
                  roomCode,
                  subpath: 'players/${_safeFirebaseKey(player.id)}',
                ),
                headers: await _firebaseHeaders(const {
                  'Content-Type': 'application/json; charset=UTF-8',
                }),
                body: jsonEncode(updatedPlayer.toJson()),
              )
              .timeout(const Duration(seconds: 10))
          : await _client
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
          'Lobby presence publish returned HTTP ${res.statusCode}.',
        );
      }
      return const LobbyPublishResult.success();
    } catch (e) {
      return LobbyPublishResult.failure('Lobby presence publish failed: $e');
    }
  }

  Future<LobbyPublishResult> publishGameControl({
    required String roomCode,
    required LobbyControlEvent event,
    String relayBaseUrl = GameLobbyState.defaultRelayBaseUrl,
  }) async {
    final argErr = _validateRelayArgs(roomCode, relayBaseUrl);
    if (argErr != null) {
      return LobbyPublishResult.failure(argErr);
    }
    try {
      final payload = jsonEncode(event.toJson());
      final isFirebase = isFirebaseUrl(relayBaseUrl);
      final fbHeaders = isFirebase
          ? await _firebaseHeaders(const {
              'Content-Type': 'application/json; charset=UTF-8',
            })
          : const <String, String>{};
      final res = isFirebase
          ? await _client
              .post(
                await _authenticatedFirebaseUri(
                  relayBaseUrl,
                  roomCode,
                  subpath: 'controls',
                ),
                headers: fbHeaders,
                body: payload,
              )
              .timeout(const Duration(seconds: 12))
          : await _client
              .post(
                _topicUri(relayBaseUrl, roomCode),
                headers: const {'Content-Type': 'text/plain; charset=UTF-8'},
                body: payload,
              )
              .timeout(const Duration(seconds: 12));

      if (isFirebase &&
          event.action == 'round_over' &&
          res.statusCode >= 200 &&
          res.statusCode < 300) {
        // Clear previous round's questions & roster cleanly on Firebase RTDB.
        try {
          final deleteHeaders = await _firebaseHeaders();
          await Future.wait([
            _client
                .delete(
                  await _authenticatedFirebaseUri(
                    relayBaseUrl,
                    roomCode,
                    subpath: 'questions',
                  ),
                  headers: deleteHeaders,
                )
                .timeout(const Duration(seconds: 6)),
            _client
                .delete(
                  await _authenticatedFirebaseUri(
                    relayBaseUrl,
                    roomCode,
                    subpath: 'cards',
                  ),
                  headers: deleteHeaders,
                )
                .timeout(const Duration(seconds: 6)),
            _client
                .delete(
                  await _authenticatedFirebaseUri(
                    relayBaseUrl,
                    roomCode,
                    subpath: 'players',
                  ),
                  headers: deleteHeaders,
                )
                .timeout(const Duration(seconds: 6)),
          ]);
        } catch (_) {
          // Non-fatal cleanup
        }
      }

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
          'Lobby control publish returned HTTP ${res.statusCode}.',
        );
      }
      return const LobbyPublishResult.success();
    } catch (e) {
      return LobbyPublishResult.failure('Lobby control publish failed: $e');
    }
  }

  /// Removes a player's presence entry from the Firebase room on leave.
  Future<LobbyPublishResult> removePlayerPresence({
    required String roomCode,
    required String playerId,
    String relayBaseUrl = GameLobbyState.defaultRelayBaseUrl,
  }) async {
    if (roomCode.trim().isEmpty ||
        playerId.trim().isEmpty ||
        !isFirebaseUrl(relayBaseUrl)) {
      return const LobbyPublishResult.success();
    }
    try {
      final res = await _client
          .delete(
            await _authenticatedFirebaseUri(
              relayBaseUrl,
              roomCode,
              subpath: 'players/${_safeFirebaseKey(playerId)}',
            ),
            headers: await _firebaseHeaders(),
          )
          .timeout(const Duration(seconds: 6));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        return const LobbyPublishResult.success();
      }
      return LobbyPublishResult.failure(
        'Leave presence delete returned HTTP ${res.statusCode}.',
      );
    } catch (e) {
      return LobbyPublishResult.failure('Leave presence delete failed: $e');
    }
  }

  /// Deletes the entire `/rooms/<topic>.json` node from Firebase Realtime
  /// Database once a hosted game has ended.
  Future<LobbyPublishResult> deleteFirebaseRoom({
    required String roomCode,
    String relayBaseUrl = GameLobbyState.defaultRelayBaseUrl,
  }) async {
    if (roomCode.trim().isEmpty || !isFirebaseUrl(relayBaseUrl)) {
      return const LobbyPublishResult.success();
    }
    try {
      final res = await _client
          .delete(
            await _authenticatedFirebaseUri(relayBaseUrl, roomCode),
            headers: await _firebaseHeaders(),
          )
          .timeout(const Duration(seconds: 10));
      _invalidateRoomMembershipCache(relayBaseUrl, roomCode);
      if (res.statusCode == 429) {
        final retry = _parseRetryAfterSeconds(res);
        return LobbyPublishResult.failure(
          'Firebase delete rate-limited (HTTP 429). Retrying in ${retry}s.',
          isRateLimited: true,
          retryAfterSeconds: retry,
        );
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return LobbyPublishResult.failure(
          'Firebase room delete returned HTTP ${res.statusCode}.',
        );
      }
      try {
        final topic = topicForRoom(roomCode);
        final idxEntryUri = await _authenticatedFirebaseMetadataUri(
          relayBaseUrl,
          subpath: topic,
        );
        await _client
            .delete(idxEntryUri, headers: await _firebaseHeaders())
            .timeout(const Duration(seconds: 6));
      } catch (_) {}
      return const LobbyPublishResult.success();
    } catch (e) {
      return LobbyPublishResult.failure('Firebase room delete failed: $e');
    }
  }

  Future<LobbyPollResult> pollRoom({
    required String roomCode,
    String relayBaseUrl = GameLobbyState.defaultRelayBaseUrl,
    String since = '15m',
    int? knownSetupTs,
    bool includeSetup = true,
    bool checkSetupUpdates = true,
  }) async {
    final argErr = _validateRelayArgs(roomCode, relayBaseUrl);
    if (argErr != null) {
      return LobbyPollResult.failure(argErr);
    }
    if (isFirebaseUrl(relayBaseUrl)) {
      return _pollFirebaseRoom(
        roomCode: roomCode,
        relayBaseUrl: relayBaseUrl,
        knownSetupTs: knownSetupTs,
        includeSetup: includeSetup,
        checkSetupUpdates: checkSetupUpdates,
      );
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
      var latestCardsTs = -1;
      String? latestCardsClientId;
      String? latestCardsBatchId;
      final latestPlayersById = <String, LobbyPlayer>{};
      final controlEvents = <LobbyControlEvent>[];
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
              senderId: msg['senderId'] as String? ?? '',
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
          } else if (kind == 'questions_sync') {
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
              latestQuestionsClientId = msg['clientId'] as String?;
              latestQuestionsBatchId = msg['batchId'] as String?;
              final rawCards = msg['cards'];
              if (rawCards is List<dynamic> && ts >= latestCardsTs) {
                latestCards = [
                  for (final c in rawCards)
                    if (c is Map<String, dynamic>) HiderCard.fromJson(c),
                ];
                latestCardsTs = ts;
                latestCardsClientId = msg['clientId'] as String?;
                latestCardsBatchId = msg['batchId'] as String?;
              }
            }
          } else if (kind == 'cards_sync') {
            final rawCards = msg['cards'];
            if (rawCards is List<dynamic> && ts >= latestCardsTs) {
              latestCards = [
                for (final c in rawCards)
                  if (c is Map<String, dynamic>) HiderCard.fromJson(c),
              ];
              latestCardsTs = ts;
              latestCardsClientId = msg['clientId'] as String?;
              latestCardsBatchId = msg['batchId'] as String?;
            }
          } else if (kind == 'player_presence') {
            final rawPlayer = msg['player'];
            if (rawPlayer is Map<String, dynamic>) {
              final parsed = LobbyPlayer.fromJson(rawPlayer);
              if (parsed.id.isNotEmpty) {
                final normalized = parsed.updatedAtEpochMs > 0
                    ? parsed
                    : parsed.copyWith(updatedAtEpochMs: ts);
                // Server NDJSON order is authoritative; avoids drops from clock skew.
                latestPlayersById[normalized.id] = normalized;
              }
            }
          } else if (kind == 'game_control') {
            final parsed = LobbyControlEvent.fromJson(msg, fallbackTs: ts);
            if (parsed != null) {
              controlEvents.add(parsed);
              if (parsed.action == 'round_over') {
                // Any questions_sync or player_presence earlier in the stream belongs to the finished round.
                latestQuestions = null;
                latestCards = null;
                latestQuestionsTs = -1;
                latestQuestionsClientId = null;
                latestQuestionsBatchId = null;
                latestCardsTs = -1;
                latestCardsClientId = null;
                latestCardsBatchId = null;
                latestPlayersById.clear();
              } else if (parsed.action == 'player_left') {
                final leftId = parsed.leftPlayerId ?? parsed.senderId;
                if (leftId.isNotEmpty) {
                  final prev = latestPlayersById[leftId];
                  if (prev != null && prev.updatedAtEpochMs <= parsed.ts) {
                    latestPlayersById.remove(leftId);
                  }
                }
              }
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
        sharedCardsUpdatedAtMs: latestCardsTs >= 0 ? latestCardsTs : null,
        sharedCardsClientId: latestCardsClientId,
        sharedCardsBatchId: latestCardsBatchId,
        playerUpdates: latestPlayersById.isEmpty
            ? null
            : latestPlayersById.values.toList(),
        controlEvent: controlEvents.isEmpty ? null : controlEvents.last,
        controlEvents: controlEvents.isEmpty ? null : controlEvents,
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

  Future<LobbyPollResult> _pollFirebaseRoom({
    required String roomCode,
    required String relayBaseUrl,
    int? knownSetupTs,
    bool includeSetup = true,
    bool checkSetupUpdates = true,
  }) async {
    try {
      final memberRes = await ensureFirebaseRoomMembership(
        roomCode: roomCode,
        relayBaseUrl: relayBaseUrl,
      );
      if (!memberRes.isSuccess) {
        return LobbyPollResult.failure(
          memberRes.errorMessage ?? 'Firebase room membership denied.',
          isRateLimited: memberRes.isRateLimited,
          retryAfterSeconds: memberRes.retryAfterSeconds,
        );
      }
      final headers = await _firebaseHeaders();

      // First join poll (guest has no setup yet): fetch room root in 1 request.
      if (includeSetup && knownSetupTs == null) {
        final uri = await _authenticatedFirebaseUri(relayBaseUrl, roomCode);
        final res = await _client
            .get(uri, headers: headers)
            .timeout(const Duration(seconds: 10));
        if (res.statusCode == 401 || res.statusCode == 403) {
          _invalidateRoomMembershipCache(relayBaseUrl, roomCode);
          return const LobbyPollResult.failure(
            'Firebase Database denied access (HTTP 401/403). Check your Realtime Database rules.',
          );
        }
        if (res.statusCode < 200 || res.statusCode >= 300) {
          return LobbyPollResult.failure(
            'Firebase sync returned HTTP ${res.statusCode}.',
          );
        }
        final body = utf8.decode(res.bodyBytes, allowMalformed: true).trim();
        if (body.isEmpty || body == 'null') {
          return const LobbyPollResult.success();
        }
        final root = jsonDecode(body);
        if (root is! Map<String, dynamic>) {
          return const LobbyPollResult.success();
        }
        return _parseFirebaseRoomMap(root);
      }

      // Subsequent polls (and all Host polls): fetch ONLY lightweight live
      // subpaths (never re-downloading the large /setup payload unless the
      // 13-byte /setup/ts integer changed).
      final pathsToFetch = <String>[
        ..._firebaseLiveSubpaths,
        if (includeSetup && checkSetupUpdates) 'setup/ts',
      ];
      final fetched = await Future.wait(
        pathsToFetch.map((subpath) async {
          final uri = await _authenticatedFirebaseUri(
            relayBaseUrl,
            roomCode,
            subpath: subpath,
          );
          final res = await _client
              .get(uri, headers: headers)
              .timeout(const Duration(seconds: 10));
          return (subpath: subpath, res: res);
        }),
      );

      final root = <String, dynamic>{};
      int? remoteSetupTs;
      for (final item in fetched) {
        final status = item.res.statusCode;
        if (status == 401 || status == 403) {
          _invalidateRoomMembershipCache(relayBaseUrl, roomCode);
          return const LobbyPollResult.failure(
            'Firebase Database denied access (HTTP 401/403). Check your Realtime Database rules.',
          );
        }
        if (status < 200 || status >= 300) {
          return LobbyPollResult.failure(
            'Firebase sync returned HTTP $status.',
          );
        }
        final body =
            utf8.decode(item.res.bodyBytes, allowMalformed: true).trim();
        if (body.isEmpty || body == 'null') continue;
        final decoded = jsonDecode(body);
        if (item.subpath == 'setup/ts') {
          if (decoded is num) {
            remoteSetupTs = decoded.toInt();
          }
        } else if (decoded != null) {
          root[item.subpath] = decoded;
        }
      }

      if (includeSetup &&
          checkSetupUpdates &&
          remoteSetupTs != null &&
          (knownSetupTs == null || remoteSetupTs > knownSetupTs)) {
        final setupUri = await _authenticatedFirebaseUri(
          relayBaseUrl,
          roomCode,
          subpath: 'setup',
        );
        final setupRes = await _client
            .get(setupUri, headers: headers)
            .timeout(const Duration(seconds: 15));
        if (setupRes.statusCode >= 200 && setupRes.statusCode < 300) {
          final sBody =
              utf8.decode(setupRes.bodyBytes, allowMalformed: true).trim();
          if (sBody.isNotEmpty && sBody != 'null') {
            final sDecoded = jsonDecode(sBody);
            if (sDecoded is Map<String, dynamic>) {
              root['setup'] = sDecoded;
            }
          }
        }
      }

      return _parseFirebaseRoomMap(root);
    } catch (e) {
      return LobbyPollResult.failure('Firebase sync failed: $e');
    }
  }

  static LobbyPollResult _parseFirebaseRoomMap(Map<String, dynamic> root) {
      GroupGpsReading? parseGps(dynamic raw) {
        if (raw is! Map<String, dynamic>) return null;
        final lat = (raw['lat'] as num?)?.toDouble();
        final lng = (raw['lng'] as num?)?.toDouble();
        if (lat == null || lng == null) return null;
        final ts = (raw['ts'] as num?)?.toInt() ?? 0;
        return GroupGpsReading(
          location: GeoPoint(lat, lng),
          updatedAt: DateTime.fromMillisecondsSinceEpoch(ts),
          updatedBy: raw['sender'] as String? ?? '',
          senderId: raw['senderId'] as String? ?? '',
        );
      }

      final gpsMap = root['gps'] as Map<String, dynamic>?;
      final seekerGps = parseGps(gpsMap?[PlayerRole.seeker.name]);
      final hiderGps = parseGps(gpsMap?[PlayerRole.hider.name]);

      String? sharedSetupJson;
      int? sharedSetupTs;
      final setupNode = root['setup'];
      if (setupNode is Map<String, dynamic>) {
        final data = setupNode['data'] as String?;
        if (data != null && data.isNotEmpty) {
          sharedSetupJson = data;
        }
        sharedSetupTs = (setupNode['ts'] as num?)?.toInt();
      }

      final controlEvents = <LobbyControlEvent>[];
      var latestRoundOverTs = -1;
      var latestRoundOverRound = 0;
      final controlsNode = root['controls'];
      if (controlsNode is Map<String, dynamic>) {
        for (final val in controlsNode.values) {
          if (val is Map<String, dynamic>) {
            final parsed = LobbyControlEvent.fromJson(val, fallbackTs: 0);
            if (parsed != null) {
              controlEvents.add(parsed);
              if (parsed.action == 'round_over' &&
                  parsed.ts > latestRoundOverTs) {
                latestRoundOverTs = parsed.ts;
                latestRoundOverRound = parsed.roundNumber;
              }
            }
          }
        }
        controlEvents.sort((a, b) => a.ts.compareTo(b.ts));
      }

      bool isNodeForCurrentRound(Map<String, dynamic> node, int nodeTs) {
        final nodeRound = (node['roundNumber'] as num?)?.toInt();
        if (nodeRound != null && latestRoundOverRound > 0) {
          return nodeRound >= latestRoundOverRound;
        }
        return nodeTs >= latestRoundOverTs;
      }

      List<TrackedQuestion>? sharedQuestions;
      List<HiderCard>? sharedCards;
      int? sharedQuestionsUpdatedAtMs;
      String? sharedQuestionsClientId;
      String? sharedQuestionsBatchId;
      int? sharedCardsUpdatedAtMs;
      String? sharedCardsClientId;
      String? sharedCardsBatchId;
      final qNode = root['questions'];
      if (qNode is Map<String, dynamic>) {
        final qTs = (qNode['ts'] as num?)?.toInt() ?? 0;
        if (isNodeForCurrentRound(qNode, qTs)) {
          final rawList = qNode['questions'];
          // Firebase RTDB strips empty arrays (`[]`), so a valid sync envelope
          // without a 'questions' field represents an intentionally cleared [].
          final hasQuestionsEnvelope = qNode['kind'] == 'questions_sync' ||
              qNode['batchId'] != null ||
              qTs > 0;
          if (rawList is List<dynamic> || hasQuestionsEnvelope) {
            sharedQuestions = rawList is List<dynamic>
                ? [
                    for (final item in rawList)
                      if (item is Map<String, dynamic>)
                        TrackedQuestion.fromJson(item),
                  ]
                : const <TrackedQuestion>[];
            sharedQuestionsUpdatedAtMs = qTs;
            sharedQuestionsClientId = qNode['clientId'] as String?;
            sharedQuestionsBatchId = qNode['batchId'] as String?;
            final rawCards = qNode['cards'];
            if (rawCards is List<dynamic>) {
              sharedCards = [
                for (final c in rawCards)
                  if (c is Map<String, dynamic>) HiderCard.fromJson(c),
              ];
              sharedCardsUpdatedAtMs = qTs;
              sharedCardsClientId = qNode['clientId'] as String?;
              sharedCardsBatchId = qNode['batchId'] as String?;
            }
          }
        }
      }

      final cNode = root['cards'];
      if (cNode is Map<String, dynamic>) {
        final cTs = (cNode['ts'] as num?)?.toInt() ?? 0;
        if (isNodeForCurrentRound(cNode, cTs)) {
          final rawCards = cNode['cards'];
          final hasCardsEnvelope = cNode['kind'] == 'cards_sync' ||
              cNode['batchId'] != null ||
              cTs > 0;
          if (rawCards is List<dynamic> || hasCardsEnvelope) {
            sharedCards = rawCards is List<dynamic>
                ? [
                    for (final c in rawCards)
                      if (c is Map<String, dynamic>) HiderCard.fromJson(c),
                  ]
                : const <HiderCard>[];
            sharedCardsUpdatedAtMs = cTs;
            sharedCardsClientId = cNode['clientId'] as String?;
            sharedCardsBatchId = cNode['batchId'] as String?;
          }
        }
      }

      final players = <LobbyPlayer>[];
      final playersNode = root['players'];
      if (playersNode is Map<String, dynamic>) {
        for (final val in playersNode.values) {
          if (val is Map<String, dynamic>) {
            final parsed = LobbyPlayer.fromJson(val);
            if (parsed.id.isNotEmpty &&
                parsed.updatedAtEpochMs >= latestRoundOverTs) {
              players.add(parsed);
            }
          }
        }
      }

      return LobbyPollResult.success(
        seekerGps: seekerGps,
        hiderGps: hiderGps,
        sharedGameJson: sharedSetupJson,
        sharedSetupTs: sharedSetupTs,
        sharedQuestions: sharedQuestions,
        sharedCards: sharedCards,
        sharedQuestionsUpdatedAtMs: sharedQuestionsUpdatedAtMs,
        sharedQuestionsClientId: sharedQuestionsClientId,
        sharedQuestionsBatchId: sharedQuestionsBatchId,
        sharedCardsUpdatedAtMs: sharedCardsUpdatedAtMs,
        sharedCardsClientId: sharedCardsClientId,
        sharedCardsBatchId: sharedCardsBatchId,
        playerUpdates: players.isEmpty ? null : players,
        controlEvent: controlEvents.isEmpty ? null : controlEvents.last,
        controlEvents: controlEvents.isEmpty ? null : controlEvents,
      );
  }
}
