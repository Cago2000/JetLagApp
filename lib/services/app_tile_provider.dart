import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;

import 'api_cache.dart';
import 'api_cache_store_stub.dart'
    if (dart.library.io) 'api_cache_store_io.dart';

/// Persistent bounded memory+disk cache for OpenStreetMap raster tiles.
///
/// Replaces `flutter_map`'s default 1 GB `BuiltInMapCachingProvider` with a
/// 90 MB LRU-pruned store inside `osm_tiles/` that honours a minimum 7-day
/// freshness window (in line with OSM's Tile Usage Policy) so previously
/// viewed map tiles load instantaneously offline in subway tunnels or poor
/// reception areas, and clears cleanly alongside API caches.
class AppMapCachingProvider implements MapCachingProvider {
  AppMapCachingProvider({
    ApiCache? cache,
    this.minFreshAge = const Duration(days: 7),
    this.maxFreshAge = const Duration(days: 14),
    DateTime Function()? now,
  })  : _cache = cache ??
            ApiCache(
              store: createApiCacheStore(subdirectory: 'osm_tiles'),
              ttl: const Duration(days: 30),
              maxMemoryBytes: 12 * 1024 * 1024,
              maxDiskBytes: 90 * 1024 * 1024,
            ),
        _now = now ?? DateTime.timestamp;

  /// App-wide tile cache shared across Map, Game Setup, and Hiding Zone screens.
  static final AppMapCachingProvider shared = AppMapCachingProvider();

  static const String osmUrlTemplate =
      'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
  static const String satelliteUrlTemplate =
      'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}';
  static const String userAgentPackageName = 'com.example.jetlag_app';

  final ApiCache _cache;
  final Duration minFreshAge;
  final Duration maxFreshAge;
  final DateTime Function() _now;

  @override
  bool get isSupported => true;

  @override
  Future<CachedMapTile?> getTile(String url) async {
    final entry = await _cache.get(url);
    if (entry == null || entry.bodyBytes.isEmpty) return null;
    final metadata = _decodeMetadata(entry);
    return (bytes: entry.bodyBytes, metadata: metadata);
  }

  @override
  Future<void> putTile({
    required String url,
    required CachedMapTileMetadata metadata,
    Uint8List? bytes,
  }) async {
    Uint8List? payload = bytes;
    if (payload == null) {
      // HTTP 304 Not Modified revalidation: refresh metadata on existing tile.
      final existing = await _cache.get(url);
      payload = existing?.bodyBytes;
    }
    if (payload == null || payload.isEmpty) return;

    final nowUtc = _now().toUtc();
    final minStale = nowUtc.add(minFreshAge);
    final maxStale = nowUtc.add(maxFreshAge);
    var effectiveStale = metadata.staleAt.toUtc();
    if (effectiveStale.isBefore(minStale)) effectiveStale = minStale;
    if (effectiveStale.isAfter(maxStale)) effectiveStale = maxStale;

    final metaJson = jsonEncode({
      's': effectiveStale.millisecondsSinceEpoch,
      if (metadata.lastModified != null)
        'm': metadata.lastModified!.toUtc().millisecondsSinceEpoch,
      if (metadata.etag != null) 'e': metadata.etag,
    });
    await _cache.put(url, payload, contentType: metaJson);
  }

  Future<void> clearAll() => _cache.clearAll();

  Future<int> diskBytes() => _cache.diskBytes();

  int get memoryBytes => _cache.memoryBytes;

  CachedMapTileMetadata _decodeMetadata(CachedApiResponse entry) {
    final raw = entry.contentType;
    if (raw != null && raw.startsWith('{')) {
      try {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        final staleMs = decoded['s'];
        if (staleMs is int) {
          final lastModMs = decoded['m'];
          return CachedMapTileMetadata(
            staleAt: DateTime.fromMillisecondsSinceEpoch(staleMs, isUtc: true),
            lastModified: lastModMs is int
                ? DateTime.fromMillisecondsSinceEpoch(lastModMs, isUtc: true)
                : null,
            etag: decoded['e'] as String?,
          );
        }
      } catch (_) {}
    }
    return CachedMapTileMetadata(
      staleAt: entry.storedAt.toUtc().add(minFreshAge),
      lastModified: null,
      etag: null,
    );
  }
}

/// Builds a [NetworkTileProvider] backed by [AppMapCachingProvider.shared]
/// with request cancellation for fast pan/zoom savings.
TileProvider createAppMapTileProvider({
  MapCachingProvider? cachingProvider,
  http.Client? httpClient,
}) =>
    NetworkTileProvider(
      cachingProvider: cachingProvider ?? AppMapCachingProvider.shared,
      httpClient: httpClient,
      abortObsoleteRequests: true,
    );

/// Returns the combined disk bytes used by API responses and cached OSM tiles.
Future<int> totalOfflineCacheBytes({
  ApiCache? apiCache,
  AppMapCachingProvider? tileCache,
}) async {
  final results = await (
    (apiCache ?? ApiCache.shared).diskBytes(),
    (tileCache ?? AppMapCachingProvider.shared).diskBytes(),
  ).wait;
  return results.$1 + results.$2;
}

/// Human-friendly byte formatter (e.g. `0 B`, `420 KB`, `12.4 MB`).
String formatByteCount(int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024.0;
  if (kb < 1024.0) return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
  final mb = kb / 1024.0;
  if (mb < 1024.0) return '${mb.toStringAsFixed(1)} MB';
  final gb = mb / 1024.0;
  return '${gb.toStringAsFixed(2)} GB';
}
