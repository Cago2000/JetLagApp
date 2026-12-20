import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../models/station_models.dart';
import '../state/game_controller.dart';
import 'gps_info_popup.dart';
import 'map_hud_widgets.dart';

/// Opens the Train Stations management bottom sheet (API region fetch & custom GPS list).
Future<void> showStationsSheet(
  BuildContext context,
  GameController controller, {
  required GeoPoint fallbackCenter,
  void Function(GeoPoint point)? onFocusPoint,
}) {
  return showThemedBottomSheet<void>(
    context: context,
    cardColor: JetLagPalette.navyElevated,
    builder: (ctx) => _StationsSheet(
      controller: controller,
      fallbackCenter: fallbackCenter,
      onFocusPoint: onFocusPoint,
    ),
  );
}

/// Opens a quick action sheet for an individual train station marker.
Future<void> showStationDetailSheet(
  BuildContext context,
  GameController controller,
  TrainStation station,
) {
  final hasArea = controller.activeGame.hasGameArea;
  final isValid = controller.isStationInValidRegion(station);
  final centerInValid = controller.isStationPointInValidRegion(station);
  final radiusLabel = GeoMath.formatMeters(
    controller.activeGame.effectiveHidingZoneRadiusMeters,
  );
  final isEndgameHere = controller.activeGame.endgameStation != null &&
      GeoMath.haversineMeters(
            controller.activeGame.endgameStation!,
            station.location,
          ) <
          1.0;

  return showThemedBottomSheet<void>(
    context: context,
    cardColor: JetLagPalette.navyElevated,
    builder: (ctx) {
      final isJetLag = isJetLagHudTheme(Theme.of(ctx));
      Widget buildDetail(BuildContext sheetCtx) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetDragHandle(),
          Row(
            children: [
              CircleAvatar(
                backgroundColor: !hasArea
                    ? Colors.teal.shade700
                    : isValid
                        ? (station.source == StationSource.custom
                            ? Colors.deepPurple.shade600
                            : Colors.teal.shade700)
                        : Colors.grey.shade500,
                child: const Icon(Icons.train, color: Colors.white),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  station.name,
                  style: Theme.of(sheetCtx).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: isJetLag ? Colors.white : null,
                      ),
                ),
              ),
              if (hasArea)
                Chip(
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  label: Text(
                    isValid ? 'Valid' : 'Eliminated',
                    maxLines: 1,
                    softWrap: false,
                    style: isJetLag ? const TextStyle(color: Colors.white) : null,
                  ),
                  backgroundColor: isValid
                      ? Colors.teal.withValues(alpha: isJetLag ? 0.34 : 0.14)
                      : Colors.red.withValues(alpha: isJetLag ? 0.34 : 0.14),
                ),
            ],
          ),
          if (hasArea && isValid && !centerInValid) ...[
            const SizedBox(height: 8),
            Text(
              'Station marker is outside the remaining area, but its $radiusLabel hiding zone still overlaps — still possible.',
              style: Theme.of(sheetCtx).textTheme.bodySmall?.copyWith(
                    color: Theme.of(sheetCtx).brightness == Brightness.dark
                        ? Colors.teal.shade200
                        : Colors.teal.shade800,
                    fontWeight: FontWeight.w500,
                  ),
            ),
          ],
          const SizedBox(height: 12),
          LocationInfoRows(
            controller: controller,
            position: station.location,
            // Stations skip online lookup by default, except inside an
            // overarching region (e.g. Ruhrgebiet) when constituent cities
            // aren't preloaded yet so [City]-[District] never shows region.
            reverseGeocode: controller.activeGame.selectedRegions
                    .any((r) => !r.isCityPlace) &&
                controller.localLocationInfo(station.location).city == null,
          ),
          const SizedBox(height: 14),
          if (controller.activeGame.role == PlayerRole.hider) ...[
            if (controller.phase == GamePhase.playing) ...[
              if (controller.activeGame.hidingStation == station.location)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      const Icon(Icons.adjust, size: 18, color: Colors.blue),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Current Hiding Zone ($radiusLabel)',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(sheetCtx)
                              .textTheme
                              .labelLarge
                              ?.copyWith(
                                color: Theme.of(sheetCtx).brightness ==
                                        Brightness.dark
                                    ? Colors.blue.shade200
                                    : Colors.blue.shade800,
                              ),
                        ),
                      ),
                    ],
                  ),
                ),
            ] else ...[
              if (controller.activeGame.hidingStation == station.location)
                OutlinedButton.icon(
                  onPressed: () async {
                    await controller.setHidingStation(null);
                    if (ctx.mounted) Navigator.of(ctx).pop();
                  },
                  icon: const Icon(Icons.clear),
                  label: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'Remove Hiding Zone ($radiusLabel)',
                      maxLines: 1,
                      softWrap: false,
                    ),
                  ),
                )
              else
                FilledButton.icon(
                  onPressed: () async {
                    await controller.setHidingStation(station.location);
                    if (ctx.mounted) Navigator.of(ctx).pop();
                  },
                  icon: const Icon(Icons.adjust),
                  label: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'Choose as Hiding Zone ($radiusLabel)',
                      maxLines: 1,
                      softWrap: false,
                    ),
                  ),
                ),
              const SizedBox(height: 8),
            ],
          ],
          if (controller.activeGame.role == PlayerRole.seeker && hasArea) ...[
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: Colors.deepOrange.shade700,
                foregroundColor: Colors.white,
              ),
              onPressed: () async {
                if (isEndgameHere) {
                  await controller.clearEndgame();
                } else {
                  await controller.startEndgameAtStation(station.location);
                }
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
              icon: Icon(isEndgameHere ? Icons.close : Icons.flag_circle),
              label: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  isEndgameHere ? 'Exit endgame' : 'Start endgame',
                  maxLines: 1,
                  softWrap: false,
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
          if (station.source == StationSource.custom &&
              !controller.isSetupLocked) ...[
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton.icon(
                  onPressed: () async {
                    await controller.removeCustomStation(station.id);
                    if (ctx.mounted) Navigator.of(ctx).pop();
                  },
                  icon: Icon(
                    Icons.delete_outline,
                    color: Theme.of(sheetCtx).brightness == Brightness.dark
                        ? Colors.red.shade300
                        : Colors.red,
                  ),
                  label: Text(
                    'Remove',
                    style: TextStyle(
                      color: Theme.of(sheetCtx).brightness == Brightness.dark
                          ? Colors.red.shade300
                          : Colors.red,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const KeyboardInsetSpacer(extra: 20),
          ],
          ),
        );
      }

      return Builder(builder: buildDetail);
    },
  );
}

