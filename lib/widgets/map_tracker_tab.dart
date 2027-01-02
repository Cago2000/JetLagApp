import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../models/map_layer_models.dart';
import '../models/question_models.dart';
import '../models/station_models.dart';
import '../services/app_tile_provider.dart';
import '../state/game_controller.dart';
import 'app_osm_tile_layer.dart';
import 'fast_map_layers.dart';
import 'gps_info_popup.dart';
import 'map_hud_widgets.dart';
import 'map_overlays_builder.dart';
import 'question_pin_info_popup.dart';
import 'question_sheets.dart';
import 'sea_level_overlay.dart';
import 'station_sheet.dart';

typedef MapCanvasBuilder = Widget Function(
  BuildContext context, {
  required MapController mapController,
  required LatLng initialCenter,
  required List<Polygon> polygons,
  required List<Polyline> polylines,
  required List<CircleMarker> circles,
  required List<Marker> markers,
  required void Function(LatLng position) onCameraCenterChanged,
  required void Function(LatLng position) onTap,
});

/// Main interactive OpenStreetMap tracker screen (no API key or subscription needed).
class MapTrackerTab extends StatefulWidget {
  const MapTrackerTab({
    super.key,
    required this.controller,
    this.mapBuilder,
    this.focusRequestListenable,
    this.onOpenCursesTab,
  });

  final GameController controller;
  final MapCanvasBuilder? mapBuilder;
  final ValueListenable<({GeoPoint point, int seq})?>? focusRequestListenable;
  final VoidCallback? onOpenCursesTab;

  @override
  State<MapTrackerTab> createState() => _MapTrackerTabState();
}

class _MapTrackerTabState extends State<MapTrackerTab> {
  static final LatLng _defaultCenter = LatLng(
    GeoMath.defaultCenter.latitude,
    GeoMath.defaultCenter.longitude,
  );

  final MapController _mapController = MapController();
  final ValueNotifier<double> _mapRotationNotifier = ValueNotifier<double>(0.0);
  LatLng _cameraCenter = _defaultCenter;
  GeoPoint? _pendingFocusPoint;
  bool _hasAutoCentered = false;
  bool _mapReady = false;
  bool _mockGpsExpanded = false;

  MapOverlayBundle? _cachedOverlays;
  int? _cachedOverlayRevision;
  int? _cachedOverlayGpsRevision;
  MapTerrainLayer? _cachedOverlayTerrainLayer;
  MapOverlayBundle? _cachedDynamicOverlays;
  int? _cachedDynamicOverlayRevision;
  MapTerrainLayer? _cachedDynamicOverlayTerrainLayer;

  List<FastStationPin> _cachedStationPins = const [];
  List<TrainStation>? _stationPinsStationsRef;
  RegionAnalysis? _stationPinsAnalysisRef;
  List<SelectedRegion>? _stationPinsSelectedRef;
  List<DistrictBoundary>? _stationPinsCitiesRef;
  bool? _stationPinsShowStations;
  bool? _stationPinsShowZones;
  GeoPoint? _stationPinsHiding;
  GeoPoint? _stationPinsEndgame;
  double? _stationPinsRadius;
  bool? _stationPinsHasArea;
  MapTerrainLayer? _stationPinsTerrainLayer;

