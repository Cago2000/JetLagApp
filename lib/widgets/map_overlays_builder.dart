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
import 'fast_map_layers.dart';
import 'station_sheet.dart';
import 'ui_kit.dart';

typedef MapOverlayBundle = ({
  List<Polygon> polygons,
  List<Polyline> polylines,
  List<CircleMarker> circles,
  List<Marker> markers,
  List<FastLandmarkPin> landmarkPins,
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

const _adjacencyToleranceMeters = 650.0;

typedef _GeoBBox = ({
  double minLat,
  double minLng,
  double maxLat,
  double maxLng,
});

final Expando<List<_GeoBBox?>> _regionBBoxCache =
    Expando<List<_GeoBBox?>>('regionBBoxes');

final Expando<List<Color>> _regionColorsCache =
    Expando<List<Color>>('regionColors');

List<_GeoBBox?> _bboxesForRegions(List<SelectedRegion> regions) {
  final cached = _regionBBoxCache[regions];
  if (cached != null && cached.length == regions.length) return cached;
  final boxes = [
    for (final r in regions) MapGeometryEngine.boundingBox(r.points),
  ];
  try {
    _regionBBoxCache[regions] = boxes;
  } catch (_) {
    // Unmodifiable const list fallback
  }
  return boxes;
}

double _pointToSegmentDistSqMeters(
  double px,
  double py,
  double ax,
  double ay,
  double bx,
  double by,
) {
  final dx = bx - ax;
  final dy = by - ay;
  final lenSq = dx * dx + dy * dy;
  if (lenSq <= 1e-12) {
    final ex = px - ax;
    final ey = py - ay;
    return ex * ex + ey * ey;
  }
  final t = (((px - ax) * dx + (py - ay) * dy) / lenSq).clamp(0.0, 1.0);
  final cx = ax + t * dx;
  final cy = ay + t * dy;
  final ex = px - cx;
  final ey = py - cy;
  return ex * ex + ey * ey;
}

double _cross2d(
  double ax,
  double ay,
  double bx,
  double by,
  double cx,
  double cy,
) =>
    (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);

bool _segmentsIntersect2d(
  double ax,
  double ay,
  double bx,
  double by,
  double cx,
  double cy,
  double dx,
  double dy,
) {
  final d1 = _cross2d(cx, cy, dx, dy, ax, ay);
  final d2 = _cross2d(cx, cy, dx, dy, bx, by);
  final d3 = _cross2d(ax, ay, bx, by, cx, cy);
  final d4 = _cross2d(ax, ay, bx, by, dx, dy);
  return ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) &&
      ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0));
}

bool _areRegionsAdjacent(
  List<GeoPoint> ringA,
  _GeoBBox bbA,
  List<GeoPoint> ringB,
  _GeoBBox bbB,
) {
  if (ringA.length < 3 || ringB.length < 3) return false;
  final midLat = (bbA.minLat + bbA.maxLat + bbB.minLat + bbB.maxLat) * 0.25;
  final cosLat = math.cos(midLat * math.pi / 180.0).abs().clamp(0.05, 1.0);
  const metersPerDegLat = 111320.0;
  final metersPerDegLng = metersPerDegLat * cosLat;
  final padLat = _adjacencyToleranceMeters / metersPerDegLat;
  final padLng = _adjacencyToleranceMeters / metersPerDegLng;

  if (bbA.maxLat + padLat < bbB.minLat ||
      bbB.maxLat + padLat < bbA.minLat ||
      bbA.maxLng + padLng < bbB.minLng ||
      bbB.maxLng + padLng < bbA.minLng) {
    return false;
  }

  final bMinLat = bbB.minLat - padLat;
  final bMaxLat = bbB.maxLat + padLat;
  final bMinLng = bbB.minLng - padLng;
  final bMaxLng = bbB.maxLng + padLng;
  final edgesA = <int>[];
  for (var i = 0; i < ringA.length; i++) {
    final p1 = ringA[i];
    final p2 = ringA[(i + 1) % ringA.length];
    if (math.max(p1.latitude, p2.latitude) >= bMinLat &&
        math.min(p1.latitude, p2.latitude) <= bMaxLat &&
        math.max(p1.longitude, p2.longitude) >= bMinLng &&
        math.min(p1.longitude, p2.longitude) <= bMaxLng) {
      edgesA.add(i);
    }
  }

  final aMinLat = bbA.minLat - padLat;
  final aMaxLat = bbA.maxLat + padLat;
  final aMinLng = bbA.minLng - padLng;
  final aMaxLng = bbA.maxLng + padLng;
  final edgesB = <int>[];
  for (var j = 0; j < ringB.length; j++) {
    final p1 = ringB[j];
    final p2 = ringB[(j + 1) % ringB.length];
    if (math.max(p1.latitude, p2.latitude) >= aMinLat &&
        math.min(p1.latitude, p2.latitude) <= aMaxLat &&
        math.max(p1.longitude, p2.longitude) >= aMinLng &&
        math.min(p1.longitude, p2.longitude) <= aMaxLng) {
      edgesB.add(j);
    }
  }

  final refLat = midLat;
  final refLng = (bbA.minLng + bbA.maxLng + bbB.minLng + bbB.maxLng) * 0.25;
  const tolSq = _adjacencyToleranceMeters * _adjacencyToleranceMeters;

  for (final i in edgesA) {
    final a1 = ringA[i];
    final a2 = ringA[(i + 1) % ringA.length];
    final ax1 = (a1.longitude - refLng) * metersPerDegLng;
    final ay1 = (a1.latitude - refLat) * metersPerDegLat;
    final ax2 = (a2.longitude - refLng) * metersPerDegLng;
    final ay2 = (a2.latitude - refLat) * metersPerDegLat;
    final aMinX = math.min(ax1, ax2) - _adjacencyToleranceMeters;
    final aMaxX = math.max(ax1, ax2) + _adjacencyToleranceMeters;
    final aMinY = math.min(ay1, ay2) - _adjacencyToleranceMeters;
    final aMaxY = math.max(ay1, ay2) + _adjacencyToleranceMeters;

    for (final j in edgesB) {
      final b1 = ringB[j];
      final b2 = ringB[(j + 1) % ringB.length];
      final bx1 = (b1.longitude - refLng) * metersPerDegLng;
      final by1 = (b1.latitude - refLat) * metersPerDegLat;
      final bx2 = (b2.longitude - refLng) * metersPerDegLng;
      final by2 = (b2.latitude - refLat) * metersPerDegLat;

      if (math.max(bx1, bx2) < aMinX ||
          math.min(bx1, bx2) > aMaxX ||
          math.max(by1, by2) < aMinY ||
          math.min(by1, by2) > aMaxY) {
        continue;
      }

      if (_segmentsIntersect2d(ax1, ay1, ax2, ay2, bx1, by1, bx2, by2) ||
          _pointToSegmentDistSqMeters(ax1, ay1, bx1, by1, bx2, by2) <= tolSq ||
          _pointToSegmentDistSqMeters(ax2, ay2, bx1, by1, bx2, by2) <= tolSq ||
          _pointToSegmentDistSqMeters(bx1, by1, ax1, ay1, ax2, ay2) <= tolSq ||
          _pointToSegmentDistSqMeters(bx2, by2, ax1, ay1, ax2, ay2) <= tolSq) {
        return true;
      }
    }
  }

  // Enclave / full containment check (one city completely inside another).
  return MapGeometryEngine.isPointInRing(ringA.first, ringB) ||
      MapGeometryEngine.isPointInRing(ringB.first, ringA);
}