enum _StationStatusFilter { all, valid, eliminated }

class _StationsSheet extends StatefulWidget {
  const _StationsSheet({
    required this.controller,
    required this.fallbackCenter,
    this.onFocusPoint,
  });

  final GameController controller;
  final GeoPoint fallbackCenter;
  final void Function(GeoPoint point)? onFocusPoint;

  @override
  State<_StationsSheet> createState() => _StationsSheetState();
}

class _StationsSheetState extends State<_StationsSheet> {
  final TextEditingController _searchController = TextEditingController();
  _StationStatusFilter _statusFilter = _StationStatusFilter.all;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final game = widget.controller.activeGame;
        final mode = game.stationSourceMode;
        final hasArea = game.hasGameArea;
        final allActive = game.activeStations;
        final validCount = widget.controller.validActiveStationCount;
        final query = _searchController.text.trim().toLowerCase();

        final filtered = allActive.where((s) {
          if (query.isNotEmpty && !s.name.toLowerCase().contains(query)) {
            return false;
          }
          if (!hasArea) return true;
          final valid = widget.controller.isStationInValidRegion(s);
          return switch (_statusFilter) {
            _StationStatusFilter.all => true,
            _StationStatusFilter.valid => valid,
            _StationStatusFilter.eliminated => !valid,
          };
        }).toList();

