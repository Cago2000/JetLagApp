import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:material_ui/material_ui.dart';

import '../geometry/map_geometry_engine.dart';
import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../models/lobby_models.dart' show GroupGpsReading;
import '../models/question_models.dart';
import '../models/station_models.dart';
import '../state/game_controller.dart';
import 'station_sheet.dart';
import 'ui_kit.dart';

typedef MapOverlayBundle = ({
  List<Polygon> polygons,
  List<Polyline> polylines,
  List<CircleMarker> circles,
  List<Marker> markers,
});

typedef LandmarkCandidate = ({
  GeoPoint location,
  String name,
  MeasuringCategory category,
});

const _multiCityPalette = <Color>[
  Color(0xFF0D9488),
  Color(0xFF2563EB),
  Color(0xFFD97706),
  Color(0xFF7C3AED),
  Color(0xFFDB2777),
  Color(0xFF0891B2),
  Color(0xFF4F46E5),
  Color(0xFF65A30D),
];

/// Returns the distinct overlay color assigned to the [index]-th city.
Color cityColorForIndex(int index) =>
    _multiCityPalette[index % _multiCityPalette.length];

/// Returns the city color matching [point] when multiple cities are selected,
/// or null when only one (or zero) city is active.
Color? cityColorForPoint(GeoPoint point, List<SelectedRegion> regions) {
  if (regions.length <= 1) return null;
  for (var i = 0; i < regions.length; i++) {
    final ring = regions[i].points;
    if (ring.length >= 3 && MapGeometryEngine.isPointInRing(point, ring)) {
      return cityColorForIndex(i);
    }
  }
  var bestIdx = -1;
  var bestDist = double.infinity;
  for (var i = 0; i < regions.length; i++) {
    for (final v in regions[i].points) {
      final d = GeoMath.haversineMeters(point, v);
      if (d < bestDist) {
        bestDist = d;
        bestIdx = i;
      }
    }
  }
  return bestIdx >= 0 ? cityColorForIndex(bestIdx) : null;
}

/// Returns the single-region border color for the active theme.
Color singleCityBorderColor({required bool isJetLagTheme}) =>
    isJetLagTheme ? JetLagPalette.navy : Colors.teal.shade700;

/// Builds closed per-city border polylines when multiple cities are active.
List<Polyline> buildMultiCityBorderPolylines(List<SelectedRegion> regions) {
  if (regions.length <= 1) return const [];
  final polylines = <Polyline>[];
  for (var i = 0; i < regions.length; i++) {
    final region = regions[i];
    if (region.points.length < 3) continue;
    final cityColor = cityColorForIndex(i);
    final ringPts = region.points.map(_toLatLng).toList();
    ringPts.add(ringPts.first);
    polylines.add(
      Polyline(
        points: ringPts,
        color: cityColor.withValues(alpha: 0.92),
        strokeWidth: 2.8,
      ),
    );
  }
  return polylines;
}

/// Returns the marker color for [station], using per-city colors when multiple
/// cities are loaded.
Color stationPinColor(
  TrainStation station,
  List<SelectedRegion> selectedRegions,
) =>
    cityColorForPoint(station.location, selectedRegions) ??
    (station.source == StationSource.custom
        ? Colors.deepPurple.shade600
        : Colors.teal.shade700);

LatLng _toLatLng(GeoPoint p) => LatLng(p.latitude, p.longitude);

LatLng _midpointLatLng(GeoPoint a, GeoPoint b) => LatLng(
      (a.latitude + b.latitude) / 2.0,
      (a.longitude + b.longitude) / 2.0,
    );

