import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../models/map_layer_models.dart';
import '../models/question_models.dart';
import '../models/station_models.dart';
import '../state/game_controller.dart';
import 'gps_info_popup.dart';
import 'map_hud_widgets.dart';
import 'map_overlays_builder.dart';
import 'question_sheets.dart';
import 'sea_level_overlay.dart';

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
  });

  final GameController controller;
  final MapCanvasBuilder? mapBuilder;

  @override
  State<MapTrackerTab> createState() => _MapTrackerTabState();
}

class _MapTrackerTabState extends State<MapTrackerTab> {
  static final LatLng _defaultCenter = LatLng(
    GeoMath.defaultCenter.latitude,
    GeoMath.defaultCenter.longitude,
  );

  final MapController _mapController = MapController();
  LatLng _cameraCenter = _defaultCenter;
  bool _hasAutoCentered = false;
  bool _mapReady = false;
  bool _mockGpsExpanded = false;
  double _mapRotationDegrees = 0.0;

  MapOverlayBundle? _cachedOverlays;
  int? _cachedOverlayRevision;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _autoCenterIfReady();
    });
  }

  @override
  void dispose() {
    _mapController.dispose();
    super.dispose();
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
    if (_mapRotationDegrees != 0.0) {
      setState(() => _mapRotationDegrees = 0.0);
    }
  }

  Future<void> _centerOnGps() async {
    final gps = await widget.controller.fetchCurrentLocation();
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
              _centerOnGps();
            },
          ),
        ),
      );
      return;
    }
    final latLng = LatLng(gps.latitude, gps.longitude);
    _cameraCenter = latLng;
    if (_mapReady) {
      _mapController.move(latLng, 14.0);
    }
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
    required String title,
    required Color accent,
    DateTime? updatedAt,
    DateTime? Function()? updatedAtProvider,
  }) {
    if (widget.controller.activeTool != MapPlacementTool.none) {
      _onMapTap(_toLatLng(position));
      return;
    }
    showGpsInfoPopup(
      context,
      widget.controller,
      position: position,
      title: title,
      accent: accent,
      updatedAt: updatedAt,
      updatedAtProvider: updatedAtProvider,
    );
  }

  void _onMapTap(LatLng latLng) {
    final prevTool = widget.controller.activeTool;
    widget.controller.handleMapTap(_toGeoPoint(latLng));

    if (!mounted) return;
    if ((prevTool == MapPlacementTool.thermometerEnd ||
            (prevTool == MapPlacementTool.thermometerStart &&
                widget.controller.activeTool == MapPlacementTool.none)) &&
        !widget.controller.isCursedQuestionBlocked) {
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
    if (widget.controller.isCursedQuestionBlocked) {
      widget.controller.clearQuestionDrafts();
      return;
    }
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
    if (widget.controller.isCursedQuestionBlocked) {
      widget.controller.clearQuestionDrafts();
      return;
    }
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
    if (_cachedOverlays != null && _cachedOverlayRevision == rev) {
      return _cachedOverlays!;
    }
    final built = buildMapOverlays(
      context: context,
      controller: widget.controller,
      onGpsPinTap: _onGpsPinTap,
      onShowMessage: (msg) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      },
    );
    _cachedOverlays = built;
    _cachedOverlayRevision = rev;
    return built;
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
        final hideBottomPanel = tool == MapPlacementTool.drawGameArea ||
            isPreviewing ||
            isQuestionPlacement ||
            game.role != PlayerRole.seeker;
        final hideLayersButton = isPreviewing || isQuestionPlacement;
        final showSeaLevelOverlay = game.hasElevationGrid &&
            (widget.controller.terrainLayer == MapTerrainLayer.seaLevel ||
                (activePreview == QuestionMapPreviewType.measuring &&
                    widget.controller.previewLandmarkCategory ==
                        MeasuringCategory.seaLevel));
        final overlays = _getOrBuildOverlays(context);
        final safePad = MediaQuery.paddingOf(context);
        final isCursedBlocked =
            !hideBottomPanel && widget.controller.isCursedQuestionBlocked;
        final isJetLagTheme =
            widget.controller.themeMode == AppThemeMode.jetLag;
        final questionPanelInvert = isCursedBlocked || isJetLagTheme;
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
                            ? _centerOnGps
                            : null,
                  )
                : null);
        final bottomClearance = bottomBanner != null
            ? 78.0
            : (hideBottomPanel ? 0.0 : (isCursedBlocked ? 124.0 : 102.0));

        return Stack(
          children: [
            Positioned.fill(
              child: RepaintBoundary(
                child: widget.mapBuilder != null
                    ? widget.mapBuilder!(
                        context,
                        mapController: _mapController,
                        initialCenter: _cameraCenter,
                        polygons: overlays.polygons,
                        polylines: overlays.polylines,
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
                          onMapReady: () {
                            _mapReady = true;
                            if (game.hasGameArea) {
                              _fitGameArea();
                            }
                          },
                          onPositionChanged: (camera, hasGesture) {
                            _cameraCenter = camera.center;
                            if ((camera.rotation - _mapRotationDegrees).abs() >
                                0.1) {
                              setState(
                                () => _mapRotationDegrees = camera.rotation,
                              );
                            }
                          },
                          onTap: (_, latLng) => _onMapTap(latLng),
                        ),
                        children: [
                          TileLayer(
                            urlTemplate:
                                'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                            userAgentPackageName: 'com.example.jetlag_app',
                          ),
                          if (showSeaLevelOverlay)
                            SeaLevelOverlayLayer(
                              grid: game.elevationGrid!,
                              areaPolygons: game.effectiveRegionPolygons,
                            ),
                          PolygonLayer(polygons: overlays.polygons),
                          CircleLayer(circles: overlays.circles),
                          PolylineLayer(polylines: overlays.polylines),
                          MarkerLayer(markers: overlays.markers),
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
                    validStationCount: widget.controller.validActiveStationCount,
                    isFetchingStations: widget.controller.isFetchingStations,
                    mapRotationDegrees: _mapRotationDegrees,
                    onResetNorth: _resetNorth,
                    onCenterGps: _centerOnGps,
                    useMockGps: widget.controller.useMockGps,
                    isLocating: widget.controller.isLocating,
                    mockGpsLocation: widget.controller.mockGpsLocation,
                    mockGpsExpanded: _mockGpsExpanded,
                    onToggleMockGpsExpanded: () {
                      setState(() => _mockGpsExpanded = !_mockGpsExpanded);
                    },
                    onTapMapToMoveMock: () {
                      widget.controller.setActiveTool(MapPlacementTool.mockGps);
                    },
                    showSyncButton: widget.controller.lobby.enabled,
                    isSyncingLobby: widget.controller.isManualSyncingLobby,
                    onSyncLobby: () => widget.controller.syncLobbyNow(
                      forcePoll: true,
                      manual: true,
                    ),
                    roundElapsedSecondsProvider: () =>
                        widget.controller.effectiveRunElapsedSeconds,
                    clockTickListenable: widget.controller.clockTickListenable,
                    showRoundTime: game.phase == GamePhase.hiding ||
                        game.phase == GamePhase.selectingZone ||
                        game.phase == GamePhase.playing,
                  ),
                  if ((widget.controller.isQuestionWaitActive ||
                          widget.controller.hasQuestionHeldForGps) &&
                      tool == MapPlacementTool.none) ...[
                    const SizedBox(height: 6),
                    QuestionWaitBanner(controller: widget.controller),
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
                      Card(
                    color: isCursedBlocked
                        ? Colors.deepPurple.shade700
                        : (isJetLagTheme ? JetLagPalette.navy : null),
                    shape: isCursedBlocked
                        ? RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                            side: BorderSide(
                              color: Colors.deepPurple.shade200
                                  .withValues(alpha: 0.65),
                              width: 1.4,
                            ),
                          )
                        : (isJetLagTheme
                            ? RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(20),
                                side: const BorderSide(
                                  color: JetLagPalette.borderStrong,
                                ),
                              )
                            : RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(20),
                              )),
                    elevation: 7,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        8,
                        isCursedBlocked ? 7 : 8,
                        8,
                        7,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (isCursedBlocked)
                            Padding(
                              padding: const EdgeInsets.only(
                                left: 4,
                                bottom: 4,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.auto_fix_high,
                                    size: 13,
                                    color: Colors.white,
                                  ),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      'Cursed! Cannot ask questions!',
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
                          Row(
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
                                      accentColor: questionTypeAccentColor(
                                        type,
                                        isDark: isJetLagTheme ||
                                            Theme.of(context).brightness ==
                                                Brightness.dark,
                                      ),
                                      foregroundColor: questionPanelInvert
                                          ? Colors.white
                                          : null,
                                      isBlocked: isCursedBlocked,
                                      onPressed:
                                          isCursedBlocked ? null : onOpen,
                                    ),
                                  ),
                              if (game.enabledQuestionCount == 0)
                                Expanded(
                                  child: Padding(
                                    padding:
                                        const EdgeInsets.symmetric(vertical: 8),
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
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
