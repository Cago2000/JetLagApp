import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

/// A platform-independent geographic coordinate in WGS84 degrees.
class GeoPoint {
  const GeoPoint(this.latitude, this.longitude);

  final double latitude;
  final double longitude;

  Map<String, dynamic> toJson() => {
        'lat': latitude,
        'lng': longitude,
      };

  factory GeoPoint.fromJson(Map<String, dynamic> json) => GeoPoint(
        (json['lat'] as num).toDouble(),
        (json['lng'] as num).toDouble(),
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GeoPoint &&
          (latitude - other.latitude).abs() < 1e-9 &&
          (longitude - other.longitude).abs() < 1e-9;

  @override
  int get hashCode => Object.hash(
        latitude.isFinite ? (latitude * 1e7).round() : latitude.hashCode,
        longitude.isFinite ? (longitude * 1e7).round() : longitude.hashCode,
      );

  @override
  String toString() =>
      'GeoPoint(${latitude.toStringAsFixed(5)}, ${longitude.toStringAsFixed(5)})';
}

/// A geographic polygon with an outer ring and optional interior hole rings.
class GeoPolygon {
  const GeoPolygon({
    required this.outer,
    this.holes = const [],
  });

  final List<GeoPoint> outer;
  final List<List<GeoPoint>> holes;

  Map<String, dynamic> toJson() => {
        'outer': outer.map((p) => p.toJson()).toList(),
        'holes': holes.map((h) => h.map((p) => p.toJson()).toList()).toList(),
      };

  factory GeoPolygon.fromJson(Map<String, dynamic> json) => GeoPolygon(
        outer: (json['outer'] as List<dynamic>)
            .map((e) => GeoPoint.fromJson(e as Map<String, dynamic>))
            .toList(),
        holes: (json['holes'] as List<dynamic>? ?? const [])
            .map((ring) => (ring as List<dynamic>)
                .map((e) => GeoPoint.fromJson(e as Map<String, dynamic>))
                .toList())
            .toList(),
      );
}

/// A named city boundary added to the game's play area.
class SelectedRegion {
  const SelectedRegion({
    required this.id,
    required this.name,
    required this.points,
    this.placeType = '',
    this.country = '',
    this.state = '',
  });

  static const Set<String> cityPlaceTypes = {
    'city',
    'town',
    'village',
    'municipality',
    'borough',
    'suburb',
    'circle',
  };

  final String id;
  final String name;
  final List<GeoPoint> points;
  final String placeType;
  final String country;
  final String state;

  /// Whether this selected boundary represents a single city/town/circle
  /// rather than a multi-city region (e.g. Ruhrgebiet, state, or county).
  bool get isCityPlace {
    final t = placeType.trim().toLowerCase();
    return t.isEmpty || cityPlaceTypes.contains(t);
  }

  SelectedRegion copyWith({
    String? id,
    String? name,
    List<GeoPoint>? points,
    String? placeType,
    String? country,
    String? state,
  }) =>
      SelectedRegion(
        id: id ?? this.id,
        name: name ?? this.name,
        points: points ?? this.points,
        placeType: placeType ?? this.placeType,
        country: country ?? this.country,
        state: state ?? this.state,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'points': points.map((p) => p.toJson()).toList(),
        if (placeType.trim().isNotEmpty) 'placeType': placeType,
        if (country.trim().isNotEmpty) 'country': country,
        if (state.trim().isNotEmpty) 'state': state,
      };

  factory SelectedRegion.fromJson(Map<String, dynamic> json) => SelectedRegion(
        id: json['id'] as String,
        name: json['name'] as String? ?? 'Region',
        points: (json['points'] as List<dynamic>? ?? const [])
            .map((e) => GeoPoint.fromJson(e as Map<String, dynamic>))
            .toList(),
        placeType: json['placeType'] as String? ?? '',
        country: json['country'] as String? ?? '',
        state: json['state'] as String? ?? '',
      );
}

/// A city district / Stadtteil boundary polygon loaded from OpenStreetMap.
class DistrictBoundary {
  const DistrictBoundary({
    required this.id,
    required this.name,
    required this.points,
  });

