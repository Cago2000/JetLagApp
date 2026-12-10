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

Future<String> saveJsonToDeviceFile({
  required String fileName,
  required String contents,
  String? customDirectoryOrPath,
}) async {
  throw UnsupportedError(
    'Direct file system saving is not supported on this platform. Use Copy JSON instead.',
  );
}

Future<String> readJsonFromDeviceFile(String filePath) async {
  throw UnsupportedError(
    'Direct file path reading is not supported on this platform. Paste JSON instead.',
  );
}

Future<List<ExportedFileInfo>> listJsonFilesInExportDirs() async => const [];
