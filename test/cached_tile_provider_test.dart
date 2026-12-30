import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_app/services/api_cache.dart';
import 'package:jetlag_app/services/app_tile_provider.dart';
import 'package:jetlag_app/widgets/app_osm_tile_layer.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

class _TempDirStore implements ApiCacheStore {
  _TempDirStore(this.dir);

  final Directory dir;

  @override
  Future<Uint8List?> read(String name) async {
    final f = File(p.join(dir.path, name));
    if (!await f.exists()) return null;
    return f.readAsBytes();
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
    final f = File(p.join(dir.path, name));
    if (await f.exists()) await f.delete();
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
  group('AppMapCachingProvider', () {
    test('persists tiles on disk, enforces 7-14d freshness bounds, supports 304 refresh, and reports/clears bytes',
        () async {
      final tempDir = await Directory.systemTemp.createTemp('jetlag_tiles_');
      try {
        final store = _TempDirStore(tempDir);
        final fixedNow = DateTime.utc(2026, 6, 1, 12, 0);
        final provider1 = AppMapCachingProvider(
          cache: ApiCache(store: store, now: () => fixedNow),
          now: () => fixedNow,
        );

        const url = 'https://tile.openstreetmap.org/12/2127/1361.png';
        final pngBytes = TileProvider.transparentImage;

        // Short server staleAt (1 hour) is clamped up to minFreshAge (7 days)
        await provider1.putTile(
          url: url,
          bytes: pngBytes,
          metadata: CachedMapTileMetadata(
            staleAt: fixedNow.add(const Duration(hours: 1)),
            lastModified: DateTime.utc(2026, 5, 30),
            etag: '"v1"',
          ),
        );

        // Fresh provider backed by the same directory reads from disk
        final provider2 = AppMapCachingProvider(
          cache: ApiCache(store: store, now: () => fixedNow),
          now: () => fixedNow,
        );
        final hit = await provider2.getTile(url);
        expect(hit, isNotNull);
        expect(hit!.bytes, pngBytes);
        expect(hit.metadata.etag, '"v1"');
        expect(hit.metadata.staleAt, fixedNow.add(const Duration(days: 7)));

        // Excessive server staleAt (90 days) is capped at maxFreshAge (14 days)
        const url2 = 'https://tile.openstreetmap.org/12/2128/1361.png';
        await provider2.putTile(
          url: url2,
          bytes: pngBytes,
          metadata: CachedMapTileMetadata(
            staleAt: fixedNow.add(const Duration(days: 90)),
            lastModified: null,
            etag: '"v2"',
          ),
        );
        final hit2 = await provider2.getTile(url2);
        expect(hit2!.metadata.staleAt, fixedNow.add(const Duration(days: 14)));

        // HTTP 304 revalidation (bytes: null) preserves cached bytes and updates etag
        await provider2.putTile(
          url: url,
          bytes: null,
          metadata: CachedMapTileMetadata(
            staleAt: fixedNow.add(const Duration(days: 10)),
            lastModified: null,
            etag: '"v1-refreshed"',
          ),
        );
        final refreshed = await provider2.getTile(url);
        expect(refreshed, isNotNull);
        expect(refreshed!.bytes, pngBytes);
        expect(refreshed.metadata.etag, '"v1-refreshed"');
        expect(
          refreshed.metadata.staleAt,
          fixedNow.add(const Duration(days: 10)),
        );

        // Disk bytes reporting and clearAll
        expect(await provider2.diskBytes(), greaterThan(0));
        await provider2.clearAll();
        expect(await provider2.diskBytes(), 0);
        expect(await provider2.getTile(url), isNull);
      } finally {
        await tempDir.delete(recursive: true);
      }
    });

    test('formatByteCount formats sizes cleanly', () {
      expect(formatByteCount(0), '0 B');
      expect(formatByteCount(512), '512 B');
      expect(formatByteCount(1536), '1.5 KB');
      expect(formatByteCount(420 * 1024), '420 KB');
      expect(formatByteCount(12 * 1024 * 1024 + 400 * 1024), '12.4 MB');
    });

    testWidgets('AppOsmTileLayer mounts inside FlutterMap and disposes cleanly',
        (WidgetTester tester) async {
      final cacheProvider = AppMapCachingProvider(cache: ApiCache());
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 300,
              child: FlutterMap(
                options: const MapOptions(
                  initialCenter: LatLng(51.4556, 7.0116),
                  initialZoom: 12,
                ),
                children: [
                  AppOsmTileLayer(cachingProvider: cacheProvider),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(TileLayer), findsOneWidget);

      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await tester.pump();
    });
  });
}
