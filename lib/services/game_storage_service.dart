import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/cached_region_models.dart';
import '../models/game_models.dart';

/// Persists saved Jet Lag games and the active game ID locally.
class GameStorageService {
  static const String _gamesKey = 'jetlag_saved_games_v1';
  static const String _activeGameIdKey = 'jetlag_active_game_id_v1';
  static const String _defaultRelayUrlKey = 'jetlag_default_relay_url_v1';
  static const String _defaultPlayerNameKey = 'jetlag_default_player_name_v1';
  static const String _themeModeKey = 'jetlag_theme_mode_v1';
  static const String _recentRegionSearchesKey =
      'jetlag_recent_region_searches_v1';
  static const String _seenSeekerCurseIdsKey =
      'jetlag_seen_seeker_curse_ids_v1';
  static const String _seenClearedCurseIdsKey =
      'jetlag_seen_cleared_curse_ids_v1';
  static const String _seenEndgameEventIdsKey =
      'jetlag_seen_endgame_event_ids_v1';
  static const String _seenQuestionPopupIdsKey =
      'jetlag_seen_question_popup_ids_v1';
  static const String _cachedRegionsKey = 'jetlag_cached_regions_v1';
  static const String _backgroundGpsEnabledKey =
      'jetlag_background_gps_enabled_v1';
  static const String _gpsTrackingModeKey = 'jetlag_gps_tracking_mode_v1';