  final String id;
  final String name;
  final List<GeoPoint> points;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'points': points.map((p) => p.toJson()).toList(),
      };

  factory DistrictBoundary.fromJson(Map<String, dynamic> json) =>
      DistrictBoundary(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? 'District',
        points: (json['points'] as List<dynamic>? ?? const [])
            .map((e) => GeoPoint.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

/// A named coastline, lake, reservoir, canal, or major river loaded from
/// OpenStreetMap for Measuring: Coastline / Major Body of Water.
class WaterFeature {
  const WaterFeature({
    required this.id,
    required this.name,
    required this.polylines,
  });

  final String id;
  final String name;
  final List<List<GeoPoint>> polylines;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'polylines': polylines
            .map((line) => line.map((p) => p.toJson()).toList())
            .toList(),
      };

  factory WaterFeature.fromJson(Map<String, dynamic> json) => WaterFeature(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? 'Water',
        polylines: (json['polylines'] as List<dynamic>? ?? const [])
            .whereType<List<dynamic>>()
            .map(
              (line) => line
                  .whereType<Map<String, dynamic>>()
                  .map(GeoPoint.fromJson)
                  .toList(),
            )
            .where((line) => line.length >= 2)
            .toList(),
      );
}

/// Category of a public-transit rail track rendered on the map.
enum RailTrackCategory {
  /// Heavy passenger rail (`route=train`: ICE, IC, RE, RB, S-Bahn, commuter).
  heavyRail('Rail'),

  /// Urban light rail, subway/metro, monorail, and tram
  /// (`route=light_rail|subway|monorail|tram`).
  lightRail('Light Rail & Tram');

  const RailTrackCategory(this.label);
  final String label;
}

/// A simplified public-transit rail polyline cached locally for a region.
class RailTrack {
  const RailTrack({
    required this.category,
    required this.points,
  });

  final RailTrackCategory category;
  final List<GeoPoint> points;

  Map<String, dynamic> toJson() => {
        'c': category == RailTrackCategory.lightRail ? 'l' : 'h',
        'p': [
          for (final p in points)
            [
              (p.latitude * 100000.0).round() / 100000.0,
              (p.longitude * 100000.0).round() / 100000.0,
            ],
        ],
      };

  factory RailTrack.fromJson(Map<String, dynamic> json) {
    final rawCat = (json['c'] ?? json['category'])?.toString() ?? 'h';
    final category =
        (rawCat == 'l' || rawCat == RailTrackCategory.lightRail.name)
            ? RailTrackCategory.lightRail
            : RailTrackCategory.heavyRail;
    final rawPts = (json['p'] ?? json['points']) as List<dynamic>? ?? const [];
    final parsed = <GeoPoint>[];
    for (final item in rawPts) {
      if (item is List<dynamic> && item.length >= 2) {
        final lat = (item[0] as num?)?.toDouble();
        final lng = (item[1] as num?)?.toDouble();
        if (lat != null && lng != null) {
          parsed.add(GeoPoint(lat, lng));
        }
      } else if (item is Map<String, dynamic>) {
        parsed.add(GeoPoint.fromJson(item));
      }
    }
    return RailTrack(category: category, points: parsed);
  }
}

/// Compact elevation grid (rounded integer meters above sea level) covering the
/// game area bounding box, used for Measuring: Sea Level map contour clipping.
///
/// A 20×20 grid holds 400 integers (~1.6 KB JSON).
class ElevationGrid {
  const ElevationGrid({
    required this.minLat,
    required this.maxLat,
    required this.minLng,
    required this.maxLng,
    required this.rows,
    required this.cols,
    required this.elevationsMeters,
  });

  final double minLat;
  final double maxLat;
  final double minLng;
  final double maxLng;
  final int rows;
  final int cols;

  /// Row-major elevations in meters above sea level:
  /// index `r * cols + c` corresponds to
  /// `lat = minLat + (r / (rows - 1)) * (maxLat - minLat)`,
  /// `lng = minLng + (c / (cols - 1)) * (maxLng - minLng)`.
  final List<int> elevationsMeters;

  bool get isValid =>
      rows >= 2 &&
      cols >= 2 &&
      maxLat > minLat &&
      maxLng > minLng &&
      elevationsMeters.length == rows * cols;

  int elevationAt(int row, int col) => elevationsMeters[row * cols + col];

  static final Expando<({int min, int max})> _minMaxCache =
      Expando<({int min, int max})>('elevationGridMinMax');

  ({int min, int max}) _minMax() {
    final cached = _minMaxCache[this];
    if (cached != null) return cached;
    if (elevationsMeters.isEmpty) {
      const zero = (min: 0, max: 0);
      _minMaxCache[this] = zero;
      return zero;
    }
    var minV = elevationsMeters.first;
    var maxV = minV;
    for (var i = 1; i < elevationsMeters.length; i++) {
      final v = elevationsMeters[i];
      if (v < minV) minV = v;
      if (v > maxV) maxV = v;
    }
    final res = (min: minV, max: maxV);
    _minMaxCache[this] = res;
    return res;
  }

  int get minElevationMeters => _minMax().min;

  int get maxElevationMeters => _minMax().max;

  /// Bilinearly interpolates elevation in meters at [point], returning `null`
  /// if the grid is invalid or [point] lies outside the grid bounds.
  double? sampleMeters(GeoPoint point) =>
      sampleMetersLatLng(point.latitude, point.longitude);

  /// Allocation-free bilinear elevation sampling for raw [lat]/[lng] degrees.
  double? sampleMetersLatLng(double lat, double lng) {
    if (!isValid) return null;
    final latSpan = maxLat - minLat;
    final lngSpan = maxLng - minLng;
    final u = (lat - minLat) / latSpan;
    final v = (lng - minLng) / lngSpan;
    if (u < -0.02 || u > 1.02 || v < -0.02 || v > 1.02) return null;

    final rf = u.clamp(0.0, 1.0) * (rows - 1);
    final cf = v.clamp(0.0, 1.0) * (cols - 1);
    final r0 = rf.floor().clamp(0, rows - 2);
    final c0 = cf.floor().clamp(0, cols - 2);
    final fr = rf - r0;
    final fc = cf - c0;

    final row0 = r0 * cols;
    final row1 = row0 + cols;
    final e00 = elevationsMeters[row0 + c0].toDouble();
    final e01 = elevationsMeters[row0 + c0 + 1].toDouble();
    final e10 = elevationsMeters[row1 + c0].toDouble();
    final e11 = elevationsMeters[row1 + c0 + 1].toDouble();

    final bottom = e00 + (e01 - e00) * fc;
    final top = e10 + (e11 - e10) * fc;
    return bottom + (top - bottom) * fr;
  }

  /// Returns a downsampled copy with at most [maxDim] rows/cols (used to keep
  /// Lobby setup transfer payloads compact while preserving local detail).
  ElevationGrid downsample(int maxDim) {
    if (!isValid || (rows <= maxDim && cols <= maxDim)) return this;
    final targetRows = rows <= maxDim ? rows : maxDim;
    final targetCols = cols <= maxDim ? cols : maxDim;
    final out = List<int>.filled(targetRows * targetCols, 0);
    for (var r = 0; r < targetRows; r++) {
      final sr = (r * (rows - 1) / (targetRows - 1)).round().clamp(0, rows - 1);
      for (var c = 0; c < targetCols; c++) {
        final sc =
            (c * (cols - 1) / (targetCols - 1)).round().clamp(0, cols - 1);
        out[r * targetCols + c] = elevationAt(sr, sc);
      }
    }
    return ElevationGrid(
      minLat: minLat,
      maxLat: maxLat,
      minLng: minLng,
      maxLng: maxLng,
      rows: targetRows,
      cols: targetCols,
      elevationsMeters: out,
    );
  }

  Map<String, dynamic> toJson() {
    if (elevationsMeters.length > 600) {
      final data = ByteData(elevationsMeters.length * 2);
      for (var i = 0; i < elevationsMeters.length; i++) {
        final v = elevationsMeters[i].clamp(-32768, 32767);
        data.setInt16(i * 2, v, Endian.little);
      }
      return {
        'minLat': minLat,
        'maxLat': maxLat,
        'minLng': minLng,
        'maxLng': maxLng,
        'rows': rows,
        'cols': cols,
        'b64': base64Encode(data.buffer.asUint8List()),
      };
    }
    return {
      'minLat': minLat,
      'maxLat': maxLat,
      'minLng': minLng,
      'maxLng': maxLng,
      'rows': rows,
      'cols': cols,
      'm': elevationsMeters,
    };
  }

  static ElevationGrid? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final rows = (json['rows'] as num?)?.toInt() ?? 0;
    final cols = (json['cols'] as num?)?.toInt() ?? 0;
    List<int> raw;
    final b64 = json['b64'] as String?;
    if (b64 != null && b64.isNotEmpty) {
      try {
        final bytes = base64Decode(b64);
        final count = bytes.length ~/ 2;
        final bd = ByteData.sublistView(bytes);
        raw = List<int>.generate(
          count,
          (i) => bd.getInt16(i * 2, Endian.little),
          growable: false,
        );
      } catch (_) {
        raw = const [];
      }
    } else {
      raw = (json['m'] as List<dynamic>? ?? const [])
          .whereType<num>()
          .map((n) => n.round())
          .toList();
    }
    final grid = ElevationGrid(
      minLat: (json['minLat'] as num?)?.toDouble() ?? 0,
      maxLat: (json['maxLat'] as num?)?.toDouble() ?? 0,
      minLng: (json['minLng'] as num?)?.toDouble() ?? 0,
      maxLng: (json['maxLng'] as num?)?.toDouble() ?? 0,
      rows: rows,
      cols: cols,
      elevationsMeters: raw,
    );
    return grid.isValid ? grid : null;
  }
}

/// A named geographic landmark (e.g. hospital, museum, library) used in Measuring questions.
class LandmarkPin {
  const LandmarkPin({
    required this.name,
    required this.location,
  });