int _tryRecolorSingleNeighbor(
  int node,
  int numColors,
  List<List<int>> adj,
  List<int> colorOf,
  List<int> usedCount,
  List<int> neighborColorMask,
  List<int> saturation,
) {
  final colorHolder = List<int>.filled(numColors, -1);
  final colorHolderCount = List<int>.filled(numColors, 0);
  for (final nb in adj[node]) {
    final c = colorOf[nb];
    if (c >= 0) {
      colorHolder[c] = nb;
      colorHolderCount[c]++;
    }
  }
  for (var c = 0; c < numColors; c++) {
    if (colorHolderCount[c] != 1) continue;
    final w = colorHolder[c];
    for (var alt = 0; alt < numColors; alt++) {
      if (alt == c) continue;
      if ((neighborColorMask[w] & (1 << alt)) != 0) continue;
      usedCount[c]--;
      usedCount[alt]++;
      colorOf[w] = alt;
      for (final u in adj[w]) {
        var mask = 0;
        var sat = 0;
        for (final nb in adj[u]) {
          final nc = colorOf[nb];
          if (nc >= 0) {
            final bit = 1 << nc;
            if ((mask & bit) == 0) {
              mask |= bit;
              sat++;
            }
          }
        }
        neighborColorMask[u] = mask;
        saturation[u] = sat;
      }
      return c;
    }
  }
  return -1;
}

({List<int> colors, int conflicts}) _dsaturColor(
  List<List<int>> adj,
  int numColors, {
  required bool preferLeastUsed,
}) {
  final n = adj.length;
  final colorOf = List<int>.filled(n, -1);
  final usedCount = List<int>.filled(numColors, 0);
  final neighborColorMask = List<int>.filled(n, 0);
  final saturation = List<int>.filled(n, 0);
  var conflicts = 0;

  for (var step = 0; step < n; step++) {
    var best = -1;
    var bestSat = -1;
    var bestDeg = -1;
    for (var u = 0; u < n; u++) {
      if (colorOf[u] >= 0) continue;
      final sat = saturation[u];
      final deg = adj[u].length;
      if (best < 0 ||
          sat > bestSat ||
          (sat == bestSat && deg > bestDeg)) {
        best = u;
        bestSat = sat;
        bestDeg = deg;
      }
    }

    var chosen = -1;
    var bestStarved = 1 << 30;
    var bestMetric = 1 << 30;
    final mask = neighborColorMask[best];

    for (var c = 0; c < numColors; c++) {
      if ((mask & (1 << c)) != 0) continue;
      var starved = 0;
      final cBit = 1 << c;
      for (final nb in adj[best]) {
        if (colorOf[nb] < 0 &&
            saturation[nb] == numColors - 1 &&
            (neighborColorMask[nb] & cBit) == 0) {
          starved++;
        }
      }
      final metric = preferLeastUsed ? usedCount[c] : c;
      if (chosen < 0 ||
          starved < bestStarved ||
          (starved == bestStarved && metric < bestMetric)) {
        chosen = c;
        bestStarved = starved;
        bestMetric = metric;
      }
    }

    if (chosen < 0) {
      chosen = _tryRecolorSingleNeighbor(
        best,
        numColors,
        adj,
        colorOf,
        usedCount,
        neighborColorMask,
        saturation,
      );
    }

    if (chosen < 0) {
      conflicts++;
      var minConf = 1 << 30;
      for (var c = 0; c < numColors; c++) {
        var conf = 0;
        for (final nb in adj[best]) {
          if (colorOf[nb] == c) conf++;
        }
        if (chosen < 0 || conf < minConf) {
          chosen = c;
          minConf = conf;
        }
      }
    }

    colorOf[best] = chosen;
    usedCount[chosen]++;
    final chosenBit = 1 << chosen;
    for (final nb in adj[best]) {
      if ((neighborColorMask[nb] & chosenBit) == 0) {
        neighborColorMask[nb] |= chosenBit;
        saturation[nb]++;
      }
    }
  }

  return (colors: colorOf, conflicts: conflicts);
}

final List<List<Color>> _multiCityPalettePrefixes = List.unmodifiable([
  for (var len = 0; len <= _multiCityPalette.length; len++)
    List<Color>.unmodifiable(_multiCityPalette.take(len)),
]);

/// Assigns a palette color to each region in [regions] so that adjacent or
/// overlapping cities do not share the same color.
List<Color> cityColorsForRegions(List<SelectedRegion> regions) {
  final n = regions.length;
  if (n <= _multiCityPalette.length) {
    return _multiCityPalettePrefixes[n];
  }
  final cached = _regionColorsCache[regions];
  if (cached != null && cached.length == n) return cached;

  final bboxes = _bboxesForRegions(regions);
  final adj = List<List<int>>.generate(n, (_) => <int>[], growable: false);
  for (var i = 0; i < n; i++) {
    final bbI = bboxes[i];
    if (bbI == null) continue;
    final ringI = regions[i].points;
    for (var j = i + 1; j < n; j++) {
      final bbJ = bboxes[j];
      if (bbJ == null) continue;
      if (_areRegionsAdjacent(ringI, bbI, regions[j].points, bbJ)) {
        adj[i].add(j);
        adj[j].add(i);
      }
    }
  }

  final k = _multiCityPalette.length;
  var result = _dsaturColor(adj, k, preferLeastUsed: true);
  if (result.conflicts > 0) {
    final compact = _dsaturColor(adj, k, preferLeastUsed: false);
    if (compact.conflicts <= result.conflicts) {
      result = compact;
    }
  }

  final colors = List<Color>.generate(
    n,
    (i) => _multiCityPalette[result.colors[i]],
    growable: false,
  );
  try {
    _regionColorsCache[regions] = colors;
  } catch (_) {
    // Unmodifiable const list fallback
  }
  return colors;
}

/// Returns the city color matching [point] when multiple cities are selected,
/// or null when only one (or zero) city is active.
Color? cityColorForPoint(GeoPoint point, List<SelectedRegion> regions) {
  if (regions.length <= 1) return null;
  final bboxes = _bboxesForRegions(regions);
  final colors = cityColorsForRegions(regions);
  for (var i = 0; i < regions.length; i++) {
    final bb = bboxes[i];
    if (bb != null &&
        (point.latitude < bb.minLat ||
            point.latitude > bb.maxLat ||
            point.longitude < bb.minLng ||
            point.longitude > bb.maxLng)) {
      continue;
    }
    final ring = regions[i].points;
    if (ring.length >= 3 && MapGeometryEngine.isPointInRing(point, ring)) {
      return colors[i];
    }
  }
  // Fallback for points slightly outside simplified boundaries: pick nearest city bbox center/vertex.
  var bestIdx = -1;
  var bestDistSq = double.infinity;
  for (var i = 0; i < regions.length; i++) {
    final bb = bboxes[i];
    if (bb != null) {
      final dLat = point.latitude < bb.minLat
          ? bb.minLat - point.latitude
          : (point.latitude > bb.maxLat ? point.latitude - bb.maxLat : 0.0);
      final dLng = point.longitude < bb.minLng
          ? bb.minLng - point.longitude
          : (point.longitude > bb.maxLng ? point.longitude - bb.maxLng : 0.0);
      final bbDistSq = dLat * dLat + dLng * dLng;
      if (bbDistSq > bestDistSq) continue;
    }
    for (final v in regions[i].points) {
      final dLat = point.latitude - v.latitude;
      final dLng = point.longitude - v.longitude;
      final dSq = dLat * dLat + dLng * dLng;
      if (dSq < bestDistSq) {
        bestDistSq = dSq;
        bestIdx = i;
      }
    }
  }
  return bestIdx >= 0 ? colors[bestIdx] : null;
}

/// Returns the single-region border color for the active theme.
Color singleCityBorderColor({required bool isJetLagTheme}) =>
    isJetLagTheme ? JetLagPalette.navy : Colors.teal.shade700;

/// Builds subtle per-city tinted fill polygons when multiple cities are active.
List<Polygon> buildMultiCityFillPolygons(
  List<SelectedRegion> regions, {
  double alpha = 0.09,
}) {
  if (regions.length <= 1) return const [];
  final colors = cityColorsForRegions(regions);
  final out = <Polygon>[];
  for (var i = 0; i < regions.length; i++) {
    final region = regions[i];
    if (region.points.length < 3) continue;
    final cityColor = colors[i];
    out.add(
      Polygon(
        points: region.points.map(_toLatLng).toList(),
        color: cityColor.withValues(alpha: alpha),
        borderColor: Colors.transparent,
        borderStrokeWidth: 0,
      ),
    );
  }
  return out;
}

