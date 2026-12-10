import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../services/game_transfer_service.dart';
import '../state/game_controller.dart';

/// Opens the Export / Share Game `.json` dialog with Setup Template vs Full
/// Backup modes, selective inclusion toggles (stations, districts, preloaded
/// landmarks, lobby rules), and live contents + size preview.
Future<void> showExportGameDialog(
  BuildContext context,
  GameController controller, {
  JetLagGame? game,
  bool defaultToSetupTemplate = false,
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => _ExportGameDialog(
      controller: controller,
      game: game ?? controller.activeGame,
      defaultToSetupTemplate: defaultToSetupTemplate,
    ),
  );
}

/// Opens the Import Game `.json` dialog (saved files, file path, or pasted
/// JSON) with a live preview of regions, stations, districts, landmarks,
/// lobby rules, and round progress before importing.
Future<bool> showImportGameDialog(
  BuildContext context,
  GameController controller, {
  bool preferSetupTemplate = false,
  bool preserveHostLobbyMode = false,
}) async {
  final imported = await showDialog<bool>(
    context: context,
    builder: (ctx) => _ImportGameDialog(
      controller: controller,
      preferSetupTemplate: preferSetupTemplate,
      preserveHostLobbyMode: preserveHostLobbyMode,
    ),
  );
  return imported ?? false;
}

class _ExportGameDialog extends StatefulWidget {
  const _ExportGameDialog({
    required this.controller,
    required this.game,
    required this.defaultToSetupTemplate,
  });

  final GameController controller;
  final JetLagGame game;
  final bool defaultToSetupTemplate;

  @override
  State<_ExportGameDialog> createState() => _ExportGameDialogState();
}

class _ExportGameDialogState extends State<_ExportGameDialog> {
  final TextEditingController _pathController = TextEditingController();
  late GameExportOptions _options;
  bool _isSaving = false;
  String? _savedPath;
  String? _error;

