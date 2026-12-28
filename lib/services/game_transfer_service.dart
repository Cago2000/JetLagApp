import 'dart:convert';

import '../models/game_models.dart';
import '../models/lobby_models.dart';
import '../models/question_models.dart';

/// Granular options controlling what gets included in encoded game setup JSON.
class GameExportOptions {
  const GameExportOptions({
    this.setupTemplateOnly = false,
    this.includeStations = true,
    this.includeDistricts = true,
    this.includeLandmarks = true,
    this.includeLobbyRules = true,
    this.includeRoomCode = false,
    this.prettyPrint = true,
  });

  const GameExportOptions.setupTemplate({
    this.includeStations = true,
    this.includeDistricts = true,
    this.includeLandmarks = true,
    this.includeLobbyRules = true,
    this.includeRoomCode = false,
    this.prettyPrint = true,
  }) : setupTemplateOnly = true;

  /// When `true`, resets round progress (questions, cards/curses, timers,
  /// hiding station, round number, room code, players, and live GPS) to encode
  /// a clean reusable Game Setup template.
  final bool setupTemplateOnly;
  final bool includeStations;
  final bool includeDistricts;
  final bool includeLandmarks;
  final bool includeLobbyRules;
  final bool includeRoomCode;
  final bool prettyPrint;
}

/// Result of decoding one or more games from JSON text.
class GameImportResult {
  const GameImportResult.success(this.games) : errorMessage = null;

  const GameImportResult.failure(this.errorMessage) : games = const [];

  final List<JetLagGame> games;
  final String? errorMessage;

  bool get isSuccess => errorMessage == null && games.isNotEmpty;
}

/// Serializes and deserializes [JetLagGame] setup payloads (regions, stations,
/// districts, preloaded landmarks, and lobby rules) for lobby synchronization.
class GameTransferService {
  static const String formatId = 'jetlag_hide_and_seek_game';
  static const int formatVersion = 2;

  /// Applies [options] to [game] without encoding to JSON.
  static JetLagGame prepareForExport(
    JetLagGame game, {
    GameExportOptions options = const GameExportOptions(),
  }) {
    var target = options.setupTemplateOnly
        ? stripRunProgressForSetupTemplate(
            game,
            keepRoomCode: options.includeRoomCode,
          )
        : game;

    if (!options.includeStations) {
      target = target.copyWith(
        apiStations: const [],
        customStations: const [],
        clearStationsFetchedAt: true,
      );
    }
    if (!options.includeDistricts) {
      target = target.copyWith(districts: const [], cities: const []);
    }
    if (!options.includeLandmarks) {
      target = target.copyWith(
        cachedLandmarks: const {},
        waterFeatures: const [],
        clearElevationGrid: true,
      );
    }
    if (!options.includeLobbyRules) {
      target = target.copyWith(
        lobby: options.setupTemplateOnly
            ? const GameLobbyState()
            : target.lobby.copyWith(
                autoAnswerEnabled: true,
                hideHiderPinFromSeeker: true,
                debugModeEnabled: false,
                relayBaseUrl: GameLobbyState.defaultRelayBaseUrl,
              ),
      );
    }
    return target;
  }

  /// Encodes [game] into JSON suitable for lobby setup synchronization.
  String encodeGame(
    JetLagGame game, {
    bool settingsAndStationsOnly = false,
    GameExportOptions? options,
  }) {
    final effectiveOptions = options ??
        GameExportOptions(setupTemplateOnly: settingsAndStationsOnly);
    final target = prepareForExport(game, options: effectiveOptions);

    final payload = {
      'format': formatId,
      'version': formatVersion,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'settingsOnly': effectiveOptions.setupTemplateOnly,
      'included': {
        'stations': effectiveOptions.includeStations,
        'districts': effectiveOptions.includeDistricts,
        'landmarks': effectiveOptions.includeLandmarks,
        'lobbyRules': effectiveOptions.includeLobbyRules,
      },
      'game': target.toJson(),
    };

    return effectiveOptions.prettyPrint
        ? const JsonEncoder.withIndent('  ').convert(payload)
        : jsonEncode(payload);
  }

