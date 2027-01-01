import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import 'api_cache.dart';

import '../geometry/map_geometry_engine.dart';
import '../models/geo_models.dart';

/// A city, town, municipality, village, or borough returned by OpenStreetMap Nominatim.
class RegionPlace {
  const RegionPlace({
    required this.id,
    required this.name,
    required this.displayName,
    required this.placeType,
    required this.center,
    required this.boundaryPolygon,
    required this.hasExactPolygon,
    this.country = '',
    this.state = '',
  });

  final String id;
  final String name;
  final String displayName;
  final String placeType;
  final GeoPoint center;
  final List<GeoPoint> boundaryPolygon;
  final bool hasExactPolygon;
  final String country;
  final String state;
}

/// Result returned when searching for cities.
class RegionSearchResult {
  const RegionSearchResult.success(this.places) : errorMessage = null;

  const RegionSearchResult.failure(this.errorMessage) : places = const [];

  final List<RegionPlace> places;
  final String? errorMessage;

  bool get isSuccess => errorMessage == null;
}

/// Searches cities, towns, and municipalities via OpenStreetMap Nominatim.
class RegionSearchService {
  RegionSearchService({http.Client? client})
      : _client = client ?? CachingHttpClient(http.Client());

  final http.Client _client;

  /// Nominatim `addresstype` / `type` values accepted as playable cities.
  /// Broader regions, states, counties, cantons, countries, roads, and POIs
  /// are filtered out so only cities/towns/municipalities can be selected.
  static const Set<String> allowedCityPlaceTypes = {
    'city',
    'town',
    'village',
    'municipality',
    'borough',
  };

  static final Uri _nominatimSearchUri =
      Uri.parse('https://nominatim.openstreetmap.org/search');
  static const List<String> _overpassEndpoints = [
    'https://overpass-api.de/api/interpreter',
    'https://overpass.private.coffee/api/interpreter',
    'https://maps.vk.com/osm/tools/overpass/api/interpreter',
  ];

  Future<RegionSearchResult> searchPlaces(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return const RegionSearchResult.failure(
        'Enter a city or town name to search.',
      );
    }

