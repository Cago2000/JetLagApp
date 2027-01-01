import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dart_earcut/dart_earcut.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:material_ui/material_ui.dart';

import '../models/geo_models.dart';
import '../models/question_models.dart';
import '../models/station_models.dart';
import 'map_overlays_builder.dart';

/// Shared map-rotation transformer matching `flutter_map`'s internal layer
/// transform so custom canvas layers stay pixel-aligned under map rotation.
class _MapLayerTransform extends StatelessWidget {
  const _MapLayerTransform({required this.camera, required this.child});

  final MapCamera camera;
  final Widget child;

  @override
  Widget build(BuildContext context) => OverflowBox(
        minWidth: camera.size.width,
        maxWidth: camera.size.width,
        minHeight: camera.size.height,
        maxHeight: camera.size.height,
        child: Transform.rotate(angle: camera.rotationRad, child: child),
      );
}

// =============================================================================
// 1. GPU-Accelerated Polygon + Batched Border Layer
// =============================================================================

class _FillBatch {
  _FillBatch({required this.vertices, required this.paint});

  final ui.Vertices vertices;
  final Paint paint;
}

class _BorderBatch {
  _BorderBatch({
    required this.path,
    required this.paint,
    required this.screenStrokeWidth,
  });

  final Path path;
  final Paint paint;
  final double screenStrokeWidth;
}

class _VertexBatchAccumulator {
  _VertexBatchAccumulator(this.color);

  final Color color;
  final List<double> _positions = <double>[];
  final List<int> _indices = <int>[];
  final List<_FillBatch> _flushed = <_FillBatch>[];
  int _vertexCount = 0;

  static const int _maxVerticesPerBatch = 60000;

  void addTriangulated(Float64List coords, List<int> triIndices) {
    final numVerts = coords.length ~/ 2;
    if (numVerts < 3 || triIndices.isEmpty) return;
    if (_vertexCount > 0 && _vertexCount + numVerts > _maxVerticesPerBatch) {
      _flush();
    }
    final base = _vertexCount;
    for (var i = 0; i < coords.length; i++) {
      _positions.add(coords[i]);
    }
    for (var i = 0; i < triIndices.length; i++) {
      _indices.add(base + triIndices[i]);
    }
    _vertexCount += numVerts;
  }

  void _flush() {
    if (_vertexCount == 0 || _indices.isEmpty) return;
    final pos = Float32List(_positions.length);
    for (var i = 0; i < _positions.length; i++) {
      pos[i] = _positions[i];
    }
    final idx = Uint16List.fromList(_indices);
    final verts = ui.Vertices.raw(
      ui.VertexMode.triangles,
      pos,
      indices: idx,
    );
    final paint = Paint()
      ..style = PaintingStyle.fill
      ..color = color
      // Avoid faint diagonal hairline seams along shared interior triangle edges
      // when rendering translucent fills; outer crispness comes from borders.
      ..isAntiAlias = false;
    _flushed.add(_FillBatch(vertices: verts, paint: paint));
    _positions.clear();
    _indices.clear();
    _vertexCount = 0;
  }

  List<_FillBatch> finish() {
    _flush();
    return _flushed;
  }
}

/// Pre-triangulated GPU fill batches and world-space border paths cached in
/// local zoom-12 Web Mercator units around ([refWx], [refWy]).
class FastRegionScene {
  FastRegionScene._(
    this._fillBatches,
    this._borderBatches, {
    required this.crs,
    required this.refWx,
    required this.refWy,
    required this.totalTriangles,
  });

  static const double refScale = 1048576.0; // 256 * 2^12 (zoom-12 pixel units)

  final Crs crs;
  final double refWx;
  final double refWy;
  final List<_FillBatch> _fillBatches;
  final List<_BorderBatch> _borderBatches;
  final int totalTriangles;

  int get fillBatchCount => _fillBatches.length;
  int get borderBatchCount => _borderBatches.length;

