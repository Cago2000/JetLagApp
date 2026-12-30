import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dts/dts.dart' as dts;

import '../models/geo_models.dart';
import '../models/question_models.dart';

class _BaseRegionGeometry {
  const _BaseRegionGeometry({
    required this.key,
    required this.rings,
    required this.origin,
    required this.gameGeom,
    required this.totalAreaSqKm,
    required this.gamePolygons,
    required this.outsideMaskPolygons,
  });

  final int key;
  final List<List<GeoPoint>> rings;
  final GeoPoint origin;
  final dts.Geometry gameGeom;
  final double totalAreaSqKm;
  final List<GeoPolygon> gamePolygons;
  final List<GeoPolygon> outsideMaskPolygons;
}

class _CachedAnalysisPrefix {
  const _CachedAnalysisPrefix({
    required this.baseKey,
    required this.endgameKey,
    required this.questionKeys,
    required this.validGeom,
    required this.analysis,
  });

  final int baseKey;
  final String endgameKey;
  final List<int> questionKeys;
  final dts.Geometry validGeom;
  final RegionAnalysis analysis;
}

/// Pure-Dart geometric engine backed by DTS (JTS) to clip and analyze
/// the remaining valid hiding region vs. eliminated regions inside a Game Area.
class MapGeometryEngine {
  static final dts.GeometryFactory _gf = dts.GeometryFactory();
  static final LinkedHashMap<int, _BaseRegionGeometry> _baseRegionCache =
      LinkedHashMap<int, _BaseRegionGeometry>();
  static const int _maxBaseCacheEntries = 4;
  static final List<_CachedAnalysisPrefix> _analysisCache =
      <_CachedAnalysisPrefix>[];
  static const int _maxAnalysisCacheEntries = 10;
  static final LinkedHashMap<int, dts.Geometry> _questionMaskCache =
      LinkedHashMap<int, dts.Geometry>();
  static const int _maxQuestionMaskCacheEntries = 24;
  static final Expando<List<GeoBBox?>> _validPolyBBoxesCache =
      Expando<List<GeoBBox?>>('validPolyBBoxes');
  static final Map<int, ({Float64List cos, Float64List sin})> _unitCircleCache =
      <int, ({Float64List cos, Float64List sin})>{};
  static double? _lastCosOriginLat;
  static double _lastCosLat0 = 1.0;

  static ({Float64List cos, Float64List sin}) _unitCircle(int segments) =>
      _unitCircleCache.putIfAbsent(segments, () {
        final c = Float64List(segments);
        final s = Float64List(segments);
        final step = (2 * math.pi) / segments;
        for (var i = 0; i < segments; i++) {
          final theta = step * i;
          c[i] = math.cos(theta);
          s[i] = math.sin(theta);
        }
        return (cos: c, sin: s);
      });

  static int _elevationGridKey(ElevationGrid? grid) {
    if (grid == null || !grid.isValid) return 0;
    final samples = grid.elevationsMeters;
    return Object.hash(
      identityHashCode(grid),
      grid.rows,
      grid.cols,
      grid.minLat,
      grid.maxLat,
      grid.minLng,
      grid.maxLng,
      samples.length,
      samples.isNotEmpty ? samples.first : 0,
      samples.isNotEmpty ? samples.last : 0,
    );
  }

  static int _questionGeomKey(
    TrackedQuestion q, {
    required double hidingZoneRadiusMeters,
    ElevationGrid? elevationGrid,
  }) =>
      switch (q) {
        RadarQuestion r => Object.hash(
            'R',
            r.id,
            r.center,
            r.radiusMeters,
            r.isHit,
          ),
        ThermometerQuestion t => Object.hash(
            'T',
            t.id,
            t.start,
            t.end,
            t.isHotter,
          ),
        MeasuringQuestion m => Object.hash(
            'M',
            m.id,
            m.category,
            m.seekerPosition,
            m.isCloser,
            m.landmarks.length,
            m.borderPolygons.length,
            m.waterPolylines.length,
            m.seekerElevationMeters,
            m.seaLevelPolygons.length,
            m.seekerNearestDistanceMeters,
            m.isSeaLevelMeasuring && m.seaLevelPolygons.isEmpty
                ? _elevationGridKey(
                    (m.elevationGrid?.isValid ?? false)
                        ? m.elevationGrid
                        : elevationGrid,
                  )
                : 0,
          ),
        MatchingQuestion m => Object.hash(
            'C',
            m.id,
            m.category,
            m.seekerPosition,
            m.isSame,
            m.isCityMatch,
            m.isStationNameLength,
            m.districtPolygon.length,
            m.landmarks.length,
            m.seekerNearestLandmarkIndex,
            m.targetStationNameLength,
            m.isStationNameLength ? hidingZoneRadiusMeters : 0.0,
          ),
        TentacleQuestion t => Object.hash(
            'X',
            t.id,
            t.seekerPosition,
            t.radiusMeters,
            t.matchedCandidateIndex,
            t.candidateLocations.length,
          ),
        PhotoQuestion p => Object.hash('P', p.id),
      };

  static bool _intListEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _isPrefixOf(List<int> prefix, List<int> full) {
    if (prefix.length > full.length) return false;
    for (var i = 0; i < prefix.length; i++) {
      if (prefix[i] != full[i]) return false;
    }
    return true;
  }

  static void _cacheQuestionMask(int key, dts.Geometry geom) {
    if (_questionMaskCache.length >= _maxQuestionMaskCacheEntries) {
      _questionMaskCache.remove(_questionMaskCache.keys.first);
    }
    _questionMaskCache[key] = geom;
  }

  static dts.Geometry? _lookupQuestionMask(int key) {
    final hit = _questionMaskCache.remove(key);
    if (hit != null) {
      _questionMaskCache[key] = hit;
    }
    return hit;
  }

  static int _ringsHash(List<List<GeoPoint>> rings) => Object.hashAll(
        rings.map((ring) => Object.hashAll(ring)),
      );

