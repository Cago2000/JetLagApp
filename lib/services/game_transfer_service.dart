import 'dart:convert';

import '../models/game_models.dart';
import 'game_file_io_stub.dart'
    if (dart.library.io) 'game_file_io_io.dart';

export 'game_file_io_stub.dart'
    if (dart.library.io) 'game_file_io_io.dart' show ExportedFileInfo;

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

/// Serializes and deserializes [JetLagGame] settings, regions, stations, and progress
/// as single shareable `.json` files.
class GameTransferService {
  static const String formatId = 'jetlag_hide_and_seek_game';
  static const int formatVersion = 1;

  /// Encodes [game] into formatted JSON suitable for sharing or saving as a `.json` file.
  ///
  /// When [settingsAndStationsOnly] is `true`, active questions, cards, timers,
  /// and hiding-station progress are reset while keeping scale, role, regions,
  /// and train stations intact.
  String encodeGame(
    JetLagGame game, {
    bool settingsAndStationsOnly = false,
  }) {
    final target = settingsAndStationsOnly
        ? _stripRunProgressForSharing(game)
        : game;

    final payload = {
      'format': formatId,
      'version': formatVersion,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'settingsOnly': settingsAndStationsOnly,
      'game': target.toJson(),
    };

    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// Parses JSON text exported from this app (wrapped envelope, raw game object, or list).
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
  static String suggestedFileName(JetLagGame game) {
    final slug = game.name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final safe = slug.isEmpty ? 'game' : slug;
    return 'jetlag_$safe.json';
  }

  /// Saves [game] as a single `.json` file on disk.
  Future<GameExportResult> exportGameToFile(
    JetLagGame game, {
    bool settingsAndStationsOnly = false,
    String? customDirectoryOrPath,
  }) async {
    final jsonText = encodeGame(
      game,
      settingsAndStationsOnly: settingsAndStationsOnly,
    );
    try {
      final savedPath = await saveJsonToDeviceFile(
        fileName: suggestedFileName(game),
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

  static JetLagGame _stripRunProgressForSharing(JetLagGame game) {
    final hidingSeconds = game.size.hidingPeriodMinutes * 60;
    return JetLagGame(
      id: game.id,
      name: game.name,
      updatedAt: DateTime.now(),
      size: game.size,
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
      cachedLandmarks: game.cachedLandmarks,
      lobby: game.lobby.copyWith(
        isHost: false,
        clearSeekerGps: true,
        clearHiderGps: true,
      ),
      isSetupComplete: false,
    );
  }
}