    try {
      final uri = _nominatimSearchUri.replace(
        queryParameters: {
          'q': trimmed,
          'format': 'jsonv2',
          'addressdetails': '1',
          'polygon_geojson': '1',
          'polygon_threshold': '0.0015',
          'limit': '12',
        },
      );

      final response = await _client
          .get(
            uri,
            headers: const {
              'Accept': 'application/json',
              'Accept-Language': 'en',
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

  /// Reverse-geocodes [point] into a city and district/suburb name.
  ///
  /// Coordinates are rounded to ~11 m so repeated lookups hit the API cache.
  /// Returns `null` on any failure.
  Future<({String? city, String? district})?> reverseGeocode(
    GeoPoint point,
  ) async {
    try {
      final uri = Uri.parse('https://nominatim.openstreetmap.org/reverse')
          .replace(
        queryParameters: {
          'lat': point.latitude.toStringAsFixed(4),
          'lon': point.longitude.toStringAsFixed(4),
          'format': 'jsonv2',
          'zoom': '14',
          'addressdetails': '1',
        },
      );
      final response = await _client.get(
        uri,
        headers: const {
          'Accept': 'application/json',
          'User-Agent': 'JetLagHideAndSeekTracker/1.0',
        },
      ).timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) return null;
      return parseReverseAddress(decoded);
    } catch (_) {
      return null;
    }
  }

  /// Extracts city and district names from a Nominatim reverse-geocode reply.
  static ({String? city, String? district}) parseReverseAddress(
    Map<String, dynamic> json,
  ) {
    final address = json['address'];
    if (address is! Map<String, dynamic>) return (city: null, district: null);
    String? pick(List<String> keys) {
      for (final k in keys) {
        final v = (address[k] as String?)?.trim();
        if (v != null && v.isNotEmpty) return v;
      }
      return null;
    }

    return (
      city: pick(const ['city', 'town', 'village', 'municipality']),
      district: pick(
        const ['suburb', 'neighbourhood', 'city_district', 'borough', 'quarter'],
      ),
    );
  }

  /// Reverse-geocodes [point] into a country and state/province name for
  /// organizing cached cities hierarchically. Returns `null` on failure.
  Future<({String country, String state})?> reverseGeocodeCountryState(
    GeoPoint point,
  ) async {
    try {
      final uri = Uri.parse('https://nominatim.openstreetmap.org/reverse')
          .replace(
        queryParameters: {
          'lat': point.latitude.toStringAsFixed(3),
          'lon': point.longitude.toStringAsFixed(3),
          'format': 'jsonv2',
          'zoom': '10',
          'addressdetails': '1',
        },
      );
      final response = await _client.get(
        uri,
        headers: const {
          'Accept': 'application/json',
          'Accept-Language': 'en',
          'User-Agent': 'JetLagHideAndSeekTracker/1.0',
        },
      ).timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) return null;
      final parsed = extractCountryAndState(
        decoded,
        displayName: (decoded['display_name'] as String?)?.trim() ?? '',
      );
      if (parsed.country.isEmpty && parsed.state.isEmpty) return null;
      return parsed;
    } catch (_) {
      return null;
    }
  }

  /// Extracts normalized `(country, state)` metadata from a Nominatim search or
  /// reverse-geocode entry, preferring structured `address` fields and falling
  /// back to comma-separated `display_name` parts when `address` is absent.
  static ({String country, String state}) extractCountryAndState(
    Map<String, dynamic> raw, {
    String displayName = '',
  }) {
    final address = raw['address'];
    String country = '';
    String state = '';
    if (address is Map<String, dynamic>) {
      country = (address['country'] as String?)?.trim() ?? '';
      for (final key in const [
        'state',
        'region',
        'province',
        'state_district',
        'territory',
      ]) {
        final v = (address[key] as String?)?.trim() ?? '';
        if (v.isNotEmpty) {
          state = v;
          break;
        }
      }
    }

    if (country.isEmpty && displayName.isNotEmpty) {
      final parts = displayName
          .split(',')
          .map((p) => p.trim())
          .where((p) => p.isNotEmpty)
          .toList();
      if (parts.length >= 2) {
        country = parts.last;
      }
      if (state.isEmpty && parts.length >= 3) {
        var idx = parts.length - 2;
        if (idx >= 1 && RegExp(r'^\d[\d\s-]*$').hasMatch(parts[idx])) {
          idx--;
        }
        if (idx >= 1) {
          state = parts[idx];
        }
      }
    }

    if (state.isNotEmpty &&
        country.isNotEmpty &&
        state.toLowerCase() == country.toLowerCase()) {
      state = '';
    }
    return (country: country, state: state);
  }

  /// Parses a Nominatim JSONv2 array into simplified city [RegionPlace] boundaries,
  /// filtering out non-city results such as regions, states, counties, and countries.
  static List<RegionPlace> parseNominatimResponse(List<dynamic> jsonList) {
    final places = <RegionPlace>[];

    for (final raw in jsonList) {
      if (raw is! Map<String, dynamic>) continue;

      final lat = double.tryParse(raw['lat']?.toString() ?? '');
      final lon = double.tryParse(raw['lon']?.toString() ?? '');
      if (lat == null || lon == null) continue;
      final center = GeoPoint(lat, lon);

      final addressType =
          (raw['addresstype'] as String?)?.trim().toLowerCase() ?? '';
      final rawType = (raw['type'] as String?)?.trim().toLowerCase() ?? '';
      final placeType = addressType.isNotEmpty ? addressType : rawType;
      if (!allowedCityPlaceTypes.contains(placeType)) continue;

      final displayName = (raw['display_name'] as String?)?.trim() ?? '';
      final rawName = (raw['name'] as String?)?.trim() ?? '';
      final name = rawName.isNotEmpty
          ? rawName
          : (displayName.split(',').firstOrNull?.trim() ?? 'Unknown City');

      final id = '${raw['osm_type'] ?? 'place'}_${raw['osm_id'] ?? name}';
      final locMeta = extractCountryAndState(raw, displayName: displayName);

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
          country: locMeta.country,
          state: locMeta.state,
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

  static String _districtsClauses(
    ({double minLat, double minLng, double maxLat, double maxLng}) bbox,
  ) {
    final b = '${bbox.minLat},${bbox.minLng},${bbox.maxLat},${bbox.maxLng}';
    return 'relation["boundary"="administrative"]["admin_level"="10"]["name"]($b);'
        'relation["boundary"="administrative"]["admin_level"="9"]["name"]($b);'
        'relation["place"="suburb"]["name"]($b);'
        'relation["place"="quarter"]["name"]($b);'
        'relation["place"="city_district"]["name"]($b);'
        'relation["place"="borough"]["name"]($b);';
  }

  static bool _isLargeBbox(
    ({double minLat, double minLng, double maxLat, double maxLng}) bbox,
  ) =>
      (bbox.maxLat - bbox.minLat) > 0.35 || (bbox.maxLng - bbox.minLng) > 0.45;

  Future<(Map<String, dynamic>?, int elapsedMs, bool fromCache)>
      _postOverpassJson(String query) async {
    final totalSw = Stopwatch()..start();
    const transientCodes = {429, 500, 502, 503, 504};
    var sawTransientBusy = false;

    Future<(Map<String, dynamic>?, bool)> tryAllEndpoints() async {
      for (final endpoint in _overpassEndpoints) {
        try {
          final response = await _client
              .post(
                Uri.parse(endpoint),
                headers: const {
                  'Content-Type':
                      'application/x-www-form-urlencoded; charset=UTF-8',
                  'User-Agent': 'JetLagHideAndSeekTracker/1.0',
                },
                body: {'data': query},
              )
              .timeout(const Duration(seconds: 55));
          if (transientCodes.contains(response.statusCode)) {
            sawTransientBusy = true;
            continue;
          }
          if (response.statusCode != 200) continue;

          final text = utf8.decode(response.bodyBytes, allowMalformed: true);
          if (!text.trimLeft().startsWith('{')) continue;

          final decoded = jsonDecode(text);
          if (decoded is! Map<String, dynamic>) continue;
          if (decoded['error'] != null) {
            sawTransientBusy = true;
            continue;
          }
          if (decoded['remark'] is String &&
              (decoded['remark'] as String).toLowerCase().contains('error')) {
            sawTransientBusy = true;
            continue;
          }
          final fromCache = response.headers['x-api-cache'] == 'hit';
          return (decoded, fromCache);
        } catch (_) {
          // Try fallback Overpass mirror
        }
      }
      return (null, false);
    }

    final (first, firstFromCache) = await tryAllEndpoints();
    if (first != null) return (first, totalSw.elapsedMilliseconds, firstFromCache);

    // If real network endpoints were transiently busy (e.g. 502/429), pause briefly and retry once.
    if (sawTransientBusy && totalSw.elapsedMilliseconds > 250) {
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      final (retry, retryFromCache) = await tryAllEndpoints();
      return (retry, totalSw.elapsedMilliseconds, retryFromCache);
    }
    return (null, totalSw.elapsedMilliseconds, false);
  }

  /// Splits city polygons spatially into compact clusters whose bounding boxes
  /// stay small enough for fast Overpass district queries.
  static List<List<List<GeoPoint>>> _clusterPolygons(
    List<List<GeoPoint>> polygons, {
    int maxPerCluster = 6,
    double maxLatSpan = 0.32,
    double maxLngSpan = 0.42,
  }) {
    if (polygons.isEmpty) return const [];
    final pts = [for (final poly in polygons) ...poly];
    final bbox = MapGeometryEngine.boundingBox(pts);
    if (polygons.length <= 1 ||
        bbox == null ||
        (polygons.length <= maxPerCluster &&
            (bbox.maxLat - bbox.minLat) <= maxLatSpan &&
            (bbox.maxLng - bbox.minLng) <= maxLngSpan)) {
      return [polygons];
    }

    final splitByLng =
        (bbox.maxLng - bbox.minLng) >= (bbox.maxLat - bbox.minLat);
    final sortKeyByPoly = <List<GeoPoint>, double>{
      for (final poly in polygons)
        poly: splitByLng
            ? GeoMath.ringCentroid(poly).longitude
            : GeoMath.ringCentroid(poly).latitude,
    };
    final sorted = List<List<GeoPoint>>.from(polygons)
      ..sort((a, b) => sortKeyByPoly[a]!.compareTo(sortKeyByPoly[b]!));
    final mid = sorted.length ~/ 2;
    return [
      ..._clusterPolygons(
        sorted.sublist(0, mid),
        maxPerCluster: maxPerCluster,
        maxLatSpan: maxLatSpan,
        maxLngSpan: maxLngSpan,
      ),
      ..._clusterPolygons(
        sorted.sublist(mid),
        maxPerCluster: maxPerCluster,
        maxLatSpan: maxLatSpan,
        maxLngSpan: maxLngSpan,
      ),
    ];
  }

  static List<({double minLat, double minLng, double maxLat, double maxLng})>
      _tileBboxForLargeRegion(
    ({double minLat, double minLng, double maxLat, double maxLng}) bbox, {
    double stepLat = 0.30,
    double stepLng = 0.40,
  }) {
    final boxes =
        <({double minLat, double minLng, double maxLat, double maxLng})>[];
    for (var lat = bbox.minLat; lat < bbox.maxLat; lat += stepLat) {
      final nLat = math.min(bbox.maxLat, lat + stepLat);
      for (var lng = bbox.minLng; lng < bbox.maxLng; lng += stepLng) {
        final nLng = math.min(bbox.maxLng, lng + stepLng);
        boxes.add((minLat: lat, minLng: lng, maxLat: nLat, maxLng: nLng));
      }
    }
    return boxes;
  }

  /// Fetches city districts (Stadtteile / suburbs / quarters) inside the
  /// selected city [regionPolygons] from the Overpass API.
  /// Multi-city selections with a wide bounding box are clustered spatially
  /// so each Overpass district query stays fast and avoids timeouts.
  Future<
      ({
        List<DistrictBoundary> districts,
        List<DistrictBoundary> cities,
        String? errorMessage,
        bool fromCache,
      })> fetchDistrictsAndCitiesInRegions(
    List<List<GeoPoint>> regionPolygons, {
    void Function(String status)? onProgress,
  }) async {
    final validPolys =
        regionPolygons.where((p) => p.length >= 3).toList();
    if (validPolys.isEmpty) {
      return (
        districts: const <DistrictBoundary>[],
        cities: const <DistrictBoundary>[],
        errorMessage: null,
        fromCache: true,
      );
    }

    final allPts = [for (final poly in validPolys) ...poly];
    final bbox = MapGeometryEngine.boundingBox(allPts);
    if (bbox == null) {
      return (
        districts: const <DistrictBoundary>[],
        cities: const <DistrictBoundary>[],
        errorMessage: null,
        fromCache: true,
      );
    }

    if (!_isLargeBbox(bbox)) {
      final query =
          '[out:json][timeout:45];(${_districtsClauses(bbox)});out geom qt;';
      final (decoded, _, fromCache) = await _postOverpassJson(query);
      if (decoded == null) {
        return (
          districts: const <DistrictBoundary>[],
          cities: const <DistrictBoundary>[],
          errorMessage:
              'Could not load districts from OpenStreetMap (Overpass timed out or unavailable).',
          fromCache: false,
        );
      }
      final districts = parseOverpassDistricts(decoded, validPolys);
      return (
        districts: districts,
        cities: const <DistrictBoundary>[],
        errorMessage: null,
        fromCache: fromCache,
      );
    }

    // Wide multi-city or large-city selection: query districts per compact cluster/tile.
    final batches = <({
      ({double minLat, double minLng, double maxLat, double maxLng}) bbox,
      List<List<GeoPoint>> polygons,
    })>[];
    for (final cluster in _clusterPolygons(validPolys)) {
      final cBox = MapGeometryEngine.boundingBox(
        [for (final poly in cluster) ...poly],
      );
      if (cBox == null) continue;
      if (_isLargeBbox(cBox)) {
        for (final tile in _tileBboxForLargeRegion(cBox)) {
          batches.add((bbox: tile, polygons: cluster));
        }
      } else {
        batches.add((bbox: cBox, polygons: cluster));
      }
    }

    var allFromCache = true;
    var failedDistrictQueries = 0;
    var lastCallMs = 0;
    var lastCallFromCache = true;
    final byId = <String, DistrictBoundary>{};

    for (var i = 0; i < batches.length; i++) {
      final batch = batches[i];
      if (i > 0 && !lastCallFromCache && lastCallMs > 50) {
        await Future<void>.delayed(const Duration(milliseconds: 1100));
      }
      onProgress?.call('Loading districts (${i + 1}/${batches.length})...');
      final dQuery =
          '[out:json][timeout:45];(${_districtsClauses(batch.bbox)});out geom qt;';
      final (dDecoded, elapsedMs, dFromCache) = await _postOverpassJson(dQuery);
      lastCallMs = elapsedMs;
      lastCallFromCache = dFromCache;
      if (!dFromCache) allFromCache = false;
      if (dDecoded == null) {
        failedDistrictQueries++;
        continue;
      }
      for (final d in parseOverpassDistricts(dDecoded, batch.polygons)) {
        byId[d.id] = d;
      }
    }

    final merged = byId.values.toList()..sort((a, b) => a.name.compareTo(b.name));
    String? errorMessage;
    if (merged.isEmpty &&
        batches.isNotEmpty &&
        failedDistrictQueries == batches.length) {
      errorMessage =
          'Could not load districts from OpenStreetMap (Overpass timed out or unavailable).';
    } else if (failedDistrictQueries > 0) {
      errorMessage =
          'Some district queries timed out ($failedDistrictQueries/${batches.length} failed); retry to load missing districts.';
    }
    return (
      districts: merged,
      cities: const <DistrictBoundary>[],
      errorMessage: errorMessage,
      fromCache: allFromCache,
    );
  }

  /// Fetches city districts (Stadtteile / suburbs / quarters) inside [regionPolygons]
  /// from the Overpass API. Returns an empty list if none are found or on error.
  Future<List<DistrictBoundary>> fetchDistrictsInRegions(
    List<List<GeoPoint>> regionPolygons,
  ) async =>
      (await fetchDistrictsAndCitiesInRegions(regionPolygons)).districts;

  /// Parses Overpass JSON `elements` into [DistrictBoundary] polygons inside [regionPolygons].
  /// Prefers `admin_level=10` per region/city polygon, falling back to `admin_level=9` / suburb
  /// for cities that do not define level-10 subdivisions.
  static List<DistrictBoundary> parseOverpassDistricts(
    Map<String, dynamic> json,
    List<List<GeoPoint>> regionPolygons,
  ) {
    final elements = json['elements'];
    if (elements is! List) return const [];

    final level10ByRegion = <int, List<DistrictBoundary>>{};
    final fallbackByRegion = <int, List<DistrictBoundary>>{};
    final seenLevel10 = <String>{};
    final seenFallback = <String>{};

    for (final el in elements) {
      if (el is! Map<String, dynamic>) continue;
      final tags = el['tags'];
      if (tags is! Map<String, dynamic>) continue;
      final name = (tags['name'] as String?)?.trim() ?? '';
      if (name.isEmpty) continue;

      final adminLevel = tags['admin_level']?.toString();
      final place = (tags['place'] as String?)?.trim().toLowerCase() ?? '';
      final isSuburbTag = place == 'suburb' ||
          place == 'quarter' ||
          place == 'city_district' ||
          place == 'borough';
      if (adminLevel != '9' && adminLevel != '10' && !isSuburbTag) {
        if (adminLevel != null ||
            place == 'city' ||
            place == 'town' ||
            place == 'municipality') {
          continue;
        }
      }

      List<GeoPoint>? ring;
      if (el['type'] == 'relation' && el['members'] is List) {
        ring = _assembleOuterRing(el['members'] as List<dynamic>);
      } else if (el['geometry'] is List) {
        ring = _parseOverpassWayGeometry(el['geometry'] as List<dynamic>);
      }
      if (ring == null || ring.length < 3) continue;

      final centroid = ringCentroid(ring);
      var regionIdx = -1;
      for (var i = 0; i < regionPolygons.length; i++) {
        if (MapGeometryEngine.isPointInRing(centroid, regionPolygons[i])) {
          regionIdx = i;
          break;
        }
      }
      if (regionIdx == -1) continue;

      final simplified = MapGeometryEngine.simplifyRing(ring, maxPoints: 80);
      if (simplified.length < 3) continue;

      final id = '${el['type'] ?? 'rel'}_${el['id'] ?? name}';
      final district = DistrictBoundary(
        id: id,
        name: name,
        points: simplified,
      );
      final key = '$regionIdx:${name.toLowerCase()}';
      if (adminLevel == '10') {
        if (seenLevel10.add(key)) {
          (level10ByRegion[regionIdx] ??= []).add(district);
        }
      } else {
        if (seenFallback.add(key)) {
          (fallbackByRegion[regionIdx] ??= []).add(district);
        }
      }
    }

    final districts = <DistrictBoundary>[];
    final regionKeys = {
      ...level10ByRegion.keys,
      ...fallbackByRegion.keys,
    };
    for (final rIdx in regionKeys) {
      final l10 = level10ByRegion[rIdx];
      if (l10 != null && l10.isNotEmpty) {
        districts.addAll(l10);
      } else {
        final fb = fallbackByRegion[rIdx];
        if (fb != null) districts.addAll(fb);
      }
    }
    districts.sort((a, b) => a.name.compareTo(b.name));
    return districts;
  }

  static List<GeoPoint>? _parseOverpassWayGeometry(List<dynamic> geometry) {
    final pts = <GeoPoint>[];
    for (final node in geometry) {
      if (node is! Map<String, dynamic>) continue;
      final lat = (node['lat'] as num?)?.toDouble();
      final lon = (node['lon'] as num?)?.toDouble();
      if (lat != null && lon != null) {
        pts.add(GeoPoint(lat, lon));
      }
    }
    if (pts.length >= 2 && pts.first == pts.last) {
      pts.removeLast();
    }
    return pts.length >= 3 ? pts : null;
  }

  static List<GeoPoint>? _assembleOuterRing(List<dynamic> members) {
    final segments = <List<GeoPoint>>[];
    for (final m in members) {
      if (m is! Map<String, dynamic>) continue;
      final role = (m['role'] as String?) ?? '';
      if (role.isNotEmpty && role != 'outer') continue;
      final geom = m['geometry'];
      if (geom is! List || geom.isEmpty) continue;
      final seg = <GeoPoint>[];
      for (final node in geom) {
        if (node is! Map<String, dynamic>) continue;
        final lat = (node['lat'] as num?)?.toDouble();
        final lon = (node['lon'] as num?)?.toDouble();
        if (lat != null && lon != null) {
          seg.add(GeoPoint(lat, lon));
        }
      }
      if (seg.length >= 2) {
        segments.add(seg);
      }
    }
    if (segments.isEmpty) return null;

    final rings = <List<GeoPoint>>[];
    while (segments.isNotEmpty) {
      final ring = List<GeoPoint>.from(segments.removeAt(0));
      // Points prepended before ring.first are pushed onto prefix in reverse so
      // prepending stays O(1) amortized instead of shifting the ring list.
      final prefix = <GeoPoint>[];
      while (segments.isNotEmpty) {
        final head = prefix.isEmpty ? ring.first : prefix.last;
        final tail = ring.last;
        if (ring.length + prefix.length >= 4 && _closePoints(head, tail)) {
          break;
        }
        var matchedIndex = -1;
        var appendAtEnd = true;
        var reverse = false;
        for (var i = 0; i < segments.length; i++) {
          final seg = segments[i];
          if (_closePoints(tail, seg.first)) {
            matchedIndex = i;
            appendAtEnd = true;
            reverse = false;
            break;
          }
          if (_closePoints(tail, seg.last)) {
            matchedIndex = i;
            appendAtEnd = true;
            reverse = true;
            break;
          }
          if (_closePoints(head, seg.last)) {
            matchedIndex = i;
            appendAtEnd = false;
            reverse = false;
            break;
          }
          if (_closePoints(head, seg.first)) {
            matchedIndex = i;
            appendAtEnd = false;
            reverse = true;
            break;
          }
        }
        if (matchedIndex == -1) break;
        final next = segments.removeAt(matchedIndex);
        if (appendAtEnd) {
          if (reverse) {
            for (var i = next.length - 2; i >= 0; i--) {
              ring.add(next[i]);
            }
          } else {
            for (var i = 1; i < next.length; i++) {
              ring.add(next[i]);
            }
          }
        } else {
          if (reverse) {
            for (var i = 1; i < next.length; i++) {
              prefix.add(next[i]);
            }
          } else {
            for (var i = next.length - 2; i >= 0; i--) {
              prefix.add(next[i]);
            }
          }
        }
      }
      final combined = prefix.isEmpty ? ring : [...prefix.reversed, ...ring];
      if (combined.length >= 2 && _closePoints(combined.first, combined.last)) {
        combined.removeLast();
      }
      if (combined.length >= 3) {
        rings.add(combined);
      }
    }
    if (rings.isEmpty) return null;
    if (rings.length == 1) return rings.first;
    var largest = rings.first;
    var largestSpan = _approxRingSpanSq(largest);
    for (var i = 1; i < rings.length; i++) {
      final span = _approxRingSpanSq(rings[i]);
      if (span > largestSpan) {
        largestSpan = span;
        largest = rings[i];
      }
    }
    return largest;
  }

  static bool _closePoints(GeoPoint a, GeoPoint b) =>
      (a.latitude - b.latitude).abs() < 1e-4 &&
      (a.longitude - b.longitude).abs() < 1e-4;

  static GeoPoint ringCentroid(List<GeoPoint> ring) =>
      GeoMath.ringCentroid(ring);
}
