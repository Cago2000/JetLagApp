import 'dart:math' as math;

import 'package:dts/dts.dart' as dts;

import '../models/geo_models.dart';
import '../models/question_models.dart';

/// Pure-Dart geometric engine backed by DTS (JTS) to clip and analyze
/// the remaining valid hiding region vs. eliminated regions inside a Game Area.
class MapGeometryEngine {
  static final dts.GeometryFactory _gf = dts.GeometryFactory();

  /// Computes the remaining valid polygons, eliminated polygons, and areas
  /// inside [gameAreaOuter] (or multiple [gameAreaPolygons]) after applying all active [questions].
  static RegionAnalysis analyze({
    required List<GeoPoint> gameAreaOuter,
    List<List<GeoPoint>> gameAreaPolygons = const [],
    required List<TrackedQuestion> questions,
  }) {
    final rawRings = gameAreaPolygons.isNotEmpty
        ? gameAreaPolygons.where((r) => r.length >= 3).toList()
        : (gameAreaOuter.length >= 3 ? [gameAreaOuter] : const <List<GeoPoint>>[]);
    if (rawRings.isEmpty) {
      return const RegionAnalysis.empty();
    }

    final allPts = [for (final ring in rawRings) ...ring];
    final origin = _computeCentroid(allPts);
    final dtsPolys = <dts.Geometry>[];
    for (final ring in rawRings) {
      final raw = _ringToDtsPolygon(ring, origin);
      if (raw != null) {
        dtsPolys.add(_ensureValid(raw));
      }
    }
    if (dtsPolys.isEmpty) {
      return const RegionAnalysis.empty();
    }

    final unionGeom = _unionAll(dtsPolys);
    if (unionGeom == null) {
      return const RegionAnalysis.empty();
    }
    final gameGeom = _ensureValid(unionGeom);
    final totalAreaSqKm = gameGeom.getArea() / 1e6;
    if (totalAreaSqKm <= 0) {
      return const RegionAnalysis.empty();
    }

    dts.Geometry validGeom = gameGeom;

    for (final q in questions) {
      if (!q.isActive || !q.isAnswerRevealed) continue;
      final next = _applyQuestion(validGeom, gameGeom, q, origin);
      if (next != null) {
        validGeom = _ensureValid(next);
      }
    }

    final validPolygons = _extractPolygons(validGeom, origin);

    dts.Geometry? eliminatedGeom;
    if (validGeom.isEmpty()) {
      eliminatedGeom = gameGeom;
    } else {
      eliminatedGeom = _safeDifference(gameGeom, validGeom);
    }
    final eliminatedPolygons = eliminatedGeom == null
        ? const <GeoPolygon>[]
        : _extractPolygons(_ensureValid(eliminatedGeom), origin);

    final outsideMaskPolygons = _buildOutsideMask(gameGeom, origin);

    final remainingAreaSqKm =
        validGeom.isEmpty() ? 0.0 : (validGeom.getArea() / 1e6);
    final eliminatedAreaSqKm =
        math.max(0.0, totalAreaSqKm - remainingAreaSqKm);

    return RegionAnalysis(
      validPolygons: validPolygons,
      eliminatedPolygons: eliminatedPolygons,
      outsideMaskPolygons: outsideMaskPolygons,
      totalAreaSqKm: totalAreaSqKm,
      remainingAreaSqKm: remainingAreaSqKm,
      eliminatedAreaSqKm: eliminatedAreaSqKm,
    );
  }

  /// Computes the perpendicular bisector segment for a thermometer question
  /// clipped loosely to an expanded bounding box around [gameAreaOuter].
  static List<GeoPoint> thermometerBisectorLine({
    required GeoPoint start,
    required GeoPoint end,
    required List<GeoPoint> gameAreaOuter,
  }) {
    if (gameAreaOuter.length < 3) return const [];
    final origin = _computeCentroid(gameAreaOuter);
    final a = _toLocal(start, origin);
    final b = _toLocal(end, origin);
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final len = math.sqrt(dx * dx + dy * dy);
    if (len < 1.0) return const [];

    final nx = -dy / len;
    final ny = dx / len;
    final mx = (a.x + b.x) / 2.0;
    final my = (a.y + b.y) / 2.0;

    final span = _maxLocalExtent(gameAreaOuter, origin) * 1.5 + 10000.0;
    final p1 = _toGeo(mx - nx * span, my - ny * span, origin);
    final p2 = _toGeo(mx + nx * span, my + ny * span, origin);
    return [p1, p2];
  }