  @override
  void initState() {
    super.initState();
    widget.focusRequestListenable?.addListener(_onFocusRequest);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _autoCenterIfReady();
    });
  }

  @override
  void didUpdateWidget(covariant MapTrackerTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusRequestListenable != widget.focusRequestListenable) {
      oldWidget.focusRequestListenable?.removeListener(_onFocusRequest);
      widget.focusRequestListenable?.addListener(_onFocusRequest);
    }
  }

  @override
  void dispose() {
    widget.focusRequestListenable?.removeListener(_onFocusRequest);
    _mapRotationNotifier.dispose();
    _mapController.dispose();
    super.dispose();
  }

  void _onFocusRequest() {
    final req = widget.focusRequestListenable?.value;
    if (req == null || !mounted) return;
    final target = LatLng(req.point.latitude, req.point.longitude);
    _cameraCenter = target;
    _hasAutoCentered = true;
    if (_mapReady) {
      final zoom = math.max(_mapController.camera.zoom, 15.0);
      _mapController.move(target, zoom);
      _pendingFocusPoint = null;
    } else {
      _pendingFocusPoint = req.point;
      setState(() {});
    }
  }

  Future<void> _autoCenterIfReady() async {
    if (_hasAutoCentered) return;
    _hasAutoCentered = true;
    final area = widget.controller.activeGame.allRegionBoundaryPoints;
    if (area.length >= 3) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _fitGameArea();
      });
      return;
    }
    final gps = await widget.controller.fetchCurrentLocation();
    if (gps != null && mounted) {
      final target = LatLng(gps.latitude, gps.longitude);
      _cameraCenter = target;
      if (_mapReady) {
        _mapController.move(target, 13.0);
      }
    }
  }

  void _resetNorth() {
    if (_mapReady) {
      _mapController.rotate(0.0);
    }
    if (_mapRotationNotifier.value != 0.0) {
      _mapRotationNotifier.value = 0.0;
    }
  }

  void _moveCameraTo(GeoPoint point, {double zoom = 14.0}) {
    final latLng = LatLng(point.latitude, point.longitude);
    _cameraCenter = latLng;
    _hasAutoCentered = true;
    if (_mapReady) {
      _mapController.move(latLng, zoom);
      _pendingFocusPoint = null;
    } else {
      _pendingFocusPoint = point;
      if (mounted) setState(() {});
    }
  }

  Future<void> _centerOnOwnGps({GeoPoint? fallbackGroupLocation}) async {
    if (widget.controller.useMockGps) {
      _moveCameraTo(fallbackGroupLocation ?? widget.controller.mockGpsLocation);
      return;
    }
    final gps =
        await widget.controller.fetchCurrentLocation() ?? fallbackGroupLocation;
    if (!mounted) return;
    if (gps == null) {
      final err = widget.controller.locationError;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(err ?? 'GPS unavailable.'),
          action: SnackBarAction(
            label: 'Use Mock GPS',
            onPressed: () {
              widget.controller.setMockGpsEnabled(
                true,
                initialLocation: _toGeoPoint(_cameraCenter),
              );
              _centerOnOwnGps(fallbackGroupLocation: fallbackGroupLocation);
            },
          ),
        ),
      );
      return;
    }
    _moveCameraTo(gps);
  }

  Future<void> _centerOnSeekerGps() async {
    final game = widget.controller.activeGame;
    if (game.role == PlayerRole.seeker) {
      await _centerOnOwnGps(
        fallbackGroupLocation: widget.controller.effectiveSeekerGroupLocation,
      );
      return;
    }
    final seekerLoc = widget.controller.effectiveSeekerGroupLocation;
    if (seekerLoc == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Seeker GPS not available yet.')),
      );
      return;
    }
    _moveCameraTo(seekerLoc);
  }

  Future<void> _centerOnHiderGps() async {
    final game = widget.controller.activeGame;
    if (game.role == PlayerRole.hider) {
      await _centerOnOwnGps(
        fallbackGroupLocation: widget.controller.effectiveHiderGroupLocation,
      );
      return;
    }
    final hiderLoc = widget.controller.effectiveHiderGroupLocation;
    if (hiderLoc == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Hider GPS not available yet.')),
      );
      return;
    }
    _moveCameraTo(hiderLoc);
  }

  void _fitGameArea() {
    final points = widget.controller.activeGame.allRegionBoundaryPoints;
    if (points.isEmpty || !_mapReady) return;
    final bounds = LatLngBounds.fromPoints(points.map(_toLatLng).toList());
    _mapController.fitCamera(
      CameraFit.bounds(
        bounds: bounds,
        padding: const EdgeInsets.fromLTRB(36, 110, 36, 110),
      ),
    );
  }

  void _promptFetchStationsIfNeeded() {
    if (!mounted) return;
    if (widget.controller.activeGame.stationSourceMode ==
        StationSourceMode.custom) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content:
            const Text('Game area set. Mark train stations in this region?'),
        action: SnackBarAction(
          label: 'Fetch Stations',
          onPressed: widget.controller.fetchStationsInRegion,
        ),
      ),
    );
  }

  LatLng _toLatLng(GeoPoint p) => LatLng(p.latitude, p.longitude);
  GeoPoint _toGeoPoint(LatLng p) => GeoPoint(p.latitude, p.longitude);

  void _onGpsPinTap(
    GeoPoint position, {
    GeoPoint? Function()? positionProvider,
    required String title,
    required Color accent,
    DateTime? updatedAt,
    DateTime? Function()? updatedAtProvider,
    bool isOwnPosition = false,
    PlayerRole? pinRole,
  }) {
    if (widget.controller.activeTool != MapPlacementTool.none) {
      _onMapTap(_toLatLng(position));
      return;
    }
    showGpsInfoPopup(
      context,
      widget.controller,
      position: position,
      positionProvider: positionProvider,
      title: title,
      accent: accent,
      updatedAt: updatedAt,
      updatedAtProvider: updatedAtProvider,
      isOwnPosition: isOwnPosition,
      pinRole: pinRole,
    );
  }

  void _onQuestionPinTap(
    TrackedQuestion question,
    int questionNumber,
    GeoPoint pinPosition, {
    String? pinPointLabel,
  }) {
    if (widget.controller.activeTool != MapPlacementTool.none) {
      _onMapTap(_toLatLng(pinPosition));
      return;
    }
    showQuestionPinInfoPopup(
      context,
      widget.controller,
      question: question,
      questionNumber: questionNumber,
      pinPointLabel: pinPointLabel,
    );
  }

  void _onMapTap(LatLng latLng) {
    final prevTool = widget.controller.activeTool;
    widget.controller.handleMapTap(_toGeoPoint(latLng));

    if (!mounted) return;
    if (prevTool == MapPlacementTool.thermometerEnd ||
        (prevTool == MapPlacementTool.thermometerStart &&
            widget.controller.activeTool == MapPlacementTool.none)) {
      showThermometerSheet(context, widget.controller);
    } else if (prevTool == MapPlacementTool.measuringSeeker &&
        widget.controller.activeTool == MapPlacementTool.none) {
      _reopenPendingSeekerSheet();
    } else if (prevTool == MapPlacementTool.seekerGroupGps ||
        prevTool == MapPlacementTool.hiderGroupGps) {
      final teamLabel = prevTool == MapPlacementTool.seekerGroupGps
          ? 'Seeker Group'
          : 'Hider Group';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Updated $teamLabel GPS (Mock Map).')),
      );
    }
  }

  void _reopenPendingSeekerSheet() {
    final target = widget.controller.pendingSeekerReturnSheet;
    widget.controller.setPendingSeekerReturnSheet(null);
    if (target == QuestionMapPreviewType.matching) {
      showMatchingSheet(context, widget.controller);
    } else if (target == QuestionMapPreviewType.tentacles) {
      showTentaclesSheet(context, widget.controller);
    } else {
      showMeasuringSheet(context, widget.controller);
    }
  }

  void _reopenFromPreview(QuestionMapPreviewType type) {
    widget.controller.pauseQuestionPreviewForReopen();
    switch (type) {
      case QuestionMapPreviewType.radar:
        showRadarSheet(
          context,
          widget.controller,
          fallbackCenter: _toGeoPoint(_cameraCenter),
        );
      case QuestionMapPreviewType.thermometer:
        showThermometerSheet(context, widget.controller);
      case QuestionMapPreviewType.measuring:
        showMeasuringSheet(context, widget.controller);
      case QuestionMapPreviewType.matching:
        showMatchingSheet(context, widget.controller);
      case QuestionMapPreviewType.tentacles:
        showTentaclesSheet(context, widget.controller);
    }
  }

  MapOverlayBundle _getOrBuildOverlays(BuildContext context) {
    final rev = widget.controller.mapOverlayRevision;
    final gpsRev = widget.controller.gpsPinRevision;
    final terrain = widget.controller.terrainLayer;
    if (_cachedOverlays != null &&
        _cachedOverlayRevision == rev &&
        _cachedOverlayGpsRevision == gpsRev &&
        _cachedOverlayTerrainLayer == terrain) {
      return _cachedOverlays!;
    }
    final built = buildMapOverlays(
      context: context,
      controller: widget.controller,
      onGpsPinTap: _onGpsPinTap,
      onQuestionPinTap: _onQuestionPinTap,
      onShowMessage: (msg) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      },
    );
    _cachedOverlays = built;
    _cachedOverlayRevision = rev;
    _cachedOverlayGpsRevision = gpsRev;
    _cachedOverlayTerrainLayer = terrain;
    return built;
  }

  MapOverlayBundle _getOrBuildDynamicOverlays(BuildContext context) {
    final rev = widget.controller.mapOverlayRevision;
    final terrain = widget.controller.terrainLayer;
    if (_cachedDynamicOverlays != null &&
        _cachedDynamicOverlayRevision == rev &&
        _cachedDynamicOverlayTerrainLayer == terrain) {
      return _cachedDynamicOverlays!;
    }
    final built = buildMapOverlays(
      context: context,
      controller: widget.controller,
      includeRegionPolygonsAndBorders: false,
      includeStationOverlays: false,
      includeLandmarkMarkers: false,
      includeGpsMarkers: false,
      onGpsPinTap: _onGpsPinTap,
      onQuestionPinTap: _onQuestionPinTap,
      onShowMessage: (msg) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      },
    );
    _cachedDynamicOverlays = built;
    _cachedDynamicOverlayRevision = rev;
    _cachedDynamicOverlayTerrainLayer = terrain;
    return built;
  }

  List<FastStationPin> _getOrBuildStationPins() {
    final game = widget.controller.activeGame;
    final analysis = widget.controller.analysis;
    final stations = game.activeStations;
    final hidingStation = (game.role == PlayerRole.hider ||
            widget.controller.debugRevealHiderToSeeker)
        ? game.hidingStation
        : null;
    final endgameStation = widget.controller.effectiveEndgameStationForMap;
    final radius = game.effectiveHidingZoneRadiusMeters;
    final hasArea = game.hasGameArea;
    final terrain = widget.controller.terrainLayer;

    final unchanged = identical(_stationPinsStationsRef, stations) &&
        identical(_stationPinsAnalysisRef, analysis) &&
        identical(_stationPinsSelectedRef, game.selectedRegions) &&
        identical(_stationPinsCitiesRef, game.cities) &&
        _stationPinsShowStations == game.showStationsOnMap &&
        _stationPinsShowZones == game.showStationHidingZones &&
        _stationPinsHiding == hidingStation &&
        _stationPinsEndgame == endgameStation &&
        _stationPinsRadius == radius &&
        _stationPinsHasArea == hasArea &&
        _stationPinsTerrainLayer == terrain;
    if (unchanged) {
      return _cachedStationPins;
    }
    _cachedStationPins = buildMainMapStationPins(widget.controller);
    _stationPinsStationsRef = stations;
    _stationPinsAnalysisRef = analysis;
    _stationPinsSelectedRef = game.selectedRegions;
    _stationPinsCitiesRef = game.cities;
    _stationPinsShowStations = game.showStationsOnMap;
    _stationPinsShowZones = game.showStationHidingZones;
    _stationPinsHiding = hidingStation;
    _stationPinsEndgame = endgameStation;
    _stationPinsRadius = radius;
    _stationPinsHasArea = hasArea;
    _stationPinsTerrainLayer = terrain;
    return _cachedStationPins;
  }

  Widget _buildPlacementBanner(BuildContext context, MapPlacementTool tool) =>
      PlacementBanner(
        tool: tool,
        controller: widget.controller,
        onReopenRadar: () => showRadarSheet(
          context,
          widget.controller,
          fallbackCenter: _toGeoPoint(_cameraCenter),
        ),
        onReopenMeasuring: () =>
            showMeasuringSheet(context, widget.controller),
        onReopenSeekerTarget: _reopenPendingSeekerSheet,
        onReopenThermo: () =>
            showThermometerSheet(context, widget.controller),
        onGameAreaSaved: _promptFetchStationsIfNeeded,
      );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final game = widget.controller.activeGame;
        final analysis = widget.controller.analysis;
        final tool = widget.controller.activeTool;
        final activePreview = widget.controller.activeQuestionPreview;
        final isPreviewing = activePreview != null;
        final isQuestionPlacement = tool == MapPlacementTool.radarCenter ||
            tool == MapPlacementTool.radarEdge ||
            tool == MapPlacementTool.thermometerStart ||
            tool == MapPlacementTool.thermometerEnd ||
            tool == MapPlacementTool.measuringSeeker ||
            tool == MapPlacementTool.measuringLandmark;
        final isHidingPeriod = widget.controller.isHidingPeriod;
        final isSelectingZone = widget.controller.isSelectingHidingZone;
        final hideBottomPanel = tool == MapPlacementTool.drawGameArea ||
            isPreviewing ||
            isQuestionPlacement ||
            (game.role != PlayerRole.seeker && !isHidingPeriod);
        final hideLayersButton = isPreviewing || isQuestionPlacement;
        final isSimpleTerrain =
            widget.controller.terrainLayer == MapTerrainLayer.simple;
        final gpsTrailPolyline = (widget.controller.showGpsTrail &&
                game.gpsTrail.length >= 2)
            ? Polyline(
                points: [
                  for (final p in game.gpsTrail)
                    LatLng(p.latitude, p.longitude),
                ],
                color: const Color(0xFF06B6D4),
                strokeWidth: 4.0,
                borderColor: const Color(0xCC0F172A),
                borderStrokeWidth: 1.5,
              )
            : null;
        final isSatelliteTerrain =
            widget.controller.terrainLayer == MapTerrainLayer.satellite;
        final showSeaLevelOverlay = game.hasElevationGrid &&
            (widget.controller.terrainLayer == MapTerrainLayer.seaLevel ||
                (activePreview == QuestionMapPreviewType.measuring &&
                    widget.controller.previewLandmarkCategory ==
                        MeasuringCategory.seaLevel));
        final useCustomBuilder = widget.mapBuilder != null;
        final overlays =
            useCustomBuilder ? _getOrBuildOverlays(context) : null;
        final dynamicOverlays =
            useCustomBuilder ? null : _getOrBuildDynamicOverlays(context);
        final stationPins =
            useCustomBuilder ? const <FastStationPin>[] : _getOrBuildStationPins();
        final safePad = MediaQuery.paddingOf(context);
        final isCursedBlocked =
            !hideBottomPanel && widget.controller.isCursedQuestionBlocked;
        final showHidingNotch =
            !hideBottomPanel && !isCursedBlocked && isHidingPeriod;
        final showSelectingZoneNotch = !hideBottomPanel &&
            !isCursedBlocked &&
            !showHidingNotch &&
            isSelectingZone;
        final hasQuestionBarNotch =
            isCursedBlocked || showHidingNotch || showSelectingZoneNotch;
        final isJetLagTheme =
            widget.controller.themeMode == AppThemeMode.jetLag;
        final questionPanelInvert = isJetLagTheme;
        final showBottomQuestionPreview =
            tool == MapPlacementTool.none && isPreviewing;
        final bottomBanner = isQuestionPlacement
            ? _buildPlacementBanner(context, tool)
            : (showBottomQuestionPreview
                ? QuestionPreviewBanner(
                    previewType: activePreview,
                    controller: widget.controller,
                    onGoBack: () => _reopenFromPreview(activePreview),
                    onRefreshGps:
                        activePreview == QuestionMapPreviewType.thermometer &&
                                widget.controller.isDraftThermoStartLocked
                            ? () => _centerOnOwnGps(
                                  fallbackGroupLocation: game.role ==
                                          PlayerRole.hider
                                      ? widget
                                          .controller.effectiveHiderGroupLocation
                                      : widget.controller
                                          .effectiveSeekerGroupLocation,
                                )
                            : null,
                  )
                : null);
        final bottomClearance = bottomBanner != null
            ? 78.0
            : (hideBottomPanel ? 0.0 : (hasQuestionBarNotch ? 130.0 : 102.0));

        return Stack(
          children: [
            Positioned.fill(
              child: RepaintBoundary(
                child: useCustomBuilder
                    ? widget.mapBuilder!(
                        context,
                        mapController: _mapController,
                        initialCenter: _cameraCenter,
                        polygons: overlays!.polygons,
                        polylines: [
                          ...overlays.polylines,
                          ?gpsTrailPolyline,
                        ],
                        circles: overlays.circles,
                        markers: overlays.markers,
                        onCameraCenterChanged: (pos) => _cameraCenter = pos,
                        onTap: _onMapTap,
                      )
                    : FlutterMap(
                        mapController: _mapController,
                        options: MapOptions(
                          initialCenter: _cameraCenter,
                          initialZoom: 12.0,
                          minZoom: kAppMapMinZoom,
                          maxZoom: kAppMapMaxZoom,
                          cameraConstraint: kAppMapCameraConstraint,
                          backgroundColor: isSimpleTerrain
                              ? const Color(0xFFF2F4F7)
                              : (isSatelliteTerrain
                                  ? const Color(0xFF1A222C)
                                  : const Color(0xFFE0E0E0)),
                          onMapReady: () {
                            _mapReady = true;
                            final pending = _pendingFocusPoint;
                            if (pending != null) {
                              _pendingFocusPoint = null;
                              final target = LatLng(
                                pending.latitude,
                                pending.longitude,
                              );
                              _cameraCenter = target;
                              _mapController.move(target, 15.0);
                            } else if (game.hasGameArea) {
                              _fitGameArea();
                            }
                          },
                          onPositionChanged: (camera, hasGesture) {
                            _cameraCenter = camera.center;
                            if ((camera.rotation - _mapRotationNotifier.value)
                                    .abs() >
                                0.1) {
                              _mapRotationNotifier.value = camera.rotation;
                            }
                          },
                          onTap: (_, latLng) {
                            if (widget.controller.activeTool ==
                                    MapPlacementTool.none &&
                                _mapReady) {
                              if (stationPins.isNotEmpty) {
                                final hit = hitTestFastStation(
                                  camera: _mapController.camera,
                                  tapLatLng: latLng,
                                  pins: stationPins,
                                );
                                if (hit != null) {
                                  showStationDetailSheet(
                                    context,
                                    widget.controller,
                                    hit,
                                  );
                                  return;
                                }
                              }
                              if (dynamicOverlays!.landmarkPins.isNotEmpty) {
                                final hitLandmark = hitTestFastLandmark(
                                  camera: _mapController.camera,
                                  tapLatLng: latLng,
                                  pins: dynamicOverlays.landmarkPins,
                                );
                                if (hitLandmark != null) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        hitLandmark.buildTapMessage(),
                                      ),
                                    ),
                                  );
                                  return;
                                }
                              }
                            }
                            _onMapTap(latLng);
                          },
                        ),
                        children: [
                          if (!isSimpleTerrain)
                            AppOsmTileLayer(
                              key: ValueKey(
                                isSatelliteTerrain
                                    ? 'satellite_tiles'
                                    : 'osm_tiles',
                              ),
                              urlTemplate: isSatelliteTerrain
                                  ? AppMapCachingProvider.satelliteUrlTemplate
                                  : AppMapCachingProvider.osmUrlTemplate,
                              maxNativeZoom: isSatelliteTerrain ? 18 : 19,
                            ),
                          if (isSimpleTerrain &&
                              (game.districts.isNotEmpty ||
                                  game.cities.isNotEmpty ||
                                  game.effectiveCityRegions.isNotEmpty))
                            FastDistrictBordersLayer(
                              districts: game.districts,
                              cities: game.cities.isNotEmpty
                                  ? game.cities
                                  : [
                                      for (final r in game.effectiveCityRegions)
                                        if (r.points.length >= 3)
                                          DistrictBoundary(
                                            id: r.id,
                                            name: r.name,
                                            points: r.points,
                                          ),
                                    ],
                            ),
                          if (showSeaLevelOverlay)
                            SeaLevelOverlayLayer(
                              grid: game.elevationGrid!,
                              areaPolygons: game.effectiveRegionPolygons,
                            ),
                          FastRegionOverlayLayer(
                            cityRegions: game.effectiveCityRegions,
                            fallbackPolygons: game.effectiveRegionPolygons,
                            analysis: analysis,
                            isJetLagTheme: isJetLagTheme,
                            multiCityFillAlpha:
                                showSeaLevelOverlay ? 0.0 : 0.08,
                            singleCityFillAlpha:
                                showSeaLevelOverlay ? 0.0 : 0.06,
                            fillEliminatedPolygons: !showSeaLevelOverlay,
                          ),
                          if (game.visibleRailTracks.isNotEmpty)
                            FastRailTracksLayer(
                              tracks: game.visibleRailTracks,
                            ),
                          if (dynamicOverlays!.polygons.isNotEmpty)
                            PolygonLayer(
                              polygons: dynamicOverlays.polygons,
                              painterFillMethod:
                                  PolygonPainterFillMethod.evenOdd,
                              polygonLabels: false,
                              drawInSingleWorld: true,
                              simplificationTolerance: 1.0,
                            ),
                          if (dynamicOverlays.circles.isNotEmpty)
                            CircleLayer(
                              circles: dynamicOverlays.circles,
                              optimizeRadiusInMeters: true,
                            ),
                          if (dynamicOverlays.polylines.isNotEmpty)
                            PolylineLayer(
                              polylines: dynamicOverlays.polylines,
                              drawInSingleWorld: true,
                              simplificationTolerance: 1.0,
                            ),
                          if (stationPins.isNotEmpty)
                            FastStationsLayer(pins: stationPins),
                          if (dynamicOverlays.landmarkPins.isNotEmpty)
                            FastLandmarksLayer(
                              pins: dynamicOverlays.landmarkPins,
                            ),
                          if (dynamicOverlays.markers.isNotEmpty)
                            MarkerLayer(markers: dynamicOverlays.markers),
                          ValueListenableBuilder<int>(
                            valueListenable:
                                widget.controller.gpsPinListenable,
                            builder: (context, _, _) {
                              final trail = widget.controller.gpsTrail;
                              if (!widget.controller.showGpsTrail ||
                                  trail.length < 2) {
                                return const SizedBox.shrink();
                              }
                              return PolylineLayer(
                                polylines: [
                                  Polyline(
                                    points: [
                                      for (final p in trail)
                                        LatLng(p.latitude, p.longitude),
                                    ],
                                    color: const Color(0xFF06B6D4),
                                    strokeWidth: 4.0,
                                    borderColor: const Color(0xCC0F172A),
                                    borderStrokeWidth: 1.5,
                                  ),
                                ],
                                drawInSingleWorld: true,
                              );
                            },
                          ),
                          ValueListenableBuilder<int>(
                            valueListenable:
                                widget.controller.gpsPinListenable,
                            builder: (context, _, _) {
                              final gpsMarkers = buildGpsPinMarkers(
                                controller: widget.controller,
                                onGpsPinTap: _onGpsPinTap,
                              );
                              if (gpsMarkers.isEmpty) {
                                return const SizedBox.shrink();
                              }
                              return MarkerLayer(markers: gpsMarkers);
                            },
                          ),
                        ],
                      ),
              ),
            ),

            // Terrain layer switcher (hidden during map preview & when only Standard exists)
            if (widget.controller.availableTerrainLayers.length > 1 &&
                !hideLayersButton)
              Positioned(
                bottom: 8 + bottomClearance + safePad.bottom,
                right: 16 + safePad.right,
                child: TerrainLayerButton(
                  selected: widget.controller.terrainLayer,
                  layers: widget.controller.availableTerrainLayers,
                  onSelected: widget.controller.setTerrainLayer,
                ),
              ),

            if (showSeaLevelOverlay)
              Positioned(
                bottom: 8 + bottomClearance + safePad.bottom,
                left: 16 + safePad.left,
                child: IgnorePointer(
                  child: SeaLevelLegend(grid: game.elevationGrid!),
                ),
              ),

            // Top HUD: Remaining Area + Active Placement Banner
            Positioned(
              top: 12,
              left: 12 + safePad.left,
              right: 12 + safePad.right,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AreaStatusCard(
                    gameAreaDefined: game.hasGameArea,
                    analysis: analysis,
                    totalStationCount: game.activeStations.length,
                    validStationCount:
                        widget.controller.validActiveStationCount,
                    isFetchingStations: widget.controller.isFetchingStations,
                    mapRotationListenable: _mapRotationNotifier,
                    onResetNorth: _resetNorth,
                    onFitGameArea: () {
                      appHapticLight();
                      _fitGameArea();
                    },
                    onCenterSeekerGps: _centerOnSeekerGps,
                    onCenterHiderGps: _centerOnHiderGps,
                    showHiderGpsButton: game.role == PlayerRole.hider,
                    useMockGps: widget.controller.useMockGps,
                    isLocating: widget.controller.isLocating,
                    isLocatingSeeker: game.role == PlayerRole.seeker &&
                        widget.controller.isLocating,
                    isLocatingHider: game.role == PlayerRole.hider &&
                        widget.controller.isLocating,
                    mockGpsLocation: widget.controller.mockGpsLocation,
                    mockGpsExpanded: _mockGpsExpanded,
                    onToggleMockGpsExpanded: () {
                      setState(() => _mockGpsExpanded = !_mockGpsExpanded);
                    },
                    onTapMapToMoveMock: () {
                      widget.controller
                          .setActiveTool(MapPlacementTool.mockGps);
                    },
                    showSyncButton: widget.controller.lobby.enabled,
                    isSyncingLobby: widget.controller.isManualSyncingLobby,
                    onSyncLobby: () => widget.controller.syncLobbyNow(
                      forcePoll: true,
                      manual: true,
                    ),
                    roundElapsedSecondsProvider: () =>
                        widget.controller.effectiveRunElapsedSeconds,
                    clockTickListenable:
                        widget.controller.clockTickListenable,
                    showRoundTime: game.phase == GamePhase.selectingZone ||
                        game.phase == GamePhase.playing,
                  ),
                  if (isHidingPeriod && tool == MapPlacementTool.none) ...[
                    const SizedBox(height: 6),
                    HidingPeriodBanner(controller: widget.controller),
                  ],
                  if (isSelectingZone && tool == MapPlacementTool.none) ...[
                    const SizedBox(height: 6),
                    SelectingHidingZoneBanner(controller: widget.controller),
                  ],
                  if ((widget.controller.isQuestionWaitActive ||
                          widget.controller.hasQuestionHeldForGps) &&
                      tool == MapPlacementTool.none) ...[
                    const SizedBox(height: 6),
                    QuestionWaitBanner(controller: widget.controller),
                  ],
                  if (widget.controller.isInEndgame &&
                      tool == MapPlacementTool.none) ...[
                    const SizedBox(height: 6),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Material(
                        color: Colors.deepOrange.shade700.withValues(
                          alpha: 0.94,
                        ),
                        borderRadius: BorderRadius.circular(999),
                        elevation: 2,
                        child: InkWell(
                          key: const Key('map_endgame_shortcut_chip'),
                          borderRadius: BorderRadius.circular(999),
                          onTap: () {
                            final st = game.endgameStation;
                            if (st != null && _mapReady) {
                              appHapticLight();
                              _mapController.move(
                                LatLng(st.latitude, st.longitude),
                                math.max(_mapController.camera.zoom, 14.5),
                              );
                            }
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.flag_circle,
                                  size: 14,
                                  color: Colors.white,
                                ),
                                const SizedBox(width: 5),
                                Flexible(
                                  child: Text(
                                    'Endgame: ${widget.controller.endgameStationDisplayName}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (tool != MapPlacementTool.none && !isQuestionPlacement) ...[
                    const SizedBox(height: 8),
                    _buildPlacementBanner(context, tool),
                  ],
                ],
              ),
            ),

            // Bottom Spot: Question Preview, Question Placement, or Seeker Question Bar
            if (bottomBanner != null || !hideBottomPanel)
              Positioned(
                bottom: 12,
                left: 12 + safePad.left,
                right: 12 + safePad.right,
                child: SafeArea(
                  top: false,
                  child: bottomBanner ??
                      Stack(
                        clipBehavior: Clip.none,
                        alignment: Alignment.topLeft,
                        children: [
                          if (hasQuestionBarNotch)
                            Positioned(
                              top: 0,
                              left: 16,
                              right: 16,
                              child: Align(
                                alignment: Alignment.topLeft,
                                child: GestureDetector(
                                  onTap: isCursedBlocked &&
                                          widget.onOpenCursesTab != null
                                      ? () {
                                          appHapticSelection();
                                          widget.onOpenCursesTab!();
                                        }
                                      : null,
                                  child: Container(
                                    key: isCursedBlocked
                                        ? const Key('cursed_question_notch')
                                        : (showSelectingZoneNotch
                                            ? const Key(
                                                'selecting_zone_question_notch',
                                              )
                                            : const Key(
                                                'hiding_question_notch',
                                              )),
                                    padding: const EdgeInsets.fromLTRB(
                                      12,
                                      5,
                                      12,
                                      14,
                                    ),
                                    decoration: BoxDecoration(
                                      color: isCursedBlocked
                                          ? Colors.deepPurple.shade700
                                          : Colors.deepOrange.shade700,
                                      borderRadius: const BorderRadius.vertical(
                                        top: Radius.circular(14),
                                      ),
                                      border: Border.all(
                                        color: (isCursedBlocked
                                                ? Colors.deepPurple.shade200
                                                : Colors.orange.shade200)
                                            .withValues(alpha: 0.65),
                                        width: 1.2,
                                      ),
                                      boxShadow: const [
                                        BoxShadow(
                                          color: Colors.black26,
                                          blurRadius: 6,
                                          offset: Offset(0, -1),
                                        ),
                                      ],
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          isCursedBlocked
                                              ? Icons.auto_fix_high
                                              : (showSelectingZoneNotch
                                                  ? Icons.train_rounded
                                                  : Icons
                                                      .directions_run_rounded),
                                          size: 13,
                                          color: Colors.white,
                                        ),
                                        const SizedBox(width: 5),
                                        Flexible(
                                          child: Text(
                                            isCursedBlocked
                                                ? 'Cursed! Cannot send questions'
                                                : (showSelectingZoneNotch
                                                    ? 'Selecting Hiding Zone — cannot send questions'
                                                    : 'Hiding Period — cannot send questions'),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelSmall
                                                ?.copyWith(
                                                  color: Colors.white,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          Padding(
                            padding: EdgeInsets.only(
                              top: hasQuestionBarNotch ? 24 : 0,
                            ),
                            child: Card(
                              color: isJetLagTheme ? JetLagPalette.navy : null,
                              shape: isJetLagTheme
                                  ? RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(20),
                                      side: const BorderSide(
                                        color: JetLagPalette.borderStrong,
                                      ),
                                    )
                                  : RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(20),
                                    ),
                              elevation: 7,
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(8, 8, 8, 7),
                                child: Row(
                                  children: [
                                    for (final (type, icon, label, onOpen) in [
                                      (
                                        QuestionType.radar,
                                        Icons.radar,
                                        'Radar',
                                        () => showRadarSheet(
                                              context,
                                              widget.controller,
                                              fallbackCenter:
                                                  _toGeoPoint(_cameraCenter),
                                            ),
                                      ),
                                      (
                                        QuestionType.thermometer,
                                        Icons.thermostat,
                                        'Thermo',
                                        () => showThermometerSheet(
                                              context,
                                              widget.controller,
                                            ),
                                      ),
                                      (
                                        QuestionType.measuring,
                                        Icons.straighten,
                                        'Measure',
                                        () => showMeasuringSheet(
                                              context,
                                              widget.controller,
                                            ),
                                      ),
                                      (
                                        QuestionType.matching,
                                        Icons.compare_arrows,
                                        'Matching',
                                        () => showMatchingSheet(
                                              context,
                                              widget.controller,
                                            ),
                                      ),
                                      (
                                        QuestionType.tentacles,
                                        Icons.hub,
                                        'Tentacles',
                                        () => showTentaclesSheet(
                                              context,
                                              widget.controller,
                                            ),
                                      ),
                                      (
                                        QuestionType.photo,
                                        Icons.photo_camera,
                                        'Photo',
                                        () => showPhotoSheet(
                                              context,
                                              widget.controller,
                                            ),
                                      ),
                                    ])
                                      if (game.hasAnyEnabledQuestion(type))
                                        Expanded(
                                          child: MapActionButton(
                                            icon: icon,
                                            label: label,
                                            accentColor:
                                                questionTypeAccentColor(
                                              type,
                                              isDark: questionPanelInvert ||
                                                  Theme.of(context)
                                                          .brightness ==
                                                      Brightness.dark,
                                            ),
                                            foregroundColor: questionPanelInvert
                                                ? Colors.white
                                                : null,
                                            isBlocked: false,
                                            onPressed: onOpen,
                                          ),
                                        ),
                                    if (game.enabledQuestionCount == 0)
                                      Expanded(
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 8,
                                          ),
                                          child: Text(
                                            'No questions enabled for this game.',
                                            textAlign: TextAlign.center,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: questionPanelInvert
                                                  ? Colors.white
                                                  : null,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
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