  final String name;
  final GeoPoint location;

  Map<String, dynamic> toJson() => {
        'name': name,
        'location': location.toJson(),
      };

  factory LandmarkPin.fromJson(Map<String, dynamic> json) => LandmarkPin(
        name: json['name'] as String? ?? 'Landmark',
        location: GeoPoint.fromJson(json['location'] as Map<String, dynamic>),
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LandmarkPin && name == other.name && location == other.location;

  @override
  int get hashCode => Object.hash(name, location);
}

/// Computed valid and eliminated regions inside the game area.
class RegionAnalysis {
  const RegionAnalysis({
    required this.validPolygons,
    required this.eliminatedPolygons,
    required this.outsideMaskPolygons,
    required this.totalAreaSqKm,
    required this.remainingAreaSqKm,
    required this.eliminatedAreaSqKm,
  });

  const RegionAnalysis.empty()
      : validPolygons = const [],
        eliminatedPolygons = const [],
        outsideMaskPolygons = const [],
        totalAreaSqKm = 0,
        remainingAreaSqKm = 0,
        eliminatedAreaSqKm = 0;

  final List<GeoPolygon> validPolygons;
  final List<GeoPolygon> eliminatedPolygons;
  final List<GeoPolygon> outsideMaskPolygons;
  final double totalAreaSqKm;
  final double remainingAreaSqKm;
  final double eliminatedAreaSqKm;

