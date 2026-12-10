import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/game_models.dart';

/// Persists saved Jet Lag games and the active game ID locally.
class GameStorageService {
  static const String _gamesKey = 'jetlag_saved_games_v1';
  static const String _activeGameIdKey = 'jetlag_active_game_id_v1';
  static const String _defaultRelayUrlKey = 'jetlag_default_relay_url_v1';

  Future<String?> loadDefaultRelayUrl() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_defaultRelayUrlKey)?.trim();
    if (raw == null || raw.isEmpty) return null;
    return raw;
  }

  Future<void> saveDefaultRelayUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    final clean = url.trim();
    if (clean.isEmpty) {
      await prefs.remove(_defaultRelayUrlKey);
    } else {
      await prefs.setString(_defaultRelayUrlKey, clean);
    }
  }

  Future<({List<JetLagGame> games, String? activeGameId})> loadAll() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_gamesKey);
    final activeId = prefs.getString(_activeGameIdKey);

    if (raw == null || raw.isEmpty) {
      return (games: <JetLagGame>[], activeGameId: null);
    }

    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      final games = decoded
          .map((e) => JetLagGame.fromJson(e as Map<String, dynamic>))
          .toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return (games: games, activeGameId: activeId);
    } catch (_) {
      return (games: <JetLagGame>[], activeGameId: null);
    }
  }

  Future<void> saveAll(List<JetLagGame> games, String activeGameId) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(games.map((g) => g.toJson()).toList());
    await prefs.setString(_gamesKey, encoded);
    await prefs.setString(_activeGameIdKey, activeGameId);
  }
}
