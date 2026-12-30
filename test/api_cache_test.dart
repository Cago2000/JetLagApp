import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jetlag_app/services/api_cache.dart';
import 'package:path/path.dart' as p;

class _TempDirApiCacheStore implements ApiCacheStore {
  _TempDirApiCacheStore(this.dir);

  final Directory dir;

  @override
  Future<Uint8List?> read(String name) async {
    final file = File(p.join(dir.path, name));
    if (!await file.exists()) return null;
    return file.readAsBytes();
  }

  @override
  Future<void> write(String name, Uint8List data) async {
    final target = File(p.join(dir.path, name));
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsBytes(data, flush: true);
    await tmp.rename(target.path);
  }

  @override
  Future<void> delete(String name) async {
    final file = File(p.join(dir.path, name));
    if (await file.exists()) await file.delete();
  }

  @override
  Future<void> clearAll() async {
    await for (final e in dir.list()) {
      if (e is File) await e.delete();
    }
  }

  @override
  Future<void> prune({required int maxBytes}) async {
    final entries = <({File file, int size, DateTime modified})>[];
    var total = 0;
    await for (final e in dir.list()) {
      if (e is! File) continue;
      final stat = await e.stat();
      entries.add((file: e, size: stat.size, modified: stat.modified));
      total += stat.size;
    }
    if (total <= maxBytes) return;
    entries.sort((a, b) => a.modified.compareTo(b.modified));
    for (final e in entries) {
      if (total <= maxBytes) break;
      await e.file.delete();
      total -= e.size;
    }
  }

  @override
  Future<int> totalBytes() async {
    var total = 0;
    await for (final e in dir.list()) {
      if (e is! File) continue;
      final stat = await e.stat();
      total += stat.size;
    }
    return total;
  }
}

void main() {
  group('CachingHttpClient', () {
    test('serves repeated identical requests from cache', () async {
      var calls = 0;
      final inner = MockClient((req) async {
        calls++;
        return http.Response(
          jsonEncode({
            'elements': [
              {'type': 'node', 'id': 1, 'lat': 1.0, 'lon': 2.0},
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final client = CachingHttpClient(inner, cache: ApiCache());
      final uri = Uri.parse('https://example.com/api?data=abc');

      final first = await client.get(uri);
      final second = await client.get(uri);
      expect(calls, 1);
      expect(second.body, first.body);
      expect(second.headers['x-api-cache'], 'hit');

      await client.get(Uri.parse('https://example.com/api?data=other'));
      expect(calls, 2);
    });

    test('does not cache errors, remarks or empty result sets', () async {
      var calls = 0;
      final bodies = <http.Response>[
        http.Response('busy', 429),
        http.Response(
          '{"elements":[{"id":1}],"remark":"runtime error: timeout"}',
          200,
          headers: {'content-type': 'application/json'},
        ),
        http.Response(
          '{"elements":[]}',
          200,
          headers: {'content-type': 'application/json'},
        ),
      ];
      final inner = MockClient((req) async => bodies[calls++]);
      final client = CachingHttpClient(inner, cache: ApiCache());
      final uri = Uri.parse('https://example.com/api');

      for (var i = 0; i < bodies.length; i++) {
        await client.get(uri);
      }
      expect(calls, 3);
    });

    test('caches POST requests per body and expires after ttl', () async {
      var calls = 0;
      var now = DateTime(2026, 1, 1);
      final cache = ApiCache(
        ttl: const Duration(days: 1),
        now: () => now,
      );
      final inner = MockClient((req) async {
        calls++;
        return http.Response(
          '[{"lat":"1","lon":"2"}]',
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final client = CachingHttpClient(inner, cache: cache);
      final uri = Uri.parse('https://example.com/post');

      await client.post(uri, body: 'data=a');
      await client.post(uri, body: 'data=a');
      expect(calls, 1);
      await client.post(uri, body: 'data=b');
      expect(calls, 2);

      now = now.add(const Duration(days: 2));
      await client.post(uri, body: 'data=a');
      expect(calls, 3);
    });
  });

  group('ApiCache disk store, LRU eviction & corruption recovery', () {
    test('persists across cache instances, prunes disk quota, and recovers from corrupt blobs',
        () async {
      final tempDir = await Directory.systemTemp.createTemp('jetlag_api_cache_');
      try {
        final store = _TempDirApiCacheStore(tempDir);
        final cache1 = ApiCache(
          store: store,
          maxMemoryBytes: 64,
          maxDiskBytes: 512,
        );

        await cache1.put('k1', Uint8List.fromList(List<int>.filled(40, 65)),
            contentType: 'application/json');
        await cache1.put('k2', Uint8List.fromList(List<int>.filled(40, 66)),
            contentType: 'application/json');

        // Fresh ApiCache instance backed by the same disk directory reads persisted values
        final cache2 = ApiCache(store: store);
        final read1 = await cache2.get('k1');
        final read2 = await cache2.get('k2');
        expect(read1, isNotNull);
        expect(read1!.bodyBytes.length, 40);
        expect(read2, isNotNull);
        expect(read2!.bodyBytes.first, 66);

        // Corrupt a stored file on disk -> cache recovers cleanly without throwing
        final files = await tempDir.list().where((e) => e is File).toList();
        expect(files, isNotEmpty);
        await (files.first as File).writeAsBytes(Uint8List.fromList([0, 0, 99, 1]));
        final cache3 = ApiCache(store: store);
        final r1 = await cache3.get('k1');
        final r2 = await cache3.get('k2');
        expect(r1 == null || r2 == null, isTrue);

        // Prune enforces disk byte budget
        await cache3.put('big1', Uint8List.fromList(List<int>.filled(200, 1)));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await cache3.put('big2', Uint8List.fromList(List<int>.filled(200, 2)));
        await store.prune(maxBytes: 250);
        final remaining = await tempDir.list().where((e) => e is File).toList();
        expect(remaining.length, lessThanOrEqualTo(1));
      } finally {
        await tempDir.delete(recursive: true);
      }
    });
  });
}
