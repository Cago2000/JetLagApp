import 'package:material_ui/material_ui.dart';

import '../models/cached_region_models.dart';
import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../models/question_models.dart';
import '../state/game_controller.dart';
import 'map_hud_widgets.dart';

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
class CachedDataScreen extends StatelessWidget {
  const CachedDataScreen({super.key, required this.controller});

  final GameController controller;

  Future<bool> _confirmAction(
    BuildContext context, {
    required String title,
    required String message,
    required String confirmLabel,
  }) async {
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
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
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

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

        Widget buildBody(BuildContext themedCtx) {
          final theme = Theme.of(themedCtx);
          return Scaffold(
            appBar: AppBar(
              title: const Text('Cached Data'),
            ),
            body: SafeArea(
              top: false,
              child: regions.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.folder_off_outlined,
                              size: 48,
                              color: isJetLag
                                  ? Colors.white54
                                  : theme.colorScheme.outline,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              'No cached regions or cities yet.',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Search and load region data in Game Setup to cache it here for offline reuse.',
                              style: theme.textTheme.bodySmall,
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                      itemCount: regions.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 12),
                      itemBuilder: (_, index) => _CachedRegionCard(
                        region: regions[index],
                        controller: controller,
                        isJetLag: isJetLag,
                        onConfirmDelete: _confirmAction,
                        onPromptEdit: _promptEditItem,
                      ),
                    ),
            ),
            bottomNavigationBar: Container(
              decoration: BoxDecoration(
                color: isJetLag
                    ? jetLagNavyColor
                    : theme.colorScheme.surface,
                border: Border(
                  top: BorderSide(color: theme.colorScheme.outlineVariant),
                ),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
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
                                  'This will remove all cached regions, stations, districts, landmarks, elevation grids, and offline HTTP caches.',
                              confirmLabel: 'Clear All',
                            );
                            if (!ok || !themedCtx.mounted) return;
                            await controller.clearAllCachedData();
                            if (!themedCtx.mounted) return;
                            ScaffoldMessenger.of(themedCtx).showSnackBar(
                              const SnackBar(
                                content: Text('All cached data cleared.'),
                              ),
                            );
                          },
                    icon: const Icon(Icons.delete_sweep_outlined),
                    label: const Text('Clear All Cached Data'),
                  ),
                ),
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

class _CachedRegionCard extends StatelessWidget {
  const _CachedRegionCard({
    required this.region,
    required this.controller,
    required this.isJetLag,
    required this.onConfirmDelete,
    required this.onPromptEdit,
  });

  final CachedRegionData region;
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

  String _summaryText() {
    final parts = <String>[
      if (region.cities.isNotEmpty) '${region.cities.length} cities',
      if (region.districts.isNotEmpty) '${region.districts.length} districts',
      if (region.stations.isNotEmpty) '${region.stations.length} stations',
      if (region.landmarkCount > 0) '${region.landmarkCount} landmarks',
      if (region.waterFeatures.isNotEmpty)
        '${region.waterFeatures.length} water',
      if (region.elevationGrid != null) 'Elevation',
    ];
    return parts.isEmpty ? 'Region boundary only' : parts.join(' • ');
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
    final headerIcon =
        region.isCityPlace ? Icons.location_city : Icons.map_outlined;

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: PageStorageKey<String>('cached_region_${region.id}'),
        leading: Icon(headerIcon),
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
                  color: (isJetLag ? Colors.white : theme.colorScheme.primary)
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
              tooltip: 'Rename region',
              visualDensity: VisualDensity.compact,
              onPressed: () async {
                final edited = await onPromptEdit(
                  context,
                  title: 'Rename Region',
                  initialName: region.name,
                );
                if (edited != null) {
                  await controller.renameCachedRegion(region.id, edited.name);
                }
              },
              icon: const Icon(Icons.edit_outlined, size: 19),
            ),
            IconButton(
              tooltip: 'Delete region data',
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
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
        children: [
          if (!region.hasLoadedData)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'No cached items inside this region.',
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
