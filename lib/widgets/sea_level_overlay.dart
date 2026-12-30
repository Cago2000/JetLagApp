import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:material_ui/material_ui.dart';

import '../models/geo_models.dart';
import 'ui_kit.dart';

/// Colour palette used by the Sea Level terrain layer.
class SeaLevelPalette {
  const SeaLevelPalette._();

  static const Color water = Color(0xFF2B6CC4);

  /// Low → high ground ramp.
  static const List<Color> ramp = [
    Color(0xFF1B8A3A), // green
    Color(0xFF9CCB3B), // lime
    Color(0xFFF2E24B), // yellow
    Color(0xFFE8963A), // orange
    Color(0xFF9C4A2C), // brown
    Color(0xFFFFFFFF), // snow
  ];

  static Color rampAt(double t) {
    final clamped = t.clamp(0.0, 1.0);
    final scaled = clamped * (ramp.length - 1);
    final i = scaled.floor().clamp(0, ramp.length - 2);
    return Color.lerp(ramp[i], ramp[i + 1], scaled - i)!;
  }

  /// Colour for an elevation of [meters] given the grid's [minMeters] and
  /// [maxMeters]. Ground at or below 0 m is drawn as water-blue.
  static Color colorFor(double meters, double minMeters, double maxMeters) {
    if (meters <= 0.5) return water;
    final lo = minMeters > 0 ? minMeters : 0.0;
    final span = maxMeters - lo;
    if (span <= 0) return ramp.first;
    return rampAt((meters - lo) / span);
  }
}

/// Map layer that paints the game area's elevation grid as a translucent,
/// colour-coded image (see [SeaLevelPalette]). Must be placed inside a
/// `FlutterMap`'s `children`.
class SeaLevelOverlayLayer extends StatefulWidget {
  const SeaLevelOverlayLayer({
    super.key,
    required this.grid,
    this.areaPolygons = const [],
    this.opacity = 0.62,
  });

  final ElevationGrid grid;

  /// Game area outlines. When non-empty, only elevation inside these polygons
  /// is drawn (the rest of the grid's bounding box stays transparent).
  final List<List<GeoPoint>> areaPolygons;
  final double opacity;

  @override
  State<SeaLevelOverlayLayer> createState() => _SeaLevelOverlayLayerState();
}

Future<({Uint8List pixels, int width, int height})?> _rasterizeSeaLevel(
  ElevationGrid grid,
  List<List<GeoPoint>> areaPolygons,
) {
  if (kIsWeb) {
    return Future.value(
      _SeaLevelOverlayLayerState._buildRgbaPixels(grid, areaPolygons),
    );
  }
  return Isolate.run(
    () => _SeaLevelOverlayLayerState._buildRgbaPixels(grid, areaPolygons),
  );
}

class _SeaLevelOverlayLayerState extends State<SeaLevelOverlayLayer> {
  static const int _maxImageDim = 256;

  ui.Image? _uiImage;
  int _generation = 0;
  late double _areaSignature;

  @override
  void initState() {
    super.initState();
    _areaSignature = _signature(widget.areaPolygons);
    unawaited(_render());
  }