/// Builds closed per-city border polylines when multiple cities are active.
List<Polyline> buildMultiCityBorderPolylines(List<SelectedRegion> regions) {
  if (regions.length <= 1) return const [];
  final colors = cityColorsForRegions(regions);
  final polylines = <Polyline>[];
  for (var i = 0; i < regions.length; i++) {
    final region = regions[i];
    if (region.points.length < 3) continue;
    final cityColor = colors[i];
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
///
/// When [includeRegionPolygonsAndBorders] is `false`, static multi-city fills,
/// outside mask, eliminated polygons, and city borders are omitted (rendered
/// instead by [FastRegionOverlayLayer]). When [includeStationOverlays] is
/// `false`, per-station pins and station hiding-zone circles are omitted
/// (rendered instead by [FastStationsLayer]).
MapOverlayBundle buildMapOverlays({
  required BuildContext context,
  required GameController controller,
  required void Function(
    GeoPoint pos, {
    GeoPoint? Function()? positionProvider,
    required String title,
    required Color accent,
    DateTime? updatedAt,
    DateTime? Function()? updatedAtProvider,
    bool isOwnPosition,
    PlayerRole? pinRole,
  }) onGpsPinTap,
  required void Function(String message) onShowMessage,
  void Function(
    TrackedQuestion question,
    int questionNumber,
    GeoPoint pinPosition, {
    String? pinPointLabel,
  })? onQuestionPinTap,
  bool includeRegionPolygonsAndBorders = true,
  bool includeStationOverlays = true,
  bool includeLandmarkMarkers = true,
  bool includeGpsMarkers = true,
}) {
  final polygons = <Polygon>[];
  final polylines = <Polyline>[];
  final circles = <CircleMarker>[];
  final markers = <Marker>[];
  final landmarkPins = <FastLandmarkPin>[];
  final fastLandmarkOut = includeLandmarkMarkers ? null : landmarkPins;

  final game = controller.activeGame;
  final analysis = controller.analysis;
  final tool = controller.activeTool;

  final hideRegionFill = game.hasElevationGrid &&
      (controller.terrainLayer == MapTerrainLayer.seaLevel ||
          (controller.activeQuestionPreview ==
                  QuestionMapPreviewType.measuring &&
              controller.previewLandmarkCategory ==
                  MeasuringCategory.seaLevel));

  _addRegionAndDraftAreaOverlays(
    game: game,
    analysis: analysis,
    tool: tool,
    isJetLagTheme: controller.themeMode == AppThemeMode.jetLag,
    hideRegionFill: hideRegionFill,
    draftAreaPoints: controller.draftAreaPoints,
    includeRegionPolygonsAndBorders: includeRegionPolygonsAndBorders,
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
    fastLandmarkPins: fastLandmarkOut,
    onShowMessage: onShowMessage,
    onQuestionPinTap: onQuestionPinTap,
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
    fastLandmarkPins: fastLandmarkOut,
    onShowMessage: onShowMessage,
  );

  _addStationAndHidingZoneOverlays(
    context: context,
    controller: controller,
    game: game,
    includeStationOverlays: includeStationOverlays,
    circles: circles,
    markers: markers,
  );

  if (includeGpsMarkers) {
    _addGpsAndTeamOverlays(
      controller: controller,
      game: game,
      markers: markers,
      onGpsPinTap: onGpsPinTap,
    );
  }

  return (
    polygons: polygons,
    polylines: polylines,
    circles: circles,
    markers: markers,
    landmarkPins: landmarkPins,
  );
}

/// Builds only the 1–3 live GPS / team pins so [MapTrackerTab] can update GPS
/// positions via `gpsPinListenable` without rebuilding heavy question overlays.
List<Marker> buildGpsPinMarkers({
  required GameController controller,
  required void Function(
    GeoPoint pos, {
    GeoPoint? Function()? positionProvider,
    required String title,
    required Color accent,
    DateTime? updatedAt,
    DateTime? Function()? updatedAtProvider,
    bool isOwnPosition,
    PlayerRole? pinRole,
  }) onGpsPinTap,
}) {
  final markers = <Marker>[];
  _addGpsAndTeamOverlays(
    controller: controller,
    game: controller.activeGame,
    markers: markers,
    onGpsPinTap: onGpsPinTap,
  );
  return markers;
}

void _addRegionAndDraftAreaOverlays({
  required JetLagGame game,
  required RegionAnalysis analysis,
  required MapPlacementTool tool,
  required bool isJetLagTheme,
  required bool hideRegionFill,
  required List<GeoPoint> draftAreaPoints,
  required bool includeRegionPolygonsAndBorders,
  required List<Polygon> polygons,
  required List<Polyline> polylines,
  required List<Marker> markers,
}) {
  if (includeRegionPolygonsAndBorders) {
    final cityRegions = game.effectiveCityRegions;
    final hasMultipleCities = cityRegions.length > 1;
    if (hasMultipleCities && !hideRegionFill) {
      polygons.addAll(buildMultiCityFillPolygons(cityRegions, alpha: 0.08));
    }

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
          color: hideRegionFill
              ? Colors.transparent
              : Colors.red.withValues(alpha: 0.32),
          borderColor: Colors.red.shade700.withValues(
            alpha: hideRegionFill ? 0.90 : 0.75,
          ),
          borderStrokeWidth: hideRegionFill ? 1.8 : 1.2,
        ),
      );
    }

    if (!hasMultipleCities) {
      for (final poly in analysis.validPolygons) {
        polygons.add(
          Polygon(
            points: poly.outer.map(_toLatLng).toList(),
            holePointsList:
                poly.holes.map((ring) => ring.map(_toLatLng).toList()).toList(),
            color: hideRegionFill
                ? Colors.transparent
                : Colors.teal.withValues(alpha: 0.06),
            borderColor: singleCityBorderColor(isJetLagTheme: isJetLagTheme),
            borderStrokeWidth: 3.0,
          ),
        );
      }
    }

    if (hasMultipleCities) {
      polylines.addAll(buildMultiCityBorderPolylines(cityRegions));
    }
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

final Expando<({GeoPoint? point})> _measuringNearestPointCache =
    Expando<({GeoPoint? point})>('measuringNearestPoint');

GeoPoint? _nearestPointForMeasuringQuestion(MeasuringQuestion m) {
  final cached = _measuringNearestPointCache[m];
  if (cached != null) return cached.point;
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
  try {
    _measuringNearestPointCache[m] = (point: nearest);
  } catch (_) {}
  return nearest;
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
  List<FastLandmarkPin>? fastLandmarkPins,
  required void Function(String message) onShowMessage,
  void Function(
    TrackedQuestion question,
    int questionNumber,
    GeoPoint pinPosition, {
    String? pinPointLabel,
  })? onQuestionPinTap,
}) {
  final mapQuestions = controller.effectiveQuestionsForMap;
  var thermoCount = 0;
  for (var i = 0; i < mapQuestions.length; i++) {
    final q = mapQuestions[i];
    if (q is ThermometerQuestion && !q.isVetoed && !q.isRandomizedReplaced) {
      thermoCount++;
    }
    final isHiderPhotoSpot = q is PhotoQuestion &&
        q.hasRandomLocationRoll &&
        !q.isVetoed &&
        !q.isRandomizedReplaced &&
        (game.role == PlayerRole.hider || controller.debugRevealHiderToSeeker);
    if (!q.isActive || (!q.isAnswerRevealed && !isHiderPhotoSpot)) continue;
    final questionNumber = i + 1;
    final qNum = '$questionNumber';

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
          _questionBadgeMarker(
            point: _toLatLng(r.center),
            icon: Icons.radar,
            number: qNum,
            color: color,
            tooltip: '#$qNum · ${r.popupTitle}',
            markerKey: Key('map_q_badge_${r.id}'),
            onTap: onQuestionPinTap == null
                ? null
                : () => onQuestionPinTap(r, questionNumber, r.center),
          ),
        );
      case ThermometerQuestion t:
        if (!showGuides) break;
        final lineColor = t.isHotter ? Colors.deepOrange : Colors.blue;
        polylines.add(
          Polyline(
            points: [_toLatLng(t.start), _toLatLng(t.end)],
            color: lineColor,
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
        final thermoNum = '$thermoCount';
        markers.add(
          _thermometerBadgeMarker(
            point: _toLatLng(t.start),
            letter: 'A',
            number: thermoNum,
            tooltip: '$qNum# Thermometer $thermoNum Start (A)',
            color: Colors.blue.shade700,
            markerKey: Key('map_q_badge_a_${t.id}'),
            onTap: onQuestionPinTap == null
                ? null
                : () => onQuestionPinTap(
                      t,
                      questionNumber,
                      t.start,
                      pinPointLabel: 'Start Point (A)',
                    ),
          ),
        );
        markers.add(
          _thermometerBadgeMarker(
            point: _toLatLng(t.end),
            letter: 'B',
            number: thermoNum,
            tooltip:
                '$qNum# Thermometer $thermoNum (${t.isHotter ? 'Hotter' : 'Colder'})',
            color: Colors.deepOrange.shade700,
            markerKey: Key('map_q_badge_b_${t.id}'),
            onTap: onQuestionPinTap == null
                ? null
                : () => onQuestionPinTap(
                      t,
                      questionNumber,
                      t.end,
                      pinPointLabel: 'End Point (B)',
                    ),
          ),
        );
      case MeasuringQuestion m:
        if (!showMatchedMeasuring) break;
        markers.add(
          _questionBadgeMarker(
            point: _toLatLng(m.seekerPosition),
            icon: Icons.straighten,
            number: qNum,
            color: Colors.indigo,
            tooltip: '#$qNum · ${m.popupTitle}',
            markerKey: Key('map_q_badge_${m.id}'),
            onTap: onQuestionPinTap == null
                ? null
                : () => onQuestionPinTap(m, questionNumber, m.seekerPosition),
          ),
        );
        final nearest = _nearestPointForMeasuringQuestion(m);
        if (nearest != null) {
          matchedPairs.add((seeker: m.seekerPosition, nearest: nearest));
          _addMatchedLandmarkOverlay(
            game: game,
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
            fastLandmarkPins: fastLandmarkPins,
            onShowMessage: onShowMessage,
          );
        }
      case MatchingQuestion m:
        if (m.isAdministrativeBoundaryMatch) {
          if (!showGuides) break;
          final color = m.isSame ? Colors.teal : Colors.deepPurple;
          markers.add(
            _questionBadgeMarker(
              point: _toLatLng(m.seekerPosition),
              icon: Icons.compare_arrows,
              number: qNum,
              color: color,
              tooltip: '#$qNum · ${m.popupTitle}',
              markerKey: Key('map_q_badge_${m.id}'),
              onTap: onQuestionPinTap == null
                  ? null
                  : () => onQuestionPinTap(m, questionNumber, m.seekerPosition),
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
            _questionBadgeMarker(
              point: _toLatLng(m.seekerPosition),
              icon: Icons.compare_arrows,
              number: qNum,
              color: color,
              tooltip: '#$qNum · ${m.popupTitle}',
              markerKey: Key('map_q_badge_${m.id}'),
              onTap: onQuestionPinTap == null
                  ? null
                  : () => onQuestionPinTap(m, questionNumber, m.seekerPosition),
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
            _questionBadgeMarker(
              point: _toLatLng(m.seekerPosition),
              icon: Icons.compare_arrows,
              number: qNum,
              color: color,
              tooltip: '#$qNum · ${m.popupTitle}',
              markerKey: Key('map_q_badge_${m.id}'),
              onTap: onQuestionPinTap == null
                  ? null
                  : () => onQuestionPinTap(m, questionNumber, m.seekerPosition),
            ),
          );
          final nearest = m.seekerNearestLandmark;
          if (nearest != null) {
            matchedPairs.add((seeker: m.seekerPosition, nearest: nearest));
            _addMatchedLandmarkOverlay(
              game: game,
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
              fastLandmarkPins: fastLandmarkPins,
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
          _questionBadgeMarker(
            point: _toLatLng(t.seekerPosition),
            icon: Icons.hub,
            number: qNum,
            color: color,
            tooltip: '#$qNum · ${t.popupTitle}',
            markerKey: Key('map_q_badge_${t.id}'),
            onTap: onQuestionPinTap == null
                ? null
                : () => onQuestionPinTap(t, questionNumber, t.seekerPosition),
          ),
        );
        final matched = t.matchedPlaceLocation;
        if (matched != null) {
          _addMatchedLandmarkOverlay(
            game: game,
            seeker: t.seekerPosition,
            target: matched,
            name: t.matchedPlaceName ?? t.category.label,
            category: t.category.landmarkCategory,
            lineColor: Colors.teal.shade400,
            previewHiderLoc: previewHiderLoc,
            matchedLocations: matchedLocations,
            polylines: polylines,
            markers: markers,
            fastLandmarkPins: fastLandmarkPins,
            onShowMessage: onShowMessage,
          );
        }
      case PhotoQuestion p:
        if (!isHiderPhotoSpot) break;
        final origin = game.hidingStation;
        final target = p.randomLocationTargetPoint(origin);
        if (origin == null || target == null) break;
        final pinColor = p.isWaitingForAnswer
            ? Colors.deepOrange.shade700
            : (p.isAnswered ? Colors.teal.shade700 : Colors.blueGrey.shade600);
        polylines.add(
          Polyline(
            points: [_toLatLng(origin), _toLatLng(target)],
            color: pinColor.withValues(alpha: 0.85),
            strokeWidth: 2.0,
            pattern: StrokePattern.dashed(segments: const [6, 5]),
          ),
        );
        markers.add(
          _questionBadgeMarker(
            point: _toLatLng(target),
            icon: Icons.photo_camera,
            number: qNum,
            color: pinColor,
            tooltip: '#$qNum · ${p.title}',
            markerKey: Key('map_q_badge_${p.id}'),
            onTap: onQuestionPinTap == null
                ? null
                : () => onQuestionPinTap(
                      p,
                      questionNumber,
                      target,
                      pinPointLabel: 'Photo Spot',
                    ),
          ),
        );
        markers.add(
          _stationNameTagMarker(
            point: _toLatLng(target),
            label: 'Face ${p.photoDirection!.shortLabel}',
            color: pinColor,
          ),
        );
    }
  }
}

final Expando<Map<int, List<GeoPoint>>> _stationSpatialGridCache =
    Expando<Map<int, List<GeoPoint>>>('stationSpatialGrid');

const double _stationGridCellDeg = 0.002; // ~220 m lat / ~140 m lng

int _stationGridKey(int row, int col) => (row * 73856093) ^ (col * 19349663);

Map<int, List<GeoPoint>> _stationSpatialGridFor(List<TrainStation> stations) {
  final cached = _stationSpatialGridCache[stations];
  if (cached != null) return cached;
  final grid = <int, List<GeoPoint>>{};
  for (final s in stations) {
    final r = (s.location.latitude / _stationGridCellDeg).floor();
    final c = (s.location.longitude / _stationGridCellDeg).floor();
    grid.putIfAbsent(_stationGridKey(r, c), () => <GeoPoint>[]).add(s.location);
  }
  _stationSpatialGridCache[stations] = grid;
  return grid;
}

bool _shouldSuppressRailLandmarkMarker(
  JetLagGame game,
  MeasuringCategory category,
  GeoPoint target,
) {
  if (category != MeasuringCategory.railStation || !game.showStationsOnMap) {
    return false;
  }
  final stations = game.activeStations;
  if (stations.isEmpty) return false;
  final grid = _stationSpatialGridFor(stations);
  final lat = target.latitude;
  final lng = target.longitude;
  final baseRow = (lat / _stationGridCellDeg).floor();
  final baseCol = (lng / _stationGridCellDeg).floor();
  for (var dr = -1; dr <= 1; dr++) {
    for (var dc = -1; dc <= 1; dc++) {
      final bucket = grid[_stationGridKey(baseRow + dr, baseCol + dc)];
      if (bucket == null) continue;
      for (final loc in bucket) {
        if ((loc.latitude - lat).abs() < 0.0003 &&
            (loc.longitude - lng).abs() < 0.0006 &&
            GeoMath.haversineMeters(loc, target) < 25.0) {
          return true;
        }
      }
    }
  }
  return false;
}

void _addLandmarkOverlayPin({
  required GeoPoint location,
  required String name,
  required MeasuringCategory category,
  required GeoPoint? seekerLoc,
  required GeoPoint? hiderLoc,
  bool compact = false,
  required List<Marker> markers,
  List<FastLandmarkPin>? fastLandmarkPins,
  required void Function(String message) onShowMessage,
}) {
  if (fastLandmarkPins != null) {
    fastLandmarkPins.add(
      FastLandmarkPin(
        location: location,
        name: name,
        category: category,
        icon: _landmarkCategoryIcon(category),
        fillColor: Colors.deepPurple.shade700,
        radiusPx: 12.0,
        iconSizePx: compact ? 12.0 : 13.0,
        showLabel: !compact,
        seekerLoc: seekerLoc,
        hiderLoc: hiderLoc,
      ),
    );
    return;
  }
  markers.add(
    _landmarkPreviewMarker(
      point: _toLatLng(location),
      name: name,
      category: category,
      seekerLoc: seekerLoc,
      hiderLoc: hiderLoc,
      compact: compact,
      onShowMessage: onShowMessage,
    ),
  );
}

void _addMatchedLandmarkOverlay({
  required JetLagGame game,
  required GeoPoint seeker,
  required GeoPoint target,
  required String name,
  required MeasuringCategory category,
  required Color lineColor,
  required GeoPoint? previewHiderLoc,
  required List<GeoPoint> matchedLocations,
  required List<Polyline> polylines,
  required List<Marker> markers,
  List<FastLandmarkPin>? fastLandmarkPins,
  required void Function(String message) onShowMessage,
}) {
  final lat = target.latitude;
  final lng = target.longitude;
  var alreadyMatched = false;
  for (final p in matchedLocations) {
    if ((p.latitude - lat).abs() < 0.0001 &&
        (p.longitude - lng).abs() < 0.0002 &&
        GeoMath.haversineMeters(p, target) < 5.0) {
      alreadyMatched = true;
      break;
    }
  }
  if (!alreadyMatched) {
    matchedLocations.add(target);
    if (!_shouldSuppressRailLandmarkMarker(game, category, target)) {
      _addLandmarkOverlayPin(
        location: target,
        name: name,
        category: category,
        seekerLoc: seeker,
        hiderLoc: previewHiderLoc,
        markers: markers,
        fastLandmarkPins: fastLandmarkPins,
        onShowMessage: onShowMessage,
      );
    }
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
  List<FastLandmarkPin>? fastLandmarkPins,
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
          icon: Icons.adjust,
          tooltip: 'Radar Edge',
          color: Colors.teal.shade700,
        ),
      );
    }
    markers.add(
      _badgeMarker(
        point: _toLatLng(draftRadarCenter),
        icon: Icons.radar,
        tooltip: 'Radar Center',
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
      _thermometerBadgeMarker(
        point: _toLatLng(draftStart),
        letter: 'A',
        tooltip: 'Thermometer Start (A)',
        color: Colors.blue,
      ),
    );
  }
  if (showThermoPreview && draftEnd != null) {
    markers.add(
      _thermometerBadgeMarker(
        point: _toLatLng(draftEnd),
        letter: 'B',
        tooltip: 'Thermometer End (B)',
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
    final draftIcon = switch (activePreview) {
      QuestionMapPreviewType.matching => Icons.compare_arrows,
      QuestionMapPreviewType.tentacles => Icons.hub,
      _ => Icons.straighten,
    };
    markers.add(
      _badgeMarker(
        point: _toLatLng(measuringSeeker),
        icon: draftIcon,
        tooltip: 'Seeker Position',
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
          if (!_shouldSuppressRailLandmarkMarker(
            game,
            nearest.category,
            nearest.location,
          )) {
            _addLandmarkOverlayPin(
              location: nearest.location,
              name: nearest.name,
              category: nearest.category,
              seekerLoc: effectiveSeeker,
              hiderLoc: previewHiderLoc,
              markers: markers,
              fastLandmarkPins: fastLandmarkPins,
              onShowMessage: onShowMessage,
            );
          }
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
        if (!_shouldSuppressRailLandmarkMarker(
          game,
          hNearest.category,
          hNearest.location,
        )) {
          _addLandmarkOverlayPin(
            location: hNearest.location,
            name: hNearest.name,
            category: hNearest.category,
            seekerLoc: effectiveSeeker,
            hiderLoc: previewHiderLoc,
            markers: markers,
            fastLandmarkPins: fastLandmarkPins,
            onShowMessage: onShowMessage,
          );
        }
      }
    }
  }

  final compactPreviewLandmarks = allPreviewLandmarks.length > 80;
  for (final lm in allPreviewLandmarks) {
    if (matchedLocations
        .any((p) => GeoMath.haversineMeters(p, lm.location) < 5.0)) {
      continue;
    }
    if (_shouldSuppressRailLandmarkMarker(game, lm.category, lm.location)) {
      continue;
    }
    _addLandmarkOverlayPin(
      location: lm.location,
      name: lm.name,
      category: lm.category,
      seekerLoc: effectiveSeeker,
      hiderLoc: previewHiderLoc,
      compact: compactPreviewLandmarks,
      markers: markers,
      fastLandmarkPins: fastLandmarkPins,
      onShowMessage: onShowMessage,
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
          activePreview == QuestionMapPreviewType.matching);
  final isDistrictPreview = controller.draftPreviewDistrict != null ||
      (controller.draftMatchingMode == MatchingPreviewMode.district &&
          activePreview == QuestionMapPreviewType.matching);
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
  if (isCityPreview || isDistrictPreview) {
    final analysis = controller.analysis;
    final validPolysForClip = analysis.eliminatedPolygons.isNotEmpty
        ? analysis.validPolygons
        : const <GeoPolygon>[];
    final allBoundaries = isCityPreview
        ? (game.cities.isNotEmpty
            ? game.cities
            : game.effectiveCitiesForMatching)
        : game.districts;
    for (final boundary in allBoundaries) {
      if (boundary.points.length < 3) continue;
      if (previewBoundary != null &&
          (boundary.id == previewBoundary.id ||
              boundary.name == previewBoundary.name)) {
        continue;
      }
      final clippedOther = MapGeometryEngine.clipRingToRegion(
        ring: boundary.points,
        validPolygons: validPolysForClip,
        fallbackRegionPolygons: game.effectiveRegionPolygons,
      );
      for (final poly in clippedOther) {
        if (poly.outer.length < 3) continue;
        polygons.add(
          Polygon(
            points: poly.outer.map(_toLatLng).toList(),
            holePointsList: poly.holes.isEmpty
                ? null
                : [for (final hole in poly.holes) hole.map(_toLatLng).toList()],
            color: Colors.indigo.withValues(alpha: 0.08),
            borderColor: Colors.indigo.shade500.withValues(alpha: 0.65),
            borderStrokeWidth: 1.4,
          ),
        );
      }
    }
  }
  if (previewBoundary != null && previewBoundary.points.length >= 3) {
    final analysis = controller.analysis;
    final clippedPreview = MapGeometryEngine.clipRingToRegion(
      ring: previewBoundary.points,
      validPolygons: analysis.eliminatedPolygons.isNotEmpty
          ? analysis.validPolygons
          : const [],
      fallbackRegionPolygons: game.effectiveRegionPolygons,
    );
    final previewPolys = clippedPreview.isNotEmpty
        ? clippedPreview
        : [GeoPolygon(outer: previewBoundary.points)];
    for (final poly in previewPolys) {
      if (poly.outer.length < 3) continue;
      final outerLatLng = poly.outer.map(_toLatLng).toList();
      polygons.add(
        Polygon(
          points: outerLatLng,
          holePointsList: poly.holes.isEmpty
              ? null
              : [for (final hole in poly.holes) hole.map(_toLatLng).toList()],
          color: Colors.teal.withValues(alpha: 0.24),
          borderColor: Colors.teal.shade700,
          borderStrokeWidth: 2.5,
        ),
      );
      polylines.add(
        Polyline(
          points: [...outerLatLng, outerLatLng.first],
          color: Colors.teal.shade700,
          strokeWidth: 2.5,
          pattern: StrokePattern.dashed(segments: const [8, 5]),
        ),
      );
      for (final hole in poly.holes) {
        if (hole.length < 3) continue;
        final holeLatLng = hole.map(_toLatLng).toList();
        polylines.add(
          Polyline(
            points: [...holeLatLng, holeLatLng.first],
            color: Colors.teal.shade700,
            strokeWidth: 2.5,
            pattern: StrokePattern.dashed(segments: const [8, 5]),
          ),
        );
      }
    }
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
        color: Colors.teal.shade800,
        yOffset: 26,
      ),
    );
  }

  if (activePreview == QuestionMapPreviewType.matching) {
    final mode = controller.draftMatchingMode;
    if (mode == MatchingPreviewMode.transitStationNameLength &&
        effectiveSeeker != null) {
      final nearest = controller.findNearestStation(effectiveSeeker);
      if (nearest != null) {
        final len = MatchingQuestion.stationNameLength(nearest.name);
        final zoneRadius = game.effectiveHidingZoneRadiusMeters;
        var matchCount = 0;
        for (final station in game.activeStations) {
          if (MatchingQuestion.stationNameLength(station.name) != len) continue;
          matchCount++;
          final isNearest = station.id == nearest.id;
          circles.add(
            CircleMarker(
              point: _toLatLng(station.location),
              radius: zoneRadius,
              useRadiusInMeter: true,
              color: Colors.teal.withValues(alpha: 0.22),
              borderColor: Colors.teal.shade700,
              borderStrokeWidth: 2.2,
            ),
          );
          markers.add(
            _stationNameTagMarker(
              point: _toLatLng(station.location),
              label: station.name,
              color: isNearest ? Colors.teal.shade800 : Colors.teal.shade700,
            ),
          );
        }
        polylines.add(
          Polyline(
            points: [_toLatLng(effectiveSeeker), _toLatLng(nearest.location)],
            color: Colors.teal.shade600,
            strokeWidth: 2.2,
            pattern: StrokePattern.dashed(segments: const [8, 5]),
          ),
        );
        markers.add(
          _pillLabelMarker(
            point: _midpointLatLng(effectiveSeeker, nearest.location),
            label:
                '${nearest.name} ($len • $matchCount ${matchCount == 1 ? 'station' : 'stations'})',
            color: Colors.teal.shade800,
          ),
        );
      }
    } else if ((mode == MatchingPreviewMode.transitAirport ||
            mode == MatchingPreviewMode.landmarks) &&
        allPreviewLandmarks.isNotEmpty) {
      _addMatchingVoronoiPreview(
        game: game,
        analysis: controller.analysis,
        seeker: effectiveSeeker,
        landmarks: allPreviewLandmarks,
        polygons: polygons,
        polylines: polylines,
        markers: markers,
      );
    }
  }

  final previewTentacle = controller.draftPreviewTentacleCategory;
  if (previewTentacle != null && effectiveSeeker != null) {
    final tentacleCandidates = activePreview == QuestionMapPreviewType.tentacles
        ? allPreviewLandmarks
        : [
            for (final lm in controller.tentacleCandidatesInRange(
              seekerPosition: effectiveSeeker,
              category: previewTentacle,
            ))
              (
                location: lm.location,
                name: lm.name,
                category: previewTentacle.landmarkCategory,
              ),
          ];
    if (tentacleCandidates.isNotEmpty) {
      _addTentaclesVoronoiPreview(
        game: game,
        analysis: controller.analysis,
        seeker: effectiveSeeker,
        radiusMeters: previewTentacle.radiusMeters,
        candidates: tentacleCandidates,
        polygons: polygons,
        polylines: polylines,
      );
    }
    circles.add(
      CircleMarker(
        point: _toLatLng(effectiveSeeker),
        radius: previewTentacle.radiusMeters,
        useRadiusInMeter: true,
        color: Colors.teal.withValues(
          alpha: tentacleCandidates.isEmpty ? 0.08 : 0.03,
        ),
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

/// Builds canvas-painted [FastStationPin] specs for the main tracker map,
/// visually matching the station `Marker` + hiding-zone style while avoiding
/// hundreds of Flutter widget subtrees.
List<FastStationPin> buildMainMapStationPins(GameController controller) {
  final game = controller.activeGame;
  if (!game.showStationsOnMap) return const [];
  final stations = game.activeStations;
  if (stations.isEmpty) return const [];

  final hidingStation =
      (game.role == PlayerRole.hider || controller.debugRevealHiderToSeeker)
          ? game.hidingStation
          : null;
  final endgameStation = controller.effectiveEndgameStationForMap;
  final hasArea = game.hasGameArea;
  final zoneRadius = game.effectiveHidingZoneRadiusMeters;
  final cityRegions = game.effectiveCityRegions;
  final drawShadow = stations.length <= 120;
  final isSatellite = controller.terrainLayer == MapTerrainLayer.satellite;

  final pins = <FastStationPin>[];
  for (final station in stations) {
    final isValid = controller.isStationInValidRegion(station);
    final isCustom = station.source == StationSource.custom;
    final isHidingZone = hidingStation != null &&
        GeoMath.haversineMeters(station.location, hidingStation) < 1.0;
    final isEndgameZone = endgameStation != null &&
        GeoMath.haversineMeters(station.location, endgameStation) < 1.0;
    final cityColor = cityColorForPoint(station.location, cityRegions);
    final zoneColor = cityColor ?? Colors.teal;
    final showZone = game.showStationHidingZones && (!hasArea || isValid);
    final activeColor = cityColor ??
        (isCustom ? Colors.deepPurple.shade600 : Colors.teal.shade700);
    final markerColor = (!hasArea || isValid)
        ? activeColor
        : Colors.grey.shade500.withValues(alpha: 0.72);
    final borderColor = isHidingZone
        ? Colors.blue.shade600
        : isEndgameZone
            ? Colors.deepOrange.shade500
            : (isCustom ? Colors.amber.shade200 : Colors.white);

    pins.add(
      FastStationPin(
        station: station,
        fillColor: markerColor,
        borderColor: borderColor,
        borderWidth: (isHidingZone || isEndgameZone) ? 3.2 : 1.8,
        radiusPx: isHidingZone ? 16.0 : 14.0,
        iconSizePx: 15.0,
        showHidingZone: showZone,
        hidingZoneFillColor: isSatellite
            ? null
            : zoneColor.withValues(alpha: cityColor != null ? 0.07 : 0.05),
        hidingZoneBorderColor: zoneColor.withValues(
          alpha: isSatellite
              ? (cityColor != null ? 0.72 : 0.60)
              : (cityColor != null ? 0.45 : 0.30),
        ),
        hidingZoneRadiusMeters: zoneRadius,
        drawShadow: drawShadow,
        priority: (isHidingZone || isEndgameZone) ? 2 : (isValid ? 1 : 0),
      ),
    );
  }
  return pins;
}

void _addStationAndHidingZoneOverlays({
  required BuildContext context,
  required GameController controller,
  required JetLagGame game,
  required bool includeStationOverlays,
  required List<CircleMarker> circles,
  required List<Marker> markers,
}) {
  final hidingStation =
      (game.role == PlayerRole.hider || controller.debugRevealHiderToSeeker)
          ? game.hidingStation
          : null;
  final endgameStation = controller.effectiveEndgameStationForMap;
  final isSatellite = controller.terrainLayer == MapTerrainLayer.satellite;
  if (includeStationOverlays && game.showStationsOnMap) {
    final hasArea = game.hasGameArea;
    final zoneRadius = game.effectiveHidingZoneRadiusMeters;
    final cityRegions = game.effectiveCityRegions;
    final stations = game.activeStations;
    final useLightStationStyle = stations.length > 120;
    for (final station in stations) {
      final isValid = controller.isStationInValidRegion(station);
      final isCustom = station.source == StationSource.custom;
      final isHidingZone = hidingStation != null &&
          GeoMath.haversineMeters(station.location, hidingStation) < 1.0;
      final isEndgameZone = endgameStation != null &&
          GeoMath.haversineMeters(station.location, endgameStation) < 1.0;
      final cityColor = cityColorForPoint(station.location, cityRegions);
      final zoneColor = cityColor ?? Colors.teal;

      if (game.showStationHidingZones && (!hasArea || isValid)) {
        circles.add(
          CircleMarker(
            point: _toLatLng(station.location),
            radius: zoneRadius,
            useRadiusInMeter: true,
            color: isSatellite
                ? Colors.transparent
                : zoneColor.withValues(alpha: cityColor != null ? 0.07 : 0.05),
            borderColor: zoneColor.withValues(
              alpha: isSatellite
                  ? (cityColor != null ? 0.72 : 0.60)
                  : (cityColor != null ? 0.45 : 0.30),
            ),
            borderStrokeWidth: 1.0,
          ),
        );
      }

      final activeColor = cityColor ??
          (isCustom ? Colors.deepPurple.shade600 : Colors.teal.shade700);
      final markerColor = (!hasArea || isValid)
          ? activeColor
          : Colors.grey.shade500.withValues(alpha: 0.72);

      final pinBody = Container(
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
          boxShadow: useLightStationStyle
              ? null
              : const [
                  BoxShadow(
                    color: Colors.black26,
                    blurRadius: 2,
                    offset: Offset(0, 1),
                  ),
                ],
        ),
        child: const Icon(Icons.train, color: Colors.white, size: 15),
      );

      markers.add(
        Marker(
          point: _toLatLng(station.location),
          width: isHidingZone ? 32 : 28,
          height: isHidingZone ? 32 : 28,
          child: GestureDetector(
            onTap: () => showStationDetailSheet(context, controller, station),
            child: useLightStationStyle
                ? pinBody
                : Tooltip(message: station.name, child: pinBody),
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
        color: isSatellite
            ? Colors.transparent
            : Colors.blue.withValues(alpha: 0.08),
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
        color: isSatellite
            ? Colors.transparent
            : Colors.deepOrange.withValues(alpha: 0.08),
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
    GeoPoint? Function()? positionProvider,
    required String title,
    required Color accent,
    DateTime? updatedAt,
    DateTime? Function()? updatedAtProvider,
    bool isOwnPosition,
    PlayerRole? pinRole,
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
            positionProvider: () =>
                controller.activeGame.lobby.seekerGroupGps?.location,
            title: pinTitle(seekerGps, PlayerRole.seeker),
            accent: seekerColor,
            updatedAt: seekerGps.updatedAt,
            updatedAtProvider: () =>
                controller.activeGame.lobby.seekerGroupGps?.updatedAt,
            isOwnPosition: false,
            pinRole: PlayerRole.seeker,
          ),
        ),
      );
    }
    final hiderGps = game.lobby.hiderGroupGps;
    if (controller.shouldShowHiderGroupPinOnMap && hiderGps != null) {
      markers.add(
        _badgeMarker(
          point: _toLatLng(hiderGps.location),
          iconWidget: const IncognitoPinIcon(key: Key('hider_incognito_icon')),
          color: hiderColor,
          onTap: () => onGpsPinTap(
            hiderGps.location,
            positionProvider: () =>
                controller.activeGame.lobby.hiderGroupGps?.location,
            title: pinTitle(hiderGps, PlayerRole.hider),
            accent: hiderColor,
            updatedAt: hiderGps.updatedAt,
            updatedAtProvider: () =>
                controller.activeGame.lobby.hiderGroupGps?.updatedAt,
            isOwnPosition: false,
            pinRole: PlayerRole.hider,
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
            positionProvider: () => controller.currentLocation,
            title: 'Your Position (${controller.activeGame.role.label})',
            accent: dotAccent,
            updatedAt: controller.lastLocationFetchedAt,
            updatedAtProvider: () => controller.lastLocationFetchedAt,
            isOwnPosition: true,
            pinRole: controller.activeGame.role,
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

void _addMatchingVoronoiPreview({
  required JetLagGame game,
  required RegionAnalysis analysis,
  required GeoPoint? seeker,
  required List<LandmarkCandidate> landmarks,
  required List<Polygon> polygons,
  required List<Polyline> polylines,
  required List<Marker> markers,
}) {
  var targetIdx = -1;
  if (seeker != null) {
    targetIdx = 0;
    var minDist = GeoMath.haversineMeters(seeker, landmarks.first.location);
    for (var i = 1; i < landmarks.length; i++) {
      final d = GeoMath.haversineMeters(seeker, landmarks[i].location);
      if (d < minDist) {
        minDist = d;
        targetIdx = i;
      }
    }
  }
  final matched = targetIdx >= 0 ? landmarks[targetIdx] : null;
  final allCells = MapGeometryEngine.matchingAllVoronoiPreviewPolygons(
    gameAreaPolygons: game.effectiveRegionPolygons,
    validPolygons: analysis.eliminatedPolygons.isNotEmpty
        ? analysis.validPolygons
        : const [],
    landmarks: [for (final lm in landmarks) lm.location],
  );

  // Draw all non-seeker Voronoi cells first in a secondary slate/indigo tint
  // so every partition boundary is visible without competing with the active cell.
  final drawnNonTargetLocs = <GeoPoint>[];
  for (var i = 0; i < allCells.length; i++) {
    if (i == targetIdx) continue;
    final loc = landmarks[i].location;
    if (matched != null && GeoMath.haversineMeters(loc, matched.location) < 1.0) {
      continue;
    }
    var isDuplicate = false;
    for (final seen in drawnNonTargetLocs) {
      if (GeoMath.haversineMeters(loc, seen) < 1.0) {
        isDuplicate = true;
        break;
      }
    }
    if (isDuplicate) continue;
    drawnNonTargetLocs.add(loc);
    for (final poly in allCells[i]) {
      if (poly.outer.length < 3) continue;
      polygons.add(
        Polygon(
          points: poly.outer.map(_toLatLng).toList(),
          holePointsList: poly.holes.isEmpty
              ? null
              : [for (final hole in poly.holes) hole.map(_toLatLng).toList()],
          color: Colors.indigo.withValues(alpha: 0.08),
          borderColor: Colors.indigo.shade500.withValues(alpha: 0.65),
          borderStrokeWidth: 1.4,
        ),
      );
    }
  }

  // Draw the Voronoi cell the Seeker is currently in on top in bright teal.
  if (targetIdx >= 0 && targetIdx < allCells.length) {
    for (final poly in allCells[targetIdx]) {
      if (poly.outer.length < 3) continue;
      final outerLatLng = poly.outer.map(_toLatLng).toList();
      polygons.add(
        Polygon(
          points: outerLatLng,
          holePointsList: poly.holes.isEmpty
              ? null
              : [for (final hole in poly.holes) hole.map(_toLatLng).toList()],
          color: Colors.teal.withValues(alpha: 0.26),
          borderColor: Colors.teal.shade700,
          borderStrokeWidth: 2.6,
        ),
      );
      polylines.add(
        Polyline(
          points: [...outerLatLng, outerLatLng.first],
          color: Colors.teal.shade700,
          strokeWidth: 2.5,
          pattern: StrokePattern.dashed(segments: const [8, 5]),
        ),
      );
      for (final hole in poly.holes) {
        if (hole.length < 3) continue;
        final holeLatLng = hole.map(_toLatLng).toList();
        polylines.add(
          Polyline(
            points: [...holeLatLng, holeLatLng.first],
            color: Colors.teal.shade700,
            strokeWidth: 2.5,
            pattern: StrokePattern.dashed(segments: const [8, 5]),
          ),
        );
      }
    }
  }

  if (seeker != null && matched != null) {
    polylines.add(
      Polyline(
        points: [_toLatLng(seeker), _toLatLng(matched.location)],
        color: Colors.teal.shade600,
        strokeWidth: 2.2,
        pattern: StrokePattern.dashed(segments: const [6, 5]),
      ),
    );
    markers.add(
      _pillLabelMarker(
        point: _toLatLng(matched.location),
        label: 'Match: ${matched.name}',
        color: Colors.teal.shade800,
        yOffset: 28,
      ),
    );
  }
}

void _addTentaclesVoronoiPreview({
  required JetLagGame game,
  required RegionAnalysis analysis,
  required GeoPoint seeker,
  required double radiusMeters,
  required List<LandmarkCandidate> candidates,
  required List<Polygon> polygons,
  required List<Polyline> polylines,
}) {
  var targetIdx = 0;
  var minDist = GeoMath.haversineMeters(seeker, candidates.first.location);
  for (var i = 1; i < candidates.length; i++) {
    final d = GeoMath.haversineMeters(seeker, candidates[i].location);
    if (d < minDist) {
      minDist = d;
      targetIdx = i;
    }
  }
  final matched = candidates[targetIdx];
  final allCells = MapGeometryEngine.tentaclesVoronoiPreviewPolygons(
    gameAreaPolygons: game.effectiveRegionPolygons,
    validPolygons: analysis.eliminatedPolygons.isNotEmpty
        ? analysis.validPolygons
        : const [],
    seekerPosition: seeker,
    radiusMeters: radiusMeters,
    candidates: [for (final c in candidates) c.location],
  );

  // Draw non-seeker candidate Voronoi cells first in subtle indigo, then the
  // Seeker's current Voronoi cell on top in teal (matching Matching preview).
  final drawnNonTargetLocs = <GeoPoint>[];
  for (var i = 0; i < allCells.length; i++) {
    if (i == targetIdx) continue;
    final loc = candidates[i].location;
    if (GeoMath.haversineMeters(loc, matched.location) < 1.0) continue;
    var isDuplicate = false;
    for (final seen in drawnNonTargetLocs) {
      if (GeoMath.haversineMeters(loc, seen) < 1.0) {
        isDuplicate = true;
        break;
      }
    }
    if (isDuplicate) continue;
    drawnNonTargetLocs.add(loc);
    for (final poly in allCells[i]) {
      if (poly.outer.length < 3) continue;
      polygons.add(
        Polygon(
          points: poly.outer.map(_toLatLng).toList(),
          holePointsList: poly.holes.isEmpty
              ? null
              : [for (final hole in poly.holes) hole.map(_toLatLng).toList()],
          color: Colors.indigo.withValues(alpha: 0.08),
          borderColor: Colors.indigo.shade500.withValues(alpha: 0.65),
          borderStrokeWidth: 1.4,
        ),
      );
    }
  }

  if (targetIdx < allCells.length) {
    for (final poly in allCells[targetIdx]) {
      if (poly.outer.length < 3) continue;
      final outerLatLng = poly.outer.map(_toLatLng).toList();
      polygons.add(
        Polygon(
          points: outerLatLng,
          holePointsList: poly.holes.isEmpty
              ? null
              : [for (final hole in poly.holes) hole.map(_toLatLng).toList()],
          color: Colors.teal.withValues(alpha: 0.24),
          borderColor: Colors.teal.shade700,
          borderStrokeWidth: 2.4,
        ),
      );
      polylines.add(
        Polyline(
          points: [...outerLatLng, outerLatLng.first],
          color: Colors.teal.shade700,
          strokeWidth: 2.2,
          pattern: StrokePattern.dashed(segments: const [8, 5]),
        ),
      );
      for (final hole in poly.holes) {
        if (hole.length < 3) continue;
        final holeLatLng = hole.map(_toLatLng).toList();
        polylines.add(
          Polyline(
            points: [...holeLatLng, holeLatLng.first],
            color: Colors.teal.shade700,
            strokeWidth: 2.2,
            pattern: StrokePattern.dashed(segments: const [8, 5]),
          ),
        );
      }
    }
  }
}

Marker _stationNameTagMarker({
  required LatLng point,
  required String label,
  required Color color,
}) {
  return Marker(
    point: point,
    width: 136,
    height: 46,
    child: Align(
      alignment: Alignment.bottomCenter,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.white, width: 1.0),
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
            height: 1.15,
          ),
        ),
      ),
    ),
  );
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
  bool compact = false,
  required void Function(String message) onShowMessage,
}) {
  final geo = GeoPoint(point.latitude, point.longitude);
  final icon = _landmarkCategoryIcon(category);
  void handleTap() {
    final seekerPart = seekerLoc == null
        ? ''
        : ' · Seeker ${GeoMath.formatMeters(GeoMath.haversineMeters(seekerLoc, geo))}';
    final hiderPart = hiderLoc == null
        ? ''
        : ' · Hider ${GeoMath.formatMeters(GeoMath.haversineMeters(hiderLoc, geo))}';
    onShowMessage('${category.label}: $name$seekerPart$hiderPart');
  }

  if (compact) {
    return Marker(
      point: point,
      width: 24,
      height: 24,
      child: GestureDetector(
        onTap: handleTap,
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Colors.deepPurple.shade700,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 1.5),
          ),
          child: Icon(icon, color: Colors.white, size: 12),
        ),
      ),
    );
  }

  return Marker(
    point: point,
    width: 148,
    height: 48,
    child: GestureDetector(
      onTap: handleTap,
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

Marker _questionBadgeMarker({
  required LatLng point,
  required IconData icon,
  required String number,
  required Color color,
  required String tooltip,
  Key? markerKey,
  VoidCallback? onTap,
}) {
  final width = number.length > 1 ? 50.0 : 44.0;
  final badge = Container(
    key: markerKey,
    padding: const EdgeInsets.symmetric(horizontal: 4),
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(15),
      border: Border.all(color: Colors.white, width: 2),
      boxShadow: const [
        BoxShadow(
          color: Colors.black26,
          blurRadius: 3,
          offset: Offset(0, 1),
        ),
      ],
    ),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, color: Colors.white, size: 15),
          const SizedBox(width: 2),
          Text(
            number,
            maxLines: 1,
            softWrap: false,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              height: 1.0,
            ),
          ),
        ],
      ),
    ),
  );
  final tooltipped = Tooltip(message: tooltip, child: badge);
  return Marker(
    point: point,
    width: width,
    height: 30,
    child: onTap != null
        ? GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: tooltipped,
          )
        : tooltipped,
  );
}