  @override
  void initState() {
    super.initState();
    final g = widget.game;
    _options = GameExportOptions(
      setupTemplateOnly: widget.defaultToSetupTemplate,
      includeStations: g.apiStations.isNotEmpty || g.customStations.isNotEmpty,
      includeDistricts: g.districts.isNotEmpty,
      includeLandmarks: g.cachedLandmarks.values.any((list) => list.isNotEmpty),
      includeLobbyRules: true,
      prettyPrint: true,
    );
  }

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
      options: _options,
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
      options: _options,
    );
    await Clipboard.setData(ClipboardData(text: jsonText));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _options.setupTemplateOnly
              ? 'Game setup template JSON copied to clipboard.'
              : 'Full game backup JSON copied to clipboard.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.game;
    final rawSummary = GameTransferSummary.fromGame(g);
    final preparedGame = GameTransferService.prepareForExport(
      g,
      options: _options,
    );
    final exportSummary = GameTransferSummary.fromGame(preparedGame);
    final estimatedBytes = utf8
        .encode(
          widget.controller.exportGameJson(game: g, options: _options),
        )
        .length;

    return AlertDialog(
      title: const Text('Export / Share Game'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                    value: true,
                    icon: Icon(Icons.tune, size: 16),
                    label: Text('Setup Template'),
                  ),
                  ButtonSegment(
                    value: false,
                    icon: Icon(Icons.inventory_2_outlined, size: 16),
                    label: Text('Full Backup'),
                  ),
                ],
                selected: {_options.setupTemplateOnly},
                onSelectionChanged: (sel) => setState(() {
                  _options = _options.copyWith(setupTemplateOnly: sel.first);
                  _savedPath = null;
                }),
              ),
              const SizedBox(height: 6),
              Text(
                _options.setupTemplateOnly
                    ? 'Clean reusable setup (resets round progress, questions, cards, timers, room code, players & live GPS).'
                    : 'Complete save including active round, phase, hiding station, questions, cards/curses & timers.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
              const SizedBox(height: 10),
              _TransferSummaryCard(
                summary: exportSummary,
                isSetupTemplate: _options.setupTemplateOnly,
                sizeLabel: GameTransferService.formatByteSize(estimatedBytes),
              ),
              const SizedBox(height: 10),
              Text(
                'Included Setup Data',
                style: Theme.of(context)
                    .textTheme
                    .labelLarge
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(
                  'Train Stations (${rawSummary.totalStationCount})',
                ),
                subtitle: Text(
                  rawSummary.totalStationCount == 0
                      ? 'No stations loaded'
                      : '${rawSummary.apiStationCount} API • ${rawSummary.customStationCount} custom (${rawSummary.stationSourceMode.label})',
                ),
                value: _options.includeStations &&
                    rawSummary.totalStationCount > 0,
                onChanged: rawSummary.totalStationCount == 0
                    ? null
                    : (v) => setState(() {
                          _options = _options.copyWith(
                            includeStations: v ?? false,
                          );
                          _savedPath = null;
                        }),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(
                  'District Boundaries (${rawSummary.districtCount})',
                ),
                subtitle: Text(
                  rawSummary.districtCount == 0
                      ? 'No districts loaded'
                      : 'Used for Matching District questions',
                ),
                value:
                    _options.includeDistricts && rawSummary.districtCount > 0,
                onChanged: rawSummary.districtCount == 0
                    ? null
                    : (v) => setState(() {
                          _options = _options.copyWith(
                            includeDistricts: v ?? false,
                          );
                          _savedPath = null;
                        }),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(
                  'Preloaded Landmarks (${rawSummary.landmarkPinCount} pins)',
                ),
                subtitle: Text(
                  rawSummary.landmarkPinCount == 0
                      ? 'No preloaded landmarks'
                      : rawSummary.landmarkCategoryCounts.entries
                          .map((e) => '${e.key.label} (${e.value})')
                          .join(' • '),
                ),
                value: _options.includeLandmarks &&
                    rawSummary.landmarkPinCount > 0,
                onChanged: rawSummary.landmarkPinCount == 0
                    ? null
                    : (v) => setState(() {
                          _options = _options.copyWith(
                            includeLandmarks: v ?? false,
                          );
                          _savedPath = null;
                        }),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('Lobby Rules & Options'),
                subtitle: Text(
                  'GPS Auto-Answer: ${rawSummary.autoAnswerEnabled ? "On" : "Off"} • '
                  'Hide Hider Pin: ${rawSummary.hideHiderPinFromSeeker ? "On" : "Off"} • '
                  'Debug Mode: ${rawSummary.debugModeEnabled ? "On" : "Off"}',
                ),
                value: _options.includeLobbyRules,
                onChanged: (v) => setState(() {
                  _options = _options.copyWith(includeLobbyRules: v ?? false);
                  _savedPath = null;
                }),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('Compact JSON (smaller file / clipboard)'),
                value: !_options.prettyPrint,
                onChanged: (v) => setState(() {
                  _options = _options.copyWith(prettyPrint: !(v ?? false));
                  _savedPath = null;
                }),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _pathController,
                decoration: InputDecoration(
                  labelText: 'Optional file/folder path',
                  hintText: GameTransferService.suggestedFileName(
                    g,
                    setupTemplateOnly: _options.setupTemplateOnly,
                  ),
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
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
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
  const _ImportGameDialog({
    required this.controller,
    required this.preferSetupTemplate,
    required this.preserveHostLobbyMode,
  });

  final GameController controller;
  final bool preferSetupTemplate;
  final bool preserveHostLobbyMode;

  @override
  State<_ImportGameDialog> createState() => _ImportGameDialogState();
}

class _ImportGameDialogState extends State<_ImportGameDialog> {
  final TextEditingController _pathController = TextEditingController();
  final TextEditingController _jsonController = TextEditingController();

  List<ExportedFileInfo> _availableFiles = const [];
  bool _loadingFiles = true;
  bool _isInspectingFile = false;
  bool _isImporting = false;
  late bool _openInSetup;
  late bool _stripRunProgress;
  String? _selectedFilePath;
  GameTransferPreview? _preview;
  String? _error;

  @override
  void initState() {
    super.initState();
    _openInSetup = widget.preferSetupTemplate;
    _stripRunProgress = widget.preferSetupTemplate;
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

  void _inspectPastedJson(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      setState(() {
        if (_selectedFilePath == null) {
          _preview = null;
          _error = null;
        }
      });
      return;
    }
    final preview = widget.controller.inspectImportJson(trimmed);
    setState(() {
      _selectedFilePath = null;
      _preview = preview;
      _error = preview.isValid ? null : preview.errorMessage;
      if (preview.isValid && preview.isSetupTemplate) {
        _openInSetup = true;
      }
    });
  }

  Future<void> _inspectFilePath(String path) async {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return;
    setState(() {
      _isInspectingFile = true;
      _error = null;
      _selectedFilePath = trimmed;
      _pathController.text = trimmed;
    });
    final preview = await widget.controller.inspectImportFile(trimmed);
    if (!mounted) return;
    setState(() {
      _isInspectingFile = false;
      _preview = preview;
      _error = preview.isValid ? null : preview.errorMessage;
      if (preview.isValid && preview.isSetupTemplate) {
        _openInSetup = true;
      }
    });
  }

  Future<void> _commitImport() async {
    setState(() {
      _isImporting = true;
      _error = null;
    });
    late final GameImportResult res;
    if (_selectedFilePath != null && _selectedFilePath!.isNotEmpty) {
      res = await widget.controller.importGamesFromFile(
        _selectedFilePath!,
        openInSetup: _openInSetup,
        stripRunProgress: _openInSetup && _stripRunProgress,
        preserveHostLobbyMode: widget.preserveHostLobbyMode && _openInSetup,
      );
    } else {
      res = await widget.controller.importGamesFromJson(
        _jsonController.text,
        openInSetup: _openInSetup,
        stripRunProgress: _openInSetup && _stripRunProgress,
        preserveHostLobbyMode: widget.preserveHostLobbyMode && _openInSetup,
      );
    }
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

  bool get _canImport {
    if (_isImporting || _isInspectingFile) return false;
    if (_preview != null) return _preview!.isValid;
    return _selectedFilePath != null || _jsonController.text.trim().isNotEmpty;
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    final hasFileSelected =
        _selectedFilePath != null && _selectedFilePath!.isNotEmpty;

    return AlertDialog(
      title: const Text('Import Game (.json)'),
      content: SizedBox(
        width: 480,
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
                  style: Theme.of(context)
                      .textTheme
                      .labelMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                for (final f in _availableFiles.take(5))
                  Card(
                    margin: const EdgeInsets.only(bottom: 4),
                    color: _selectedFilePath == f.path
                        ? Theme.of(context).colorScheme.primaryContainer
                        : null,
                    child: ListTile(
                      dense: true,
                      leading: Icon(
                        _selectedFilePath == f.path
                            ? Icons.check_circle
                            : Icons.description_outlined,
                        size: 20,
                      ),
                      title: Text(
                        f.name,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        '${f.sizeBytes > 0 ? '${GameTransferService.formatByteSize(f.sizeBytes)} • ' : ''}'
                        '${f.modifiedAt.toLocal().toString().substring(0, 16)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: _isImporting || _isInspectingFile
                          ? null
                          : () => _inspectFilePath(f.path),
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
                        hintText: '/path/to/jetlag_game_setup.json',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: _isImporting ||
                            _isInspectingFile ||
                            _pathController.text.trim().isEmpty
                        ? null
                        : () => _inspectFilePath(_pathController.text),
                    child: const Text('Inspect'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Or Paste Game JSON',
                      style: Theme.of(context)
                          .textTheme
                          .labelMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (_jsonController.text.isNotEmpty)
                    TextButton(
                      onPressed: () {
                        _jsonController.clear();
                        _inspectPastedJson('');
                      },
                      child: const Text('Clear'),
                    ),
                  TextButton.icon(
                    onPressed: () async {
                      final data = await Clipboard.getData('text/plain');
                      if (data?.text != null && mounted) {
                        _jsonController.text = data!.text!;
                        _inspectPastedJson(data.text!);
                      }
                    },
                    icon: const Icon(Icons.paste, size: 16),
                    label: const Text('Paste'),
                  ),
                ],
              ),
              TextField(
                controller: _jsonController,
                maxLines: 4,
                decoration: const InputDecoration(
                  hintText: '{"format": "jetlag_hide_and_seek_game", ...}',
                  border: OutlineInputBorder(),
                ),
                onChanged: _inspectPastedJson,
              ),
              if (_isInspectingFile) ...[
                const SizedBox(height: 10),
                const LinearProgressIndicator(),
              ],
              if (preview != null && preview.isValid) ...[
                const SizedBox(height: 10),
                Text(
                  'Import Preview${preview.formatVersion != null ? ' (v${preview.formatVersion})' : ''}',
                  style: Theme.of(context)
                      .textTheme
                      .labelLarge
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                _TransferSummaryCard(
                  summary: preview.games.first,
                  isSetupTemplate: preview.isSetupTemplate,
                  sizeLabel:
                      GameTransferService.formatByteSize(preview.sizeBytes),
                  extraGameCount: preview.games.length - 1,
                ),
              ],
              const SizedBox(height: 6),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('Open imported game in Setup Mode'),
                subtitle: const Text(
                  'Keeps setup unlocked so you can review or tweak before hosting',
                ),
                value: _openInSetup,
                onChanged: (v) => setState(() => _openInSetup = v ?? false),
              ),
              if (_openInSetup && (preview?.hasAnyRunProgress ?? false))
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text(
                    'Reset round progress (clean Round 1 template)',
                  ),
                  subtitle: const Text(
                    'Clears old questions, cards, timers & room code while keeping map, stations, districts & landmarks',
                  ),
                  value: _stripRunProgress,
                  onChanged: (v) =>
                      setState(() => _stripRunProgress = v ?? true),
                ),
              if (_error != null) ...[
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Theme.of(context)
                        .colorScheme
                        .errorContainer
                        .withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isImporting ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: _canImport ? _commitImport : null,
          icon: _isImporting
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Icon(Icons.file_upload, size: 18),
          label: Text(hasFileSelected ? 'Import File' : 'Import JSON'),
        ),
      ],
    );
  }
}

class _TransferSummaryCard extends StatelessWidget {
  const _TransferSummaryCard({
    required this.summary,
    required this.isSetupTemplate,
    required this.sizeLabel,
    this.extraGameCount = 0,
  });

  final GameTransferSummary summary;
  final bool isSetupTemplate;
  final String sizeLabel;
  final int extraGameCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final landmarkCats = summary.landmarkCategoryCounts.keys
        .map((c) => c.label)
        .take(3)
        .join(', ');
    final landmarkSuffix = summary.landmarkCategoryCounts.length > 3
        ? ' +${summary.landmarkCategoryCounts.length - 3}'
        : '';

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  summary.name,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: (isSetupTemplate
                          ? const Color(0xFF0F766E)
                          : theme.colorScheme.primary)
                      .withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  isSetupTemplate ? 'Setup Template' : 'Full Save',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: isSetupTemplate
                        ? const Color(0xFF0F766E)
                        : theme.colorScheme.primary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${summary.size.label} (${summary.hidingPeriodMinutes} min • ${GeoMath.formatMeters(summary.hidingZoneRadiusMeters)}) • $sizeLabel'
            '${summary.regionNames.isNotEmpty ? ' • ${summary.regionNames.join(', ')}' : ''}'
            '${extraGameCount > 0 ? ' • +$extraGameCount more' : ''}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _MiniBadge(
                icon: Icons.map_outlined,
                label: '${summary.regionCount} region(s)',
              ),
              _MiniBadge(
                icon: Icons.train,
                label: '${summary.totalStationCount} stations',
              ),
              _MiniBadge(
                icon: Icons.grid_view_outlined,
                label: '${summary.districtCount} districts',
              ),
              _MiniBadge(
                icon: Icons.place_outlined,
                label: summary.landmarkPinCount > 0
                    ? '${summary.landmarkPinCount} landmarks ($landmarkCats$landmarkSuffix)'
                    : '0 landmarks',
              ),
              if (summary.debugModeEnabled)
                const _MiniBadge(
                  icon: Icons.bug_report,
                  label: 'Debug Mode On',
                ),
              if (!isSetupTemplate && summary.hasRunProgress)
                _MiniBadge(
                  icon: Icons.flag_outlined,
                  label:
                      'R${summary.roundNumber} • ${summary.phase.label} • ${summary.questionCount}Q / ${summary.cardCount}C',
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MiniBadge extends StatelessWidget {
  const _MiniBadge({
    required this.icon,
    required this.label,
  });

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 4),
          Text(
            label,
            style: theme.textTheme.labelSmall,
          ),
        ],
      ),
    );
  }
}
