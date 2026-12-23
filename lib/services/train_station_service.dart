import 'dart:convert';

import 'package:http/http.dart' as http;

import 'api_cache.dart';

import '../geometry/map_geometry_engine.dart';
import '../models/geo_models.dart';
import '../models/station_models.dart';

/// Filters which API transit station types are kept when parsing Overpass data.
enum StationCategoryFilter {
  railOnly,
  subwayAndLightRailOnly,
  all,
}

/// Result returned when fetching train stations from OpenStreetMap Overpass API.
class StationFetchResult {
  const StationFetchResult.success(this.stations) : errorMessage = null;

  const StationFetchResult.failure(this.errorMessage)
      : stations = const [];

  final List<TrainStation> stations;
  final String? errorMessage;

  bool get isSuccess => errorMessage == null;
}

/// Fetches railway stations inside a geographic region using the OpenStreetMap Overpass API.
class TrainStationService {
  TrainStationService({http.Client? client})
      : _client = client ?? CachingHttpClient(http.Client());

  final http.Client _client;

  static final List<Uri> _overpassEndpoints = [
    Uri.parse('https://maps.vk.com/osm/tools/overpass/api/interpreter'),
    Uri.parse('https://overpass-api.de/api/interpreter'),
    Uri.parse('https://overpass.private.coffee/api/interpreter'),
  ];

  /// Fetches all train stations inside [gameAreaPoints].
  ///
  /// Queries the bounding box on Overpass and filters results strictly to points
  /// inside the [gameAreaPoints] polygon.
  Future<StationFetchResult> fetchStationsInRegion(
    List<GeoPoint> gameAreaPoints, {
    bool includeSubwayAndLightRail = false,
    StationCategoryFilter? filter,
  }) {
    return fetchStationsInRegions(
      gameAreaPoints.length >= 3 ? [gameAreaPoints] : const [],
      includeSubwayAndLightRail: includeSubwayAndLightRail,
      filter: filter,
    );
  }

