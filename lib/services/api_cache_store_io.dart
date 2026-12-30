import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'api_cache.dart';

ApiCacheStore? createApiCacheStore({String subdirectory = 'api_cache'}) =>
    _FileApiCacheStore(subdirectory: subdirectory);

/// Stores each cached response as one file inside the app cache directory.
///
/// Every operation swallows I/O and plugin errors (e.g. in unit tests where
/// `path_provider` is unavailable) so the cache silently degrades to
/// memory-only instead of breaking API calls.
class _FileApiCacheStore implements ApiCacheStore {
  _FileApiCacheStore({required this.subdirectory});

  final String subdirectory;
  Future<Directory?>? _dirFuture;

  Future<Directory?> _dir() {
    return _dirFuture ??= () async {
      try {
        final base = await getApplicationCacheDirectory();
        final dir = Directory(p.join(base.path, subdirectory));
        if (!await dir.exists()) await dir.create(recursive: true);
        return dir;
      } catch (_) {
        return null;
      }
    }();
  }

  @override
  Future<Uint8List?> read(String name) async {
    try {
      final dir = await _dir();
      if (dir == null) return null;
      final file = File(p.join(dir.path, name));
      if (!await file.exists()) return null;
      return await file.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String name, Uint8List data) async {
    try {
      final dir = await _dir();
      if (dir == null) return;
      final target = File(p.join(dir.path, name));
      final tmp = File('${target.path}.tmp');
      await tmp.writeAsBytes(data, flush: true);
      await tmp.rename(target.path);
    } catch (_) {
      // Ignore: cache is best-effort.
    }
  }

  @override
  Future<void> delete(String name) async {
    try {
      final dir = await _dir();
      if (dir == null) return;
      final file = File(p.join(dir.path, name));
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  @override
  Future<void> clearAll() async {
    try {
      final dir = await _dir();
      if (dir == null) return;
      await for (final e in dir.list()) {
        if (e is File) {
          try {
            await e.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  @override
  Future<void> prune({required int maxBytes}) async {
    try {
      final dir = await _dir();
      if (dir == null) return;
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
        try {
          await e.file.delete();
          total -= e.size;
        } catch (_) {}
      }
    } catch (_) {}
  }

  @override
  Future<int> totalBytes() async {
    try {
      final dir = await _dir();
      if (dir == null || !await dir.exists()) return 0;
      var total = 0;
      await for (final e in dir.list()) {
        if (e is! File) continue;
        final stat = await e.stat();
        total += stat.size;
      }
      return total;
    } catch (_) {
      return 0;
    }
  }
}