/// Builds all map polygons, polylines, circles, and interactive markers for the
/// current [controller] snapshot.
MapOverlayBundle buildMapOverlays({
  required BuildContext context,
  required GameController controller,
  required void Function(
    GeoPoint pos, {
    required String title,
    required Color accent,
    DateTime? updatedAt,
    DateTime? Function()? updatedAtProvider,
  }) onGpsPinTap,
  required void Function(String message) onShowMessage,
}) {
  final polygons = <Polygon>[];
  final polylines = <Polyline>[];
  final circles = <CircleMarker>[];
  final markers = <Marker>[];

  final game = controller.activeGame;
  final analysis = controller.analysis;
  final tool = controller.activeTool;

  _addRegionAndDraftAreaOverlays(
    game: game,
    analysis: analysis,
    tool: tool,
    isJetLagTheme: controller.themeMode == AppThemeMode.jetLag,
    draftAreaPoints: controller.draftAreaPoints,
    polygons: polygons,
    polylines: polylines,
    markers: markers,
  );

  final previewHiderLoc = controller.shouldShowHiderGroupPinOnMap
      ? controller.effectiveHiderGroupLocation
      : null;
  final showMatchedMeasuring = controller.showQuestionIcons;
  final showGuides = controller.showQuestionLines;
  final matchedPairs = <({GeoPoint seeker, GeoPoint nearest})>[];
  final matchedLocations = <GeoPoint>[];

  _addActiveQuestionOverlays(
    controller: controller,
    game: game,
    showGuides: showGuides,
    showMatchedMeasuring: showMatchedMeasuring,
    previewHiderLoc: previewHiderLoc,
    matchedPairs: matchedPairs,
    matchedLocations: matchedLocations,
    polylines: polylines,
    circles: circles,
    markers: markers,
    onShowMessage: onShowMessage,
  );

  _addDraftAndPreviewOverlays(
    controller: controller,
    game: game,
    showGuides: showGuides,
    showMatchedMeasuring: showMatchedMeasuring,
    previewHiderLoc: previewHiderLoc,
    matchedPairs: matchedPairs,
    matchedLocations: matchedLocations,
    polygons: polygons,
    polylines: polylines,
    circles: circles,
    markers: markers,
    onShowMessage: onShowMessage,
  );

  _addStationAndHidingZoneOverlays(
    context: context,
    controller: controller,
    game: game,
    circles: circles,
    markers: markers,
  );

  _addGpsAndTeamOverlays(
    controller: controller,
    game: game,
    markers: markers,
    onGpsPinTap: onGpsPinTap,
  );

  return (
    polygons: polygons,
    polylines: polylines,
    circles: circles,
    markers: markers,
  );
}

void _addRegionAndDraftAreaOverlays({
  required JetLagGame game,
  required RegionAnalysis analysis,
  required MapPlacementTool tool,
  required bool isJetLagTheme,
  required List<GeoPoint> draftAreaPoints,
  required List<Polygon> polygons,
  required List<Polyline> polylines,
  required List<Marker> markers,
}) {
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

  final hasMultipleCities = game.selectedRegions.length > 1;
  for (final poly in analysis.validPolygons) {
    polygons.add(
      Polygon(
        points: poly.outer.map(_toLatLng).toList(),
        holePointsList:
            poly.holes.map((ring) => ring.map(_toLatLng).toList()).toList(),
        color: Colors.teal.withValues(alpha: 0.06),
        borderColor: hasMultipleCities
            ? Colors.transparent
            : singleCityBorderColor(isJetLagTheme: isJetLagTheme),
        borderStrokeWidth: hasMultipleCities ? 0 : 3.0,
      ),
    );
  }

  if (hasMultipleCities) {
    polylines.addAll(buildMultiCityBorderPolylines(game.selectedRegions));
  }

  if (tool == MapPlacementTool.drawGameArea) {
    if (draftAreaPoints.length >= 3) {
      polygons.add(
        Polygon(
          points: draftAreaPoints.map(_toLatLng).toList(),
          color: Colors.amber.withValues(alpha: 0.16),
          borderColor: Colors.amber.shade800,
          borderStrokeWidth: 3.0,
        ),
      );
    } else if (draftAreaPoints.length == 2) {
      polylines.add(
        Polyline(
          points: draftAreaPoints.map(_toLatLng).toList(),
          color: Colors.amber.shade800,
          strokeWidth: 3.0,
        ),
      );
    }
    for (var i = 0; i < draftAreaPoints.length; i++) {
      markers.add(
        _badgeMarker(
          point: _toLatLng(draftAreaPoints[i]),
          label: '${i + 1}',
          color: Colors.amber.shade800,
        ),
      );
    }
  }
}