  /// Fetches all train stations inside any of [regionPolygons].
  ///
  /// Builds per-region bounding boxes on Overpass and filters results strictly
  /// to points inside at least one polygon in [regionPolygons].
  Future<StationFetchResult> fetchStationsInRegions(
    List<List<GeoPoint>> regionPolygons, {
    bool includeSubwayAndLightRail = false,
    StationCategoryFilter? filter,
  }) async {
    final effectiveFilter = filter ??
        (includeSubwayAndLightRail
            ? StationCategoryFilter.all
            : StationCategoryFilter.railOnly);
    final validPolygons =
        regionPolygons.where((poly) => poly.length >= 3).toList();
    if (validPolygons.isEmpty) {
      return const StationFetchResult.failure(
        'Define a Game Area polygon (at least 3 points) before fetching stations.',
      );
    }

    final query = buildOverpassQueryForPolygons(
      validPolygons,
      includeSubwayAndLightRail: includeSubwayAndLightRail,
    );
    if (query == null) {
      return const StationFetchResult.failure('Game Area has no bounds.');
    }

    final errors = <String>[];
    for (final endpoint in _overpassEndpoints) {
      try {
        final requestUri = endpoint.replace(
          queryParameters: {'data': query},
        );
        final response = await _client
            .get(
              requestUri,
              headers: const {
                'Accept': 'application/json',
                'User-Agent': 'JetLagHideAndSeekTracker/1.0',
              },
            )
            .timeout(const Duration(seconds: 30));

        final contentType =
            (response.headers['content-type'] ?? '').toLowerCase();
        final bodyText = contentType.contains('iso-8859-1') ||
                contentType.contains('latin1')
            ? latin1.decode(response.bodyBytes)
            : utf8.decode(response.bodyBytes, allowMalformed: true);
        final trimmed = bodyText.trimLeft();

        if (response.statusCode != 200) {
          final detail = _extractXmlOrHtmlMessage(trimmed);
          errors.add(
            detail != null
                ? '${endpoint.host} (${response.statusCode}): $detail'
                : '${endpoint.host}: HTTP ${response.statusCode}',
          );
          continue;
        }

        if (trimmed.startsWith('<')) {
          // Some Overpass mirrors/errors return XML/XHTML even with HTTP 200.
          if (trimmed.contains('<osm') &&
              (trimmed.contains('<node') ||
                  trimmed.contains('<way') ||
                  trimmed.contains('<relation'))) {
            final parsedXml = parseOverpassXmlResponse(
              bodyText,
              gameAreaPoints: validPolygons.first,
              regionPolygons: validPolygons,
              includeSubwayAndLightRail:
                  effectiveFilter != StationCategoryFilter.railOnly,
              filter: effectiveFilter,
            );
            return StationFetchResult.success(parsedXml);
          }
          final detail = _extractXmlOrHtmlMessage(trimmed);
          errors.add(
            detail != null
                ? '${endpoint.host}: $detail'
                : '${endpoint.host}: Unexpected XML/HTML response',
          );
          continue;
        }

        final decoded = jsonDecode(bodyText);
        if (decoded is! Map<String, dynamic>) {
          errors.add('${endpoint.host}: Unexpected response format');
          continue;
        }

        final apiError =
            (decoded['error'] as String?) ?? (decoded['remark'] as String?);
        final elements = decoded['elements'] as List<dynamic>? ?? const [];
        if (apiError != null && apiError.isNotEmpty && elements.isEmpty) {
          errors.add('${endpoint.host}: $apiError');
          continue;
        }

        final parsed = parseOverpassResponse(
          decoded,
          gameAreaPoints: validPolygons.first,
          regionPolygons: validPolygons,
          includeSubwayAndLightRail:
              effectiveFilter != StationCategoryFilter.railOnly,
          filter: effectiveFilter,
        );
        return StationFetchResult.success(parsed);
      } catch (e) {
        errors.add('${endpoint.host}: $e');
      }
    }

    return StationFetchResult.failure(
      errors.isEmpty
          ? 'Unable to reach OpenStreetMap Overpass API.'
          : 'Failed to fetch stations (${errors.join(' | ')})',
    );
  }

  /// Builds a fast indexed Overpass QL query for railway station & halt nodes inside a bounding box.
  static String buildOverpassQuery({
    required double minLat,
    required double minLng,
    required double maxLat,
    required double maxLng,
    bool includeSubwayAndLightRail = false,
  }) {
    final box =
        '${minLat.toStringAsFixed(6)},${minLng.toStringAsFixed(6)},${maxLat.toStringAsFixed(6)},${maxLng.toStringAsFixed(6)}';

    return '[out:json][timeout:25];('
        'node["railway"="station"]($box);'
        'node["railway"="halt"]($box);'
        ');out body;';
  }

  /// Builds a fast indexed Overpass QL query covering all bounding boxes in [polygons].
  ///
  /// Merges overlapping or nearby bounding boxes (within ~0.05°) so multi-city
  /// metro selections execute as a minimal set of fast Overpass clauses instead
  /// of timing out with duplicate scans.
  static String? buildOverpassQueryForPolygons(
    List<List<GeoPoint>> polygons, {
    bool includeSubwayAndLightRail = false,
  }) {
    final rawBoxes =
        <({double minLat, double minLng, double maxLat, double maxLng})>[];
    for (final poly in polygons) {
      final bbox = MapGeometryEngine.boundingBox(poly);
      if (bbox != null) rawBoxes.add(bbox);
    }
    if (rawBoxes.isEmpty) return null;

    final mergedBoxes = _mergeNearbyBoxes(rawBoxes, maxGapDegrees: 0.05);
    final clauses = <String>[];
    for (final bbox in mergedBoxes) {
      final box =
          '${bbox.minLat.toStringAsFixed(6)},${bbox.minLng.toStringAsFixed(6)},${bbox.maxLat.toStringAsFixed(6)},${bbox.maxLng.toStringAsFixed(6)}';
      clauses.add('node["railway"="station"]($box);');
      clauses.add('node["railway"="halt"]($box);');
    }
    return '[out:json][timeout:30];(${clauses.join()});out body;';
  }