        final isLocked = widget.controller.isSetupLocked;
        final radiusLabel =
            GeoMath.formatMeters(game.effectiveHidingZoneRadiusMeters);

        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.82,
          minChildSize: 0.45,
          maxChildSize: 0.95,
          builder: (context, scrollController) => Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SheetDragHandle(),
                    Row(
                      children: [
                        IconFrameBadge(
                          icon: Icons.train,
                          accentColor: Theme.of(context).brightness ==
                                  Brightness.dark
                              ? Colors.white
                              : Theme.of(context).colorScheme.primary,
                          size: 42,
                          iconSize: 22,
                          borderRadius: 12,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Train Stations',
                                style: Theme.of(context)
                                    .textTheme
                                    .titleLarge
                                    ?.copyWith(fontWeight: FontWeight.w800),
                              ),
                              Text(
                                hasArea
                                    ? '$validCount / ${allActive.length} stations in remaining area'
                                    : '${allActive.length} stations loaded',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Close',
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  controller: scrollController,
                  padding: EdgeInsets.fromLTRB(
                    16,
                    4,
                    16,
                    20 + MediaQuery.viewPaddingOf(context).bottom,
                  ),
                  children: [
                    if (!isLocked) ...[
                      Text(
                        'Station Source',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      const SizedBox(height: 6),
                      SegmentedButton<StationSourceMode>(
                        showSelectedIcon: false,
                        style: SegmentedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          visualDensity: VisualDensity.compact,
                        ),
                        segments: [
                          for (final m in StationSourceMode.values)
                            ButtonSegment(
                              value: m,
                              label: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  m.label,
                                  maxLines: 1,
                                  softWrap: false,
                                ),
                              ),
                            ),
                        ],
                        selected: {mode},
                        onSelectionChanged: (sel) =>
                            widget.controller.setStationSourceMode(sel.first),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        mode.description,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 10),
                    ],
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('Mark stations on map'),
                      value: game.showStationsOnMap,
                      onChanged: widget.controller.setShowStationsOnMap,
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text('Show $radiusLabel hiding zones on valid stations'),
                      value: game.showStationHidingZones,
                      onChanged: game.showStationsOnMap
                          ? widget.controller.setShowStationHidingZones
                          : null,
                    ),

                    // API Section
                    if (!isLocked && mode != StationSourceMode.custom) ...[
                      const Divider(height: 20),
                      Text(
                        'Region API (OpenStreetMap Overpass)',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      const SizedBox(height: 4),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        controlAffinity: ListTileControlAffinity.leading,
                        title: const Text('Include subway & light rail stations'),
                        value: widget.controller.includeSubwayAndLightRail,
                        onChanged: (val) => widget.controller
                            .setIncludeSubwayAndLightRail(val ?? false),
                      ),
                      if (!hasArea)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            'Draw or choose a Game Area on the map first so the API knows which region to scan.',
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: (!hasArea ||
                                      widget.controller.isFetchingStations)
                                  ? null
                                  : () async {
                                      final res = await widget.controller
                                          .fetchStationsInRegion();
                                      if (!context.mounted) return;
                                      if (res.isSuccess) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              'Loaded ${res.stations.length} train stations in region.',
                                            ),
                                          ),
                                        );
                                      }
                                    },
                              icon: widget.controller.isFetchingStations
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(Icons.cloud_download),
                              label: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  widget.controller.isFetchingStations
                                      ? 'Loading Train Stations...'
                                      : (game.apiStations.isEmpty
                                          ? 'Fetch Train Stations in Region'
                                          : 'Refresh API (${game.apiStations.length})'),
                                  maxLines: 1,
                                  softWrap: false,
                                ),
                              ),
                            ),
                          ),
                          if (game.apiStations.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            IconButton(
                              tooltip: 'Clear API stations',
                              onPressed: widget.controller.clearApiStations,
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ],
                        ],
                      ),
                      if (widget.controller.stationFetchError != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          widget.controller.stationFetchError!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ],

                    // Custom Station List Section
                    if (!isLocked && mode != StationSourceMode.api) ...[
                      const Divider(height: 20),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Custom Stations (${game.customStations.length})',
                              style: Theme.of(context).textTheme.labelLarge,
                            ),
                          ),
                          if (game.customStations.isNotEmpty)
                            TextButton(
                              onPressed: widget.controller.clearCustomStations,
                              child: const Text(
                                'Clear Custom',
                                style: TextStyle(color: Colors.red),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: () => showBulkImportStationsDialog(
                              context,
                              widget.controller,
                            ),
                            icon: const Icon(Icons.playlist_add, size: 18),
                            label: const Text('Paste / Import GPS List'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => showAddSingleStationDialog(
                              context,
                              widget.controller,
                              fallbackCenter: widget.fallbackCenter,
                            ),
                            icon: const Icon(Icons.add_location_alt, size: 18),
                            label: const Text('Add Single'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () {
                              widget.controller.setActiveTool(
                                MapPlacementTool.customStation,
                              );
                              Navigator.of(context).pop();
                            },
                            icon: const Icon(Icons.touch_app, size: 18),
                            label: const Text('Tap Map'),
                          ),
                        ],
                      ),
                    ],

                    const Divider(height: 24),
                    TextField(
                      controller: _searchController,
                      style: Theme.of(context).brightness == Brightness.dark
                          ? const TextStyle(color: Colors.white)
                          : null,
                      decoration: InputDecoration(
                        hintText: 'Search stations by name...',
                        prefixIcon: const Icon(Icons.search),
                        filled:
                            Theme.of(context).brightness == Brightness.dark,
                        fillColor:
                            Theme.of(context).brightness == Brightness.dark
                                ? const Color(0xFF283A4E)
                                : null,
                        suffixIcon: query.isEmpty
                            ? null
                            : IconButton(
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() {});
                                },
                                icon: const Icon(Icons.clear),
                              ),
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                    if (hasArea) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: [
                          ChoiceChip(
                            label: Text('All (${allActive.length})'),
                            selected:
                                _statusFilter == _StationStatusFilter.all,
                            onSelected: (_) => setState(
                              () => _statusFilter = _StationStatusFilter.all,
                            ),
                          ),
                          ChoiceChip(
                            label: Text('Valid ($validCount)'),
                            selected:
                                _statusFilter == _StationStatusFilter.valid,
                            onSelected: (_) => setState(
                              () => _statusFilter = _StationStatusFilter.valid,
                            ),
                          ),
                          ChoiceChip(
                            label: Text(
                              'Eliminated (${allActive.length - validCount})',
                            ),
                            selected: _statusFilter ==
                                _StationStatusFilter.eliminated,
                            onSelected: (_) => setState(
                              () => _statusFilter =
                                  _StationStatusFilter.eliminated,
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 10),
                    if (filtered.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        child: Center(
                          child: Text(
                            allActive.isEmpty
                                ? (mode == StationSourceMode.custom
                                    ? 'No custom stations added yet. Paste a GPS list, add coordinates, or tap the map.'
                                    : 'No stations fetched yet. Tap "Fetch Train Stations in Region" above.')
                                : 'No stations match the current filter.',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ),
                      )
                    else
                      for (final station in filtered)
                        _StationListTile(
                          station: station,
                          hasArea: hasArea,
                          isValid:
                              widget.controller.isStationInValidRegion(station),
                          currentLocation: widget.controller.currentLocation,
                          onTap: () {
                            Navigator.of(context).pop();
                            widget.onFocusPoint?.call(station.location);
                            showStationDetailSheet(
                              context,
                              widget.controller,
                              station,
                            );
                          },
                          onDelete: (!isLocked &&
                                  station.source == StationSource.custom)
                              ? () => widget.controller
                                  .removeCustomStation(station.id)
                              : null,
                        ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Opens the bulk custom GPS station import dialog.
Future<void> showBulkImportStationsDialog(
  BuildContext context,
  GameController controller,
) async {
  final res = await showAppDialog<StationParseResult>(
    context: context,
    builder: (ctx) => _BulkImportDialog(controller: controller),
  );
  if (res != null && context.mounted) {
    final errSuffix =
        res.errors.isEmpty ? '' : ' (${res.errors.length} invalid lines skipped)';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Imported ${res.stations.length} custom stations$errSuffix.',
        ),
      ),
    );
  }
}

/// Opens a dialog to add a single custom train station with GPS coordinates.
Future<void> showAddSingleStationDialog(
  BuildContext context,
  GameController controller, {
  required GeoPoint fallbackCenter,
}) async {
  final initial = controller.currentLocation ?? fallbackCenter;
  await showAppDialog<void>(
    context: context,
    builder: (ctx) => _AddSingleStationDialog(
      controller: controller,
      initialLocation: initial,
    ),
  );
}

class _BulkImportDialog extends StatefulWidget {
  const _BulkImportDialog({required this.controller});

  final GameController controller;

  @override
  State<_BulkImportDialog> createState() => _BulkImportDialogState();
}

class _BulkImportDialogState extends State<_BulkImportDialog> {
  final TextEditingController _textCtrl = TextEditingController();
  bool _replaceExisting = false;

  @override
  void dispose() {
    _textCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Import Custom Station List'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Enter one station per line:\n'
              '• Zurich HB, 47.3779, 8.5402\n'
              '• Bern, 46.9488, 7.4391\n'
              '• 47.5474, 7.5896',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _textCtrl,
              maxLines: 7,
              decoration: const InputDecoration(
                hintText:
                    'Zurich HB, 47.3779, 8.5402\nWinterthur, 47.5003, 8.7239',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 6),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('Replace existing custom stations'),
              value: _replaceExisting,
              onChanged: (v) => setState(() => _replaceExisting = v ?? false),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () async {
            final res = await widget.controller.importCustomStationsFromText(
              _textCtrl.text,
              replaceExisting: _replaceExisting,
            );
            if (context.mounted) Navigator.of(context).pop(res);
          },
          child: const Text('Import'),
        ),
      ],
    );
  }
}