void _addActiveQuestionOverlays({
  required GameController controller,
  required JetLagGame game,
  required bool showGuides,
  required bool showMatchedMeasuring,
  required GeoPoint? previewHiderLoc,
  required List<({GeoPoint seeker, GeoPoint nearest})> matchedPairs,
  required List<GeoPoint> matchedLocations,
  required List<Polyline> polylines,
  required List<CircleMarker> circles,
  required List<Marker> markers,
  required void Function(String message) onShowMessage,
}) {
  final mapQuestions = controller.effectiveQuestionsForMap;
  for (var i = 0; i < mapQuestions.length; i++) {
    final q = mapQuestions[i];
    if (!q.isActive || !q.isAnswerRevealed) continue;
    final qNum = '${i + 1}';

    switch (q) {
      case RadarQuestion r:
        if (!showGuides) break;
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
          _badgeMarker(point: _toLatLng(r.center), label: 'R$qNum', color: color),
        );
      case ThermometerQuestion t:
        if (!showGuides) break;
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
        if (bisector.length >= 2) {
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
            tooltip:
                'B$qNum · Thermometer (${t.isHotter ? 'Hotter' : 'Colder'})',
            color: Colors.deepOrange.shade700,
          ),
        );
      case MeasuringQuestion m:
        if (!showMatchedMeasuring) break;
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
          matchedPairs.add((seeker: m.seekerPosition, nearest: nearest));
          _addMatchedLandmarkOverlay(
            seeker: m.seekerPosition,
            target: nearest,
            name: controller.resolveLandmarkName(
              m.category,
              nearest,
              fallback: m.categoryDisplay,
            ),
            category: m.category,
            lineColor: Colors.deepPurple.shade400,
            previewHiderLoc: previewHiderLoc,
            matchedLocations: matchedLocations,
            polylines: polylines,
            markers: markers,
            onShowMessage: onShowMessage,
          );
        }
      case MatchingQuestion m:
        if (m.isAdministrativeBoundaryMatch) {
          if (!showGuides) break;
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
        } else if (m.isStationNameLength) {
          if (!showGuides) break;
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
        } else if (showMatchedMeasuring) {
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
            matchedPairs.add((seeker: m.seekerPosition, nearest: nearest));
            _addMatchedLandmarkOverlay(
              seeker: m.seekerPosition,
              target: nearest,
              name: controller.resolveLandmarkName(
                m.category,
                nearest,
                fallback: m.categoryDisplay,
              ),
              category: m.category,
              lineColor: color.shade400,
              previewHiderLoc: previewHiderLoc,
              matchedLocations: matchedLocations,
              polylines: polylines,
              markers: markers,
              onShowMessage: onShowMessage,
            );
          }
        }
      case TentacleQuestion t:
        if (!showGuides) break;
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
          _addMatchedLandmarkOverlay(
            seeker: t.seekerPosition,
            target: matched,
            name: t.matchedPlaceName ?? t.category.label,
            category: t.category.landmarkCategory,
            lineColor: Colors.teal.shade400,
            previewHiderLoc: previewHiderLoc,
            matchedLocations: matchedLocations,
            polylines: polylines,
            markers: markers,
            onShowMessage: onShowMessage,
          );
        }
      case PhotoQuestion _:
        break;
    }
  }
}

void _addMatchedLandmarkOverlay({
  required GeoPoint seeker,
  required GeoPoint target,
  required String name,
  required MeasuringCategory category,
  required Color lineColor,
  required GeoPoint? previewHiderLoc,
  required List<GeoPoint> matchedLocations,
  required List<Polyline> polylines,
  required List<Marker> markers,
  required void Function(String message) onShowMessage,
}) {
  if (!matchedLocations.any((p) => GeoMath.haversineMeters(p, target) < 5.0)) {
    matchedLocations.add(target);
    markers.add(
      _landmarkPreviewMarker(
        point: _toLatLng(target),
        name: name,
        category: category,
        seekerLoc: seeker,
        hiderLoc: previewHiderLoc,
        onShowMessage: onShowMessage,
      ),
    );
  }
  polylines.add(
    Polyline(
      points: [_toLatLng(seeker), _toLatLng(target)],
      color: lineColor,
      strokeWidth: 2.0,
      pattern: StrokePattern.dashed(segments: const [8, 5]),
    ),
  );
}

