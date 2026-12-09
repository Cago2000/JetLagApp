import 'dart:math' as math;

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
        latitude.toStringAsFixed(7),
        longitude.toStringAsFixed(7),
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

/// A named city or region boundary added to the game's play area.
class SelectedRegion {
  const SelectedRegion({
    required this.id,
    required this.name,
    required this.points,
  });

  final String id;
  final String name;
  final List<GeoPoint> points;

  SelectedRegion copyWith({
    String? id,
    String? name,
    List<GeoPoint>? points,
  }) =>
      SelectedRegion(
        id: id ?? this.id,
        name: name ?? this.name,
        points: points ?? this.points,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'points': points.map((p) => p.toJson()).toList(),
      };

  factory SelectedRegion.fromJson(Map<String, dynamic> json) => SelectedRegion(
        id: json['id'] as String,
        name: json['name'] as String? ?? 'Region',
        points: (json['points'] as List<dynamic>? ?? const [])
            .map((e) => GeoPoint.fromJson(e as Map<String, dynamic>))
            .toList(),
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
    if (radiusMeters <= 0) return const [];
    final pts = <GeoPoint>[];
    for (var i = 0; i < segments; i++) {
      final bearing = (2 * math.pi * i) / segments;
      pts.add(destinationPoint(center, radiusMeters, bearing));
    }
    return pts;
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
