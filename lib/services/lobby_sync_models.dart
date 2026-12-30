import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../models/lobby_models.dart';
import '../models/question_models.dart';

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

/// Event emitted by `LobbySyncService.openFirebaseRoomStream`.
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
    this.endgameStation,
    this.endgameStationName,
    this.endgameBeforeQuestionIds,
    this.hidingEndsAtEpochMs,
    this.roundStartedAtEpochMs,
    this.runElapsedSeconds,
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
  final GeoPoint? endgameStation;
  final String? endgameStationName;
  final Set<String>? endgameBeforeQuestionIds;
  final int? hidingEndsAtEpochMs;
  final int? roundStartedAtEpochMs;
  final int? runElapsedSeconds;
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
        if (endgameStation != null) 'endgameStation': endgameStation!.toJson(),
        if (endgameStationName != null && endgameStationName!.isNotEmpty)
          'endgameStationName': endgameStationName,
        if (endgameBeforeQuestionIds != null)
          'endgameBeforeQuestionIds': endgameBeforeQuestionIds!.toList(),
        if (hidingEndsAtEpochMs != null)
          'hidingEndsAtEpochMs': hidingEndsAtEpochMs,
        if (roundStartedAtEpochMs != null)
          'roundStartedAtEpochMs': roundStartedAtEpochMs,
        if (runElapsedSeconds != null) 'runElapsedSeconds': runElapsedSeconds,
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
    final rawEndgameStation = json['endgameStation'];
    final endgameStation = rawEndgameStation is Map<String, dynamic>
        ? GeoPoint.fromJson(rawEndgameStation)
        : null;
    final endgameStationName = json['endgameStationName'] as String?;
    final rawEndgameBeforeIds = json['endgameBeforeQuestionIds'];
    final endgameBeforeQuestionIds = rawEndgameBeforeIds is List<dynamic>
        ? rawEndgameBeforeIds.map((e) => e.toString()).toSet()
        : null;
    final roundNum = (json['roundNumber'] as num?)?.toInt() ?? 1;
    final hidingEndsAt = (json['hidingEndsAtEpochMs'] as num?)?.toInt();
    final roundStartedAt = (json['roundStartedAtEpochMs'] as num?)?.toInt();
    final runElapsed = (json['runElapsedSeconds'] as num?)?.toInt();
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
      endgameStation: endgameStation,
      endgameStationName: endgameStationName,
      endgameBeforeQuestionIds: endgameBeforeQuestionIds,
      hidingEndsAtEpochMs: hidingEndsAt,
      roundStartedAtEpochMs: roundStartedAt,
      runElapsedSeconds: runElapsed,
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