void _addDraftAndPreviewOverlays({
  required GameController controller,
  required JetLagGame game,
  required bool showGuides,
  required bool showMatchedMeasuring,
  required GeoPoint? previewHiderLoc,
  required List<({GeoPoint seeker, GeoPoint nearest})> matchedPairs,
  required List<GeoPoint> matchedLocations,
  required List<Polygon> polygons,
  required List<Polyline> polylines,
  required List<CircleMarker> circles,
  required List<Marker> markers,
  required void Function(String message) onShowMessage,
}) {
  final activePreview = controller.activeQuestionPreview;
  final activeTool = controller.activeTool;

  // Radar draft preview
  final draftRadarCenter = controller.draftRadarCenter;
  final draftRadarEdge = controller.draftRadarEdge;
  final draftRadarRadius = controller.draftRadarRadiusMeters;
  final showRadarPreview = showGuides ||
      activeTool == MapPlacementTool.radarCenter ||
      activeTool == MapPlacementTool.radarEdge ||
      activePreview == QuestionMapPreviewType.radar;
  final radarPreviewCenter = draftRadarCenter ??
      (draftRadarRadius != null
          ? (controller.effectiveSeekerGroupLocation ??
              controller.currentLocation)
          : null);

  if (radarPreviewCenter != null && showRadarPreview) {
    final enabledRadar = game.enabledRadarPresetsMeters;
    final previewRadius = draftRadarRadius ??
        (enabledRadar.isNotEmpty
            ? enabledRadar.first
            : game.size.radarPresetsMeters.first);
    if (previewRadius > 0) {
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
      if (previewHiderLoc != null) {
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
  }
  if (draftRadarCenter != null && showRadarPreview) {
    if (draftRadarEdge != null) {
      polylines.add(
        Polyline(
          points: [_toLatLng(draftRadarCenter), _toLatLng(draftRadarEdge)],
          color: Colors.teal.shade600,
          strokeWidth: 2.0,
          pattern: StrokePattern.dashed(segments: const [6, 4]),
        ),
      );
      markers.add(
        _badgeMarker(
          point: _toLatLng(draftRadarEdge),
          label: 'R2',
          color: Colors.teal.shade700,
        ),
      );
    }
    markers.add(
      _badgeMarker(
        point: _toLatLng(draftRadarCenter),
        label: 'R*',
        color: Colors.teal,
      ),
    );
  }

  // Thermometer draft preview
  final draftStart = controller.draftThermoStart;
  final draftEnd = controller.draftThermoEnd;
  final thermoTarget = controller.draftThermoTargetMeters;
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
  if (showThermoPreview &&
      thermoRangeOrigin != null &&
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
    markers.add(
      _pillLabelMarker(
        point: _toLatLng(GeoMath.destinationPoint(thermoRangeOrigin, thermoTarget, 0)),
        label: 'Min ${GeoMath.formatMeters(thermoTarget)}',
        color: ringColor,
      ),
    );
  }
  if (showThermoPreview && draftStart != null) {
    markers.add(
      _badgeMarker(
        point: _toLatLng(draftStart),
        label: 'A*',
        color: Colors.blue,
      ),
    );
  }
  if (showThermoPreview && draftEnd != null) {
    markers.add(
      _badgeMarker(
        point: _toLatLng(draftEnd),
        label: 'B*',
        color: Colors.deepOrange,
      ),
    );
  }
  if (showThermoPreview && draftStart != null && draftEnd != null) {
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
    if (bisector.length >= 2) {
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

  // Landmarks / Seeker point / Matching / Tentacles previews
  final measuringSeeker = controller.draftMeasuringSeeker;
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

  final matchedCandidates = controller.askedMeasuringCandidateLandmarksForMap;
  final allPreviewLandmarks = controller.previewLandmarksForMap;
  final effectiveSeeker = measuringSeeker ??
      controller.effectiveSeekerGroupLocation ??
      controller.currentLocation;

  bool hasLandmarkMarkerAt(GeoPoint pt) =>
      matchedLocations.any((p) => GeoMath.haversineMeters(p, pt) < 5.0) ||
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
      final alreadyMatched = matchedPairs.any(
        (p) =>
            GeoMath.haversineMeters(p.seeker, effectiveSeeker) < 5.0 &&
            GeoMath.haversineMeters(p.nearest, nearest.location) < 1.0,
      );
      if (!alreadyMatched) {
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
          matchedLocations.add(nearest.location);
          markers.add(
            _landmarkPreviewMarker(
              point: _toLatLng(nearest.location),
              name: nearest.name,
              category: nearest.category,
              seekerLoc: effectiveSeeker,
              hiderLoc: previewHiderLoc,
              onShowMessage: onShowMessage,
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
      final hMin = GeoMath.haversineMeters(previewHiderLoc, hNearest.location);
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
        matchedLocations.add(hNearest.location);
        markers.add(
          _landmarkPreviewMarker(
            point: _toLatLng(hNearest.location),
            name: hNearest.name,
            category: hNearest.category,
            seekerLoc: effectiveSeeker,
            hiderLoc: previewHiderLoc,
            onShowMessage: onShowMessage,
          ),
        );
      }
    }
  }

  for (final lm in allPreviewLandmarks) {
    if (matchedLocations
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
        onShowMessage: onShowMessage,
      ),
    );
  }

  if (activePreview == QuestionMapPreviewType.measuring &&
      effectiveSeeker != null) {
    final mCat = controller.previewLandmarkCategory;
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

  final isCityPreview = controller.draftPreviewCity != null ||
      (controller.draftMatchingMode == MatchingPreviewMode.city &&
          activePreview == QuestionMapPreviewType.matching &&
          effectiveSeeker != null);
  final previewBoundary = controller.draftPreviewCity ??
      controller.draftPreviewDistrict ??
      ((activePreview == QuestionMapPreviewType.matching &&
              effectiveSeeker != null)
          ? (controller.draftMatchingMode == MatchingPreviewMode.city
              ? controller.findCityForPoint(effectiveSeeker)
              : controller.draftMatchingMode == MatchingPreviewMode.district
                  ? controller.findDistrictForPoint(effectiveSeeker)
                  : null)
          : null);
  if (previewBoundary != null && previewBoundary.points.length >= 3) {
    polygons.add(
      Polygon(
        points: previewBoundary.points.map(_toLatLng).toList(),
        color: Colors.indigo.withValues(alpha: 0.14),
        borderColor: Colors.indigo.shade700,
        borderStrokeWidth: 2.5,
      ),
    );
    final ring = previewBoundary.points.map(_toLatLng).toList()
      ..add(_toLatLng(previewBoundary.points.first));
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
          previewBoundary.points.map((p) => p.latitude).reduce((a, b) => a + b) /
              previewBoundary.points.length,
          previewBoundary.points.map((p) => p.longitude).reduce((a, b) => a + b) /
              previewBoundary.points.length,
        );
    markers.add(
      _pillLabelMarker(
        point: _toLatLng(labelLoc),
        label: '${isCityPreview ? 'City' : 'District'}: ${previewBoundary.name}',
        color: Colors.indigo.shade700,
        yOffset: 26,
      ),
    );
  }

  if (activePreview == QuestionMapPreviewType.matching &&
      effectiveSeeker != null) {
    final mode = controller.draftMatchingMode;
    if (mode == MatchingPreviewMode.transitStationNameLength) {
      final nearest = controller.findNearestStation(effectiveSeeker);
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

  final previewTentacle = controller.draftPreviewTentacleCategory;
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
}

void _addStationAndHidingZoneOverlays({
  required BuildContext context,
  required GameController controller,
  required JetLagGame game,
  required List<CircleMarker> circles,
  required List<Marker> markers,
}) {
  final hidingStation =
      (game.role == PlayerRole.hider || controller.debugRevealHiderToSeeker)
          ? game.hidingStation
          : null;
  final endgameStation =
      game.role == PlayerRole.seeker ? game.endgameStation : null;
  if (game.showStationsOnMap) {
    final hasArea = game.hasGameArea;
    final zoneRadius = game.effectiveHidingZoneRadiusMeters;
    for (final station in game.activeStations) {
      final isValid = controller.isStationInValidRegion(station);
      final isCustom = station.source == StationSource.custom;
      final isHidingZone = hidingStation != null &&
          GeoMath.haversineMeters(station.location, hidingStation) < 1.0;
      final isEndgameZone = endgameStation != null &&
          GeoMath.haversineMeters(station.location, endgameStation) < 1.0;
      final cityColor =
          cityColorForPoint(station.location, game.selectedRegions);
      final zoneColor = cityColor ?? Colors.teal;

      if (game.showStationHidingZones && (!hasArea || isValid)) {
        circles.add(
          CircleMarker(
            point: _toLatLng(station.location),
            radius: zoneRadius,
            useRadiusInMeter: true,
            color: zoneColor.withValues(alpha: cityColor != null ? 0.07 : 0.05),
            borderColor:
                zoneColor.withValues(alpha: cityColor != null ? 0.45 : 0.30),
            borderStrokeWidth: 1.0,
          ),
        );
      }

      final activeColor = stationPinColor(station, game.selectedRegions);
      final markerColor = (!hasArea || isValid)
          ? activeColor
          : Colors.grey.shade500.withValues(alpha: 0.72);

      markers.add(
        Marker(
          point: _toLatLng(station.location),
          width: isHidingZone ? 32 : 28,
          height: isHidingZone ? 32 : 28,
          child: GestureDetector(
            onTap: () => showStationDetailSheet(context, controller, station),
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
                        : isEndgameZone
                            ? Colors.deepOrange.shade500
                            : (isCustom ? Colors.amber.shade200 : Colors.white),
                    width: (isHidingZone || isEndgameZone) ? 3.2 : 1.8,
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black26,
                      blurRadius: 2,
                      offset: Offset(0, 1),
                    ),
                  ],
                ),
                child: const Icon(Icons.train, color: Colors.white, size: 15),
              ),
            ),
          ),
        ),
      );
    }
  }

  if (hidingStation != null) {
    circles.add(
      CircleMarker(
        point: _toLatLng(hidingStation),
        radius: game.effectiveHidingZoneRadiusMeters,
        useRadiusInMeter: true,
        color: Colors.blue.withValues(alpha: 0.08),
        borderColor: Colors.blue.shade700,
        borderStrokeWidth: 2.5,
      ),
    );
  }
  if (endgameStation != null) {
    circles.add(
      CircleMarker(
        point: _toLatLng(endgameStation),
        radius: game.effectiveHidingZoneRadiusMeters,
        useRadiusInMeter: true,
        color: Colors.deepOrange.withValues(alpha: 0.08),
        borderColor: Colors.deepOrange.shade600,
        borderStrokeWidth: 2.5,
      ),
    );
  }
}

