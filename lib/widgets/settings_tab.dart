import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/question_models.dart';
import '../state/game_controller.dart';
import 'map_hud_widgets.dart';

/// User-facing visual settings tab.
class SettingsTab extends StatelessWidget {
  const SettingsTab({
    super.key,
    required this.controller,
    this.onReturnToHome,
    this.designOnly = false,
    this.showDebugModeSetting = true,
  });

  final GameController controller;
  final VoidCallback? onReturnToHome;
  final bool designOnly;
  final bool showDebugModeSetting;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final game = controller.activeGame;
        final canEndRound = game.role == PlayerRole.hider &&
            game.phase == GamePhase.playing;
        final isJetLag = controller.themeMode == AppThemeMode.jetLag;
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final dangerColor = (isDark || isJetLag)
            ? Colors.red.shade300
            : Colors.red.shade700;
        final headerIconColor =
            isJetLag ? Colors.white : Theme.of(context).colorScheme.primary;
        Widget buildList(BuildContext panelCtx) {
          final panelTheme = Theme.of(panelCtx);
          final titleStyle = panelTheme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
            color: isJetLag ? Colors.white : null,
          );
          final bodySmallStyle = panelTheme.textTheme.bodySmall?.copyWith(
            color: isJetLag ? const Color(0xFFD1D5DB) : null,
          );
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
            children: [
              if (!designOnly && canEndRound) ...[
                Card(
                  color: isJetLag
                      ? jetLagNavyColor
                      : Colors.red.withValues(alpha: 0.06),
                  shape: isJetLag
                      ? RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: BorderSide(
                            color: Colors.red.shade400.withValues(alpha: 0.45),
                          ),
                        )
                      : null,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.flag, color: dangerColor),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Round ${game.roundNumber} Control',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: titleStyle,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'End this round when caught. Teams will rotate round-robin and everyone will return to the Lobby for Round ${game.roundNumber + 1}.',
                          style: bodySmallStyle,
                        ),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.red.shade700,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () async {
                            final confirmed = await showAppDialog<bool>(
                              context: panelCtx,
                              builder: (ctx) => AlertDialog(
                                icon: Icon(
                                  Icons.warning_amber_rounded,
                                  color: dangerColor,
                                  size: 32,
                                ),
                                title: Text('End Round ${game.roundNumber}?'),
                                content: Text(
                                  'Are you sure you want to mark Round ${game.roundNumber} as over?\n\n'
                                  'Current questions, curses, and the hiding zone will be cleared, teams will be rotated round-robin, and everyone will return to the Lobby for Round ${game.roundNumber + 1}.',
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.of(ctx).pop(false),
                                    child: const Text('Cancel'),
                                  ),
                                  FilledButton(
                                    style: FilledButton.styleFrom(
                                      backgroundColor: Colors.red.shade700,
                                      foregroundColor: Colors.white,
                                    ),
                                    onPressed: () =>
                                        Navigator.of(ctx).pop(true),
                                    child: const Text(
                                      'Confirm Round Over',
                                      maxLines: 1,
                                      softWrap: false,
                                    ),
                                  ),
                                ],
                              ),
                            );
                            if (confirmed == true && panelCtx.mounted) {
                              final baseElapsed =
                                  controller.effectiveRunElapsedSeconds;
                              final res = await controller
                                  .beginRoundOverTimeBonus(
                                baseElapsedSeconds: baseElapsed,
                              );
                              if (!res.isSuccess &&
                                  panelCtx.mounted &&
                                  controller.phase != GamePhase.endingRound &&
                                  controller.phase != GamePhase.lobby) {
                                ScaffoldMessenger.of(panelCtx).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      res.errorMessage ??
                                          'Could not end round.',
                                    ),
                                    backgroundColor: Colors.red.shade700,
                                  ),
                                );
                              }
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
              AppearanceSettingsCard(controller: controller),
              if (!designOnly) ...[
                const SizedBox(height: 12),
                Card(
                color: isJetLag ? jetLagNavyColor : null,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.layers, color: headerIconColor),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Map Visuals & Previews',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: titleStyle,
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
                color: isJetLag ? jetLagNavyColor : null,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('Session & Mode', style: titleStyle),
                      const SizedBox(height: 4),
                      Text(
                        'Your game and lobby settings remain saved.',
                        style: bodySmallStyle,
                      ),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: () async {
                          final confirmed = await showAppDialog<bool>(
                            context: panelCtx,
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
              if (showDebugModeSetting &&
                  controller.lobby.enabled &&
                  controller.lobby.isHost) ...[
                const SizedBox(height: 12),
                Card(
                  color: isJetLag ? jetLagNavyColor : null,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.bug_report, color: headerIconColor),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Debug Options',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: titleStyle,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: const Text('Debug Mode'),
                          subtitle: const Text(
                            'Host only — enables Debug Menu options for all players in this lobby.',
                          ),
                          value: controller.lobby.debugModeEnabled,
                          onChanged: (val) => controller.setLobbyDebugMode(val),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          );
        }

        return isJetLag
            ? Theme(
                data: jetLagDarkBlueTheme(context),
                child: Builder(builder: buildList),
              )
            : buildList(context);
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
          title: const Text('Landmark Icons'),
          value: controller.showLandmarkPreviewsOnMap,
          onChanged: controller.setShowLandmarkPreviewsOnMap,
        ),
        if (controller.showLandmarkPreviewsOnMap && cachedCats.isNotEmpty) ...[
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 150),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildLandmarkTagChip(
                    context,
                    label: 'All',
                    selected: controller.isAllLandmarkIconsSelected,
                    onSelected: (_) =>
                        controller.toggleAllLandmarkIconCategories(),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final entry in cachedCats)
                        _buildLandmarkTagChip(
                          context,
                          label: '${entry.category.label} (${entry.count})',
                          selected: controller.isLandmarkIconCategorySelected(
                            entry.category,
                          ),
                          onSelected: (_) =>
                              controller.toggleLandmarkIconCategory(
                            entry.category,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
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

/// Opens a Settings page from the Main Menu / Lobby displaying design options
/// (and Host-only Debug Mode when opened from inside an active Lobby).
Future<void> openDesignSettingsPage(
  BuildContext context,
  GameController controller, {
  bool showDebugModeSetting = false,
}) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => ListenableBuilder(
        listenable: controller,
        builder: (pageCtx, _) {
          final isJetLag = controller.themeMode == AppThemeMode.jetLag;
          return Scaffold(
            backgroundColor: isJetLag ? jetLagLightBlueTagColor : null,
            appBar: AppBar(
              title: const Text('Settings'),
            ),
            body: SafeArea(
              top: false,
              child: SettingsTab(
                controller: controller,
                designOnly: true,
                showDebugModeSetting: showDebugModeSetting,
              ),
            ),
          );
        },
      ),
    ),
  );
}

