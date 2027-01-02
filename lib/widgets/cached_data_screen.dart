import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../models/cached_region_models.dart';
import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../models/question_models.dart';
import '../services/app_tile_provider.dart';
import '../services/lobby_sync_service.dart';
import '../state/game_controller.dart';
import 'ui_kit.dart';

/// Opens the Main Menu Cached Data management page.
Future<void> openCachedDataPage(
  BuildContext context,
  GameController controller,
) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => CachedDataScreen(controller: controller),
    ),
  );
}

/// Lists all offline cached regions/cities grouped by category so the user
/// can inspect, edit, or delete individual items, regions, or all cached data.
class CachedDataScreen extends StatefulWidget {
  const CachedDataScreen({super.key, required this.controller});

  final GameController controller;

  @override
  State<CachedDataScreen> createState() => _CachedDataScreenState();
}

class _CachedDataScreenState extends State<CachedDataScreen> {
  GameController get controller => widget.controller;
  int? _offlineCacheBytes;
  bool _clearingOfflineCache = false;
  bool _organizingLegacy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(controller.syncActiveLobbiesWithFirebase());
      unawaited(_refreshOfflineCacheBytes());
    });
  }

  Future<void> _refreshOfflineCacheBytes() async {
    final bytes = await controller.offlineDiskCacheBytes();
    if (!mounted) return;
    setState(() => _offlineCacheBytes = bytes);
  }

  Future<bool> _confirmAction(
    BuildContext context, {
    required String title,
    required String message,
    required String confirmLabel,
  }) =>
      showConfirmDialog(
        context: context,
        title: title,
        message: message,
        confirmLabel: confirmLabel,
        isDestructive: true,
      );

  Future<({String name, GeoPoint? location})?> _promptEditItem(
    BuildContext context, {
    required String title,
    required String initialName,
    GeoPoint? initialLocation,
  }) =>
      showAppDialog<({String name, GeoPoint? location})>(
        context: context,
        builder: (_) => _EditCachedItemDialog(
          title: title,
          initialName: initialName,
          initialLocation: initialLocation,
        ),
      );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final isJetLag = controller.themeMode == AppThemeMode.jetLag;
        final regions = controller.cachedRegions;
        final activeLobbies = controller.activeLobbyGames;

        Widget buildBody(BuildContext themedCtx) {
          return Scaffold(
            appBar: AppBar(
              title: const Text('Cached Data & Lobbies'),
            ),
            body: SafeArea(
              top: false,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                children: [
                  _ActiveLobbiesCard(
                    controller: controller,
                    activeLobbies: activeLobbies,
                    isJetLag: isJetLag,
                    onConfirmLeave: (code, label) => _confirmAction(
                      themedCtx,
                      title: 'Leave Lobby?',
                      message:
                          'Leave "$label" ($code)? This device will stop syncing updates and GPS for that lobby.',
                      confirmLabel: 'Leave Lobby',
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (regions.isEmpty)
                    const EmptyStatePanel(
                      icon: Icons.folder_off_outlined,
                      title: 'No cached cities yet.',
                      subtitle:
                          'Search and load city data in Game Setup to cache it here for offline reuse.',
                    )
                  else ...() {
                    final grouped = _groupCachedCities(regions);
                    final widgets = <Widget>[];
                    for (final country in grouped.countries) {
                      if (widgets.isNotEmpty) {
                        widgets.add(const SizedBox(height: 12));
                      }
                      widgets.add(
                        _CachedCountryCard(
                          group: country,
                          initiallyExpanded: grouped.countries.length == 1,
                          controller: controller,
                          isJetLag: isJetLag,
                          onConfirmDelete: _confirmAction,
                          onPromptEdit: _promptEditItem,
                        ),
                      );
                    }
                    if (grouped.uncategorized.isNotEmpty) {
                      final canOrganize = grouped.uncategorized
                          .any((c) => c.points.length >= 3);
                      if (canOrganize) {
                        if (widgets.isNotEmpty) {
                          widgets.add(const SizedBox(height: 12));
                        }
                        widgets.add(
                          Card(
                            margin: EdgeInsets.zero,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.public, size: 18),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      'Group older cached cities by country & state',
                                      style: Theme.of(themedCtx)
                                          .textTheme
                                          .bodySmall,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  OutlinedButton(
                                    onPressed: _organizingLegacy
                                        ? null
                                        : () async {
                                            setState(
                                              () => _organizingLegacy = true,
                                            );
                                            await controller
                                                .backfillCachedRegionLocations();
                                            if (mounted) {
                                              setState(
                                                () => _organizingLegacy = false,
                                              );
                                            }
                                          },
                                    style: OutlinedButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                      ),
                                    ),
                                    child: _organizingLegacy
                                        ? const SizedBox(
                                            width: 14,
                                            height: 14,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Text('Group'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }
                    }
                    for (final city in grouped.uncategorized) {
                      if (widgets.isNotEmpty) {
                        widgets.add(const SizedBox(height: 12));
                      }
                      widgets.add(
                        _CachedRegionCard(
                          region: city,
                          controller: controller,
                          isJetLag: isJetLag,
                          onConfirmDelete: _confirmAction,
                          onPromptEdit: _promptEditItem,
                        ),
                      );
                    }
                    return widgets;
                  }(),
                  const SizedBox(height: 12),
                  _OfflineStorageCard(
                    bytes: _offlineCacheBytes,
                    isClearing: _clearingOfflineCache,
                    isJetLag: isJetLag,
                    onClear: () async {
                      final ok = await _confirmAction(
                        themedCtx,
                        title: 'Clear Map Tiles & HTTP Cache?',
                        message:
                            'Clears downloaded map tiles and raw Overpass/Nominatim HTTP responses. Your saved Cached Cities stay intact.',
                        confirmLabel: 'Clear Cache',
                      );
                      if (!ok || !mounted) return;
                      setState(() => _clearingOfflineCache = true);
                      await controller.clearOfflineHttpAndTileCaches();
                      await _refreshOfflineCacheBytes();
                      if (!mounted || !themedCtx.mounted) return;
                      setState(() => _clearingOfflineCache = false);
                      showAppSnackBar(
                        themedCtx,
                        'Offline map tiles & HTTP cache cleared.',
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  _GameBackupRestoreCard(
                    controller: controller,
                    isJetLag: isJetLag,
                  ),
                ],
              ),
            ),
            bottomNavigationBar: BottomBarSurface(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.red.shade700,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: regions.isEmpty
                    ? null
                    : () async {
                        final ok = await _confirmAction(
                          themedCtx,
                          title: 'Clear All Cached Data?',
                          message:
                              'This will remove all cached cities, stations, districts, landmarks, elevation grids, map tiles, and offline HTTP caches.',
                          confirmLabel: 'Clear All',
                        );
                        if (!ok || !themedCtx.mounted) return;
                        await controller.clearAllCachedData();
                        await _refreshOfflineCacheBytes();
                        if (!themedCtx.mounted) return;
                        showAppSnackBar(
                          themedCtx,
                          'All cached data cleared.',
                        );
                      },
                icon: const Icon(Icons.delete_sweep_outlined),
                label: const Text('Clear All Cached Data'),
              ),
            ),
          );
        }

        return isJetLag
            ? Theme(
                data: jetLagDarkBlueTheme(context),
                child: Builder(builder: buildBody),
              )
            : buildBody(context);
      },
    );
  }
}

class _OfflineStorageCard extends StatelessWidget {
  const _OfflineStorageCard({
    required this.bytes,
    required this.isClearing,
    required this.isJetLag,
    required this.onClear,
  });

  final int? bytes;
  final bool isClearing;
  final bool isJetLag;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final accent = isJetLag ? Colors.white : cs.primary;
    final subtitleStyle = theme.textTheme.bodySmall?.copyWith(
      color: isJetLag ? const Color(0xFFD1D5DB) : cs.onSurfaceVariant,
    );
    final sizeLabel = bytes == null ? 'Checking…' : formatByteCount(bytes!);

    return Card(
      key: const Key('offline_storage_cache_card'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Icon(Icons.layers_outlined, color: accent),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Map Tiles & API Cache',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: isJetLag ? Colors.white : null,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Offline tiles & queries: $sizeLabel',
                    style: subtitleStyle,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              key: const Key('clear_offline_tile_cache_btn'),
              onPressed: (isClearing || (bytes ?? 0) == 0) ? null : onClear,
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              child: isClearing
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Clear'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActiveLobbiesCard extends StatelessWidget {
  const _ActiveLobbiesCard({
    required this.controller,
    required this.activeLobbies,
    required this.isJetLag,
    required this.onConfirmLeave,
  });

  final GameController controller;
  final List<JetLagGame> activeLobbies;
  final bool isJetLag;
  final Future<bool> Function(String code, String label) onConfirmLeave;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final accent = isJetLag ? Colors.white : cs.primary;
    final dangerColor =
        (isDark || isJetLag) ? Colors.red.shade300 : Colors.red.shade700;
    final subtitleStyle = theme.textTheme.bodySmall?.copyWith(
      color: isJetLag ? const Color(0xFFD1D5DB) : cs.onSurfaceVariant,
    );

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.groups_outlined, color: accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Active Lobbies',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: isJetLag ? Colors.white : null,
                    ),
                  ),
                ),
                if (controller.isSyncingActiveLobbies)
                  Padding(
                    padding: const EdgeInsets.all(6),
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: accent,
                      ),
                    ),
                  )
                else if (activeLobbies.isNotEmpty)
                  IconButton(
                    key: const Key('active_lobbies_sync_button'),
                    tooltip: 'Sync active lobbies with Firebase',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints.tightFor(
                      width: 32,
                      height: 32,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: () =>
                        controller.syncActiveLobbiesWithFirebase(),
                    icon: Icon(Icons.refresh, size: 19, color: accent),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            if (activeLobbies.isEmpty)
              Text(
                'No active lobbies on this device.',
                style: subtitleStyle,
              )
            else ...[
              Text(
                'Leaving removes this device from that lobby and stops its background updates.',
                style: subtitleStyle,
              ),
              const SizedBox(height: 10),
              for (var i = 0; i < activeLobbies.length; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                _ActiveLobbyTile(
                  lobbyGame: activeLobbies[i],
                  isMostRecent: i == 0,
                  isActiveGame: activeLobbies[i].id == controller.activeGame.id,
                  isJetLag: isJetLag,
                  dangerColor: dangerColor,
                  onOpen: activeLobbies[i].id == controller.activeGame.id
                      ? null
                      : () async {
                          appHapticSelection();
                          await controller.switchGame(activeLobbies[i].id);
                          if (context.mounted && Navigator.of(context).canPop()) {
                            Navigator.of(context).pop();
                          }
                        },
                  onCopyCode: () async {
                    final code = LobbySyncService.normalizeRoomCode(
                      activeLobbies[i].lobby.roomCode,
                    );
                    await Clipboard.setData(ClipboardData(text: code));
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Copied room code $code')),
                    );
                  },
                  onLeave: () async {
                    final game = activeLobbies[i];
                    final code =
                        LobbySyncService.normalizeRoomCode(game.lobby.roomCode);
                    final label = game.name.trim().isEmpty
                        ? 'Lobby $code'
                        : game.name.trim();
                    final ok = await onConfirmLeave(code, label);
                    if (ok) {
                      await controller.leaveLobbyByGameId(game.id);
                    }
                  },
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _ActiveLobbyTile extends StatelessWidget {
  const _ActiveLobbyTile({
    required this.lobbyGame,
    required this.isMostRecent,
    required this.isActiveGame,
    required this.isJetLag,
    required this.dangerColor,
    required this.onCopyCode,
    required this.onLeave,
    this.onOpen,
  });

  final JetLagGame lobbyGame;
  final bool isMostRecent;
  final bool isActiveGame;
  final bool isJetLag;
  final Color dangerColor;
  final VoidCallback onCopyCode;
  final VoidCallback onLeave;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final code = LobbySyncService.normalizeRoomCode(lobbyGame.lobby.roomCode);
    final displayName =
        lobbyGame.name.trim().isEmpty ? 'Lobby $code' : lobbyGame.name.trim();
    final borderColor = isMostRecent
        ? (isJetLag ? Colors.amber.shade300 : cs.primary)
        : (isJetLag
            ? Colors.white.withValues(alpha: 0.18)
            : cs.outlineVariant);
    final tileColor = isJetLag
        ? jetLagLightBlueTagColor.withValues(alpha: isMostRecent ? 0.55 : 0.35)
        : (isMostRecent
            ? cs.primaryContainer.withValues(alpha: 0.32)
            : cs.surfaceContainerLow);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tileColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: borderColor,
          width: isMostRecent ? 1.5 : 1,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      displayName,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: isJetLag ? Colors.white : null,
                      ),
                    ),
                    if (isMostRecent)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: isJetLag
                              ? Colors.amber.shade300
                              : cs.primary,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          'Most Recent',
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: isJetLag
                                ? const Color(0xFF1A2634)
                                : cs.onPrimary,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  '$code • ${lobbyGame.role.label} • ${lobbyGame.phase.label}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: isJetLag
                        ? const Color(0xFFE5E7EB)
                        : cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            key: Key('copy_lobby_code_$code'),
            tooltip: 'Copy room code',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 34, height: 34),
            padding: EdgeInsets.zero,
            onPressed: onCopyCode,
            icon: Icon(
              Icons.copy,
              size: 16,
              color: isJetLag ? Colors.white70 : cs.onSurfaceVariant,
            ),
          ),
          if (!isActiveGame && onOpen != null) ...[
            const SizedBox(width: 4),
            OutlinedButton(
              key: Key('open_lobby_$code'),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              ),
              onPressed: onOpen,
              child: const Text('Open'),
            ),
          ],
          const SizedBox(width: 6),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: dangerColor,
              side: BorderSide(color: dangerColor.withValues(alpha: 0.7)),
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            ),
            onPressed: onLeave,
            icon: const Icon(Icons.logout, size: 16),
            label: const Text('Leave'),
          ),
        ],
      ),
    );
  }
}

