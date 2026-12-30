import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:http/http.dart' as http;

import 'api_cache.dart';

import '../models/geo_models.dart';

/// Decodes PNG bytes into raw RGBA bytes plus image dimensions.
typedef TileRgbaDecoder = Future<({Uint8List rgba, int width, int height})?>
    Function(Uint8List pngBytes);

class ElevationPointsResult {
  const ElevationPointsResult.success(this.elevationsMeters)
      : errorMessage = null;
  const ElevationPointsResult.error(this.errorMessage)
      : elevationsMeters = const [];

  final List<double> elevationsMeters;
  final String? errorMessage;

  bool get isSuccess => errorMessage == null;
}

class ElevationGridResult {
  const ElevationGridResult.success(this.grid) : errorMessage = null;
  const ElevationGridResult.error(this.errorMessage) : grid = null;

  final ElevationGrid? grid;
  final String? errorMessage;

  bool get isSuccess => errorMessage == null && grid != null && grid!.isValid;
}

/// Fetches terrain elevations in meters above sea level.
///
/// Primary source: **AWS Open Elevation Tiles (Mapzen Terrarium PNGs)** —
/// free, no API key, no rate limits, RGB-encoded (`(R*256 + G + B/256) - 32768`)
/// at ~10 m/pixel (`z=13`–`14`, adaptively capped at 64 tiles for large regions).
///
/// Fallback source: **Open-Meteo Elevation API** (Copernicus DEM 90m, batched
/// 100 coordinates per request).
class ElevationService {
  ElevationService({
    http.Client? client,
    TileRgbaDecoder? tileDecoder,
    this.useTerrariumTiles = true,
  })  : _client = client ?? CachingHttpClient(http.Client()),
        _tileDecoder = tileDecoder ?? _defaultDecodePngToRgba;

  static const int maxBatchSize = 100;
  static const int defaultFallbackGridSize = 20;
  static const int maxTerrariumTiles = 64;
  static const int maxContourGridDim = 160;
  static const int minContourGridDim = 32;
  static const double targetSampleSpacingMeters = 10.0;
  static const int _tilePixelSize = 256;
  static const int _maxCachedTiles = 96;

  static const String _terrariumBase =
      'https://s3.amazonaws.com/elevation-tiles-prod/terrarium';
  static const String _openMeteoEndpoint =
      'https://api.open-meteo.com/v1/elevation';
  static const Map<String, String> _headers = {
    'User-Agent': 'JetLagHideAndSeekApp/1.0',
  };

  final http.Client _client;
  final TileRgbaDecoder _tileDecoder;
  final bool useTerrariumTiles;

  /// LRU cache of decoded 256×256 tile elevation rasters (meters).
  final Map<String, Float32List> _tileCache = <String, Float32List>{};

  static Future<({Uint8List rgba, int width, int height})?>
      _defaultDecodePngToRgba(Uint8List pngBytes) async {
    try {
      final codec = await ui.instantiateImageCodec(pngBytes);
      final frame = await codec.getNextFrame();
      final image = frame.image;
      final byteData = await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      final w = image.width;
      final h = image.height;
      image.dispose();
      codec.dispose();
      if (byteData == null) return null;
      return (
        rgba: byteData.buffer.asUint8List(
          byteData.offsetInBytes,
          byteData.lengthInBytes,
        ),
        width: w,
        height: h,
      );
    } catch (_) {
      return null;
    }
  }

  /// Decodes a Terrarium RGB pixel into elevation in meters above sea level.
  static double terrariumRgbToMeters(int r, int g, int b) =>
      (r * 256.0 + g + b / 256.0) - 32768.0;

  /// Converts WGS84 [lat]/[lng] into fractional Web Mercator tile coordinates
  /// at zoom [z].
  static ({double x, double y}) latLngToTileFrac(
    double lat,
    double lng,
    int z,
  ) {
    final clampedLat = lat.clamp(-85.0511, 85.0511);
    final n = (1 << z).toDouble();
    final x = (lng + 180.0) / 360.0 * n;
    final latRad = clampedLat * math.pi / 180.0;
    final y = (1.0 -
            math.log(math.tan(latRad) + 1.0 / math.cos(latRad)) / math.pi) /
        2.0 *
        n;
    return (x: x, y: y);
  }

