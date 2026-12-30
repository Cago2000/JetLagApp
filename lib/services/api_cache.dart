import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'api_cache_store_stub.dart'
    if (dart.library.io) 'api_cache_store_io.dart';

/// Persistent byte storage backing [ApiCache] (one blob per cache entry).
abstract class ApiCacheStore {
  Future<Uint8List?> read(String name);
  Future<void> write(String name, Uint8List data);
  Future<void> delete(String name);
  Future<void> clearAll();
  Future<void> prune({required int maxBytes});
  Future<int> totalBytes();
}

/// A cached successful HTTP response.
class CachedApiResponse {
  const CachedApiResponse({
    required this.bodyBytes,
    required this.storedAt,
    this.contentType,
  });

  final Uint8List bodyBytes;
  final DateTime storedAt;
  final String? contentType;
}

/// Two-level (memory + disk) cache for read-only third-party API responses
/// (Nominatim, Overpass, elevation tiles, Open-Meteo).
///
/// Entries expire after [ttl]. The disk store is best-effort: when it is not
/// available the cache works purely in memory.
class ApiCache {
  ApiCache({
    this._store,
    this.ttl = const Duration(days: 30),
    this.maxMemoryBytes = 24 * 1024 * 1024,
    this.maxDiskBytes = 150 * 1024 * 1024,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// App-wide cache shared by all default-constructed API services.
  static final ApiCache shared = ApiCache(store: createApiCacheStore());

  final Duration ttl;
  final int maxMemoryBytes;
  final int maxDiskBytes;
  final ApiCacheStore? _store;
  final DateTime Function() _now;

  final LinkedHashMap<String, CachedApiResponse> _memory =
      LinkedHashMap<String, CachedApiResponse>();
  int _memoryBytes = 0;
  bool _pruned = false;

  Future<CachedApiResponse?> get(String key) async {
    final mem = _memory.remove(key);
    if (mem != null) {
      if (_isFresh(mem)) {
        _memory[key] = mem; // refresh LRU position
        return mem;
      }
      _memoryBytes -= mem.bodyBytes.length;
    }

    final store = _store;
    if (store == null) return null;
    final name = _fileName(key);
    final raw = await store.read(name);
    if (raw == null) return null;
    final decoded = _decode(raw, key);
    if (decoded == null || !_isFresh(decoded)) {
      unawaited(store.delete(name));
      return null;
    }
    _remember(key, decoded);
    return decoded;
  }

  Future<void> put(
    String key,
    Uint8List bodyBytes, {
    String? contentType,
  }) async {
    final entry = CachedApiResponse(
      bodyBytes: bodyBytes,
      storedAt: _now(),
      contentType: contentType,
    );
    _remember(key, entry);

    final store = _store;
    if (store == null) return;
    await store.write(_fileName(key), _encode(key, entry));
    if (!_pruned) {
      _pruned = true;
      unawaited(store.prune(maxBytes: maxDiskBytes));
    }
  }

  bool _isFresh(CachedApiResponse e) => _now().difference(e.storedAt) < ttl;

  int get memoryBytes => _memoryBytes;

  Future<int> diskBytes() => _store?.totalBytes() ?? Future.value(0);

  Future<void> clearAll() async {
    _memory.clear();
    _memoryBytes = 0;
    await _store?.clearAll();
  }

  void _remember(String key, CachedApiResponse entry) {
    final old = _memory.remove(key);
    if (old != null) _memoryBytes -= old.bodyBytes.length;
    if (entry.bodyBytes.length > maxMemoryBytes) return;
    _memory[key] = entry;
    _memoryBytes += entry.bodyBytes.length;
    while (_memoryBytes > maxMemoryBytes && _memory.isNotEmpty) {
      final oldestKey = _memory.keys.first;
      _memoryBytes -= _memory.remove(oldestKey)!.bodyBytes.length;
    }
  }

  /// File name derived from two independent 32-bit FNV-1a hashes of [key].
  static String _fileName(String key) {
    var h1 = 0x811c9dc5;
    var h2 = 0x01000193;
    for (final unit in utf8.encode(key)) {
      h1 = ((h1 ^ unit) * 0x01000193) & 0xFFFFFFFF;
      h2 = ((h2 ^ unit) * 0x85ebca6b) & 0xFFFFFFFF;
      h2 = (h2 ^ (h2 >> 13)) & 0xFFFFFFFF;
    }
    return '${h1.toRadixString(16).padLeft(8, '0')}'
        '${h2.toRadixString(16).padLeft(8, '0')}.bin';
  }

  static Uint8List _encode(String key, CachedApiResponse e) {
    final header = utf8.encode(
      jsonEncode({
        'k': key,
        't': e.storedAt.millisecondsSinceEpoch,
        'c': e.contentType,
      }),
    );
    final out = BytesBuilder(copy: false)
      ..add(
        Uint8List(4)..buffer.asByteData().setUint32(0, header.length),
      )
      ..add(header)
      ..add(e.bodyBytes);
    return out.toBytes();
  }

  static CachedApiResponse? _decode(Uint8List raw, String expectedKey) {
    try {
      if (raw.length < 4) return null;
      final headerLen = raw.buffer.asByteData(raw.offsetInBytes).getUint32(0);
      if (raw.length < 4 + headerLen) return null;
      final header = jsonDecode(
        utf8.decode(Uint8List.sublistView(raw, 4, 4 + headerLen)),
      ) as Map<String, dynamic>;
      if (header['k'] != expectedKey) return null; // hash collision
      return CachedApiResponse(
        bodyBytes: Uint8List.sublistView(raw, 4 + headerLen),
        storedAt: DateTime.fromMillisecondsSinceEpoch(header['t'] as int),
        contentType: header['c'] as String?,
      );
    } catch (_) {
      return null;
    }
  }
}

/// [http.Client] decorator that serves repeated identical GET/POST requests
/// from [ApiCache] and skips the network entirely on a cache hit.
///
/// Only successful (HTTP 200) responses that look like valid data are stored;
/// error pages, rate-limit replies, Overpass runtime-error remarks and empty
/// result sets are never cached so they are retried next time.
class CachingHttpClient extends http.BaseClient {
  CachingHttpClient(this._inner, {ApiCache? cache})
      : _cache = cache ?? ApiCache.shared;

  final http.Client _inner;
  final ApiCache _cache;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request is! http.Request ||
        (request.method != 'GET' && request.method != 'POST')) {
      return _inner.send(request);
    }

    final key = '${request.method} ${request.url} ${request.body}';
    final hit = await _cache.get(key);
    if (hit != null) {
      return http.StreamedResponse(
        Stream<List<int>>.value(hit.bodyBytes),
        200,
        contentLength: hit.bodyBytes.length,
        request: request,
        headers: {
          if (hit.contentType != null) 'content-type': hit.contentType!,
          'x-api-cache': 'hit',
        },
      );
    }

    final response = await _inner.send(request);
    final bytes = await response.stream.toBytes();
    final contentType = response.headers['content-type'];
    if (response.statusCode == 200 && isCacheableBody(bytes, contentType)) {
      unawaited(_cache.put(key, bytes, contentType: contentType));
    }
    return http.StreamedResponse(
      Stream<List<int>>.value(bytes),
      response.statusCode,
      contentLength: bytes.length,
      request: response.request,
      headers: response.headers,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
    );
  }

  @override
  void close() => _inner.close();

  /// Whether a 200 response body is real data worth caching.
  static bool isCacheableBody(Uint8List bytes, String? contentType) {
    if (bytes.isEmpty) return false;
    final type = (contentType ?? '').toLowerCase();
    final isText = type.contains('json') ||
        type.contains('xml') ||
        type.contains('html') ||
        type.contains('text');
    if (!isText) return true; // binary payloads (e.g. PNG elevation tiles)

    final text = utf8.decode(bytes, allowMalformed: true).trimLeft();
    if (text.isEmpty || text.startsWith('<')) return false;
    if (text.startsWith('{')) {
      if (text.contains('"remark"')) return false;
      if (text.startsWith('{"error"')) return false;
      if (bytes.length < 4096) {
        try {
          final decoded = jsonDecode(text);
          if (decoded is Map<String, dynamic>) {
            final elements = decoded['elements'];
            if (elements is List && elements.isEmpty) return false;
            if (decoded.containsKey('error')) return false;
          }
        } catch (_) {
          return false;
        }
      }
    }
    return true;
  }
}
