import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../geometry/map_geometry_engine.dart';
import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../models/question_models.dart';
import '../models/station_models.dart';
import '../state/game_controller.dart';
import 'debug_menu_sheet.dart';
import 'hider_question_dialog.dart';
import 'lobby_sheet.dart';
import 'question_sheets.dart';
import 'region_picker_widgets.dart';
import 'settings_tab.dart';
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
  });

  final GameController controller;
  final MapCanvasBuilder? mapBuilder;

  @override
  State<MapTrackerTab> createState() => _MapTrackerTabState();
}

class _MapTrackerTabState extends State<MapTrackerTab> {
  // Default camera: Zurich, Switzerland (lifack.ch community hub) until GPS/GameArea moves it.
  static const LatLng _defaultCenter = LatLng(47.3769, 8.5417);

  final MapController _mapController = MapController();
  LatLng _cameraCenter = _defaultCenter;
  bool _hasAutoCentered = false;
  bool _mapReady = false;

  @override
  void initState() {
    super.initState();
    _autoCenterIfReady();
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

  void _focusOnPoint(GeoPoint point) {
    final target = _toLatLng(point);
    _cameraCenter = target;
    if (_mapReady) {
      _mapController.move(target, 14.5);
    }
  }

  void _promptFetchStationsIfNeeded() {
    if (!mounted) return;
    if (widget.controller.activeGame.stationSourceMode ==
        StationSourceMode.custom) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('Game area set. Mark train stations in this region?'),
        action: SnackBarAction(
          label: 'Fetch Stations',
          onPressed: () {
            widget.controller.fetchStationsInRegion();
          },
        ),
      ),
    );
  }

  LatLng _toLatLng(GeoPoint p) => LatLng(p.latitude, p.longitude);

  GeoPoint _toGeoPoint(LatLng p) => GeoPoint(p.latitude, p.longitude);

  ({
    List<Polygon> polygons,
    List<Polyline> polylines,
    List<CircleMarker> circles,
    List<Marker> markers,
  }) _buildMapOverlays() {
    final polygons = <Polygon>[];
    final polylines = <Polyline>[];
    final circles = <CircleMarker>[];
    final markers = <Marker>[];

    final game = widget.controller.activeGame;
    final analysis = widget.controller.analysis;
    final tool = widget.controller.activeTool;

    // 1. Outside Game Area mask
    for (final poly in analysis.outsideMaskPolygons) {
      polygons.add(
        Polygon(
          points: poly.outer.map(_toLatLng).toList(),
          holePointsList:
              poly.holes.map((ring) => ring.map(_toLatLng).toList()).toList(),
          color: Colors.black.withValues(alpha: 0.40),
          borderStrokeWidth: 0,
        ),
      );
    }

    // 2. Eliminated region inside Game Area (shaded red)
    for (final poly in analysis.eliminatedPolygons) {
      polygons.add(
        Polygon(
          points: poly.outer.map(_toLatLng).toList(),
          holePointsList:
              poly.holes.map((ring) => ring.map(_toLatLng).toList()).toList(),
          color: Colors.red.withValues(alpha: 0.32),
          borderColor: Colors.red.shade700.withValues(alpha: 0.75),
          borderStrokeWidth: 1.2,
        ),
      );
    }

    // 3. Remaining Valid Region outlines (crisp teal border)
    for (final poly in analysis.validPolygons) {
      polygons.add(
        Polygon(
          points: poly.outer.map(_toLatLng).toList(),
          holePointsList:
              poly.holes.map((ring) => ring.map(_toLatLng).toList()).toList(),
          color: Colors.teal.withValues(alpha: 0.06),
          borderColor: Colors.teal.shade700,
          borderStrokeWidth: 3.0,
        ),
      );
    }

    // 3.5 Individual City / Region Borders when multiple regions are selected
    if (game.selectedRegions.length > 1) {
      for (final region in game.selectedRegions) {
        if (region.points.length < 3) continue;
        final ringPts = region.points.map(_toLatLng).toList();
        ringPts.add(ringPts.first);
        polylines.add(
          Polyline(
            points: ringPts,
            color: Colors.teal.shade900.withValues(alpha: 0.75),
            strokeWidth: 1.8,
            pattern: StrokePattern.dashed(segments: const [8, 5]),
          ),
        );
      }
    }

    // 4. Draft Game Area polygon / vertices while editing
    if (tool == MapPlacementTool.drawGameArea) {
      final draft = widget.controller.draftAreaPoints;
      if (draft.length >= 3) {
        polygons.add(
          Polygon(
            points: draft.map(_toLatLng).toList(),
            color: Colors.amber.withValues(alpha: 0.16),
            borderColor: Colors.amber.shade800,
            borderStrokeWidth: 3.0,
          ),
        );
      } else if (draft.length == 2) {
        polylines.add(
          Polyline(
            points: draft.map(_toLatLng).toList(),
            color: Colors.amber.shade800,
            strokeWidth: 3.0,
          ),
        );
      }
      for (var i = 0; i < draft.length; i++) {
        markers.add(
          _badgeMarker(
            point: _toLatLng(draft[i]),
            label: '${i + 1}',
            color: Colors.amber.shade800,
          ),
        );
      }
    }

    // 5. Active Question Visual Guides (lines, circles, markers)
    final showIcons = widget.controller.showQuestionIcons;
    final showLines = widget.controller.showQuestionLines;
    for (var i = 0; i < game.questions.length; i++) {
      final q = game.questions[i];
      if (!q.isActive || !q.isAnswerRevealed) continue;
      final qNum = '${i + 1}';

      switch (q) {
        case RadarQuestion r:
          final color = r.isHit ? Colors.teal : Colors.redAccent;
          if (showLines) {
            circles.add(
              CircleMarker(
                point: _toLatLng(r.center),
                radius: r.radiusMeters,
                useRadiusInMeter: true,
                color: Colors.transparent,
                borderColor: color,
                borderStrokeWidth: 2.0,
              ),
            );
          }
          if (showIcons) {
            markers.add(
              _badgeMarker(
                point: _toLatLng(r.center),
                label: 'R$qNum',
                color: color,
              ),
            );
          }
        case ThermometerQuestion t:
          if (showLines) {
            polylines.add(
              Polyline(
                points: [_toLatLng(t.start), _toLatLng(t.end)],
                color: t.isHotter ? Colors.deepOrange : Colors.blue,
                strokeWidth: 3.0,
              ),
            );
            final bisector = MapGeometryEngine.thermometerBisectorLine(
              start: t.start,
              end: t.end,
              gameAreaOuter: game.allRegionBoundaryPoints,
            );
            if (bisector.length == 2) {
              polylines.add(
                Polyline(
                  points: bisector.map(_toLatLng).toList(),
                  color: Colors.purple,
                  strokeWidth: 2.2,
                  pattern: StrokePattern.dashed(segments: const [10, 7]),
                ),
              );
            }
          }
          if (showIcons) {
            markers.add(
              _badgeMarker(
                point: _toLatLng(t.start),
                label: 'A$qNum',
                color: Colors.blue.shade700,
              ),
            );
            markers.add(
              _badgeMarker(
                point: _toLatLng(t.end),
                label: 'B$qNum',
                color: Colors.deepOrange.shade700,
              ),
            );
          }
        case MeasuringQuestion m:
          if (showIcons) {
            markers.add(
              _badgeMarker(
                point: _toLatLng(m.seekerPosition),
                label: 'S$qNum',
                color: Colors.indigo,
              ),
            );
            for (final lm in m.landmarks) {
              markers.add(
                _badgeMarker(
                  point: _toLatLng(lm),
                  label: 'L$qNum',
                  color: Colors.deepPurple,
                ),
              );
            }
          }
          if (showLines && m.landmarks.isNotEmpty) {
            var nearest = m.landmarks.first;
            var minDist = GeoMath.haversineMeters(m.seekerPosition, nearest);
            for (final lm in m.landmarks.skip(1)) {
              final d = GeoMath.haversineMeters(m.seekerPosition, lm);
              if (d < minDist) {
                minDist = d;
                nearest = lm;
              }
            }
            polylines.add(
              Polyline(
                points: [_toLatLng(m.seekerPosition), _toLatLng(nearest)],
                color: Colors.deepPurple.shade400,
                strokeWidth: 2.0,
                pattern: StrokePattern.dashed(segments: const [8, 5]),
              ),
            );
          }
      }
    }

    // 6. Draft Question Previews (Radar radius, Thermometer bisector, Landmarks)
    final previewHiderLoc = widget.controller.shouldShowHiderGroupPinOnMap
        ? widget.controller.effectiveHiderGroupLocation
        : null;
    final draftRadarCenter = widget.controller.draftRadarCenter;
    final draftRadarRadius = widget.controller.draftRadarRadiusMeters;
    final activeTool = widget.controller.activeTool;
    final isPlacingRadar = activeTool == MapPlacementTool.radarCenter;
    final radarPreviewCenter = draftRadarCenter ??
        (draftRadarRadius != null
            ? (widget.controller.effectiveSeekerGroupLocation ??
                widget.controller.currentLocation)
            : null);

    if (radarPreviewCenter != null) {
      final previewRadius =
          draftRadarRadius ?? game.size.radarPresetsMeters.first;
      if (previewRadius > 0) {
        if (showLines || isPlacingRadar) {
          circles.add(
            CircleMarker(
              point: _toLatLng(radarPreviewCenter),
              radius: previewRadius,
              useRadiusInMeter: true,
              color: Colors.teal.withValues(alpha: 0.10),
              borderColor: Colors.teal.shade600,
              borderStrokeWidth: 2.2,
            ),
          );
        }
        if (showIcons || isPlacingRadar) {
          markers.add(
            _pillLabelMarker(
              point: _toLatLng(radarPreviewCenter),
              label: 'R: ${GeoMath.formatMeters(previewRadius)}',
              color: Colors.teal.shade700,
              yOffset: 26,
            ),
          );
        }
      }
      if (previewHiderLoc != null && previewRadius > 0) {
        final d = GeoMath.haversineMeters(radarPreviewCenter, previewHiderLoc);
        final isHit = d <= previewRadius;
        final lineColor = isHit ? Colors.teal.shade700 : Colors.red.shade700;
        if (showLines) {
          polylines.add(
            Polyline(
              points: [_toLatLng(radarPreviewCenter), _toLatLng(previewHiderLoc)],
              color: lineColor,
              strokeWidth: 2.2,
              pattern: StrokePattern.dashed(segments: const [8, 5]),
            ),
          );
        }
        if (showIcons) {
          markers.add(
            _pillLabelMarker(
              point: _midpointLatLng(radarPreviewCenter, previewHiderLoc),
              label: '${GeoMath.formatMeters(d)} (${isHit ? 'IN' : 'OUT'})',
              color: lineColor,
            ),
          );
        }
      }
    }
    if (draftRadarCenter != null && showIcons) {
      markers.add(
        _badgeMarker(
          point: _toLatLng(draftRadarCenter),
          label: 'R*',
          color: Colors.teal,
        ),
      );
    }

    final draftStart = widget.controller.draftThermoStart;
    final draftEnd = widget.controller.draftThermoEnd;
    final thermoTarget = widget.controller.draftThermoTargetMeters;
    final isPlacingThermo = activeTool == MapPlacementTool.thermometerStart ||
        activeTool == MapPlacementTool.thermometerEnd;
    final GeoPoint? thermoRangeOrigin = switch (activeTool) {
      MapPlacementTool.thermometerStart => draftEnd ?? draftStart,
      MapPlacementTool.thermometerEnd => draftStart ?? draftEnd,
      _ => draftStart ?? draftEnd,
    };
    if (thermoRangeOrigin != null &&
        thermoTarget != null &&
        thermoTarget > 0) {
      final metTarget = draftStart != null &&
          draftEnd != null &&
          GeoMath.haversineMeters(draftStart, draftEnd) >= thermoTarget;
      final ringColor = metTarget
          ? Colors.teal.shade600
          : (thermoRangeOrigin == draftEnd
              ? Colors.deepOrange.shade700
              : Colors.blue.shade700);
      if (showLines || isPlacingThermo) {
        circles.add(
          CircleMarker(
            point: _toLatLng(thermoRangeOrigin),
            radius: thermoTarget,
            useRadiusInMeter: true,
            color: ringColor.withValues(alpha: isPlacingThermo ? 0.10 : 0.08),
            borderColor: ringColor,
            borderStrokeWidth: isPlacingThermo ? 3.0 : 2.0,
          ),
        );
      }
      if (showIcons || isPlacingThermo) {
        final rimPoint = GeoMath.destinationPoint(
          thermoRangeOrigin,
          thermoTarget,
          0,
        );
        markers.add(
          _pillLabelMarker(
            point: _toLatLng(rimPoint),
            label: 'Min ${GeoMath.formatMeters(thermoTarget)}',
            color: ringColor,
          ),
        );
      }
    }
    if (draftStart != null && (showIcons || isPlacingThermo)) {
      markers.add(
        _badgeMarker(
          point: _toLatLng(draftStart),
          label: 'A*',
          color: Colors.blue,
        ),
      );
    }
    if (draftEnd != null && (showIcons || isPlacingThermo)) {
      markers.add(
        _badgeMarker(
          point: _toLatLng(draftEnd),
          label: 'B*',
          color: Colors.deepOrange,
        ),
      );
    }
    if (draftStart != null && draftEnd != null) {
      final abDist = GeoMath.haversineMeters(draftStart, draftEnd);
      if (showLines) {
        polylines.add(
          Polyline(
            points: [_toLatLng(draftStart), _toLatLng(draftEnd)],
            color: Colors.deepOrange.shade600,
            strokeWidth: 3.0,
            pattern: StrokePattern.dashed(segments: const [10, 6]),
          ),
        );
      }
      if (showIcons) {
        markers.add(
          _pillLabelMarker(
            point: _midpointLatLng(draftStart, draftEnd),
            label: 'A→B ${GeoMath.formatMeters(abDist)}',
            color: Colors.deepOrange.shade700,
          ),
        );
      }
      final bisectorBounds = game.allRegionBoundaryPoints.length >= 3
          ? game.allRegionBoundaryPoints
          : [
              draftStart,
              draftEnd,
              GeoPoint(draftStart.latitude + 0.08, draftEnd.longitude + 0.08),
            ];
      final bisector = MapGeometryEngine.thermometerBisectorLine(
        start: draftStart,
        end: draftEnd,
        gameAreaOuter: bisectorBounds,
      );
      if (showLines && bisector.length == 2) {
        polylines.add(
          Polyline(
            points: bisector.map(_toLatLng).toList(),
            color: Colors.amber.shade800,
            strokeWidth: 2.2,
            pattern: StrokePattern.dashed(segments: const [10, 6]),
          ),
        );
      }
      if (showLines && previewHiderLoc != null) {
        polylines.add(
          Polyline(
            points: [_toLatLng(draftStart), _toLatLng(previewHiderLoc)],
            color: Colors.blue.shade400,
            strokeWidth: 1.8,
            pattern: StrokePattern.dashed(segments: const [6, 5]),
          ),
        );
        polylines.add(
          Polyline(
            points: [_toLatLng(draftEnd), _toLatLng(previewHiderLoc)],
            color: Colors.deepOrange.shade400,
            strokeWidth: 1.8,
            pattern: StrokePattern.dashed(segments: const [6, 5]),
          ),
        );
      }
    }

    final measuringSeeker = widget.controller.draftMeasuringSeeker;
    if (measuringSeeker != null && showIcons) {
      markers.add(
        _badgeMarker(
          point: _toLatLng(measuringSeeker),
          label: 'S*',
          color: Colors.indigo,
        ),
      );
    }

    final previewLandmarks = widget.controller.previewLandmarksForMap;
    final effectiveSeeker = measuringSeeker ??
        widget.controller.effectiveSeekerGroupLocation ??
        widget.controller.currentLocation;
    if (previewLandmarks.isNotEmpty) {
      if (effectiveSeeker != null) {
        var nearest = previewLandmarks.first;
        var minDist = GeoMath.haversineMeters(effectiveSeeker, nearest.location);
        for (final lm in previewLandmarks.skip(1)) {
          final d = GeoMath.haversineMeters(effectiveSeeker, lm.location);
          if (d < minDist) {
            minDist = d;
            nearest = lm;
          }
        }
        if (showLines) {
          polylines.add(
            Polyline(
              points: [_toLatLng(effectiveSeeker), _toLatLng(nearest.location)],
              color: Colors.indigo.shade500,
              strokeWidth: 2.0,
              pattern: StrokePattern.dashed(segments: const [8, 5]),
            ),
          );
        }
        if (showIcons) {
          markers.add(
            _pillLabelMarker(
              point: _midpointLatLng(effectiveSeeker, nearest.location),
              label: 'S nearest: ${GeoMath.formatMeters(minDist)}',
              color: Colors.indigo.shade700,
            ),
          );
        }
      }
      if (previewHiderLoc != null) {
        var hNearest = previewLandmarks.first;
        var hMin = GeoMath.haversineMeters(previewHiderLoc, hNearest.location);
        for (final lm in previewLandmarks.skip(1)) {
          final d = GeoMath.haversineMeters(previewHiderLoc, lm.location);
          if (d < hMin) {
            hMin = d;
            hNearest = lm;
          }
        }
        if (showLines) {
          polylines.add(
            Polyline(
              points: [_toLatLng(previewHiderLoc), _toLatLng(hNearest.location)],
              color: Colors.green.shade600,
              strokeWidth: 2.0,
              pattern: StrokePattern.dashed(segments: const [8, 5]),
            ),
          );
        }
        if (showIcons) {
          markers.add(
            _pillLabelMarker(
              point: _midpointLatLng(previewHiderLoc, hNearest.location),
              label: 'H nearest: ${GeoMath.formatMeters(hMin)}',
              color: Colors.green.shade700,
            ),
          );
        }
      }
    }

    if (showIcons) {
      for (var i = 0; i < previewLandmarks.length; i++) {
        final lm = previewLandmarks[i];
        markers.add(
          _landmarkPreviewMarker(
            point: _toLatLng(lm.location),
            name: lm.name,
            category: lm.category,
            seekerLoc: effectiveSeeker,
            hiderLoc: previewHiderLoc,
          ),
        );
      }
    }

    // 6.5 Train Stations in Region / Custom List
    if (game.showStationsOnMap) {
      final hasArea = game.hasGameArea;
      final zoneRadius = game.size.hidingZoneRadiusMeters;
      for (final station in game.activeStations) {
        final isValid = widget.controller.isStationInValidRegion(station);
        final isCustom = station.source == StationSource.custom;

        if (game.showStationHidingZones && (!hasArea || isValid)) {
          circles.add(
            CircleMarker(
              point: _toLatLng(station.location),
              radius: zoneRadius,
              useRadiusInMeter: true,
              color: Colors.teal.withValues(alpha: 0.05),
              borderColor: Colors.teal.withValues(alpha: 0.30),
              borderStrokeWidth: 1.0,
            ),
          );
        }

        final markerColor = (!hasArea || isValid)
            ? (isCustom ? Colors.deepPurple.shade600 : Colors.teal.shade700)
            : Colors.grey.shade500.withValues(alpha: 0.72);

        markers.add(
          Marker(
            point: _toLatLng(station.location),
            width: 28,
            height: 28,
            child: GestureDetector(
              onTap: () => showStationDetailSheet(
                context,
                widget.controller,
                station,
                onFocusPoint: _focusOnPoint,
              ),
              child: Tooltip(
                message: station.name,
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: markerColor,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: isCustom ? Colors.amber.shade200 : Colors.white,
                      width: 1.8,
                    ),
                    boxShadow: const [
                      BoxShadow(
                        color: Colors.black26,
                        blurRadius: 2,
                        offset: Offset(0, 1),
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.train,
                    color: Colors.white,
                    size: 15,
                  ),
                ),
              ),
            ),
          ),
        );
      }
    }

    // 7. Hiding Zone Station Marker + 500 m / 1 km Circle
    if (game.hidingStation != null) {
      final station = game.hidingStation!;
      final radius = game.size.hidingZoneRadiusMeters;
      circles.add(
        CircleMarker(
          point: _toLatLng(station),
          radius: radius,
          useRadiusInMeter: true,
          color: Colors.indigo.withValues(alpha: 0.14),
          borderColor: Colors.indigo,
          borderStrokeWidth: 2.0,
        ),
      );
      markers.add(
        _badgeMarker(
          point: _toLatLng(station),
          label: 'H',
          color: Colors.indigo.shade800,
        ),
      );
    }

    // 7.5 Lobby Team Group Pins (Seeker Group & conditional Hider Group)
    if (game.lobby.enabled) {
      final seekerGps = game.lobby.seekerGroupGps;
      if (seekerGps != null) {
        markers.add(
          _badgeMarker(
            point: _toLatLng(seekerGps.location),
            label: 'SG',
            color: Colors.blue.shade800,
          ),
        );
      }
      if (widget.controller.shouldShowHiderGroupPinOnMap &&
          game.lobby.hiderGroupGps != null) {
        markers.add(
          _badgeMarker(
            point: _toLatLng(game.lobby.hiderGroupGps!.location),
            label: 'HG',
            color: Colors.green.shade700,
          ),
        );
      }
    }

    // 8. Current GPS location dot (blue for real GPS, amber for Mock GPS)
    if (widget.controller.currentLocation != null) {
      final isMock = widget.controller.useMockGps;
      markers.add(
        Marker(
          point: _toLatLng(widget.controller.currentLocation!),
          width: 24,
          height: 24,
          child: Container(
            decoration: BoxDecoration(
              color: isMock ? Colors.amber.shade700 : Colors.blue.shade600,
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
      );
    }

    return (
      polygons: polygons,
      polylines: polylines,
      circles: circles,
      markers: markers,
    );
  }

  LatLng _midpointLatLng(GeoPoint a, GeoPoint b) => LatLng(
        (a.latitude + b.latitude) / 2.0,
        (a.longitude + b.longitude) / 2.0,
      );

  Marker _pillLabelMarker({
    required LatLng point,
    required String label,
    required Color color,
    double yOffset = 0,
  }) {
    return Marker(
      point: point,
      width: 148,
      height: 24 + yOffset,
      child: Align(
        alignment: yOffset > 0 ? Alignment.bottomCenter : Alignment.center,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.white, width: 1.2),
            boxShadow: const [
              BoxShadow(
                color: Colors.black26,
                blurRadius: 2,
                offset: Offset(0, 1),
              ),
            ],
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }

  Marker _landmarkPreviewMarker({
    required LatLng point,
    required String name,
    required MeasuringCategory category,
    GeoPoint? seekerLoc,
    GeoPoint? hiderLoc,
  }) {
    final geo = GeoPoint(point.latitude, point.longitude);
    final icon = switch (category) {
      MeasuringCategory.hospital => Icons.local_hospital,
      MeasuringCategory.commercialAirport => Icons.flight,
      MeasuringCategory.highSpeedTrainLine => Icons.directions_railway,
      MeasuringCategory.railStation => Icons.train,
      MeasuringCategory.border => Icons.flag,
      MeasuringCategory.coastlineOrWater => Icons.water,
      MeasuringCategory.mountainOrPeak => Icons.terrain,
      MeasuringCategory.park => Icons.park,
      MeasuringCategory.museum => Icons.museum,
      MeasuringCategory.library => Icons.local_library,
      MeasuringCategory.zooOrThemePark => Icons.attractions,
      MeasuringCategory.custom => Icons.place,
    };
    return Marker(
      point: point,
      width: 136,
      height: 46,
      child: GestureDetector(
        onTap: () {
          final seekerPart = seekerLoc == null
              ? ''
              : ' · Seeker ${GeoMath.formatMeters(GeoMath.haversineMeters(seekerLoc, geo))}';
          final hiderPart = hiderLoc == null
              ? ''
              : ' · Hider ${GeoMath.formatMeters(GeoMath.haversineMeters(hiderLoc, geo))}';
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                '${category.label}: $name$seekerPart$hiderPart',
              ),
            ),
          );
        },
        child: Tooltip(
          message: '${category.label}: $name',
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: Colors.deepPurple.shade700,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 1.5),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black26,
                      blurRadius: 3,
                      offset: Offset(0, 1),
                    ),
                  ],
                ),
                child: Icon(icon, color: Colors.white, size: 13),
              ),
              const SizedBox(height: 1),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: Colors.deepPurple.shade400,
                    width: 1,
                  ),
                ),
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.deepPurple.shade900,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Marker _badgeMarker({
    required LatLng point,
    required String label,
    required Color color,
  }) {
    return Marker(
      point: point,
      width: 34,
      height: 34,
      child: Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 2),
          boxShadow: const [
            BoxShadow(
              color: Colors.black26,
              blurRadius: 3,
              offset: Offset(0, 1),
            ),
          ],
        ),
        child: Text(
          label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }

  Future<void> _showGameAreaMenu() async {
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (ctx) {
        final hasArea = widget.controller.activeGame.hasGameArea;
        return Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Game Area Setup',
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
              const SizedBox(height: 6),
              Text(
                'Draw a custom polygon around your play region or create a quick metric radius around the current map center.',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              ListTile(
                leading: const Icon(Icons.location_city),
                title: const Text('Pick Cities or Regions'),
                subtitle: const Text(
                  'Search and add one or multiple city boundaries',
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  showCityRegionPickerSheet(
                    context,
                    widget.controller,
                    onDone: () {
                      _fitGameArea();
                      if (widget.controller.activeGame.hasGameArea) {
                        _promptFetchStationsIfNeeded();
                      }
                    },
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.polyline),
                title: Text(
                  hasArea ? 'Edit / Redraw Polygon' : 'Draw Custom Polygon',
                ),
                subtitle: const Text('Tap points on the map to outline the boundary'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  widget.controller
                      .setActiveTool(MapPlacementTool.drawGameArea);
                },
              ),
              ListTile(
                leading: const Icon(Icons.radio_button_unchecked),
                title: const Text('Quick Circle Area (5 km — Small)'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  await widget.controller.setPresetCircleGameArea(
                    _toGeoPoint(_cameraCenter),
                    5000,
                  );
                  _fitGameArea();
                  _promptFetchStationsIfNeeded();
                },
              ),
              ListTile(
                leading: const Icon(Icons.radio_button_unchecked),
                title: const Text('Quick Circle Area (15 km — Medium)'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  await widget.controller.setPresetCircleGameArea(
                    _toGeoPoint(_cameraCenter),
                    15000,
                  );
                  _fitGameArea();
                  _promptFetchStationsIfNeeded();
                },
              ),
              ListTile(
                leading: const Icon(Icons.public),
                title: const Text('Quick Circle Area (50 km — Large)'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  await widget.controller.setPresetCircleGameArea(
                    _toGeoPoint(_cameraCenter),
                    50000,
                  );
                  _fitGameArea();
                  _promptFetchStationsIfNeeded();
                },
              ),
              if (hasArea)
                ListTile(
                  leading: const Icon(Icons.delete_outline, color: Colors.red),
                  title: const Text(
                    'Clear Game Area',
                    style: TextStyle(color: Colors.red),
                  ),
                  onTap: () async {
                    Navigator.of(ctx).pop();
                    await widget.controller.clearGameArea();
                  },
                ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _showMockGpsSheet() => showDebugMenuSheet(
        context,
        widget.controller,
        fallbackCenter: _toGeoPoint(_cameraCenter),
      );

  Future<void> _showMapLayersSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => ListenableBuilder(
        listenable: widget.controller,
        builder: (ctx, _) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.layers, color: Color(0xFF0F766E)),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Map Layers & Guides',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                  MapVisualSettingsSection(controller: widget.controller),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _showHidingZoneSheet() async {
    final game = widget.controller.activeGame;
    final radiusLabel = GeoMath.formatMeters(game.size.hidingZoneRadiusMeters);
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Hiding Zone ($radiusLabel radius)',
              style: Theme.of(ctx).textTheme.titleLarge,
            ),
            const SizedBox(height: 4),
            Text(
              'For ${game.size.label} games, the hider must stay within $radiusLabel of their chosen transit station.',
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () {
                Navigator.of(ctx).pop();
                widget.controller.setActiveTool(MapPlacementTool.hidingStation);
              },
              icon: const Icon(Icons.pin_drop),
              label: const Text('Tap Map to Place Station'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () async {
                Navigator.of(ctx).pop();
                final gps = await widget.controller.fetchCurrentLocation();
                if (gps != null) {
                  await widget.controller.setHidingStation(gps);
                }
              },
              icon: const Icon(Icons.gps_fixed),
              label: const Text('Place at My Current GPS'),
            ),
            if (game.hidingStation != null) ...[
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: () async {
                  Navigator.of(ctx).pop();
                  await widget.controller.setHidingStation(null);
                },
                icon: const Icon(Icons.clear, color: Colors.red),
                label: const Text(
                  'Clear Hiding Zone Marker',
                  style: TextStyle(color: Colors.red),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _onMapTap(LatLng latLng) {
    final prevTool = widget.controller.activeTool;
    widget.controller.handleMapTap(_toGeoPoint(latLng));

    if (!mounted) return;
    if (prevTool == MapPlacementTool.radarCenter) {
      showRadarSheet(
        context,
        widget.controller,
        fallbackCenter: _toGeoPoint(_cameraCenter),
      );
    } else if (prevTool == MapPlacementTool.thermometerEnd ||
        (prevTool == MapPlacementTool.thermometerStart &&
            widget.controller.activeTool == MapPlacementTool.none)) {
      showThermometerSheet(context, widget.controller);
    } else if (prevTool == MapPlacementTool.measuringSeeker &&
        widget.controller.activeTool == MapPlacementTool.none) {
      showMeasuringSheet(context, widget.controller);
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

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final game = widget.controller.activeGame;
        final analysis = widget.controller.analysis;
        final tool = widget.controller.activeTool;
        final overlays = _buildMapOverlays();

        return Stack(
          children: [
            Positioned.fill(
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
                        },
                        onTap: (_, latLng) => _onMapTap(latLng),
                      ),
                      children: [
                        TileLayer(
                          urlTemplate:
                              'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                          userAgentPackageName: 'com.example.jetlag_app',
                        ),
                        PolygonLayer(polygons: overlays.polygons),
                        CircleLayer(circles: overlays.circles),
                        PolylineLayer(polylines: overlays.polylines),
                        MarkerLayer(markers: overlays.markers),
                      ],
                    ),
            ),

            // OpenStreetMap attribution chip
            if (widget.mapBuilder == null)
              Positioned(
                bottom: tool == MapPlacementTool.drawGameArea ? 8 : 82,
                right: 12,
                child: IgnorePointer(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.78),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(
                      '© OpenStreetMap contributors',
                      style: TextStyle(fontSize: 10, color: Colors.black87),
                    ),
                  ),
                ),
              ),

            // Top HUD: Remaining Area + Active Placement Banner
            Positioned(
              top: 12,
              left: 12,
              right: 12,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _AreaStatusCard(
                    gameAreaDefined: game.hasGameArea,
                    analysis: analysis,
                    activeQuestionCount:
                        game.questions
                            .where((q) => q.isActive && q.isAnswerRevealed)
                            .length,
                    totalStationCount: game.activeStations.length,
                    validStationCount: widget.controller.validActiveStationCount,
                    isFetchingStations: widget.controller.isFetchingStations,
                    onSetupArea: _showGameAreaMenu,
                    onFitArea: _fitGameArea,
                    onCenterGps: _centerOnGps,
                    onOpenStations: () => showStationsSheet(
                      context,
                      widget.controller,
                      fallbackCenter: _toGeoPoint(_cameraCenter),
                      onFocusPoint: _focusOnPoint,
                    ),
                    onOpenZone: _showHidingZoneSheet,
                    onOpenLayers: _showMapLayersSheet,
                    useMockGps: widget.controller.useMockGps,
                    isLocating: widget.controller.isLocating,
                  ),
                  if (widget.controller.useMockGps &&
                      tool == MapPlacementTool.none) ...[
                    const SizedBox(height: 6),
                    _MockGpsBar(
                      controller: widget.controller,
                      onOpenSheet: _showMockGpsSheet,
                    ),
                  ],
                  if (game.lobby.enabled && tool == MapPlacementTool.none) ...[
                    const SizedBox(height: 6),
                    _LobbyStatusBar(
                      controller: widget.controller,
                      onOpenLobby: () =>
                          showLobbySheet(context, widget.controller),
                    ),
                  ],
                  if (widget.controller.isQuestionWaitActive &&
                      tool == MapPlacementTool.none) ...[
                    const SizedBox(height: 6),
                    _QuestionWaitBanner(
                      controller: widget.controller,
                      onOpenDebug: _showMockGpsSheet,
                    ),
                  ],
                  if (tool != MapPlacementTool.none) ...[
                    const SizedBox(height: 8),
                    _PlacementBanner(
                      tool: tool,
                      controller: widget.controller,
                      onReopenMeasuring: () =>
                          showMeasuringSheet(context, widget.controller),
                      onReopenThermo: () =>
                          showThermometerSheet(context, widget.controller),
                      onReopenStations: () => showStationsSheet(
                        context,
                        widget.controller,
                        fallbackCenter: _toGeoPoint(_cameraCenter),
                        onFocusPoint: _focusOnPoint,
                      ),
                      onGameAreaSaved: _promptFetchStationsIfNeeded,
                    ),
                  ],
                ],
              ),
            ),

            // Bottom Action Bar
            if (tool != MapPlacementTool.drawGameArea)
              Positioned(
                bottom: 12,
                left: 12,
                right: 12,
                child: SafeArea(
                  top: false,
                  child: Card(
                    elevation: 6,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: _ActionButton(
                              icon: Icons.radar,
                              label: 'Radar',
                              onPressed: () => showRadarSheet(
                                context,
                                widget.controller,
                                fallbackCenter: _toGeoPoint(_cameraCenter),
                              ),
                            ),
                          ),
                          Expanded(
                            child: _ActionButton(
                              icon: Icons.thermostat,
                              label: 'Thermo',
                              onPressed: () => showThermometerSheet(
                                context,
                                widget.controller,
                              ),
                            ),
                          ),
                          Expanded(
                            child: _ActionButton(
                              icon: Icons.straighten,
                              label: 'Measure',
                              onPressed: () => showMeasuringSheet(
                                context,
                                widget.controller,
                              ),
                            ),
                          ),
                          if (game.questions.isNotEmpty)
                            IconButton(
                              tooltip: 'Undo last question',
                              onPressed: () =>
                                  widget.controller.undoLastQuestion(),
                              icon: const Icon(Icons.undo),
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

class _AreaStatusCard extends StatelessWidget {
  const _AreaStatusCard({
    required this.gameAreaDefined,
    required this.analysis,
    required this.activeQuestionCount,
    required this.totalStationCount,
    required this.validStationCount,
    required this.isFetchingStations,
    required this.onSetupArea,
    required this.onFitArea,
    required this.onCenterGps,
    required this.onOpenStations,
    required this.onOpenZone,
    required this.onOpenLayers,
    required this.useMockGps,
    required this.isLocating,
  });

  final bool gameAreaDefined;
  final RegionAnalysis analysis;
  final int activeQuestionCount;
  final int totalStationCount;
  final int validStationCount;
  final bool isFetchingStations;
  final VoidCallback onSetupArea;
  final VoidCallback onFitArea;
  final VoidCallback onCenterGps;
  final VoidCallback onOpenStations;
  final VoidCallback onOpenZone;
  final VoidCallback onOpenLayers;
  final bool useMockGps;
  final bool isLocating;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final stationSummary = isFetchingStations
        ? ' • Loading stations...'
        : totalStationCount > 0
            ? (gameAreaDefined
                ? ' • $validStationCount/$totalStationCount stations'
                : ' • $totalStationCount stations')
            : '';

    return Card(
      elevation: 4,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: onSetupArea,
                    borderRadius: BorderRadius.circular(8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          gameAreaDefined
                              ? 'Remaining: ${analysis.remainingAreaSqKm.toStringAsFixed(1)} km² (${analysis.remainingPercent.toStringAsFixed(1)}%)'
                              : 'No Game Area Set',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          gameAreaDefined
                              ? 'Total ${analysis.totalAreaSqKm.toStringAsFixed(1)} km² • $activeQuestionCount filters$stationSummary'
                              : 'Tap here to draw polygon or pick a metric radius$stationSummary',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
                if (gameAreaDefined)
                  IconButton(
                    tooltip: 'Fit Game Area',
                    onPressed: onFitArea,
                    icon: const Icon(Icons.fit_screen),
                  ),
                IconButton(
                  tooltip: useMockGps ? 'Center on Mock GPS' : 'Center on GPS',
                  onPressed: isLocating ? null : onCenterGps,
                  icon: isLocating
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          Icons.my_location,
                          color: useMockGps ? Colors.amber.shade800 : null,
                        ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _HudPillButton(
                    icon: Icons.polyline,
                    label: 'Area',
                    onPressed: onSetupArea,
                  ),
                  const SizedBox(width: 6),
                  _HudPillButton(
                    icon: Icons.train,
                    label: 'Stations',
                    onPressed: onOpenStations,
                  ),
                  const SizedBox(width: 6),
                  _HudPillButton(
                    icon: Icons.adjust,
                    label: 'Zone',
                    onPressed: onOpenZone,
                  ),
                  const SizedBox(width: 6),
                  _HudPillButton(
                    icon: Icons.layers,
                    label: 'Layers',
                    tooltip: 'Map Layers & Guides',
                    onPressed: onOpenLayers,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HudPillButton extends StatelessWidget {
  const _HudPillButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.tooltip,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final btn = OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        minimumSize: const Size(0, 30),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
      onPressed: onPressed,
      icon: Icon(icon, size: 15),
      label: Text(label, style: const TextStyle(fontSize: 12)),
    );
    return tooltip == null ? btn : Tooltip(message: tooltip!, child: btn);
  }
}

class _PlacementBanner extends StatelessWidget {
  const _PlacementBanner({
    required this.tool,
    required this.controller,
    required this.onReopenMeasuring,
    required this.onReopenThermo,
    required this.onReopenStations,
    required this.onGameAreaSaved,
  });

  final MapPlacementTool tool;
  final GameController controller;
  final VoidCallback onReopenMeasuring;
  final VoidCallback onReopenThermo;
  final VoidCallback onReopenStations;
  final VoidCallback onGameAreaSaved;

  @override
  Widget build(BuildContext context) {
    final prompt = switch (tool) {
      MapPlacementTool.drawGameArea =>
        'Tap map to add boundary points (${controller.draftAreaPoints.length} placed)',
      MapPlacementTool.radarCenter => 'Tap map to set Radar center point',
      MapPlacementTool.thermometerStart => () {
        final target = controller.draftThermoTargetMeters;
        if (controller.draftThermoEnd != null && target != null && target > 0) {
          return 'Tap map to set Thermometer Start (A) · Min ${GeoMath.formatMeters(target)} from B';
        }
        return 'Tap map to set Thermometer Start (A)';
      }(),
      MapPlacementTool.thermometerEnd => () {
        final target = controller.draftThermoTargetMeters;
        if (controller.draftThermoStart != null && target != null && target > 0) {
          return 'Tap map to set Thermometer End (B) · Min ${GeoMath.formatMeters(target)} from A';
        }
        return 'Tap map to set Thermometer End (B)';
      }(),
      MapPlacementTool.measuringSeeker =>
        'Tap map to set Measuring Seeker position',
      MapPlacementTool.measuringLandmark =>
        'Tap map to add Landmark pins (${controller.draftMeasuringLandmarks.length} added)',
      MapPlacementTool.hidingStation =>
        'Tap map to place the Hider\'s transit station',
      MapPlacementTool.customStation =>
        'Tap map to add custom stations (${controller.activeGame.customStations.length} saved)',
      MapPlacementTool.mockGps =>
        'Tap map to move the Mock GPS location',
      MapPlacementTool.seekerGroupGps =>
        'Tap map to set Seeker Group GPS (Mock Debug)',
      MapPlacementTool.hiderGroupGps =>
        'Tap map to set Hider Group GPS (Mock Debug)',
      MapPlacementTool.none => '',
    };

    return Card(
      color: Theme.of(context).colorScheme.primaryContainer,
      elevation: 4,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              prompt,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: Theme.of(context).colorScheme.onPrimaryContainer,
                  ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.end,
              children: [
                if (tool == MapPlacementTool.drawGameArea) ...[
                  TextButton.icon(
                    onPressed: controller.draftAreaPoints.isEmpty
                        ? null
                        : controller.undoDraftAreaPoint,
                    icon: const Icon(Icons.undo, size: 18),
                    label: const Text('Undo Pin'),
                  ),
                  TextButton(
                    onPressed: controller.draftAreaPoints.isEmpty
                        ? null
                        : controller.clearDraftAreaPoints,
                    child: const Text('Clear'),
                  ),
                  FilledButton.icon(
                    onPressed: controller.draftAreaPoints.length < 3
                        ? null
                        : () async {
                            await controller.saveDraftGameArea();
                            onGameAreaSaved();
                          },
                    icon: const Icon(Icons.check, size: 18),
                    label: const Text('Save Area'),
                  ),
                ],
                if (tool == MapPlacementTool.measuringLandmark)
                  FilledButton.icon(
                    onPressed: () {
                      controller.setActiveTool(MapPlacementTool.none);
                      onReopenMeasuring();
                    },
                    icon: const Icon(Icons.check, size: 18),
                    label: const Text('Done Adding'),
                  ),
                if (tool == MapPlacementTool.customStation)
                  FilledButton.icon(
                    onPressed: () {
                      controller.setActiveTool(MapPlacementTool.none);
                      onReopenStations();
                    },
                    icon: const Icon(Icons.check, size: 18),
                    label: const Text('Done Adding'),
                  ),
                if (tool == MapPlacementTool.thermometerEnd &&
                    controller.draftThermoStart != null &&
                    controller.draftThermoEnd != null)
                  FilledButton(
                    onPressed: () {
                      controller.setActiveTool(MapPlacementTool.none);
                      onReopenThermo();
                    },
                    child: const Text('Back to Thermo'),
                  ),
                TextButton(
                  onPressed: controller.cancelPlacement,
                  child: const Text('Cancel'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 22),
            const SizedBox(height: 2),
            Text(
              label,
              style: Theme.of(context).textTheme.labelSmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}

class _MockGpsBar extends StatelessWidget {
  const _MockGpsBar({
    required this.controller,
    required this.onOpenSheet,
  });

  final GameController controller;
  final VoidCallback onOpenSheet;

  @override
  Widget build(BuildContext context) {
    final pos = controller.mockGpsLocation;
    return Card(
      color: Colors.amber.shade100,
      elevation: 3,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Row(
          children: [
            Icon(Icons.bug_report, size: 18, color: Colors.amber.shade900),
            const SizedBox(width: 6),
            Expanded(
              child: InkWell(
                onTap: onOpenSheet,
                child: Text(
                  'Mock GPS: ${pos.latitude.toStringAsFixed(4)}, ${pos.longitude.toStringAsFixed(4)}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Colors.amber.shade900,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: const Size(0, 32),
              ),
              onPressed: () => controller.moveMockGps(
                meters: 1000,
                bearingRadians: 0,
              ),
              child: const Text('+1km N'),
            ),
            TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: const Size(0, 32),
              ),
              onPressed: () => controller.setActiveTool(MapPlacementTool.mockGps),
              child: const Text('Move'),
            ),
            IconButton(
              tooltip: 'Disable Mock GPS',
              visualDensity: VisualDensity.compact,
              onPressed: () => controller.setMockGpsEnabled(false),
              icon: const Icon(Icons.close, size: 18),
            ),
          ],
        ),
      ),
    );
  }
}

class _LobbyStatusBar extends StatelessWidget {
  const _LobbyStatusBar({
    required this.controller,
    required this.onOpenLobby,
  });

  final GameController controller;
  final VoidCallback onOpenLobby;

  @override
  Widget build(BuildContext context) {
    final lobby = controller.lobby;
    final hasSeeker = controller.effectiveSeekerGroupLocation != null;
    final hasHider = controller.effectiveHiderGroupLocation != null;
    return Card(
      color: const Color(0xFFE6FFFA),
      elevation: 3,
      child: InkWell(
        onTap: onOpenLobby,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Row(
            children: [
              const Icon(Icons.groups, size: 18, color: Color(0xFF0F766E)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Lobby ${lobby.roomCode.isEmpty ? 'Local' : lobby.roomCode} • '
                  'S:${hasSeeker ? 'OK' : '--'} • H:${hasHider ? 'OK' : '--'}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF0F766E),
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                tooltip: 'Sync Lobby GPS Now',
                visualDensity: VisualDensity.compact,
                onPressed: controller.isSyncingLobby
                    ? null
                    : () => controller.syncLobbyNow(forcePoll: true),
                icon: controller.isSyncingLobby
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.sync, size: 18),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuestionWaitBanner extends StatelessWidget {
  const _QuestionWaitBanner({
    required this.controller,
    required this.onOpenDebug,
  });

  final GameController controller;
  final VoidCallback onOpenDebug;

  @override
  Widget build(BuildContext context) {
    final secs = controller.questionWaitRemainingSeconds;
    final mins = (secs ~/ 60).toString().padLeft(2, '0');
    final rem = (secs % 60).toString().padLeft(2, '0');
    final canReveal = controller.activeGame.role == PlayerRole.hider;

    return Card(
      color: Colors.amber.shade100,
      elevation: 3,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Row(
          children: [
            Icon(Icons.hourglass_top, size: 18, color: Colors.amber.shade900),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                'Waiting for answer: $mins:$rem',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Colors.amber.shade900,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (canReveal && controller.hasPendingQuestionAnswer)
              TextButton(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: const Size(0, 32),
                ),
                onPressed: () {
                  final pending = controller.activeGame.questions
                      .where((q) => q.isWaitingForAnswer)
                      .firstOrNull;
                  if (pending != null) {
                    showHiderQuestionPopup(context, controller, pending);
                  } else {
                    controller.revealPendingQuestionAnswersNow();
                  }
                },
                child: const Text('Answer'),
              )
            else
              TextButton(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: const Size(0, 32),
                ),
                onPressed: onOpenDebug,
                child: const Text('Debug'),
              ),
          ],
        ),
      ),
    );
  }
}