class _AddSingleStationDialog extends StatefulWidget {
  const _AddSingleStationDialog({
    required this.controller,
    required this.initialLocation,
  });

  final GameController controller;
  final GeoPoint initialLocation;

  @override
  State<_AddSingleStationDialog> createState() =>
      _AddSingleStationDialogState();
}

class _AddSingleStationDialogState extends State<_AddSingleStationDialog> {
  final TextEditingController _nameCtrl = TextEditingController();
  late final TextEditingController _latCtrl;
  late final TextEditingController _lngCtrl;
  String? _error;

  @override
  void initState() {
    super.initState();
    _latCtrl = TextEditingController(
      text: widget.initialLocation.latitude.toStringAsFixed(6),
    );
    _lngCtrl = TextEditingController(
      text: widget.initialLocation.longitude.toStringAsFixed(6),
    );
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _latCtrl.dispose();
    _lngCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add Custom Station'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Station Name',
                hintText: 'e.g. Zurich HB',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _latCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                      signed: true,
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
                    controller: _lngCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                      signed: true,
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
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () async {
                final gps = await widget.controller.fetchCurrentLocation();
                if (gps != null && mounted) {
                  _latCtrl.text = gps.latitude.toStringAsFixed(6);
                  _lngCtrl.text = gps.longitude.toStringAsFixed(6);
                }
              },
              icon: const Icon(Icons.gps_fixed, size: 18),
              label: const Text('Use Current GPS'),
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
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () async {
            final lat =
                double.tryParse(_latCtrl.text.trim().replaceAll(',', '.'));
            final lng =
                double.tryParse(_lngCtrl.text.trim().replaceAll(',', '.'));
            if (lat == null ||
                lng == null ||
                lat < -90 ||
                lat > 90 ||
                lng < -180 ||
                lng > 180) {
              setState(() {
                _error =
                    'Enter valid latitude (-90..90) and longitude (-180..180).';
              });
              return;
            }
            await widget.controller.addCustomStation(
              name: _nameCtrl.text,
              location: GeoPoint(lat, lng),
            );
            if (context.mounted) Navigator.of(context).pop();
          },
          child: const Text('Add'),
        ),
      ],
    );
  }
}