  bool _disposed = false;
  bool get isEmpty => _fillBatches.isEmpty && _borderBatches.isEmpty;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final b in _fillBatches) {
      b.vertices.dispose();
    }
  }

  static int _effectiveRingLength(List<GeoPoint> ring) {
    var len = ring.length;
    while (len >= 2 && ring[0] == ring[len - 1]) {
      len--;
    }
    return len;
  }

  static ({double refWx, double refWy}) _computeAnchor(
    Crs crs,
    List<List<GeoPoint>> primaryRings,
    List<GeoPolygon> fallbackPolys,
  ) {
    var minX = double.infinity;
    var maxX = double.negativeInfinity;
    var minY = double.infinity;
    var maxY = double.negativeInfinity;

    void scanRing(List<GeoPoint> ring) {
      for (final p in ring) {
        final (wx, wy) = crs.latLngToXY(LatLng(p.latitude, p.longitude), 1.0);
        if (wx < minX) minX = wx;
        if (wx > maxX) maxX = wx;
        if (wy < minY) minY = wy;
        if (wy > maxY) maxY = wy;
      }
    }

    for (final ring in primaryRings) {
      if (ring.length >= 3) scanRing(ring);
    }
    if (!minX.isFinite) {
      for (final poly in fallbackPolys) {
        scanRing(poly.outer);
      }
    }
    if (!minX.isFinite) {
      return (refWx: 0.5, refWy: 0.5);
    }
    return (refWx: (minX + maxX) * 0.5, refWy: (minY + maxY) * 0.5);
  }

  static bool _isProjectedHairpin(
    ({double x, double y}) prev,
    ({double x, double y}) curr,
    ({double x, double y}) next,
  ) {
    final ax = prev.x - curr.x;
    final ay = prev.y - curr.y;
    final bx = next.x - curr.x;
    final by = next.y - curr.y;
    final laSq = ax * ax + ay * ay;
    final lbSq = bx * bx + by * by;
    if (laSq < 1e-12 || lbSq < 1e-12) return true;
    final dot = ax * bx + ay * by;
    if (dot <= 0) return false;
    final la = math.sqrt(laSq);
    final lb = math.sqrt(lbSq);
    final cross = (ax * by - ay * bx).abs();
    final sinTheta = cross / (la * lb);
    final perpPx = cross / math.max(la, lb);
    return sinTheta < 1e-4 && perpPx < 1e-3;
  }

  static List<({double x, double y})> _projectCleanRing(
    List<GeoPoint> ring,
    Crs crs,
    double refWx,
    double refWy,
  ) {
    final len = _effectiveRingLength(ring);
    if (len < 3) return const [];
    // Single-pass O(N) stack collapse of consecutive duplicates and 180°
    // backtracking hairpin spikes so Earcut never emits stray triangles.
    final stack = <({double x, double y})>[];
    for (var i = 0; i < len; i++) {
      final p = ring[i];
      final (wx, wy) = crs.latLngToXY(LatLng(p.latitude, p.longitude), 1.0);
      final pt = (x: (wx - refWx) * refScale, y: (wy - refWy) * refScale);
      if (stack.isNotEmpty &&
          (pt.x - stack.last.x).abs() <= 1e-6 &&
          (pt.y - stack.last.y).abs() <= 1e-6) {
        continue;
      }
      while (stack.length >= 2 &&
          _isProjectedHairpin(stack[stack.length - 2], stack.last, pt)) {
        stack.removeLast();
      }
      if (stack.isNotEmpty &&
          (pt.x - stack.last.x).abs() <= 1e-6 &&
          (pt.y - stack.last.y).abs() <= 1e-6) {
        continue;
      }
      stack.add(pt);
    }
    while (stack.length > 1 &&
        (stack.first.x - stack.last.x).abs() <= 1e-6 &&
        (stack.first.y - stack.last.y).abs() <= 1e-6) {
      stack.removeLast();
    }
    var start = 0;
    while (stack.length - start >= 3) {
      final first = stack[start];
      final second = stack[start + 1];
      final last = stack.last;
      final prevLast = stack[stack.length - 2];
      if (_isProjectedHairpin(prevLast, last, first)) {
        stack.removeLast();
      } else if (_isProjectedHairpin(last, first, second)) {
        start++;
      } else {
        break;
      }
    }
    final remaining = stack.length - start;
    if (remaining < 3) return const [];
    return start == 0 ? stack : stack.sublist(start);
  }

  static void _addPolygonToAccumulator(
    _VertexBatchAccumulator acc,
    List<GeoPoint> outer,
    List<List<GeoPoint>> holes,
    Crs crs,
    double refWx,
    double refWy,
    void Function(int triangles) onTriangles,
  ) {
    final cleanOuter = _projectCleanRing(outer, crs, refWx, refWy);
    if (cleanOuter.length < 3) return;

    final cleanHoles = <List<({double x, double y})>>[];
    var totalVerts = cleanOuter.length;
    for (final h in holes) {
      final cleanH = _projectCleanRing(h, crs, refWx, refWy);
      if (cleanH.length >= 3) {
        cleanHoles.add(cleanH);
        totalVerts += cleanH.length;
      }
    }

    final coords = Float64List(totalVerts * 2);
    var offset = 0;
    for (final pt in cleanOuter) {
      coords[offset++] = pt.x;
      coords[offset++] = pt.y;
    }

    List<int>? holeIndices;
    if (cleanHoles.isNotEmpty) {
      holeIndices = List<int>.filled(cleanHoles.length, 0);
      var hIdx = 0;
      var cursor = cleanOuter.length;
      for (final h in cleanHoles) {
        holeIndices[hIdx++] = cursor;
        cursor += h.length;
        for (final pt in h) {
          coords[offset++] = pt.x;
          coords[offset++] = pt.y;
        }
      }
    }

    final triIndices = Earcut.triangulateRaw(coords, holeIndices: holeIndices);
    if (triIndices.isEmpty) return;
    acc.addTriangulated(coords, triIndices);
    onTriangles(triIndices.length ~/ 3);
  }

  static void _addRingToPath(
    Path path,
    List<GeoPoint> ring,
    Crs crs,
    double refWx,
    double refWy,
  ) {
    final len = _effectiveRingLength(ring);
    if (len < 3) return;
    final p0 = ring[0];
    final (wx0, wy0) = crs.latLngToXY(LatLng(p0.latitude, p0.longitude), 1.0);
    path.moveTo((wx0 - refWx) * refScale, (wy0 - refWy) * refScale);
    for (var i = 1; i < len; i++) {
      final p = ring[i];
      final (wx, wy) = crs.latLngToXY(LatLng(p.latitude, p.longitude), 1.0);
      path.lineTo((wx - refWx) * refScale, (wy - refWy) * refScale);
    }
    path.close();
  }

  /// Builds a cached GPU scene for multi-city fills, outside mask, eliminated
  /// areas, and batched borders.
  static FastRegionScene build({
    required Crs crs,
    required List<SelectedRegion> cityRegions,
    required List<List<GeoPoint>> fallbackPolygons,
    required RegionAnalysis? analysis,
    required bool isJetLagTheme,
    required double multiCityFillAlpha,
    required double singleCityFillAlpha,
    required double singleCityBorderWidth,
    bool fillEliminatedPolygons = true,
  }) {
    final hasMultipleCities = cityRegions.length > 1;
    final anchorRings = <List<GeoPoint>>[
      for (final r in cityRegions)
        if (r.points.length >= 3) r.points,
      if (cityRegions.isEmpty) ...fallbackPolygons,
    ];
    final fallbackAnchorPolys = <GeoPolygon>[
      if (analysis != null) ...analysis.validPolygons,
      if (analysis != null) ...analysis.eliminatedPolygons,
      if (analysis != null) ...analysis.outsideMaskPolygons,
    ];
    final (:refWx, :refWy) = _computeAnchor(
      crs,
      anchorRings,
      fallbackAnchorPolys,
    );

    final fillBatches = <_FillBatch>[];
    final borderBatches = <_BorderBatch>[];
    var totalTriangles = 0;

    // 1. Multi-city tinted fills (grouped by palette color -> <= 8 draw calls)
    final cityColors =
        hasMultipleCities ? cityColorsForRegions(cityRegions) : const <Color>[];
    if (hasMultipleCities && multiCityFillAlpha > 0) {
      final cityFillGroups = <int, _VertexBatchAccumulator>{};
      for (var i = 0; i < cityRegions.length; i++) {
        final ring = cityRegions[i].points;
        if (ring.length < 3) continue;
        final color = cityColors[i].withValues(alpha: multiCityFillAlpha);
        final acc = cityFillGroups.putIfAbsent(
          color.toARGB32(),
          () => _VertexBatchAccumulator(color),
        );
        _addPolygonToAccumulator(
          acc,
          ring,
          const [],
          crs,
          refWx,
          refWy,
          (t) => totalTriangles += t,
        );
      }
      for (final acc in cityFillGroups.values) {
        fillBatches.addAll(acc.finish());
      }
    }

    // 2. Outside mask & eliminated polygons (from MapGeometryEngine analysis)
    if (analysis != null) {
      if (analysis.outsideMaskPolygons.isNotEmpty) {
        final acc = _VertexBatchAccumulator(
          Colors.black.withValues(alpha: 0.40),
        );
        for (final poly in analysis.outsideMaskPolygons) {
          _addPolygonToAccumulator(
            acc,
            poly.outer,
            poly.holes,
            crs,
            refWx,
            refWy,
            (t) => totalTriangles += t,
          );
        }
        fillBatches.addAll(acc.finish());
      }

      if (analysis.eliminatedPolygons.isNotEmpty) {
        final elimFillAcc = fillEliminatedPolygons
            ? _VertexBatchAccumulator(
                Colors.red.withValues(alpha: 0.32),
              )
            : null;
        final elimBorderPath = Path();
        for (final poly in analysis.eliminatedPolygons) {
          if (elimFillAcc != null) {
            _addPolygonToAccumulator(
              elimFillAcc,
              poly.outer,
              poly.holes,
              crs,
              refWx,
              refWy,
              (t) => totalTriangles += t,
            );
          }
          _addRingToPath(elimBorderPath, poly.outer, crs, refWx, refWy);
          for (final hole in poly.holes) {
            _addRingToPath(elimBorderPath, hole, crs, refWx, refWy);
          }
        }
        if (elimFillAcc != null) {
          fillBatches.addAll(elimFillAcc.finish());
        }
        borderBatches.add(
          _BorderBatch(
            path: elimBorderPath,
            screenStrokeWidth: fillEliminatedPolygons ? 1.2 : 1.8,
            paint: Paint()
              ..style = PaintingStyle.stroke
              ..color = Colors.red.shade700.withValues(
                alpha: fillEliminatedPolygons ? 0.75 : 0.90,
              )
              ..strokeJoin = StrokeJoin.round
              ..strokeCap = StrokeCap.round
              ..isAntiAlias = true,
          ),
        );
      }
    }

    // 3. Single-city fill & border (or multi-city borders grouped by color)
    if (!hasMultipleCities) {
      final singlePolys = analysis != null
          ? analysis.validPolygons
          : [
              for (final p in fallbackPolygons)
                if (p.length >= 3) GeoPolygon(outer: p),
            ];
      if (singlePolys.isNotEmpty) {
        final fillAcc = singleCityFillAlpha > 0
            ? _VertexBatchAccumulator(
                Colors.teal.withValues(alpha: singleCityFillAlpha),
              )
            : null;
        final borderPath = Path();
        for (final poly in singlePolys) {
          if (fillAcc != null) {
            _addPolygonToAccumulator(
              fillAcc,
              poly.outer,
              poly.holes,
              crs,
              refWx,
              refWy,
              (t) => totalTriangles += t,
            );
          }
          _addRingToPath(borderPath, poly.outer, crs, refWx, refWy);
          for (final hole in poly.holes) {
            _addRingToPath(borderPath, hole, crs, refWx, refWy);
          }
        }
        if (fillAcc != null) {
          fillBatches.addAll(fillAcc.finish());
        }
        borderBatches.add(
          _BorderBatch(
            path: borderPath,
            screenStrokeWidth: singleCityBorderWidth,
            paint: Paint()
              ..style = PaintingStyle.stroke
              ..color = singleCityBorderColor(isJetLagTheme: isJetLagTheme)
              ..strokeJoin = StrokeJoin.round
              ..strokeCap = StrokeCap.round
              ..isAntiAlias = true,
          ),
        );
      }
    } else {
      final borderGroups = <int, ({Color color, Path path})>{};
      for (var i = 0; i < cityRegions.length; i++) {
        final ring = cityRegions[i].points;
        if (ring.length < 3) continue;
        final color = cityColors[i].withValues(alpha: 0.92);
        final group = borderGroups.putIfAbsent(
          color.toARGB32(),
          () => (color: color, path: Path()),
        );
        _addRingToPath(group.path, ring, crs, refWx, refWy);
      }
      for (final group in borderGroups.values) {
        borderBatches.add(
          _BorderBatch(
            path: group.path,
            screenStrokeWidth: 2.8,
            paint: Paint()
              ..style = PaintingStyle.stroke
              ..color = group.color
              ..strokeJoin = StrokeJoin.round
              ..strokeCap = StrokeCap.round
              ..isAntiAlias = true,
          ),
        );
      }
    }

    return FastRegionScene._(
      fillBatches,
      borderBatches,
      crs: crs,
      refWx: refWx,
      refWy: refWy,
      totalTriangles: totalTriangles,
    );
  }
}