  static List<({double minLat, double minLng, double maxLat, double maxLng})>
      _mergeNearbyBoxes(
    List<({double minLat, double minLng, double maxLat, double maxLng})> boxes, {
    required double maxGapDegrees,
  }) {
    final result = List.of(boxes);
    var changed = true;
    while (changed) {
      changed = false;
      for (var i = 0; i < result.length; i++) {
        for (var j = i + 1; j < result.length; j++) {
          final a = result[i];
          final b = result[j];
          final latNear = a.minLat - maxGapDegrees <= b.maxLat &&
              b.minLat - maxGapDegrees <= a.maxLat;
          final lngNear = a.minLng - maxGapDegrees <= b.maxLng &&
              b.minLng - maxGapDegrees <= a.maxLng;
          if (latNear && lngNear) {
            result[i] = (
              minLat: a.minLat < b.minLat ? a.minLat : b.minLat,
              minLng: a.minLng < b.minLng ? a.minLng : b.minLng,
              maxLat: a.maxLat > b.maxLat ? a.maxLat : b.maxLat,
              maxLng: a.maxLng > b.maxLng ? a.maxLng : b.maxLng,
            );
            result.removeAt(j);
            changed = true;
            break;
          }
        }
        if (changed) break;
      }
    }
    return result;
  }

  /// Parses an Overpass JSON response, filters to [regionPolygons] (or [gameAreaPoints]),
  /// deduplicates co-located station entries with the same name, and sorts alphabetically.
  static List<TrainStation> parseOverpassResponse(
    Map<String, dynamic> json, {
    required List<GeoPoint> gameAreaPoints,
    List<List<GeoPoint>> regionPolygons = const [],
    bool includeSubwayAndLightRail = false,
    StationCategoryFilter? filter,
  }) {
    final effectiveFilter = filter ??
        (includeSubwayAndLightRail
            ? StationCategoryFilter.all
            : StationCategoryFilter.railOnly);
    final filterPolygons = regionPolygons.isNotEmpty
        ? regionPolygons
        : (gameAreaPoints.length >= 3 ? [gameAreaPoints] : const <List<GeoPoint>>[]);
    final elements = json['elements'] as List<dynamic>? ?? const [];
    final candidates = <_ParsedCandidate>[];

    for (final raw in elements) {
      if (raw is! Map<String, dynamic>) continue;
      final tags = raw['tags'] as Map<String, dynamic>? ?? const {};
      final osmType = raw['type'] as String? ?? 'node';
      final osmId = raw['id'];
      if (osmId == null) continue;

      double? lat;
      double? lng;
      if (osmType == 'node') {
        lat = (raw['lat'] as num?)?.toDouble();
        lng = (raw['lon'] as num?)?.toDouble();
      } else {
        final center = raw['center'] as Map<String, dynamic>?;
        lat = (center?['lat'] as num?)?.toDouble();
        lng = (center?['lon'] as num?)?.toDouble();
      }

      if (lat == null || lng == null) continue;
      final candidate = _buildCandidate(
        osmType: osmType,
        osmId: osmId.toString(),
        lat: lat,
        lng: lng,
        tags: tags.map((k, v) => MapEntry(k, v.toString())),
        regionPolygons: filterPolygons,
        includeSubwayAndLightRail:
            effectiveFilter != StationCategoryFilter.railOnly,
        filter: effectiveFilter,
      );
      if (candidate != null) {
        candidates.add(candidate);
      }
    }

    return _dedupeAndSort(candidates);
  }

