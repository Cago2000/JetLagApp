import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../services/game_transfer_service.dart';
import '../state/game_controller.dart';

/// Opens the Export / Share Game `.json` dialog.
Future<void> showExportGameDialog(
  BuildContext context,
  GameController controller, {
  JetLagGame? game,
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => _ExportGameDialog(
      controller: controller,
      game: game ?? controller.activeGame,
    ),
  );
}

/// Opens the Import Game `.json` dialog (from file or pasted JSON).
Future<bool> showImportGameDialog(
  BuildContext context,
  GameController controller,
) async {
  final imported = await showDialog<bool>(
    context: context,
    builder: (ctx) => _ImportGameDialog(controller: controller),
  );
  return imported ?? false;
}

class _ExportGameDialog extends StatefulWidget {
  const _ExportGameDialog({
    required this.controller,
    required this.game,
  });

  final GameController controller;
  final JetLagGame game;

  @override
  State<_ExportGameDialog> createState() => _ExportGameDialogState();
}

class _ExportGameDialogState extends State<_ExportGameDialog> {
  final TextEditingController _pathController = TextEditingController();
  bool _settingsAndStationsOnly = false;
  bool _isSaving = false;
  String? _savedPath;
  String? _error;

  @override
  void dispose() {
    _pathController.dispose();
    super.dispose();
  }

  Future<void> _saveToFile() async {
    setState(() {
      _isSaving = true;
      _error = null;
    });
    final res = await widget.controller.exportGameToFile(
      game: widget.game,
      settingsAndStationsOnly: _settingsAndStationsOnly,
      customDirectoryOrPath:
          _pathController.text.trim().isEmpty ? null : _pathController.text,
    );
    if (!mounted) return;
    setState(() {
      _isSaving = false;
      if (res.isSuccess) {
        _savedPath = res.filePath;
      } else {
        _error = res.errorMessage;
      }
    });
  }

  Future<void> _copyJson() async {
    final jsonText = widget.controller.exportGameJson(
      game: widget.game,
      settingsAndStationsOnly: _settingsAndStationsOnly,
    );
    await Clipboard.setData(ClipboardData(text: jsonText));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Game JSON copied to clipboard.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.game;
    final regionCount = g.effectiveRegionPolygons.length;
    final stationCount = g.apiStations.length + g.customStations.length;

    return AlertDialog(
      title: const Text('Export / Share Game'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${g.name} (${g.size.label})',
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 2),
            Text(
              '$regionCount region(s) • $stationCount saved stations • ${g.questions.length} questions',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('Settings, regions & stations only'),
              subtitle: const Text(
                'Resets questions, cards, and timers so you can share a clean game setup',
              ),
              value: _settingsAndStationsOnly,
              onChanged: (v) =>
                  setState(() => _settingsAndStationsOnly = v ?? false),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _pathController,
              decoration: InputDecoration(
                labelText: 'Optional file/folder path',
                hintText: GameTransferService.suggestedFileName(g),
                helperText: 'Leave blank to save to Downloads / Documents',
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
            if (_savedPath != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.teal.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Saved JSON file:',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                    ),
                    const SizedBox(height: 2),
                    SelectableText(
                      _savedPath!,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.error,
                  fontSize: 12,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
        OutlinedButton.icon(
          onPressed: _copyJson,
          icon: const Icon(Icons.copy, size: 18),
          label: const Text('Copy JSON'),
        ),
        FilledButton.icon(
          onPressed: _isSaving ? null : _saveToFile,
          icon: _isSaving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Icon(Icons.save_alt, size: 18),
          label: const Text('Save .json'),
        ),
      ],
    );
  }
}

class _ImportGameDialog extends StatefulWidget {
  const _ImportGameDialog({required this.controller});

  final GameController controller;

  @override
  State<_ImportGameDialog> createState() => _ImportGameDialogState();
}

class _ImportGameDialogState extends State<_ImportGameDialog> {
  final TextEditingController _pathController = TextEditingController();
  final TextEditingController _jsonController = TextEditingController();

  List<ExportedFileInfo> _availableFiles = const [];
  bool _loadingFiles = true;
  bool _isImporting = false;
  bool _openInSetup = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadFiles();
  }

  @override
  void dispose() {
    _pathController.dispose();
    _jsonController.dispose();
    super.dispose();
  }

  Future<void> _loadFiles() async {
    final files = await widget.controller.listExportedGameFiles();
    if (!mounted) return;
    setState(() {
      _availableFiles = files;
      _loadingFiles = false;
    });
  }

  Future<void> _importFromFilePath(String path) async {
    if (path.trim().isEmpty) return;
    setState(() {
      _isImporting = true;
      _error = null;
    });
    final res = await widget.controller.importGamesFromFile(
      path,
      openInSetup: _openInSetup,
    );
    if (!mounted) return;
    setState(() => _isImporting = false);
    if (res.isSuccess) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Imported "${res.games.first.name}".'),
        ),
      );
      Navigator.of(context).pop(true);
    } else {
      setState(() => _error = res.errorMessage);
    }
  }

  Future<void> _importFromText() async {
    setState(() {
      _isImporting = true;
      _error = null;
    });
    final res = await widget.controller.importGamesFromJson(
      _jsonController.text,
      openInSetup: _openInSetup,
    );
    if (!mounted) return;
    setState(() => _isImporting = false);
    if (res.isSuccess) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Imported "${res.games.first.name}".'),
        ),
      );
      Navigator.of(context).pop(true);
    } else {
      setState(() => _error = res.errorMessage);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Import Game (.json)'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_loadingFiles)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: LinearProgressIndicator(),
                )
              else if (_availableFiles.isNotEmpty) ...[
                Text(
                  'Saved .json Files (Downloads / Documents)',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
                const SizedBox(height: 6),
                for (final f in _availableFiles.take(5))
                  Card(
                    margin: const EdgeInsets.only(bottom: 4),
                    child: ListTile(
                      dense: true,
                      leading: const Icon(Icons.description_outlined, size: 20),
                      title: Text(
                        f.name,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        f.path,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: _isImporting
                          ? null
                          : () => _importFromFilePath(f.path),
                    ),
                  ),
                const SizedBox(height: 8),
              ],
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _pathController,
                      decoration: const InputDecoration(
                        labelText: 'Path to .json file',
                        hintText: '/path/to/jetlag_game.json',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: _isImporting || _pathController.text.trim().isEmpty
                        ? null
                        : () => _importFromFilePath(_pathController.text),
                    child: const Text('Load'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Or Paste Game JSON',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () async {
                      final data = await Clipboard.getData('text/plain');
                      if (data?.text != null && mounted) {
                        setState(() => _jsonController.text = data!.text!);
                      }
                    },
                    icon: const Icon(Icons.paste, size: 16),
                    label: const Text('Paste'),
                  ),
                ],
              ),
              TextField(
                controller: _jsonController,
                maxLines: 5,
                decoration: const InputDecoration(
                  hintText: '{"format": "jetlag_hide_and_seek_game", ...}',
                  border: OutlineInputBorder(),
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 6),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('Open imported game in Setup Mode'),
                value: _openInSetup,
                onChanged: (v) => setState(() => _openInSetup = v ?? false),
              ),
              if (_error != null) ...[
                const SizedBox(height: 6),
                Text(
                  _error!,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
                    fontSize: 12,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed:
              _isImporting || _jsonController.text.trim().isEmpty
                  ? null
                  : _importFromText,
          icon: const Icon(Icons.file_upload, size: 18),
          label: const Text('Import JSON'),
        ),
      ],
    );
  }
}