/// High-performance `FlutterMap` layer that pre-triangulates all region,
/// outside-mask, and eliminated polygons once into GPU [ui.Vertices] and
/// batches all solid borders by color, rendering pan/zoom frames with a single
/// canvas transform and zero per-frame `Path.combine` or tessellation work.
class FastRegionOverlayLayer extends StatefulWidget {
  const FastRegionOverlayLayer({
    super.key,
    required this.cityRegions,
    this.fallbackPolygons = const [],
    this.analysis,
    required this.isJetLagTheme,
    this.multiCityFillAlpha = 0.08,
    this.singleCityFillAlpha = 0.06,
    this.singleCityBorderWidth = 3.0,
    this.fillEliminatedPolygons = true,
  });

  final List<SelectedRegion> cityRegions;
  final List<List<GeoPoint>> fallbackPolygons;
  final RegionAnalysis? analysis;
  final bool isJetLagTheme;
  final double multiCityFillAlpha;
  final double singleCityFillAlpha;
  final double singleCityBorderWidth;
  final bool fillEliminatedPolygons;

  @override
  State<FastRegionOverlayLayer> createState() => _FastRegionOverlayLayerState();
}

class _FastRegionOverlayLayerState extends State<FastRegionOverlayLayer> {
  FastRegionScene? _scene;

  static bool _sameRegions(List<SelectedRegion> a, List<SelectedRegion> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final ra = a[i];
      final rb = b[i];
      if (ra.id != rb.id) return false;
      if (identical(ra.points, rb.points)) continue;
      if (ra.points.length != rb.points.length) return false;
      if (ra.points.isNotEmpty &&
          (ra.points.first != rb.points.first ||
              ra.points.last != rb.points.last)) {
        return false;
      }
    }
    return true;
  }

  static bool _samePolygons(List<List<GeoPoint>> a, List<List<GeoPoint>> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (identical(a[i], b[i])) continue;
      if (a[i].length != b[i].length) return false;
      if (a[i].isNotEmpty &&
          (a[i].first != b[i].first || a[i].last != b[i].last)) {
        return false;
      }
    }
    return true;
  }

  @override
  void didUpdateWidget(covariant FastRegionOverlayLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changed = !identical(oldWidget.analysis, widget.analysis) ||
        oldWidget.isJetLagTheme != widget.isJetLagTheme ||
        oldWidget.multiCityFillAlpha != widget.multiCityFillAlpha ||
        oldWidget.singleCityFillAlpha != widget.singleCityFillAlpha ||
        oldWidget.singleCityBorderWidth != widget.singleCityBorderWidth ||
        oldWidget.fillEliminatedPolygons != widget.fillEliminatedPolygons ||
        !_sameRegions(oldWidget.cityRegions, widget.cityRegions) ||
        !_samePolygons(oldWidget.fallbackPolygons, widget.fallbackPolygons);
    if (changed) {
      _scene?.dispose();
      _scene = null;
    }
  }

  @override
  void dispose() {
    _scene?.dispose();
    _scene = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    var scene = _scene;
    if (scene == null || scene.crs != camera.crs) {
      scene?.dispose();
      scene = FastRegionScene.build(
        crs: camera.crs,
        cityRegions: widget.cityRegions,
        fallbackPolygons: widget.fallbackPolygons,
        analysis: widget.analysis,
        isJetLagTheme: widget.isJetLagTheme,
        multiCityFillAlpha: widget.multiCityFillAlpha,
        singleCityFillAlpha: widget.singleCityFillAlpha,
        singleCityBorderWidth: widget.singleCityBorderWidth,
        fillEliminatedPolygons: widget.fillEliminatedPolygons,
      );
      _scene = scene;
    }
    if (scene.isEmpty) return const SizedBox.shrink();

    return _MapLayerTransform(
      camera: camera,
      child: CustomPaint(
        size: camera.size,
        isComplex: true,
        painter: _FastRegionPainter(scene: scene, camera: camera),
      ),
    );
  }
}

class _FastRegionPainter extends CustomPainter {
  _FastRegionPainter({required this.scene, required this.camera});

  final FastRegionScene scene;
  final MapCamera camera;

