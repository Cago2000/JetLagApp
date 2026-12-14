import 'geo_models.dart';

/// Where a position lies relative to the game area.
enum GpsAreaStatus {
  /// No game area has been defined yet.
  noArea('No game area set'),

  /// Inside the part of the game area that is still possible.
  remaining('In remaining area'),

  /// Inside the game area, but already eliminated by a question.
  eliminated('In eliminated area'),

  /// Outside the game area.
  outside('Outside game area');

  const GpsAreaStatus(this.label);

  final String label;
}

/// Everything the GPS pin info popup can say about a position.
class GpsLocationInfo {
  const GpsLocationInfo({
    required this.position,
    this.city,
    this.district,
    this.elevationMeters,
    this.nearestStationName,
    this.nearestStationMeters,
    this.areaStatus = GpsAreaStatus.noArea,
    this.isMock = false,
    this.updatedAt,
  });

  final GeoPoint position;
  final String? city;
  final String? district;
  final double? elevationMeters;
  final String? nearestStationName;
  final double? nearestStationMeters;
  final GpsAreaStatus areaStatus;
  final bool isMock;
  final DateTime? updatedAt;

  /// `[City]-[District]` (e.g. `Essen-Frohnhausen`); falls back to whichever
  /// part is known, or `null` if neither is.
  String? get placeLabel => formatPlaceLabel(city, district);

  GpsLocationInfo copyWith({
    String? city,
    String? district,
    double? elevationMeters,
  }) =>
      GpsLocationInfo(
        position: position,
        city: city ?? this.city,
        district: district ?? this.district,
        elevationMeters: elevationMeters ?? this.elevationMeters,
        nearestStationName: nearestStationName,
        nearestStationMeters: nearestStationMeters,
        areaStatus: areaStatus,
        isMock: isMock,
        updatedAt: updatedAt,
      );

  static String? formatPlaceLabel(String? city, String? district) {
    final c = city?.trim() ?? '';
    final d = district?.trim() ?? '';
    if (c.isNotEmpty && d.isNotEmpty) {
      return c.toLowerCase() == d.toLowerCase() ? c : '$c-$d';
    }
    if (c.isNotEmpty) return c;
    if (d.isNotEmpty) return d;
    return null;
  }
}
