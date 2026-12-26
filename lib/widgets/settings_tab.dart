import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/question_models.dart';
import '../state/game_controller.dart';
import 'map_hud_widgets.dart';
import 'ui_kit.dart';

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
        final isJetLag = controller.themeMode == AppThemeMode.jetLag;
        final headerIconColor =
            isJetLag ? Colors.white : Theme.of(context).colorScheme.primary;
        final showDefaultSyncServer = (designOnly && !showDebugModeSetting) ||
            !controller.lobby.enabled ||
            controller.lobby.isHost;
        Widget buildList(BuildContext panelCtx) {
          final panelTheme = Theme.of(panelCtx);
          final titleStyle = panelTheme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
            color: isJetLag ? Colors.white : null,
          );
          return TransitGridBackdrop(
            showRadarRings: false,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
              children: [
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
              ],
              const SizedBox(height: 12),
              BackgroundGpsSettingsCard(controller: controller),
              if (!designOnly)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: BackgroundReadinessBanner(),
                ),
              if (showDefaultSyncServer) ...[
                const SizedBox(height: 12),
                SyncServerSettingsCard(controller: controller),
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
          ),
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
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Rail Lines'),
          subtitle: controller.isFetchingRailTracks
              ? const Text('Loading public transit rails...')
              : (controller.railTrackFetchError != null
                  ? Text(
                      controller.railTrackFetchError!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    )
                  : null),
          value: game.showRailsOnMap,
          onChanged: controller.setShowRailsOnMap,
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
                dropdownColor: isJetLag ? JetLagPalette.navyElevated : null,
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

/// Configurable Firebase Realtime Database / sync relay URL card shared
/// between Main Menu Settings and the in-game Settings tab.
class SyncServerSettingsCard extends StatefulWidget {
  const SyncServerSettingsCard({super.key, required this.controller});

  final GameController controller;

  @override
  State<SyncServerSettingsCard> createState() => _SyncServerSettingsCardState();
}

class _SyncServerSettingsCardState extends State<SyncServerSettingsCard> {
  late final TextEditingController _urlController;
  String _lastSyncedUrl = '';
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _lastSyncedUrl = widget.controller.defaultRelayBaseUrl;
    _urlController = TextEditingController(text: _lastSyncedUrl);
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _saveUrl([String? overrideValue]) async {
    final raw = overrideValue ?? _urlController.text;
    final cleaned = raw.trim().replaceAll(RegExp(r'/+$'), '');
    if (cleaned.isNotEmpty) {
      final parsed = Uri.tryParse(cleaned);
      final validScheme =
          parsed != null && (parsed.scheme == 'https' || parsed.scheme == 'http');
      if (!validScheme || parsed.host.trim().isEmpty) {
        setState(() {
          _validationError = 'Enter a valid https:// Firebase Database URL.';
        });
        return;
      }
    }
    setState(() => _validationError = null);
    await widget.controller.setDefaultRelayBaseUrl(cleaned);
    if (!mounted) return;
    _lastSyncedUrl = widget.controller.defaultRelayBaseUrl;
    _urlController.text = _lastSyncedUrl;
    showAppSnackBar(
      context,
      _lastSyncedUrl.isEmpty
          ? 'Default sync server URL cleared.'
          : 'Default sync server URL saved.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final currentSaved = controller.defaultRelayBaseUrl;
    if (currentSaved != _lastSyncedUrl &&
        _urlController.text.trim() == _lastSyncedUrl) {
      _lastSyncedUrl = currentSaved;
      _urlController.text = currentSaved;
    }

    final themeMode = controller.themeMode;
    final isJetLag = themeMode == AppThemeMode.jetLag;
    Widget buildCard(BuildContext panelCtx) {
      final theme = Theme.of(panelCtx);
      final accent = isJetLag ? Colors.white : theme.colorScheme.primary;
      final isConfigured = currentSaved.trim().isNotEmpty;
      final statusText = !isConfigured
          ? 'Not set — autofills when creating a lobby. Joiners use the host\'s lobby URL.'
          : controller.isFirebaseSecurityActive
              ? 'Default for new lobbies • Auth & App Check active'
              : 'Default for new lobbies • joiners use the host\'s lobby URL';
      return Card(
        color: isJetLag ? jetLagNavyColor : null,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.cloud_outlined, color: accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Default Sync Server',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: isJetLag ? Colors.white : null,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                statusText,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: isConfigured
                      ? (isJetLag
                          ? Colors.tealAccent.shade200
                          : Colors.teal.shade700)
                      : (isJetLag
                          ? Colors.amber.shade200
                          : theme.colorScheme.onSurfaceVariant),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('settings_firebase_url_field'),
                controller: _urlController,
                keyboardType: TextInputType.url,
                autocorrect: false,
                enableSuggestions: false,
                style: isJetLag ? const TextStyle(color: Colors.white) : null,
                decoration: InputDecoration(
                  labelText: 'Default Firebase Database URL',
                  hintText:
                      'https://your-project-default-rtdb.firebasedatabase.app',
                  errorText: _validationError,
                  border: const OutlineInputBorder(),
                  isDense: true,
                  suffixIcon: currentSaved.isNotEmpty || _urlController.text.isNotEmpty
                      ? IconButton(
                          tooltip: 'Clear URL',
                          icon: const Icon(Icons.clear, size: 18),
                          onPressed: () {
                            _urlController.clear();
                            _saveUrl('');
                          },
                        )
                      : null,
                ),
                onChanged: (_) {
                  if (_validationError != null) {
                    setState(() => _validationError = null);
                  }
                },
                onSubmitted: (_) => _saveUrl(),
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.tonalIcon(
                  key: const Key('settings_save_firebase_url_btn'),
                  onPressed: () => _saveUrl(),
                  icon: const Icon(Icons.save_outlined, size: 18),
                  label: const Text('Save URL'),
                ),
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

/// Global toggle controlling whether device GPS continues sending to active
/// lobbies when the app is minimized or closed. Defaults to OFF on install.
class BackgroundGpsSettingsCard extends StatelessWidget {
  const BackgroundGpsSettingsCard({super.key, required this.controller});

  final GameController controller;

  @override
  Widget build(BuildContext context) {
    final isJetLag = controller.themeMode == AppThemeMode.jetLag;
    Widget buildCard(BuildContext panelCtx) {
      final theme = Theme.of(panelCtx);
      final accent = isJetLag ? Colors.white : theme.colorScheme.primary;
      final enabled = controller.backgroundGpsEnabled;
      return Card(
        color: isJetLag ? jetLagNavyColor : null,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    enabled ? Icons.gps_fixed : Icons.gps_off,
                    color: accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Background GPS',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: isJetLag ? Colors.white : null,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              SwitchListTile.adaptive(
                key: const Key('settings_background_gps_switch'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('Send GPS in Background'),
                subtitle: Text(
                  enabled
                      ? 'Active — sends GPS in background for active lobbies with GPS on. Turning off disables GPS in all lobbies.'
                      : 'Off — GPS only sends while open in a lobby with GPS on.',
                ),
                value: enabled,
                onChanged: controller.setBackgroundGpsEnabled,
              ),
              if (!enabled && controller.hasAnyLobbyWithGpsEnabled) ...[
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.tonalIcon(
                    key: const Key('settings_stop_all_lobby_gps_btn'),
                    onPressed: controller.stopAllLobbyGps,
                    icon: const Icon(Icons.gps_off, size: 18),
                    label: const Text('Stop GPS in All Lobbies'),
                  ),
                ),
              ],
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