class _StationListTile extends StatelessWidget {
  const _StationListTile({
    required this.station,
    required this.hasArea,
    required this.isValid,
    required this.currentLocation,
    required this.onTap,
    this.onDelete,
  });

  final TrainStation station;
  final bool hasArea;
  final bool isValid;
  final GeoPoint? currentLocation;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final distText = currentLocation == null
        ? null
        : GeoMath.formatMeters(
            GeoMath.haversineMeters(currentLocation!, station.location),
          );
    final isCustom = station.source == StationSource.custom;

    final badgeColor = !hasArea || isValid
        ? (isCustom ? Colors.deepPurple.shade600 : Colors.teal.shade700)
        : Colors.grey.shade500;

    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      child: ListTile(
        dense: true,
        leading: CircleAvatar(
          radius: 16,
          backgroundColor: badgeColor,
          child: const Icon(Icons.train, color: Colors.white, size: 17),
        ),
        title: Text(
          station.name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontWeight: FontWeight.w600,
            decoration:
                (hasArea && !isValid) ? TextDecoration.lineThrough : null,
            color: (hasArea && !isValid)
                ? Theme.of(context).colorScheme.onSurfaceVariant
                : null,
          ),
        ),
        subtitle: Text(
          '${station.location.latitude.toStringAsFixed(4)}, ${station.location.longitude.toStringAsFixed(4)}'
          '${distText != null ? ' • $distText' : ''}'
          '${isCustom ? ' • Custom' : ''}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: onDelete != null
            ? IconButton(
                tooltip: 'Remove custom station',
                onPressed: onDelete,
                icon: const Icon(Icons.delete_outline, size: 20),
              )
            : Icon(
                hasArea && !isValid ? Icons.cancel_outlined : Icons.chevron_right,
                size: 20,
                color: hasArea && !isValid ? Colors.red.shade400 : null,
              ),
        onTap: onTap,
      ),
    );
  }
}
