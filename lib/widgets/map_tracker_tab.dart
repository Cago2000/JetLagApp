import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:material_ui/material_ui.dart';

import '../geometry/map_geometry_engine.dart';
import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../models/lobby_models.dart' show GroupGpsReading;
import '../models/map_layer_models.dart';
import '../models/question_models.dart';
import '../models/station_models.dart';
import '../state/game_controller.dart';
import 'gps_info_popup.dart';
import 'hider_question_dialog.dart';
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
  bool _mockGpsExpanded = false;
  double _mapRotationDegrees = 0.0;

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

    // 5. Active Question Visual Guides (grouped independently: Radii/Lines, Matched Measuring, All Landmarks)
    final previewHiderLoc = widget.controller.shouldShowHiderGroupPinOnMap
        ? widget.controller.effectiveHiderGroupLocation
        : null;
    final showMatchedMeasuring = widget.controller.showQuestionIcons;
    final showGuides = widget.controller.showQuestionLines;
    final matchedMeasuringPairs = <({GeoPoint seeker, GeoPoint nearest})>[];
    final matchedMeasuringLocations = <GeoPoint>[];
    final mapQuestions = widget.controller.effectiveQuestionsForMap;
    for (var i = 0; i < mapQuestions.length; i++) {
      final q = mapQuestions[i];
      if (!q.isActive || !q.isAnswerRevealed) continue;
      final qNum = '${i + 1}';

      switch (q) {
        case RadarQuestion r:
          if (showGuides) {
            final color = r.isHit ? Colors.teal : Colors.redAccent;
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
            markers.add(
              _badgeMarker(
                point: _toLatLng(r.center),
                label: 'R$qNum',
                color: color,
              ),
            );
          }
        case ThermometerQuestion t:
          if (showGuides) {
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
                icon: Icons.thermostat,
                tooltip: 'B$qNum · Thermometer (${t.isHotter ? 'Hotter' : 'Colder'})',
                color: Colors.deepOrange.shade700,
              ),
            );
          }
        case MeasuringQuestion m:
          if (showMatchedMeasuring) {
            markers.add(
              _badgeMarker(
                point: _toLatLng(m.seekerPosition),
                label: 'S$qNum',
                color: Colors.indigo,
              ),
            );
            final nearest = m.borderPolygons.isNotEmpty
                ? GeoMath.nearestPointOnPolygonsBoundary(
                    m.seekerPosition,
                    m.borderPolygons,
                  )?.point
                : (m.waterPolylines.isNotEmpty
                    ? GeoMath.nearestPointOnPolylines(
                        m.seekerPosition,
                        m.waterPolylines,
                        closed: false,
                      )?.point
                    : (m.landmarks.isNotEmpty
                        ? _nearestByLocation(
                            m.seekerPosition,
                            m.landmarks,
                            (lm) => lm,
                          )
                        : null));
            if (nearest != null) {
              final resolvedName = widget.controller.resolveLandmarkName(
                m.category,
                nearest,
                fallback: m.categoryDisplay,
              );
              matchedMeasuringPairs.add(
                (seeker: m.seekerPosition, nearest: nearest),
              );
              if (!matchedMeasuringLocations
                  .any((p) => GeoMath.haversineMeters(p, nearest) < 5.0)) {
                matchedMeasuringLocations.add(nearest);
                markers.add(
                  _landmarkPreviewMarker(
                    point: _toLatLng(nearest),
                    name: resolvedName,
                    category: m.category,
                    seekerLoc: m.seekerPosition,
                    hiderLoc: previewHiderLoc,
                  ),
                );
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
        case MatchingQuestion m:
          if (m.isDistrictMatch) {
            if (showGuides) {
              final color = m.isSame ? Colors.teal : Colors.deepPurple;
              markers.add(
                _badgeMarker(
                  point: _toLatLng(m.seekerPosition),
                  label: 'M$qNum',
                  color: color,
                ),
              );
              if (m.districtPolygon.length >= 3) {
                final ring = m.districtPolygon.map(_toLatLng).toList();
                ring.add(ring.first);
                polylines.add(
                  Polyline(
                    points: ring,
                    color: color,
                    strokeWidth: 2.2,
                    pattern: StrokePattern.dashed(segments: const [8, 5]),
                  ),
                );
              }
            }
          } else if (m.isStationNameLength) {
            if (showGuides) {
              final color = m.isSame ? Colors.teal : Colors.deepPurple;
              markers.add(
                _badgeMarker(
                  point: _toLatLng(m.seekerPosition),
                  label: 'M$qNum',
                  color: color,
                ),
              );
              final nearest = m.seekerNearestLandmark;
              if (nearest != null) {
                polylines.add(
                  Polyline(
                    points: [_toLatLng(m.seekerPosition), _toLatLng(nearest)],
                    color: color.shade400,
                    strokeWidth: 2.0,
                    pattern: StrokePattern.dashed(segments: const [8, 5]),
                  ),
                );
              }
            }
          } else if (showMatchedMeasuring) {
            markers.add(
              _badgeMarker(
                point: _toLatLng(m.seekerPosition),
                label: 'M$qNum',
                color: m.isSame ? Colors.teal : Colors.deepPurple,
              ),
            );
            final nearest = m.seekerNearestLandmark;
            if (nearest != null) {
              final resolvedName = widget.controller.resolveLandmarkName(
                m.category,
                nearest,
                fallback: m.categoryDisplay,
              );
              matchedMeasuringPairs.add(
                (seeker: m.seekerPosition, nearest: nearest),
              );
              if (!matchedMeasuringLocations
                  .any((p) => GeoMath.haversineMeters(p, nearest) < 5.0)) {
                matchedMeasuringLocations.add(nearest);
                markers.add(
                  _landmarkPreviewMarker(
                    point: _toLatLng(nearest),
                    name: resolvedName,
                    category: m.category,
                    seekerLoc: m.seekerPosition,
                    hiderLoc: previewHiderLoc,
                  ),
                );
              }
              polylines.add(
                Polyline(
                  points: [_toLatLng(m.seekerPosition), _toLatLng(nearest)],
                  color: (m.isSame ? Colors.teal : Colors.deepPurple).shade400,
                  strokeWidth: 2.0,
                  pattern: StrokePattern.dashed(segments: const [8, 5]),
                ),
              );
            }
          }
        case TentacleQuestion t:
          if (showGuides) {
            final color = t.isInRange ? Colors.teal : Colors.redAccent;
            circles.add(
              CircleMarker(
                point: _toLatLng(t.seekerPosition),
                radius: t.radiusMeters,
                useRadiusInMeter: true,
                color: color.withValues(alpha: 0.05),
                borderColor: color.withValues(alpha: 0.78),
                borderStrokeWidth: 2.0,
              ),
            );
            markers.add(
              _badgeMarker(
                point: _toLatLng(t.seekerPosition),
                label: 'TN$qNum',
                color: color,
              ),
            );
            final matched = t.matchedPlaceLocation;
            if (matched != null) {
              if (!matchedMeasuringLocations
                  .any((p) => GeoMath.haversineMeters(p, matched) < 5.0)) {
                matchedMeasuringLocations.add(matched);
                markers.add(
                  _landmarkPreviewMarker(
                    point: _toLatLng(matched),
                    name: t.matchedPlaceName ?? t.category.label,
                    category: t.category.landmarkCategory,
                    seekerLoc: t.seekerPosition,
                    hiderLoc: previewHiderLoc,
                  ),
                );
              }
              polylines.add(
                Polyline(
                  points: [_toLatLng(t.seekerPosition), _toLatLng(matched)],
                  color: Colors.teal.shade400,
                  strokeWidth: 2.0,
                  pattern: StrokePattern.dashed(segments: const [8, 5]),
                ),
              );
            }
          }
        case PhotoQuestion _:
          // Photo questions are for tracking/timers only and do not draw map overlays.
          break;
      }
    }

    // 6. Draft Question Previews (Radar radius, Thermometer bisector, Landmarks, District, Tentacles)
    final activePreview = widget.controller.activeQuestionPreview;
    final draftRadarCenter = widget.controller.draftRadarCenter;
    final draftRadarRadius = widget.controller.draftRadarRadiusMeters;
    final activeTool = widget.controller.activeTool;
    final isPlacingRadar = activeTool == MapPlacementTool.radarCenter;
    final showRadarPreview = showGuides ||
        isPlacingRadar ||
        activePreview == QuestionMapPreviewType.radar;
    final radarPreviewCenter = draftRadarCenter ??
        (draftRadarRadius != null
            ? (widget.controller.effectiveSeekerGroupLocation ??
                widget.controller.currentLocation)
            : null);

    if (radarPreviewCenter != null) {
      final enabledRadar = game.enabledRadarPresetsMeters;
      final previewRadius = draftRadarRadius ??
          (enabledRadar.isNotEmpty
              ? enabledRadar.first
              : game.size.radarPresetsMeters.first);
      if (previewRadius > 0 && showRadarPreview) {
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
        markers.add(
          _pillLabelMarker(
            point: _toLatLng(radarPreviewCenter),
            label: 'R: ${GeoMath.formatMeters(previewRadius)}',
            color: Colors.teal.shade700,
            yOffset: 26,
          ),
        );
      }
      if (previewHiderLoc != null && previewRadius > 0 && showRadarPreview) {
        final d = GeoMath.haversineMeters(radarPreviewCenter, previewHiderLoc);
        final isHit = d <= previewRadius;
        final lineColor = isHit ? Colors.teal.shade700 : Colors.red.shade700;
        polylines.add(
          Polyline(
            points: [_toLatLng(radarPreviewCenter), _toLatLng(previewHiderLoc)],
            color: lineColor,
            strokeWidth: 2.2,
            pattern: StrokePattern.dashed(segments: const [8, 5]),
          ),
        );
        markers.add(
          _pillLabelMarker(
            point: _midpointLatLng(radarPreviewCenter, previewHiderLoc),
            label: '${GeoMath.formatMeters(d)} (${isHit ? 'IN' : 'OUT'})',
            color: lineColor,
          ),
        );
      }
    }
    if (draftRadarCenter != null && showRadarPreview) {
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
    final showThermoPreview = showGuides ||
        isPlacingThermo ||
        activePreview == QuestionMapPreviewType.thermometer;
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
      if (showThermoPreview) {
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
    if (draftStart != null && showThermoPreview) {
      markers.add(
        _badgeMarker(
          point: _toLatLng(draftStart),
          label: 'A*',
          color: Colors.blue,
        ),
      );
    }
    if (draftEnd != null && showThermoPreview) {
      markers.add(
        _badgeMarker(
          point: _toLatLng(draftEnd),
          label: 'B*',
          color: Colors.deepOrange,
        ),
      );
    }
    if (draftStart != null && draftEnd != null && showThermoPreview) {
      final abDist = GeoMath.haversineMeters(draftStart, draftEnd);
      polylines.add(
        Polyline(
          points: [_toLatLng(draftStart), _toLatLng(draftEnd)],
          color: Colors.deepOrange.shade600,
          strokeWidth: 3.0,
          pattern: StrokePattern.dashed(segments: const [10, 6]),
        ),
      );
      markers.add(
        _pillLabelMarker(
          point: _midpointLatLng(draftStart, draftEnd),
          label: 'A→B ${GeoMath.formatMeters(abDist)}',
          color: Colors.deepOrange.shade700,
        ),
      );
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
      if (bisector.length == 2) {
        polylines.add(
          Polyline(
            points: bisector.map(_toLatLng).toList(),
            color: Colors.amber.shade800,
            strokeWidth: 2.2,
            pattern: StrokePattern.dashed(segments: const [10, 6]),
          ),
        );
      }
      if (previewHiderLoc != null) {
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
    if (measuringSeeker != null &&
        (showMatchedMeasuring ||
            activePreview == QuestionMapPreviewType.measuring ||
            activePreview == QuestionMapPreviewType.matching ||
            activePreview == QuestionMapPreviewType.tentacles)) {
      markers.add(
        _badgeMarker(
          point: _toLatLng(measuringSeeker),
          label: 'S*',
          color: Colors.indigo,
        ),
      );
    }

    final matchedCandidates =
        widget.controller.askedMeasuringCandidateLandmarksForMap;
    final allPreviewLandmarks = widget.controller.previewLandmarksForMap;
    final effectiveSeeker = measuringSeeker ??
        widget.controller.effectiveSeekerGroupLocation ??
        widget.controller.currentLocation;

    bool hasLandmarkMarkerAt(GeoPoint pt) =>
        matchedMeasuringLocations
            .any((p) => GeoMath.haversineMeters(p, pt) < 5.0) ||
        allPreviewLandmarks
            .any((p) => GeoMath.haversineMeters(p.location, pt) < 5.0);

    if (showMatchedMeasuring && matchedCandidates.isNotEmpty) {
      if (effectiveSeeker != null) {
        final nearest = _nearestByLocation(
          effectiveSeeker,
          matchedCandidates,
          (lm) => lm.location,
        );
        final minDist =
            GeoMath.haversineMeters(effectiveSeeker, nearest.location);
        final alreadyMatchedForAsked = matchedMeasuringPairs.any(
          (p) =>
              GeoMath.haversineMeters(p.seeker, effectiveSeeker) < 5.0 &&
              GeoMath.haversineMeters(p.nearest, nearest.location) < 1.0,
        );
        if (!alreadyMatchedForAsked) {
          polylines.add(
            Polyline(
              points: [_toLatLng(effectiveSeeker), _toLatLng(nearest.location)],
              color: Colors.indigo.shade500,
              strokeWidth: 2.0,
              pattern: StrokePattern.dashed(segments: const [8, 5]),
            ),
          );
          markers.add(
            _pillLabelMarker(
              point: _midpointLatLng(effectiveSeeker, nearest.location),
              label: 'S nearest: ${GeoMath.formatMeters(minDist)}',
              color: Colors.indigo.shade700,
            ),
          );
          if (!hasLandmarkMarkerAt(nearest.location)) {
            matchedMeasuringLocations.add(nearest.location);
            markers.add(
              _landmarkPreviewMarker(
                point: _toLatLng(nearest.location),
                name: nearest.name,
                category: nearest.category,
                seekerLoc: effectiveSeeker,
                hiderLoc: previewHiderLoc,
              ),
            );
          }
        }
      }
      if (previewHiderLoc != null) {
        final hNearest = _nearestByLocation(
          previewHiderLoc,
          matchedCandidates,
          (lm) => lm.location,
        );
        final hMin =
            GeoMath.haversineMeters(previewHiderLoc, hNearest.location);
        polylines.add(
          Polyline(
            points: [_toLatLng(previewHiderLoc), _toLatLng(hNearest.location)],
            color: Colors.green.shade600,
            strokeWidth: 2.0,
            pattern: StrokePattern.dashed(segments: const [8, 5]),
          ),
        );
        markers.add(
          _pillLabelMarker(
            point: _midpointLatLng(previewHiderLoc, hNearest.location),
            label: 'H nearest: ${GeoMath.formatMeters(hMin)}',
            color: Colors.green.shade700,
          ),
        );
        if (!hasLandmarkMarkerAt(hNearest.location)) {
          matchedMeasuringLocations.add(hNearest.location);
          markers.add(
            _landmarkPreviewMarker(
              point: _toLatLng(hNearest.location),
              name: hNearest.name,
              category: hNearest.category,
              seekerLoc: effectiveSeeker,
              hiderLoc: previewHiderLoc,
            ),
          );
        }
      }
    }

    for (var i = 0; i < allPreviewLandmarks.length; i++) {
      final lm = allPreviewLandmarks[i];
      if (matchedMeasuringLocations
          .any((p) => GeoMath.haversineMeters(p, lm.location) < 5.0)) {
        continue;
      }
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

    // Active question map previews (Measuring border/water/nearest, Matching District/Transit, Tentacles)
    if (activePreview == QuestionMapPreviewType.measuring &&
        effectiveSeeker != null) {
      final mCat = widget.controller.previewLandmarkCategory;
      if (mCat == MeasuringCategory.border &&
          game.effectiveRegionPolygons.isNotEmpty) {
        final nearest = GeoMath.nearestPointOnPolygonsBoundary(
          effectiveSeeker,
          game.effectiveRegionPolygons,
        );
        if (nearest != null) {
          polylines.add(
            Polyline(
              points: [_toLatLng(effectiveSeeker), _toLatLng(nearest.point)],
              color: Colors.indigo.shade600,
              strokeWidth: 2.2,
              pattern: StrokePattern.dashed(segments: const [8, 5]),
            ),
          );
          markers.add(
            _pillLabelMarker(
              point: _midpointLatLng(effectiveSeeker, nearest.point),
              label: 'Border: ${GeoMath.formatMeters(nearest.distanceMeters)}',
              color: Colors.indigo.shade700,
            ),
          );
        }
      } else if (mCat == MeasuringCategory.coastlineOrWater) {
        for (final line in game.allWaterPolylines) {
          if (line.length < 2) continue;
          polylines.add(
            Polyline(
              points: line.map(_toLatLng).toList(),
              color: Colors.blue.shade600.withValues(alpha: 0.78),
              strokeWidth: 2.5,
            ),
          );
        }
        final nearest = GeoMath.nearestPointOnPolylines(
          effectiveSeeker,
          game.allWaterPolylines,
          closed: false,
        );
        if (nearest != null) {
          polylines.add(
            Polyline(
              points: [_toLatLng(effectiveSeeker), _toLatLng(nearest.point)],
              color: Colors.blue.shade700,
              strokeWidth: 2.2,
              pattern: StrokePattern.dashed(segments: const [8, 5]),
            ),
          );
          markers.add(
            _pillLabelMarker(
              point: _midpointLatLng(effectiveSeeker, nearest.point),
              label: 'Water: ${GeoMath.formatMeters(nearest.distanceMeters)}',
              color: Colors.blue.shade800,
            ),
          );
        }
      } else if (mCat == MeasuringCategory.seaLevel && game.hasElevationGrid) {
        final elev = game.elevationGrid!.sampleMeters(effectiveSeeker);
        if (elev != null) {
          markers.add(
            _pillLabelMarker(
              point: _toLatLng(effectiveSeeker),
              label: 'Elevation: ~${elev.round()} m',
              color: Colors.teal.shade800,
              yOffset: 26,
            ),
          );
        }
      } else if (allPreviewLandmarks.isNotEmpty) {
        _addLandmarkClosestDistancePreview(
          seeker: effectiveSeeker,
          landmarks: allPreviewLandmarks,
          polylines: polylines,
          circles: circles,
          markers: markers,
        );
      }
    }

    final previewDistrict = widget.controller.draftPreviewDistrict ??
        ((activePreview == QuestionMapPreviewType.matching &&
                widget.controller.draftMatchingMode ==
                    MatchingPreviewMode.district &&
                effectiveSeeker != null)
            ? widget.controller.findDistrictForPoint(effectiveSeeker)
            : null);
    if (previewDistrict != null && previewDistrict.points.length >= 3) {
      polygons.add(
        Polygon(
          points: previewDistrict.points.map(_toLatLng).toList(),
          color: Colors.indigo.withValues(alpha: 0.14),
          borderColor: Colors.indigo.shade700,
          borderStrokeWidth: 2.5,
        ),
      );
      final ring = previewDistrict.points.map(_toLatLng).toList()
        ..add(_toLatLng(previewDistrict.points.first));
      polylines.add(
        Polyline(
          points: ring,
          color: Colors.indigo.shade700,
          strokeWidth: 2.5,
          pattern: StrokePattern.dashed(segments: const [8, 5]),
        ),
      );
      final labelLoc = effectiveSeeker ??
          GeoPoint(
            previewDistrict.points
                    .map((p) => p.latitude)
                    .reduce((a, b) => a + b) /
                previewDistrict.points.length,
            previewDistrict.points
                    .map((p) => p.longitude)
                    .reduce((a, b) => a + b) /
                previewDistrict.points.length,
          );
      markers.add(
        _pillLabelMarker(
          point: _toLatLng(labelLoc),
          label: 'District: ${previewDistrict.name}',
          color: Colors.indigo.shade700,
          yOffset: 26,
        ),
      );
    }

    if (activePreview == QuestionMapPreviewType.matching &&
        effectiveSeeker != null) {
      final mode = widget.controller.draftMatchingMode;
      if (mode == MatchingPreviewMode.transitStationNameLength) {
        final nearest = widget.controller.findNearestStation(effectiveSeeker);
        if (nearest != null) {
          final len = MatchingQuestion.stationNameLength(nearest.name);
          polylines.add(
            Polyline(
              points: [_toLatLng(effectiveSeeker), _toLatLng(nearest.location)],
              color: Colors.indigo.shade500,
              strokeWidth: 2.2,
              pattern: StrokePattern.dashed(segments: const [8, 5]),
            ),
          );
          markers.add(
            _pillLabelMarker(
              point: _midpointLatLng(effectiveSeeker, nearest.location),
              label: '${nearest.name} ($len)',
              color: Colors.indigo.shade700,
            ),
          );
        }
      } else if ((mode == MatchingPreviewMode.transitAirport ||
              mode == MatchingPreviewMode.landmarks) &&
          allPreviewLandmarks.isNotEmpty) {
        _addLandmarkClosestDistancePreview(
          seeker: effectiveSeeker,
          landmarks: allPreviewLandmarks,
          polylines: polylines,
          circles: circles,
          markers: markers,
        );
      }
    }

    final previewTentacle = widget.controller.draftPreviewTentacleCategory;
    if (previewTentacle != null && effectiveSeeker != null) {
      circles.add(
        CircleMarker(
          point: _toLatLng(effectiveSeeker),
          radius: previewTentacle.radiusMeters,
          useRadiusInMeter: true,
          color: Colors.teal.withValues(alpha: 0.08),
          borderColor: Colors.teal.shade700,
          borderStrokeWidth: 2.2,
        ),
      );
      markers.add(
        _pillLabelMarker(
          point: _toLatLng(effectiveSeeker),
          label:
              '${previewTentacle.label}: ${GeoMath.formatMeters(previewTentacle.radiusMeters)}',
          color: Colors.teal.shade700,
          yOffset: 26,
        ),
      );
    }

    // 6.5 Train Stations in Region / Custom List
    final hidingStation = (game.role == PlayerRole.hider ||
            widget.controller.debugRevealHiderToSeeker)
        ? game.hidingStation
        : null;
    if (game.showStationsOnMap) {
      final hasArea = game.hasGameArea;
      final zoneRadius = game.effectiveHidingZoneRadiusMeters;
      for (final station in game.activeStations) {
        final isValid = widget.controller.isStationInValidRegion(station);
        final isCustom = station.source == StationSource.custom;
        final isHidingZone = hidingStation != null &&
            GeoMath.haversineMeters(station.location, hidingStation) < 1.0;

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
            width: isHidingZone ? 32 : 28,
            height: isHidingZone ? 32 : 28,
            child: GestureDetector(
              onTap: () => showStationDetailSheet(
                context,
                widget.controller,
                station,
              ),
              child: Tooltip(
                message: station.name,
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: markerColor,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: isHidingZone
                          ? Colors.blue.shade600
                          : (isCustom ? Colors.amber.shade200 : Colors.white),
                      width: isHidingZone ? 3.2 : 1.8,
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

    // 7. Hiding Zone Blue Outline Circle (no overlapping badge blocking station taps)
    if (hidingStation != null) {
      final radius = game.effectiveHidingZoneRadiusMeters;
      circles.add(
        CircleMarker(
          point: _toLatLng(hidingStation),
          radius: radius,
          useRadiusInMeter: true,
          color: Colors.blue.withValues(alpha: 0.08),
          borderColor: Colors.blue.shade700,
          borderStrokeWidth: 2.5,
        ),
      );
    }

    // 7.5 Lobby Team Group Pins (Seeker Group & conditional Hider Group).
    // Only pins that are visible are rendered, so only those are tappable.
    if (game.lobby.enabled) {
      final seekerGps = game.lobby.seekerGroupGps;
      if (seekerGps != null) {
        markers.add(
          _badgeMarker(
            point: _toLatLng(seekerGps.location),
            label: 'SG',
            color: Colors.blue.shade800,
            onTap: () => _onGpsPinTap(
              seekerGps.location,
              title: _pinTitle(seekerGps, PlayerRole.seeker),
              accent: Colors.blue.shade800,
            ),
          ),
        );
      }
      final hiderGps = game.lobby.hiderGroupGps;
      if (widget.controller.shouldShowHiderGroupPinOnMap && hiderGps != null) {
        markers.add(
          _badgeMarker(
            point: _toLatLng(hiderGps.location),
            label: 'HG',
            color: Colors.green.shade700,
            onTap: () => _onGpsPinTap(
              hiderGps.location,
              title: _pinTitle(hiderGps, PlayerRole.hider),
              accent: Colors.green.shade700,
            ),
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
          width: 44,
          height: 44,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _onGpsPinTap(
              widget.controller.currentLocation!,
              title:
                  'Your Position (${widget.controller.activeGame.role.label})',
              accent: isMock ? Colors.amber.shade800 : Colors.blue.shade700,
            ),
            child: Center(
              child: Container(
                width: 24,
                height: 24,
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

  /// Draws the dashed line from [seeker] to the closest landmark plus a circle
  /// of that distance around every landmark in [landmarks] (shared by Measure
  /// and Matching Landmarks previews).
  void _addLandmarkClosestDistancePreview({
    required GeoPoint seeker,
    required List<({GeoPoint location, String name, MeasuringCategory category})>
        landmarks,
    required List<Polyline> polylines,
    required List<CircleMarker> circles,
    required List<Marker> markers,
  }) {
    final nearest = _nearestByLocation(
      seeker,
      landmarks,
      (lm) => lm.location,
    );
    final minDist = GeoMath.haversineMeters(seeker, nearest.location);
    if (minDist > 0) {
      for (final lm in landmarks) {
        circles.add(
          CircleMarker(
            point: _toLatLng(lm.location),
            radius: minDist,
            useRadiusInMeter: true,
            color: Colors.indigo.withValues(alpha: 0.06),
            borderColor: Colors.indigo.shade400.withValues(alpha: 0.78),
            borderStrokeWidth: 1.5,
          ),
        );
      }
    }
    polylines.add(
      Polyline(
        points: [_toLatLng(seeker), _toLatLng(nearest.location)],
        color: Colors.indigo.shade500,
        strokeWidth: 2.2,
        pattern: StrokePattern.dashed(segments: const [8, 5]),
      ),
    );
    markers.add(
      _pillLabelMarker(
        point: _midpointLatLng(seeker, nearest.location),
        label: 'Nearest: ${GeoMath.formatMeters(minDist)}',
        color: Colors.indigo.shade700,
      ),
    );
  }

  T _nearestByLocation<T>(
    GeoPoint origin,
    Iterable<T> items,
    GeoPoint Function(T item) locationOf,
  ) {
    final iterator = items.iterator;
    iterator.moveNext();
    var nearest = iterator.current;
    var minDist = GeoMath.haversineMeters(origin, locationOf(nearest));
    while (iterator.moveNext()) {
      final candidate = iterator.current;
      final d = GeoMath.haversineMeters(origin, locationOf(candidate));
      if (d < minDist) {
        minDist = d;
        nearest = candidate;
      }
    }
    return nearest;
  }

  IconData _landmarkCategoryIcon(MeasuringCategory category) => switch (category) {
        MeasuringCategory.hospital => Icons.local_hospital,
        MeasuringCategory.commercialAirport => Icons.flight,
        MeasuringCategory.highSpeedTrainLine => Icons.directions_railway,
        MeasuringCategory.railStation => Icons.train,
        MeasuringCategory.border => Icons.flag,
        MeasuringCategory.coastlineOrWater => Icons.water,
        MeasuringCategory.seaLevel => Icons.waves,
        MeasuringCategory.mountainOrPeak => Icons.terrain,
        MeasuringCategory.park => Icons.park,
        MeasuringCategory.museum => Icons.museum,
        MeasuringCategory.library => Icons.local_library,
        MeasuringCategory.movieTheater => Icons.movie,
        MeasuringCategory.zoo => Icons.pets,
        MeasuringCategory.aquarium => Icons.water,
        MeasuringCategory.amusementPark => Icons.attractions,
        MeasuringCategory.custom => Icons.place,
      };

  Marker _landmarkPreviewMarker({
    required LatLng point,
    required String name,
    required MeasuringCategory category,
    GeoPoint? seekerLoc,
    GeoPoint? hiderLoc,
  }) {
    final geo = GeoPoint(point.latitude, point.longitude);
    final icon = _landmarkCategoryIcon(category);
    return Marker(
      point: point,
      width: 148,
      height: 48,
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
    String? label,
    IconData? icon,
    String? tooltip,
    required Color color,
    VoidCallback? onTap,
  }) {
    final badge = Container(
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
      child: icon != null
          ? Icon(icon, color: Colors.white, size: 17)
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label ?? '',
                  maxLines: 1,
                  softWrap: false,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
    );
    return Marker(
      point: point,
      width: 34,
      height: 34,
      child: onTap != null
          ? GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: badge,
            )
          : (tooltip != null ? Tooltip(message: tooltip, child: badge) : badge),
    );
  }

  /// Title for a team pin: `[Name] ([Role])`.
  String _pinTitle(GroupGpsReading reading, PlayerRole role) {
    final name = reading.updatedBy.trim();
    return '${name.isEmpty ? '${role.label} Group' : name} (${role.label})';
  }

  /// Opens the info popup for a GPS pin. While a placement tool is active the
  /// tap is treated like a normal map tap instead.
  void _onGpsPinTap(
    GeoPoint position, {
    required String title,
    required Color accent,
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

            // OpenStreetMap attribution chip
            if (widget.mapBuilder == null)
              Positioned(
                bottom: hideBottomPanel ? 8 : 82,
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

            // Terrain layer switcher (hidden during map preview & when only Standard exists)
            if (widget.controller.availableTerrainLayers.length > 1 &&
                !hideLayersButton)
              Positioned(
                bottom: hideBottomPanel ? 34 : 108,
                right: 12,
                child: _TerrainLayerButton(
                  selected: widget.controller.terrainLayer,
                  layers: widget.controller.availableTerrainLayers,
                  onSelected: widget.controller.setTerrainLayer,
                ),
              ),
            if (showSeaLevelOverlay)
              Positioned(
                // Seekers have the question panel at the bottom, so lift the
                // legend above it (including the same safe-area inset the
                // panel adds); other roles & preview mode keep it at the bottom edge.
                bottom: hideBottomPanel
                    ? 8
                    : 104 + MediaQuery.paddingOf(context).bottom,
                // The question panel is a Card (default 4 px margin) placed
                // 12 px from the edge, so its visible edge is at 16 px (plus
                // the safe-area inset it sits in). Match that to stay aligned.
                left: 16 +
                    (hideBottomPanel ? 0 : MediaQuery.paddingOf(context).left),
                child: IgnorePointer(
                  child: SeaLevelLegend(grid: game.elevationGrid!),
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
                    activeQuestionCount: widget.controller
                        .effectiveQuestionsForMap
                        .where((q) => q.isActive && q.isAnswerRevealed)
                        .length,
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
                  ),
                  if ((widget.controller.isQuestionWaitActive ||
                          widget.controller.hasQuestionHeldForGps) &&
                      tool == MapPlacementTool.none) ...[
                    const SizedBox(height: 6),
                    _QuestionWaitBanner(
                      controller: widget.controller,
                    ),
                  ],
                  if (tool == MapPlacementTool.none && isPreviewing) ...[
                    const SizedBox(height: 8),
                    _QuestionPreviewBanner(
                      previewType: activePreview,
                      controller: widget.controller,
                      onGoBack: () => _reopenFromPreview(activePreview),
                    ),
                  ],
                  if (tool != MapPlacementTool.none) ...[
                    const SizedBox(height: 8),
                    _PlacementBanner(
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

            // Bottom Action Bar (Seekers only; hidden in preview & Draw Game Area)
            if (!hideBottomPanel)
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
                          if (game.hasAnyEnabledQuestion(QuestionType.radar))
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
                          if (game.hasAnyEnabledQuestion(
                            QuestionType.thermometer,
                          ))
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
                          if (game.hasAnyEnabledQuestion(
                            QuestionType.measuring,
                          ))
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
                          if (game.hasAnyEnabledQuestion(QuestionType.matching))
                            Expanded(
                              child: _ActionButton(
                                icon: Icons.compare_arrows,
                                label: 'Matching',
                                onPressed: () => showMatchingSheet(
                                  context,
                                  widget.controller,
                                ),
                              ),
                            ),
                          if (game.hasAnyEnabledQuestion(
                            QuestionType.tentacles,
                          ))
                            Expanded(
                              child: _ActionButton(
                                icon: Icons.hub,
                                label: 'Tentacles',
                                onPressed: () => showTentaclesSheet(
                                  context,
                                  widget.controller,
                                ),
                              ),
                            ),
                          if (game.hasAnyEnabledQuestion(
                            QuestionType.photo,
                          ))
                            Expanded(
                              child: _ActionButton(
                                icon: Icons.photo_camera,
                                label: 'Photo',
                                onPressed: () => showPhotoSheet(
                                  context,
                                  widget.controller,
                                ),
                              ),
                            ),
                          if (game.enabledQuestionCount == 0)
                            const Expanded(
                              child: Padding(
                                padding: EdgeInsets.symmetric(vertical: 8),
                                child: Text(
                                  'No questions enabled for this game.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(fontSize: 12),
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
        );
      },
    );
  }
}

/// Compact floating button that opens the terrain layer menu.
class _TerrainLayerButton extends StatelessWidget {
  const _TerrainLayerButton({
    required this.selected,
    required this.layers,
    required this.onSelected,
  });

  final MapTerrainLayer selected;
  final List<MapTerrainLayer> layers;
  final ValueChanged<MapTerrainLayer> onSelected;

  @override
  Widget build(BuildContext context) {
    return Material(
      elevation: 4,
      shape: const CircleBorder(),
      color: Theme.of(context).colorScheme.surface,
      child: PopupMenuButton<MapTerrainLayer>(
        tooltip: 'Terrain layers',
        initialValue: selected,
        onSelected: onSelected,
        icon: Icon(
          Icons.layers,
          color: selected == MapTerrainLayer.standard
              ? null
              : Colors.teal.shade700,
        ),
        itemBuilder: (context) => [
          for (final layer in layers)
            CheckedPopupMenuItem<MapTerrainLayer>(
              value: layer,
              checked: layer == selected,
              child: Text(layer.label),
            ),
        ],
      ),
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
    required this.mapRotationDegrees,
    required this.onResetNorth,
    required this.onCenterGps,
    required this.useMockGps,
    required this.isLocating,
    required this.mockGpsLocation,
    required this.mockGpsExpanded,
    required this.onToggleMockGpsExpanded,
    required this.onTapMapToMoveMock,
  });

  final bool gameAreaDefined;
  final RegionAnalysis analysis;
  final int activeQuestionCount;
  final int totalStationCount;
  final int validStationCount;
  final bool isFetchingStations;
  final double mapRotationDegrees;
  final VoidCallback onResetNorth;
  final VoidCallback onCenterGps;
  final bool useMockGps;
  final bool isLocating;
  final GeoPoint mockGpsLocation;
  final bool mockGpsExpanded;
  final VoidCallback onToggleMockGpsExpanded;
  final VoidCallback onTapMapToMoveMock;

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
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          gameAreaDefined
                              ? '${analysis.remainingAreaSqKm.toStringAsFixed(1)} km² area left (${analysis.remainingPercent.toStringAsFixed(1)}%)'
                              : 'No Game Area Set',
                          maxLines: 1,
                          softWrap: false,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        gameAreaDefined
                            ? '$activeQuestionCount filters$stationSummary'
                            : 'Configure region in Game Setup$stationSummary',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'Point North',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(
                    width: 36,
                    height: 36,
                  ),
                  padding: EdgeInsets.zero,
                  onPressed: onResetNorth,
                  icon: Transform.rotate(
                    angle: mapRotationDegrees * math.pi / 180.0,
                    child: _NorthCompassIcon(
                      ringColor: mapRotationDegrees.abs() > 0.5
                          ? const Color(0xFF0F766E)
                          : theme.colorScheme.onSurfaceVariant,
                      southColor: theme.colorScheme.onSurfaceVariant
                          .withValues(alpha: 0.45),
                    ),
                  ),
                ),
                if (!useMockGps)
                  IconButton(
                    tooltip: 'Center on GPS',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints.tightFor(
                      width: 36,
                      height: 36,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: isLocating ? null : onCenterGps,
                    icon: isLocating
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.my_location),
                  ),
                if (useMockGps)
                  IconButton(
                    tooltip: 'Mock GPS Controls',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints.tightFor(
                      width: 36,
                      height: 36,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: onToggleMockGpsExpanded,
                    icon: Icon(
                      Icons.bug_report,
                      color: mockGpsExpanded
                          ? Colors.amber.shade900
                          : Colors.amber.shade700,
                    ),
                    style: mockGpsExpanded
                        ? IconButton.styleFrom(
                            backgroundColor:
                                Colors.amber.withValues(alpha: 0.22),
                          )
                        : null,
                  ),
              ],
            ),
            if (useMockGps && mockGpsExpanded) ...[
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.amber.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.bug_report,
                          size: 16,
                          color: Colors.amber.shade900,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Mock GPS: ${mockGpsLocation.latitude.toStringAsFixed(4)}, ${mockGpsLocation.longitude.toStringAsFixed(4)}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: Colors.amber.shade900,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _HudPillButton(
                            icon: Icons.my_location,
                            label: 'Center Map',
                            onPressed: onCenterGps,
                          ),
                          const SizedBox(width: 6),
                          _HudPillButton(
                            icon: Icons.touch_app,
                            label: 'Tap Map',
                            onPressed: onTapMapToMoveMock,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _NorthCompassIcon extends StatelessWidget {
  const _NorthCompassIcon({
    required this.ringColor,
    required this.southColor,
  });

  final Color ringColor;
  final Color southColor;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size.square(22),
      painter: _NorthCompassPainter(
        ringColor: ringColor,
        southColor: southColor,
      ),
    );
  }
}

class _NorthCompassPainter extends CustomPainter {
  const _NorthCompassPainter({
    required this.ringColor,
    required this.southColor,
  });

  final Color ringColor;
  final Color southColor;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final radius = size.shortestSide / 2 - 1.2;

    final ringPaint = Paint()
      ..color = ringColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    canvas.drawCircle(Offset(cx, cy), radius, ringPaint);

    final needleHalfWidth = radius * 0.30;
    final needleTip = radius * 0.72;

    // North (top) half of needle in red
    final northPath = Path()
      ..moveTo(cx, cy - needleTip)
      ..lineTo(cx + needleHalfWidth, cy)
      ..lineTo(cx - needleHalfWidth, cy)
      ..close();
    canvas.drawPath(
      northPath,
      Paint()
        ..color = Colors.red.shade600
        ..style = PaintingStyle.fill,
    );

    // South (bottom) half of needle in muted tone
    final southPath = Path()
      ..moveTo(cx, cy + needleTip)
      ..lineTo(cx + needleHalfWidth, cy)
      ..lineTo(cx - needleHalfWidth, cy)
      ..close();
    canvas.drawPath(
      southPath,
      Paint()
        ..color = southColor
        ..style = PaintingStyle.fill,
    );
  }

  @override
  bool shouldRepaint(covariant _NorthCompassPainter oldDelegate) =>
      oldDelegate.ringColor != ringColor ||
      oldDelegate.southColor != southColor;
}

class _HudPillButton extends StatelessWidget {
  const _HudPillButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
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
  }
}

class _QuestionPreviewBanner extends StatelessWidget {
  const _QuestionPreviewBanner({
    required this.previewType,
    required this.controller,
    required this.onGoBack,
  });

  final QuestionMapPreviewType previewType;
  final GameController controller;
  final VoidCallback onGoBack;

  String _title() {
    switch (previewType) {
      case QuestionMapPreviewType.radar:
        final r = controller.draftRadarRadiusMeters;
        return r != null && r > 0
            ? 'Previewing Radar (${GeoMath.formatMeters(r)})'
            : 'Previewing Radar';
      case QuestionMapPreviewType.thermometer:
        final d = controller.draftThermoTargetMeters;
        return d != null && d > 0
            ? 'Previewing Thermo (${GeoMath.formatMeters(d)})'
            : 'Previewing Thermo';
      case QuestionMapPreviewType.measuring:
        final cat = controller.previewLandmarkCategory;
        return cat != null
            ? 'Previewing Measure: ${cat.label}'
            : 'Previewing Measure';
      case QuestionMapPreviewType.matching:
        final mode = controller.draftMatchingMode;
        if (mode == MatchingPreviewMode.district) {
          final d = controller.draftPreviewDistrict;
          return d != null
              ? 'Previewing Matching: ${d.name}'
              : 'Previewing Matching: District';
        }
        if (mode == MatchingPreviewMode.transitStationNameLength) {
          return 'Previewing Matching: Station Name Length';
        }
        if (mode == MatchingPreviewMode.transitAirport) {
          return 'Previewing Matching: Commercial Airport';
        }
        final cat = controller.draftMatchingLandmarkCategory;
        return cat != null
            ? 'Previewing Matching: ${cat.label}'
            : 'Previewing Matching';
      case QuestionMapPreviewType.tentacles:
        final cat = controller.draftPreviewTentacleCategory;
        return cat != null
            ? 'Previewing Tentacles: ${cat.label}'
            : 'Previewing Tentacles';
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      color: cs.primaryContainer,
      elevation: 4,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          children: [
            Icon(
              Icons.visibility_outlined,
              size: 18,
              color: cs.onPrimaryContainer,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _title(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: cs.onPrimaryContainer,
                    ),
              ),
            ),
            const SizedBox(width: 4),
            IconButton.filledTonal(
              tooltip: 'Return',
              visualDensity: VisualDensity.compact,
              onPressed: onGoBack,
              icon: const Icon(Icons.arrow_back, size: 18),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlacementBanner extends StatelessWidget {
  const _PlacementBanner({
    required this.tool,
    required this.controller,
    required this.onReopenRadar,
    required this.onReopenMeasuring,
    required this.onReopenSeekerTarget,
    required this.onReopenThermo,
    required this.onReopenStations,
    required this.onGameAreaSaved,
  });

  final MapPlacementTool tool;
  final GameController controller;
  final VoidCallback onReopenRadar;
  final VoidCallback onReopenMeasuring;
  final VoidCallback onReopenSeekerTarget;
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
                if (tool == MapPlacementTool.radarCenter)
                  IconButton.filledTonal(
                    tooltip: 'Return',
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      controller.setActiveTool(MapPlacementTool.none);
                      onReopenRadar();
                    },
                    icon: const Icon(Icons.arrow_back, size: 18),
                  )
                else if (tool == MapPlacementTool.thermometerStart ||
                    tool == MapPlacementTool.thermometerEnd)
                  IconButton.filledTonal(
                    tooltip: 'Return',
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      controller.setActiveTool(MapPlacementTool.none);
                      onReopenThermo();
                    },
                    icon: const Icon(Icons.arrow_back, size: 18),
                  )
                else if (tool == MapPlacementTool.measuringSeeker)
                  IconButton.filledTonal(
                    tooltip: 'Return',
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      controller.setActiveTool(MapPlacementTool.none);
                      onReopenSeekerTarget();
                    },
                    icon: const Icon(Icons.arrow_back, size: 18),
                  )
                else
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
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 22),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                style: Theme.of(context).textTheme.labelSmall,
                maxLines: 1,
                softWrap: false,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuestionWaitBanner extends StatelessWidget {
  const _QuestionWaitBanner({
    required this.controller,
  });

  final GameController controller;

  @override
  Widget build(BuildContext context) {
    final secs = controller.questionWaitRemainingSeconds;
    final mins = (secs ~/ 60).toString().padLeft(2, '0');
    final rem = (secs % 60).toString().padLeft(2, '0');
    final canReveal = controller.activeGame.role == PlayerRole.hider;
    final pendingQuestion = controller.activeGame.questions
        .where((q) => q.isWaitingForAnswer)
        .firstOrNull;
    final isPhotoWait = pendingQuestion is PhotoQuestion;
    final isHeldForGpsOnly =
        secs <= 0 && controller.hasQuestionHeldForGps;

    return Card(
      color: Colors.amber.shade100,
      elevation: 3,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Row(
          children: [
            Icon(
              isHeldForGpsOnly
                  ? Icons.gps_off
                  : (isPhotoWait ? Icons.photo_camera : Icons.hourglass_top),
              size: 18,
              color: Colors.amber.shade900,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                isHeldForGpsOnly
                    ? 'Question held — waiting for Hider GPS'
                    : (isPhotoWait
                        ? 'Photo timer: $mins:$rem'
                        : 'Waiting for answer: $mins:$rem'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Colors.amber.shade900,
                ),
              ),
            ),
            if (canReveal && controller.hasPendingQuestionAnswer)
              TextButton(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () {
                  if (pendingQuestion != null) {
                    showHiderQuestionPopup(
                      context,
                      controller,
                      pendingQuestion,
                    );
                  } else {
                    controller.revealPendingQuestionAnswersNow();
                  }
                },
                child: const Text(
                  'Answer',
                  maxLines: 1,
                  softWrap: false,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
