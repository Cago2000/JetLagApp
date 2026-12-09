import 'package:material_ui/material_ui.dart';

import '../models/question_models.dart';
import '../state/game_controller.dart';
import 'debug_menu_sheet.dart';
import 'game_manager_sheet.dart';
import 'lobby_sheet.dart';

/// User-facing visual & gameplay settings tab.
class SettingsTab extends StatelessWidget {
  const SettingsTab({super.key, required this.controller});

  final GameController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final game = controller.activeGame;
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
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
                        Text(
                          'Map Visuals & Previews',
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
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
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.tune, color: Color(0xFF0F766E)),
                        const SizedBox(width: 8),
                        Text(
                          'Game & Lobby',
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${game.name} • ${game.size.label} • ${game.role.label}',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    if (controller.lobby.enabled)
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Hide Hider Pin from Seekers'),
                        subtitle: const Text(
                          'Keep Hider GPS hidden on Seeker maps.',
                        ),
                        value: controller.lobby.hideHiderPinFromSeeker,
                        onChanged: (val) => controller.updateLobbyConfig(
                          hideHiderPinFromSeeker: val,
                        ),
                      ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () => showLobbySheet(context, controller),
                          icon: const Icon(Icons.groups, size: 18),
                          label: const Text('Lobby & Sync'),
                        ),
                        OutlinedButton.icon(
                          onPressed: controller.reopenSetup,
                          icon: const Icon(Icons.map_outlined, size: 18),
                          label: const Text('Edit Region & Stations'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () =>
                              showGameManagerSheet(context, controller),
                          icon: const Icon(Icons.folder_open, size: 18),
                          label: const Text('Saved Games'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () =>
                              showDebugMenuSheet(context, controller),
                          icon: const Icon(Icons.bug_report, size: 18),
                          label: const Text('Debug Menu'),
                        ),
                      ],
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
          title: const Text('Question & Landmark Icons'),
          subtitle: const Text(
            'Show R/A/B/S/L pins and landmark badges on the map.',
          ),
          value: controller.showQuestionIcons,
          onChanged: controller.setShowQuestionIcons,
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Question Guide Lines & Rings'),
          subtitle: const Text(
            'Show Radar rings, Thermometer lines, and nearest-landmark lines.',
          ),
          value: controller.showQuestionLines,
          onChanged: controller.setShowQuestionLines,
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Show Landmark Previews on Map'),
          subtitle: Text(
            cachedCats.isEmpty
                ? 'Preload Hospitals/Landmarks or open Measuring to preview.'
                : 'Cached: ${cachedCats.map((e) => '${e.category.label} (${e.count})').join(', ')}',
          ),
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
                label: const Text('All Cached'),
                selected: controller.previewLandmarkCategory == null,
                onSelected: (_) => controller.setPreviewLandmarkCategory(null),
              ),
              for (final entry in cachedCats)
                ChoiceChip(
                  label: Text('${entry.category.label} (${entry.count})'),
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