class _StateCachedGroup {
  const _StateCachedGroup({
    required this.stateName,
    required this.cities,
  });

  final String stateName;
  final List<CachedRegionData> cities;
}

class _CountryCachedGroup {
  const _CountryCachedGroup({
    required this.countryName,
    required this.states,
    required this.directCities,
  });

  final String countryName;
  final List<_StateCachedGroup> states;
  final List<CachedRegionData> directCities;

  List<CachedRegionData> get allCities => [
        for (final s in states) ...s.cities,
        ...directCities,
      ];
}

({
  List<_CountryCachedGroup> countries,
  List<CachedRegionData> uncategorized,
}) _groupCachedCities(List<CachedRegionData> regions) {
  final countryDisplay = <String, String>{};
  final statesByCountry = <String, Map<String, List<CachedRegionData>>>{};
  final stateDisplay = <String, Map<String, String>>{};
  final directByCountry = <String, List<CachedRegionData>>{};
  final uncategorized = <CachedRegionData>[];

  for (final r in regions) {
    final country = r.country.trim();
    if (country.isEmpty) {
      uncategorized.add(r);
      continue;
    }
    final cKey = country.toLowerCase();
    countryDisplay.putIfAbsent(cKey, () => country);
    final state = r.state.trim();
    if (state.isEmpty) {
      (directByCountry[cKey] ??= []).add(r);
    } else {
      final sKey = state.toLowerCase();
      (stateDisplay[cKey] ??= {}).putIfAbsent(sKey, () => state);
      ((statesByCountry[cKey] ??= {})[sKey] ??= []).add(r);
    }
  }

  final countryKeys = countryDisplay.keys.toList()
    ..sort(
      (a, b) => countryDisplay[a]!
          .toLowerCase()
          .compareTo(countryDisplay[b]!.toLowerCase()),
    );

  final countries = <_CountryCachedGroup>[];
  for (final cKey in countryKeys) {
    final statesMap = statesByCountry[cKey] ?? const {};
    final stateNameMap = stateDisplay[cKey] ?? const {};
    final stateKeys = statesMap.keys.toList()
      ..sort(
        (a, b) => stateNameMap[a]!
            .toLowerCase()
            .compareTo(stateNameMap[b]!.toLowerCase()),
      );
    final states = [
      for (final sKey in stateKeys)
        _StateCachedGroup(
          stateName: stateNameMap[sKey]!,
          cities: List<CachedRegionData>.from(statesMap[sKey]!)
            ..sort(
              (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
            ),
        ),
    ];
    final direct = List<CachedRegionData>.from(
      directByCountry[cKey] ?? const <CachedRegionData>[],
    )..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    countries.add(
      _CountryCachedGroup(
        countryName: countryDisplay[cKey]!,
        states: states,
        directCities: direct,
      ),
    );
  }

  return (countries: countries, uncategorized: uncategorized);
}

class _CachedCountryCard extends StatelessWidget {
  const _CachedCountryCard({
    required this.group,
    required this.initiallyExpanded,
    required this.controller,
    required this.isJetLag,
    required this.onConfirmDelete,
    required this.onPromptEdit,
  });

  final _CountryCachedGroup group;
  final bool initiallyExpanded;
  final GameController controller;
  final bool isJetLag;
  final Future<bool> Function(
    BuildContext context, {
    required String title,
    required String message,
    required String confirmLabel,
  }) onConfirmDelete;
  final Future<({String name, GeoPoint? location})?> Function(
    BuildContext context, {
    required String title,
    required String initialName,
    GeoPoint? initialLocation,
  }) onPromptEdit;

  String _subtitleText() {
    final cityCount = group.allCities.length;
    final stateCount = group.states.length;
    final cityLabel = '$cityCount ${cityCount == 1 ? 'city' : 'cities'}';
    if (stateCount == 0) return cityLabel;
    final stateLabel = '$stateCount ${stateCount == 1 ? 'state' : 'states'}';
    return '$stateLabel • $cityLabel';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = isJetLag ? Colors.white : theme.colorScheme.primary;
    final cKey = group.countryName.toLowerCase();

    return Card(
      key: Key('cached_country_card_$cKey'),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: theme.copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          key: PageStorageKey<String>('cached_country_$cKey'),
          initiallyExpanded: initiallyExpanded,
          leading: Icon(Icons.public, color: accent),
          title: Text(
            group.countryName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          subtitle: Text(
            _subtitleText(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall,
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'Delete all in ${group.countryName}',
                visualDensity: VisualDensity.compact,
                onPressed: () async {
                  final cities = group.allCities;
                  final ok = await onConfirmDelete(
                    context,
                    title: 'Delete all in "${group.countryName}"?',
                    message:
                        'Remove cached data for ${cities.length} ${cities.length == 1 ? 'city' : 'cities'} in ${group.countryName}.',
                    confirmLabel: 'Delete',
                  );
                  if (ok) {
                    await controller.deleteCachedRegions(
                      cities.map((c) => c.id),
                    );
                  }
                },
                icon: Icon(
                  Icons.delete_outline,
                  size: 19,
                  color: Colors.red.shade400,
                ),
              ),
              const Icon(Icons.expand_more),
            ],
          ),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          children: [
            for (var i = 0; i < group.states.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              _CachedStateCard(
                countryKey: cKey,
                group: group.states[i],
                initiallyExpanded: group.states.length == 1,
                controller: controller,
                isJetLag: isJetLag,
                onConfirmDelete: onConfirmDelete,
                onPromptEdit: onPromptEdit,
              ),
            ],
            for (var i = 0; i < group.directCities.length; i++) ...[
              if (i > 0 || group.states.isNotEmpty) const SizedBox(height: 8),
              _CachedRegionCard(
                region: group.directCities[i],
                controller: controller,
                isJetLag: isJetLag,
                isNested: true,
                onConfirmDelete: onConfirmDelete,
                onPromptEdit: onPromptEdit,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CachedStateCard extends StatelessWidget {
  const _CachedStateCard({
    required this.countryKey,
    required this.group,
    required this.initiallyExpanded,
    required this.controller,
    required this.isJetLag,
    required this.onConfirmDelete,
    required this.onPromptEdit,
  });

  final String countryKey;
  final _StateCachedGroup group;
  final bool initiallyExpanded;
  final GameController controller;
  final bool isJetLag;
  final Future<bool> Function(
    BuildContext context, {
    required String title,
    required String message,
    required String confirmLabel,
  }) onConfirmDelete;
  final Future<({String name, GeoPoint? location})?> Function(
    BuildContext context, {
    required String title,
    required String initialName,
    GeoPoint? initialLocation,
  }) onPromptEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final sKey = group.stateName.toLowerCase();
    final bgColor = isJetLag
        ? jetLagLightBlueTagColor.withValues(alpha: 0.28)
        : cs.surfaceContainerLow;
    final borderColor = isJetLag
        ? Colors.white.withValues(alpha: 0.16)
        : cs.outlineVariant;

    return Material(
      key: Key('cached_state_card_${countryKey}_$sKey'),
      color: bgColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: borderColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: theme.copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          key: PageStorageKey<String>('cached_state_${countryKey}_$sKey'),
          initiallyExpanded: initiallyExpanded,
          tilePadding: const EdgeInsets.symmetric(horizontal: 12),
          leading: Icon(
            Icons.map_outlined,
            size: 20,
            color: isJetLag ? Colors.white70 : cs.primary,
          ),
          title: Text(
            group.stateName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
          ),
          subtitle: Text(
            '${group.cities.length} ${group.cities.length == 1 ? 'city' : 'cities'}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall,
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'Delete all in ${group.stateName}',
                visualDensity: VisualDensity.compact,
                onPressed: () async {
                  final ok = await onConfirmDelete(
                    context,
                    title: 'Delete all in "${group.stateName}"?',
                    message:
                        'Remove cached data for ${group.cities.length} ${group.cities.length == 1 ? 'city' : 'cities'} in ${group.stateName}.',
                    confirmLabel: 'Delete',
                  );
                  if (ok) {
                    await controller.deleteCachedRegions(
                      group.cities.map((c) => c.id),
                    );
                  }
                },
                icon: Icon(
                  Icons.delete_outline,
                  size: 18,
                  color: Colors.red.shade400,
                ),
              ),
              const Icon(Icons.expand_more),
            ],
          ),
          childrenPadding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
          children: [
            for (var i = 0; i < group.cities.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              _CachedRegionCard(
                region: group.cities[i],
                controller: controller,
                isJetLag: isJetLag,
                isNested: true,
                onConfirmDelete: onConfirmDelete,
                onPromptEdit: onPromptEdit,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CachedRegionCard extends StatelessWidget {
  const _CachedRegionCard({
    required this.region,
    required this.controller,
    required this.isJetLag,
    this.isNested = false,
    required this.onConfirmDelete,
    required this.onPromptEdit,
  });

  final CachedRegionData region;
  final GameController controller;
  final bool isJetLag;
  final bool isNested;
  final Future<bool> Function(
    BuildContext context, {
    required String title,
    required String message,
    required String confirmLabel,
  }) onConfirmDelete;
  final Future<({String name, GeoPoint? location})?> Function(
    BuildContext context, {
    required String title,
    required String initialName,
    GeoPoint? initialLocation,
  }) onPromptEdit;

  String _summaryText() {
    final parts = <String>[
      if (region.cities.isNotEmpty) '${region.cities.length} cities',
      if (region.districts.isNotEmpty) '${region.districts.length} districts',
      if (region.stations.isNotEmpty) '${region.stations.length} stations',
      if (region.landmarkCount > 0) '${region.landmarkCount} landmarks',
      if (region.waterFeatures.isNotEmpty)
        '${region.waterFeatures.length} water',
      if (region.railTracks.isNotEmpty) '${region.railTracks.length} rail lines',
      if (region.elevationGrid != null) 'Elevation',
    ];
    return parts.isEmpty ? 'City boundary only' : parts.join(' • ');
  }

  String _categoryLabel(String key) {
    final match = MeasuringCategory.values.where((c) => c.name == key).firstOrNull;
    if (match != null) return match.label;
    if (key == 'zooOrThemePark') return 'Zoo / Theme Park';
    return key;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    const headerIcon = Icons.location_city;

    final tile = ExpansionTile(
      key: PageStorageKey<String>('cached_region_${region.id}'),
      tilePadding: isNested
          ? const EdgeInsets.symmetric(horizontal: 10)
          : null,
      leading: Icon(headerIcon, size: isNested ? 20 : 24),
      title: Row(
        children: [
          Flexible(
            child: Text(
              region.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          if (region.placeType.trim().isNotEmpty) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: (isJetLag ? Colors.white : cs.primary)
                    .withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                region.placeType,
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ],
      ),
      subtitle: Text(
        _summaryText(),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Rename city',
            visualDensity: VisualDensity.compact,
            onPressed: () async {
              final edited = await onPromptEdit(
                context,
                title: 'Rename City',
                initialName: region.name,
              );
              if (edited != null) {
                await controller.renameCachedRegion(region.id, edited.name);
              }
            },
            icon: const Icon(Icons.edit_outlined, size: 19),
          ),
          IconButton(
            tooltip: 'Delete city data',
            visualDensity: VisualDensity.compact,
            onPressed: () async {
              final ok = await onConfirmDelete(
                context,
                title: 'Delete "${region.name}"?',
                message:
                    'Remove all cached stations, districts, landmarks, and elevation data for ${region.name}.',
                confirmLabel: 'Delete',
              );
              if (ok) {
                await controller.deleteCachedRegion(region.id);
              }
            },
            icon: Icon(
              Icons.delete_outline,
              size: 19,
              color: Colors.red.shade400,
            ),
          ),
          const Icon(Icons.expand_more),
        ],
      ),
      childrenPadding: EdgeInsets.fromLTRB(isNested ? 10 : 14, 0, isNested ? 10 : 14, 12),
      children: [
          if (!region.hasLoadedData)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'No cached items inside this city.',
                style: theme.textTheme.bodySmall,
              ),
            ),
          if (region.stations.isNotEmpty)
            _CachedCategorySection(
              icon: Icons.train,
              title: 'Train Stations (${region.stations.length})',
              itemCount: region.stations.length,
              onClearCategory: () =>
                  controller.clearCachedRegionStations(region.id),
              itemBuilder: (i) {
                final s = region.stations[i];
                return _CachedItemTile(
                  title: s.name,
                  subtitle:
                      '${s.location.latitude.toStringAsFixed(4)}, ${s.location.longitude.toStringAsFixed(4)}',
                  onEdit: () async {
                    final edited = await onPromptEdit(
                      context,
                      title: 'Edit Station',
                      initialName: s.name,
                      initialLocation: s.location,
                    );
                    if (edited != null) {
                      await controller.renameCachedStation(
                        region.id,
                        s.id,
                        edited.name,
                        location: edited.location,
                      );
                    }
                  },
                  onDelete: () =>
                      controller.deleteCachedStation(region.id, s.id),
                );
              },
            ),
          if (region.cities.isNotEmpty)
            _CachedCategorySection(
              icon: Icons.location_city,
              title: 'Cities (${region.cities.length})',
              itemCount: region.cities.length,
              onClearCategory: () =>
                  controller.clearCachedRegionCities(region.id),
              itemBuilder: (i) {
                final city = region.cities[i];
                return _CachedItemTile(
                  title: city.name,
                  onEdit: () async {
                    final edited = await onPromptEdit(
                      context,
                      title: 'Rename City',
                      initialName: city.name,
                    );
                    if (edited != null) {
                      await controller.renameCachedCity(
                        region.id,
                        city.id,
                        edited.name,
                      );
                    }
                  },
                  onDelete: () =>
                      controller.deleteCachedCity(region.id, city.id),
                );
              },
            ),
          if (region.districts.isNotEmpty)
            _CachedCategorySection(
              icon: Icons.account_balance,
              title: 'Districts (${region.districts.length})',
              itemCount: region.districts.length,
              onClearCategory: () =>
                  controller.clearCachedRegionDistricts(region.id),
              itemBuilder: (i) {
                final d = region.districts[i];
                return _CachedItemTile(
                  title: d.name,
                  onEdit: () async {
                    final edited = await onPromptEdit(
                      context,
                      title: 'Rename District',
                      initialName: d.name,
                    );
                    if (edited != null) {
                      await controller.renameCachedDistrict(
                        region.id,
                        d.id,
                        edited.name,
                      );
                    }
                  },
                  onDelete: () =>
                      controller.deleteCachedDistrict(region.id, d.id),
                );
              },
            ),
          for (final entry in region.landmarks.entries)
            if (entry.value.isNotEmpty)
              _CachedCategorySection(
                icon: Icons.place,
                title: '${_categoryLabel(entry.key)} (${entry.value.length})',
                itemCount: entry.value.length,
                onClearCategory: () => controller
                    .clearCachedRegionLandmarkCategory(region.id, entry.key),
                itemBuilder: (i) {
                  final pin = entry.value[i];
                  return _CachedItemTile(
                    title: pin.name,
                    subtitle:
                        '${pin.location.latitude.toStringAsFixed(4)}, ${pin.location.longitude.toStringAsFixed(4)}',
                    onEdit: () async {
                      final edited = await onPromptEdit(
                        context,
                        title: 'Edit ${_categoryLabel(entry.key)}',
                        initialName: pin.name,
                        initialLocation: pin.location,
                      );
                      if (edited != null) {
                        await controller.renameCachedLandmark(
                          region.id,
                          entry.key,
                          i,
                          edited.name,
                          location: edited.location,
                        );
                      }
                    },
                    onDelete: () => controller.deleteCachedLandmark(
                      region.id,
                      entry.key,
                      i,
                    ),
                  );
                },
              ),
          if (region.waterFeatures.isNotEmpty)
            _CachedCategorySection(
              icon: Icons.water,
              title: 'Bodies of Water (${region.waterFeatures.length})',
              itemCount: region.waterFeatures.length,
              onClearCategory: () =>
                  controller.clearCachedRegionWaterFeatures(region.id),
              itemBuilder: (i) {
                final wf = region.waterFeatures[i];
                return _CachedItemTile(
                  title: wf.name,
                  onEdit: () async {
                    final edited = await onPromptEdit(
                      context,
                      title: 'Rename Water Feature',
                      initialName: wf.name,
                    );
                    if (edited != null) {
                      await controller.renameCachedWaterFeature(
                        region.id,
                        i,
                        edited.name,
                      );
                    }
                  },
                  onDelete: () =>
                      controller.deleteCachedWaterFeature(region.id, i),
                );
              },
            ),
          if (region.railTracks.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  const Icon(Icons.directions_railway, size: 17),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Rail Lines (${region.railTracks.length} segments)',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.red.shade400,
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () =>
                        controller.clearCachedRegionRailTracks(region.id),
                    child: const Text('Delete'),
                  ),
                ],
              ),
            ),
          if (region.elevationGrid != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  const Icon(Icons.terrain, size: 17),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Sea Level (${region.elevationGrid!.rows}×${region.elevationGrid!.cols} grid)',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.red.shade400,
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () =>
                        controller.clearCachedRegionElevation(region.id),
                    child: const Text('Delete'),
                  ),
                ],
              ),
            ),
        ],
    );

    if (isNested) {
      return Material(
        color: isJetLag ? JetLagPalette.navyElevated : cs.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(
            color: isJetLag
                ? Colors.white.withValues(alpha: 0.14)
                : cs.outlineVariant,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Theme(
          data: theme.copyWith(dividerColor: Colors.transparent),
          child: tile,
        ),
      );
    }

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: theme.copyWith(dividerColor: Colors.transparent),
        child: tile,
      ),
    );
  }
}

class _CachedCategorySection extends StatefulWidget {
  const _CachedCategorySection({
    required this.icon,
    required this.title,
    required this.itemCount,
    required this.onClearCategory,
    required this.itemBuilder,
  });

  final IconData icon;
  final String title;
  final int itemCount;
  final VoidCallback onClearCategory;
  final Widget Function(int index) itemBuilder;

  @override
  State<_CachedCategorySection> createState() => _CachedCategorySectionState();
}

class _CachedCategorySectionState extends State<_CachedCategorySection> {
  static const int _initialCap = 25;
  bool _expanded = false;
  bool _showAll = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visibleCount =
        _showAll ? widget.itemCount : widget.itemCount.clamp(0, _initialCap);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 14),
        InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => setState(() => _expanded = !_expanded),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Icon(widget.icon, size: 17),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    widget.title,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.red.shade400,
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 28),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: widget.onClearCategory,
                  child: const Text('Clear'),
                ),
                Icon(
                  _expanded ? Icons.expand_less : Icons.expand_more,
                  size: 20,
                ),
              ],
            ),
          ),
        ),
        if (_expanded) ...[
          for (var i = 0; i < visibleCount; i++) widget.itemBuilder(i),
          if (!_showAll && widget.itemCount > _initialCap)
            TextButton(
              onPressed: () => setState(() => _showAll = true),
              child: Text('Show all ${widget.itemCount} items'),
            ),
        ],
      ],
    );
  }
}