  @override
  void didUpdateWidget(covariant SeaLevelOverlayLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.grid, widget.grid) &&
        identical(oldWidget.areaPolygons, widget.areaPolygons)) {
      return;
    }
    final signature = _signature(widget.areaPolygons);
    if (!identical(oldWidget.grid, widget.grid) ||
        signature != _areaSignature) {
      _areaSignature = signature;
      unawaited(_render());
    }
  }

  @override
  void dispose() {
    _generation++;
    _uiImage?.dispose();
    _uiImage = null;
    super.dispose();
  }

  /// Cheap value fingerprint so the image is only rebuilt when the area
  /// actually changes (the polygon list instance may differ every build).
  static double _signature(List<List<GeoPoint>> polygons) {
    var sum = polygons.length * 7.0;
    for (final ring in polygons) {
      sum += ring.length;
      for (final p in ring) {
        sum += p.latitude * 1.3 + p.longitude * 1.7;
      }
    }
    return sum;
  }

  Future<void> _render() async {
    final generation = ++_generation;
    final raster = await _rasterizeSeaLevel(widget.grid, widget.areaPolygons);
    if (!mounted || generation != _generation || raster == null) return;

    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      raster.pixels,
      raster.width,
      raster.height,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    final image = await completer.future;
    if (!mounted || generation != _generation) {
      image.dispose();
      return;
    }
    final prev = _uiImage;
    setState(() => _uiImage = image);
    if (prev != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => prev.dispose());
    }
  }

  /// Rasterises [polygons] into a `w`×`h` coverage mask aligned with [grid]'s
  /// bounds (even-odd scanline fill; polygons are unioned).
  static Uint8List _rasterizeMask(
    List<List<GeoPoint>> polygons,
    ElevationGrid grid,
    int w,
    int h,
  ) {
    final mask = Uint8List(w * h);
    final latSpan = grid.maxLat - grid.minLat;
    final lngSpan = grid.maxLng - grid.minLng;
    final crossings = <double>[];
    for (var y = 0; y < h; y++) {
      final lat = grid.maxLat - (y / (h - 1)) * latSpan;
      for (final ring in polygons) {
        final n = ring.length;
        if (n < 3) continue;
        crossings.clear();
        for (var i = 0; i < n; i++) {
          final a = ring[i];
          final b = ring[(i + 1) % n];
          if ((a.latitude <= lat && b.latitude > lat) ||
              (b.latitude <= lat && a.latitude > lat)) {
            final t = (lat - a.latitude) / (b.latitude - a.latitude);
            crossings.add(a.longitude + t * (b.longitude - a.longitude));
          }
        }
        crossings.sort();
        for (var k = 0; k + 1 < crossings.length; k += 2) {
          final x0 = (((crossings[k] - grid.minLng) / lngSpan) * (w - 1))
              .ceil()
              .clamp(0, w - 1);
          final x1 = (((crossings[k + 1] - grid.minLng) / lngSpan) * (w - 1))
              .floor()
              .clamp(0, w - 1);
          for (var x = x0; x <= x1; x++) {
            mask[y * w + x] = 1;
          }
        }
      }
    }
    return mask;
  }

  static ({Uint8List pixels, int width, int height})? _buildRgbaPixels(
    ElevationGrid grid,
    List<List<GeoPoint>> areaPolygons,
  ) {
    if (!grid.isValid) return null;
    final latSpan = grid.maxLat - grid.minLat;
    final lngSpan = grid.maxLng - grid.minLng;
    final aspect = lngSpan / latSpan;
    final int w;
    final int h;
    if (aspect >= 1) {
      w = _maxImageDim;
      h = (_maxImageDim / aspect).round().clamp(2, _maxImageDim);
    } else {
      h = _maxImageDim;
      w = (_maxImageDim * aspect).round().clamp(2, _maxImageDim);
    }

    final minM = grid.minElevationMeters.toDouble();
    final maxM = grid.maxElevationMeters.toDouble();
    final pixels = Uint8List(w * h * 4);
    final mask = areaPolygons.any((p) => p.length >= 3)
        ? _rasterizeMask(areaPolygons, grid, w, h)
        : null;
    for (var y = 0; y < h; y++) {
      // Image row 0 is the northern edge; grid row 0 is the southern edge.
      final lat = grid.maxLat - (y / (h - 1)) * latSpan;
      for (var x = 0; x < w; x++) {
        if (mask != null && mask[y * w + x] == 0) continue;
        final lng = grid.minLng + (x / (w - 1)) * lngSpan;
        final e = grid.sampleMetersLatLng(lat, lng);
        if (e == null) continue;
        final c = SeaLevelPalette.colorFor(e, minM, maxM);
        final i = (y * w + x) * 4;
        pixels[i] = (c.r * 255).round();
        pixels[i + 1] = (c.g * 255).round();
        pixels[i + 2] = (c.b * 255).round();
        pixels[i + 3] = 255;
      }
    }
    return (pixels: pixels, width: w, height: h);
  }

  @override
  Widget build(BuildContext context) {
    final image = _uiImage;
    if (image == null) return const SizedBox.shrink();
    final camera = MapCamera.of(context);
    return OverflowBox(
      minWidth: camera.size.width,
      maxWidth: camera.size.width,
      minHeight: camera.size.height,
      maxHeight: camera.size.height,
      child: Transform.rotate(
        angle: camera.rotationRad,
        child: CustomPaint(
          size: camera.size,
          isComplex: true,
          painter: _SeaLevelImagePainter(
            image: image,
            grid: widget.grid,
            camera: camera,
            opacity: widget.opacity,
          ),
        ),
      ),
    );
  }
}