Marker _thermometerBadgeMarker({
  required LatLng point,
  required String letter,
  String? number,
  required Color color,
  required String tooltip,
  Key? markerKey,
  VoidCallback? onTap,
}) {
  final width = number == null
      ? 44.0
      : (number.length > 1 ? 54.0 : 48.0);
  final pill = Container(
    key: markerKey,
    height: 28,
    padding: const EdgeInsets.symmetric(horizontal: 5),
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: Colors.white, width: 2),
      boxShadow: const [
        BoxShadow(
          color: Colors.black26,
          blurRadius: 3,
          offset: Offset(0, 1),
        ),
      ],
    ),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const Icon(Icons.thermostat, color: Colors.white, size: 15),
          Text(
            letter,
            maxLines: 1,
            softWrap: false,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w800,
              height: 1.0,
            ),
          ),
          if (number != null)
            Padding(
              padding: const EdgeInsets.only(top: 6, left: 0.5),
              child: Text(
                number,
                maxLines: 1,
                softWrap: false,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 7.5,
                  fontWeight: FontWeight.w800,
                  height: 1.0,
                ),
              ),
            ),
        ],
      ),
    ),
  );
  final tooltipped = Tooltip(message: tooltip, child: pill);
  return Marker(
    point: point,
    width: width,
    height: 30,
    child: onTap != null
        ? GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: tooltipped,
          )
        : tooltipped,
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
