import 'dart:convert';

import '../models/game_models.dart';
import '../models/lobby_models.dart';
import '../models/question_models.dart';
import '../models/station_models.dart';
import 'game_file_io_stub.dart'
    if (dart.library.io) 'game_file_io_io.dart';

export 'game_file_io_stub.dart'
    if (dart.library.io) 'game_file_io_io.dart' show ExportedFileInfo;

/// Granular options controlling what gets included in an exported `.json` file.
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

  const GameExportOptions.fullBackup({
    this.includeStations = true,
    this.includeDistricts = true,
    this.includeLandmarks = true,
    this.includeLobbyRules = true,
    this.includeRoomCode = true,
    this.prettyPrint = true,
  }) : setupTemplateOnly = false;

  /// When `true`, resets round progress (questions, cards/curses, timers,
  /// hiding station, round number, room code, players, and live GPS) to export
  /// a clean reusable Game Setup template.
  final bool setupTemplateOnly;
  final bool includeStations;
  final bool includeDistricts;
  final bool includeLandmarks;
  final bool includeLobbyRules;
  final bool includeRoomCode;
  final bool prettyPrint;

  GameExportOptions copyWith({
    bool? setupTemplateOnly,
    bool? includeStations,
    bool? includeDistricts,
    bool? includeLandmarks,
    bool? includeLobbyRules,
    bool? includeRoomCode,
    bool? prettyPrint,
  }) =>
      GameExportOptions(
        setupTemplateOnly: setupTemplateOnly ?? this.setupTemplateOnly,
        includeStations: includeStations ?? this.includeStations,
        includeDistricts: includeDistricts ?? this.includeDistricts,
        includeLandmarks: includeLandmarks ?? this.includeLandmarks,
        includeLobbyRules: includeLobbyRules ?? this.includeLobbyRules,
        includeRoomCode: includeRoomCode ?? this.includeRoomCode,
        prettyPrint: prettyPrint ?? this.prettyPrint,
      );
}

/// Human-readable summary of what a single [JetLagGame] contains for export or import preview.
class GameTransferSummary {
  const GameTransferSummary({
    required this.name,
    required this.size,
    required this.hidingPeriodMinutes,
    required this.hidingZoneRadiusMeters,
    required this.phase,
    required this.roundNumber,
    required this.isSetupComplete,
    required this.regionCount,
    required this.regionNames,
    required this.apiStationCount,
    required this.customStationCount,
    required this.stationSourceMode,
    required this.districtCount,
    required this.landmarkPinCount,
    required this.landmarkCategoryCounts,
    required this.questionCount,
    required this.cardCount,
    required this.hasHidingStation,
    required this.debugModeEnabled,
    required this.autoAnswerEnabled,
    required this.hideHiderPinFromSeeker,
    required this.lobbyPlayerCount,
  });

  factory GameTransferSummary.fromGame(JetLagGame game) {
    final landmarkCounts = <MeasuringCategory, int>{};
    var totalPins = 0;
    for (final cat in MeasuringCategory.values) {
      final count = game.landmarksForCategory(cat).length;
      if (count > 0) {
        landmarkCounts[cat] = count;
        totalPins += count;
      }
    }
    return GameTransferSummary(
      name: game.name,
      size: game.size,
      hidingPeriodMinutes: game.effectiveHidingPeriodMinutes,
      hidingZoneRadiusMeters: game.effectiveHidingZoneRadiusMeters,
      phase: game.phase,
      roundNumber: game.roundNumber,
      isSetupComplete: game.isSetupComplete,
      regionCount: game.effectiveRegionPolygons.length,
      regionNames: game.selectedRegions.map((r) => r.name).toList(),
      apiStationCount: game.apiStations.length,
      customStationCount: game.customStations.length,
      stationSourceMode: game.stationSourceMode,
      districtCount: game.districts.length,
      landmarkPinCount: totalPins,
      landmarkCategoryCounts: landmarkCounts,
      questionCount: game.questions.length,
      cardCount: game.cards.length,
      hasHidingStation: game.hidingStation != null,
      debugModeEnabled: game.lobby.debugModeEnabled,
      autoAnswerEnabled: game.lobby.autoAnswerEnabled,
      hideHiderPinFromSeeker: game.lobby.hideHiderPinFromSeeker,
      lobbyPlayerCount: game.lobby.players.length,
    );
  }

