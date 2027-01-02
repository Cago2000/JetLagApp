import 'dart:async';

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../models/station_models.dart';
import '../state/game_controller.dart';
import 'app_osm_tile_layer.dart';
import 'debug_menu_sheet.dart';
import 'fast_map_layers.dart';
import 'game_rules_guide_screen.dart';
import 'lobby_sheet.dart';
import 'ui_kit.dart';
import 'map_overlays_builder.dart';
import 'map_tracker_tab.dart';
import 'question_sheets/question_sheet_common.dart';

/// Post-start step where the first player in the Hider Team list selects the
/// round's Hiding Station / Zone before active gameplay begins.
class HidingZoneSelectScreen extends StatefulWidget {
  const HidingZoneSelectScreen({
    super.key,
    required this.controller,
    this.mapBuilder,
    this.onReturnToMainMenu,
  });

  final GameController controller;
  final MapCanvasBuilder? mapBuilder;
  final VoidCallback? onReturnToMainMenu;

  @override
  State<HidingZoneSelectScreen> createState() => _HidingZoneSelectScreenState();
}

class _HidingZoneSelectScreenState extends State<HidingZoneSelectScreen> {
  final MapController _mapController = MapController();
  String? _selectedStationId;
  bool _mapReady = false;
  bool _isConfirming = false;
  List<FastStationPin> _cachedStationPins = const [];
  List<TrainStation>? _cachedStationPinsSrc;
  List<SelectedRegion>? _cachedStationPinsSelectedSrc;
  List<DistrictBoundary>? _cachedStationPinsCitiesSrc;
  String? _cachedStationPinsSelectedId;