  double get remainingPercent =>
      totalAreaSqKm <= 0 ? 0 : (remainingAreaSqKm / totalAreaSqKm) * 100.0;
}

/// Geodesic utilities using spherical Earth math (metric units).
class GeoMath {
  static const double earthRadiusMeters = 6371000.0;
  /// Default map preview center (Essen, Germany).
  static const GeoPoint defaultCenter = GeoPoint(51.4556, 7.0116);

  static double toRadians(double degrees) => degrees * math.pi / 180.0;
  static double toDegrees(double radians) => radians * 180.0 / math.pi;

  /// Great-circle Haversine distance in meters between [a] and [b].
  static double haversineMeters(GeoPoint a, GeoPoint b) {
    final lat1 = toRadians(a.latitude);
    final lat2 = toRadians(b.latitude);
    final dLat = lat2 - lat1;
    final dLon = toRadians(b.longitude - a.longitude);

    final sinHalfLat = math.sin(dLat / 2);
    final sinHalfLon = math.sin(dLon / 2);
    final h = sinHalfLat * sinHalfLat +
        math.cos(lat1) * math.cos(lat2) * sinHalfLon * sinHalfLon;
    final c = 2 * math.atan2(math.sqrt(h), math.sqrt(math.max(0.0, 1.0 - h)));
    return earthRadiusMeters * c;
  }