  final String name;
  final GameSize size;
  final int hidingPeriodMinutes;
  final double hidingZoneRadiusMeters;
  final GamePhase phase;
  final int roundNumber;
  final bool isSetupComplete;
  final int regionCount;
  final List<String> regionNames;
  final int apiStationCount;
  final int customStationCount;
  final StationSourceMode stationSourceMode;
  final int districtCount;
  final int landmarkPinCount;
  final Map<MeasuringCategory, int> landmarkCategoryCounts;
  final int questionCount;
  final int cardCount;
  final bool hasHidingStation;
  final bool debugModeEnabled;
  final bool autoAnswerEnabled;
  final bool hideHiderPinFromSeeker;
  final int lobbyPlayerCount;

  int get totalStationCount => apiStationCount + customStationCount;

  bool get hasRunProgress =>
      questionCount > 0 ||
      cardCount > 0 ||
      hasHidingStation ||
      roundNumber > 1 ||
      (phase != GamePhase.setup && phase != GamePhase.lobby);

  Map<String, dynamic> toJson() => {
        'name': name,
        'size': size.name,
        'hidingPeriodMinutes': hidingPeriodMinutes,
        'hidingZoneRadiusMeters': hidingZoneRadiusMeters,
        'phase': phase.name,
        'roundNumber': roundNumber,
        'regions': regionCount,
        'apiStations': apiStationCount,
        'customStations': customStationCount,
        'districts': districtCount,
        'landmarkPins': landmarkPinCount,
        'landmarkCategories': [
          for (final entry in landmarkCategoryCounts.entries) entry.key.name,
        ],
        'questions': questionCount,
        'cards': cardCount,
        'debugModeEnabled': debugModeEnabled,
      };
}

/// Preview metadata parsed from raw JSON or a `.json` file before committing an import.
class GameTransferPreview {
  const GameTransferPreview.valid({
    required this.formatVersion,
    required this.isSetupTemplate,
    required this.sizeBytes,
    required this.games,
    this.exportedAt,
  }) : errorMessage = null;

  const GameTransferPreview.invalid(
    this.errorMessage, {
    this.sizeBytes = 0,
  })  : formatVersion = null,
        exportedAt = null,
        isSetupTemplate = false,
        games = const [];

  final int? formatVersion;
  final DateTime? exportedAt;
  final bool isSetupTemplate;
  final int sizeBytes;
  final List<GameTransferSummary> games;
  final String? errorMessage;

  bool get isValid => errorMessage == null && games.isNotEmpty;
  bool get hasAnyRunProgress => games.any((g) => g.hasRunProgress);
}

/// Result of exporting a game to a JSON file on disk.
class GameExportResult {
  const GameExportResult.success({
    required this.filePath,
    required this.jsonText,
  }) : errorMessage = null;

  const GameExportResult.failure({
    required this.errorMessage,
    required this.jsonText,
  }) : filePath = null;

  final String? filePath;
  final String jsonText;
  final String? errorMessage;

  bool get isSuccess => errorMessage == null && filePath != null;
}

/// Result of importing one or more games from JSON text or a `.json` file.
class GameImportResult {
  const GameImportResult.success(this.games) : errorMessage = null;

  const GameImportResult.failure(this.errorMessage) : games = const [];

  final List<JetLagGame> games;
  final String? errorMessage;

  bool get isSuccess => errorMessage == null && games.isNotEmpty;
}

/// Serializes and deserializes [JetLagGame] settings, regions, stations,
/// districts, preloaded landmarks, lobby rules, and round progress as
/// single shareable `.json` files.
class GameTransferService {
  static const String formatId = 'jetlag_hide_and_seek_game';
  static const int formatVersion = 2;

  /// Applies [options] to [game] without encoding to JSON (useful for previews).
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
      target = target.copyWith(districts: const []);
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

  /// Encodes [game] into JSON suitable for sharing or saving as a `.json` file.
  ///
  /// Provide [options] for granular control, or use the legacy
  /// [settingsAndStationsOnly] flag (kept for backwards compatibility).
  String encodeGame(
    JetLagGame game, {
    bool settingsAndStationsOnly = false,
    GameExportOptions? options,
  }) {
    final effectiveOptions = options ??
        GameExportOptions(setupTemplateOnly: settingsAndStationsOnly);
    final target = prepareForExport(game, options: effectiveOptions);
    final summary = GameTransferSummary.fromGame(target);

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
      'summary': summary.toJson(),
      'game': target.toJson(),
    };