  /// Picks the highest zoom level (up to 14, targeting ~10 m/pixel) whose
  /// tile coverage for the bounding box stays within [maxTiles].
  static int chooseTerrariumZoom({
    required double minLat,
    required double maxLat,
    required double minLng,
    required double maxLng,
    int maxTiles = maxTerrariumTiles,
    double targetMetersPerPixel = targetSampleSpacingMeters,
  }) {
    final midLat = (minLat + maxLat) * 0.5;
    final cosLat = math.cos(midLat * math.pi / 180.0).abs().clamp(0.05, 1.0);
    // Find ideal zoom whose ground resolution is ~targetMetersPerPixel
    var z = 14;
    while (z > 8) {
      final mpp = 156543.03392 * cosLat / (1 << z);
      if (mpp >= targetMetersPerPixel * 0.75) break;
      z--;
    }
    while (z > 8) {
      final topLeft = latLngToTileFrac(maxLat, minLng, z);
      final bottomRight = latLngToTileFrac(minLat, maxLng, z);
      final xCount = bottomRight.x.floor() - topLeft.x.floor() + 1;
      final yCount = bottomRight.y.floor() - topLeft.y.floor() + 1;
      if (xCount * yCount <= maxTiles) {
        return z;
      }
      z--;
    }
    return 8;
  }