  /// Geodesic destination point starting from [origin] traveling [distanceMeters]
  /// along [bearingRadians] clockwise from true north.
  static GeoPoint destinationPoint(
    GeoPoint origin,
    double distanceMeters,
    double bearingRadians,
  ) {
    final angularDistance = distanceMeters / earthRadiusMeters;
    final lat1 = toRadians(origin.latitude);
    final lon1 = toRadians(origin.longitude);

    final sinLat1 = math.sin(lat1);
    final cosLat1 = math.cos(lat1);
    final sinAd = math.sin(angularDistance);
    final cosAd = math.cos(angularDistance);

    final lat2 = math.asin(
      (sinLat1 * cosAd + cosLat1 * sinAd * math.cos(bearingRadians))
          .clamp(-1.0, 1.0),
    );
    final lon2 = lon1 +
        math.atan2(
          math.sin(bearingRadians) * sinAd * cosLat1,
          cosAd - sinLat1 * math.sin(lat2),
        );

    return GeoPoint(toDegrees(lat2), _normalizeLongitude(toDegrees(lon2)));
  }

  /// Generates a closed geodesic circle polygon approximation around [center].
  static List<GeoPoint> circleRing(
    GeoPoint center,
    double radiusMeters, {
    int segments = 64,
  }) {
    if (radiusMeters <= 0 || segments <= 0) return const [];
    final angularDistance = radiusMeters / earthRadiusMeters;
    final lat1 = toRadians(center.latitude);
    final lon1 = toRadians(center.longitude);
    final sinLat1 = math.sin(lat1);
    final cosLat1 = math.cos(lat1);
    final sinAd = math.sin(angularDistance);
    final cosAd = math.cos(angularDistance);
    final sinLat1CosAd = sinLat1 * cosAd;
    final cosLat1SinAd = cosLat1 * sinAd;
    final step = (2 * math.pi) / segments;
    return List<GeoPoint>.generate(segments, (i) {
      final bearing = step * i;
      final lat2 = math.asin(
        (sinLat1CosAd + cosLat1SinAd * math.cos(bearing)).clamp(-1.0, 1.0),
      );
      final lon2 = lon1 +
          math.atan2(
            math.sin(bearing) * cosLat1SinAd,
            cosAd - sinLat1 * math.sin(lat2),
          );
      return GeoPoint(toDegrees(lat2), _normalizeLongitude(toDegrees(lon2)));
    });
  }

  /// Computes an axis-aligned degree bounding box for [ring], or `null` if empty.
  static GeoBBox? ringBBox(List<GeoPoint> ring) {
    if (ring.isEmpty) return null;
    var minLat = ring.first.latitude;
    var maxLat = minLat;
    var minLng = ring.first.longitude;
    var maxLng = minLng;
    for (var i = 1; i < ring.length; i++) {
      final p = ring[i];
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLng) minLng = p.longitude;
      if (p.longitude > maxLng) maxLng = p.longitude;
    }
    return (minLat: minLat, maxLat: maxLat, minLng: minLng, maxLng: maxLng);
  }