  Future<Set<String>> _loadIdSet(String key) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(key);
    if (raw == null || raw.isEmpty) return <String>{};
    return raw.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet();
  }

  Future<void> _saveIdSet(String key, Set<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    final list = ids.where((e) => e.trim().isNotEmpty).toList();
    final trimmed =
        list.length > 200 ? list.sublist(list.length - 200) : list;
    await prefs.setStringList(key, trimmed);
  }

  Future<Set<String>> loadSeenSeekerCurseIds() =>
      _loadIdSet(_seenSeekerCurseIdsKey);

  Future<void> saveSeenSeekerCurseIds(Set<String> ids) =>
      _saveIdSet(_seenSeekerCurseIdsKey, ids);

  Future<Set<String>> loadSeenClearedCurseIds() =>
      _loadIdSet(_seenClearedCurseIdsKey);

  Future<void> saveSeenClearedCurseIds(Set<String> ids) =>
      _saveIdSet(_seenClearedCurseIdsKey, ids);

  Future<Set<String>> loadSeenEndgameEventIds() =>
      _loadIdSet(_seenEndgameEventIdsKey);

  Future<void> saveSeenEndgameEventIds(Set<String> ids) =>
      _saveIdSet(_seenEndgameEventIdsKey, ids);

  Future<Set<String>> loadSeenQuestionPopupIds() =>
      _loadIdSet(_seenQuestionPopupIdsKey);

  Future<void> saveSeenQuestionPopupIds(Set<String> ids) =>
      _saveIdSet(_seenQuestionPopupIdsKey, ids);

  Future<List<String>> loadRecentRegionSearches() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_recentRegionSearchesKey);
    if (raw == null || raw.isEmpty) return const [];
    return raw
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .take(7)
        .toList();
  }

  Future<void> saveRecentRegionSearches(List<String> cities) async {
    final prefs = await SharedPreferences.getInstance();
    final clean = cities
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .take(7)
        .toList();
    await prefs.setStringList(_recentRegionSearchesKey, clean);
  }

  Future<List<CachedRegionData>> loadCachedRegions() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_cachedRegionsKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      final regions = <CachedRegionData>[];
      for (final entry in decoded) {
        if (entry is! Map<String, dynamic>) continue;
        try {
          final parsed = CachedRegionData.fromJson(entry);
          if (parsed.id.isNotEmpty) {
            regions.add(parsed);
          }
        } catch (_) {
          // Skip a single malformed cached region instead of losing all regions.
        }
      }
      regions.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return regions;
    } catch (_) {
      return const [];
    }
  }

  Future<void> _regionsSaveQueue = Future<void>.value();

  final Map<String, ({CachedRegionData ref, int updatedAtUs, String jsonChunk})>
      _serializedRegionCache = {};

  String _encodeRegionCached(CachedRegionData r) {
    final tsUs = r.updatedAt.microsecondsSinceEpoch;
    final cached = _serializedRegionCache[r.id];
    if (cached != null &&
        identical(cached.ref, r) &&
        cached.updatedAtUs == tsUs) {
      return cached.jsonChunk;
    }
    final encoded = jsonEncode(r.toJson());
    _serializedRegionCache[r.id] = (
      ref: r,
      updatedAtUs: tsUs,
      jsonChunk: encoded,
    );
    return encoded;
  }

  Future<void> saveCachedRegions(List<CachedRegionData> regions) {
    final snapshot = List<CachedRegionData>.of(regions);
    final next = _regionsSaveQueue.catchError((_) {}).then((_) async {
      final prefs = await SharedPreferences.getInstance();
      final activeIds = {for (final r in snapshot) r.id};
      _serializedRegionCache.removeWhere((id, _) => !activeIds.contains(id));
      final encoded = '[${snapshot.map(_encodeRegionCached).join(',')}]';
      await prefs.setString(_cachedRegionsKey, encoded);
    });
    _regionsSaveQueue = next;
    return next;
  }

  Future<GpsTrackingMode> loadGpsTrackingMode() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_gpsTrackingModeKey)?.trim();
    if (raw != null && raw.isNotEmpty) {
      return GpsTrackingMode.values.firstWhere(
        (m) => m.name == raw,
        orElse: () => GpsTrackingMode.off,
      );
    }
    return (await loadBackgroundGpsEnabled())
        ? GpsTrackingMode.background
        : GpsTrackingMode.off;
  }

  Future<void> saveGpsTrackingMode(GpsTrackingMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_gpsTrackingModeKey, mode.name);
    await prefs.setBool(
      _backgroundGpsEnabledKey,
      mode == GpsTrackingMode.background,
    );
  }

  Future<bool> loadBackgroundGpsEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_backgroundGpsEnabledKey) ?? false;
  }

  Future<void> saveBackgroundGpsEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_backgroundGpsEnabledKey, enabled);
  }

  Future<AppThemeMode> loadThemeMode() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_themeModeKey)?.trim();
    if (raw == null || raw.isEmpty) return AppThemeMode.jetLag;
    return AppThemeMode.values.firstWhere(
      (m) => m.name == raw,
      orElse: () => AppThemeMode.jetLag,
    );
  }

  Future<void> saveThemeMode(AppThemeMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_themeModeKey, mode.name);
  }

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

  Future<String?> loadDefaultPlayerName() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_defaultPlayerNameKey)?.trim();
    if (raw == null || raw.isEmpty) return null;
    return raw;
  }

  Future<void> saveDefaultPlayerName(String name) async {
    final prefs = await SharedPreferences.getInstance();
    final clean = name.trim();
    if (clean.isEmpty) {
      await prefs.remove(_defaultPlayerNameKey);
    } else {
      await prefs.setString(_defaultPlayerNameKey, clean);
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
      final games = <JetLagGame>[];
      for (final entry in decoded) {
        if (entry is! Map<String, dynamic>) continue;
        try {
          games.add(JetLagGame.fromJson(entry));
        } catch (_) {
          // Skip a single malformed saved game instead of wiping all lobbies.
        }
      }
      games.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return (games: games, activeGameId: activeId);
    } catch (_) {
      return (games: <JetLagGame>[], activeGameId: null);
    }
  }

  Future<void> _gamesSaveQueue = Future<void>.value();

  final Map<String, ({JetLagGame ref, int updatedAtUs, String jsonChunk})>
      _serializedGameCache = {};

  String _encodeGameCached(JetLagGame g) {
    final tsUs = g.updatedAt.microsecondsSinceEpoch;
    final cached = _serializedGameCache[g.id];
    if (cached != null &&
        identical(cached.ref, g) &&
        cached.updatedAtUs == tsUs) {
      return cached.jsonChunk;
    }
    final encoded = jsonEncode(g.toJson());
    _serializedGameCache[g.id] = (
      ref: g,
      updatedAtUs: tsUs,
      jsonChunk: encoded,
    );
    return encoded;
  }

  Future<void> saveAll(List<JetLagGame> games, String activeGameId) {
    final snapshot = List<JetLagGame>.of(games);
    final next = _gamesSaveQueue.catchError((_) {}).then((_) async {
      final prefs = await SharedPreferences.getInstance();
      final activeIds = {for (final g in snapshot) g.id};
      _serializedGameCache.removeWhere((id, _) => !activeIds.contains(id));
      final encoded = '[${snapshot.map(_encodeGameCached).join(',')}]';
      await prefs.setString(_gamesKey, encoded);
      await prefs.setString(_activeGameIdKey, activeGameId);
    });
    _gamesSaveQueue = next;
    return next;
  }
}