  /// Parses JSON text encoded by this app (v1 or v2 wrapped envelope, raw
  /// game object, or list of games).
  GameImportResult decodeGames(
    String rawJson, {
    required String Function() idGenerator,
  }) {
    final trimmed = rawJson.trim();
    if (trimmed.isEmpty) {
      return const GameImportResult.failure('JSON content is empty.');
    }

    try {
      final decoded = jsonDecode(trimmed);
      final rawGames = <Map<String, dynamic>>[];

      if (decoded is Map<String, dynamic>) {
        if (decoded['game'] is Map<String, dynamic>) {
          rawGames.add(decoded['game'] as Map<String, dynamic>);
        } else if (decoded['games'] is List<dynamic>) {
          for (final item in decoded['games'] as List<dynamic>) {
            if (item is Map<String, dynamic>) rawGames.add(item);
          }
        } else {
          rawGames.add(decoded);
        }
      } else if (decoded is List<dynamic>) {
        for (final item in decoded) {
          if (item is Map<String, dynamic>) rawGames.add(item);
        }
      } else {
        return const GameImportResult.failure(
          'Unsupported JSON structure. Expected a game object.',
        );
      }

      if (rawGames.isEmpty) {
        return const GameImportResult.failure('No valid games found in JSON.');
      }

      final imported = <JetLagGame>[];
      for (final map in rawGames) {
        if (map['name'] == null) {
          return const GameImportResult.failure(
            'Invalid game JSON: missing "name" field.',
          );
        }
        final normalized = Map<String, dynamic>.from(map)
          ..['id'] = idGenerator()
          ..['updatedAt'] = DateTime.now().toIso8601String();
        imported.add(JetLagGame.fromJson(normalized));
      }

      return GameImportResult.success(imported);
    } catch (e) {
      return GameImportResult.failure('Failed to parse game JSON: $e');
    }
  }

  /// Strips per-round progress and ephemeral session fields (room code,
  /// player roster, live GPS) while preserving scale, play regions, train
  /// stations, district boundaries, preloaded landmarks, and lobby rules.
  static JetLagGame stripRunProgressForSetupTemplate(
    JetLagGame game, {
    bool keepRoomCode = false,
  }) {
    final hidingSeconds = game.effectiveHidingPeriodMinutes * 60;
    return JetLagGame(
      id: game.id,
      name: game.name,
      updatedAt: DateTime.now(),
      size: game.size,
      customHidingPeriodMinutes: game.customHidingPeriodMinutes,
      customHidingZoneRadiusMeters: game.customHidingZoneRadiusMeters,
      disabledQuestionKeys: Set<String>.from(game.disabledQuestionKeys),
      customQuestionCosts: Map<String, QuestionCostOverride>.from(
        game.customQuestionCosts,
      ),
      expertModeEnabled: game.expertModeEnabled,
      role: game.role,
      gameAreaPoints: game.gameAreaPoints,
      selectedRegions: game.selectedRegions,
      questions: const [],
      hidingTimer: CountdownTimerState(
        totalSeconds: hidingSeconds,
        remainingSeconds: hidingSeconds,
        isRunning: false,
      ),
      questionTimer: CountdownTimerState(
        totalSeconds: game.questionTimer.totalSeconds,
        remainingSeconds: game.questionTimer.totalSeconds,
        isRunning: false,
      ),
      runElapsedSeconds: 0,
      runTimerRunning: false,
      cards: const [],
      hidingStation: null,
      stationSourceMode: game.stationSourceMode,
      apiStations: game.apiStations,
      customStations: game.customStations,
      showStationsOnMap: game.showStationsOnMap,
      showStationHidingZones: game.showStationHidingZones,
      showRailsOnMap: game.showRailsOnMap,
      stationsFetchedAt: game.stationsFetchedAt,
      districts: game.districts,
      cities: game.cities,
      waterFeatures: game.waterFeatures,
      elevationGrid: game.elevationGrid?.downsample(32),
      cachedLandmarks: game.cachedLandmarks,
      lobby: GameLobbyState(
        enabled: keepRoomCode ? game.lobby.enabled : false,
        isHost: false,
        roomCode: keepRoomCode ? game.lobby.roomCode : '',
        localPlayerId: '',
        playerName: keepRoomCode ? game.lobby.playerName : 'Player',
        relayBaseUrl: game.lobby.relayBaseUrl,
        liveSyncEnabled: keepRoomCode ? game.lobby.liveSyncEnabled : false,
        autoAnswerEnabled: game.lobby.autoAnswerEnabled,
        hideHiderPinFromSeeker: game.lobby.hideHiderPinFromSeeker,
        debugModeEnabled: game.lobby.debugModeEnabled,
      ),
      isSetupComplete: false,
      phase: GamePhase.setup,
      roundNumber: 1,
    );
  }
}