class _CachedItemTile extends StatelessWidget {
  const _CachedItemTile({
    required this.title,
    this.subtitle,
    required this.onEdit,
    required this.onDelete,
  });

  final String title;
  final String? subtitle;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: 16, top: 2, bottom: 2),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (subtitle != null)
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 11,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Edit item',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 32, height: 32),
            padding: EdgeInsets.zero,
            onPressed: onEdit,
            icon: const Icon(Icons.edit_outlined, size: 16),
          ),
          IconButton(
            tooltip: 'Delete item',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 32, height: 32),
            padding: EdgeInsets.zero,
            onPressed: onDelete,
            icon: Icon(
              Icons.close,
              size: 16,
              color: Colors.red.shade400,
            ),
          ),
        ],
      ),
    );
  }
}

class _EditCachedItemDialog extends StatefulWidget {
  const _EditCachedItemDialog({
    required this.title,
    required this.initialName,
    this.initialLocation,
  });

  final String title;
  final String initialName;
  final GeoPoint? initialLocation;

  @override
  State<_EditCachedItemDialog> createState() => _EditCachedItemDialogState();
}

class _EditCachedItemDialogState extends State<_EditCachedItemDialog> {
  late final TextEditingController _nameController;
  TextEditingController? _latController;
  TextEditingController? _lngController;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.initialName);
    final loc = widget.initialLocation;
    if (loc != null) {
      _latController =
          TextEditingController(text: loc.latitude.toStringAsFixed(6));
      _lngController =
          TextEditingController(text: loc.longitude.toStringAsFixed(6));
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _latController?.dispose();
    _lngController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _nameController,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Name',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            if (_latController != null && _lngController != null) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _latController,
                      keyboardType: const TextInputType.numberWithOptions(
                        signed: true,
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Latitude',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _lngController,
                      keyboardType: const TextInputType.numberWithOptions(
                        signed: true,
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Longitude',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            if (_errorText != null) ...[
              const SizedBox(height: 8),
              Text(
                _errorText!,
                style: TextStyle(color: Colors.red.shade400, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            final cleanName = _nameController.text.trim();
            if (cleanName.isEmpty) {
              setState(() => _errorText = 'Name cannot be empty.');
              return;
            }
            GeoPoint? parsedPoint;
            if (_latController != null && _lngController != null) {
              final lat = double.tryParse(_latController!.text.trim());
              final lng = double.tryParse(_lngController!.text.trim());
              if (lat == null ||
                  lng == null ||
                  lat < -90 ||
                  lat > 90 ||
                  lng < -180 ||
                  lng > 180) {
                setState(() => _errorText = 'Enter valid latitude/longitude.');
                return;
              }
              parsedPoint = GeoPoint(lat, lng);
            }
            Navigator.of(context).pop((name: cleanName, location: parsedPoint));
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class _GameBackupRestoreCard extends StatelessWidget {
  const _GameBackupRestoreCard({
    required this.controller,
    required this.isJetLag,
  });

  final GameController controller;
  final bool isJetLag;

  Future<void> _exportActiveGame(BuildContext context) async {
    appHapticSelection();
    final json = controller.exportGameJson();
    final name = controller.activeGame.name;
    try {
      await SharePlus.instance.share(
        ShareParams(
          text: json,
          subject: '$name — Jet Lag Game Backup',
        ),
      );
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: json)).catchError((_) {});
      if (!context.mounted) return;
      showAppSnackBar(context, 'Game backup JSON copied to clipboard.');
    }
  }

  Future<void> _importGameJson(BuildContext context) async {
    final raw = await showAppDialog<String>(
      context: context,
      builder: (_) => const _ImportGameJsonDialog(),
    );
    if (raw == null || raw.trim().isEmpty || !context.mounted) return;
    final res = await controller.importGamesFromJson(raw);
    if (!context.mounted) return;
    if (res.isSuccess) {
      final importedName = res.games.first.name;
      showAppSnackBar(context, 'Imported "$importedName" cleanly.');
    } else {
      showAppSnackBar(
        context,
        res.errorMessage ?? 'Could not import game JSON.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final accent = isJetLag ? Colors.white : cs.primary;
    final subtitleStyle = theme.textTheme.bodySmall?.copyWith(
      color: isJetLag ? const Color(0xFFD1D5DB) : cs.onSurfaceVariant,
    );

    return Card(
      key: const Key('game_backup_restore_card'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.import_export_rounded, color: accent),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Game Backup & Restore',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: isJetLag ? Colors.white : null,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Export or import a full game setup & history as JSON.',
                        style: subtitleStyle,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('cached_data_export_game_btn'),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () => _exportActiveGame(context),
                    icon: const Icon(Icons.ios_share_rounded, size: 16),
                    label: const Text(
                      'Export JSON',
                      maxLines: 1,
                      softWrap: false,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('cached_data_import_game_btn'),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () => _importGameJson(context),
                    icon: const Icon(Icons.download_rounded, size: 16),
                    label: const Text(
                      'Import JSON',
                      maxLines: 1,
                      softWrap: false,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ImportGameJsonDialog extends StatefulWidget {
  const _ImportGameJsonDialog();

  @override
  State<_ImportGameJsonDialog> createState() => _ImportGameJsonDialogState();
}

class _ImportGameJsonDialogState extends State<_ImportGameJsonDialog> {
  final TextEditingController _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _pasteClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain)
        .catchError((_) => null);
    final text = data?.text;
    if (text != null && text.isNotEmpty && mounted) {
      _ctrl.text = text;
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Import Game Backup'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const Key('import_game_json_field'),
            controller: _ctrl,
            minLines: 4,
            maxLines: 7,
            decoration: const InputDecoration(
              hintText: 'Paste exported Jet Lag game JSON here...',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: _pasteClipboard,
              icon: const Icon(Icons.content_paste, size: 16),
              label: const Text('Paste'),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('confirm_import_game_json_btn'),
          onPressed: () => Navigator.of(context).pop(_ctrl.text),
          child: const Text('Import'),
        ),
      ],
    );
  }
}
