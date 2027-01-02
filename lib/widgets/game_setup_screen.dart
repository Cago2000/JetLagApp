import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../models/question_models.dart';
import '../models/station_models.dart';
import '../services/landmark_search_service.dart';
import '../state/game_controller.dart';
import 'app_osm_tile_layer.dart';
import 'custom_questions_screen.dart';
import 'debug_menu_sheet.dart';
import 'fast_map_layers.dart';
import 'ui_kit.dart';
import 'map_overlays_builder.dart';
import 'map_tracker_tab.dart';
import 'region_picker_widgets.dart';

/// Shared numbered section card used across Game Setup steps.
class SetupSectionCard extends StatelessWidget {
  const SetupSectionCard({
    super.key,
    required this.stepNumber,
    required this.title,
    required this.child,
    this.trailing,
  });

  final String stepNumber;
  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final badgeAccent = isDark ? cs.primary : cs.primary;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 30,
                  height: 24,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: badgeAccent.withValues(alpha: isDark ? 0.22 : 0.14),
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(
                      color: badgeAccent.withValues(alpha: 0.55),
                    ),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '0$stepNumber',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.4,
                        color: isDark ? Colors.white : cs.primary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w900,
                          letterSpacing: -0.25,
                        ),
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: 6),
                  Flexible(
                    flex: 0,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 136),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: trailing!,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const DashedTicketDivider(height: 22),
            child,
          ],
        ),
      ),
    );
  }
}

/// Pre-game setup screen where players configure game scale, role,
/// play region, and train stations before opening the live tracker map.
class GameSetupScreen extends StatefulWidget {
  const GameSetupScreen({
    super.key,
    required this.controller,
    this.mapBuilder,
    this.onBack,
    this.onSetupFinished,
  });

  final GameController controller;
  final MapCanvasBuilder? mapBuilder;
  final VoidCallback? onBack;
  final Future<void> Function()? onSetupFinished;

  @override
  State<GameSetupScreen> createState() => _GameSetupScreenState();
}

class _GameSetupScreenState extends State<GameSetupScreen> {
  late final TextEditingController _nameController;
  late final TextEditingController _relayUrlController;
  late final TextEditingController _customHidingMinController;
  late final TextEditingController _customZoneRadiusMetersController;
  final MapController _previewMapController = MapController();

  String _trackedGameId = '';
  GameSize _trackedGameSize = GameSize.medium;
  String _lastSyncedDefaultRelay = '';
  String? _relayUrlError;
  bool _previewMapReady = false;
  late bool _loadTrainStations;
  bool _loadSubwayLightRail = false;
  bool _loadRailLines = false;
  bool _loadDistricts = true;
  final Set<MeasuringCategory> _selectedLandmarkCategories = {
    MeasuringCategory.hospital,
    MeasuringCategory.museum,
    MeasuringCategory.library,
  };
  List<SelectedRegion>? _cachedPreviewSelectedSrc;
  List<DistrictBoundary>? _cachedPreviewCitiesSrc;
  List<GeoPoint>? _cachedPreviewAreaPtsSrc;
  List<SelectedRegion>? _lastFittedSelectedRegions;
  List<DistrictBoundary>? _lastFittedCities;
  List<GeoPoint>? _lastFittedAreaPoints;
  bool _relayFieldHasText = false;
  List<TrainStation>? _cachedPreviewStationsSrc;
  bool? _cachedPreviewShowStations;
  bool? _cachedPreviewJetLag;
  List<Polygon> _cachedPreviewPolygons = const [];
  List<Polyline> _cachedPreviewPolylines = const [];
  List<Marker> _cachedPreviewMarkers = const [];
  List<FastStationPin> _cachedPreviewStationPins = const [];

  @override
  void initState() {
    super.initState();
    _loadTrainStations = true;
    _nameController = TextEditingController(
      text: widget.controller.activeGame.name,
    );
    _lastSyncedDefaultRelay = widget.controller.defaultRelayBaseUrl;
    final initialRelay = widget.controller.lobby.relayBaseUrl.trim().isNotEmpty
        ? widget.controller.lobby.relayBaseUrl.trim()
        : _lastSyncedDefaultRelay;
    _relayUrlController = TextEditingController(text: initialRelay);
    _relayFieldHasText = initialRelay.isNotEmpty;
    _trackedGameId = widget.controller.activeGame.id;
    _trackedGameSize = widget.controller.activeGame.size;
    _customHidingMinController = TextEditingController(
      text: '${widget.controller.activeGame.effectiveHidingPeriodMinutes}',
    );
    _customZoneRadiusMetersController = TextEditingController(
      text: widget.controller.activeGame.effectiveHidingZoneRadiusMeters
          .toStringAsFixed(0),
    );
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _nameController.dispose();
    _relayUrlController.dispose();
    _customHidingMinController.dispose();
    _customZoneRadiusMetersController.dispose();
    _previewMapController.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    final game = widget.controller.activeGame;
    final currentDefault = widget.controller.defaultRelayBaseUrl;
    if (game.id != _trackedGameId) {
      _trackedGameId = game.id;
      _trackedGameSize = game.size;
      _nameController.text = game.name;
      final nextRelay = game.lobby.relayBaseUrl.trim().isNotEmpty
          ? game.lobby.relayBaseUrl.trim()
          : currentDefault;
      _relayUrlController.text = nextRelay;
      _lastSyncedDefaultRelay = currentDefault;
      _relayUrlError = null;
      _customHidingMinController.text = '${game.effectiveHidingPeriodMinutes}';
      _customZoneRadiusMetersController.text =
          game.effectiveHidingZoneRadiusMeters.toStringAsFixed(0);
      _loadTrainStations = true;
    } else {
      if (game.size != _trackedGameSize) {
        _trackedGameSize = game.size;
        _customHidingMinController.text = '${game.effectiveHidingPeriodMinutes}';
        _customZoneRadiusMetersController.text =
            game.effectiveHidingZoneRadiusMeters.toStringAsFixed(0);
      }
      if (currentDefault != _lastSyncedDefaultRelay &&
          _relayUrlController.text.trim() == _lastSyncedDefaultRelay) {
        _lastSyncedDefaultRelay = currentDefault;
        _relayUrlController.text = currentDefault;
        _relayUrlError = null;
      }
    }
    _fitPreviewIfReady();
  }

