import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../models/geo_models.dart';
import '../models/question_models.dart';
import '../models/station_models.dart';
import '../services/landmark_search_service.dart';
import '../state/game_controller.dart';
import 'custom_questions_screen.dart';
import 'debug_menu_sheet.dart';
import 'map_tracker_tab.dart';
import 'region_picker_widgets.dart';
import 'station_sheet.dart';

enum _RegionSetupMode { city, circle, polygon }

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
  static const GeoPoint _defaultCenter = GeoPoint(47.3769, 8.5417);
  static const List<double> _circleRadiusOptions = [
    5000,
    10000,
    15000,
    25000,
    50000,
    100000,
  ];

  late final TextEditingController _nameController;
  late final TextEditingController _customRadiusKmController;
  late final TextEditingController _customHidingMinController;
  late final TextEditingController _customZoneRadiusMetersController;
  final MapController _previewMapController = MapController();

  String _trackedGameId = '';
  _RegionSetupMode _regionMode = _RegionSetupMode.city;
  double _circleRadiusMeters = 15000;
  bool _previewMapReady = false;
  late bool _loadTrainStations;
  bool _loadDistricts = true;
  final Set<MeasuringCategory> _selectedLandmarkCategories = {
    MeasuringCategory.hospital,
    MeasuringCategory.museum,
    MeasuringCategory.library,
  };

  @override
  void initState() {
    super.initState();
    _loadTrainStations =
        widget.controller.activeGame.stationSourceMode != StationSourceMode.custom;
    _nameController = TextEditingController(
      text: widget.controller.activeGame.name,
    );
    _trackedGameId = widget.controller.activeGame.id;
    _circleRadiusMeters =
        _defaultRadiusForSize(widget.controller.activeGame.size);
    _customRadiusKmController = TextEditingController(
      text: (_circleRadiusMeters / 1000).toStringAsFixed(0),
    );
    _customHidingMinController = TextEditingController(
      text: '${widget.controller.activeGame.customHidingPeriodMinutes}',
    );
    _customZoneRadiusMetersController = TextEditingController(
      text: widget.controller.activeGame.customHidingZoneRadiusMeters
          .toStringAsFixed(0),
    );
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _nameController.dispose();
    _customRadiusKmController.dispose();
    _customHidingMinController.dispose();
    _customZoneRadiusMetersController.dispose();
    _previewMapController.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    final game = widget.controller.activeGame;
    if (game.id != _trackedGameId) {
      _trackedGameId = game.id;
      _nameController.text = game.name;
      _circleRadiusMeters = _defaultRadiusForSize(game.size);
      _customRadiusKmController.text =
          (_circleRadiusMeters / 1000).toStringAsFixed(0);
      _customHidingMinController.text = '${game.customHidingPeriodMinutes}';
      _customZoneRadiusMetersController.text =
          game.customHidingZoneRadiusMeters.toStringAsFixed(0);
      _loadTrainStations =
          game.stationSourceMode != StationSourceMode.custom;
    }
    _fitPreviewIfReady();
  }

  double _defaultRadiusForSize(GameSize size) => switch (size) {
        GameSize.small => 5000,
        GameSize.medium => 15000,
        GameSize.large => 50000,
        GameSize.custom => 15000,
      };

  GeoPoint get _fallbackCenter =>
      widget.controller.currentLocation ?? _defaultCenter;

  void _fitPreviewIfReady() {
    final points = widget.controller.activeGame.allRegionBoundaryPoints;
    if (!_previewMapReady || points.length < 3 || widget.mapBuilder != null) {
      return;
    }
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

  Future<void> _applyQuickCircleAtGps() async {
    final gps = await widget.controller.fetchCurrentLocation();
    final center = gps ?? _fallbackCenter;
    if (!mounted) return;
    await widget.controller.setPresetCircleGameArea(
      center,
      _circleRadiusMeters,
    );
    _fitPreviewIfReady();
    if (mounted && gps == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'GPS unavailable — created ${GeoMath.formatMeters(_circleRadiusMeters)} circle at default center.',
          ),
        ),
      );
    }
  }

  Future<void> _openRegionPicker({required bool drawPolygon}) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _SetupRegionPickerPage(
          controller: widget.controller,
          initialCenter: _fallbackCenter,
          initialDrawPolygon: drawPolygon,
          circleRadiusMeters: _circleRadiusMeters,
          mapBuilder: widget.mapBuilder,
        ),
      ),
    );
    _fitPreviewIfReady();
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
    await _saveGameNameIfNeeded();
    if (widget.onSetupFinished != null) {
      await widget.onSetupFinished!();
    } else {
      await widget.controller.finishHostSetupAndOpenLobby();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final game = widget.controller.activeGame;
        final analysis = widget.controller.analysis;
        final hasArea = game.hasGameArea;
        final stations = game.activeStations;
        final mode = game.stationSourceMode;
        final radiusLabel =
            GeoMath.formatMeters(game.effectiveHidingZoneRadiusMeters);

        final previewPolygons = <Polygon>[
          for (final poly in game.effectiveRegionPolygons)
            Polygon(
              points: poly
                  .map((p) => LatLng(p.latitude, p.longitude))
                  .toList(),
              color: Colors.teal.withValues(alpha: 0.14),
              borderColor: Colors.teal.shade700,
              borderStrokeWidth: 2.5,
            ),
        ];

        final previewCircles = const <CircleMarker>[];

        final previewMarkers = <Marker>[
          if (game.showStationsOnMap)
            for (final s in stations)
              Marker(
                point: LatLng(s.location.latitude, s.location.longitude),
                width: 22,
                height: 22,
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: s.source == StationSource.custom
                        ? Colors.deepPurple.shade600
                        : Colors.teal.shade700,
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

        return Scaffold(
          appBar: AppBar(
            leading: widget.onBack != null
                ? IconButton(
                    tooltip: 'Back',
                    onPressed: widget.onBack,
                    icon: const Icon(Icons.arrow_back),
                  )
                : null,
            title: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Game Setup',
                  style: TextStyle(fontSize: 18),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  'Configure region & stations before opening lobby',
                  style: TextStyle(fontSize: 12),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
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
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              // 1. Game Details & Scale
              _SetupSectionCard(
                stepNumber: '1',
                title: 'Game Scale',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _nameController,
                      decoration: const InputDecoration(
                        labelText: 'Game Name',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      onSubmitted: (_) => _saveGameNameIfNeeded(),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Game Size',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    const SizedBox(height: 6),
                    SegmentedButton<GameSize>(
                      showSelectedIcon: false,
                      style: SegmentedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        visualDensity: VisualDensity.compact,
                      ),
                      segments: [
                        for (final s in GameSize.values)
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
                      selected: {game.size},
                      onSelectionChanged: (sel) {
                        final next = sel.first;
                        setState(() {
                          _circleRadiusMeters = _defaultRadiusForSize(next);
                          _customRadiusKmController.text =
                              (_circleRadiusMeters / 1000).toStringAsFixed(0);
                        });
                        widget.controller.setGameSize(next);
                      },
                    ),
                    if (game.size == GameSize.custom) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            flex: 2,
                            child: TextField(
                              controller: _customHidingMinController,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Hiding Time',
                                suffixText: 'min',
                                border: OutlineInputBorder(),
                                isDense: true,
                                contentPadding: EdgeInsets.symmetric(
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
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            flex: 3,
                            child: TextField(
                              controller: _customZoneRadiusMetersController,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Hiding Zone Radius',
                                suffixText: 'm',
                                border: OutlineInputBorder(),
                                isDense: true,
                                contentPadding: EdgeInsets.symmetric(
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
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: () {
                          Navigator.of(context).push<void>(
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
                            'Configure Questions (${game.enabledQuestionCount}/${QuestionCatalog.items.length} enabled)',
                            maxLines: 1,
                            softWrap: false,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 6),
                    Text(
                      '${game.size.scopeDescription} • ${game.effectiveHidingPeriodMinutes} min hiding period • $radiusLabel station zone',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 2. Play Region
              _SetupSectionCard(
                stepNumber: '2',
                title: 'Select Play Region',
                trailing: hasArea
                    ? Chip(
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        label: Text(
                          '${analysis.totalAreaSqKm.toStringAsFixed(1)} km²',
                          maxLines: 1,
                          softWrap: false,
                        ),
                        backgroundColor: Colors.teal.withValues(alpha: 0.14),
                      )
                    : null,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: SizedBox(
                        height: 185,
                        child: widget.mapBuilder != null
                            ? widget.mapBuilder!(
                                context,
                                mapController: _previewMapController,
                                initialCenter: LatLng(
                                  _fallbackCenter.latitude,
                                  _fallbackCenter.longitude,
                                ),
                                polygons: previewPolygons,
                                polylines: const [],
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
                                  interactionOptions: const InteractionOptions(
                                    flags: InteractiveFlag.none,
                                  ),
                                  onMapReady: () {
                                    _previewMapReady = true;
                                    _fitPreviewIfReady();
                                  },
                                ),
                                children: [
                                  TileLayer(
                                    urlTemplate:
                                        'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                                    userAgentPackageName:
                                        'com.example.jetlag_app',
                                  ),
                                  PolygonLayer(polygons: previewPolygons),
                                  CircleLayer(circles: previewCircles),
                                  MarkerLayer(markers: previewMarkers),
                                ],
                              ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SegmentedButton<_RegionSetupMode>(
                      showSelectedIcon: false,
                      style: SegmentedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        visualDensity: VisualDensity.compact,
                      ),
                      segments: const [
                        ButtonSegment(
                          value: _RegionSetupMode.city,
                          icon: Icon(Icons.location_city, size: 16),
                          label: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'City / Region',
                              maxLines: 1,
                              softWrap: false,
                            ),
                          ),
                        ),
                        ButtonSegment(
                          value: _RegionSetupMode.circle,
                          icon: Icon(Icons.radio_button_unchecked, size: 16),
                          label: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'Radius',
                              maxLines: 1,
                              softWrap: false,
                            ),
                          ),
                        ),
                        ButtonSegment(
                          value: _RegionSetupMode.polygon,
                          icon: Icon(Icons.polyline, size: 16),
                          label: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'Polygon',
                              maxLines: 1,
                              softWrap: false,
                            ),
                          ),
                        ),
                      ],
                      selected: {_regionMode},
                      onSelectionChanged: (sel) =>
                          setState(() => _regionMode = sel.first),
                    ),
                    const SizedBox(height: 12),
                    if (_regionMode == _RegionSetupMode.city)
                      CityRegionSearchPanel(
                        controller: widget.controller,
                        onRegionChanged: _fitPreviewIfReady,
                      )
                    else if (_regionMode == _RegionSetupMode.circle) ...[
                      Text(
                        'Circle Radius',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          for (final r in _circleRadiusOptions)
                            ChoiceChip(
                              label: Text(GeoMath.formatMeters(r)),
                              selected: _circleRadiusMeters == r,
                              onSelected: (_) => setState(() {
                                _circleRadiusMeters = r;
                                _customRadiusKmController.text =
                                    (r / 1000).toStringAsFixed(0);
                              }),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          SizedBox(
                            width: 108,
                            child: TextField(
                              controller: _customRadiusKmController,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              decoration: const InputDecoration(
                                labelText: 'Custom (km)',
                                border: OutlineInputBorder(),
                                isDense: true,
                                contentPadding: EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 12,
                                ),
                              ),
                              onChanged: (raw) {
                                final parsed = double.tryParse(
                                  raw.trim().replaceAll(',', '.'),
                                );
                                if (parsed != null && parsed > 0) {
                                  setState(() {
                                    _circleRadiusMeters = parsed * 1000.0;
                                  });
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: FilledButton.icon(
                              style: FilledButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 12,
                                ),
                              ),
                              onPressed: widget.controller.isLocating
                                  ? null
                                  : _applyQuickCircleAtGps,
                              icon: const Icon(Icons.my_location, size: 18),
                              label: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  'Circle (${GeoMath.formatMeters(_circleRadiusMeters)})',
                                  maxLines: 1,
                                  softWrap: false,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: () =>
                            _openRegionPicker(drawPolygon: false),
                        icon: const Icon(Icons.pin_drop, size: 18),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'Pick Circle Center on Map',
                            maxLines: 1,
                            softWrap: false,
                          ),
                        ),
                      ),
                    ] else ...[
                      Text(
                        'Draw a custom polygon boundary or tweak the points of an existing city boundary on the map.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      FilledButton.icon(
                        onPressed: () => _openRegionPicker(drawPolygon: true),
                        icon: const Icon(Icons.polyline, size: 18),
                        label: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            hasArea
                                ? 'Edit Current Boundary on Map'
                                : 'Draw Custom Polygon on Map',
                            maxLines: 1,
                            softWrap: false,
                          ),
                        ),
                      ),
                    ],
                    if (hasArea) ...[
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: widget.controller.clearGameArea,
                          icon: const Icon(
                            Icons.delete_outline,
                            size: 18,
                            color: Colors.red,
                          ),
                          label: const Text(
                            'Clear Region',
                            style: TextStyle(color: Colors.red),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 3. Unified Region API Data Loader (Stations, Districts, Landmarks, Water, Sea Level)
              _SetupSectionCard(
                stepNumber: '3',
                title: 'Load Region Data',
                trailing: stations.isNotEmpty
                    ? Chip(
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        label: Text(
                          '${stations.length} stations',
                          maxLines: 1,
                          softWrap: false,
                        ),
                        backgroundColor: Colors.teal.withValues(alpha: 0.14),
                      )
                    : Chip(
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        label: const Text(
                          'Min 1 station',
                          maxLines: 1,
                          softWrap: false,
                        ),
                        backgroundColor: Colors.orange.withValues(alpha: 0.18),
                      ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Toggle which aspects to fetch inside your region, then load them all at once.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Transit & Boundaries',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelMedium,
                          ),
                        ),
                        TextButton(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: const Size(0, 30),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: widget.controller.isLoadingRegionData
                              ? null
                              : () => setState(() {
                                    if (mode != StationSourceMode.custom) {
                                      _loadTrainStations = true;
                                    }
                                    _loadDistricts = true;
                                    _selectedLandmarkCategories
                                      ..clear()
                                      ..addAll(
                                        LandmarkSearchService
                                            .preloadableCategories,
                                      );
                                  }),
                          child: const Text('All', maxLines: 1, softWrap: false),
                        ),
                        TextButton(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: const Size(0, 30),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: widget.controller.isLoadingRegionData
                              ? null
                              : () => setState(() {
                                    _loadTrainStations = false;
                                    _loadDistricts = false;
                                    _selectedLandmarkCategories.clear();
                                  }),
                          child:
                              const Text('None', maxLines: 1, softWrap: false),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        if (mode != StationSourceMode.custom)
                          FilterChip(
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                            avatar: widget.controller.regionDataCurrentAspect ==
                                    'Train Stations'
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : null,
                            label: Text(
                              game.apiStations.isEmpty
                                  ? 'Train Stations'
                                  : 'Train Stations (${game.apiStations.length})',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            selected: _loadTrainStations,
                            onSelected: widget.controller.isLoadingRegionData
                                ? null
                                : (val) =>
                                    setState(() => _loadTrainStations = val),
                          ),
                        FilterChip(
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          avatar: widget.controller.regionDataCurrentAspect ==
                                  'Districts'
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : null,
                          label: Text(
                            game.districts.isEmpty
                                ? 'Districts'
                                : 'Districts (${game.districts.length})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          selected: _loadDistricts,
                          onSelected: widget.controller.isLoadingRegionData
                              ? null
                              : (val) => setState(() => _loadDistricts = val),
                        ),
                      ],
                    ),
                    if (mode != StationSourceMode.custom &&
                        _loadTrainStations) ...[
                      const SizedBox(height: 4),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        controlAffinity: ListTileControlAffinity.leading,
                        title: const Text('Include subway & light rail stations'),
                        value: widget.controller.includeSubwayAndLightRail,
                        onChanged: widget.controller.isLoadingRegionData
                            ? null
                            : (val) => widget.controller
                                .setIncludeSubwayAndLightRail(val ?? false),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Text(
                      'Landmarks & Terrain',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final cat
                            in LandmarkSearchService.preloadableCategories)
                          Builder(
                            builder: (context) {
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
                              final isActiveNow =
                                  widget.controller.regionDataCurrentAspect ==
                                      cat.label;
                              final chipText = isSeaLevel
                                  ? (game.hasElevationGrid
                                      ? '${cat.label} (Loaded)'
                                      : cat.label)
                                  : (count == 0
                                      ? cat.label
                                      : '${cat.label} ($count)');
                              return FilterChip(
                                visualDensity: VisualDensity.compact,
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                                avatar: isActiveNow
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : null,
                                label: Text(
                                  chipText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                selected: selected,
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
                    ),
                    const SizedBox(height: 12),
                    Builder(
                      builder: (context) {
                        final includeStations =
                            mode != StationSourceMode.custom &&
                                _loadTrainStations;
                        final selectedCount = (includeStations ? 1 : 0) +
                            (_loadDistricts ? 1 : 0) +
                            _selectedLandmarkCategories.length;
                        final missingCount = (includeStations &&
                                    !widget.controller
                                        .isTrainStationsLoadedForRegion
                                ? 1
                                : 0) +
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
                            game.totalCachedLandmarkCount > 0;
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
                                            ? 'Region data load finished.'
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
                                tooltip: 'Clear loaded region data',
                                onPressed:
                                    widget.controller.clearAllLoadedRegionData,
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
                          'Select a play region in Step 2 first so all API data is filtered to your region.',
                          style: Theme.of(context).textTheme.bodySmall,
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
                                  color: Theme.of(context).colorScheme.error,
                                  fontSize: 12,
                                ),
                              ),
                          ],
                        ),
                      ),
                    const Divider(height: 22),
                    Text(
                      'Station Source',
                      style: Theme.of(context).textTheme.labelMedium,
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
                      onSelectionChanged: (sel) {
                        final next = sel.first;
                        widget.controller.setStationSourceMode(next);
                        setState(() {
                          _loadTrainStations =
                              next != StationSourceMode.custom;
                        });
                      },
                    ),
                    const SizedBox(height: 4),
                    Text(
                      mode.description,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (mode != StationSourceMode.api) ...[
                      const SizedBox(height: 10),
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
                              fallbackCenter: _fallbackCenter,
                            ),
                            icon: const Icon(Icons.add_location_alt, size: 18),
                            label: const Text('Add Single'),
                          ),
                        ],
                      ),
                      if (game.customStations.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final s in game.customStations)
                              InputChip(
                                label: Text(s.name),
                                onDeleted: () => widget.controller
                                    .removeCustomStation(s.id),
                              ),
                          ],
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: widget.controller.clearCustomStations,
                            child: const Text(
                              'Clear Custom List',
                              style: TextStyle(color: Colors.red),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
              ),

              // 4. Map Display Options
              const SizedBox(height: 12),
              _SetupSectionCard(
                stepNumber: '4',
                title: 'Map Display',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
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
                      title: Text('Show $radiusLabel hiding zones on stations'),
                      value: game.showStationHidingZones,
                      onChanged: game.showStationsOnMap
                          ? widget.controller.setShowStationHidingZones
                          : null,
                    ),
                  ],
                ),
              ),
            ],
          ),
          bottomNavigationBar: SafeArea(
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                border: Border(
                  top: BorderSide(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    stations.isEmpty
                        ? 'Add or load at least 1 train station in Step 3 before opening the lobby (required for Hiding Zone selection).'
                        : hasArea
                            ? 'Ready: ${analysis.totalAreaSqKm.toStringAsFixed(1)} km² region • ${stations.length} station(s) (setup locks when lobby opens)'
                            : '${stations.length} station(s) ready — setup locks once you open the lobby.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: stations.isEmpty
                              ? Colors.orange.shade800
                              : null,
                          fontWeight:
                              stations.isEmpty ? FontWeight.w600 : null,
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
          ),
        );
      },
    );
  }
}