  @override
  void paint(Canvas canvas, Size size) {
    final zoomScale = camera.crs.scale(camera.zoom);
    final k = zoomScale / FastRegionScene.refScale;
    if (k <= 0 || !k.isFinite) return;

    var refScreenX = scene.refWx * zoomScale - camera.pixelOrigin.dx;
    final refScreenY = scene.refWy * zoomScale - camera.pixelOrigin.dy;

    // Keep aligned with nearest world copy if user pans across ±180° longitude.
    if (camera.crs.replicatesWorldLongitude) {
      final worldWidth = camera.getWorldWidthAtZoom();
      if (worldWidth > 0) {
        final halfW = size.width * 0.5;
        while (refScreenX - halfW > worldWidth * 0.5) {
          refScreenX -= worldWidth;
        }
        while (refScreenX - halfW < -worldWidth * 0.5) {
          refScreenX += worldWidth;
        }
      }
    }

    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(refScreenX, refScreenY);
    canvas.scale(k, k);

    for (final batch in scene._fillBatches) {
      canvas.drawVertices(batch.vertices, BlendMode.src, batch.paint);
    }
    for (final batch in scene._borderBatches) {
      batch.paint.strokeWidth = batch.screenStrokeWidth / k;
      canvas.drawPath(batch.path, batch.paint);
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _FastRegionPainter oldDelegate) =>
      !identical(oldDelegate.scene, scene) || oldDelegate.camera != camera;
}

// =============================================================================
// 2. Single-Canvas Station Pins + Hiding Zone Layer (replaces 300+ Markers)
// =============================================================================

/// Styling & geometry specification for one canvas-painted train station pin.
@immutable
class FastStationPin {
  const FastStationPin({
    required this.station,
    required this.fillColor,
    required this.borderColor,
    required this.borderWidth,
    required this.radiusPx,
    required this.iconSizePx,
    this.showHidingZone = false,
    this.hidingZoneFillColor,
    this.hidingZoneBorderColor,
    this.hidingZoneRadiusMeters = 0,
    this.drawShadow = false,
    this.priority = 0,
  });

  final TrainStation station;
  final Color fillColor;
  final Color borderColor;
  final double borderWidth;
  final double radiusPx;
  final double iconSizePx;
  final bool showHidingZone;
  final Color? hidingZoneFillColor;
  final Color? hidingZoneBorderColor;
  final double hidingZoneRadiusMeters;
  final bool drawShadow;

  /// Higher priority pins paint on top and win tap hit-testing ties.
  final int priority;
}

/// Returns the closest [TrainStation] whose pin is hit by [tapLatLng] within
/// [minHitRadiusPx] screen pixels, preferring higher-priority pins on overlap.
TrainStation? hitTestFastStation({
  required MapCamera camera,
  required LatLng tapLatLng,
  required List<FastStationPin> pins,
  double minHitRadiusPx = 22.0,
}) {
  if (pins.isEmpty) return null;
  final zoomScale = camera.crs.scale(camera.zoom);
  final (tapX, tapY) = camera.crs.latLngToXY(tapLatLng, zoomScale);

  TrainStation? best;
  var bestPriority = -1;
  var bestDistSq = double.infinity;

  for (final pin in pins) {
    final loc = pin.station.location;
    final (px, py) = camera.crs.latLngToXY(
      LatLng(loc.latitude, loc.longitude),
      zoomScale,
    );
    final hitR = math.max(minHitRadiusPx, pin.radiusPx + 6.0);
    final dx = px - tapX;
    final dy = py - tapY;
    final dSq = dx * dx + dy * dy;
    if (dSq > hitR * hitR) continue;
    if (best == null ||
        pin.priority > bestPriority ||
        (pin.priority == bestPriority && dSq < bestDistSq)) {
      best = pin.station;
      bestPriority = pin.priority;
      bestDistSq = dSq;
    }
  }
  return best;
}

class _ProjectedStationPin {
  const _ProjectedStationPin({
    required this.pin,
    required this.wx,
    required this.wy,
  });

  final FastStationPin pin;
  final double wx;
  final double wy;
}

/// High-performance `FlutterMap` layer that paints hundreds of station pins
/// (and optional hiding-zone circles) in a single `CustomPaint` pass instead of
/// mounting thousands of Flutter `Marker` widgets inside a `Stack`.
class FastStationsLayer extends StatefulWidget {
  const FastStationsLayer({
    super.key,
    required this.pins,
  });

  final List<FastStationPin> pins;

  @override
  State<FastStationsLayer> createState() => _FastStationsLayerState();
}

class _FastStationsLayerState extends State<FastStationsLayer> {
  List<_ProjectedStationPin>? _projected;
  bool _hasAnyHidingZone = false;
  Crs? _projectedCrs;

  static bool _samePins(List<FastStationPin> a, List<FastStationPin> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final pa = a[i];
      final pb = b[i];
      if (pa.station.id != pb.station.id ||
          pa.station.location != pb.station.location ||
          pa.fillColor != pb.fillColor ||
          pa.borderColor != pb.borderColor ||
          pa.borderWidth != pb.borderWidth ||
          pa.radiusPx != pb.radiusPx ||
          pa.showHidingZone != pb.showHidingZone ||
          pa.hidingZoneRadiusMeters != pb.hidingZoneRadiusMeters ||
          pa.priority != pb.priority) {
        return false;
      }
    }
    return true;
  }

  @override
  void didUpdateWidget(covariant FastStationsLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_samePins(oldWidget.pins, widget.pins)) {
      _projected = null;
    }
  }

  void _ensureProjected(Crs crs) {
    if (_projected != null && _projectedCrs == crs) return;
    _projectedCrs = crs;
    var anyZone = false;
    final list = <_ProjectedStationPin>[];
    for (final pin in widget.pins) {
      if (pin.showHidingZone && pin.hidingZoneRadiusMeters > 0) {
        anyZone = true;
      }
      final loc = pin.station.location;
      final (wx, wy) = crs.latLngToXY(
        LatLng(loc.latitude, loc.longitude),
        1.0,
      );
      list.add(_ProjectedStationPin(pin: pin, wx: wx, wy: wy));
    }
    // Draw normal pins first so highlighted hiding/endgame/selected pins sit on top.
    list.sort((a, b) => a.pin.priority.compareTo(b.pin.priority));
    _projected = list;
    _hasAnyHidingZone = anyZone;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.pins.isEmpty) return const SizedBox.shrink();
    final camera = MapCamera.of(context);
    _ensureProjected(camera.crs);
    return _MapLayerTransform(
      camera: camera,
      child: CustomPaint(
        size: camera.size,
        isComplex: true,
        painter: _FastStationsPainter(
          pins: _projected!,
          hasAnyHidingZone: _hasAnyHidingZone,
          camera: camera,
        ),
      ),
    );
  }
}

class _FastStationsPainter extends CustomPainter {
  _FastStationsPainter({
    required this.pins,
    required this.hasAnyHidingZone,
    required this.camera,
  });

  final List<_ProjectedStationPin> pins;
  final bool hasAnyHidingZone;
  final MapCamera camera;

