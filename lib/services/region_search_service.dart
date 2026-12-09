import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import '../geometry/map_geometry_engine.dart';
import '../models/geo_models.dart';

/// A city, town, or administrative region returned by OpenStreetMap Nominatim.
class RegionPlace {
  const RegionPlace({
    required this.id,
    required this.name,
    required this.displayName,
    required this.placeType,
    required this.center,
    required this.boundaryPolygon,
    required this.hasExactPolygon,
  });

  final String id;
  final String name;
  final String displayName;
  final String placeType;
  final GeoPoint center;
  final List<GeoPoint> boundaryPolygon;
  final bool hasExactPolygon;
}

/// Result returned when searching for cities or regions.
class RegionSearchResult {
  const RegionSearchResult.success(this.places) : errorMessage = null;

  const RegionSearchResult.failure(this.errorMessage) : places = const [];

  final List<RegionPlace> places;
  final String? errorMessage;

  bool get isSuccess => errorMessage == null;
}

/// Searches cities, towns, and administrative boundaries via OpenStreetMap Nominatim.
class RegionSearchService {
  RegionSearchService({http.Client? client})
      : _client = client ?? http.Client();

  final http.Client _client;

  static final Uri _nominatimSearchUri =
      Uri.parse('https://nominatim.openstreetmap.org/search');

  Future<RegionSearchResult> searchPlaces(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return const RegionSearchResult.failure(
        'Enter a city, town, or region name to search.',
      );
    }

    try {
      final uri = _nominatimSearchUri.replace(
        queryParameters: {
          'q': trimmed,
          'format': 'jsonv2',
          'polygon_geojson': '1',
          'polygon_threshold': '0.0015',
          'limit': '8',
        },
      );

      final response = await _client
          .get(
            uri,
            headers: const {
              'Accept': 'application/json',
              'User-Agent': 'JetLagHideAndSeekTracker/1.0',
            },
          )
          .timeout(const Duration(seconds: 15));

      if (response.statusCode != 200) {
        return RegionSearchResult.failure(
          'City search returned HTTP ${response.statusCode}.',
        );
      }

      final bodyText = utf8.decode(response.bodyBytes, allowMalformed: true);
      final decoded = jsonDecode(bodyText);
      if (decoded is! List<dynamic>) {
        return const RegionSearchResult.failure(
          'Unexpected response from city search.',
        );
      }

      final places = parseNominatimResponse(decoded);
      return RegionSearchResult.success(places);
    } catch (e) {
      return RegionSearchResult.failure('City search failed: $e');
    }
  }

  /// Parses a Nominatim JSONv2 array into simplified [RegionPlace] boundaries.
  static List<RegionPlace> parseNominatimResponse(List<dynamic> jsonList) {
    final places = <RegionPlace>[];

    for (final raw in jsonList) {
      if (raw is! Map<String, dynamic>) continue;

      final lat = double.tryParse(raw['lat']?.toString() ?? '');
      final lon = double.tryParse(raw['lon']?.toString() ?? '');
      if (lat == null || lon == null) continue;
      final center = GeoPoint(lat, lon);

      final displayName = (raw['display_name'] as String?)?.trim() ?? '';
      final rawName = (raw['name'] as String?)?.trim() ?? '';
      final name = rawName.isNotEmpty
          ? rawName
          : (displayName.split(',').firstOrNull?.trim() ?? 'Unknown Region');

      final placeType = (raw['addresstype'] as String?)?.trim() ??
          (raw['type'] as String?)?.trim() ??
          'region';
      final id = '${raw['osm_type'] ?? 'place'}_${raw['osm_id'] ?? name}';

      final geojson = raw['geojson'] as Map<String, dynamic>?;
      final extracted = _extractBoundaryFromGeoJson(geojson);

      List<GeoPoint> boundary;
      var hasExactPolygon = false;
      if (extracted != null && extracted.length >= 3) {
        boundary = MapGeometryEngine.simplifyRing(extracted, maxPoints: 120);
        hasExactPolygon = true;
      } else {
        boundary = _boundaryFromBoundingBox(raw['boundingbox'], center);
      }

      places.add(
        RegionPlace(
          id: id,
          name: name,
          displayName: displayName.isNotEmpty ? displayName : name,
          placeType: placeType,
          center: center,
          boundaryPolygon: boundary,
          hasExactPolygon: hasExactPolygon,
        ),
      );
    }

    // Prefer results with exact polygons first while keeping Nominatim relevance order.
    places.sort((a, b) {
      if (a.hasExactPolygon == b.hasExactPolygon) return 0;
      return a.hasExactPolygon ? -1 : 1;
    });
    return places;
  }

  static List<GeoPoint>? _extractBoundaryFromGeoJson(
    Map<String, dynamic>? geojson,
  ) {
    if (geojson == null) return null;
    final type = geojson['type'] as String?;
    final coords = geojson['coordinates'];
    if (type == null || coords == null) return null;

    if (type == 'Polygon' && coords is List && coords.isNotEmpty) {
      return _coordRingToGeoPoints(coords.first);
    }

    if (type == 'MultiPolygon' && coords is List && coords.isNotEmpty) {
      List<GeoPoint>? largest;
      var largestExtent = -1.0;
      for (final poly in coords) {
        if (poly is List && poly.isNotEmpty) {
          final ring = _coordRingToGeoPoints(poly.first);
          if (ring != null && ring.length >= 3) {
            final extent = _approxRingSpanSq(ring);
            if (extent > largestExtent) {
              largestExtent = extent;
              largest = ring;
            }
          }
        }
      }
      return largest;
    }

    return null;
  }

  static List<GeoPoint>? _coordRingToGeoPoints(dynamic rawRing) {
    if (rawRing is! List) return null;
    final pts = <GeoPoint>[];
    for (final entry in rawRing) {
      if (entry is List && entry.length >= 2) {
        final lng = (entry[0] as num?)?.toDouble();
        final lat = (entry[1] as num?)?.toDouble();
        if (lat != null && lng != null) {
          pts.add(GeoPoint(lat, lng));
        }
      }
    }
    if (pts.length >= 2 && pts.first == pts.last) {
      pts.removeLast();
    }
    return pts.length >= 3 ? pts : null;
  }

  static List<GeoPoint> _boundaryFromBoundingBox(
    dynamic rawBox,
    GeoPoint fallbackCenter,
  ) {
    if (rawBox is List && rawBox.length == 4) {
      final south = double.tryParse(rawBox[0].toString());
      final north = double.tryParse(rawBox[1].toString());
      final west = double.tryParse(rawBox[2].toString());
      final east = double.tryParse(rawBox[3].toString());
      if (south != null &&
          north != null &&
          west != null &&
          east != null &&
          (north - south).abs() > 1e-5 &&
          (east - west).abs() > 1e-5) {
        return [
          GeoPoint(south, west),
          GeoPoint(south, east),
          GeoPoint(north, east),
          GeoPoint(north, west),
        ];
      }
    }
    return GeoMath.circleRing(fallbackCenter, 5000, segments: 24);
  }

  static double _approxRingSpanSq(List<GeoPoint> ring) {
    var minLat = ring.first.latitude;
    var maxLat = ring.first.latitude;
    var minLng = ring.first.longitude;
    var maxLng = ring.first.longitude;
    for (final p in ring.skip(1)) {
      minLat = math.min(minLat, p.latitude);
      maxLat = math.max(maxLat, p.latitude);
      minLng = math.min(minLng, p.longitude);
      maxLng = math.max(maxLng, p.longitude);
    }
    return (maxLat - minLat) * (maxLng - minLng);
  }
}