  /// Arithmetic vertex centroid of a polygon [ring].
  static GeoPoint ringCentroid(List<GeoPoint> ring) {
    if (ring.isEmpty) return defaultCenter;
    var sumLat = 0.0;
    var sumLng = 0.0;
    for (var i = 0; i < ring.length; i++) {
      sumLat += ring[i].latitude;
      sumLng += ring[i].longitude;
    }
    return GeoPoint(sumLat / ring.length, sumLng / ring.length);
  }

  /// Arithmetic vertex centroid across all rings in [polygons].
  static GeoPoint polygonsCentroid(List<List<GeoPoint>> polygons) {
    var sumLat = 0.0;
    var sumLng = 0.0;
    var count = 0;
    for (final ring in polygons) {
      for (var i = 0; i < ring.length; i++) {
        sumLat += ring[i].latitude;
        sumLng += ring[i].longitude;
        count++;
      }
    }
    if (count == 0) return defaultCenter;
    return GeoPoint(sumLat / count, sumLng / count);
  }

  /// Even-odd ray-casting point-in-ring test in WGS84 degrees.
  static bool isPointInRing(GeoPoint point, List<GeoPoint> ring) {
    final n = ring.length;
    if (n < 3) return false;
    var inside = false;
    final x = point.longitude;
    final y = point.latitude;
    var xj = ring[n - 1].longitude;
    var yj = ring[n - 1].latitude;
    for (var i = 0; i < n; i++) {
      final xi = ring[i].longitude;
      final yi = ring[i].latitude;
      if ((yi > y) != (yj > y)) {
        final dy = yj - yi;
        if (x < (xj - xi) * (y - yi) / (dy == 0 ? 1e-12 : dy) + xi) {
          inside = !inside;
        }
      }
      xj = xi;
      yj = yi;
    }
    return inside;
  }

  /// Returns the closest point on the perimeter of any polygon ring in
  /// [polygons] to [origin], along with its distance in meters.
  static ({GeoPoint point, double distanceMeters})?
      nearestPointOnPolygonsBoundary(
    GeoPoint origin,
    List<List<GeoPoint>> polygons,
  ) =>
      nearestPointOnPolylines(origin, polygons, closed: true);

  /// Returns the closest point on any segment of [polylines] to [origin],
  /// along with its distance in meters. When [closed] is `true`, each polyline
  /// is treated as a closed polygon ring connecting `last` back to `first`.
  static ({GeoPoint point, double distanceMeters})? nearestPointOnPolylines(
    GeoPoint origin,
    List<List<GeoPoint>> polylines, {
    bool closed = false,
  }) {
    final cosLat0 = math.cos(toRadians(origin.latitude));
    if (cosLat0.abs() < 1e-9) return null;

    var bestDistSq = double.infinity;
    var bestX = 0.0;
    var bestY = 0.0;
    var found = false;

    for (final line in polylines) {
      if (line.length < 2) continue;
      final startIdx = closed ? 0 : 1;
      var prev = closed ? line.last : line.first;
      var prevX = earthRadiusMeters *
          toRadians(prev.longitude - origin.longitude) *
          cosLat0;
      var prevY =
          earthRadiusMeters * toRadians(prev.latitude - origin.latitude);

      for (var i = startIdx; i < line.length; i++) {
        final p = line[i];
        final currX = earthRadiusMeters *
            toRadians(p.longitude - origin.longitude) *
            cosLat0;
        final currY =
            earthRadiusMeters * toRadians(p.latitude - origin.latitude);
        final dx = currX - prevX;
        final dy = currY - prevY;
        final lenSq = dx * dx + dy * dy;
        final t = lenSq <= 1e-12
            ? 0.0
            : (-(prevX * dx + prevY * dy) / lenSq).clamp(0.0, 1.0);
        final projX = prevX + t * dx;
        final projY = prevY + t * dy;
        final distSq = projX * projX + projY * projY;
        if (distSq < bestDistSq) {
          bestDistSq = distSq;
          bestX = projX;
          bestY = projY;
          found = true;
        }
        prevX = currX;
        prevY = currY;
      }
    }

    if (!found || !bestDistSq.isFinite) return null;
    final nearestLat = origin.latitude + toDegrees(bestY / earthRadiusMeters);
    final nearestLon = _normalizeLongitude(
      origin.longitude + toDegrees(bestX / (earthRadiusMeters * cosLat0)),
    );
    final nearest = GeoPoint(nearestLat, nearestLon);
    return (
      point: nearest,
      distanceMeters: haversineMeters(origin, nearest),
    );
  }