  static final Map<double, TextPainter> _trainIconPainters = {};
  static const Distance _distance = Distance();
  static final Paint _fillPaint = Paint()
    ..style = PaintingStyle.fill
    ..isAntiAlias = true;
  static final Paint _borderPaint = Paint()
    ..style = PaintingStyle.stroke
    ..isAntiAlias = true;
  static final Paint _shadowPaint = Paint()
    ..style = PaintingStyle.fill
    ..color = Colors.black.withValues(alpha: 0.22)
    ..isAntiAlias = true;

  static TextPainter _trainIconPainter(double fontSize) =>
      _trainIconPainters.putIfAbsent(fontSize, () {
        final tp = TextPainter(
          text: TextSpan(
            text: String.fromCharCode(Icons.train.codePoint),
            style: TextStyle(
              fontSize: fontSize,
              fontFamily: Icons.train.fontFamily,
              package: Icons.train.fontPackage,
              color: Colors.white,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        return tp;
      });

  @override
  void paint(Canvas canvas, Size size) {
    if (pins.isEmpty) return;
    final zoomScale = camera.crs.scale(camera.zoom);
    final ox = camera.pixelOrigin.dx;
    final oy = camera.pixelOrigin.dy;
    final width = size.width;
    final height = size.height;

    final fillPaint = _fillPaint;
    final borderPaint = _borderPaint;

    // Pass 1: Optional per-station hiding-zone circles (single pixelsPerMeter calc)
    if (hasAnyHidingZone) {
      final center = camera.center;
      final eastPt = _distance.offset(center, 1000.0, 90);
      final p0 = camera.projectAtZoom(center);
      final p1 = camera.projectAtZoom(eastPt);
      final pxPerMeter = (p1 - p0).distance / 1000.0;
      if (pxPerMeter > 0 && pxPerMeter.isFinite) {
        borderPaint.strokeWidth = 1.0;
        for (final entry in pins) {
          final pin = entry.pin;
          if (!pin.showHidingZone || pin.hidingZoneRadiusMeters <= 0) continue;
          final rPx = pin.hidingZoneRadiusMeters * pxPerMeter;
          final sx = entry.wx * zoomScale - ox;
          final sy = entry.wy * zoomScale - oy;
          if (sx + rPx < 0 ||
              sx - rPx > width ||
              sy + rPx < 0 ||
              sy - rPx > height) {
            continue;
          }
          final c = Offset(sx, sy);
          if (pin.hidingZoneFillColor != null) {
            fillPaint.color = pin.hidingZoneFillColor!;
            canvas.drawCircle(c, rPx, fillPaint);
          }
          if (pin.hidingZoneBorderColor != null) {
            borderPaint.color = pin.hidingZoneBorderColor!;
            canvas.drawCircle(c, rPx, borderPaint);
          }
        }
      }
    }

    // Pass 2: Station pins (shadow + colored disk + border ring + train glyph)
    final shadowPaint = _shadowPaint;
    double? lastIconSize;
    TextPainter? lastTp;

    for (final entry in pins) {
      final pin = entry.pin;
      final r = pin.radiusPx;
      final sx = entry.wx * zoomScale - ox;
      final sy = entry.wy * zoomScale - oy;
      if (sx + r < -4 ||
          sx - r > width + 4 ||
          sy + r < -4 ||
          sy - r > height + 4) {
        continue;
      }

      final center = Offset(sx, sy);
      if (pin.drawShadow) {
        canvas.drawCircle(Offset(sx, sy + 1.2), r + 0.5, shadowPaint);
      }

      final bw = pin.borderWidth;
      final innerR = r - bw * 0.5;
      fillPaint.color = pin.fillColor;
      canvas.drawCircle(center, innerR, fillPaint);

      if (bw > 0) {
        borderPaint
          ..color = pin.borderColor
          ..strokeWidth = bw;
        canvas.drawCircle(center, innerR, borderPaint);
      }

      final iconSize = pin.iconSizePx;
      final tp = (lastTp != null && lastIconSize == iconSize)
          ? lastTp
          : (lastTp = _trainIconPainter(lastIconSize = iconSize));
      tp.paint(
        canvas,
        Offset(sx - tp.width * 0.5, sy - tp.height * 0.5),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _FastStationsPainter oldDelegate) =>
      !identical(oldDelegate.pins, pins) || oldDelegate.camera != camera;
}

// =============================================================================
// 3. Cached Public-Transit Rail Tracks Layer (Single-Transform Batched Paths)
// =============================================================================

/// Pre-projected world-space [Path]s for heavy passenger rail and urban light
/// rail / U-Bahn / tram tracks, anchored at ([refWx], [refWy]).
class FastRailTracksScene {
  FastRailTracksScene._({
    required this.crs,
    required this.refWx,
    required this.refWy,
    required this.heavyRailPath,
    required this.lightRailPath,
    required this.heavyRailSegmentCount,
    required this.lightRailSegmentCount,
  });

  static const double refScale = FastRegionScene.refScale;

  final Crs crs;
  final double refWx;
  final double refWy;
  final Path heavyRailPath;
  final Path lightRailPath;
  final int heavyRailSegmentCount;
  final int lightRailSegmentCount;

  bool get isEmpty => heavyRailSegmentCount == 0 && lightRailSegmentCount == 0;

  static FastRailTracksScene build({
    required Crs crs,
    required List<RailTrack> tracks,
  }) {
    // Project every rail track vertex once, gathering anchor bounds in pass 1.
    var minX = double.infinity;
    var maxX = double.negativeInfinity;
    var minY = double.infinity;
    var maxY = double.negativeInfinity;
    final projectedTracks = <({bool isLight, Float64List coords})>[];

    for (final track in tracks) {
      final pts = track.points;
      if (pts.length < 2) continue;
      final coords = Float64List(pts.length * 2);
      for (var i = 0; i < pts.length; i++) {
        final p = pts[i];
        final (wx, wy) = crs.latLngToXY(LatLng(p.latitude, p.longitude), 1.0);
        coords[i * 2] = wx;
        coords[i * 2 + 1] = wy;
        if (wx < minX) minX = wx;
        if (wx > maxX) maxX = wx;
        if (wy < minY) minY = wy;
        if (wy > maxY) maxY = wy;
      }
      projectedTracks.add((
        isLight: track.category == RailTrackCategory.lightRail,
        coords: coords,
      ));
    }

    final refWx = minX.isFinite ? (minX + maxX) * 0.5 : 0.5;
    final refWy = minY.isFinite ? (minY + maxY) * 0.5 : 0.5;
    final heavyPath = Path();
    final lightPath = Path();
    var heavyCount = 0;
    var lightCount = 0;

    for (final item in projectedTracks) {
      final coords = item.coords;
      final target = item.isLight ? lightPath : heavyPath;
      if (item.isLight) {
        lightCount++;
      } else {
        heavyCount++;
      }
      target.moveTo(
        (coords[0] - refWx) * refScale,
        (coords[1] - refWy) * refScale,
      );
      for (var i = 2; i < coords.length; i += 2) {
        target.lineTo(
          (coords[i] - refWx) * refScale,
          (coords[i + 1] - refWy) * refScale,
        );
      }
    }

    return FastRailTracksScene._(
      crs: crs,
      refWx: refWx,
      refWy: refWy,
      heavyRailPath: heavyPath,
      lightRailPath: lightPath,
      heavyRailSegmentCount: heavyCount,
      lightRailSegmentCount: lightCount,
    );
  }
}

/// High-performance `FlutterMap` layer that paints cached public-transit rail
/// lines (distinct styling for Heavy Rail vs Light Rail / U-Bahn / Tram) with
/// a single canvas transform and at most 4 draw calls per frame.
class FastRailTracksLayer extends StatefulWidget {
  const FastRailTracksLayer({
    super.key,
    required this.tracks,
  });

  final List<RailTrack> tracks;

  @override
  State<FastRailTracksLayer> createState() => _FastRailTracksLayerState();
}

class _FastRailTracksLayerState extends State<FastRailTracksLayer> {
  FastRailTracksScene? _scene;

  static bool _sameTracks(List<RailTrack> a, List<RailTrack> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final ta = a[i];
      final tb = b[i];
      if (ta.category != tb.category ||
          ta.points.length != tb.points.length) {
        return false;
      }
      if (ta.points.isNotEmpty &&
          (ta.points.first != tb.points.first ||
              ta.points.last != tb.points.last)) {
        return false;
      }
    }
    return true;
  }

  @override
  void didUpdateWidget(covariant FastRailTracksLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_sameTracks(oldWidget.tracks, widget.tracks)) {
      _scene = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.tracks.isEmpty) return const SizedBox.shrink();
    final camera = MapCamera.of(context);
    var scene = _scene;
    if (scene == null || scene.crs != camera.crs) {
      scene = FastRailTracksScene.build(
        crs: camera.crs,
        tracks: widget.tracks,
      );
      _scene = scene;
    }
    if (scene.isEmpty) return const SizedBox.shrink();

    return _MapLayerTransform(
      camera: camera,
      child: CustomPaint(
        size: camera.size,
        isComplex: true,
        painter: _FastRailTracksPainter(scene: scene, camera: camera),
      ),
    );
  }
}

class _FastRailTracksPainter extends CustomPainter {
  _FastRailTracksPainter({required this.scene, required this.camera});

  final FastRailTracksScene scene;
  final MapCamera camera;

  static final Paint _lightCasingPaint = Paint()
    ..style = PaintingStyle.stroke
    ..color = Colors.white.withValues(alpha: 0.72)
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round
    ..isAntiAlias = true;
  static final Paint _lightCorePaint = Paint()
    ..style = PaintingStyle.stroke
    ..color = const Color(0xFF0891B2).withValues(alpha: 0.90)
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round
    ..isAntiAlias = true;
  static final Paint _heavyCasingPaint = Paint()
    ..style = PaintingStyle.stroke
    ..color = Colors.white.withValues(alpha: 0.80)
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round
    ..isAntiAlias = true;
  static final Paint _heavyCorePaint = Paint()
    ..style = PaintingStyle.stroke
    ..color = const Color(0xFF1E293B).withValues(alpha: 0.92)
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round
    ..isAntiAlias = true;

  @override
  void paint(Canvas canvas, Size size) {
    final zoomScale = camera.crs.scale(camera.zoom);
    final k = zoomScale / FastRailTracksScene.refScale;
    if (k <= 0 || !k.isFinite) return;

    var refScreenX = scene.refWx * zoomScale - camera.pixelOrigin.dx;
    final refScreenY = scene.refWy * zoomScale - camera.pixelOrigin.dy;

    if (camera.crs.replicatesWorldLongitude) {
      final worldWidth = camera.getWorldWidthAtZoom();
      if (worldWidth > 0) {
        final halfW = size.width * 0.5;
        while (refScreenX - halfW > worldWidth * 0.5) {
          refScreenX -= worldWidth;
        }
        while (refScreenX - halfW < -worldWidth * 0.5) {
          refScreenX += worldWidth;
        }
      }
    }

    final zoomFactor = ((camera.zoom - 9.0) / 5.0).clamp(0.0, 1.0);

    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(refScreenX, refScreenY);
    canvas.scale(k, k);

    // Draw urban light rail / U-Bahn / tram underneath heavy rail.
    if (scene.lightRailSegmentCount > 0) {
      _lightCasingPaint.strokeWidth = (2.6 + 1.4 * zoomFactor) / k;
      _lightCorePaint.strokeWidth = (1.5 + 0.9 * zoomFactor) / k;
      canvas.drawPath(scene.lightRailPath, _lightCasingPaint);
      canvas.drawPath(scene.lightRailPath, _lightCorePaint);
    }

    // Draw heavy passenger rail (ICE / IC / RE / RB / S-Bahn) cleanly on top.
    if (scene.heavyRailSegmentCount > 0) {
      _heavyCasingPaint.strokeWidth = (3.4 + 1.8 * zoomFactor) / k;
      _heavyCorePaint.strokeWidth = (2.1 + 1.1 * zoomFactor) / k;
      canvas.drawPath(scene.heavyRailPath, _heavyCasingPaint);
      canvas.drawPath(scene.heavyRailPath, _heavyCorePaint);
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _FastRailTracksPainter oldDelegate) =>
      !identical(oldDelegate.scene, scene) || oldDelegate.camera != camera;
}

// =============================================================================
// 4. Single-Canvas Landmark Pins Layer (replaces 100-600+ Marker widgets)
// =============================================================================

/// Styling & metadata specification for one canvas-painted landmark pin.
@immutable
class FastLandmarkPin {
  const FastLandmarkPin({
    required this.location,
    required this.name,
    required this.category,
    required this.icon,
    required this.fillColor,
    this.borderColor = Colors.white,
    this.radiusPx = 12.0,
    this.iconSizePx = 12.0,
    this.showLabel = false,
    this.seekerLoc,
    this.hiderLoc,
  });

  final GeoPoint location;
  final String name;
  final MeasuringCategory category;
  final IconData icon;
  final Color fillColor;
  final Color borderColor;
  final double radiusPx;
  final double iconSizePx;
  final bool showLabel;
  final GeoPoint? seekerLoc;
  final GeoPoint? hiderLoc;

  String buildTapMessage() {
    final seekerPart = seekerLoc == null
        ? ''
        : ' · Seeker ${GeoMath.formatMeters(GeoMath.haversineMeters(seekerLoc!, location))}';
    final hiderPart = hiderLoc == null
        ? ''
        : ' · Hider ${GeoMath.formatMeters(GeoMath.haversineMeters(hiderLoc!, location))}';
    return '${category.label}: $name$seekerPart$hiderPart';
  }
}

/// Returns the closest [FastLandmarkPin] hit by [tapLatLng] within
/// [minHitRadiusPx] screen pixels, preferring labeled pins on overlap.
FastLandmarkPin? hitTestFastLandmark({
  required MapCamera camera,
  required LatLng tapLatLng,
  required List<FastLandmarkPin> pins,
  double minHitRadiusPx = 22.0,
}) {
  if (pins.isEmpty) return null;
  final zoomScale = camera.crs.scale(camera.zoom);
  final (tapX, tapY) = camera.crs.latLngToXY(tapLatLng, zoomScale);

  FastLandmarkPin? best;
  var bestLabeled = false;
  var bestDistSq = double.infinity;

  for (final pin in pins) {
    final (px, py) = camera.crs.latLngToXY(
      LatLng(pin.location.latitude, pin.location.longitude),
      zoomScale,
    );
    final hitR = math.max(minHitRadiusPx, pin.radiusPx + 6.0);
    final dx = px - tapX;
    final dy = py - tapY;
    final dSq = dx * dx + dy * dy;
    if (dSq > hitR * hitR) continue;
    final isHigherPriority = best == null ||
        (pin.showLabel && !bestLabeled) ||
        (pin.showLabel == bestLabeled && dSq < bestDistSq);
    if (isHigherPriority) {
      best = pin;
      bestLabeled = pin.showLabel;
      bestDistSq = dSq;
    }
  }
  return best;
}

class _ProjectedLandmarkPin {
  const _ProjectedLandmarkPin({
    required this.pin,
    required this.wx,
    required this.wy,
    this.labelPainter,
  });

  final FastLandmarkPin pin;
  final double wx;
  final double wy;
  final TextPainter? labelPainter;
}

/// High-performance `FlutterMap` layer that paints hundreds of landmark preview
/// and matched landmark pins in a single `CustomPaint` pass with viewport
/// culling, eliminating hundreds of `Marker` widget subtrees during pan/zoom.
class FastLandmarksLayer extends StatefulWidget {
  const FastLandmarksLayer({
    super.key,
    required this.pins,
  });

  final List<FastLandmarkPin> pins;

  @override
  State<FastLandmarksLayer> createState() => _FastLandmarksLayerState();
}

class _FastLandmarksLayerState extends State<FastLandmarksLayer> {
  List<_ProjectedLandmarkPin>? _projected;
  Crs? _projectedCrs;

  static bool _samePins(List<FastLandmarkPin> a, List<FastLandmarkPin> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final pa = a[i];
      final pb = b[i];
      if (pa.location != pb.location ||
          pa.name != pb.name ||
          pa.category != pb.category ||
          pa.showLabel != pb.showLabel ||
          pa.fillColor != pb.fillColor ||
          pa.radiusPx != pb.radiusPx) {
        return false;
      }
    }
    return true;
  }

  @override
  void didUpdateWidget(covariant FastLandmarksLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_samePins(oldWidget.pins, widget.pins)) {
      _projected = null;
    }
  }

  void _ensureProjected(Crs crs) {
    if (_projected != null && _projectedCrs == crs) return;
    _projectedCrs = crs;
    final list = <_ProjectedLandmarkPin>[];
    for (final pin in widget.pins) {
      final (wx, wy) = crs.latLngToXY(
        LatLng(pin.location.latitude, pin.location.longitude),
        1.0,
      );
      TextPainter? labelPainter;
      if (pin.showLabel && pin.name.isNotEmpty) {
        labelPainter = TextPainter(
          text: TextSpan(
            text: pin.name,
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
              color: Colors.deepPurple.shade900,
            ),
          ),
          maxLines: 1,
          ellipsis: '…',
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: 132);
      }
      list.add(
        _ProjectedLandmarkPin(
          pin: pin,
          wx: wx,
          wy: wy,
          labelPainter: labelPainter,
        ),
      );
    }
    // Paint compact unlabeled pins underneath labeled/matched pins.
    list.sort((a, b) {
      if (a.pin.showLabel == b.pin.showLabel) return 0;
      return a.pin.showLabel ? 1 : -1;
    });
    _projected = list;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.pins.isEmpty) return const SizedBox.shrink();
    final camera = MapCamera.of(context);
    _ensureProjected(camera.crs);
    return _MapLayerTransform(
      camera: camera,
      child: CustomPaint(
        size: camera.size,
        isComplex: true,
        painter: _FastLandmarksPainter(
          pins: _projected!,
          camera: camera,
        ),
      ),
    );
  }
}