class _SetupSectionCard extends StatelessWidget {
  const _SetupSectionCard({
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
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 13,
                  child: Text(
                    stepNumber,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
                ?trailing,
              ],
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}

class _SetupRegionPickerPage extends StatefulWidget {
  const _SetupRegionPickerPage({
    required this.controller,
    required this.initialCenter,
    required this.initialDrawPolygon,
    required this.circleRadiusMeters,
    this.mapBuilder,
  });

  final GameController controller;
  final GeoPoint initialCenter;
  final bool initialDrawPolygon;
  final double circleRadiusMeters;
  final MapCanvasBuilder? mapBuilder;

  @override
  State<_SetupRegionPickerPage> createState() => _SetupRegionPickerPageState();
}

class _SetupRegionPickerPageState extends State<_SetupRegionPickerPage> {
  final MapController _mapController = MapController();
  late bool _drawPolygon;
  late List<GeoPoint> _polygonPoints;
  late GeoPoint _circleCenter;
  late double _radiusMeters;

  @override
  void initState() {
    super.initState();
    _drawPolygon = widget.initialDrawPolygon;
    _polygonPoints =
        List<GeoPoint>.from(widget.controller.activeGame.gameAreaPoints);
    _circleCenter = widget.initialCenter;
    _radiusMeters = widget.circleRadiusMeters;
  }

  @override
  void dispose() {
    _mapController.dispose();
    super.dispose();
  }

  void _handleTap(LatLng latLng) {
    final point = GeoPoint(latLng.latitude, latLng.longitude);
    setState(() {
      if (_drawPolygon) {
        _polygonPoints = [..._polygonPoints, point];
      } else {
        _circleCenter = point;
      }
    });
  }

  Future<void> _saveAndReturn() async {
    if (_drawPolygon) {
      if (_polygonPoints.length < 3) return;
      await widget.controller.setGameAreaPoints(_polygonPoints);
    } else {
      await widget.controller.setPresetCircleGameArea(
        _circleCenter,
        _radiusMeters,
      );
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final activeRing = _drawPolygon
        ? _polygonPoints
        : GeoMath.circleRing(_circleCenter, _radiusMeters, segments: 32);

    final polygons = <Polygon>[
      if (activeRing.length >= 3)
        Polygon(
          points: activeRing
              .map((p) => LatLng(p.latitude, p.longitude))
              .toList(),
          color: Colors.teal.withValues(alpha: 0.16),
          borderColor: Colors.teal.shade700,
          borderStrokeWidth: 3.0,
        ),
    ];

    final polylines = <Polyline>[
      if (_drawPolygon && _polygonPoints.length == 2)
        Polyline(
          points: _polygonPoints
              .map((p) => LatLng(p.latitude, p.longitude))
              .toList(),
          color: Colors.teal.shade700,
          strokeWidth: 3.0,
        ),
    ];

    final markers = <Marker>[
      if (_drawPolygon)
        for (var i = 0; i < _polygonPoints.length; i++)
          Marker(
            point: LatLng(
              _polygonPoints[i].latitude,
              _polygonPoints[i].longitude,
            ),
            width: 28,
            height: 28,
            child: CircleAvatar(
              backgroundColor: Colors.amber.shade800,
              child: Text(
                '${i + 1}',
                style: const TextStyle(color: Colors.white, fontSize: 11),
              ),
            ),
          )
      else
        Marker(
          point: LatLng(_circleCenter.latitude, _circleCenter.longitude),
          width: 32,
          height: 32,
          child: const CircleAvatar(
            backgroundColor: Colors.teal,
            child: Icon(Icons.my_location, color: Colors.white, size: 16),
          ),
        ),
    ];

    final canSave = !_drawPolygon || _polygonPoints.length >= 3;

    return Scaffold(
      appBar: AppBar(
        title: Text(_drawPolygon ? 'Draw Region Polygon' : 'Pick Circle Center'),
      ),
      body: Stack(
        children: [
          Positioned.fill(
            child: widget.mapBuilder != null
                ? widget.mapBuilder!(
                    context,
                    mapController: _mapController,
                    initialCenter: LatLng(
                      widget.initialCenter.latitude,
                      widget.initialCenter.longitude,
                    ),
                    polygons: polygons,
                    polylines: polylines,
                    circles: const [],
                    markers: markers,
                    onCameraCenterChanged: (_) {},
                    onTap: _handleTap,
                  )
                : FlutterMap(
                    mapController: _mapController,
                    options: MapOptions(
                      initialCenter: LatLng(
                        widget.initialCenter.latitude,
                        widget.initialCenter.longitude,
                      ),
                      initialZoom: 11.5,
                      onTap: (_, latLng) => _handleTap(latLng),
                    ),
                    children: [
                      TileLayer(
                        urlTemplate:
                            'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                        userAgentPackageName: 'com.example.jetlag_app',
                      ),
                      PolygonLayer(polygons: polygons),
                      PolylineLayer(polylines: polylines),
                      MarkerLayer(markers: markers),
                    ],
                  ),
          ),
          Positioned(
            top: 12,
            left: 12,
            right: 12,
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SegmentedButton<bool>(
                      showSelectedIcon: false,
                      style: SegmentedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        visualDensity: VisualDensity.compact,
                      ),
                      segments: const [
                        ButtonSegment(
                          value: true,
                          label: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'Draw Polygon',
                              maxLines: 1,
                              softWrap: false,
                            ),
                          ),
                        ),
                        ButtonSegment(
                          value: false,
                          label: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'Circle Center',
                              maxLines: 1,
                              softWrap: false,
                            ),
                          ),
                        ),
                      ],
                      selected: {_drawPolygon},
                      onSelectionChanged: (sel) =>
                          setState(() => _drawPolygon = sel.first),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _drawPolygon
                          ? 'Tap the map to add boundary points (${_polygonPoints.length} placed).'
                          : 'Tap the map to position the ${GeoMath.formatMeters(_radiusMeters)} circle.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              if (_drawPolygon) ...[
                TextButton.icon(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 36),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: _polygonPoints.isEmpty
                      ? null
                      : () => setState(() {
                            _polygonPoints = _polygonPoints.sublist(
                              0,
                              _polygonPoints.length - 1,
                            );
                          }),
                  icon: const Icon(Icons.undo, size: 18),
                  label: const Text('Undo', maxLines: 1, softWrap: false),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 36),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: _polygonPoints.isEmpty
                      ? null
                      : () => setState(() => _polygonPoints = []),
                  child: const Text('Clear', maxLines: 1, softWrap: false),
                ),
              ],
              const SizedBox(width: 8),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                    ),
                    onPressed: canSave ? _saveAndReturn : null,
                    icon: const Icon(Icons.check, size: 18),
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'Use This Region',
                        maxLines: 1,
                        softWrap: false,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