Widget _buildLandmarkTagChip(
  BuildContext context, {
  required String label,
  required bool selected,
  required ValueChanged<bool> onSelected,
}) {
  final theme = Theme.of(context);
  final cs = theme.colorScheme;
  final isDark = theme.brightness == Brightness.dark;
  return FilterChip(
    visualDensity: VisualDensity.compact,
    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    selectedColor: cs.primary,
    checkmarkColor: cs.onPrimary,
    labelStyle: selected
        ? TextStyle(color: cs.onPrimary, fontWeight: FontWeight.w600)
        : (isDark ? const TextStyle(color: Colors.white) : null),
    label: Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
    selected: selected,
    onSelected: onSelected,
  );
}

/// Theme selector card shared between the Settings tab and Main Menu Settings sheet.
class AppearanceSettingsCard extends StatelessWidget {
  const AppearanceSettingsCard({super.key, required this.controller});

  final GameController controller;

  @override
  Widget build(BuildContext context) {
    final themeMode = controller.themeMode;
    final isJetLag = themeMode == AppThemeMode.jetLag;
    Widget buildCard(BuildContext panelCtx) {
      final accent =
          isJetLag ? Colors.white : Theme.of(panelCtx).colorScheme.primary;
      return Card(
        color: isJetLag ? jetLagNavyColor : null,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.palette_outlined, color: accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Appearance',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(panelCtx).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: isJetLag ? Colors.white : null,
                          ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<AppThemeMode>(
                key: ValueKey('app_theme_${themeMode.name}'),
                isExpanded: true,
                initialValue: themeMode,
                dropdownColor: isJetLag ? const Color(0xFF283A4E) : null,
                iconEnabledColor: isJetLag ? Colors.white : null,
                style: isJetLag
                    ? Theme.of(panelCtx)
                        .textTheme
                        .bodyLarge
                        ?.copyWith(color: Colors.white)
                    : null,
                decoration: const InputDecoration(
                  labelText: 'Theme',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: [
                  for (final mode in AppThemeMode.values)
                    DropdownMenuItem<AppThemeMode>(
                      value: mode,
                      child: Row(
                        children: [
                          switch (mode) {
                            AppThemeMode.light => Icon(
                                Icons.light_mode,
                                size: 18,
                                color: isJetLag ? Colors.white : null,
                              ),
                            AppThemeMode.dark => Icon(
                                Icons.dark_mode,
                                size: 18,
                                color: isJetLag ? Colors.white : null,
                              ),
                            AppThemeMode.jetLag => Image.asset(
                                'assets/images/jetlag_emblem.png',
                                width: 18,
                                height: 18,
                                fit: BoxFit.contain,
                              ),
                          },
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              mode.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: isJetLag
                                  ? const TextStyle(color: Colors.white)
                                  : null,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
                onChanged: (mode) {
                  if (mode != null) {
                    controller.setThemeMode(mode);
                  }
                },
              ),
            ],
          ),
        ),
      );
    }

    return isJetLag
        ? Theme(
            data: jetLagDarkBlueTheme(context),
            child: Builder(builder: buildCard),
          )
        : buildCard(context);
  }
}