class _FastLandmarksPainter extends CustomPainter {
  _FastLandmarksPainter({
    required this.pins,
    required this.camera,
  });

  final List<_ProjectedLandmarkPin> pins;
  final MapCamera camera;

  static final Map<int, TextPainter> _iconPainters = {};
  static final Paint _fillPaint = Paint()
    ..style = PaintingStyle.fill
    ..isAntiAlias = true;
  static final Paint _borderPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.5
    ..isAntiAlias = true;
  static final Paint _shadowPaint = Paint()
    ..style = PaintingStyle.fill
    ..color = Colors.black.withValues(alpha: 0.22)
    ..isAntiAlias = true;
  static final Paint _labelBgPaint = Paint()
    ..style = PaintingStyle.fill
    ..color = Colors.white.withValues(alpha: 0.92)
    ..isAntiAlias = true;
  static final Paint _labelBorderPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.0
    ..color = Colors.deepPurple.shade400
    ..isAntiAlias = true;

  static TextPainter _iconPainterFor(IconData icon, double fontSize) {
    final key = Object.hash(icon.codePoint, icon.fontFamily, fontSize);
    return _iconPainters.putIfAbsent(key, () {
      return TextPainter(
        text: TextSpan(
          text: String.fromCharCode(icon.codePoint),
          style: TextStyle(
            fontSize: fontSize,
            fontFamily: icon.fontFamily,
            package: icon.fontPackage,
            color: Colors.white,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
    });
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (pins.isEmpty) return;
    final zoomScale = camera.crs.scale(camera.zoom);
    final ox = camera.pixelOrigin.dx;
    final oy = camera.pixelOrigin.dy;
    final width = size.width;
    final height = size.height;

    for (final entry in pins) {
      final pin = entry.pin;
      final r = pin.radiusPx;
      final sx = entry.wx * zoomScale - ox;
      final sy = entry.wy * zoomScale - oy;
      final cullX = pin.showLabel ? 76.0 : r + 4.0;
      final cullY = pin.showLabel ? 32.0 : r + 4.0;
      if (sx + cullX < 0 ||
          sx - cullX > width ||
          sy + cullY < 0 ||
          sy - cullY > height) {
        continue;
      }

      // Labeled pins offset the circle slightly upward so the pill sits cleanly
      // beneath, matching the legacy Column-based _landmarkPreviewMarker.
      final circleY = pin.showLabel ? sy - 8.0 : sy;
      final center = Offset(sx, circleY);

      if (pin.showLabel) {
        canvas.drawCircle(Offset(sx, circleY + 1.2), r + 0.5, _shadowPaint);
      }

      final innerR = r - 0.75;
      _fillPaint.color = pin.fillColor;
      canvas.drawCircle(center, innerR, _fillPaint);
      _borderPaint.color = pin.borderColor;
      canvas.drawCircle(center, innerR, _borderPaint);

      final iconTp = _iconPainterFor(pin.icon, pin.iconSizePx);
      iconTp.paint(
        canvas,
        Offset(sx - iconTp.width * 0.5, circleY - iconTp.height * 0.5),
      );

      final labelTp = entry.labelPainter;
      if (labelTp != null) {
        final pillW = labelTp.width + 10.0;
        final pillH = labelTp.height + 3.0;
        final pillRect = RRect.fromRectAndRadius(
          Rect.fromLTWH(
            sx - pillW * 0.5,
            circleY + r + 1.5,
            pillW,
            pillH,
          ),
          const Radius.circular(6),
        );
        canvas.drawRRect(pillRect, _labelBgPaint);
        canvas.drawRRect(pillRect, _labelBorderPaint);
        labelTp.paint(
          canvas,
          Offset(sx - labelTp.width * 0.5, circleY + r + 3.0),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _FastLandmarksPainter oldDelegate) =>
      !identical(oldDelegate.pins, pins) || oldDelegate.camera != camera;
}

// =============================================================================
// 5. Single-Canvas District Borders Layer (for the street-free "Simple" view)
// =============================================================================

/// Cached world-space paths of all loaded district and city boundary rings in
/// local zoom-12 Web Mercator units around ([refWx], [refWy]).
class FastDistrictBordersScene {
  FastDistrictBordersScene._({
    required this.crs,
    required this.refWx,
    required this.refWy,
    required this.districtPath,
    required this.cityPath,
    required this.districtCount,
    required this.cityCount,
  });

  final Crs crs;
  final double refWx;
  final double refWy;
  final Path districtPath;
  final Path cityPath;
  final int districtCount;
  final int cityCount;

  bool get isEmpty => districtCount == 0 && cityCount == 0;

  static FastDistrictBordersScene build({
    required Crs crs,
    required List<DistrictBoundary> districts,
    List<DistrictBoundary> cities = const [],
  }) {
    var minX = double.infinity;
    var maxX = double.negativeInfinity;
    var minY = double.infinity;
    var maxY = double.negativeInfinity;

    void scan(List<DistrictBoundary> list) {
      for (final d in list) {
        if (d.points.length < 3) continue;
        for (final p in d.points) {
          final (wx, wy) = crs.latLngToXY(LatLng(p.latitude, p.longitude), 1.0);
          if (wx < minX) minX = wx;
          if (wx > maxX) maxX = wx;
          if (wy < minY) minY = wy;
          if (wy > maxY) maxY = wy;
        }
      }
    }

    scan(districts);
    scan(cities);

    if (!minX.isFinite) {
      return FastDistrictBordersScene._(
        crs: crs,
        refWx: 0.5,
        refWy: 0.5,
        districtPath: Path(),
        cityPath: Path(),
        districtCount: 0,
        cityCount: 0,
      );
    }
    final refWx = (minX + maxX) * 0.5;
    final refWy = (minY + maxY) * 0.5;

    int traceInto(Path path, List<DistrictBoundary> list) {
      var count = 0;
      for (final d in list) {
        final ring = d.points;
        if (ring.length < 3) continue;
        var started = false;
        for (final p in ring) {
          final (wx, wy) = crs.latLngToXY(LatLng(p.latitude, p.longitude), 1.0);
          final lx = (wx - refWx) * FastRegionScene.refScale;
          final ly = (wy - refWy) * FastRegionScene.refScale;
          if (!started) {
            path.moveTo(lx, ly);
            started = true;
          } else {
            path.lineTo(lx, ly);
          }
        }
        if (started) {
          path.close();
          count++;
        }
      }
      return count;
    }

    final districtPath = Path();
    final cityPath = Path();
    final districtCount = traceInto(districtPath, districts);
    final cityCount = traceInto(cityPath, cities);

    return FastDistrictBordersScene._(
      crs: crs,
      refWx: refWx,
      refWy: refWy,
      districtPath: districtPath,
      cityPath: cityPath,
      districtCount: districtCount,
      cityCount: cityCount,
    );
  }
}

/// Renders all district and city boundaries in batched world-space canvas draw
/// calls for the clean, street-free "Simple" terrain layer.
class FastDistrictBordersLayer extends StatefulWidget {
  const FastDistrictBordersLayer({
    super.key,
    required this.districts,
    this.cities = const [],
  });

  final List<DistrictBoundary> districts;
  final List<DistrictBoundary> cities;

  @override
  State<FastDistrictBordersLayer> createState() =>
      _FastDistrictBordersLayerState();
}

class _FastDistrictBordersLayerState extends State<FastDistrictBordersLayer> {
  FastDistrictBordersScene? _scene;

  static bool _sameBoundaries(
    List<DistrictBoundary> a,
    List<DistrictBoundary> b,
  ) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final da = a[i];
      final db = b[i];
      if (da.id != db.id || da.points.length != db.points.length) {
        return false;
      }
      if (da.points.isNotEmpty &&
          (da.points.first != db.points.first ||
              da.points.last != db.points.last)) {
        return false;
      }
    }
    return true;
  }

  @override
  void didUpdateWidget(covariant FastDistrictBordersLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_sameBoundaries(oldWidget.districts, widget.districts) ||
        !_sameBoundaries(oldWidget.cities, widget.cities)) {
      _scene = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.districts.isEmpty && widget.cities.isEmpty) {
      return const SizedBox.shrink();
    }
    final camera = MapCamera.of(context);
    var scene = _scene;
    if (scene == null || scene.crs != camera.crs) {
      scene = FastDistrictBordersScene.build(
        crs: camera.crs,
        districts: widget.districts,
        cities: widget.cities,
      );
      _scene = scene;
    }
    if (scene.isEmpty) return const SizedBox.shrink();

    return _MapLayerTransform(
      camera: camera,
      child: CustomPaint(
        size: camera.size,
        isComplex: true,
        painter: _FastDistrictBordersPainter(scene: scene, camera: camera),
      ),
    );
  }
}

class _FastDistrictBordersPainter extends CustomPainter {
  _FastDistrictBordersPainter({required this.scene, required this.camera});

  final FastDistrictBordersScene scene;
  final MapCamera camera;

  static final Paint _districtBorderPaint = Paint()
    ..style = PaintingStyle.stroke
    ..color = const Color(0xFF64748B).withValues(alpha: 0.58)
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round
    ..isAntiAlias = true;

  static final Paint _cityBorderPaint = Paint()
    ..style = PaintingStyle.stroke
    ..color = const Color(0xFF334155).withValues(alpha: 0.85)
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round
    ..isAntiAlias = true;

  @override
  void paint(Canvas canvas, Size size) {
    final zoomScale = camera.crs.scale(camera.zoom);
    final k = zoomScale / FastRegionScene.refScale;
    if (k <= 0 || !k.isFinite) return;

    var refScreenX = scene.refWx * zoomScale - camera.pixelOrigin.dx;
    final refScreenY = scene.refWy * zoomScale - camera.pixelOrigin.dy;

    if (camera.crs.replicatesWorldLongitude) {
      final worldWidth = camera.getWorldWidthAtZoom();
      if (worldWidth > 0) {
        final halfW = size.width * 0.5;
        while (refScreenX - halfW > worldWidth * 0.5) {
          refScreenX -= worldWidth;
        }
        while (refScreenX - halfW < -worldWidth * 0.5) {
          refScreenX += worldWidth;
        }
      }
    }

    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(refScreenX, refScreenY);
    canvas.scale(k, k);

    if (scene.districtCount > 0) {
      _districtBorderPaint.strokeWidth = 1.1 / k;
      canvas.drawPath(scene.districtPath, _districtBorderPaint);
    }
    if (scene.cityCount > 0) {
      _cityBorderPaint.strokeWidth = 2.0 / k;
      canvas.drawPath(scene.cityPath, _cityBorderPaint);
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _FastDistrictBordersPainter oldDelegate) =>
      !identical(oldDelegate.scene, scene) || oldDelegate.camera != camera;
}