  /// Computes the geographic bounding box of [points], or `null` if empty.
  static ({double minLat, double minLng, double maxLat, double maxLng})?
      boundingBox(List<GeoPoint> points) {
    if (points.isEmpty) return null;
    var minLat = points.first.latitude;
    var maxLat = points.first.latitude;
    var minLng = points.first.longitude;
    var maxLng = points.first.longitude;
    for (final p in points.skip(1)) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLng) minLng = p.longitude;
      if (p.longitude > maxLng) maxLng = p.longitude;
    }
    return (minLat: minLat, minLng: minLng, maxLat: maxLat, maxLng: maxLng);
  }

  /// Ray-casting point-in-ring test for geographic coordinates.
  static bool isPointInRing(GeoPoint point, List<GeoPoint> ring) {
    if (ring.length < 3) return false;
    var inside = false;
    final x = point.longitude;
    final y = point.latitude;
    for (var i = 0, j = ring.length - 1; i < ring.length; j = i++) {
      final xi = ring[i].longitude;
      final yi = ring[i].latitude;
      final xj = ring[j].longitude;
      final yj = ring[j].latitude;

      final intersect = ((yi > y) != (yj > y)) &&
          (x <
              (xj - xi) * (y - yi) / ((yj - yi) == 0 ? 1e-12 : (yj - yi)) +
                  xi);
      if (intersect) inside = !inside;
    }
    return inside;
  }

  /// Returns `true` if [point] lies inside [polygon.outer] and outside all holes.
  static bool isPointInPolygon(GeoPoint point, GeoPolygon polygon) {
    if (!isPointInRing(point, polygon.outer)) return false;
    for (final hole in polygon.holes) {
      if (isPointInRing(point, hole)) return false;
    }
    return true;
  }

  /// Simplifies a polygon outer [ring] down to at most [maxPoints] vertices
  /// using topology-preserving simplification in local metric coordinates.
  static List<GeoPoint> simplifyRing(
    List<GeoPoint> ring, {
    int maxPoints = 120,
  }) {
    if (ring.length <= maxPoints || ring.length < 4) return ring;
    final origin = _computeCentroid(ring);
    final raw = _ringToDtsPolygon(ring, origin);
    if (raw == null) return ring;
    var geom = _ensureValid(raw);
    final env = geom.getEnvelopeInternal();
    var tolerance = math.max(math.max(env.width, env.height) / 500.0, 15.0);

    for (var attempt = 0; attempt < 10; attempt++) {
      try {
        final simplified =
            dts.TopologyPreservingSimplifier.simplify(geom, tolerance) ?? geom;
        final extracted = _extractPolygons(_ensureValid(simplified), origin);
        if (extracted.isNotEmpty) {
          extracted.sort((a, b) {
            final areaA = _ringToDtsPolygon(a.outer, origin)?.getArea() ?? 0;
            final areaB = _ringToDtsPolygon(b.outer, origin)?.getArea() ?? 0;
            return areaB.compareTo(areaA);
          });
          final best = extracted.first.outer;
          if (best.length <= maxPoints && best.length >= 3) {
            return best;
          }
          geom = _ensureValid(_ringToDtsPolygon(best, origin) ?? geom);
        }
      } catch (_) {
        break;
      }
      tolerance *= 1.75;
    }

    // Fallback: uniform stride sampling if tolerance loop didn't shrink enough.
    final step = (ring.length / maxPoints).ceil().clamp(1, ring.length);
    final sampled = <GeoPoint>[
      for (var i = 0; i < ring.length; i += step) ring[i],
    ];
    return sampled.length >= 3 ? sampled : ring;
  }

  /// Expands or shrinks [ring] by [bufferMeters] (positive expands, negative shrinks)
  /// and returns the largest resulting outer boundary ring.
  static List<GeoPoint> bufferPolygon(
    List<GeoPoint> ring,
    double bufferMeters, {
    int maxPoints = 100,
  }) {
    if (ring.length < 3 || bufferMeters.abs() < 1.0) return ring;
    final origin = _computeCentroid(ring);
    final raw = _ringToDtsPolygon(ring, origin);
    if (raw == null) return ring;
    final valid = _ensureValid(raw);

    final r = bufferMeters.abs();
    final localCoords = ring.map((p) => _toLocal(p, origin)).toList();
    final bandParts = <dts.Geometry>[];

    for (var i = 0; i < localCoords.length; i++) {
      final p0 = localCoords[i];
      final p1 = localCoords[(i + 1) % localCoords.length];

      // Vertex disc (12-gon)
      const segs = 12;
      final discCoords = <dts.Coordinate>[];
      for (var s = 0; s < segs; s++) {
        final theta = (2 * math.pi * s) / segs;
        discCoords.add(
          dts.Coordinate(p0.x + r * math.cos(theta), p0.y + r * math.sin(theta)),
        );
      }
      discCoords.add(discCoords.first);
      bandParts.add(_ensureValid(_gf.createPolygon4(discCoords, false)));

      // Edge rectangle of half-width r
      final dx = p1.x - p0.x;
      final dy = p1.y - p0.y;
      final len = math.sqrt(dx * dx + dy * dy);
      if (len > 0.5) {
        final nx = (-dy / len) * r;
        final ny = (dx / len) * r;
        final c1 = dts.Coordinate(p0.x + nx, p0.y + ny);
        final c2 = dts.Coordinate(p1.x + nx, p1.y + ny);
        final c3 = dts.Coordinate(p1.x - nx, p1.y - ny);
        final c4 = dts.Coordinate(p0.x - nx, p0.y - ny);
        bandParts.add(
          _ensureValid(_gf.createPolygon4([c1, c2, c3, c4, c1], false)),
        );
      }
    }

    final band = _unionAll(bandParts);
    if (band == null) return ring;

    final buffered = bufferMeters > 0
        ? _safeUnion(valid, band)
        : _safeDifference(valid, band);
    if (buffered == null || buffered.isEmpty()) return ring;

    final polys = _extractPolygons(_ensureValid(buffered), origin);
    if (polys.isEmpty) return ring;

    polys.sort((a, b) {
      final areaA = (_ringToDtsPolygon(a.outer, origin)?.getArea() ?? 0);
      final areaB = (_ringToDtsPolygon(b.outer, origin)?.getArea() ?? 0);
      return areaB.compareTo(areaA);
    });
    return simplifyRing(polys.first.outer, maxPoints: maxPoints);
  }

  static dts.Geometry? _unionAll(List<dts.Geometry> geoms) {
    if (geoms.isEmpty) return null;
    var current = List<dts.Geometry>.from(geoms);
    while (current.length > 1) {
      final next = <dts.Geometry>[];
      for (var i = 0; i < current.length; i += 2) {
        if (i + 1 < current.length) {
          final a = current[i];
          final b = current[i + 1];
          final merged = _safeUnion(a, b) ?? _combinePolygons(a, b);
          next.add(_ensureValid(merged));
        } else {
          next.add(current[i]);
        }
      }
      current = next;
    }
    return current.first;
  }

  static dts.Geometry _combinePolygons(dts.Geometry a, dts.Geometry b) {
    final polys = <dts.Polygon>[];
    void collect(dts.Geometry g) {
      if (g.isEmpty()) return;
      if (g is dts.Polygon) {
        polys.add(g);
      } else if (g is dts.GeometryCollection) {
        for (var i = 0; i < g.getNumGeometries(); i++) {
          collect(g.getGeometryN(i));
        }
      }
    }

    collect(a);
    collect(b);
    if (polys.isEmpty) return a;
    if (polys.length == 1) return polys.first;
    return _gf.createMultiPolygon(polys);
  }

  /// Returns `true` if [point] falls inside any remaining valid polygon in [analysis].
  static bool isPointInValidRegion(GeoPoint point, RegionAnalysis analysis) {
    for (final poly in analysis.validPolygons) {
      if (isPointInPolygon(point, poly)) return true;
    }
    return false;
  }

  static dts.Geometry? _applyQuestion(
    dts.Geometry currentValid,
    dts.Geometry gameGeom,
    TrackedQuestion question,
    GeoPoint origin,
  ) {
    if (currentValid.isEmpty()) return currentValid;

    return switch (question) {
      RadarQuestion q => _applyRadar(currentValid, q, origin),
      ThermometerQuestion q => _applyThermometer(currentValid, gameGeom, q, origin),
      MeasuringQuestion q => _applyMeasuring(currentValid, q, origin),
      MatchingQuestion q => _applyMatching(currentValid, gameGeom, q, origin),
    };
  }

  static dts.Geometry? _applyRadar(
    dts.Geometry currentValid,
    RadarQuestion q,
    GeoPoint origin,
  ) {
    final ring = GeoMath.circleRing(q.center, q.radiusMeters, segments: 72);
    final circle = _ringToDtsPolygon(ring, origin);
    if (circle == null) return currentValid;
    final validCircle = _ensureValid(circle);
    return q.isHit
        ? _safeIntersection(currentValid, validCircle)
        : _safeDifference(currentValid, validCircle);
  }

  static dts.Geometry? _halfPlaneBetween({
    required GeoPoint pointA,
    required GeoPoint pointB,
    required bool keepCloserToB,
    required dts.Geometry gameGeom,
    required GeoPoint origin,
  }) {
    final a = _toLocal(pointA, origin);
    final b = _toLocal(pointB, origin);
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final len = math.sqrt(dx * dx + dy * dy);
    if (len < 1.0) return null;

    final ux = dx / len;
    final uy = dy / len;
    final nx = -uy;
    final ny = ux;
    final mx = (a.x + b.x) / 2.0;
    final my = (a.y + b.y) / 2.0;

    final dirSign = keepCloserToB ? 1.0 : -1.0;
    final env = gameGeom.getEnvelopeInternal();
    final span = math.max(env.width, env.height) * 4.0 + 100000.0;

    final p1 = dts.Coordinate(mx - nx * span, my - ny * span);
    final p2 = dts.Coordinate(mx + nx * span, my + ny * span);
    final p3 = dts.Coordinate(
      p2.x + dirSign * ux * span,
      p2.y + dirSign * uy * span,
    );
    final p4 = dts.Coordinate(
      p1.x + dirSign * ux * span,
      p1.y + dirSign * uy * span,
    );
    return _ensureValid(_gf.createPolygon4([p1, p2, p3, p4, p1]));
  }

  static dts.Geometry? _applyThermometer(
    dts.Geometry currentValid,
    dts.Geometry gameGeom,
    ThermometerQuestion q,
    GeoPoint origin,
  ) {
    final halfPlane = _halfPlaneBetween(
      pointA: q.start,
      pointB: q.end,
      keepCloserToB: q.isHotter,
      gameGeom: gameGeom,
      origin: origin,
    );
    if (halfPlane == null) return currentValid;
    return _safeIntersection(currentValid, halfPlane);
  }

  static dts.Geometry? _applyMatching(
    dts.Geometry currentValid,
    dts.Geometry gameGeom,
    MatchingQuestion q,
    GeoPoint origin,
  ) {
    if (q.isDistrictMatch) {
      if (q.districtPolygon.length < 3) return currentValid;
      final poly = _ringToDtsPolygon(q.districtPolygon, origin);
      if (poly == null) return currentValid;
      final validDistrict = _ensureValid(poly);
      return q.isSame
          ? _safeIntersection(currentValid, validDistrict)
          : _safeDifference(currentValid, validDistrict);
    }

    final target = q.seekerNearestLandmark;
    if (target == null) return currentValid;
    if (q.landmarks.length == 1) {
      return q.isSame ? currentValid : _gf.createPolygon();
    }

    dts.Geometry? voronoiCell = gameGeom;
    for (final other in q.landmarks) {
      if (GeoMath.haversineMeters(target, other) < 1.0) continue;
      final halfPlane = _halfPlaneBetween(
        pointA: target,
        pointB: other,
        keepCloserToB: false,
        gameGeom: gameGeom,
        origin: origin,
      );
      if (halfPlane == null) continue;
      voronoiCell = _safeIntersection(voronoiCell!, halfPlane);
      if (voronoiCell == null || voronoiCell.isEmpty()) break;
      voronoiCell = _ensureValid(voronoiCell);
    }
    if (voronoiCell == null || voronoiCell.isEmpty()) {
      return q.isSame ? _gf.createPolygon() : currentValid;
    }

    return q.isSame
        ? _safeIntersection(currentValid, voronoiCell)
        : _safeDifference(currentValid, voronoiCell);
  }

  static dts.Geometry? _applyMeasuring(
    dts.Geometry currentValid,
    MeasuringQuestion q,
    GeoPoint origin,
  ) {
    if (q.landmarks.isEmpty) return currentValid;
    final seekerDist = q.seekerNearestDistanceMeters;
    if (seekerDist <= 0) return currentValid;

    dts.Geometry? unionArea;
    for (final landmark in q.landmarks) {
      final ring = GeoMath.circleRing(landmark, seekerDist, segments: 64);
      final circle = _ringToDtsPolygon(ring, origin);
      if (circle == null) continue;
      final validCircle = _ensureValid(circle);
      unionArea = unionArea == null
          ? validCircle
          : _ensureValid(_safeUnion(unionArea, validCircle) ?? unionArea);
    }
    if (unionArea == null) return currentValid;

    return q.isCloser
        ? _safeIntersection(currentValid, unionArea)
        : _safeDifference(currentValid, unionArea);
  }

  static List<GeoPolygon> _buildOutsideMask(
    dts.Geometry gameGeom,
    GeoPoint origin,
  ) {
    final env = gameGeom.getEnvelopeInternal();
    final pad = math.max(math.max(env.width, env.height) * 1.5, 50000.0);
    final outerBox = _gf.createPolygon4([
      dts.Coordinate(env.minX - pad, env.minY - pad),
      dts.Coordinate(env.maxX + pad, env.minY - pad),
      dts.Coordinate(env.maxX + pad, env.maxY + pad),
      dts.Coordinate(env.minX - pad, env.maxY + pad),
      dts.Coordinate(env.minX - pad, env.minY - pad),
    ]);
    final mask = _safeDifference(outerBox, gameGeom);
    if (mask == null) return const [];
    return _extractPolygons(_ensureValid(mask), origin);
  }

  static dts.Geometry? _safeIntersection(dts.Geometry a, dts.Geometry b) {
    return _safeOverlay(a, b, (ga, gb) => ga.intersection(gb));
  }

  static dts.Geometry? _safeDifference(dts.Geometry a, dts.Geometry b) {
    return _safeOverlay(a, b, (ga, gb) => ga.difference(gb));
  }

  static dts.Geometry? _safeUnion(dts.Geometry a, dts.Geometry b) {
    return _safeOverlay(a, b, (ga, gb) => ga.union2(gb));
  }

  static dts.Geometry? _safeOverlay(
    dts.Geometry a,
    dts.Geometry b,
    dts.Geometry? Function(dts.Geometry a, dts.Geometry b) op,
  ) {
    try {
      return op(a, b);
    } catch (_) {
      try {
        return op(_ensureValid(a), _ensureValid(b));
      } catch (_) {
        for (final scale in [1.0, 0.1]) {
          try {
            final pm = dts.PrecisionModel.fixed(scale);
            final ra = dts.GeometryPrecisionReducer.reduce2(_ensureValid(a), pm);
            final rb = dts.GeometryPrecisionReducer.reduce2(_ensureValid(b), pm);
            if (ra != null && rb != null) {
              return op(_ensureValid(ra), _ensureValid(rb));
            }
          } catch (_) {
            // Try coarser snap tolerance
          }
        }
        return null;
      }
    }
  }

  static dts.Geometry _ensureValid(dts.Geometry geom) {
    try {
      if (geom.isEmpty()) return geom;
      if (geom.isValid()) return geom;
      return dts.GeometryFixer.fix(geom);
    } catch (_) {
      return geom;
    }
  }

  static dts.Polygon? _ringToDtsPolygon(List<GeoPoint> ring, GeoPoint origin) {
    if (ring.length < 3) return null;
    final coords = ring.map((p) => _toLocal(p, origin)).toList();
    if (coords.first != coords.last) {
      coords.add(coords.first);
    }
    if (coords.length < 4) return null;
    return _gf.createPolygon4(coords, false);
  }

  static List<GeoPolygon> _extractPolygons(dts.Geometry geom, GeoPoint origin) {
    final result = <GeoPolygon>[];

    void collect(dts.Geometry g) {
      if (g.isEmpty()) return;
      if (g is dts.Polygon) {
        if (g.getArea() < 1.0) return; // Skip slivers < 1 m^2
        final outer = _ringToGeo(g.getExteriorRing(), origin);
        if (outer.length < 3) return;
        final holes = <List<GeoPoint>>[];
        for (var i = 0; i < g.getNumInteriorRing(); i++) {
          final hole = _ringToGeo(g.getInteriorRingN(i), origin);
          if (hole.length >= 3) {
            holes.add(hole);
          }
        }
        result.add(GeoPolygon(outer: outer, holes: holes));
      } else if (g is dts.GeometryCollection) {
        for (var i = 0; i < g.getNumGeometries(); i++) {
          collect(g.getGeometryN(i));
        }
      }
    }

    collect(geom);
    return result;
  }

  static List<GeoPoint> _ringToGeo(dts.LinearRing ring, GeoPoint origin) {
    final coords = ring.getCoordinates();
    if (coords.length <= 1) return const [];
    // Drop closing duplicate coordinate for cleaner polygon lists
    final limit =
        coords.first == coords.last ? coords.length - 1 : coords.length;
    return [
      for (var i = 0; i < limit; i++)
        _toGeo(coords[i].x, coords[i].y, origin),
    ];
  }

  static GeoPoint _computeCentroid(List<GeoPoint> points) {
    var sumLat = 0.0;
    var sumLon = 0.0;
    for (final p in points) {
      sumLat += p.latitude;
      sumLon += p.longitude;
    }
    return GeoPoint(sumLat / points.length, sumLon / points.length);
  }

  static double _maxLocalExtent(List<GeoPoint> points, GeoPoint origin) {
    var maxDist = 0.0;
    for (final p in points) {
      final c = _toLocal(p, origin);
      maxDist = math.max(maxDist, math.sqrt(c.x * c.x + c.y * c.y));
    }
    return maxDist;
  }

  static dts.Coordinate _toLocal(GeoPoint p, GeoPoint origin) {
    final cosLat0 = math.cos(GeoMath.toRadians(origin.latitude));
    final x = GeoMath.earthRadiusMeters *
        GeoMath.toRadians(p.longitude - origin.longitude) *
        cosLat0;
    final y = GeoMath.earthRadiusMeters *
        GeoMath.toRadians(p.latitude - origin.latitude);
    return dts.Coordinate(x, y);
  }

  static GeoPoint _toGeo(double x, double y, GeoPoint origin) {
    final cosLat0 = math.cos(GeoMath.toRadians(origin.latitude));
    final lat = origin.latitude + GeoMath.toDegrees(y / GeoMath.earthRadiusMeters);
    final lng = origin.longitude +
        GeoMath.toDegrees(x / (GeoMath.earthRadiusMeters * cosLat0));
    return GeoPoint(lat, lng);
  }
}
