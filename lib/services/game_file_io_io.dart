import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class ExportedFileInfo {
  const ExportedFileInfo({
    required this.path,
    required this.name,
    required this.modifiedAt,
    this.sizeBytes = 0,
  });

  final String path;
  final String name;
  final DateTime modifiedAt;
  final int sizeBytes;
}

Future<Directory> _resolveExportDirectory() async {
  try {
    final downloads = await getDownloadsDirectory();
    if (downloads != null && await downloads.exists()) {
      return downloads;
    }
  } catch (_) {
    // Fall back to application documents directory
  }
  return getApplicationDocumentsDirectory();
}

Future<String> saveJsonToDeviceFile({
  required String fileName,
  required String contents,
  String? customDirectoryOrPath,
}) async {
  late final File targetFile;
  final trimmedCustom = customDirectoryOrPath?.trim();
  if (trimmedCustom != null && trimmedCustom.isNotEmpty) {
    if (trimmedCustom.toLowerCase().endsWith('.json')) {
      targetFile = File(trimmedCustom);
    } else {
      targetFile = File(p.join(trimmedCustom, fileName));
    }
  } else {
    final dir = await _resolveExportDirectory();
    targetFile = File(p.join(dir.path, fileName));
  }

  await targetFile.parent.create(recursive: true);
  await targetFile.writeAsString(contents, flush: true);
  return targetFile.path;
}

Future<String> readJsonFromDeviceFile(String filePath) async {
  final file = File(filePath.trim());
  if (!await file.exists()) {
    throw FileSystemException('File not found', file.path);
  }
  return file.readAsString();
}

Future<List<ExportedFileInfo>> listJsonFilesInExportDirs() async {
  final dirs = <Directory>[];
  try {
    final downloads = await getDownloadsDirectory();
    if (downloads != null) dirs.add(downloads);
  } catch (_) {}
  try {
    final docs = await getApplicationDocumentsDirectory();
    if (dirs.every((d) => d.path != docs.path)) {
      dirs.add(docs);
    }
  } catch (_) {}

  final seenPaths = <String>{};
  final files = <ExportedFileInfo>[];

  for (final dir in dirs) {
    try {
      if (!await dir.exists()) continue;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (!name.toLowerCase().endsWith('.json')) continue;
        if (!seenPaths.add(entity.path)) continue;
        final stat = await entity.stat();
        files.add(
          ExportedFileInfo(
            path: entity.path,
            name: name,
            modifiedAt: stat.modified,
            sizeBytes: stat.size,
          ),
        );
      }
    } catch (_) {
      // Ignore inaccessible directories
    }
  }

  files.sort((a, b) {
    final aJetLag = a.name.toLowerCase().startsWith('jetlag');
    final bJetLag = b.name.toLowerCase().startsWith('jetlag');
    if (aJetLag != bJetLag) return aJetLag ? -1 : 1;
    return b.modifiedAt.compareTo(a.modifiedAt);
  });
  return files.take(25).toList();
}
