import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/question_models.dart';
import '../state/game_controller.dart';

/// User-facing visual settings tab.
class SettingsTab extends StatelessWidget {
  const SettingsTab({
    super.key,
    required this.controller,
    this.onReturnToHome,
  });

  final GameController controller;
  final VoidCallback? onReturnToHome;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final game = controller.activeGame;
        final canEndRound = game.role == PlayerRole.hider &&
            game.phase == GamePhase.playing;
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
            if (canEndRound) ...[
              Card(
                color: Colors.red.withValues(alpha: 0.06),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.flag, color: Colors.red.shade700),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Round ${game.roundNumber} Control',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'End this round when caught. Teams will rotate round-robin and everyone will return to the Lobby for Round ${game.roundNumber + 1}.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.red.shade700,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () async {
                          final confirmed = await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              icon: Icon(
                                Icons.warning_amber_rounded,
                                color: Colors.red.shade700,
                                size: 32,
                              ),
                              title: Text('End Round ${game.roundNumber}?'),
                              content: Text(
                                'Are you sure you want to mark Round ${game.roundNumber} as over?\n\n'
                                'Current questions, curses, and the hiding zone will be cleared, teams will be rotated round-robin, and everyone will return to the Lobby for Round ${game.roundNumber + 1}.',
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.of(ctx).pop(false),
                                  child: const Text('Cancel'),
                                ),
                                FilledButton(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: Colors.red.shade700,
                                    foregroundColor: Colors.white,
                                  ),
                                  onPressed: () => Navigator.of(ctx).pop(true),
                                  child: const Text(
                                    'Confirm Round Over',
                                    maxLines: 1,
                                    softWrap: false,
                                  ),
                                ),
                              ],
                            ),
                          );
                          if (confirmed == true) {
                            await controller.endRoundAndPrepareNextRound();
                          }
                        },
                        icon: const Icon(Icons.flag),
                        label: const Text('Round Over'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.layers, color: Color(0xFF0F766E)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Map Visuals & Previews',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    MapVisualSettingsSection(controller: controller),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Session & Mode',
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Your game and lobby settings remain saved.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final confirmed = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: const Text('Return to Home Screen?'),
                            content: const Text(
                              'Your current game and lobby settings will remain saved.',
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.of(ctx).pop(false),
                                child: const Text('Cancel'),
                              ),
                              FilledButton(
                                onPressed: () => Navigator.of(ctx).pop(true),
                                child: const Text('Return'),
                              ),
                            ],
                          ),
                        );
                        if (confirmed == true) {
                          onReturnToHome?.call();
                        }
                      },
                      icon: const Icon(Icons.home_outlined),
                      label: const Text('Return to Home Screen'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Shared visual toggles for map icons, guide lines, landmark previews, and stations.
class MapVisualSettingsSection extends StatelessWidget {
  const MapVisualSettingsSection({super.key, required this.controller});

  final GameController controller;

  @override
  Widget build(BuildContext context) {
    final game = controller.activeGame;
    final cachedCats = [
      for (final c in MeasuringCategory.values)
        if (game.landmarksForCategory(c).isNotEmpty)
          (category: c, count: game.landmarksForCategory(c).length),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Radar & Thermometer Guides'),
          value: controller.showQuestionLines,
          onChanged: controller.setShowQuestionLines,
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Matched Measuring Landmarks'),
          value: controller.showQuestionIcons,
          onChanged: controller.setShowQuestionIcons,
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('All Landmark Icons'),
          value: controller.showLandmarkPreviewsOnMap,
          onChanged: controller.setShowLandmarkPreviewsOnMap,
        ),
        if (controller.showLandmarkPreviewsOnMap && cachedCats.isNotEmpty) ...[
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ChoiceChip(
                label: const Text('All'),
                selected: controller.previewLandmarkCategory == null,
                onSelected: (_) => controller.setPreviewLandmarkCategory(null),
              ),
              for (final entry in cachedCats)
                ChoiceChip(
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  label: Text(
                    '${entry.category.label} (${entry.count})',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  selected: controller.previewLandmarkCategory == entry.category,
                  onSelected: (_) =>
                      controller.setPreviewLandmarkCategory(entry.category),
                ),
            ],
          ),
        ],
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Train Stations'),
          value: game.showStationsOnMap,
          onChanged: controller.setShowStationsOnMap,
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Station Hiding Zones'),
          value: game.showStationHidingZones,
          onChanged: controller.setShowStationHidingZones,
        ),
      ],
    );
  }
}