  Future<Float32List?> _fetchTerrariumTile(int z, int x, int y) async {
    final n = 1 << z;
    final safeX = ((x % n) + n) % n;
    final safeY = y.clamp(0, n - 1);
    final key = '$z/$safeX/$safeY';
    final cached = _tileCache.remove(key);
    if (cached != null) {
      _tileCache[key] = cached; // refresh LRU
      return cached;
    }

    final uri = Uri.parse('$_terrariumBase/$z/$safeX/$safeY.png');
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final response = await _client
            .get(uri, headers: _headers)
            .timeout(const Duration(seconds: 10));
        if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
          if (attempt == 0 && response.statusCode >= 500) continue;
          return null;
        }
        final decoded = await _tileDecoder(response.bodyBytes);
        if (decoded == null ||
            decoded.width <= 0 ||
            decoded.height <= 0 ||
            decoded.rgba.length < decoded.width * decoded.height * 4) {
          return null;
        }
        final w = decoded.width;
        final h = decoded.height;
        final rgba = decoded.rgba;
        final raster = Float32List(_tilePixelSize * _tilePixelSize);
        if (w == _tilePixelSize && h == _tilePixelSize) {
          for (var i = 0; i < raster.length; i++) {
            final off = i * 4;
            raster[i] =
                terrariumRgbToMeters(rgba[off], rgba[off + 1], rgba[off + 2]);
          }
        } else {
          for (var py = 0; py < _tilePixelSize; py++) {
            final sy = (py * h ~/ _tilePixelSize).clamp(0, h - 1);
            for (var px = 0; px < _tilePixelSize; px++) {
              final sx = (px * w ~/ _tilePixelSize).clamp(0, w - 1);
              final off = (sy * w + sx) * 4;
              raster[py * _tilePixelSize + px] =
                  terrariumRgbToMeters(rgba[off], rgba[off + 1], rgba[off + 2]);
            }
          }
        }
        if (_tileCache.length >= _maxCachedTiles) {
          _tileCache.remove(_tileCache.keys.first);
        }
        _tileCache[key] = raster;
        return raster;
      } catch (_) {
        if (attempt == 0) continue;
        return null;
      }
    }
    return null;
  }

  double? _sampleCachedTiles(
    double lat,
    double lng,
    int z,
    Map<String, Float32List> tiles,
  ) {
    final frac = latLngToTileFrac(lat, lng, z);
    final gx = frac.x * _tilePixelSize - 0.5;
    final gy = frac.y * _tilePixelSize - 0.5;
    final x0 = gx.floor();
    final y0 = gy.floor();
    final fx = gx - x0;
    final fy = gy - y0;
    final n = 1 << z;

    double? pixelAt(int px, int py) {
      final tx = (px / _tilePixelSize).floor();
      final ty = (py / _tilePixelSize).floor();
      final lx = px - tx * _tilePixelSize;
      final ly = py - ty * _tilePixelSize;
      final safeTx = ((tx % n) + n) % n;
      final safeTy = ty.clamp(0, n - 1);
      final tile = tiles['$z/$safeTx/$safeTy'];
      if (tile == null) return null;
      return tile[ly.clamp(0, 255) * _tilePixelSize + lx.clamp(0, 255)];
    }

    final v00 = pixelAt(x0, y0) ??
        pixelAt(x0 + 1, y0) ??
        pixelAt(x0, y0 + 1) ??
        pixelAt(x0 + 1, y0 + 1);
    if (v00 == null) return null;
    final v10 = pixelAt(x0 + 1, y0) ?? v00;
    final v01 = pixelAt(x0, y0 + 1) ?? v00;
    final v11 = pixelAt(x0 + 1, y0 + 1) ?? v00;
    final top = v00 + (v10 - v00) * fx;
    final bottom = v01 + (v11 - v01) * fx;
    return top + (bottom - top) * fy;
  }

  /// Fetches exact elevations (in meters above sea level) for every coordinate
  /// in [points], preserving order. Uses high-resolution (~10 m) Terrarium
  /// tiles first and falls back to Open-Meteo if unavailable.
  Future<ElevationPointsResult> fetchElevations(List<GeoPoint> points) async {
    if (points.isEmpty) {
      return const ElevationPointsResult.success([]);
    }

    if (useTerrariumTiles) {
      const pointZoom = 13; // ~10–15 m/pixel
      final neededKeys = <(int, int)>{};
      for (final p in points) {
        final f = latLngToTileFrac(p.latitude, p.longitude, pointZoom);
        neededKeys.add((f.x.floor(), f.y.floor()));
      }
      final fetched = <String, Float32List>{};
      final n = 1 << pointZoom;
      final list = neededKeys.toList();
      final results = await Future.wait(
        list.map((xy) => _fetchTerrariumTile(pointZoom, xy.$1, xy.$2)),
      );
      var allLoaded = true;
      for (var i = 0; i < list.length; i++) {
        final r = results[i];
        if (r == null) {
          allLoaded = false;
          break;
        }
        final safeX = ((list[i].$1 % n) + n) % n;
        final safeY = list[i].$2.clamp(0, n - 1);
        fetched['$pointZoom/$safeX/$safeY'] = r;
      }
      if (allLoaded) {
        final out = <double>[];
        var ok = true;
        for (final p in points) {
          final v =
              _sampleCachedTiles(p.latitude, p.longitude, pointZoom, fetched);
          if (v == null || !v.isFinite) {
            ok = false;
            break;
          }
          out.add(v);
        }
        if (ok) {
          return ElevationPointsResult.success(out);
        }
      }
    }

    return _fetchElevationsOpenMeteo(points);
  }

  Future<ElevationPointsResult> _fetchElevationsOpenMeteo(
    List<GeoPoint> points,
  ) async {
    final results = <double>[];
    for (var offset = 0; offset < points.length; offset += maxBatchSize) {
      final end = math.min(offset + maxBatchSize, points.length);
      final chunk = points.sublist(offset, end);
      final lats = chunk.map((p) => p.latitude.toStringAsFixed(5)).join(',');
      final lngs = chunk.map((p) => p.longitude.toStringAsFixed(5)).join(',');

      final uri = Uri.parse(_openMeteoEndpoint).replace(
        queryParameters: {
          'latitude': lats,
          'longitude': lngs,
        },
      );

      try {
        final response = await _client
            .get(uri, headers: {
              ..._headers,
              'Accept': 'application/json',
            })
            .timeout(const Duration(seconds: 12));
        if (response.statusCode != 200) {
          return ElevationPointsResult.error(
            'Elevation lookup failed (HTTP ${response.statusCode}).',
          );
        }
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        if (decoded is! Map<String, dynamic>) {
          return const ElevationPointsResult.error(
            'Unexpected elevation response format.',
          );
        }
        final rawList = decoded['elevation'];
        if (rawList is! List<dynamic> || rawList.length != chunk.length) {
          return const ElevationPointsResult.error(
            'Elevation API returned incomplete elevation data.',
          );
        }
        for (final item in rawList) {
          if (item is! num || !item.isFinite) {
            return const ElevationPointsResult.error(
              'Elevation API returned invalid elevation value.',
            );
          }
          results.add(item.toDouble());
        }
      } catch (_) {
        return const ElevationPointsResult.error(
          'Could not reach elevation service. Check your internet connection.',
        );
      }
    }

    return ElevationPointsResult.success(results);
  }

  /// Convenience helper to fetch elevation for a single coordinate.
  Future<double?> fetchSingleElevation(GeoPoint point) async {
    final res = await fetchElevations([point]);
    if (!res.isSuccess || res.elevationsMeters.isEmpty) return null;
    return res.elevationsMeters.first;
  }

  /// Fetches a high-resolution, Gaussian-smoothed elevation grid covering the
  /// bounding box of [regionPolygons].
  ///
  /// Uses AWS Terrarium tiles targeting ~10 m/pixel (capped at 64 tiles) and
  /// resamples smoothly up to 160×160 cells; automatically falls back to a
  /// 20×20 Open-Meteo grid if Terrarium tiles are unavailable.
  Future<ElevationGridResult> fetchElevationGrid({
    required List<List<GeoPoint>> regionPolygons,
    int? gridSize,
  }) async {
    final validPolys = regionPolygons.where((p) => p.length >= 3).toList();
    if (validPolys.isEmpty) {
      return const ElevationGridResult.error(
        'Define a game area before loading elevation data.',
      );
    }

    var minLat = double.infinity;
    var maxLat = double.negativeInfinity;
    var minLng = double.infinity;
    var maxLng = double.negativeInfinity;
    for (final poly in validPolys) {
      for (final p in poly) {
        if (p.latitude < minLat) minLat = p.latitude;
        if (p.latitude > maxLat) maxLat = p.latitude;
        if (p.longitude < minLng) minLng = p.longitude;
        if (p.longitude > maxLng) maxLng = p.longitude;
      }
    }
    if (!minLat.isFinite || !minLng.isFinite) {
      return const ElevationGridResult.error('Invalid game area bounds.');
    }

    final padLat = math.max((maxLat - minLat) * 0.05, 0.002);
    final padLng = math.max((maxLng - minLng) * 0.05, 0.002);
    final bMinLat = minLat - padLat;
    final bMaxLat = maxLat + padLat;
    final bMinLng = minLng - padLng;
    final bMaxLng = maxLng + padLng;

    if (useTerrariumTiles) {
      final terrariumGrid = await _fetchTerrariumGrid(
        minLat: bMinLat,
        maxLat: bMaxLat,
        minLng: bMinLng,
        maxLng: bMaxLng,
        overrideGridSize: gridSize,
      );
      if (terrariumGrid != null) {
        return ElevationGridResult.success(terrariumGrid);
      }
    }

    // Fallback: Open-Meteo batched 20×20 grid
    final safeSize = (gridSize ?? defaultFallbackGridSize).clamp(4, 32);
    final dLat = (bMaxLat - bMinLat) / (safeSize - 1);
    final dLng = (bMaxLng - bMinLng) / (safeSize - 1);

    final samplePoints = <GeoPoint>[];
    for (var r = 0; r < safeSize; r++) {
      final lat = bMinLat + r * dLat;
      for (var c = 0; c < safeSize; c++) {
        samplePoints.add(GeoPoint(lat, bMinLng + c * dLng));
      }
    }

    final elevRes = await _fetchElevationsOpenMeteo(samplePoints);
    if (!elevRes.isSuccess) {
      return ElevationGridResult.error(
        elevRes.errorMessage ?? 'Elevation grid lookup failed.',
      );
    }

    final rounded = elevRes.elevationsMeters.map((v) => v.round()).toList();
    return ElevationGridResult.success(
      ElevationGrid(
        minLat: bMinLat,
        maxLat: bMaxLat,
        minLng: bMinLng,
        maxLng: bMaxLng,
        rows: safeSize,
        cols: safeSize,
        elevationsMeters: rounded,
      ),
    );
  }

  Future<ElevationGrid?> _fetchTerrariumGrid({
    required double minLat,
    required double maxLat,
    required double minLng,
    required double maxLng,
    int? overrideGridSize,
  }) async {
    final z = chooseTerrariumZoom(
      minLat: minLat,
      maxLat: maxLat,
      minLng: minLng,
      maxLng: maxLng,
    );
    final tl = latLngToTileFrac(maxLat, minLng, z);
    final br = latLngToTileFrac(minLat, maxLng, z);
    final xStart = tl.x.floor();
    final xEnd = br.x.floor();
    final yStart = tl.y.floor();
    final yEnd = br.y.floor();

    final coords = <(int, int)>[];
    for (var ty = yStart; ty <= yEnd; ty++) {
      for (var tx = xStart; tx <= xEnd; tx++) {
        coords.add((tx, ty));
      }
    }
    if (coords.isEmpty) return null;

    // Fetch tiles in parallel batches of 8 into a dense 2D array to avoid
    // String map-key allocations across the 160x160 grid sampling loop.
    final tileCols = xEnd - xStart + 1;
    final tileRows = yEnd - yStart + 1;
    final denseTiles = List<Float32List?>.filled(tileCols * tileRows, null);
    final n = 1 << z;
    final nDouble = n.toDouble();
    const concurrency = 8;
    for (var i = 0; i < coords.length; i += concurrency) {
      final end = math.min(i + concurrency, coords.length);
      final batch = coords.sublist(i, end);
      final results = await Future.wait(
        batch.map((xy) => _fetchTerrariumTile(z, xy.$1, xy.$2)),
      );
      for (var j = 0; j < batch.length; j++) {
        final raster = results[j];
        if (raster == null) return null;
        final idx = (batch[j].$2 - yStart) * tileCols + (batch[j].$1 - xStart);
        denseTiles[idx] = raster;
      }
    }

    double? sampleDensePixel(int px, int py) {
      final tx = (px / _tilePixelSize).floor();
      final ty = (py / _tilePixelSize).floor();
      final cx = tx - xStart;
      final cy = ty - yStart;
      if (cx < 0 || cx >= tileCols || cy < 0 || cy >= tileRows) return null;
      final tile = denseTiles[cy * tileCols + cx];
      if (tile == null) return null;
      final lx = (px - tx * _tilePixelSize).clamp(0, 255);
      final ly = (py - ty * _tilePixelSize).clamp(0, 255);
      return tile[ly * _tilePixelSize + lx];
    }

    final minPx = xStart * _tilePixelSize;
    final maxPx = (xEnd + 1) * _tilePixelSize - 1;
    final minPy = yStart * _tilePixelSize;
    final maxPy = (yEnd + 1) * _tilePixelSize - 1;

    // Choose grid dimensions targeting ~10m spacing, capped at maxContourGridDim
    // so contour extraction stays fast and smooth.
    final midLat = (minLat + maxLat) * 0.5;
    final heightMeters = GeoMath.haversineMeters(
      GeoPoint(minLat, minLng),
      GeoPoint(maxLat, minLng),
    );
    final widthMeters = GeoMath.haversineMeters(
      GeoPoint(midLat, minLng),
      GeoPoint(midLat, maxLng),
    );
    final rows = overrideGridSize != null
        ? overrideGridSize.clamp(4, maxContourGridDim)
        : (heightMeters / targetSampleSpacingMeters)
            .round()
            .clamp(minContourGridDim, maxContourGridDim);
    final cols = overrideGridSize != null
        ? overrideGridSize.clamp(4, maxContourGridDim)
        : (widthMeters / targetSampleSpacingMeters)
            .round()
            .clamp(minContourGridDim, maxContourGridDim);

    final dLat = (maxLat - minLat) / (rows - 1);
    final dLng = (maxLng - minLng) / (cols - 1);

    final raw = Float32List(rows * cols);
    for (var r = 0; r < rows; r++) {
      final lat = (minLat + r * dLat).clamp(-85.0511, 85.0511);
      final latRad = lat * math.pi / 180.0;
      final fracY = (1.0 -
              math.log(math.tan(latRad) + 1.0 / math.cos(latRad)) / math.pi) /
          2.0 *
          nDouble;
      final gy = fracY * _tilePixelSize - 0.5;
      final y0 = gy.floor();
      final fy = gy - y0;
      final safeY0 = y0.clamp(minPy, maxPy);
      final safeY1 = (y0 + 1).clamp(minPy, maxPy);

      for (var c = 0; c < cols; c++) {
        final lng = minLng + c * dLng;
        final gx = ((lng + 180.0) / 360.0 * nDouble) * _tilePixelSize - 0.5;
        final x0 = gx.floor();
        final fx = gx - x0;
        final safeX0 = x0.clamp(minPx, maxPx);
        final safeX1 = (x0 + 1).clamp(minPx, maxPx);
        final v00 = sampleDensePixel(safeX0, safeY0);
        if (v00 == null || !v00.isFinite) return null;
        final v10 = sampleDensePixel(safeX1, safeY0) ?? v00;
        final v01 = sampleDensePixel(safeX0, safeY1) ?? v00;
        final v11 = sampleDensePixel(safeX1, safeY1) ?? v00;
        final top = v00 + (v10 - v00) * fx;
        final bottom = v01 + (v11 - v01) * fx;
        final v = top + (bottom - top) * fy;
        if (!v.isFinite) return null;
        raw[r * cols + c] = v;
      }
    }

    // Apply a light 3×3 Gaussian smooth so DEM stair-stepping and 1-pixel noise
    // disappear before contour extraction.
    final smoothed = _gaussianSmooth3x3(raw, rows, cols);
    final rounded = List<int>.generate(
      smoothed.length,
      (i) => smoothed[i].round(),
      growable: false,
    );

    return ElevationGrid(
      minLat: minLat,
      maxLat: maxLat,
      minLng: minLng,
      maxLng: maxLng,
      rows: rows,
      cols: cols,
      elevationsMeters: rounded,
    );
  }

  static Float32List _gaussianSmooth3x3(Float32List src, int rows, int cols) {
    final dst = Float32List(rows * cols);
    for (var r = 0; r < rows; r++) {
      final rUp = r > 0 ? r - 1 : 0;
      final rDn = r < rows - 1 ? r + 1 : rows - 1;
      for (var c = 0; c < cols; c++) {
        final cLt = c > 0 ? c - 1 : 0;
        final cRt = c < cols - 1 ? c + 1 : cols - 1;
        final sum = src[rUp * cols + cLt] * 1.0 +
            src[rUp * cols + c] * 2.0 +
            src[rUp * cols + cRt] * 1.0 +
            src[r * cols + cLt] * 2.0 +
            src[r * cols + c] * 4.0 +
            src[r * cols + cRt] * 2.0 +
            src[rDn * cols + cLt] * 1.0 +
            src[rDn * cols + c] * 2.0 +
            src[rDn * cols + cRt] * 1.0;
        dst[r * cols + c] = sum / 16.0;
      }
    }
    return dst;
  }
}