  /// Fallback parser for OSM XML responses (`<osm><node .../>...</osm>`).
  static List<TrainStation> parseOverpassXmlResponse(
    String xml, {
    required List<GeoPoint> gameAreaPoints,
    List<List<GeoPoint>> regionPolygons = const [],
    bool includeSubwayAndLightRail = false,
    StationCategoryFilter? filter,
  }) {
    final effectiveFilter = filter ??
        (includeSubwayAndLightRail
            ? StationCategoryFilter.all
            : StationCategoryFilter.railOnly);
    final filterPolygons = regionPolygons.isNotEmpty
        ? regionPolygons
        : (gameAreaPoints.length >= 3 ? [gameAreaPoints] : const <List<GeoPoint>>[]);
    final candidates = <_ParsedCandidate>[];
    final elementPattern = RegExp(
      r'<(node|way|relation)\b([^>]*?)(?:/>|>([\s\S]*?)</\1>)',
      multiLine: true,
    );
    final tagPattern = RegExp(r'<tag\b([^>]*?)/?>');
    final centerPattern = RegExp(r'<center\b([^>]*?)/?>');

    for (final match in elementPattern.allMatches(xml)) {
      final osmType = match.group(1) ?? 'node';
      final attrs = _parseXmlAttributes(match.group(2) ?? '');
      final body = match.group(3) ?? '';
      final osmId = attrs['id'];
      if (osmId == null) continue;

      double? lat = double.tryParse(attrs['lat'] ?? '');
      double? lng = double.tryParse(attrs['lon'] ?? '');
      if ((lat == null || lng == null) && body.isNotEmpty) {
        final centerMatch = centerPattern.firstMatch(body);
        if (centerMatch != null) {
          final centerAttrs = _parseXmlAttributes(centerMatch.group(1) ?? '');
          lat = double.tryParse(centerAttrs['lat'] ?? '');
          lng = double.tryParse(centerAttrs['lon'] ?? '');
        }
      }
      if (lat == null || lng == null) continue;

      final tags = <String, String>{};
      for (final tagMatch in tagPattern.allMatches(body)) {
        final tagAttrs = _parseXmlAttributes(tagMatch.group(1) ?? '');
        final k = tagAttrs['k'];
        final v = tagAttrs['v'];
        if (k != null && v != null) {
          tags[k] = _unescapeXml(v);
        }
      }

      final candidate = _buildCandidate(
        osmType: osmType,
        osmId: osmId,
        lat: lat,
        lng: lng,
        tags: tags,
        regionPolygons: filterPolygons,
        includeSubwayAndLightRail:
            effectiveFilter != StationCategoryFilter.railOnly,
        filter: effectiveFilter,
      );
      if (candidate != null) {
        candidates.add(candidate);
      }
    }

    return _dedupeAndSort(candidates);
  }

  static _ParsedCandidate? _buildCandidate({
    required String osmType,
    required String osmId,
    required double lat,
    required double lng,
    required Map<String, String> tags,
    required List<List<GeoPoint>> regionPolygons,
    required bool includeSubwayAndLightRail,
    StationCategoryFilter? filter,
  }) {
    final stationType = (tags['station'] ?? '').trim().toLowerCase();
    if (stationType == 'miniature') return null;
    // Skip heritage / tourist railways and out-of-service halts: they are not
    // public transit stations.
    bool isYes(String key) => (tags[key] ?? '').trim().toLowerCase() == 'yes';
    if ((tags['usage'] ?? '').trim().toLowerCase() == 'tourism' ||
        isYes('railway:preserved') ||
        isYes('disused') ||
        isYes('abandoned')) {
      return null;
    }
    final isSubwayOrLightRail = stationType == 'subway' ||
        stationType == 'light_rail' ||
        stationType == 'monorail' ||
        (tags['subway'] == 'yes' && tags['train'] != 'yes');
    final effectiveFilter = filter ??
        (includeSubwayAndLightRail
            ? StationCategoryFilter.all
            : StationCategoryFilter.railOnly);
    switch (effectiveFilter) {
      case StationCategoryFilter.railOnly:
        if (isSubwayOrLightRail) return null;
      case StationCategoryFilter.subwayAndLightRailOnly:
        if (!isSubwayOrLightRail) return null;
      case StationCategoryFilter.all:
        break;
    }

    final point = GeoPoint(lat, lng);
    if (regionPolygons.isNotEmpty &&
        !regionPolygons.any((poly) => MapGeometryEngine.isPointInRing(point, poly))) {
      return null;
    }

    final rawName = (tags['name'] ?? '').trim().isNotEmpty
        ? tags['name']!.trim()
        : (tags['name:en'] ?? '').trim();
    final displayName =
        rawName.isNotEmpty ? rawName : 'Unnamed Station ($osmType/$osmId)';
    final operatorName = (tags['operator'] ?? '').trim();
    final railwayTag = (tags['railway'] ?? 'station').trim();

    return _ParsedCandidate(
      station: TrainStation(
        id: 'osm_${osmType}_$osmId',
        name: displayName,
        location: point,
        source: StationSource.api,
        operatorName: operatorName.isNotEmpty ? operatorName : null,
        isSubwayOrLightRail: isSubwayOrLightRail,
      ),
      hasExplicitName: rawName.isNotEmpty,
      isPrimaryStation: railwayTag == 'station',
      isNode: osmType == 'node',
    );
  }