class _SeaLevelImagePainter extends CustomPainter {
  _SeaLevelImagePainter({
    required this.image,
    required this.grid,
    required this.camera,
    required this.opacity,
  });

  final ui.Image image;
  final ElevationGrid grid;
  final MapCamera camera;
  final double opacity;

  @override
  void paint(Canvas canvas, Size size) {
    final topLeft = camera.projectAtZoom(LatLng(grid.maxLat, grid.minLng)) -
        camera.pixelOrigin;
    final bottomRight = camera.projectAtZoom(LatLng(grid.minLat, grid.maxLng)) -
        camera.pixelOrigin;
    final dst = Rect.fromLTRB(
      topLeft.dx,
      topLeft.dy,
      bottomRight.dx,
      bottomRight.dy,
    );
    if (dst.right < 0 ||
        dst.bottom < 0 ||
        dst.left > size.width ||
        dst.top > size.height) {
      return;
    }
    final src = Rect.fromLTWH(
      0,
      0,
      image.width.toDouble(),
      image.height.toDouble(),
    );
    final paint = Paint()
      ..color = Color.fromRGBO(255, 255, 255, opacity.clamp(0.0, 1.0))
      ..filterQuality = FilterQuality.medium;
    canvas.drawImageRect(image, src, dst, paint);
  }

  @override
  bool shouldRepaint(covariant _SeaLevelImagePainter oldDelegate) =>
      !identical(oldDelegate.image, image) ||
      !identical(oldDelegate.grid, grid) ||
      oldDelegate.opacity != opacity ||
      oldDelegate.camera != camera;
}

/// Small colour-scale legend for the Sea Level layer.
class SeaLevelLegend extends StatelessWidget {
  const SeaLevelLegend({super.key, required this.grid});

  final ElevationGrid grid;

  @override
  Widget build(BuildContext context) {
    final minM = grid.minElevationMeters;
    final maxM = grid.maxElevationMeters;
    // Same range the colour ramp is scaled to (ground at/below 0 m is water).
    final lowM = minM > 0 ? minM : 0;
    final midM = ((lowM + maxM) / 2).round();
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isJetLag = isJetLagHudTheme(theme);
    final labelStyle = TextStyle(
      fontSize: 10,
      color: isJetLag ? Colors.white : cs.onSurface,
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: isJetLag
            ? jetLagNavyColor.withValues(alpha: 0.84)
            : cs.surfaceContainer.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: isJetLag
              ? Colors.white.withValues(alpha: 0.16)
              : cs.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      child: IntrinsicWidth(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Elevation above sea level',
              style: labelStyle.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 3),
            Container(
              height: 8,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(3),
                gradient: const LinearGradient(colors: SeaLevelPalette.ramp),
              ),
            ),
            const SizedBox(height: 2),
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 156),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('$lowM m', style: labelStyle),
                  const SizedBox(width: 8),
                  Text('$midM m', style: labelStyle),
                  const SizedBox(width: 8),
                  Text('$maxM m', style: labelStyle),
                ],
              ),
            ),
            if (minM <= 0)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: SeaLevelPalette.water,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text('At / below sea level', style: labelStyle),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