void _addGpsAndTeamOverlays({
  required GameController controller,
  required JetLagGame game,
  required List<Marker> markers,
  required void Function(
    GeoPoint pos, {
    required String title,
    required Color accent,
    DateTime? updatedAt,
    DateTime? Function()? updatedAtProvider,
  }) onGpsPinTap,
}) {
  String pinTitle(GroupGpsReading reading, PlayerRole role) {
    final name = reading.updatedBy.trim();
    return '${name.isEmpty ? '${role.label} Group' : name} (${role.label})';
  }

  final seekerColor = Colors.blue.shade800;
  final hiderColor = Colors.green.shade700;

  if (game.lobby.enabled) {
    final seekerGps = game.lobby.seekerGroupGps;
    if (seekerGps != null) {
      markers.add(
        _badgeMarker(
          point: _toLatLng(seekerGps.location),
          icon: Icons.search,
          color: seekerColor,
          onTap: () => onGpsPinTap(
            seekerGps.location,
            title: pinTitle(seekerGps, PlayerRole.seeker),
            accent: seekerColor,
            updatedAt: seekerGps.updatedAt,
            updatedAtProvider: () =>
                controller.activeGame.lobby.seekerGroupGps?.updatedAt,
          ),
        ),
      );
    }
    final hiderGps = game.lobby.hiderGroupGps;
    if (controller.shouldShowHiderGroupPinOnMap && hiderGps != null) {
      markers.add(
        _badgeMarker(
          point: _toLatLng(hiderGps.location),
          iconWidget: const _IncognitoPinIcon(),
          color: hiderColor,
          onTap: () => onGpsPinTap(
            hiderGps.location,
            title: pinTitle(hiderGps, PlayerRole.hider),
            accent: hiderColor,
            updatedAt: hiderGps.updatedAt,
            updatedAtProvider: () =>
                controller.activeGame.lobby.hiderGroupGps?.updatedAt,
          ),
        ),
      );
    }
  }

  if (controller.currentLocation != null) {
    final isMock = controller.useMockGps;
    final ownLiveColor = game.role == PlayerRole.hider ? hiderColor : seekerColor;
    final dotColor = isMock ? Colors.amber.shade700 : ownLiveColor;
    final dotAccent = isMock ? Colors.amber.shade800 : ownLiveColor;
    markers.add(
      Marker(
        point: _toLatLng(controller.currentLocation!),
        width: 44,
        height: 44,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onGpsPinTap(
            controller.currentLocation!,
            title: 'Your Position (${controller.activeGame.role.label})',
            accent: dotAccent,
            updatedAt: controller.lastLocationFetchedAt,
            updatedAtProvider: () => controller.lastLocationFetchedAt,
          ),
          child: Center(
            child: Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                color: dotColor,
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
}

void _addLandmarkClosestDistancePreview({
  required GeoPoint seeker,
  required List<LandmarkCandidate> landmarks,
  required List<Polyline> polylines,
  required List<CircleMarker> circles,
  required List<Marker> markers,
}) {
  final nearest = _nearestByLocation(seeker, landmarks, (lm) => lm.location);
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
  required void Function(String message) onShowMessage,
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
        onShowMessage('${category.label}: $name$seekerPart$hiderPart');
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
                border: Border.all(color: Colors.deepPurple.shade400, width: 1),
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
  Widget? iconWidget,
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
    child: iconWidget ??
        (icon != null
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
              )),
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

class _IncognitoPinIcon extends StatelessWidget {
  const _IncognitoPinIcon();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      key: Key('hider_incognito_icon'),
      width: 18,
      height: 18,
      child: CustomPaint(
        painter: _IncognitoPinPainter(),
      ),
    );
  }
}

class _IncognitoPinPainter extends CustomPainter {
  const _IncognitoPinPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 24;
    final sy = size.height / 24;

    final fillPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    final strokePaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.9 * ((sx + sy) / 2);

    // Hat crown
    final crown = Path()
      ..moveTo(6.6 * sx, 11.2 * sy)
      ..lineTo(8.7 * sx, 4.0 * sy)
      ..lineTo(12.0 * sx, 5.2 * sy)
      ..lineTo(15.3 * sx, 4.0 * sy)
      ..lineTo(17.4 * sx, 11.2 * sy)
      ..close();
    canvas.drawPath(crown, fillPaint);

    // Hat brim
    canvas.drawLine(
      Offset(3.2 * sx, 12.0 * sy),
      Offset(20.8 * sx, 12.0 * sy),
      strokePaint,
    );

    // Glasses lenses + bridge
    final lensRadius = 2.6 * ((sx + sy) / 2);
    canvas.drawCircle(Offset(7.8 * sx, 17.0 * sy), lensRadius, strokePaint);
    canvas.drawCircle(Offset(16.2 * sx, 17.0 * sy), lensRadius, strokePaint);
    final bridge = Path()
      ..moveTo(10.3 * sx, 16.5 * sy)
      ..quadraticBezierTo(12.0 * sx, 15.2 * sy, 13.7 * sx, 16.5 * sy);
    canvas.drawPath(bridge, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _IncognitoPinPainter oldDelegate) => false;
}
