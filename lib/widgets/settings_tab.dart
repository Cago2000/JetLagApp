import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../models/question_models.dart';
import '../services/background_lobby_service.dart';
import '../state/game_controller.dart';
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
              DefaultNameSettingsCard(controller: controller),
              const SizedBox(height: 12),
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
              GpsSettingsCard(controller: controller),
              if (controller.gpsTrackingMode == GpsTrackingMode.background)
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
              const KeyboardInsetSpacer(extra: 12),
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
        SwitchListTile.adaptive(
          key: const Key('settings_gps_trail_switch'),
          contentPadding: EdgeInsets.zero,
          title: const Text('My GPS Trail (Local)'),
          subtitle: Text(
            game.gpsTrail.isNotEmpty
                ? '${GeoMath.formatMeters(game.gpsTrailDistanceMeters)} • ${game.gpsTrail.length} pts (device only)'
                : 'Draws your local travel path (never shared)',
          ),
          value: controller.showGpsTrail,
          onChanged: controller.setShowGpsTrail,
        ),
        if (game.gpsTrail.isNotEmpty)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              key: const Key('settings_clear_gps_trail_btn'),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                minimumSize: const Size(0, 30),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () {
                appHapticLight();
                controller.clearGpsTrail();
              },
              icon: const Icon(Icons.delete_outline, size: 16),
              label: const Text('Clear Trail'),
            ),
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
    final cleaned = GameController.normalizeRelayUrlInput(raw);
    if (!GameController.isValidRelayUrlInput(cleaned)) {
      setState(() {
        _validationError = 'Enter a valid https:// Firebase Database URL.';
      });
      return;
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

/// Default player name card placed at the top of Settings so hosting or
/// joining lobbies automatically prefills the user's preferred name.
class DefaultNameSettingsCard extends StatefulWidget {
  const DefaultNameSettingsCard({super.key, required this.controller});

  final GameController controller;

  @override
  State<DefaultNameSettingsCard> createState() =>
      _DefaultNameSettingsCardState();
}

class _DefaultNameSettingsCardState extends State<DefaultNameSettingsCard> {
  late final TextEditingController _nameController;
  late final FocusNode _focusNode;
  String _lastSyncedName = '';

  @override
  void initState() {
    super.initState();
    _lastSyncedName = widget.controller.defaultPlayerName;
    _nameController = TextEditingController(text: _lastSyncedName);
    _focusNode = FocusNode();
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _saveName(String raw) async {
    await widget.controller.setDefaultPlayerName(raw);
    if (!mounted) return;
    _lastSyncedName = widget.controller.defaultPlayerName;
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final currentSaved = controller.defaultPlayerName;
    if (currentSaved != _lastSyncedName && !_focusNode.hasFocus) {
      _lastSyncedName = currentSaved;
      _nameController.text = currentSaved;
    }

    final isJetLag = controller.themeMode == AppThemeMode.jetLag;
    Widget buildCard(BuildContext panelCtx) {
      final theme = Theme.of(panelCtx);
      final accent = isJetLag ? Colors.white : theme.colorScheme.primary;
      return Card(
        color: isJetLag ? jetLagNavyColor : null,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.person_outline, color: accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Default Name',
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
              const SizedBox(height: 8),
              TextField(
                key: const Key('settings_default_name_field'),
                controller: _nameController,
                focusNode: _focusNode,
                maxLength: 32,
                style: isJetLag ? const TextStyle(color: Colors.white) : null,
                decoration: InputDecoration(
                  labelText: 'Player Name',
                  hintText: 'e.g. Alex (used when hosting or joining)',
                  counterText: '',
                  border: const OutlineInputBorder(),
                  isDense: true,
                  suffixIcon: _nameController.text.isNotEmpty
                      ? IconButton(
                          tooltip: 'Clear name',
                          icon: const Icon(Icons.clear, size: 18),
                          onPressed: () {
                            _nameController.clear();
                            _saveName('');
                            setState(() {});
                          },
                        )
                      : null,
                ),
                onChanged: (val) {
                  setState(() {});
                  _saveName(val);
                },
                onSubmitted: _saveName,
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

/// Single global GPS control in Settings with three modes: Off,
/// Only while using app, and Background GPS. Defaults to Off on install.
class GpsSettingsCard extends StatelessWidget {
  const GpsSettingsCard({super.key, required this.controller});

  final GameController controller;

  static Key _optionKey(GpsTrackingMode mode) {
    switch (mode) {
      case GpsTrackingMode.off:
        return const Key('settings_gps_mode_off');
      case GpsTrackingMode.whileUsingApp:
        return const Key('settings_gps_mode_while_using');
      case GpsTrackingMode.background:
        return const Key('settings_gps_mode_background');
    }
  }

  static String _optionSubtitle(GpsTrackingMode mode) {
    switch (mode) {
      case GpsTrackingMode.off:
        return 'GPS is off everywhere to save battery.';
      case GpsTrackingMode.whileUsingApp:
        return 'Shares GPS in active lobbies while the app is open.';
      case GpsTrackingMode.background:
        return 'Keeps sharing GPS in active lobbies when minimized or closed.';
    }
  }

  static IconData _headerIcon(GpsTrackingMode mode) {
    switch (mode) {
      case GpsTrackingMode.off:
        return Icons.gps_off;
      case GpsTrackingMode.whileUsingApp:
        return Icons.gps_not_fixed;
      case GpsTrackingMode.background:
        return Icons.gps_fixed;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isJetLag = controller.themeMode == AppThemeMode.jetLag;
    Widget buildCard(BuildContext panelCtx) {
      final theme = Theme.of(panelCtx);
      final accent = isJetLag ? Colors.white : theme.colorScheme.primary;
      final selectedAccent =
          isJetLag ? JetLagPalette.activeOrange : theme.colorScheme.primary;
      final mode = controller.gpsTrackingMode;
      final isDark = theme.brightness == Brightness.dark;
      return Card(
        color: isJetLag ? jetLagNavyColor : null,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(_headerIcon(mode), color: accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'GPS',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: isJetLag ? Colors.white : null,
                      ),
                    ),
                  ),
                  if (controller.isLocating)
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              for (var i = 0; i < GpsTrackingMode.values.length; i++) ...[
                if (i > 0) const SizedBox(height: 6),
                Builder(
                  builder: (ctx) {
                    final option = GpsTrackingMode.values[i];
                    final selected = mode == option;
                    return Semantics(
                      selected: selected,
                      inMutuallyExclusiveGroup: true,
                      child: InkWell(
                        key: _optionKey(option),
                        borderRadius: BorderRadius.circular(10),
                        onTap: controller.isLocating
                            ? null
                            : () => controller.setGpsTrackingMode(option),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: selected
                                ? selectedAccent.withValues(
                                    alpha: isDark ? 0.18 : 0.10,
                                  )
                                : (isJetLag
                                    ? JetLagPalette.navyElevated
                                        .withValues(alpha: 0.45)
                                    : theme.colorScheme.surfaceContainerHighest
                                        .withValues(alpha: 0.35)),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: selected
                                  ? selectedAccent
                                  : theme.colorScheme.outlineVariant,
                              width: selected ? 1.5 : 1,
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 1),
                                child: Icon(
                                  selected
                                      ? Icons.radio_button_checked
                                      : Icons.radio_button_unchecked,
                                  size: 20,
                                  color: selected
                                      ? selectedAccent
                                      : (isJetLag
                                          ? Colors.white60
                                          : theme.colorScheme.onSurfaceVariant),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      option.label,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                        fontWeight: selected
                                            ? FontWeight.w700
                                            : FontWeight.w600,
                                        color: isJetLag ? Colors.white : null,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      _optionSubtitle(option),
                                      style:
                                          theme.textTheme.bodySmall?.copyWith(
                                        color: isJetLag
                                            ? Colors.white70
                                            : theme
                                                .colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
              if (mode != GpsTrackingMode.off &&
                  controller.locationError != null) ...[
                const SizedBox(height: 8),
                Text(
                  controller.locationError!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: isDark ? Colors.orange.shade200 : Colors.red.shade700,
                  ),
                ),
              ],
              if (!kIsWeb &&
                  defaultTargetPlatform == TargetPlatform.android) ...[
                const Divider(height: 18),
                Text(
                  'Phone Settings',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: isJetLag
                        ? Colors.white70
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    OutlinedButton.icon(
                      key: const Key('settings_open_app_permissions_btn'),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                      ),
                      onPressed: BackgroundLobbyService.openAppSettings,
                      icon: const Icon(
                        Icons.admin_panel_settings_outlined,
                        size: 16,
                      ),
                      label: const Text('App Permissions'),
                    ),
                    OutlinedButton.icon(
                      key: const Key('settings_open_battery_settings_btn'),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                      ),
                      onPressed: BackgroundLobbyService.openBatterySettings,
                      icon: const Icon(Icons.battery_charging_full, size: 16),
                      label: const Text('Battery'),
                    ),
                    OutlinedButton.icon(
                      key: const Key('settings_open_gps_settings_btn'),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                      ),
                      onPressed:
                          BackgroundLobbyService.openLocationSourceSettings,
                      icon: const Icon(Icons.location_on_outlined, size: 16),
                      label: const Text('Phone GPS'),
                    ),
                  ],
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