  @override
  void initState() {
    super.initState();
    final existing = widget.controller.activeGame.hidingStation;
    if (existing != null) {
      final matched = widget.controller.activeStations
          .where((s) => GeoMath.haversineMeters(s.location, existing) < 1.0)
          .firstOrNull;
      _selectedStationId = matched?.id;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          widget.controller.currentLocation == null &&
          !widget.controller.useMockGps) {
        unawaited(widget.controller.fetchCurrentLocation());
      }
    });
  }

  @override
  void dispose() {
    _mapController.dispose();
    super.dispose();
  }

  TrainStation? _resolveSelectedStation(List<TrainStation> stations) {
    if (_selectedStationId == null) return null;
    return stations.where((s) => s.id == _selectedStationId).firstOrNull;
  }

  GeoPoint _initialCenter(TrainStation? selectedStation) {
    final game = widget.controller.activeGame;
    if (selectedStation != null) return selectedStation.location;
    if (game.activeStations.isNotEmpty) return game.activeStations.first.location;
    if (game.allRegionBoundaryPoints.isNotEmpty) {
      return game.allRegionBoundaryPoints.first;
    }
    return GeoMath.defaultCenter;
  }

  void _fitRegionIfReady() {
    final points = widget.controller.activeGame.allRegionBoundaryPoints;
    if (!_mapReady || points.length < 3 || widget.mapBuilder != null) return;
    final bounds = LatLngBounds.fromPoints(
      points.map((p) => LatLng(p.latitude, p.longitude)).toList(),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_mapReady) return;
      _mapController.fitCamera(
        CameraFit.bounds(
          bounds: bounds,
          padding: const EdgeInsets.all(24),
        ),
      );
    });
  }

  void _selectStation(TrainStation station) {
    setState(() {
      _selectedStationId = station.id;
    });
  }

  Future<void> _confirmZone(TrainStation? selectedStation) async {
    if (selectedStation == null || _isConfirming) return;
    setState(() => _isConfirming = true);
    final res = await widget.controller.confirmHidingZoneAndStartPlaying(
      station: selectedStation.location,
    );
    if (!mounted) return;
    setState(() => _isConfirming = false);
    if (!res.isSuccess &&
        widget.controller.phase == GamePhase.selectingZone) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.errorMessage ?? 'Could not confirm hiding zone.'),
          backgroundColor: Colors.red.shade700,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final controller = widget.controller;
        final game = controller.activeGame;
        final isPicker = !game.lobby.enabled ||
            game.lobby.players.isEmpty ||
            controller.isLeadHider;
        final leadName = controller.leadHider?.displayName ?? 'Lead Hider';
        final stations = game.activeStations;
        final selectedStation = _resolveSelectedStation(stations);
        final radiusMeters = game.effectiveHidingZoneRadiusMeters;
        final radiusLabel = GeoMath.formatMeters(radiusMeters);
        final isJetLag = controller.themeMode == AppThemeMode.jetLag;

        Widget buildScreen(BuildContext pageCtx) {
          final pageTheme = Theme.of(pageCtx);
          return Scaffold(
            appBar: AppBar(
              leading: widget.onReturnToMainMenu != null
                  ? IconButton(
                      tooltip: 'Main Menu',
                      onPressed: widget.onReturnToMainMenu,
                      icon: const Icon(Icons.home_outlined),
                    )
                  : null,
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isPicker ? 'Select Hiding Zone' : 'Waiting for Hiding Zone',
                    style: const TextStyle(fontSize: 18),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    'Round ${game.roundNumber} • ${game.name}',
                    style: pageTheme.textTheme.bodySmall?.copyWith(
                      color: pageTheme.appBarTheme.foregroundColor
                          ?.withValues(alpha: 0.82),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
              actions: [
                if (controller.isDebugModeEnabled)
                  IconButton(
                    tooltip: 'Debug Menu',
                    onPressed: () => showDebugMenuSheet(pageCtx, controller),
                    icon: Badge(
                      isLabelVisible: controller.debugRevealHiderToSeeker ||
                          controller.debugDisableQuestionWait ||
                          controller.useMockGps,
                      backgroundColor: Colors.amber.shade800,
                      child: const Icon(Icons.bug_report),
                    ),
                  ),
                IconButton(
                  key: const Key('hiding_zone_rules_guide_btn'),
                  tooltip: 'Rules & Guide',
                  onPressed: () => openGameRulesGuideScreen(
                    pageCtx,
                    controller: controller,
                  ),
                  icon: const Icon(Icons.menu_book_outlined),
                ),
                IconButton(
                  tooltip: 'Lobby & Group GPS',
                  onPressed: () => showLobbySheet(pageCtx, controller),
                  icon: const Icon(Icons.groups),
                ),
              ],
            ),
            body: isPicker
                ? _buildPickerBody(
                    pageCtx,
                    game: game,
                    stations: stations,
                    selectedStation: selectedStation,
                    radiusMeters: radiusMeters,
                    radiusLabel: radiusLabel,
                  )
                : _buildWaitingBody(
                    pageCtx,
                    game: game,
                    leadName: leadName,
                  ),
            bottomNavigationBar: BottomBarSurface(
              child: isPicker
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          selectedStation == null
                              ? 'Select one of the train stations to set your $radiusLabel hiding zone.'
                              : 'Hiding station: ${selectedStation.name} ($radiusLabel radius). Seekers will not see your selection.',
                          style: pageTheme.textTheme.bodySmall,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 8),
                        FilledButton.icon(
                          onPressed: (selectedStation == null || _isConfirming)
                              ? null
                              : () => _confirmZone(selectedStation),
                          icon: _isConfirming
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.check_circle_outline),
                          label: const Text('Confirm Hiding Zone'),
                        ),
                      ],
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Game starts automatically once $leadName confirms the Hiding Zone.',
                          style: pageTheme.textTheme.bodySmall,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: controller.isManualSyncingLobby
                              ? null
                              : () => controller.syncLobbyNow(
                                    fetchLocationFirst: false,
                                    forcePoll: true,
                                    manual: true,
                                  ),
                          icon: controller.isManualSyncingLobby
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.sync),
                          label: const Text('Check Status Now'),
                        ),
                      ],
                    ),
            ),
          );
        }

        return isJetLag
            ? JetLagDarkBlueScope(child: Builder(builder: buildScreen))
            : buildScreen(context);
      },
    );
  }

  Widget _buildPickerBody(
    BuildContext context, {
    required JetLagGame game,
    required List<TrainStation> stations,
    required TrainStation? selectedStation,
    required double radiusMeters,
    required String radiusLabel,
  }) {
    final center = _initialCenter(selectedStation);
    final isJetLagTheme =
        widget.controller.themeMode == AppThemeMode.jetLag;
    final cityRegions = game.effectiveCityRegions;
    final useCustomBuilder = widget.mapBuilder != null;
    final hasMultipleCities = cityRegions.length > 1;
    final polygons = !useCustomBuilder
        ? const <Polygon>[]
        : (hasMultipleCities
            ? buildMultiCityFillPolygons(cityRegions, alpha: 0.12)
            : <Polygon>[
                for (final poly in game.effectiveRegionPolygons)
                  Polygon(
                    points: poly
                        .map((p) => LatLng(p.latitude, p.longitude))
                        .toList(),
                    color: Colors.teal.withValues(alpha: 0.12),
                    borderColor:
                        singleCityBorderColor(isJetLagTheme: isJetLagTheme),
                    borderStrokeWidth: 2.5,
                  ),
              ]);
    final polylines = !useCustomBuilder
        ? const <Polyline>[]
        : buildMultiCityBorderPolylines(cityRegions);

    final circles = <CircleMarker>[
      if (selectedStation != null)
        CircleMarker(
          point: LatLng(
            selectedStation.location.latitude,
            selectedStation.location.longitude,
          ),
          radius: radiusMeters,
          useRadiusInMeter: true,
          color: Colors.blue.withValues(alpha: 0.14),
          borderColor: Colors.blue.shade700,
          borderStrokeWidth: 2.5,
        ),
    ];

    final liveGps = widget.controller.currentLocation ??
        game.lobby.hiderGroupGps?.location;
    final liveGpsColor = widget.controller.useMockGps
        ? Colors.amber.shade700
        : Colors.green.shade700;

    final liveGpsMarker = liveGps == null
        ? null
        : Marker(
            point: LatLng(liveGps.latitude, liveGps.longitude),
            width: 44,
            height: 44,
            child: Tooltip(
              key: const Key('hiding_zone_live_gps_pin'),
              message: 'Your Position',
              child: Center(
                child: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: liveGpsColor,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 3),
                    boxShadow: const [
                      BoxShadow(
                        color: Colors.black26,
                        blurRadius: 4,
                        offset: Offset(0, 1),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );

    if (!useCustomBuilder &&
        (!identical(_cachedStationPinsSrc, stations) ||
            !identical(_cachedStationPinsSelectedSrc, game.selectedRegions) ||
            !identical(_cachedStationPinsCitiesSrc, game.cities) ||
            _cachedStationPinsSelectedId != selectedStation?.id)) {
      _cachedStationPins = [
        for (final s in stations)
          FastStationPin(
            station: s,
            fillColor: selectedStation?.id == s.id
                ? Colors.blue.shade700
                : stationPinColor(s, cityRegions),
            borderColor: Colors.white,
            borderWidth: selectedStation?.id == s.id ? 2.5 : 1.5,
            radiusPx: selectedStation?.id == s.id ? 16.0 : 12.0,
            iconSizePx: 13.0,
            priority: selectedStation?.id == s.id ? 2 : 0,
          ),
      ];
      _cachedStationPinsSrc = stations;
      _cachedStationPinsSelectedSrc = game.selectedRegions;
      _cachedStationPinsCitiesSrc = game.cities;
      _cachedStationPinsSelectedId = selectedStation?.id;
    }

    final markers = !useCustomBuilder
        ? <Marker>[?liveGpsMarker]
        : <Marker>[
            for (final s in stations)
              Marker(
                point: LatLng(s.location.latitude, s.location.longitude),
                width: selectedStation?.id == s.id ? 32 : 24,
                height: selectedStation?.id == s.id ? 32 : 24,
                child: GestureDetector(
                  onTap: () => _selectStation(s),
                  child: Tooltip(
                    message: s.name,
                    child: Container(
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: selectedStation?.id == s.id
                            ? Colors.blue.shade700
                            : stationPinColor(s, cityRegions),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white,
                          width: selectedStation?.id == s.id ? 2.5 : 1.5,
                        ),
                      ),
                      child: const Icon(
                        Icons.train,
                        color: Colors.white,
                        size: 13,
                      ),
                    ),
                  ),
                ),
              ),
            ?liveGpsMarker,
          ];

    final infoCard = Card(
      margin: EdgeInsets.zero,
      color: isJetLagTheme
          ? JetLagPalette.navy
          : Colors.green.withValues(alpha: 0.08),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Icon(
              Icons.shield_outlined,
              color: isJetLagTheme
                  ? Colors.green.shade300
                  : Colors.green.shade700,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'You are the 1st Hider in the team list. Pick one of the train stations for this round\'s $radiusLabel Hiding Zone — teams are now locked.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: isJetLagTheme ? Colors.white : null,
                    ),
              ),
            ),
          ],
        ),
      ),
    );

    final mapPreview = ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.mapBuilder != null
              ? widget.mapBuilder!(
                  context,
                  mapController: _mapController,
                  initialCenter: LatLng(
                    center.latitude,
                    center.longitude,
                  ),
                  polygons: polygons,
                  polylines: polylines,
                  circles: circles,
                  markers: markers,
                  onCameraCenterChanged: (_) {},
                  onTap: (_) {},
                )
              : FlutterMap(
                  mapController: _mapController,
                  options: MapOptions(
                    initialCenter: LatLng(
                      center.latitude,
                      center.longitude,
                    ),
                    initialZoom: 12.0,
                    minZoom: kAppMapMinZoom,
                    maxZoom: kAppMapMaxZoom,
                    cameraConstraint: kAppMapCameraConstraint,
                    onMapReady: () {
                      _mapReady = true;
                      _fitRegionIfReady();
                    },
                    onTap: (_, latLng) {
                      if (_mapReady && _cachedStationPins.isNotEmpty) {
                        final hit = hitTestFastStation(
                          camera: _mapController.camera,
                          tapLatLng: latLng,
                          pins: _cachedStationPins,
                        );
                        if (hit != null) {
                          _selectStation(hit);
                        }
                      }
                    },
                  ),
                  children: [
                    const AppOsmTileLayer(),
                    FastRegionOverlayLayer(
                      cityRegions: cityRegions,
                      fallbackPolygons: game.effectiveRegionPolygons,
                      isJetLagTheme: isJetLagTheme,
                      multiCityFillAlpha: 0.12,
                      singleCityFillAlpha: 0.12,
                      singleCityBorderWidth: 2.5,
                    ),
                    if (game.visibleRailTracks.isNotEmpty)
                      FastRailTracksLayer(
                        tracks: game.visibleRailTracks,
                      ),
                    if (circles.isNotEmpty)
                      CircleLayer(
                        circles: circles,
                        optimizeRadiusInMeters: true,
                      ),
                    if (_cachedStationPins.isNotEmpty)
                      FastStationsLayer(pins: _cachedStationPins),
                    if (markers.isNotEmpty) MarkerLayer(markers: markers),
                  ],
                ),
          Positioned(
            top: 8,
            right: 8,
            child: Material(
              color: isJetLagTheme
                  ? JetLagPalette.navy.withValues(alpha: 0.92)
                  : Theme.of(context).colorScheme.surface.withValues(alpha: 0.9),
              shape: const CircleBorder(),
              elevation: 2,
              child: IconButton(
                tooltip: 'Center on GPS',
                visualDensity: VisualDensity.compact,
                icon: widget.controller.isLocating
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        Icons.my_location,
                        size: 18,
                        color: isJetLagTheme
                            ? Colors.white
                            : Theme.of(context).colorScheme.primary,
                      ),
                onPressed: () async {
                  final pos = await widget.controller.fetchCurrentLocation() ??
                      liveGps;
                  if (pos != null && mounted && _mapReady) {
                    _mapController.move(
                      LatLng(pos.latitude, pos.longitude),
                      14.0,
                    );
                  }
                },
              ),
            ),
          ),
        ],
      ),
    );

    final sortedStations = List<TrainStation>.of(stations);
    if (liveGps != null) {
      sortedStations.sort(
        (a, b) => GeoMath.haversineMeters(liveGps, a.location).compareTo(
          GeoMath.haversineMeters(liveGps, b.location),
        ),
      );
    }
    final nearestStation =
        liveGps != null && sortedStations.isNotEmpty ? sortedStations.first : null;
    final nearestStationDist = nearestStation != null && liveGps != null
        ? GeoMath.haversineMeters(liveGps, nearestStation.location)
        : null;

    final stationCard = Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Choose Hiding Station',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
                if (nearestStation != null && nearestStationDist != null) ...[
                  const SizedBox(width: 8),
                  Flexible(
                    child: ActionChip(
                      key: const Key('hiding_zone_nearest_chip'),
                      visualDensity: const VisualDensity(
                        horizontal: -2,
                        vertical: -4,
                      ),
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      avatar: Icon(
                        Icons.near_me,
                        size: 14,
                        color: isJetLagTheme
                            ? JetLagPalette.liveEmerald
                            : Theme.of(context).colorScheme.primary,
                      ),
                      label: Text(
                        'Nearest (${GeoMath.formatMeters(nearestStationDist)})',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      onPressed: () {
                        appHapticLight();
                        _selectStation(nearestStation);
                      },
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            if (stations.isNotEmpty) ...[
              QuestionOptionPickerField<TrainStation?>(
                key: ValueKey(
                  'zone_station_${sortedStations.length}_${selectedStation?.id}',
                ),
                labelText: 'Pick a train station',
                sheetTitle: 'Pick a train station',
                sheetIcon: Icons.train,
                searchable: true,
                searchHintText: 'Search stations...',
                value: selectedStation,
                isEmpty: selectedStation == null,
                items: sortedStations,
                displayLabel: selectedStation?.name ?? '',
                itemLabelBuilder: (s) => s?.name ?? '',
                itemSubtitleBuilder: liveGps == null
                    ? null
                    : (s) {
                        if (s == null) return null;
                        final d = GeoMath.haversineMeters(
                          liveGps,
                          s.location,
                        );
                        final inside = d <= radiusMeters;
                        return '${GeoMath.formatMeters(d)} away'
                            '${inside ? ' • Inside zone' : ''}';
                      },
                filled: isJetLagTheme,
                fillColor: isJetLagTheme ? JetLagPalette.navyElevated : null,
                onSelected: (chosen) {
                  if (chosen != null) _selectStation(chosen);
                },
              ),
              if (selectedStation != null) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Selected: ${selectedStation.name} ($radiusLabel zone)',
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(
                              color: isJetLagTheme
                                  ? Colors.lightBlue.shade200
                                  : Colors.blue.shade700,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(0, 32),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () => setState(() {
                        _selectedStationId = null;
                      }),
                      child: const Text('Clear', maxLines: 1, softWrap: false),
                    ),
                  ],
                ),
              ],
            ] else
              Text(
                'No train stations were loaded in Game Setup. Start a new game and load train stations in Step 3 to pick a legal hiding zone.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.error,
                    ),
              ),
          ],
        ),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final availableHeight = constraints.maxHeight;
        final expandMapToFill = availableHeight >= 420;
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: expandMapToFill
              ? SizedBox(
                  height: availableHeight - 24,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      infoCard,
                      const SizedBox(height: 12),
                      Expanded(child: mapPreview),
                      const SizedBox(height: 12),
                      stationCard,
                    ],
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    infoCard,
                    const SizedBox(height: 12),
                    SizedBox(height: 220, child: mapPreview),
                    const SizedBox(height: 12),
                    stationCard,
                  ],
                ),
        );
      },
    );
  }

  Widget _buildWaitingBody(
    BuildContext context, {
    required JetLagGame game,
    required String leadName,
  }) {
    final isJetLag = widget.controller.themeMode == AppThemeMode.jetLag;
    Widget buildBody(BuildContext bodyCtx) {
      final theme = Theme.of(bodyCtx);
      final isSeeker = game.role == PlayerRole.seeker;
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Icon(
                    Icons.hourglass_top,
                    size: 48,
                    color: isJetLag
                        ? Colors.white
                        : theme.colorScheme.primary,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Waiting for $leadName to Select Zone',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    isSeeker
                        ? 'Teams are now locked for Round ${game.roundNumber}. The map will open automatically once the Hider team locks in their hiding zone.'
                        : 'Teams are now locked for Round ${game.roundNumber}. Your Lead Hider ($leadName) is choosing the team\'s hiding station.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: LobbyTeamRosterSection(
                controller: widget.controller,
                allowRoleSwitch: false,
              ),
            ),
          ),
        ],
      );
    }

    return isJetLag
        ? Theme(
            data: jetLagDarkBlueTheme(context),
            child: Builder(builder: buildBody),
          )
        : buildBody(context);
  }
}
