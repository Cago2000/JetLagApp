import 'package:material_ui/material_ui.dart';

import '../models/question_models.dart';
import '../state/game_controller.dart';
import 'game_transfer_dialogs.dart';

/// Bottom sheet for switching, creating, renaming, resizing, or deleting games.
Future<void> showGameManagerSheet(
  BuildContext context,
  GameController controller,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => _GameManagerSheet(controller: controller),
  );
}

class _GameManagerSheet extends StatelessWidget {
  const _GameManagerSheet({required this.controller});

  final GameController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final active = controller.activeGame;
        final games = controller.games;

        return Padding(
          padding: const EdgeInsets.all(16),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Saved Games & Settings',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final ok =
                            await showImportGameDialog(context, controller);
                        if (ok && context.mounted) {
                          Navigator.of(context).pop();
                        }
                      },
                      icon: const Icon(Icons.file_upload, size: 18),
                      label: const Text('Import'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      onPressed: () => _showNewGameDialog(context),
                      icon: const Icon(Icons.add),
                      label: const Text('New'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'Active Game Scale (lifack.ch rules)',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 6),
                if (active.isSetupComplete)
                  Row(
                    children: [
                      const Icon(Icons.lock_outline, size: 16),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '${active.size.label} — locked once setup is complete. Start a new game to change scale.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  )
                else
                  SegmentedButton<GameSize>(
                    segments: [
                      for (final s in GameSize.values)
                        ButtonSegment(
                          value: s,
                          label: Text(s.label),
                        ),
                    ],
                    selected: {active.size},
                    onSelectionChanged: (val) =>
                        controller.setGameSize(val.first),
                  ),
                const SizedBox(height: 14),
                Text(
                  'Saved Games (${games.length})',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 6),
                for (final game in games)
                  Card(
                    color: game.id == active.id
                        ? Theme.of(context).colorScheme.primaryContainer
                        : null,
                    child: ListTile(
                      title: Text(game.name),
                      subtitle: Text(
                        '${game.size.label} • ${game.activeStations.length} stations'
                        '${game.districts.isNotEmpty ? ' • ${game.districts.length} districts' : ''}'
                        '${game.cachedLandmarks.values.any((l) => l.isNotEmpty) ? ' • ${game.cachedLandmarks.values.fold<int>(0, (s, l) => s + l.length)} landmarks' : ''}'
                        ' • ${game.questions.length} questions',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Export / Share .json',
                            onPressed: () => showExportGameDialog(
                              context,
                              controller,
                              game: game,
                            ),
                            icon: const Icon(Icons.ios_share),
                          ),
                          if (game.id == active.id)
                            IconButton(
                              tooltip: 'Rename game',
                              onPressed: () => _showRenameDialog(context, game.name),
                              icon: const Icon(Icons.edit_outlined),
                            ),
                          if (games.length > 1)
                            IconButton(
                              tooltip: 'Delete game',
                              onPressed: () => controller.deleteGame(game.id),
                              icon: const Icon(Icons.delete_outline),
                            ),
                        ],
                      ),
                      onTap: () async {
                        await controller.switchGame(game.id);
                        if (context.mounted) Navigator.of(context).pop();
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _showNewGameDialog(BuildContext context) async {
    final nameCtrl = TextEditingController();
    final hidingMinCtrl = TextEditingController(text: '60');
    final zoneRadiusCtrl = TextEditingController(text: '500');
    var size = GameSize.medium;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('New Hide & Seek Game'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Game Name (e.g. Zurich Run)',
                ),
              ),
              const SizedBox(height: 12),
              SegmentedButton<GameSize>(
                segments: [
                  for (final s in GameSize.values)
                    ButtonSegment(value: s, label: Text(s.label)),
                ],
                selected: {size},
                onSelectionChanged: (val) => setState(() => size = val.first),
              ),
              if (size == GameSize.custom) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: hidingMinCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Hiding Time',
                          suffixText: 'min',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: zoneRadiusCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Zone Radius',
                          suffixText: 'm',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final customMin =
                    int.tryParse(hidingMinCtrl.text.trim()) ?? 60;
                final customRadius = double.tryParse(
                      zoneRadiusCtrl.text.trim().replaceAll(',', '.'),
                    ) ??
                    500.0;
                await controller.createGame(
                  name: nameCtrl.text,
                  size: size,
                  customHidingPeriodMinutes: customMin,
                  customHidingZoneRadiusMeters: customRadius,
                );
                if (ctx.mounted) Navigator.of(ctx).pop();
                if (context.mounted) Navigator.of(context).pop();
              },
              child: const Text('Create'),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();
    hidingMinCtrl.dispose();
    zoneRadiusCtrl.dispose();
  }

  Future<void> _showRenameDialog(BuildContext context, String currentName) async {
    final nameCtrl = TextEditingController(text: currentName);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename Game'),
        content: TextField(
          controller: nameCtrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Game Name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              await controller.renameActiveGame(nameCtrl.text);
              if (ctx.mounted) Navigator.of(ctx).pop();
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    nameCtrl.dispose();
  }
}