    return effectiveOptions.prettyPrint
        ? const JsonEncoder.withIndent('  ').convert(payload)
        : jsonEncode(payload);
  }

  /// Inspects raw JSON text and returns a [GameTransferPreview] without mutating app state.
  GameTransferPreview inspectJson(String rawJson) {
    final trimmed = rawJson.trim();
    final sizeBytes = utf8.encode(trimmed).length;
    if (trimmed.isEmpty) {
      return const GameTransferPreview.invalid('JSON content is empty.');
    }

    int? version;
    DateTime? exportedAt;
    var isSetupTemplate = false;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map<String, dynamic>) {
        version = (decoded['version'] as num?)?.toInt();
        final rawDate = decoded['exportedAt'] as String?;
        if (rawDate != null) {
          exportedAt = DateTime.tryParse(rawDate);
        }
        isSetupTemplate = decoded['settingsOnly'] as bool? ?? false;
      }
    } catch (_) {
      // Handled with a clean error message by decodeGames below.
    }

    final parsed = decodeGames(trimmed, idGenerator: () => 'preview');
    if (!parsed.isSuccess) {
      return GameTransferPreview.invalid(
        parsed.errorMessage ?? 'Invalid game JSON.',
        sizeBytes: sizeBytes,
      );
    }

    final summaries =
        parsed.games.map(GameTransferSummary.fromGame).toList();
    if (!isSetupTemplate && summaries.every((s) => !s.hasRunProgress)) {
      isSetupTemplate = summaries.every((s) => !s.isSetupComplete);
    }

    return GameTransferPreview.valid(
      formatVersion: version,
      exportedAt: exportedAt,
      isSetupTemplate: isSetupTemplate,
      sizeBytes: sizeBytes,
      games: summaries,
    );
  }

  /// Reads and inspects a `.json` file on disk before importing.
  Future<GameTransferPreview> inspectFile(String filePath) async {
    try {
      final raw = await readJsonFromDeviceFile(filePath);
      return inspectJson(raw);
    } catch (e) {
      return GameTransferPreview.invalid('Could not read file: $e');
    }
  }

  /// Parses JSON text exported from this app (v1 or v2 wrapped envelope, raw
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

  /// Suggests a clean `.json` filename for [game].
  static String suggestedFileName(
    JetLagGame game, {
    bool setupTemplateOnly = false,
  }) {
    final slug = game.name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final safe = slug.isEmpty ? 'game' : slug;
    final suffix = setupTemplateOnly ? '_setup' : '';
    return 'jetlag_$safe$suffix.json';
  }

  /// Formats a byte count cleanly as B / KB / MB.
  static String formatByteSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    final kb = bytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
    return '${(kb / 1024).toStringAsFixed(2)} MB';
  }

  /// Saves [game] as a single `.json` file on disk.
  Future<GameExportResult> exportGameToFile(
    JetLagGame game, {
    bool settingsAndStationsOnly = false,
    GameExportOptions? options,
    String? customDirectoryOrPath,
  }) async {
    final effectiveOptions = options ??
        GameExportOptions(setupTemplateOnly: settingsAndStationsOnly);
    final jsonText = encodeGame(game, options: effectiveOptions);
    try {
      final savedPath = await saveJsonToDeviceFile(
        fileName: suggestedFileName(
          game,
          setupTemplateOnly: effectiveOptions.setupTemplateOnly,
        ),
        contents: jsonText,
        customDirectoryOrPath: customDirectoryOrPath,
      );
      return GameExportResult.success(
        filePath: savedPath,
        jsonText: jsonText,
      );
    } catch (e) {
      return GameExportResult.failure(
        errorMessage: '$e',
        jsonText: jsonText,
      );
    }
  }

  /// Reads a `.json` file from [filePath] and decodes the game(s).
  Future<GameImportResult> importGamesFromFile(
    String filePath, {
    required String Function() idGenerator,
  }) async {
    try {
      final raw = await readJsonFromDeviceFile(filePath);
      return decodeGames(raw, idGenerator: idGenerator);
    } catch (e) {
      return GameImportResult.failure('Could not read file: $e');
    }
  }

  /// Lists `.json` files in Downloads / Documents directories for quick import.
  Future<List<ExportedFileInfo>> listAvailableExportFiles() async {
    try {
      return await listJsonFilesInExportDirs().timeout(
        const Duration(seconds: 2),
        onTimeout: () => const [],
      );
    } catch (_) {
      return const [];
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
      stationsFetchedAt: game.stationsFetchedAt,
      districts: game.districts,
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