  static bool _ringsEqual(
    List<List<GeoPoint>> a,
    List<List<GeoPoint>> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final ra = a[i];
      final rb = b[i];
      if (ra.length != rb.length) return false;
      for (var j = 0; j < ra.length; j++) {
        if (ra[j] != rb[j]) return false;
      }
    }
    return true;
  }

  static _BaseRegionGeometry? _getOrBuildBaseRegion(
    List<List<GeoPoint>> rawRings,
  ) {
    final key = _ringsHash(rawRings);
    final cached = _baseRegionCache.remove(key);
    if (cached != null && _ringsEqual(cached.rings, rawRings)) {
      _baseRegionCache[key] = cached;
      return cached;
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
    if (dtsPolys.isEmpty) return null;

    final unionGeom = _unionAll(dtsPolys);
    if (unionGeom == null) return null;
    var gameGeom = _ensureValid(unionGeom);
    if (dtsPolys.length > 1) {
      gameGeom = _removeTinySliverHoles(gameGeom);
    }
    final totalAreaSqKm = gameGeom.getArea() / 1e6;
    if (totalAreaSqKm <= 0) return null;

    final gamePolygons =
        List<GeoPolygon>.unmodifiable(_extractPolygons(gameGeom, origin));
    final outsideMaskPolygons = List<GeoPolygon>.unmodifiable(
      _buildOutsideMask(gameGeom, origin),
    );
    final built = _BaseRegionGeometry(
      key: key,
      rings: [
        for (final r in rawRings) List<GeoPoint>.unmodifiable(r),
      ],
      origin: origin,
      gameGeom: gameGeom,
      totalAreaSqKm: totalAreaSqKm,
      gamePolygons: gamePolygons,
      outsideMaskPolygons: outsideMaskPolygons,
    );
    if (_baseRegionCache.length >= _maxBaseCacheEntries) {
      _baseRegionCache.remove(_baseRegionCache.keys.first);
    }
    _baseRegionCache[key] = built;
    return built;
  }

  /// Computes the remaining valid polygons, eliminated polygons, and areas
  /// inside [gameAreaOuter] (or multiple [gameAreaPolygons]) after applying all active [questions].
  static RegionAnalysis analyze({
    required List<GeoPoint> gameAreaOuter,
    List<List<GeoPoint>> gameAreaPolygons = const [],
    required List<TrackedQuestion> questions,
    ElevationGrid? elevationGrid,
    double hidingZoneRadiusMeters = 500.0,
    GeoPoint? endgameStation,
    Set<String> endgameBeforeQuestionIds = const {},
  }) {
    final rawRings = gameAreaPolygons.isNotEmpty
        ? gameAreaPolygons.where((r) => r.length >= 3).toList()
        : (gameAreaOuter.length >= 3 ? [gameAreaOuter] : const <List<GeoPoint>>[]);
    if (rawRings.isEmpty) {
      return const RegionAnalysis.empty();
    }

    final base = _getOrBuildBaseRegion(rawRings);
    if (base == null) {
      return const RegionAnalysis.empty();
    }

    final activeQuestions = [
      for (final q in questions)
        if (q.isActive && q.isAnswerRevealed) q,
    ];
    if (activeQuestions.isEmpty && endgameStation == null) {
      return RegionAnalysis(
        validPolygons: base.gamePolygons,
        eliminatedPolygons: const [],
        outsideMaskPolygons: base.outsideMaskPolygons,
        totalAreaSqKm: base.totalAreaSqKm,
        remainingAreaSqKm: base.totalAreaSqKm,
        eliminatedAreaSqKm: 0,
      );
    }

    final origin = base.origin;
    final gameGeom = base.gameGeom;
    final baseKey = base.key;
    final isEndgame = endgameStation != null && hidingZoneRadiusMeters > 0;
    final effectiveQuestions = isEndgame
        ? [
            for (final q in activeQuestions)
              if (!endgameBeforeQuestionIds.contains(q.id)) q,
          ]
        : activeQuestions;
    final endgameKey = isEndgame
        ? '${endgameStation.latitude.toStringAsFixed(6)},${endgameStation.longitude.toStringAsFixed(6)}@${hidingZoneRadiusMeters.toStringAsFixed(1)}'
        : '';
    final questionKeys = [
      for (final q in effectiveQuestions)
        _questionGeomKey(
          q,
          hidingZoneRadiusMeters: hidingZoneRadiusMeters,
          elevationGrid: elevationGrid,
        ),
    ];

    // 1. Check exact cache hit or longest matching prefix so adding/removing a
    // single question never recomputes earlier expensive Measuring unions.
    _CachedAnalysisPrefix? bestPrefix;
    for (var i = _analysisCache.length - 1; i >= 0; i--) {
      final entry = _analysisCache[i];
      if (entry.baseKey != baseKey || entry.endgameKey != endgameKey) {
        continue;
      }
      if (_intListEquals(entry.questionKeys, questionKeys)) {
        // Move to MRU end and return immediately.
        _analysisCache.removeAt(i);
        _analysisCache.add(entry);
        return entry.analysis;
      }
      if (entry.questionKeys.isNotEmpty &&
          _isPrefixOf(entry.questionKeys, questionKeys) &&
          (bestPrefix == null ||
              entry.questionKeys.length > bestPrefix.questionKeys.length)) {
        bestPrefix = entry;
      }
    }

    dts.Geometry validGeom;
    int startIdx;
    if (bestPrefix != null) {
      validGeom = bestPrefix.validGeom;
      startIdx = bestPrefix.questionKeys.length;
    } else if (isEndgame) {
      final zoneRing = GeoMath.circleRing(
        endgameStation,
        hidingZoneRadiusMeters,
        segments: 72,
      );
      final zonePoly = _ringToDtsPolygon(zoneRing, origin);
      if (zonePoly != null) {
        final clippedZone =
            _safeIntersection(gameGeom, _ensureValid(zonePoly));
        validGeom = (clippedZone != null && !clippedZone.isEmpty())
            ? _ensureValid(clippedZone)
            : _gf.createPolygon();
      } else {
        validGeom = gameGeom;
      }
      startIdx = 0;
    } else {
      validGeom = gameGeom;
      startIdx = 0;
    }

    for (var i = startIdx; i < effectiveQuestions.length; i++) {
      final next = _applyQuestion(
        validGeom,
        gameGeom,
        effectiveQuestions[i],
        origin,
        baseKey: baseKey,
        elevationGrid: elevationGrid,
        hidingZoneRadiusMeters: hidingZoneRadiusMeters,
      );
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

    final remainingAreaSqKm =
        validGeom.isEmpty() ? 0.0 : (validGeom.getArea() / 1e6);
    final eliminatedAreaSqKm =
        math.max(0.0, base.totalAreaSqKm - remainingAreaSqKm);

    final result = RegionAnalysis(
      validPolygons: validPolygons,
      eliminatedPolygons: eliminatedPolygons,
      outsideMaskPolygons: base.outsideMaskPolygons,
      totalAreaSqKm: base.totalAreaSqKm,
      remainingAreaSqKm: remainingAreaSqKm,
      eliminatedAreaSqKm: eliminatedAreaSqKm,
    );

    if (_analysisCache.length >= _maxAnalysisCacheEntries) {
      _analysisCache.removeAt(0);
    }
    _analysisCache.add(
      _CachedAnalysisPrefix(
        baseKey: baseKey,
        endgameKey: endgameKey,
        questionKeys: questionKeys,
        validGeom: validGeom,
        analysis: result,
      ),
    );
    return result;
  }

  /// Computes the spherical perpendicular bisector polyline for a thermometer question
  /// clipped loosely to an expanded bounding box around [gameAreaOuter].
  /// Sampled across multiple geodesic points so WebMercator rendering never bows
  /// closer to either endpoint, and every point is equidistant from [start] and [end].
  static List<GeoPoint> thermometerBisectorLine({
    required GeoPoint start,
    required GeoPoint end,
    required List<GeoPoint> gameAreaOuter,
  }) {
    if (gameAreaOuter.length < 3) return const [];
    final origin = _computeCentroid(gameAreaOuter);
    final span = _maxLocalExtent(gameAreaOuter, origin) * 1.5 + 10000.0;
    return _sphericalBisectorPoints(
      start: start,
      end: end,
      spanMeters: span,
    );
  }

  /// Generates geodesic great-circle perpendicular bisector points between
  /// [start] and [end] spanning `[-spanMeters, +spanMeters]` around their midpoint.
  static List<GeoPoint> _sphericalBisectorPoints({
    required GeoPoint start,
    required GeoPoint end,
    required double spanMeters,
    int halfSteps = 32,
  }) {
    if (GeoMath.haversineMeters(start, end) < 1.0) return const [];
    final va = _geoToUnitVec(start);
    final vb = _geoToUnitVec(end);

    final sx = va.x + vb.x;
    final sy = va.y + vb.y;
    final sz = va.z + vb.z;
    final sLen = math.sqrt(sx * sx + sy * sy + sz * sz);
    if (sLen < 1e-12) return const [];
    final mx = sx / sLen;
    final my = sy / sLen;
    final mz = sz / sLen;

    final dx = vb.x - va.x;
    final dy = vb.y - va.y;
    final dz = vb.z - va.z;
    final dLen = math.sqrt(dx * dx + dy * dy + dz * dz);
    if (dLen < 1e-12) return const [];
    final ux = dx / dLen;
    final uy = dy / dLen;
    final uz = dz / dLen;

    // Cross product m x u gives the tangent along the equidistant great circle.
    final cx = my * uz - mz * uy;
    final cy = mz * ux - mx * uz;
    final cz = mx * uy - my * ux;
    final cLen = math.sqrt(cx * cx + cy * cy + cz * cz);
    if (cLen < 1e-12) return const [];
    final tx = cx / cLen;
    final ty = cy / cLen;
    final tz = cz / cLen;

    final maxSpanRad = math.min(
      spanMeters / GeoMath.earthRadiusMeters,
      math.pi * 0.42,
    );
    final pts = <GeoPoint>[];
    for (var i = -halfSteps; i <= halfSteps; i++) {
      final alpha = (i / halfSteps) * maxSpanRad;
      final cosA = math.cos(alpha);
      final sinA = math.sin(alpha);
      pts.add(
        _unitVecToGeo(
          mx * cosA + tx * sinA,
          my * cosA + ty * sinA,
          mz * cosA + tz * sinA,
        ),
      );
    }
    return pts;
  }

  static ({double x, double y, double z}) _geoToUnitVec(GeoPoint p) {
    final latR = GeoMath.toRadians(p.latitude);
    final lngR = GeoMath.toRadians(p.longitude);
    final cosLat = math.cos(latR);
    return (
      x: cosLat * math.cos(lngR),
      y: cosLat * math.sin(lngR),
      z: math.sin(latR),
    );
  }

  static GeoPoint _unitVecToGeo(double x, double y, double z) {
    final hyp = math.sqrt(x * x + y * y);
    return GeoPoint(
      GeoMath.toDegrees(math.atan2(z, hyp)),
      GeoMath.toDegrees(math.atan2(y, x)),
    );
  }

  /// Computes the geographic bounding box of [points], or `null` if empty.
  static GeoBBox? boundingBox(List<GeoPoint> points) =>
      GeoMath.ringBBox(points);

  /// Ray-casting point-in-ring test for geographic coordinates.
  static bool isPointInRing(GeoPoint point, List<GeoPoint> ring) =>
      GeoMath.isPointInRing(point, ring);

  /// Returns `true` if [point] lies inside [polygon.outer] and outside all holes.
  static bool isPointInPolygon(GeoPoint point, GeoPolygon polygon) {
    if (!isPointInRing(point, polygon.outer)) return false;
    for (final hole in polygon.holes) {
      if (isPointInRing(point, hole)) return false;
    }
    return true;
  }

  /// Finds the single [dts.Polygon] with maximum area directly in [geom]
  /// without round-tripping through [GeoPoint]s.
  static dts.Polygon? _largestDtsPolygon(dts.Geometry geom) {
    dts.Polygon? best;
    var bestArea = -1.0;
    void visit(dts.Geometry g) {
      if (g is dts.Polygon) {
        final a = g.getArea();
        if (a > bestArea) {
          bestArea = a;
          best = g;
        }
      } else if (g is dts.GeometryCollection) {
        final count = g.getNumGeometries();
        for (var i = 0; i < count; i++) {
          visit(g.getGeometryN(i));
        }
      }
    }

    visit(geom);
    return best;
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
        final bestPoly = _largestDtsPolygon(_ensureValid(simplified));
        if (bestPoly != null) {
          final ext = bestPoly.getExteriorRing();
          final ptCount = ext.getNumPoints() - 1;
          if (ptCount <= maxPoints && ptCount >= 3) {
            final extracted = _extractPolygons(bestPoly, origin);
            if (extracted.isNotEmpty && extracted.first.outer.length >= 3) {
              return extracted.first.outer;
            }
          }
          geom = _ensureValid(bestPoly);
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
    final band = _buildRingBand(ring, r, origin);
    if (band == null) return ring;

    final buffered = bufferMeters > 0
        ? _safeUnion(valid, band)
        : _safeDifference(valid, band);
    if (buffered == null || buffered.isEmpty()) return ring;

    final bestPoly = _largestDtsPolygon(_ensureValid(buffered));
    if (bestPoly == null) return ring;
    final extracted = _extractPolygons(bestPoly, origin);
    if (extracted.isEmpty) return ring;
    return simplifyRing(extracted.first.outer, maxPoints: maxPoints);
  }

  static dts.Geometry? _unionAll(List<dts.Geometry> geoms) {
    if (geoms.isEmpty) return null;
    if (geoms.length == 1) return geoms.first;
    try {
      final cascaded = dts.CascadedPolygonUnion.union2(geoms);
      if (cascaded != null) return _ensureValid(cascaded);
    } catch (_) {
      // Fall back to safe pairwise binary union below.
    }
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

  static List<GeoBBox?> _validPolyBBoxes(RegionAnalysis analysis) {
    final cached = _validPolyBBoxesCache[analysis];
    if (cached != null && cached.length == analysis.validPolygons.length) {
      return cached;
    }
    final boxes = [
      for (final poly in analysis.validPolygons) boundingBox(poly.outer),
    ];
    try {
      _validPolyBBoxesCache[analysis] = boxes;
    } catch (_) {}
    return boxes;
  }

  /// Returns `true` if [point] falls inside any remaining valid polygon in [analysis].
  static bool isPointInValidRegion(GeoPoint point, RegionAnalysis analysis) {
    final polys = analysis.validPolygons;
    if (polys.isEmpty) return false;
    final bboxes = _validPolyBBoxes(analysis);
    final lat = point.latitude;
    final lng = point.longitude;
    for (var i = 0; i < polys.length; i++) {
      final bb = bboxes[i];
      if (bb != null &&
          (lat < bb.minLat ||
              lat > bb.maxLat ||
              lng < bb.minLng ||
              lng > bb.maxLng)) {
        continue;
      }
      if (isPointInPolygon(point, polys[i])) return true;
    }
    return false;
  }

  /// Returns `true` if the circle centered at [center] with [radiusMeters]
  /// intersects any remaining valid polygon in [analysis].
  ///
  /// Used for train stations: even when a station's point is outside the
  /// remaining game area, it remains a possible hiding station as long as its
  /// hiding zone circle still overlaps the remaining valid region.
  static bool isCircleIntersectingValidRegion(
    GeoPoint center,
    double radiusMeters,
    RegionAnalysis analysis,
  ) {
    final polys = analysis.validPolygons;
    if (polys.isEmpty) return false;
    if (radiusMeters <= 0) {
      return isPointInValidRegion(center, analysis);
    }
    if (isPointInValidRegion(center, analysis)) return true;

    final bboxes = _validPolyBBoxes(analysis);
    final cosLat0 = math.cos(GeoMath.toRadians(center.latitude)).abs();
    final padLat = (radiusMeters / 110540.0) + 1e-4;
    final padLng = (radiusMeters / (111320.0 * math.max(0.1, cosLat0))) + 1e-4;
    final lat = center.latitude;
    final lng = center.longitude;
    final radiusSq = radiusMeters * radiusMeters;

    for (var i = 0; i < polys.length; i++) {
      final bb = bboxes[i];
      if (bb != null &&
          (lat < bb.minLat - padLat ||
              lat > bb.maxLat + padLat ||
              lng < bb.minLng - padLng ||
              lng > bb.maxLng + padLng)) {
        continue;
      }
      final poly = polys[i];
      if (_ringWithinDistanceMeters(poly.outer, center, radiusSq)) {
        return true;
      }
      for (final hole in poly.holes) {
        if (_ringWithinDistanceMeters(hole, center, radiusSq)) {
          return true;
        }
      }
    }
    return false;
  }

  static bool _ringWithinDistanceMeters(
    List<GeoPoint> ring,
    GeoPoint center,
    double radiusSq,
  ) {
    if (ring.length < 2) return false;
    final cLat = center.latitude;
    final cLng = center.longitude;
    const radPerDeg = math.pi / 180.0;
    const mPerDegLat = GeoMath.earthRadiusMeters * radPerDeg;
    final mPerDegLng = mPerDegLat * math.cos(cLat * radPerDeg);
    double prevX = (ring.last.longitude - cLng) * mPerDegLng;
    double prevY = (ring.last.latitude - cLat) * mPerDegLat;

    for (var i = 0; i < ring.length; i++) {
      final p = ring[i];
      final currX = (p.longitude - cLng) * mPerDegLng;
      final currY = (p.latitude - cLat) * mPerDegLat;
      if (_originToSegmentDistSq(prevX, prevY, currX, currY) <= radiusSq) {
        return true;
      }
      prevX = currX;
      prevY = currY;
    }
    return false;
  }

  /// Squared distance from the origin (0, 0) to segment [(ax, ay), (bx, by)].
  static double _originToSegmentDistSq(
    double ax,
    double ay,
    double bx,
    double by,
  ) {
    final dx = bx - ax;
    final dy = by - ay;
    final lenSq = dx * dx + dy * dy;
    if (lenSq <= 1e-12) {
      return ax * ax + ay * ay;
    }
    final t = (-(ax * dx + ay * dy) / lenSq).clamp(0.0, 1.0);
    final projX = ax + t * dx;
    final projY = ay + t * dy;
    return projX * projX + projY * projY;
  }

  static dts.Geometry? _applyQuestion(
    dts.Geometry currentValid,
    dts.Geometry gameGeom,
    TrackedQuestion question,
    GeoPoint origin, {
    required int baseKey,
    ElevationGrid? elevationGrid,
    double hidingZoneRadiusMeters = 500.0,
  }) {
    if (currentValid.isEmpty()) return currentValid;

    return switch (question) {
      RadarQuestion q => _applyRadar(currentValid, q, origin),
      ThermometerQuestion q => _applyThermometer(currentValid, gameGeom, q, origin),
      MeasuringQuestion q => _applyMeasuring(
          currentValid,
          gameGeom,
          q,
          origin,
          baseKey: baseKey,
          fallbackElevationGrid: elevationGrid,
        ),
      MatchingQuestion q => _applyMatching(
          currentValid,
          gameGeom,
          q,
          origin,
          hidingZoneRadiusMeters: hidingZoneRadiusMeters,
        ),
      TentacleQuestion q => _applyTentacles(currentValid, gameGeom, q, origin),
      PhotoQuestion _ => currentValid,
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
    final dirSign = keepCloserToB ? 1.0 : -1.0;
    final env = gameGeom.getEnvelopeInternal();
    final midX = (a.x + b.x) * 0.5;
    final midY = (a.y + b.y) * 0.5;
    final distToEnvX = math.max(
      (midX - env.minX).abs(),
      (midX - env.maxX).abs(),
    );
    final distToEnvY = math.max(
      (midY - env.minY).abs(),
      (midY - env.maxY).abs(),
    );
    final distToEnv = math.sqrt(distToEnvX * distToEnvX + distToEnvY * distToEnvY);
    final span = math.min(
      math.max(math.max(env.width, env.height) * 4.0, distToEnv * 2.5) +
          100000.0,
      4000000.0,
    );

    final bisectorGeo = _sphericalBisectorPoints(
      start: pointA,
      end: pointB,
      spanMeters: span,
      halfSteps: 24,
    );
    if (bisectorGeo.length < 2) return null;

    final front = [for (final gp in bisectorGeo) _toLocal(gp, origin)];
    final backEnd = dts.Coordinate(
      front.last.x + dirSign * ux * span,
      front.last.y + dirSign * uy * span,
    );
    final backStart = dts.Coordinate(
      front.first.x + dirSign * ux * span,
      front.first.y + dirSign * uy * span,
    );
    final coords = <dts.Coordinate>[
      ...front,
      backEnd,
      backStart,
      front.first,
    ];
    return _ensureValid(_gf.createPolygon4(coords));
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

  static int? _lastVoronoiPreviewKey;
  static List<GeoPoint>? _lastVoronoiLandmarksRef;
  static int? _lastVoronoiTargetIndex;
  static List<GeoPolygon>? _lastVoronoiValidPolysRef;
  static List<List<GeoPoint>>? _lastVoronoiAreaPolysRef;
  static List<GeoPolygon> _lastVoronoiPreviewResult = const [];

  static int? _lastAllVoronoiPreviewKey;
  static List<GeoPoint>? _lastAllVoronoiLandmarksRef;
  static List<GeoPolygon>? _lastAllVoronoiValidPolysRef;
  static List<List<GeoPoint>>? _lastAllVoronoiAreaPolysRef;
  static List<List<GeoPolygon>> _lastAllVoronoiPreviewResult = const [];

  static int? _lastTentaclesVoronoiKey;
  static List<List<GeoPolygon>> _lastTentaclesVoronoiResult = const [];

  static final List<
      ({
        List<GeoPoint> ringRef,
        List<GeoPolygon> validPolysRef,
        List<List<GeoPoint>> fallbackPolysRef,
        int key,
        List<GeoPolygon> result,
      })> _clipRingCache = [];
  static const int _maxClipRingCacheEntries = 128;

  static int _geoPolygonsHash(List<GeoPolygon> polys) => Object.hashAll(
        polys.map(
          (p) => Object.hash(
            Object.hashAll(p.outer),
            Object.hashAll(p.holes.map(Object.hashAll)),
          ),
        ),
      );

  static dts.Geometry? _geoPolygonsToUnionDts(
    List<GeoPolygon> polys,
    GeoPoint origin,
  ) {
    final parts = <dts.Geometry>[];
    for (final p in polys) {
      final dtsPoly = _geoPolygonToDtsPolygon(p, origin);
      if (dtsPoly != null && !dtsPoly.isEmpty()) {
        parts.add(_ensureValid(dtsPoly));
      }
    }
    final merged = _unionAll(parts);
    return (merged == null || merged.isEmpty()) ? null : _ensureValid(merged);
  }

  /// Clips a single boundary [ring] (e.g. a District or City matching preview)
  /// to [validPolygons] when provided (or [fallbackRegionPolygons] otherwise).
  static List<GeoPolygon> clipRingToRegion({
    required List<GeoPoint> ring,
    List<GeoPolygon> validPolygons = const [],
    List<List<GeoPoint>> fallbackRegionPolygons = const [],
  }) {
    if (ring.length < 3) return const [];
    // O(1) identity fast-path avoids hashing & DTS overlay on GPS/UI rebuilds.
    for (var i = _clipRingCache.length - 1; i >= 0; i--) {
      final entry = _clipRingCache[i];
      if (identical(entry.ringRef, ring) &&
          identical(entry.validPolysRef, validPolygons) &&
          identical(entry.fallbackPolysRef, fallbackRegionPolygons)) {
        if (i != _clipRingCache.length - 1) {
          _clipRingCache.removeAt(i);
          _clipRingCache.add(entry);
        }
        return entry.result;
      }
    }
    final contentKey = Object.hash(
      Object.hashAll(ring),
      validPolygons.isEmpty ? 0 : _geoPolygonsHash(validPolygons),
      validPolygons.isNotEmpty || fallbackRegionPolygons.isEmpty
          ? 0
          : _ringsHash(fallbackRegionPolygons),
    );
    for (var i = _clipRingCache.length - 1; i >= 0; i--) {
      final entry = _clipRingCache[i];
      if (entry.key == contentKey) {
        _clipRingCache.removeAt(i);
        _clipRingCache.add((
          ringRef: ring,
          validPolysRef: validPolygons,
          fallbackPolysRef: fallbackRegionPolygons,
          key: contentKey,
          result: entry.result,
        ));
        return entry.result;
      }
    }

    late final GeoPoint targetOrigin;
    late final dts.Geometry clipGeom;
    if (validPolygons.isNotEmpty) {
      final allPts = [for (final p in validPolygons) ...p.outer];
      if (allPts.length < 3) return const [];
      targetOrigin = _computeCentroid(allPts);
      final unionValid = _geoPolygonsToUnionDts(validPolygons, targetOrigin);
      if (unionValid == null || unionValid.isEmpty()) return const [];
      clipGeom = unionValid;
    } else {
      final rawRings =
          fallbackRegionPolygons.where((r) => r.length >= 3).toList();
      if (rawRings.isEmpty) {
        return [GeoPolygon(outer: ring)];
      }
      final base = _getOrBuildBaseRegion(rawRings);
      if (base == null || base.gameGeom.isEmpty()) return const [];
      targetOrigin = base.origin;
      clipGeom = base.gameGeom;
    }

    final raw = _ringToDtsPolygon(ring, targetOrigin);
    if (raw == null) return const [];
    final clipped = _safeIntersection(clipGeom, _ensureValid(raw));
    final result = (clipped == null || clipped.isEmpty())
        ? const <GeoPolygon>[]
        : List<GeoPolygon>.unmodifiable(
            _extractPolygons(_ensureValid(clipped), targetOrigin),
          );
    if (_clipRingCache.length >= _maxClipRingCacheEntries) {
      _clipRingCache.removeAt(0);
    }
    _clipRingCache.add((
      ringRef: ring,
      validPolysRef: validPolygons,
      fallbackPolysRef: fallbackRegionPolygons,
      key: contentKey,
      result: result,
    ));
    return result;
  }

  static ({GeoPoint origin, dts.Geometry clipGeom})? _buildVoronoiClipRegion({
    required List<List<GeoPoint>> rawRings,
    required List<GeoPolygon> validPolygons,
    required List<GeoPoint> landmarks,
  }) {
    if (validPolygons.isNotEmpty) {
      final allPts = [for (final p in validPolygons) ...p.outer];
      if (allPts.length < 3) return null;
      final origin = _computeCentroid(allPts);
      final unionValid = _geoPolygonsToUnionDts(validPolygons, origin);
      if (unionValid == null || unionValid.isEmpty()) return null;
      return (origin: origin, clipGeom: unionValid);
    }
    if (rawRings.isNotEmpty) {
      final base = _getOrBuildBaseRegion(rawRings);
      if (base == null || base.gameGeom.isEmpty()) return null;
      return (origin: base.origin, clipGeom: base.gameGeom);
    }
    var minLat = landmarks.first.latitude;
    var maxLat = landmarks.first.latitude;
    var minLng = landmarks.first.longitude;
    var maxLng = landmarks.first.longitude;
    for (final p in landmarks) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLng) minLng = p.longitude;
      if (p.longitude > maxLng) maxLng = p.longitude;
    }
    const pad = 0.5;
    final box = [
      GeoPoint(minLat - pad, minLng - pad),
      GeoPoint(minLat - pad, maxLng + pad),
      GeoPoint(maxLat + pad, maxLng + pad),
      GeoPoint(maxLat + pad, minLng - pad),
    ];
    final origin = _computeCentroid(box);
    final poly = _ringToDtsPolygon(box, origin);
    if (poly == null) return null;
    return (origin: origin, clipGeom: _ensureValid(poly));
  }

  static dts.Polygon _envelopeBoxGeometry(dts.Envelope env, {double pad = 50.0}) {
    final minX = env.minX - pad;
    final maxX = env.maxX + pad;
    final minY = env.minY - pad;
    final maxY = env.maxY + pad;
    return _gf.createPolygon4([
      dts.Coordinate(minX, minY),
      dts.Coordinate(maxX, minY),
      dts.Coordinate(maxX, maxY),
      dts.Coordinate(minX, maxY),
      dts.Coordinate(minX, minY),
    ]);
  }

  /// Fast Euclidean convex Voronoi cell via Sutherland–Hodgman half-plane
  /// clipping inside [env] (for dense city-scale landmark sets).
  static dts.Geometry? _fastLocalVoronoiCell({
    required int targetIndex,
    required List<dts.Coordinate> localPts,
    required dts.Envelope env,
  }) {
    const pad = 50.0;
    final target = localPts[targetIndex];
    final tx = target.x;
    final ty = target.y;

    final others = <({double x, double y, double dist})>[];
    for (var i = 0; i < localPts.length; i++) {
      if (i == targetIndex) continue;
      final o = localPts[i];
      final dx = o.x - tx;
      final dy = o.y - ty;
      final dist = math.sqrt(dx * dx + dy * dy);
      if (dist < 1.0) continue;
      others.add((x: o.x, y: o.y, dist: dist));
    }

    var poly = <({double x, double y})>[
      (x: env.minX - pad, y: env.minY - pad),
      (x: env.maxX + pad, y: env.minY - pad),
      (x: env.maxX + pad, y: env.maxY + pad),
      (x: env.minX - pad, y: env.maxY + pad),
    ];

    if (others.isNotEmpty) {
      others.sort((a, b) => a.dist.compareTo(b.dist));
      for (final entry in others) {
        if (poly.length < 3) return null;
        var maxRadiusSq = 0.0;
        for (final v in poly) {
          final dx = v.x - tx;
          final dy = v.y - ty;
          final d2 = dx * dx + dy * dy;
          if (d2 > maxRadiusSq) maxRadiusSq = d2;
        }
        if (entry.dist > 2.02 * math.sqrt(maxRadiusSq) + 50.0) {
          break;
        }

        final mx = (tx + entry.x) * 0.5;
        final my = (ty + entry.y) * 0.5;
        final nx = tx - entry.x;
        final ny = ty - entry.y;

        final next = <({double x, double y})>[];
        var prev = poly.last;
        var dPrev = (prev.x - mx) * nx + (prev.y - my) * ny;
        var prevIn = dPrev >= 0.0;
        for (final curr in poly) {
          final dCurr = (curr.x - mx) * nx + (curr.y - my) * ny;
          final currIn = dCurr >= 0.0;
          if (currIn) {
            if (!prevIn) {
              final denom = dPrev - dCurr;
              if (denom.abs() > 1e-12) {
                final t = (dPrev / denom).clamp(0.0, 1.0);
                next.add((
                  x: prev.x + t * (curr.x - prev.x),
                  y: prev.y + t * (curr.y - prev.y),
                ));
              }
            }
            next.add(curr);
          } else if (prevIn) {
            final denom = dPrev - dCurr;
            if (denom.abs() > 1e-12) {
              final t = (dPrev / denom).clamp(0.0, 1.0);
              next.add((
                x: prev.x + t * (curr.x - prev.x),
                y: prev.y + t * (curr.y - prev.y),
              ));
            }
          }
          prev = curr;
          dPrev = dCurr;
          prevIn = currIn;
        }
        poly = next;
      }
    }

    if (poly.length < 3) return null;
    final coords = <dts.Coordinate>[
      for (final v in poly) dts.Coordinate(v.x, v.y),
      dts.Coordinate(poly.first.x, poly.first.y),
    ];
    return _ensureValid(_gf.createPolygon4(coords));
  }

  static List<List<GeoPolygon>> _computeAllVoronoiCellsForClipGeom({
    required List<GeoPoint> landmarks,
    required GeoPoint origin,
    required dts.Geometry clipGeom,
  }) {
    if (landmarks.isEmpty || clipGeom.isEmpty()) return const [];
    if (landmarks.length == 1) {
      return List<List<GeoPolygon>>.unmodifiable([
        List<GeoPolygon>.unmodifiable(_extractPolygons(clipGeom, origin)),
      ]);
    }

    final clipEnv = clipGeom.getEnvelopeInternal();
    final envBox = _envelopeBoxGeometry(clipEnv);
    final localPts = [for (final p in landmarks) _toLocal(p, origin)];
    final envCenterX = (clipEnv.minX + clipEnv.maxX) * 0.5;
    final envCenterY = (clipEnv.minY + clipEnv.maxY) * 0.5;
    var maxSiteDist = 0.0;
    for (final pt in localPts) {
      final dx = pt.x - envCenterX;
      final dy = pt.y - envCenterY;
      final d = math.sqrt(dx * dx + dy * dy);
      if (d > maxSiteDist) maxSiteDist = d;
    }
    final envDiag = math.sqrt(
      clipEnv.width * clipEnv.width + clipEnv.height * clipEnv.height,
    );
    final useFastLocal =
        landmarks.length > 24 && maxSiteDist <= 80000.0 && envDiag <= 120000.0;

    final cells = <List<GeoPolygon>>[];
    for (var i = 0; i < landmarks.length; i++) {
      final rawCell = useFastLocal
          ? _fastLocalVoronoiCell(
              targetIndex: i,
              localPts: localPts,
              env: clipEnv,
            )
          : _voronoiCellForIndex(
              targetIndex: i,
              points: landmarks,
              gameGeom: envBox,
              origin: origin,
            );
      if (rawCell == null || rawCell.isEmpty()) {
        cells.add(const <GeoPolygon>[]);
        continue;
      }
      final rawEnv = rawCell.getEnvelopeInternal();
      if (rawEnv.maxX < clipEnv.minX ||
          rawEnv.minX > clipEnv.maxX ||
          rawEnv.maxY < clipEnv.minY ||
          rawEnv.minY > clipEnv.maxY) {
        cells.add(const <GeoPolygon>[]);
        continue;
      }
      final clipped = _safeIntersection(clipGeom, rawCell);
      if (clipped == null || clipped.isEmpty()) {
        cells.add(const <GeoPolygon>[]);
        continue;
      }
      cells.add(
        List<GeoPolygon>.unmodifiable(
          _extractPolygons(_ensureValid(clipped), origin),
        ),
      );
    }
    return List<List<GeoPolygon>>.unmodifiable(cells);
  }

  /// Computes Voronoi cell polygons for every site in [landmarks], clipped to
  /// [validPolygons] (when non-empty), [gameAreaPolygons], or a generous
  /// bounding box around [landmarks] when no game area is configured.
  ///
  /// The returned list aligns 1:1 with [landmarks]; index `i` contains the
  /// clipped [GeoPolygon]s belonging to `landmarks[i]` (empty if outside the
  /// clipped region). Results are cached independently of the Seeker position.
  static List<List<GeoPolygon>> matchingAllVoronoiPreviewPolygons({
    required List<List<GeoPoint>> gameAreaPolygons,
    List<GeoPolygon> validPolygons = const [],
    required List<GeoPoint> landmarks,
  }) {
    if (landmarks.isEmpty) return const [];
    if (identical(_lastAllVoronoiLandmarksRef, landmarks) &&
        identical(_lastAllVoronoiValidPolysRef, validPolygons) &&
        identical(_lastAllVoronoiAreaPolysRef, gameAreaPolygons)) {
      return _lastAllVoronoiPreviewResult;
    }
    final rawRings = gameAreaPolygons.where((r) => r.length >= 3).toList();
    final cacheKey = Object.hash(
      landmarks.length,
      validPolygons.isEmpty ? 0 : _geoPolygonsHash(validPolygons),
      rawRings.isEmpty ? 0 : _ringsHash(rawRings),
      Object.hashAll(landmarks),
    );
    if (_lastAllVoronoiPreviewKey == cacheKey) {
      _lastAllVoronoiLandmarksRef = landmarks;
      _lastAllVoronoiValidPolysRef = validPolygons;
      _lastAllVoronoiAreaPolysRef = gameAreaPolygons;
      return _lastAllVoronoiPreviewResult;
    }

    final clipRegion = _buildVoronoiClipRegion(
      rawRings: rawRings,
      validPolygons: validPolygons,
      landmarks: landmarks,
    );
    if (clipRegion == null) return const [];

    final result = _computeAllVoronoiCellsForClipGeom(
      landmarks: landmarks,
      origin: clipRegion.origin,
      clipGeom: clipRegion.clipGeom,
    );

    _lastAllVoronoiPreviewKey = cacheKey;
    _lastAllVoronoiLandmarksRef = landmarks;
    _lastAllVoronoiValidPolysRef = validPolygons;
    _lastAllVoronoiAreaPolysRef = gameAreaPolygons;
    _lastAllVoronoiPreviewResult = result;
    return result;
  }

  /// Computes Voronoi cell polygons for every in-range Tentacles candidate in
  /// [candidates], clipped to the intersection of the Tentacles range circle
  /// around [seekerPosition] and the remaining valid / game area region.
  static List<List<GeoPolygon>> tentaclesVoronoiPreviewPolygons({
    required List<List<GeoPoint>> gameAreaPolygons,
    List<GeoPolygon> validPolygons = const [],
    required GeoPoint seekerPosition,
    required double radiusMeters,
    required List<GeoPoint> candidates,
  }) {
    if (candidates.isEmpty || radiusMeters <= 0) return const [];
    final rawRings = gameAreaPolygons.where((r) => r.length >= 3).toList();
    final cacheKey = Object.hash(
      seekerPosition,
      radiusMeters,
      candidates.length,
      validPolygons.isEmpty ? 0 : _geoPolygonsHash(validPolygons),
      rawRings.isEmpty ? 0 : _ringsHash(rawRings),
      Object.hashAll(candidates),
    );
    if (_lastTentaclesVoronoiKey == cacheKey) {
      return _lastTentaclesVoronoiResult;
    }

    final circleRing = GeoMath.circleRing(
      seekerPosition,
      radiusMeters,
      segments: 72,
    );
    final clipRegion = _buildVoronoiClipRegion(
      rawRings: rawRings.isNotEmpty ? rawRings : [circleRing],
      validPolygons: validPolygons,
      landmarks: candidates,
    );
    if (clipRegion == null) return const [];

    final circlePoly = _ringToDtsPolygon(circleRing, clipRegion.origin);
    if (circlePoly == null) return const [];
    final insideCircle = _safeIntersection(
      clipRegion.clipGeom,
      _ensureValid(circlePoly),
    );
    if (insideCircle == null || insideCircle.isEmpty()) {
      _lastTentaclesVoronoiKey = cacheKey;
      _lastTentaclesVoronoiResult = const [];
      return const [];
    }

    final result = _computeAllVoronoiCellsForClipGeom(
      landmarks: candidates,
      origin: clipRegion.origin,
      clipGeom: _ensureValid(insideCircle),
    );
    _lastTentaclesVoronoiKey = cacheKey;
    _lastTentaclesVoronoiResult = result;
    return result;
  }

  /// Computes the Voronoi cell polygons for [landmarks][targetIndex] clipped to
  /// [validPolygons] (when non-empty), [gameAreaPolygons], or a generous
  /// bounding box around [landmarks] when no game area is configured. Matches
  /// the exact region kept/eliminated by a landmark [MatchingQuestion].
  static List<GeoPolygon> matchingVoronoiPreviewPolygons({
    required List<List<GeoPoint>> gameAreaPolygons,
    List<GeoPolygon> validPolygons = const [],
    required List<GeoPoint> landmarks,
    required int targetIndex,
  }) {
    if (landmarks.isEmpty ||
        targetIndex < 0 ||
        targetIndex >= landmarks.length) {
      return const [];
    }
    if (_lastVoronoiTargetIndex == targetIndex &&
        identical(_lastVoronoiLandmarksRef, landmarks) &&
        identical(_lastVoronoiValidPolysRef, validPolygons) &&
        identical(_lastVoronoiAreaPolysRef, gameAreaPolygons)) {
      return _lastVoronoiPreviewResult;
    }
    final rawRings = gameAreaPolygons.where((r) => r.length >= 3).toList();
    final cacheKey = Object.hash(
      targetIndex,
      landmarks.length,
      landmarks[targetIndex],
      validPolygons.isEmpty ? 0 : _geoPolygonsHash(validPolygons),
      rawRings.isEmpty ? 0 : _ringsHash(rawRings),
      Object.hashAll(landmarks),
    );
    if (_lastVoronoiPreviewKey == cacheKey) {
      _lastVoronoiLandmarksRef = landmarks;
      _lastVoronoiTargetIndex = targetIndex;
      _lastVoronoiValidPolysRef = validPolygons;
      _lastVoronoiAreaPolysRef = gameAreaPolygons;
      return _lastVoronoiPreviewResult;
    }

    final clipRegion = _buildVoronoiClipRegion(
      rawRings: rawRings,
      validPolygons: validPolygons,
      landmarks: landmarks,
    );
    if (clipRegion == null) return const [];
    final origin = clipRegion.origin;
    final clipGeom = clipRegion.clipGeom;

    final voronoiCell = landmarks.length == 1
        ? clipGeom
        : _voronoiCellForIndex(
            targetIndex: targetIndex,
            points: landmarks,
            gameGeom: clipGeom,
            origin: origin,
          );
    final result = (voronoiCell == null || voronoiCell.isEmpty())
        ? const <GeoPolygon>[]
        : List<GeoPolygon>.unmodifiable(
            _extractPolygons(voronoiCell, origin),
          );
    _lastVoronoiPreviewKey = cacheKey;
    _lastVoronoiLandmarksRef = landmarks;
    _lastVoronoiTargetIndex = targetIndex;
    _lastVoronoiValidPolysRef = validPolygons;
    _lastVoronoiAreaPolysRef = gameAreaPolygons;
    _lastVoronoiPreviewResult = result;
    return result;
  }

  static dts.Geometry? _voronoiCellForIndex({
    required int targetIndex,
    required List<GeoPoint> points,
    required dts.Geometry gameGeom,
    required GeoPoint origin,
  }) {
    final target = points[targetIndex];
    final targetLocal = _toLocal(target, origin);
    final others = <({GeoPoint point, double dist})>[];
    for (var i = 0; i < points.length; i++) {
      if (i == targetIndex) continue;
      final other = points[i];
      final otherLocal = _toLocal(other, origin);
      final dx = otherLocal.x - targetLocal.x;
      final dy = otherLocal.y - targetLocal.y;
      final dist = math.sqrt(dx * dx + dy * dy);
      if (dist < 1.0) continue;
      others.add((point: other, dist: dist));
    }
    if (others.isEmpty) return gameGeom;
    others.sort((a, b) => a.dist.compareTo(b.dist));

    dts.Geometry? voronoiCell = gameGeom;
    for (final entry in others) {
      if (voronoiCell == null || voronoiCell.isEmpty()) break;
      final env = voronoiCell.getEnvelopeInternal();
      final maxDx = math.max(
        (targetLocal.x - env.minX).abs(),
        (targetLocal.x - env.maxX).abs(),
      );
      final maxDy = math.max(
        (targetLocal.y - env.minY).abs(),
        (targetLocal.y - env.maxY).abs(),
      );
      final maxRadius = math.sqrt(maxDx * maxDx + maxDy * maxDy);
      if (entry.dist > 2.05 * maxRadius + 500.0) {
        break;
      }
      final halfPlane = _halfPlaneBetween(
        pointA: target,
        pointB: entry.point,
        keepCloserToB: false,
        gameGeom: gameGeom,
        origin: origin,
      );
      if (halfPlane == null) continue;
      voronoiCell = _safeIntersection(voronoiCell, halfPlane);
      if (voronoiCell == null || voronoiCell.isEmpty()) break;
      voronoiCell = _ensureValid(voronoiCell);
    }
    return voronoiCell;
  }

  static dts.Geometry? _applyMatching(
    dts.Geometry currentValid,
    dts.Geometry gameGeom,
    MatchingQuestion q,
    GeoPoint origin, {
    double hidingZoneRadiusMeters = 500.0,
  }) {
    if (q.isAdministrativeBoundaryMatch) {
      if (q.districtPolygon.length < 3) return currentValid;
      final poly = _ringToDtsPolygon(q.districtPolygon, origin);
      if (poly == null) return currentValid;
      final validDistrict = _ensureValid(poly);
      return q.isSame
          ? _safeIntersection(currentValid, validDistrict)
          : _safeDifference(currentValid, validDistrict);
    }

    if (q.isStationNameLength) {
      if (q.landmarks.isEmpty ||
          q.landmarks.length != q.landmarkNames.length ||
          hidingZoneRadiusMeters <= 0) {
        return currentValid;
      }
      final targetLen = q.targetStationNameLength;
      if (targetLen == null) return currentValid;

      final matchingIndices = <int>[];
      final nonMatchingIndices = <int>[];
      for (var i = 0; i < q.landmarks.length; i++) {
        if (MatchingQuestion.stationNameLength(q.landmarkNames[i]) ==
            targetLen) {
          matchingIndices.add(i);
        } else {
          nonMatchingIndices.add(i);
        }
      }
      if (matchingIndices.isEmpty) {
        return q.isSame ? _gf.createPolygon() : currentValid;
      }

      final env = currentValid.getEnvelopeInternal();
      final relevantCount =
          q.isSame ? matchingIndices.length : q.landmarks.length;
      final segments = relevantCount <= 24 ? 72 : 36;
      final circleRadius =
          hidingZoneRadiusMeters / math.cos(math.pi / segments) + 1.0;
      final pad = circleRadius + 25.0;

      dts.Geometry? buildZonesUnion(List<int> indices) {
        final zones = <dts.Geometry>[];
        for (final idx in indices) {
          final localPt = _toLocal(q.landmarks[idx], origin);
          if (localPt.x < env.minX - pad ||
              localPt.x > env.maxX + pad ||
              localPt.y < env.minY - pad ||
              localPt.y > env.maxY + pad) {
            continue;
          }
          final ring = GeoMath.circleRing(
            q.landmarks[idx],
            circleRadius,
            segments: segments,
          );
          final circle = _ringToDtsPolygon(ring, origin);
          if (circle != null) {
            zones.add(circle);
          }
        }
        return _unionAll(zones);
      }

      final matchingUnion = buildZonesUnion(matchingIndices);
      if (matchingUnion == null || matchingUnion.isEmpty()) {
        return q.isSame ? _gf.createPolygon() : currentValid;
      }
      final validMatching = _ensureValid(matchingUnion);
      if (q.isSame) {
        return _safeIntersection(currentValid, validMatching);
      }
      // When stations with different name lengths have overlapping hiding
      // zones, a Hider hiding at a non-matching station can legally stand in
      // the overlap. Only subtract areas exclusive to matching stations.
      final nonMatchingUnion = nonMatchingIndices.isNotEmpty
          ? buildZonesUnion(nonMatchingIndices)
          : null;
      final elimGeom =
          (nonMatchingUnion != null && !nonMatchingUnion.isEmpty())
              ? (_safeDifference(validMatching, _ensureValid(nonMatchingUnion)) ??
                  validMatching)
              : validMatching;
      if (elimGeom.isEmpty()) return currentValid;
      return _safeDifference(currentValid, _ensureValid(elimGeom));
    }

    final targetIdx = q.seekerNearestLandmarkIndex;
    if (targetIdx == null) return currentValid;
    if (q.landmarks.length == 1) {
      return q.isSame ? currentValid : _gf.createPolygon();
    }

    final voronoiCell = _voronoiCellForIndex(
      targetIndex: targetIdx,
      points: q.landmarks,
      gameGeom: gameGeom,
      origin: origin,
    );
    if (voronoiCell == null || voronoiCell.isEmpty()) {
      return q.isSame ? _gf.createPolygon() : currentValid;
    }

    return q.isSame
        ? _safeIntersection(currentValid, voronoiCell)
        : _safeDifference(currentValid, voronoiCell);
  }

  static dts.Geometry? _applyTentacles(
    dts.Geometry currentValid,
    dts.Geometry gameGeom,
    TentacleQuestion q,
    GeoPoint origin,
  ) {
    final ring =
        GeoMath.circleRing(q.seekerPosition, q.radiusMeters, segments: 72);
    final circle = _ringToDtsPolygon(ring, origin);
    if (circle == null) return currentValid;
    final validCircle = _ensureValid(circle);

    if (!q.isInRange) {
      // Answer is "Not in range" -> eliminate circle around seeker
      return _safeDifference(currentValid, validCircle);
    }

    // Answer is [Name of place] -> keep circle AND Voronoi cell of that place
    // among the in-range candidate places.
    final insideCircle = _safeIntersection(currentValid, validCircle);
    if (insideCircle == null || insideCircle.isEmpty()) return insideCircle;

    final targetIdx = q.matchedCandidateIndex!;
    if (q.candidateLocations.length <= 1) {
      return insideCircle;
    }

    final voronoiCell = _voronoiCellForIndex(
      targetIndex: targetIdx,
      points: q.candidateLocations,
      gameGeom: gameGeom,
      origin: origin,
    );
    if (voronoiCell == null || voronoiCell.isEmpty()) {
      return _gf.createPolygon();
    }
    return _safeIntersection(_ensureValid(insideCircle), voronoiCell);
  }

  static dts.Geometry? _buildRingBand(
    List<GeoPoint> ring,
    double radiusMeters,
    GeoPoint origin, {
    bool closed = true,
  }) {
    if (ring.length < 2 || radiusMeters <= 0) return null;
    final localCoords = ring.map((p) => _toLocal(p, origin)).toList();
    final bandParts = <dts.Geometry>[];
    final r = radiusMeters;

    for (var i = 0; i < localCoords.length; i++) {
      final p0 = localCoords[i];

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

      // Edge rectangle of half-width r (skip closing segment for open polylines)
      if (!closed && i == localCoords.length - 1) continue;
      final p1 = localCoords[(i + 1) % localCoords.length];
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

    return _unionAll(bandParts);
  }

  static dts.Polygon _localCirclePolygon(
    double cx,
    double cy,
    double radiusMeters, {
    required int segments,
  }) {
    final trig = _unitCircle(segments);
    final cosT = trig.cos;
    final sinT = trig.sin;
    final coords = List<dts.Coordinate>.generate(
      segments + 1,
      (s) {
        final i = s == segments ? 0 : s;
        return dts.Coordinate(
          cx + radiusMeters * cosT[i],
          cy + radiusMeters * sinT[i],
        );
      },
      growable: false,
    );
    return _gf.createPolygon4(coords, false);
  }

  /// Fast, spatially-indexed buffer around a set of open polylines or closed
  /// rings in local metric coordinates. Culls lines outside [clipEnvelope],
  /// lightly simplifies dense OSM polylines with RDP, and unions all capsules
  /// in one STRtree [dts.CascadedPolygonUnion] pass.
  static dts.Geometry? _buildPolylinesBuffer(
    List<List<GeoPoint>> polylines,
    double radiusMeters,
    GeoPoint origin, {
    required bool closed,
    dts.Envelope? clipEnvelope,
  }) {
    if (polylines.isEmpty || radiusMeters <= 0) return null;
    final pad = radiusMeters + 50.0;
    final rdpTol = (radiusMeters * 0.015).clamp(8.0, 40.0);
    final simplifiedLines = <List<dts.Coordinate>>[];

    for (final poly in polylines) {
      if (poly.length < 2) continue;
      final rawLocal = <dts.Coordinate>[];
      var minX = double.infinity;
      var maxX = double.negativeInfinity;
      var minY = double.infinity;
      var maxY = double.negativeInfinity;
      for (final gp in poly) {
        final c = _toLocal(gp, origin);
        if (rawLocal.isNotEmpty &&
            (c.x - rawLocal.last.x).abs() < 0.25 &&
            (c.y - rawLocal.last.y).abs() < 0.25) {
          continue;
        }
        rawLocal.add(c);
        if (c.x < minX) minX = c.x;
        if (c.x > maxX) maxX = c.x;
        if (c.y < minY) minY = c.y;
        if (c.y > maxY) maxY = c.y;
      }
      if (rawLocal.length < 2) continue;
      if (clipEnvelope != null &&
          (maxX < clipEnvelope.minX - pad ||
              minX > clipEnvelope.maxX + pad ||
              maxY < clipEnvelope.minY - pad ||
              minY > clipEnvelope.maxY + pad)) {
        continue;
      }

      final coords = (closed && rawLocal.length >= 3)
          ? (rawLocal.length > 12
              ? _simplifyClosedLocal(
                  rawLocal,
                  toleranceMeters: rdpTol,
                  maxPoints: 90,
                )
              : rawLocal)
          : (rawLocal.length > 12
              ? _simplifyOpenLocal(rawLocal, toleranceMeters: rdpTol)
              : rawLocal);
      if (coords.length < 2) continue;
      simplifiedLines.add(coords);
    }

    if (simplifiedLines.isEmpty) return null;
    final totalVertices =
        simplifiedLines.fold<int>(0, (sum, l) => sum + l.length);
    final discSegs = totalVertices > 200 ? 8 : 12;
    final bandParts = <dts.Geometry>[];

    for (final coords in simplifiedLines) {
      for (var i = 0; i < coords.length; i++) {
        final p0 = coords[i];
        final isLastOpen = !closed && i == coords.length - 1;
        final p1 = isLastOpen ? p0 : coords[(i + 1) % coords.length];

        // Cull individual vertices/segments outside the expanded clip envelope.
        if (clipEnvelope != null) {
          final segMinX = math.min(p0.x, p1.x);
          final segMaxX = math.max(p0.x, p1.x);
          final segMinY = math.min(p0.y, p1.y);
          final segMaxY = math.max(p0.y, p1.y);
          if (segMaxX < clipEnvelope.minX - pad ||
              segMinX > clipEnvelope.maxX + pad ||
              segMaxY < clipEnvelope.minY - pad ||
              segMinY > clipEnvelope.maxY + pad) {
            continue;
          }
        }

        bandParts.add(
          _localCirclePolygon(p0.x, p0.y, radiusMeters, segments: discSegs),
        );
        if (isLastOpen) continue;
        final dx = p1.x - p0.x;
        final dy = p1.y - p0.y;
        final len = math.sqrt(dx * dx + dy * dy);
        if (len > 0.5) {
          final nx = (-dy / len) * radiusMeters;
          final ny = (dx / len) * radiusMeters;
          final c1 = dts.Coordinate(p0.x + nx, p0.y + ny);
          final c2 = dts.Coordinate(p1.x + nx, p1.y + ny);
          final c3 = dts.Coordinate(p1.x - nx, p1.y - ny);
          final c4 = dts.Coordinate(p0.x - nx, p0.y - ny);
          bandParts.add(_gf.createPolygon4([c1, c2, c3, c4, c1], false));
        }
      }
    }

    return _unionAll(bandParts);
  }

  static List<dts.Coordinate> _simplifyOpenLocal(
    List<dts.Coordinate> pts, {
    required double toleranceMeters,
  }) {
    if (pts.length <= 2) return pts;
    final tolSq = toleranceMeters * toleranceMeters;
    final keep = List<bool>.filled(pts.length, false);
    keep[0] = true;
    keep[pts.length - 1] = true;
    final stack = <(int, int)>[(0, pts.length - 1)];
    while (stack.isNotEmpty) {
      final (start, end) = stack.removeLast();
      if (end - start <= 1) continue;
      final a = pts[start];
      final b = pts[end];
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      final lenSq = dx * dx + dy * dy;
      var maxDistSq = -1.0;
      var maxIdx = start;
      for (var i = start + 1; i < end; i++) {
        final p = pts[i];
        double distSq;
        if (lenSq <= 1e-12) {
          final ex = p.x - a.x;
          final ey = p.y - a.y;
          distSq = ex * ex + ey * ey;
        } else {
          final t = (((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq)
              .clamp(0.0, 1.0);
          final ex = p.x - (a.x + t * dx);
          final ey = p.y - (a.y + t * dy);
          distSq = ex * ex + ey * ey;
        }
        if (distSq > maxDistSq) {
          maxDistSq = distSq;
          maxIdx = i;
        }
      }
      if (maxDistSq > tolSq) {
        keep[maxIdx] = true;
        stack.add((start, maxIdx));
        stack.add((maxIdx, end));
      }
    }
    return [
      for (var i = 0; i < pts.length; i++)
        if (keep[i]) pts[i],
    ];
  }

  static dts.Geometry? _applyMeasuring(
    dts.Geometry currentValid,
    dts.Geometry gameGeom,
    MeasuringQuestion q,
    GeoPoint origin, {
    required int baseKey,
    ElevationGrid? fallbackElevationGrid,
  }) {
    final effectiveGrid = q.isSeaLevelMeasuring && q.seaLevelPolygons.isEmpty
        ? ((q.elevationGrid?.isValid ?? false)
            ? q.elevationGrid
            : ((fallbackElevationGrid?.isValid ?? false)
                ? fallbackElevationGrid
                : null))
        : null;
    final maskKey = Object.hash(
      baseKey,
      'measuringMask',
      q.id,
      q.category,
      q.seekerPosition,
      q.landmarks.length,
      q.borderPolygons.length,
      q.waterPolylines.length,
      q.seekerElevationMeters,
      q.seaLevelPolygons.length,
      q.seekerNearestDistanceMeters,
      _elevationGridKey(effectiveGrid),
    );
    dts.Geometry? closerGeom = _lookupQuestionMask(maskKey);

    if (closerGeom == null) {
      if (q.isSeaLevelMeasuring) {
        if (q.seaLevelPolygons.isNotEmpty) {
          final parts = <dts.Geometry>[];
          for (final poly in q.seaLevelPolygons) {
            final dtsPoly = _geoPolygonToDtsPolygon(poly, origin);
            if (dtsPoly != null && !dtsPoly.isEmpty()) {
              parts.add(_ensureValid(dtsPoly));
            }
          }
          closerGeom = _unionAll(parts);
        } else {
          final grid = effectiveGrid;
          if (grid == null) return currentValid;
          closerGeom = _buildElevationCloserRegion(
            grid,
            q.seekerElevationMeters!,
            origin,
          );
        }
      } else {
        final seekerDist = q.seekerNearestDistanceMeters;
        if (seekerDist <= 0) return currentValid;
        final gameEnv = gameGeom.getEnvelopeInternal();

        if (q.borderPolygons.isNotEmpty) {
          closerGeom = _buildPolylinesBuffer(
            q.borderPolygons,
            seekerDist,
            origin,
            closed: true,
            clipEnvelope: gameEnv,
          );
        } else if (q.waterPolylines.isNotEmpty) {
          closerGeom = _buildPolylinesBuffer(
            q.waterPolylines,
            seekerDist,
            origin,
            closed: false,
            clipEnvelope: gameEnv,
          );
        } else {
          if (q.landmarks.isEmpty) return currentValid;
          final pad = seekerDist + 50.0;
          final activeCoords = <dts.Coordinate>[];
          for (final landmark in q.landmarks) {
            final localPt = _toLocal(landmark, origin);
            if (localPt.x < gameEnv.minX - pad ||
                localPt.x > gameEnv.maxX + pad ||
                localPt.y < gameEnv.minY - pad ||
                localPt.y > gameEnv.maxY + pad) {
              continue;
            }
            activeCoords.add(localPt);
          }
          if (activeCoords.isEmpty) {
            return q.isCloser ? _gf.createPolygon() : currentValid;
          }
          final segs = activeCoords.length <= 12
              ? 48
              : (activeCoords.length <= 40 ? 32 : 24);
          final circles = <dts.Geometry>[
            for (final c in activeCoords)
              _localCirclePolygon(c.x, c.y, seekerDist, segments: segs),
          ];
          closerGeom = _unionAll(circles);
        }
      }

      if (closerGeom != null && !closerGeom.isEmpty()) {
        // Clip cached mask to base gameGeom so subsequent intersections/differences
        // operate on compact polygons inside the play region.
        final clipped = _safeIntersection(gameGeom, closerGeom);
        closerGeom = (clipped != null && !clipped.isEmpty())
            ? _ensureValid(clipped)
            : _gf.createPolygon();
        _cacheQuestionMask(maskKey, closerGeom);
      } else {
        closerGeom = _gf.createPolygon();
        _cacheQuestionMask(maskKey, closerGeom);
      }
    }

    if (closerGeom.isEmpty()) {
      return q.isCloser ? _gf.createPolygon() : currentValid;
    }
    return q.isCloser
        ? _safeIntersection(currentValid, closerGeom)
        : _safeDifference(currentValid, closerGeom);
  }

  /// Extracts smoothed, simplified geographic polygons representing the region
  /// where `elevation <= thresholdMeters` (i.e. LOWER than the Seeker),
  /// optionally clipped to [clipPolygons] (the game area) so synced Lobby
  /// payloads stay compact and fast to render.
  static List<GeoPolygon> buildElevationContourPolygons({
    required ElevationGrid grid,
    required double thresholdMeters,
    List<List<GeoPoint>> clipPolygons = const [],
  }) {
    if (!grid.isValid) return const [];
    final validClips = clipPolygons.where((r) => r.length >= 3).toList();
    final origin = validClips.isNotEmpty
        ? _computeCentroid([for (final r in validClips) ...r])
        : GeoPoint(
            (grid.minLat + grid.maxLat) * 0.5,
            (grid.minLng + grid.maxLng) * 0.5,
          );

    var geom = _buildElevationCloserRegion(grid, thresholdMeters, origin);
    if (geom == null || geom.isEmpty()) return const [];

    if (validClips.isNotEmpty) {
      final clipGeoms = <dts.Geometry>[];
      for (final ring in validClips) {
        final p = _ringToDtsPolygon(ring, origin);
        if (p != null) clipGeoms.add(_ensureValid(p));
      }
      final clipUnion = _unionAll(clipGeoms);
      if (clipUnion != null && !clipUnion.isEmpty()) {
        geom = _safeIntersection(_ensureValid(geom), _ensureValid(clipUnion));
        if (geom == null || geom.isEmpty()) return const [];
      }
    }

    return _extractPolygons(_ensureValid(geom), origin);
  }

  static dts.Geometry? _geoPolygonToDtsPolygon(
    GeoPolygon poly,
    GeoPoint origin,
  ) {
    final shell = _ringToDtsPolygon(poly.outer, origin);
    if (shell == null) return null;
    dts.Geometry result = _ensureValid(shell);
    for (final h in poly.holes) {
      if (h.length < 3) continue;
      final holePoly = _ringToDtsPolygon(h, origin);
      if (holePoly == null) continue;
      final diff = _safeDifference(result, _ensureValid(holePoly));
      if (diff != null) {
        result = _ensureValid(diff);
      }
    }
    return result;
  }

  /// Extracts the smooth contour region where `elevation <= thresholdMeters`
  /// from [grid] using sentinel-padded, edge-stitched Marching Squares +
  /// Chaikin curve smoothing + RDP simplification.
  static dts.Geometry? _buildElevationCloserRegion(
    ElevationGrid grid,
    double thresholdMeters,
    GeoPoint origin,
  ) {
    if (!grid.isValid) return null;
    final rows = grid.rows;
    final cols = grid.cols;
    final dLat = (grid.maxLat - grid.minLat) / (rows - 1);
    final dLng = (grid.maxLng - grid.minLng) / (cols - 1);

    // Pad with a 1-cell +infinity sentinel border so every iso-contour loop is
    // guaranteed to close cleanly without open boundary-walking edge cases.
    final pRows = rows + 2;
    final pCols = cols + 2;
    const sentinel = 1e9;
    final epsLat = dLat * 0.001;
    final epsLng = dLng * 0.001;

    final lats = List<double>.generate(pRows, (pr) {
      if (pr == 0) return grid.minLat - epsLat;
      if (pr == pRows - 1) return grid.maxLat + epsLat;
      return grid.minLat + (pr - 1) * dLat;
    });
    final lngs = List<double>.generate(pCols, (pc) {
      if (pc == 0) return grid.minLng - epsLng;
      if (pc == pCols - 1) return grid.maxLng + epsLng;
      return grid.minLng + (pc - 1) * dLng;
    });

    final vals = List<double>.filled(pRows * pCols, sentinel);
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        var v = grid.elevationAt(r, c).toDouble();
        // Perturb exact threshold ties slightly inside so every straddling edge
        // has a single well-defined crossing and zero degenerate loops.
        if ((v - thresholdMeters).abs() < 1e-6) {
          v = thresholdMeters - 1e-4;
        }
        vals[(r + 1) * pCols + (c + 1)] = v;
      }
    }

    int hEdgeId(int pr, int pc) => (pr * pCols + pc) * 2;
    int vEdgeId(int pr, int pc) => (pr * pCols + pc) * 2 + 1;

    final edgeCoords = <int, dts.Coordinate>{};
    final nextEdge = <int, int>{};

    dts.Coordinate edgePoint(
      int edgeId,
      int rA,
      int cA,
      double vA,
      int rB,
      int cB,
      double vB,
    ) {
      final existing = edgeCoords[edgeId];
      if (existing != null) return existing;
      final denom = vB - vA;
      final t = denom.abs() < 1e-9
          ? 0.5
          : ((thresholdMeters - vA) / denom).clamp(0.0, 1.0);
      final lat = lats[rA] + (lats[rB] - lats[rA]) * t;
      final lng = lngs[cA] + (lngs[cB] - lngs[cA]) * t;
      final coord = _toLocal(GeoPoint(lat, lng), origin);
      edgeCoords[edgeId] = coord;
      return coord;
    }

    for (var pr = 0; pr < pRows - 1; pr++) {
      for (var pc = 0; pc < pCols - 1; pc++) {
        final v0 = vals[pr * pCols + pc];
        final v1 = vals[pr * pCols + pc + 1];
        final v2 = vals[(pr + 1) * pCols + pc + 1];
        final v3 = vals[(pr + 1) * pCols + pc];

        final mask = (v0 <= thresholdMeters ? 1 : 0) |
            (v1 <= thresholdMeters ? 2 : 0) |
            (v2 <= thresholdMeters ? 4 : 0) |
            (v3 <= thresholdMeters ? 8 : 0);
        if (mask == 0 || mask == 15) continue;

        int e0() {
          final id = hEdgeId(pr, pc);
          edgePoint(id, pr, pc, v0, pr, pc + 1, v1);
          return id;
        }

        int e1() {
          final id = vEdgeId(pr, pc + 1);
          edgePoint(id, pr, pc + 1, v1, pr + 1, pc + 1, v2);
          return id;
        }

        int e2() {
          final id = hEdgeId(pr + 1, pc);
          edgePoint(id, pr + 1, pc, v3, pr + 1, pc + 1, v2);
          return id;
        }

        int e3() {
          final id = vEdgeId(pr, pc);
          edgePoint(id, pr, pc, v0, pr + 1, pc, v3);
          return id;
        }

        void addSeg(int from, int to) {
          nextEdge[from] = to;
        }

        // Every directed segment keeps the `elevation <= thresholdMeters`
        // interior on its LEFT (so outer valleys are CCW and hilltop holes CW).
        switch (mask) {
          case 1:
            addSeg(e0(), e3());
          case 2:
            addSeg(e1(), e0());
          case 3:
            addSeg(e1(), e3());
          case 4:
            addSeg(e2(), e1());
          case 5:
            final vCenter = (v0 + v1 + v2 + v3) * 0.25;
            if (vCenter <= thresholdMeters) {
              addSeg(e0(), e1());
              addSeg(e2(), e3());
            } else {
              addSeg(e0(), e3());
              addSeg(e2(), e1());
            }
          case 6:
            addSeg(e2(), e0());
          case 7:
            addSeg(e2(), e3());
          case 8:
            addSeg(e3(), e2());
          case 9:
            addSeg(e0(), e2());
          case 10:
            final vCenter = (v0 + v1 + v2 + v3) * 0.25;
            if (vCenter <= thresholdMeters) {
              addSeg(e3(), e0());
              addSeg(e1(), e2());
            } else {
              addSeg(e1(), e0());
              addSeg(e3(), e2());
            }
          case 11:
            addSeg(e1(), e2());
          case 12:
            addSeg(e3(), e1());
          case 13:
            addSeg(e0(), e1());
          case 14:
            addSeg(e3(), e0());
        }
      }
    }

    if (nextEdge.isEmpty) return null;

    // Estimate cell size in meters for adaptive smoothing & speckle filtering.
    final c00 = _toLocal(GeoPoint(grid.minLat, grid.minLng), origin);
    final c11 = _toLocal(GeoPoint(grid.minLat + dLat, grid.minLng + dLng), origin);
    final cellW = (c11.x - c00.x).abs();
    final cellH = (c11.y - c00.y).abs();
    final cellSpan = math.max(math.min(cellW, cellH), 5.0);
    final minLoopAreaSqM = math.max(cellW * cellH * 0.15, 250.0);
    final rdpToleranceMeters = (cellSpan * 0.12).clamp(4.0, 25.0);

    // Walk all closed loops in O(E) time.
    final visited = <int>{};
    final loops = <({List<dts.Coordinate> coords, double signedArea})>[];
    for (final startId in nextEdge.keys) {
      if (!visited.add(startId)) continue;
      final raw = <dts.Coordinate>[];
      var cur = startId;
      while (true) {
        final pt = edgeCoords[cur];
        if (pt != null) raw.add(pt);
        final nxt = nextEdge[cur];
        if (nxt == null || nxt == startId) break;
        if (!visited.add(nxt)) break;
        cur = nxt;
      }
      if (raw.length < 3) continue;
      final area = _signedAreaLocal(raw);
      if (area.abs() < minLoopAreaSqM) continue;

      // Apply 2 passes of Chaikin corner-cutting to remove stair-step kinks,
      // then simplify with local RDP to keep polygon counts light & crisp.
      var smoothed = _chaikinSmoothClosed(raw, passes: 2);
      smoothed = _simplifyClosedLocal(
        smoothed,
        toleranceMeters: rdpToleranceMeters,
        maxPoints: 120,
      );
      if (smoothed.length < 3) continue;
      loops.add((coords: smoothed, signedArea: area));
    }

    if (loops.isEmpty) return null;

    // Sort largest |area| first so arbitrary nesting (valley -> hilltop hole ->
    // crater valley) resolves cleanly via sequential union / difference.
    loops.sort((a, b) => b.signedArea.abs().compareTo(a.signedArea.abs()));

    dts.Geometry? result;
    for (final loop in loops) {
      final closed = List<dts.Coordinate>.from(loop.coords)
        ..add(loop.coords.first);
      final poly = _ensureValid(_gf.createPolygon4(closed, false));
      if (poly.isEmpty() || poly.getArea() < 1e-2) continue;
      if (loop.signedArea > 0) {
        result = result == null
            ? poly
            : _ensureValid(_safeUnion(result, poly) ?? result);
      } else if (result != null) {
        final diff = _safeDifference(result, poly);
        if (diff != null) {
          result = _ensureValid(diff);
        }
      }
    }
    return result;
  }

  static double _signedAreaLocal(List<dts.Coordinate> ring) {
    if (ring.length < 3) return 0;
    var sum = 0.0;
    for (var i = 0; i < ring.length; i++) {
      final a = ring[i];
      final b = ring[(i + 1) % ring.length];
      sum += (a.x * b.y) - (b.x * a.y);
    }
    return sum * 0.5;
  }

  static List<dts.Coordinate> _chaikinSmoothClosed(
    List<dts.Coordinate> ring, {
    int passes = 2,
  }) {
    var current = ring;
    for (var pass = 0; pass < passes; pass++) {
      if (current.length < 3 || current.length > 600) break;
      final next = <dts.Coordinate>[];
      final n = current.length;
      for (var i = 0; i < n; i++) {
        final p0 = current[i];
        final p1 = current[(i + 1) % n];
        next.add(
          dts.Coordinate(
            0.75 * p0.x + 0.25 * p1.x,
            0.75 * p0.y + 0.25 * p1.y,
          ),
        );
        next.add(
          dts.Coordinate(
            0.25 * p0.x + 0.75 * p1.x,
            0.25 * p0.y + 0.75 * p1.y,
          ),
        );
      }
      current = next;
    }
    return current;
  }

  static List<dts.Coordinate> _simplifyClosedLocal(
    List<dts.Coordinate> ring, {
    required double toleranceMeters,
    int maxPoints = 120,
  }) {
    if (ring.length <= 4) return ring;

    List<dts.Coordinate> rdp(List<dts.Coordinate> pts, double tol) {
      if (pts.length <= 2) return pts;
      final a = pts.first;
      final b = pts.last;
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      final lenSq = dx * dx + dy * dy;
      var maxDistSq = -1.0;
      var maxIdx = 0;
      for (var i = 1; i < pts.length - 1; i++) {
        final p = pts[i];
        double distSq;
        if (lenSq <= 1e-12) {
          final ex = p.x - a.x;
          final ey = p.y - a.y;
          distSq = ex * ex + ey * ey;
        } else {
          final t = (((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq)
              .clamp(0.0, 1.0);
          final px = a.x + t * dx;
          final py = a.y + t * dy;
          final ex = p.x - px;
          final ey = p.y - py;
          distSq = ex * ex + ey * ey;
        }
        if (distSq > maxDistSq) {
          maxDistSq = distSq;
          maxIdx = i;
        }
      }
      if (maxDistSq > tol * tol) {
        final left = rdp(pts.sublist(0, maxIdx + 1), tol);
        final right = rdp(pts.sublist(maxIdx), tol);
        return [...left.sublist(0, left.length - 1), ...right];
      }
      return [a, b];
    }

    // Split closed loop at the pair of farthest vertices for clean RDP
    final closed = [...ring, ring.first];
    var tol = toleranceMeters;
    var simplified = rdp(closed, tol);
    while (simplified.length - 1 > maxPoints && tol < 5000.0) {
      tol *= 1.5;
      simplified = rdp(closed, tol);
    }
    if (simplified.length > 1 && simplified.first == simplified.last) {
      simplified.removeLast();
    }
    return simplified.length >= 3 ? simplified : ring;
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
    dts.Geometry? raw;
    try {
      raw = op(a, b);
    } catch (_) {
      try {
        raw = op(_ensureValid(a), _ensureValid(b));
      } catch (_) {
        for (final scale in [100.0, 10.0, 1.0, 0.1]) {
          try {
            final pm = dts.PrecisionModel.fixed(scale);
            final ra = dts.GeometryPrecisionReducer.reduce2(_ensureValid(a), pm);
            final rb = dts.GeometryPrecisionReducer.reduce2(_ensureValid(b), pm);
            if (ra != null && rb != null) {
              raw = op(_ensureValid(ra), _ensureValid(rb));
              break;
            }
          } catch (_) {
            // Try coarser snap tolerance
          }
        }
      }
    }
    return raw == null ? null : _cleanDtsSpikes(raw);
  }

  static bool _isLocalHairpin(
    dts.Coordinate prev,
    dts.Coordinate curr,
    dts.Coordinate next,
  ) {
    final ax = prev.x - curr.x;
    final ay = prev.y - curr.y;
    final bx = next.x - curr.x;
    final by = next.y - curr.y;
    final laSq = ax * ax + ay * ay;
    final lbSq = bx * bx + by * by;
    if (laSq < 1e-8 || lbSq < 1e-8) return true;
    final dot = ax * bx + ay * by;
    if (dot <= 0) return false;
    final la = math.sqrt(laSq);
    final lb = math.sqrt(lbSq);
    final cross = (ax * by - ay * bx).abs();
    final sinTheta = cross / (la * lb);
    final perpMeters = cross / math.max(la, lb);
    return sinTheta < 1e-4 && perpMeters < 0.05;
  }

  /// Removes consecutive duplicate vertices and 180° zero-width backtracking
  /// hairpin spikes (`prev -> curr -> next` doubling back along the same line)
  /// that `dts` `OverlayNG` can emit along shared clipped boundaries in O(N).
  static List<dts.Coordinate> _stripHairpinSpikesLocal(
    List<dts.Coordinate> raw,
  ) {
    if (raw.length < 3) return raw;
    final stack = <dts.Coordinate>[];
    for (final c in raw) {
      if (stack.isNotEmpty &&
          (c.x - stack.last.x).abs() <= 1e-4 &&
          (c.y - stack.last.y).abs() <= 1e-4) {
        continue;
      }
      while (stack.length >= 2 &&
          _isLocalHairpin(stack[stack.length - 2], stack.last, c)) {
        stack.removeLast();
      }
      if (stack.isNotEmpty &&
          (c.x - stack.last.x).abs() <= 1e-4 &&
          (c.y - stack.last.y).abs() <= 1e-4) {
        continue;
      }
      stack.add(c);
    }
    while (stack.length > 1 &&
        (stack.first.x - stack.last.x).abs() <= 1e-4 &&
        (stack.first.y - stack.last.y).abs() <= 1e-4) {
      stack.removeLast();
    }
    var start = 0;
    while (stack.length - start >= 3) {
      final first = stack[start];
      final second = stack[start + 1];
      final last = stack.last;
      final prevLast = stack[stack.length - 2];
      if (_isLocalHairpin(prevLast, last, first)) {
        stack.removeLast();
      } else if (_isLocalHairpin(last, first, second)) {
        start++;
      } else {
        break;
      }
    }
    return start == 0 ? stack : stack.sublist(start);
  }

  static List<dts.Coordinate> _openRingCoords(dts.LinearRing ring) {
    final coords = ring.getCoordinates();
    if (coords.length <= 1) return const [];
    final limit =
        coords.first == coords.last ? coords.length - 1 : coords.length;
    return [for (var i = 0; i < limit; i++) coords[i]];
  }

  static dts.Geometry _cleanDtsSpikes(dts.Geometry geom) {
    if (geom.isEmpty()) return geom;
    if (geom is! dts.Polygon && geom is! dts.GeometryCollection) return geom;

    final polys = <dts.Polygon>[];
    var anyChanged = false;
    var sawNonPolygonal = false;

    void collect(dts.Geometry g) {
      if (g.isEmpty()) return;
      if (g is dts.Polygon) {
        final rawOuter = _openRingCoords(g.getExteriorRing());
        final cleanOuter = _stripHairpinSpikesLocal(rawOuter);
        final outerChanged = cleanOuter.length != rawOuter.length;
        if (cleanOuter.length < 3) {
          anyChanged = true;
          return;
        }

        final numHoles = g.getNumInteriorRing();
        final cleanHoles = <dts.LinearRing>[];
        var holesChanged = false;
        for (var i = 0; i < numHoles; i++) {
          final rawHole = _openRingCoords(g.getInteriorRingN(i));
          final cleanHole = _stripHairpinSpikesLocal(rawHole);
          final holeChanged = cleanHole.length != rawHole.length;
          if (holeChanged) holesChanged = true;
          if (cleanHole.length >= 3) {
            cleanHoles.add(
              holeChanged
                  ? _gf.createLinearRings([...cleanHole, cleanHole.first])
                  : g.getInteriorRingN(i),
            );
          }
        }

        if (!outerChanged && !holesChanged) {
          polys.add(g);
        } else {
          anyChanged = true;
          final extRing =
              _gf.createLinearRings([...cleanOuter, cleanOuter.first]);
          polys.add(_gf.createPolygon(extRing, cleanHoles));
        }
      } else if (g is dts.GeometryCollection) {
        for (var i = 0; i < g.getNumGeometries(); i++) {
          collect(g.getGeometryN(i));
        }
      } else {
        sawNonPolygonal = true;
      }
    }

    collect(geom);
    if (!anyChanged || sawNonPolygonal) return geom;
    if (polys.isEmpty) return _gf.createPolygon();
    return polys.length == 1 ? polys.first : _gf.createMultiPolygon(polys);
  }

  static dts.Geometry _removeTinySliverHoles(
    dts.Geometry geom, {
    double maxHoleAreaSqM = 1e6,
  }) {
    final polys = <dts.Polygon>[];
    var removedAny = false;

    void collect(dts.Geometry g) {
      if (g.isEmpty()) return;
      if (g is dts.Polygon) {
        final numHoles = g.getNumInteriorRing();
        if (numHoles == 0) {
          polys.add(g);
          return;
        }
        final keptHoles = <dts.LinearRing>[];
        for (var i = 0; i < numHoles; i++) {
          final hole = g.getInteriorRingN(i);
          final holeArea = _signedAreaLocal(hole.getCoordinates()).abs();
          if (holeArea >= maxHoleAreaSqM) {
            keptHoles.add(hole);
          } else {
            removedAny = true;
          }
        }
        if (keptHoles.length == numHoles) {
          polys.add(g);
        } else {
          polys.add(_gf.createPolygon(g.getExteriorRing(), keptHoles));
        }
      } else if (g is dts.GeometryCollection) {
        for (var i = 0; i < g.getNumGeometries(); i++) {
          collect(g.getGeometryN(i));
        }
      }
    }

    collect(geom);
    if (!removedAny || polys.isEmpty) return geom;
    return polys.length == 1
        ? _ensureValid(polys.first)
        : _ensureValid(_gf.createMultiPolygon(polys));
  }

  static dts.Geometry _ensureValid(dts.Geometry geom) {
    try {
      if (geom.isEmpty()) return geom;
      if (geom.isValid()) return geom;
      return dts.GeometryFixer.fix(geom);
    } catch (_) {
      for (final scale in [100.0, 10.0]) {
        try {
          final reduced = dts.GeometryPrecisionReducer.reduce2(
            geom,
            dts.PrecisionModel.fixed(scale),
          );
          if (reduced != null && !reduced.isEmpty()) {
            return reduced.isValid() ? reduced : dts.GeometryFixer.fix(reduced);
          }
        } catch (_) {
          // Try coarser snap tolerance
        }
      }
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

  static List<GeoPolygon> _extractPolygons(
    dts.Geometry geom,
    GeoPoint origin,
  ) {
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

  static List<GeoPoint> _ringToGeo(
    dts.LinearRing ring,
    GeoPoint origin,
  ) {
    final open = _openRingCoords(ring);
    if (open.length < 3) return const [];
    final cleaned = _stripHairpinSpikesLocal(open);
    if (cleaned.length < 3) return const [];
    final pts = <GeoPoint>[];
    for (final c in cleaned) {
      final gp = _toGeo(c.x, c.y, origin);
      if (pts.isEmpty || pts.last != gp) {
        pts.add(gp);
      }
    }
    if (pts.length > 1 && pts.first == pts.last) {
      pts.removeLast();
    }
    return pts;
  }

  static GeoPoint _computeCentroid(List<GeoPoint> points) =>
      GeoMath.ringCentroid(points);

  static double _maxLocalExtent(List<GeoPoint> points, GeoPoint origin) {
    var maxDist = 0.0;
    for (final p in points) {
      final c = _toLocal(p, origin);
      maxDist = math.max(maxDist, math.sqrt(c.x * c.x + c.y * c.y));
    }
    return maxDist;
  }

  static double _cosForOrigin(GeoPoint origin) {
    if (_lastCosOriginLat == origin.latitude) return _lastCosLat0;
    _lastCosOriginLat = origin.latitude;
    _lastCosLat0 = math.cos(GeoMath.toRadians(origin.latitude));
    return _lastCosLat0;
  }

  static dts.Coordinate _toLocal(GeoPoint p, GeoPoint origin) {
    final cosLat0 = _cosForOrigin(origin);
    final x = GeoMath.earthRadiusMeters *
        GeoMath.toRadians(p.longitude - origin.longitude) *
        cosLat0;
    final y = GeoMath.earthRadiusMeters *
        GeoMath.toRadians(p.latitude - origin.latitude);
    return dts.Coordinate(x, y);
  }

  static GeoPoint _toGeo(double x, double y, GeoPoint origin) {
    final cosLat0 = _cosForOrigin(origin);
    final lat = origin.latitude + GeoMath.toDegrees(y / GeoMath.earthRadiusMeters);
    final lng = origin.longitude +
        GeoMath.toDegrees(x / (GeoMath.earthRadiusMeters * cosLat0));
    return GeoPoint(lat, lng);
  }
}