  /// Simplifies a polyline using Ramer–Douglas–Peucker in local meters while
  /// preserving its endpoints (and closed loop closure if first == last).
  static List<GeoPoint> simplifyPolyline(
    List<GeoPoint> points, {
    double toleranceMeters = 35.0,
    int maxPoints = 64,
  }) {
    if (points.length <= 2) return List<GeoPoint>.from(points);
    final isClosed = haversineMeters(points.first, points.last) < 1.0;
    final work = isClosed ? points.sublist(0, points.length - 1) : points;
    if (work.length <= 2) return List<GeoPoint>.from(points);

    final origin = work.first;
    final cosLat0 = math.cos(toRadians(origin.latitude));
    final n = work.length;
    final xs = Float64List(n);
    final ys = Float64List(n);
    for (var i = 0; i < n; i++) {
      final p = work[i];
      xs[i] = earthRadiusMeters * toRadians(p.longitude - origin.longitude) * cosLat0;
      ys[i] = earthRadiusMeters * toRadians(p.latitude - origin.latitude);
    }

    List<int> rdpIterative(double tolSq) {
      final keep = List<bool>.filled(n, false);
      keep[0] = true;
      keep[n - 1] = true;
      final stack = <int>[0, n - 1];
      while (stack.isNotEmpty) {
        final end = stack.removeLast();
        final start = stack.removeLast();
        if (end - start <= 1) continue;
        final ax = xs[start];
        final ay = ys[start];
        final dx = xs[end] - ax;
        final dy = ys[end] - ay;
        final lenSq = dx * dx + dy * dy;
        var maxDistSq = -1.0;
        var maxIdx = start;
        for (var i = start + 1; i < end; i++) {
          final px = xs[i] - ax;
          final py = ys[i] - ay;
          final t = lenSq <= 1e-12
              ? 0.0
              : ((px * dx + py * dy) / lenSq).clamp(0.0, 1.0);
          final ex = px - t * dx;
          final ey = py - t * dy;
          final dSq = ex * ex + ey * ey;
          if (dSq > maxDistSq) {
            maxDistSq = dSq;
            maxIdx = i;
          }
        }
        if (maxDistSq > tolSq) {
          keep[maxIdx] = true;
          stack
            ..add(maxIdx)
            ..add(end)
            ..add(start)
            ..add(maxIdx);
        }
      }
      return [
        for (var i = 0; i < n; i++)
          if (keep[i]) i,
      ];
    }

    var tol = toleranceMeters;
    var indices = rdpIterative(tol * tol);
    while (indices.length > maxPoints && tol < 2000.0) {
      tol *= 1.6;
      indices = rdpIterative(tol * tol);
    }
    final result = [for (final i in indices) work[i]];
    if (isClosed && result.length >= 2) {
      result.add(result.first);
    }
    return result;
  }

  /// Formats a metric distance nicely (e.g., `450 m` or `3.2 km`).
  static String formatMeters(double meters) {
    if (meters < 1000) {
      return '${meters.round()} m';
    }
    final km = meters / 1000.0;
    if (km >= 100) {
      return '${km.toStringAsFixed(0)} km';
    }
    if (km >= 10) {
      return '${km.toStringAsFixed(1)} km';
    }
    return '${km.toStringAsFixed(2)} km';
  }

  static double _normalizeLongitude(double lon) {
    var normalized = (lon + 180.0) % 360.0;
    if (normalized < 0) normalized += 360.0;
    return normalized - 180.0;
  }
}

/// Axis-aligned geographic bounding box in WGS84 degrees.
typedef GeoBBox = ({
  double minLat,
  double maxLat,
  double minLng,
  double maxLng,
});