  ButtonStyle _segmentedButtonStyle(ColorScheme cs, {required bool isDark}) =>
      SegmentedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        visualDensity: VisualDensity.compact,
        foregroundColor: isDark ? Colors.white : null,
        selectedBackgroundColor: cs.primary,
        selectedForegroundColor: cs.onPrimary,
      );

  Widget _buildDataFilterChip({
    required ColorScheme cs,
    required bool isDark,
    required String label,
    required bool selected,
    required bool isActiveNow,
    required ValueChanged<bool>? onSelected,
  }) {
    return FilterChip(
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      selectedColor: cs.primary,
      checkmarkColor: cs.onPrimary,
      labelStyle: selected
          ? TextStyle(color: cs.onPrimary, fontWeight: FontWeight.w600)
          : (isDark ? const TextStyle(color: Colors.white) : null),
      avatar: isActiveNow
          ? SizedBox(
              width: 18,
              height: 18,
              child: Center(
                child: SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: selected ? cs.onPrimary : cs.primary,
                  ),
                ),
              ),
            )
          : null,
      label: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      selected: selected,
      onSelected: onSelected,
    );
  }

  GeoPoint get _fallbackCenter =>
      widget.controller.currentLocation ?? GeoMath.defaultCenter;

  void _fitPreviewIfReady({bool force = false}) {
    final game = widget.controller.activeGame;
    if (!force &&
        identical(_lastFittedSelectedRegions, game.selectedRegions) &&
        identical(_lastFittedCities, game.cities) &&
        identical(_lastFittedAreaPoints, game.gameAreaPoints)) {
      return;
    }
    final points = game.allRegionBoundaryPoints;
    if (!_previewMapReady || points.length < 3 || widget.mapBuilder != null) {
      return;
    }
    _lastFittedSelectedRegions = game.selectedRegions;
    _lastFittedCities = game.cities;
    _lastFittedAreaPoints = game.gameAreaPoints;
    final bounds = LatLngBounds.fromPoints(
      points.map((p) => LatLng(p.latitude, p.longitude)).toList(),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_previewMapReady) return;
      _previewMapController.fitCamera(
        CameraFit.bounds(
          bounds: bounds,
          padding: const EdgeInsets.all(20),
        ),
      );
    });
  }

  Future<void> _saveGameNameIfNeeded() async {
    final typed = _nameController.text.trim();
    if (typed.isNotEmpty && typed != widget.controller.activeGame.name) {
      await widget.controller.renameActiveGame(typed);
    }
  }

  Future<void> _finishSetupAndOpenLobby() async {
    if (widget.controller.activeGame.activeStations.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              'Add or load at least 1 train station in Step 3 before opening the lobby.',
            ),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
      return;
    }
    final rawRelay = _relayUrlController.text;
    if (!GameController.isValidRelayUrlInput(rawRelay)) {
      setState(() {
        _relayUrlError = 'Enter a valid https:// Firebase Database URL.';
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              'Enter a valid https:// Firebase Database URL in Step 4.',
            ),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
      return;
    }
    if (_relayUrlError != null) {
      setState(() => _relayUrlError = null);
    }
    await _saveGameNameIfNeeded();
    final cleanedRelay = GameController.normalizeRelayUrlInput(rawRelay);
    if (cleanedRelay != widget.controller.lobby.relayBaseUrl.trim()) {
      await widget.controller.setDraftLobbyRelayBaseUrl(cleanedRelay);
    }
    if (widget.onSetupFinished != null) {
      await widget.onSetupFinished!();
    } else {
      await widget.controller.finishHostSetupAndOpenLobby(
        relayBaseUrl: cleanedRelay,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final isJetLagTheme =
            widget.controller.themeMode == AppThemeMode.jetLag;
        Widget buildSetupScaffold(BuildContext pageCtx) {
          final theme = Theme.of(pageCtx);
          final cs = theme.colorScheme;
          final isDark = theme.brightness == Brightness.dark;
          final fieldStyle = isDark ? const TextStyle(color: Colors.white) : null;
          final fieldFill = isDark ? JetLagPalette.navyElevated : null;
          final game = widget.controller.activeGame;
          final analysis = widget.controller.analysis;
          final hasArea = game.hasGameArea;
          final stations = game.activeStations;
          final radiusLabel =
              GeoMath.formatMeters(game.effectiveHidingZoneRadiusMeters);
          final polysSrc = game.effectiveRegionPolygons;
          final regionsSrc = game.effectiveCityRegions;
          final stationsSrc = stations;
          final showStationsSrc = game.showStationsOnMap;
          final useCustomBuilder = widget.mapBuilder != null;
          if (!identical(_cachedPreviewSelectedSrc, game.selectedRegions) ||
              !identical(_cachedPreviewCitiesSrc, game.cities) ||
              !identical(_cachedPreviewAreaPtsSrc, game.gameAreaPoints) ||
              !identical(_cachedPreviewStationsSrc, stationsSrc) ||
              _cachedPreviewShowStations != showStationsSrc ||
              _cachedPreviewJetLag != isJetLagTheme) {
            if (useCustomBuilder) {
              final hasMultipleCities = regionsSrc.length > 1;
              _cachedPreviewPolygons = hasMultipleCities
                  ? buildMultiCityFillPolygons(regionsSrc, alpha: 0.14)
                  : [
                      for (final poly in polysSrc)
                        Polygon(
                          points: poly
                              .map((p) => LatLng(p.latitude, p.longitude))
                              .toList(),
                          color: Colors.teal.withValues(alpha: 0.14),
                          borderColor: singleCityBorderColor(
                            isJetLagTheme: isJetLagTheme,
                          ),
                          borderStrokeWidth: 2.5,
                        ),
                    ];
              _cachedPreviewPolylines =
                  buildMultiCityBorderPolylines(regionsSrc);
              _cachedPreviewMarkers = [
                if (showStationsSrc)
                  for (final s in stationsSrc)
                    Marker(
                      point: LatLng(s.location.latitude, s.location.longitude),
                      width: 22,
                      height: 22,
                      child: Container(
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: stationPinColor(s, regionsSrc),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 1.5),
                        ),
                        child: const Icon(
                          Icons.train,
                          color: Colors.white,
                          size: 12,
                        ),
                      ),
                    ),
              ];
            } else {
              _cachedPreviewStationPins = [
                if (showStationsSrc)
                  for (final s in stationsSrc)
                    FastStationPin(
                      station: s,
                      fillColor: stationPinColor(s, regionsSrc),
                      borderColor: Colors.white,
                      borderWidth: 1.5,
                      radiusPx: 11.0,
                      iconSizePx: 12.0,
                    ),
              ];
            }
            _cachedPreviewSelectedSrc = game.selectedRegions;
            _cachedPreviewCitiesSrc = game.cities;
            _cachedPreviewAreaPtsSrc = game.gameAreaPoints;
            _cachedPreviewStationsSrc = stationsSrc;
            _cachedPreviewShowStations = showStationsSrc;
            _cachedPreviewJetLag = isJetLagTheme;
          }
          final previewPolygons = _cachedPreviewPolygons;
          final previewPolylines = _cachedPreviewPolylines;
          final previewCircles = const <CircleMarker>[];
          final previewMarkers = _cachedPreviewMarkers;
          final previewStationPins = _cachedPreviewStationPins;

        return Scaffold(
          appBar: AppBar(
            leading: widget.onBack != null
                ? IconButton(
                    tooltip: 'Back',
                    onPressed: widget.onBack,
                    icon: const Icon(Icons.arrow_back),
                  )
                : null,
            title: const Text(
              'Game Setup',
              style: TextStyle(fontSize: 18),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            actions: [
              if (widget.controller.isDebugModeEnabled)
                IconButton(
                  tooltip: 'Debug Menu',
                  onPressed: () =>
                      showDebugMenuSheet(context, widget.controller),
                  icon: Badge(
                    isLabelVisible: widget.controller.debugRevealHiderToSeeker ||
                        widget.controller.debugDisableQuestionWait ||
                        widget.controller.useMockGps,
                    backgroundColor: Colors.amber.shade800,
                    child: const Icon(Icons.bug_report),
                  ),
                ),
            ],
          ),
          body: TransitGridBackdrop(
            showRadarRings: false,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: [
              // 1. Play Cities
              SetupSectionCard(
                stepNumber: '1',
                title: 'Select Cities',
                trailing: hasArea
                    ? Chip(
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        label: Text(
                          '${analysis.totalAreaSqKm.toStringAsFixed(1)} km²',
                          maxLines: 1,
                          softWrap: false,
                        ),
                        backgroundColor:
                            Colors.teal.withValues(alpha: isDark ? 0.28 : 0.14),
                      )
                    : null,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: SizedBox(
                        height: (MediaQuery.sizeOf(context).height * 0.25)
                            .clamp(185.0, 250.0),
                        child: RepaintBoundary(
                          child: widget.mapBuilder != null
                            ? widget.mapBuilder!(
                                context,
                                mapController: _previewMapController,
                                initialCenter: LatLng(
                                  _fallbackCenter.latitude,
                                  _fallbackCenter.longitude,
                                ),
                                polygons: previewPolygons,
                                polylines: previewPolylines,
                                circles: previewCircles,
                                markers: previewMarkers,
                                onCameraCenterChanged: (_) {},
                                onTap: (_) {},
                              )
                            : FlutterMap(
                                mapController: _previewMapController,
                                options: MapOptions(
                                  initialCenter: LatLng(
                                    _fallbackCenter.latitude,
                                    _fallbackCenter.longitude,
                                  ),
                                  initialZoom: 11.0,
                                  minZoom: kAppMapMinZoom,
                                  maxZoom: kAppMapMaxZoom,
                                  cameraConstraint: kAppMapCameraConstraint,
                                  interactionOptions: const InteractionOptions(
                                    flags: InteractiveFlag.none,
                                  ),
                                  onMapReady: () {
                                    _previewMapReady = true;
                                    _fitPreviewIfReady(force: true);
                                  },
                                ),
                                children: [
                                  const AppOsmTileLayer(),
                                  FastRegionOverlayLayer(
                                    cityRegions: regionsSrc,
                                    fallbackPolygons: polysSrc,
                                    isJetLagTheme: isJetLagTheme,
                                    multiCityFillAlpha: 0.14,
                                    singleCityFillAlpha: 0.14,
                                    singleCityBorderWidth: 2.5,
                                  ),
                                  if (game.visibleRailTracks.isNotEmpty)
                                    FastRailTracksLayer(
                                      tracks: game.visibleRailTracks,
                                    ),
                                  if (previewStationPins.isNotEmpty)
                                    FastStationsLayer(
                                      pins: previewStationPins,
                                    ),
                                ],
                              ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    CityRegionSearchPanel(
                      controller: widget.controller,
                      onRegionChanged: () => _fitPreviewIfReady(force: true),
                    ),
                    if (hasArea && game.selectedRegions.isEmpty) ...[
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: widget.controller.clearGameArea,
                          icon: Icon(
                            Icons.delete_outline,
                            size: 18,
                            color: isDark ? Colors.red.shade300 : Colors.red,
                          ),
                          label: Text(
                            'Clear Area',
                            style: TextStyle(
                              color: isDark ? Colors.red.shade300 : Colors.red,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 2. Game Details & Scale
              SetupSectionCard(
                stepNumber: '2',
                title: 'Game Scale',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _nameController,
                      style: fieldStyle,
                      decoration: InputDecoration(
                        labelText: 'Game Name',
                        filled: isDark,
                        fillColor: fieldFill,
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                      onSubmitted: (_) => _saveGameNameIfNeeded(),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Game Size',
                      style: theme.textTheme.labelLarge,
                    ),
                    const SizedBox(height: 6),
                    SegmentedButton<GameSize>(
                      showSelectedIcon: false,
                      style: _segmentedButtonStyle(cs, isDark: isDark),
                      segments: [
                        for (final s in GameSize.selectablePresets)
                          ButtonSegment(
                            value: s,
                            label: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                s.label,
                                maxLines: 1,
                                softWrap: false,
                              ),
                            ),
                          ),
                      ],
                      selected: {
                        game.size == GameSize.custom
                            ? GameSize.medium
                            : game.size,
                      },
                      onSelectionChanged: (sel) async {
                        final chosen = sel.first;
                        await widget.controller.setGameSize(chosen);
                        if (!mounted) return;
                        _trackedGameSize = chosen;
                        _customHidingMinController.text =
                            '${chosen.hidingPeriodMinutes}';
                        _customZoneRadiusMetersController.text =
                            chosen.hidingZoneRadiusMeters.toStringAsFixed(0);
                      },
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: TextField(
                            key: const Key('setup_hiding_time_field'),
                            controller: _customHidingMinController,
                            keyboardType: TextInputType.number,
                            style: fieldStyle,
                            decoration: InputDecoration(
                              labelText: 'Hiding Time',
                              suffixText: 'min',
                              suffixStyle: isDark
                                  ? const TextStyle(color: Color(0xFFD1D5DB))
                                  : null,
                              filled: isDark,
                              fillColor: fieldFill,
                              border: const OutlineInputBorder(),
                              isDense: true,
                              errorText: () {
                                final raw =
                                    _customHidingMinController.text.trim();
                                if (raw.isEmpty) return 'Min 1 min';
                                final p = int.tryParse(raw);
                                return (p == null || p < 1)
                                    ? 'Min 1 min'
                                    : null;
                              }(),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 12,
                              ),
                            ),
                            onChanged: (val) {
                              final parsed = int.tryParse(val.trim());
                              if (parsed != null && parsed >= 1) {
                                widget.controller.setCustomGameSizeSettings(
                                  hidingMinutes: parsed,
                                );
                              }
                              setState(() {});
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 3,
                          child: TextField(
                            key: const Key('setup_hiding_zone_radius_field'),
                            controller: _customZoneRadiusMetersController,
                            keyboardType: TextInputType.number,
                            style: fieldStyle,
                            decoration: InputDecoration(
                              labelText: 'Hiding Zone Radius',
                              suffixText: 'm',
                              suffixStyle: isDark
                                  ? const TextStyle(color: Color(0xFFD1D5DB))
                                  : null,
                              filled: isDark,
                              fillColor: fieldFill,
                              border: const OutlineInputBorder(),
                              isDense: true,
                              errorText: () {
                                final raw = _customZoneRadiusMetersController
                                    .text
                                    .trim();
                                if (raw.isEmpty) return 'Min 50 m';
                                final p = double.tryParse(
                                  raw.replaceAll(',', '.'),
                                );
                                return (p == null || p < 50)
                                    ? 'Min 50 m'
                                    : null;
                              }(),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 12,
                              ),
                            ),
                            onChanged: (val) {
                              final parsed = double.tryParse(
                                val.trim().replaceAll(',', '.'),
                              );
                              if (parsed != null && parsed >= 50) {
                                widget.controller.setCustomGameSizeSettings(
                                  hidingZoneRadiusMeters: parsed,
                                );
                              }
                              setState(() {});
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: isDark ? Colors.white : cs.primary,
                        backgroundColor:
                            isDark ? jetLagLightBlueTagColor : null,
                        side: BorderSide(
                          color: isDark
                              ? const Color(0xFF4E6D92)
                              : cs.primary,
                        ),
                      ),
                      onPressed: () {
                        Navigator.of(pageCtx).push<void>(
                          MaterialPageRoute(
                            builder: (_) => CustomQuestionsScreen(
                              controller: widget.controller,
                            ),
                          ),
                        );
                      },
                      icon: const Icon(Icons.checklist, size: 18),
                      label: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'Configure Questions (${game.enabledQuestionCount}/${game.availableCatalogItems.length} enabled)',
                          maxLines: 1,
                          softWrap: false,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${game.size.scopeDescription} • ${game.effectiveHidingPeriodMinutes} min hiding period • $radiusLabel station zone',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: isDark ? Colors.white : null,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: isDark
                            ? jetLagLightBlueTagColor.withValues(alpha: 0.45)
                            : cs.surfaceContainerHighest.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isDark
                              ? const Color(0xFF4E6D92)
                              : cs.outlineVariant,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.bolt_rounded,
                            size: 20,
                            color: game.expertModeEnabled
                                ? JetLagPalette.activeOrange
                                : (isDark
                                    ? Colors.white70
                                    : cs.onSurfaceVariant),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Expert Mode',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                    color: isDark
                                        ? Colors.white
                                        : cs.onSurface,
                                  ),
                                ),
                                Text(
                                  'Radar/Thermometer/Matching\nNo Answer doubles costs',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: isDark
                                        ? const Color(0xFFD1D5DB)
                                        : cs.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Switch(
                            key: const Key('expert_mode_switch'),
                            value: game.expertModeEnabled,
                            onChanged: widget.controller.setExpertModeEnabled,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 3. Unified City API Data Loader (Stations, Districts, Landmarks, Water, Sea Level)
              SetupSectionCard(
                stepNumber: '3',
                title: 'Load City Data',
                trailing: stations.isNotEmpty
                    ? Chip(
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        label: Text(
                          '${stations.length} stations',
                          maxLines: 1,
                          softWrap: false,
                        ),
                        backgroundColor:
                            Colors.teal.withValues(alpha: isDark ? 0.28 : 0.14),
                      )
                    : Chip(
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        label: Text(
                          'Min 1 station',
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(
                            color: isDark
                                ? const Color(0xFFBAE6FD)
                                : Colors.blue.shade800,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        backgroundColor: isDark
                            ? jetLagLightBlueTagColor
                            : Colors.lightBlue.withValues(alpha: 0.16),
                        side: BorderSide(
                          color: isDark
                              ? const Color(0xFF60A5FA)
                              : Colors.lightBlue.shade300,
                        ),
                      ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Toggle which aspects to fetch for your selected cities, then load them all at once.',
                      style: theme.textTheme.bodySmall,
                    ),
                    if (widget.controller.areSelectedCitiesCachedOffline) ...[
                      const SizedBox(height: 6),
                      Row(
                        key: const Key('setup_cached_offline_badge'),
                        children: [
                          Icon(
                            Icons.offline_pin_outlined,
                            size: 15,
                            color: isDark
                                ? JetLagPalette.liveEmerald
                                : Colors.teal.shade700,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Selected cities are cached locally — previously loaded data restores offline.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: isDark
                                    ? JetLagPalette.liveEmerald
                                    : Colors.teal.shade800,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Transit & Boundaries',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelMedium,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Builder(
                          builder: (context) {
                            final allSelected = _loadTrainStations &&
                                _loadSubwayLightRail &&
                                _loadRailLines &&
                                _loadDistricts &&
                                _selectedLandmarkCategories.length ==
                                    LandmarkSearchService
                                        .preloadableCategories.length;
                            final noneSelected = !_loadTrainStations &&
                                !_loadSubwayLightRail &&
                                !_loadRailLines &&
                                !_loadDistricts &&
                                _selectedLandmarkCategories.isEmpty;
                            final selectedSet = allSelected
                                ? const <bool>{true}
                                : (noneSelected
                                    ? const <bool>{false}
                                    : const <bool>{});
                            return SegmentedButton<bool>(
                              showSelectedIcon: false,
                              emptySelectionAllowed: true,
                              style: _segmentedButtonStyle(
                                cs,
                                isDark: isDark,
                              ).copyWith(
                                tapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                              ),
                              segments: const [
                                ButtonSegment<bool>(
                                  value: true,
                                  label: Text(
                                    'All',
                                    maxLines: 1,
                                    softWrap: false,
                                  ),
                                ),
                                ButtonSegment<bool>(
                                  value: false,
                                  label: Text(
                                    'None',
                                    maxLines: 1,
                                    softWrap: false,
                                  ),
                                ),
                              ],
                              selected: selectedSet,
                              onSelectionChanged:
                                  widget.controller.isLoadingRegionData
                                      ? null
                                      : (next) {
                                          final pickAll = next.contains(true);
                                          final pickNone = next.contains(false);
                                          if (!pickAll && !pickNone) return;
                                          setState(() {
                                            if (pickAll) {
                                              _loadTrainStations = true;
                                              _loadSubwayLightRail = true;
                                              _loadRailLines = true;
                                              _loadDistricts = true;
                                              _selectedLandmarkCategories
                                                ..clear()
                                                ..addAll(
                                                  LandmarkSearchService
                                                      .preloadableCategories,
                                                );
                                            } else {
                                              _loadTrainStations = false;
                                              _loadSubwayLightRail = false;
                                              _loadRailLines = false;
                                              _loadDistricts = false;
                                              _selectedLandmarkCategories
                                                  .clear();
                                            }
                                          });
                                        },
                            );
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildDataFilterChip(
                          cs: cs,
                          isDark: isDark,
                          label: widget
                                  .controller.isTrainStationsLoadedForRegion
                              ? 'Train Stations (${widget.controller.railStationCount})'
                              : 'Train Stations',
                          selected: _loadTrainStations,
                          isActiveNow:
                              widget.controller.regionDataCurrentAspect ==
                                  'Train Stations',
                          onSelected: widget.controller.isLoadingRegionData
                              ? null
                              : (val) =>
                                  setState(() => _loadTrainStations = val),
                        ),
                        const SizedBox(height: 6),
                        _buildDataFilterChip(
                          cs: cs,
                          isDark: isDark,
                          label: widget
                                  .controller.isSubwayLightRailLoadedForRegion
                              ? 'Subway & Light Rail (${widget.controller.subwayLightRailStationCount})'
                              : 'Subway & Light Rail',
                          selected: _loadSubwayLightRail,
                          isActiveNow:
                              widget.controller.regionDataCurrentAspect ==
                                  'Subway & Light Rail',
                          onSelected: widget.controller.isLoadingRegionData
                              ? null
                              : (val) =>
                                  setState(() => _loadSubwayLightRail = val),
                        ),
                        const SizedBox(height: 6),
                        Builder(
                          builder: (context) {
                            final wantLight = _loadSubwayLightRail ||
                                widget.controller
                                    .isSubwayLightRailLoadedForRegion;
                            final wantHeavy = _loadTrainStations ||
                                widget
                                    .controller.isTrainStationsLoadedForRegion ||
                                !wantLight;
                            final railLoaded = widget.controller
                                .isRailLinesLoadedForRegion(
                              includeHeavy: wantHeavy,
                              includeLight: wantLight,
                            );
                            return _buildDataFilterChip(
                              cs: cs,
                              isDark: isDark,
                              label: railLoaded
                                  ? 'Rail Lines (${game.railTracks.length})'
                                  : 'Rail Lines',
                              selected: _loadRailLines,
                              isActiveNow:
                                  widget.controller.regionDataCurrentAspect ==
                                      'Rail Lines',
                              onSelected: widget.controller.isLoadingRegionData
                                  ? null
                                  : (val) =>
                                      setState(() => _loadRailLines = val),
                            );
                          },
                        ),
                        const SizedBox(height: 6),
                        _buildDataFilterChip(
                          cs: cs,
                          isDark: isDark,
                          label: widget.controller.isDistrictsLoadedForRegion
                              ? 'Districts (${game.districts.length})'
                              : 'Districts',
                          selected: _loadDistricts,
                          isActiveNow:
                              widget.controller.regionDataCurrentAspect ==
                                  'Districts',
                          onSelected: widget.controller.isLoadingRegionData
                              ? null
                              : (val) => setState(() => _loadDistricts = val),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Landmarks & Terrain',
                      style: theme.textTheme.labelMedium,
                    ),
                    const SizedBox(height: 6),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var i = 0;
                            i <
                                LandmarkSearchService
                                    .preloadableCategories.length;
                            i++) ...[
                          if (i > 0) const SizedBox(height: 6),
                          Builder(
                            builder: (context) {
                              final cat = LandmarkSearchService
                                  .preloadableCategories[i];
                              final isSeaLevel =
                                  cat == MeasuringCategory.seaLevel;
                              final count =
                                  cat == MeasuringCategory.coastlineOrWater
                                      ? game.waterFeatures.length
                                      : (isSeaLevel
                                          ? (game.hasElevationGrid ? 1 : 0)
                                          : game
                                              .landmarksForCategory(cat)
                                              .length);
                              final selected =
                                  _selectedLandmarkCategories.contains(cat);
                              final isLoaded = widget.controller
                                  .isLandmarkCategoryLoadedForRegion(cat);
                              final isActiveNow =
                                  widget.controller.regionDataCurrentAspect ==
                                      cat.label;
                              final chipText = isSeaLevel
                                  ? (game.hasElevationGrid
                                      ? '${cat.label} (Loaded)'
                                      : cat.label)
                                  : (isLoaded
                                      ? '${cat.label} ($count)'
                                      : cat.label);
                              return _buildDataFilterChip(
                                cs: cs,
                                isDark: isDark,
                                label: chipText,
                                selected: selected,
                                isActiveNow: isActiveNow,
                                onSelected:
                                    widget.controller.isLoadingRegionData
                                        ? null
                                        : (val) => setState(() {
                                              if (val) {
                                                _selectedLandmarkCategories
                                                    .add(cat);
                                              } else {
                                                _selectedLandmarkCategories
                                                    .remove(cat);
                                              }
                                            }),
                              );
                            },
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 12),
                    Builder(
                      builder: (context) {
                        final includeStations = _loadTrainStations;
                        final includeSubway = _loadSubwayLightRail;
                        final includeRails = _loadRailLines;
                        final wantLightRails = includeSubway ||
                            widget.controller.isSubwayLightRailLoadedForRegion;
                        final wantHeavyRails = includeStations ||
                            widget.controller.isTrainStationsLoadedForRegion ||
                            !wantLightRails;
                        final railLoaded =
                            widget.controller.isRailLinesLoadedForRegion(
                          includeHeavy: wantHeavyRails,
                          includeLight: wantLightRails,
                        );
                        final selectedCount = (includeStations ? 1 : 0) +
                            (includeSubway ? 1 : 0) +
                            (includeRails ? 1 : 0) +
                            (_loadDistricts ? 1 : 0) +
                            _selectedLandmarkCategories.length;
                        final missingCount = (includeStations &&
                                    !widget.controller
                                        .isTrainStationsLoadedForRegion
                                ? 1
                                : 0) +
                            (includeSubway &&
                                    !widget.controller
                                        .isSubwayLightRailLoadedForRegion
                                ? 1
                                : 0) +
                            (includeRails && !railLoaded ? 1 : 0) +
                            (_loadDistricts &&
                                    !widget.controller
                                        .isDistrictsLoadedForRegion
                                ? 1
                                : 0) +
                            _selectedLandmarkCategories
                                .where(
                                  (c) => !widget.controller
                                      .isLandmarkCategoryLoadedForRegion(c),
                                )
                                .length;
                        final hasAnyLoaded = game.apiStations.isNotEmpty ||
                            game.districts.isNotEmpty ||
                            game.cachedLandmarks.isNotEmpty ||
                            game.waterFeatures.isNotEmpty ||
                            game.railTracks.isNotEmpty ||
                            game.hasElevationGrid ||
                            widget.controller.isTrainStationsLoadedForRegion ||
                            widget.controller
                                .isSubwayLightRailLoadedForRegion ||
                            widget.controller.isHeavyRailTracksLoadedForRegion ||
                            widget.controller.isLightRailTracksLoadedForRegion ||
                            widget.controller.isDistrictsLoadedForRegion ||
                            widget.controller
                                .isLandmarkCategoryLoadedForRegion(
                              MeasuringCategory.coastlineOrWater,
                            );
                        final buttonLabel = widget.controller.isLoadingRegionData
                            ? (widget.controller.regionDataLoadStatus ??
                                'Loading...')
                            : (selectedCount == 0
                                ? 'Select Data to Load'
                                : (missingCount == 0
                                    ? 'All Selected Data Loaded'
                                    : (missingCount < selectedCount
                                        ? 'Load Missing Data ($missingCount)'
                                        : 'Load Selected Data ($selectedCount)')));
                        return Row(
                          children: [
                            Expanded(
                              child: FilledButton.icon(
                                onPressed: (!hasArea ||
                                        missingCount == 0 ||
                                        widget.controller.isLoadingRegionData)
                                    ? null
                                    : () async {
                                        final res = await widget.controller
                                            .loadSelectedRegionData(
                                          includeStations: includeStations,
                                          includeSubwayAndLightRail:
                                              includeSubway,
                                          includeRailLines: includeRails,
                                          includeDistricts: _loadDistricts,
                                          landmarkCategories:
                                              _selectedLandmarkCategories
                                                  .toList(),
                                          onlyMissing: true,
                                        );
                                        if (!context.mounted) return;
                                        final parts = <String>[];
                                        if (res.stationsFetched != null) {
                                          parts.add(
                                            '${res.stationsFetched} stations',
                                          );
                                        }
                                        if (res.subwayLightRailFetched !=
                                            null) {
                                          parts.add(
                                            '${res.subwayLightRailFetched} subway & light rail',
                                          );
                                        }
                                        if (res.railTracksFetched != null) {
                                          parts.add(
                                            '${res.railTracksFetched} rail lines',
                                          );
                                        }
                                        if (res.districtsFetched != null) {
                                          parts.add(
                                            '${res.districtsFetched} districts',
                                          );
                                        }
                                        if (res.landmarkResults.isNotEmpty) {
                                          parts.add(
                                            '${res.totalLandmarksLoaded} landmarks',
                                          );
                                        }
                                        final summary = parts.isEmpty
                                            ? 'City data load finished.'
                                            : 'Loaded ${parts.join(', ')}.';
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(content: Text(summary)),
                                        );
                                      },
                                icon: widget.controller.isLoadingRegionData
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : Icon(
                                        missingCount == 0 && selectedCount > 0
                                            ? Icons.check_circle_outline
                                            : Icons.cloud_download,
                                        size: 18,
                                      ),
                                label: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    buttonLabel,
                                    maxLines: 1,
                                    softWrap: false,
                                  ),
                                ),
                              ),
                            ),
                            if (hasAnyLoaded &&
                                !widget.controller.isLoadingRegionData) ...[
                              const SizedBox(width: 8),
                              IconButton(
                                tooltip: 'Clear loaded city data',
                                onPressed: () async {
                                  final confirmed = await showConfirmDialog(
                                    context: pageCtx,
                                    title: 'Clear loaded city data?',
                                    message:
                                        'This removes loaded stations, districts, landmarks, water, rail lines, and sea-level data from this game setup.',
                                    confirmLabel: 'Clear Data',
                                    isDestructive: true,
                                  );
                                  if (confirmed) {
                                    await widget.controller
                                        .clearAllLoadedRegionData();
                                  }
                                },
                                icon: const Icon(Icons.delete_outline),
                              ),
                            ],
                          ],
                        );
                      },
                    ),
                    if (!hasArea)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          'Select at least one city in Step 1 first so all API data is filtered to your play area.',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    if (widget.controller.regionDataLoadErrors.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final err
                                in widget.controller.regionDataLoadErrors)
                              Text(
                                err,
                                style: TextStyle(
                                  color: cs.error,
                                  fontSize: 12,
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 4. Lobby Sync Server (Firebase URL autofilled from Settings default)
              SetupSectionCard(
                stepNumber: '4',
                title: 'Lobby Server',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Autofilled from your default in Settings. Only this lobby\'s URL is used — joiners automatically connect via your invite link or QR code.',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      key: const Key('setup_firebase_url_field'),
                      controller: _relayUrlController,
                      keyboardType: TextInputType.url,
                      autocorrect: false,
                      enableSuggestions: false,
                      style: fieldStyle,
                      decoration: InputDecoration(
                        labelText: 'Firebase Database URL',
                        hintText:
                            'https://your-project-default-rtdb.firebasedatabase.app',
                        errorText: _relayUrlError,
                        filled: isDark,
                        fillColor: fieldFill,
                        border: const OutlineInputBorder(),
                        isDense: true,
                        suffixIcon: _relayFieldHasText
                            ? IconButton(
                                tooltip: 'Clear lobby Firebase URL',
                                icon: const Icon(Icons.clear, size: 18),
                                onPressed: () {
                                  _relayUrlController.clear();
                                  setState(() {
                                    _relayUrlError = null;
                                    _relayFieldHasText = false;
                                  });
                                  widget.controller
                                      .setDraftLobbyRelayBaseUrl('');
                                },
                              )
                            : null,
                      ),
                      onChanged: (val) {
                        final hasText = val.isNotEmpty;
                        if (_relayUrlError != null ||
                            hasText != _relayFieldHasText) {
                          setState(() {
                            _relayUrlError = null;
                            _relayFieldHasText = hasText;
                          });
                        }
                        if (GameController.isValidRelayUrlInput(val)) {
                          widget.controller.setDraftLobbyRelayBaseUrl(val);
                        }
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
          ),
          bottomNavigationBar: BottomBarSurface(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  stations.isEmpty
                      ? 'Add or load at least 1 train station in Step 3 before opening the lobby (required for Hiding Zone selection).'
                      : hasArea
                          ? 'Ready: ${analysis.totalAreaSqKm.toStringAsFixed(1)} km² • ${stations.length} station(s) (setup locks when lobby opens)'
                          : '${stations.length} station(s) ready — setup locks once you open the lobby.',
                  style: theme.textTheme.bodySmall?.copyWith(
                        color: isDark
                            ? Colors.white
                            : (stations.isEmpty
                                ? Colors.orange.shade800
                                : null),
                        fontWeight: stations.isEmpty ? FontWeight.w600 : null,
                      ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed:
                      stations.isEmpty ? null : _finishSetupAndOpenLobby,
                  icon: const Icon(Icons.groups),
                  label: const Text('Open Lobby'),
                ),
              ],
            ),
          ),
        );
        }

        return isJetLagTheme
            ? JetLagDarkBlueScope(child: Builder(builder: buildSetupScaffold))
            : buildSetupScaffold(context);
      },
    );
  }
}