  static List<TrainStation> _dedupeAndSort(List<_ParsedCandidate> candidates) {
    // Deduplicate: OSM often maps both a station node and a building/area way/relation.
    final deduped = <_ParsedCandidate>[];
    for (final candidate in candidates) {
      final normName = candidate.station.name.toLowerCase().trim();
      final existingIdx = deduped.indexWhere((existing) {
        if (existing.station.id == candidate.station.id) return true;
        if (!candidate.hasExplicitName || !existing.hasExplicitName) {
          return false;
        }
        if (existing.station.name.toLowerCase().trim() != normName) {
          return false;
        }
        return GeoMath.haversineMeters(
              existing.station.location,
              candidate.station.location,
            ) <
            300.0;
      });

      if (existingIdx == -1) {
        deduped.add(candidate);
      } else if (_candidateScore(candidate) >
          _candidateScore(deduped[existingIdx])) {
        deduped[existingIdx] = candidate;
      }
    }

    final result = deduped.map((c) => c.station).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return result;
  }

  static Map<String, String> _parseXmlAttributes(String raw) {
    final result = <String, String>{};
    final attrPattern = RegExp(r'''(\w+)\s*=\s*(?:"([^"]*)"|'([^']*)')''');
    for (final m in attrPattern.allMatches(raw)) {
      final key = m.group(1);
      final val = m.group(2) ?? m.group(3);
      if (key != null && val != null) {
        result[key] = val;
      }
    }
    return result;
  }

  static String _unescapeXml(String input) => input
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'");

  static String? _extractXmlOrHtmlMessage(String body) {
    if (!body.startsWith('<')) return null;
    final remarkMatch =
        RegExp(r'<remark>([\s\S]*?)</remark>', caseSensitive: false)
            .firstMatch(body);
    if (remarkMatch != null) {
      return _stripTags(remarkMatch.group(1) ?? '');
    }
    final pMatches = RegExp(r'<p>([\s\S]*?)</p>', caseSensitive: false)
        .allMatches(body)
        .map((m) => _stripTags(m.group(1) ?? ''))
        .where((t) => t.isNotEmpty)
        .toList();
    if (pMatches.isNotEmpty) {
      return pMatches.join(' ');
    }
    return null;
  }

  static String _stripTags(String raw) =>
      _unescapeXml(raw.replaceAll(RegExp(r'<[^>]+>'), ' '))
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();

  static int _candidateScore(_ParsedCandidate c) {
    var score = 0;
    if (c.isPrimaryStation) score += 4;
    if (c.isNode) score += 2;
    if (c.station.operatorName != null) score += 1;
    return score;
  }
}

class _ParsedCandidate {
  const _ParsedCandidate({
    required this.station,
    required this.hasExplicitName,
    required this.isPrimaryStation,
    required this.isNode,
  });

  final TrainStation station;
  final bool hasExplicitName;
  final bool isPrimaryStation;
  final bool isNode;
}
