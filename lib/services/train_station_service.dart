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

/// Result returned when fetching public-transit rail tracks from Overpass API.
class RailTrackFetchResult {
  const RailTrackFetchResult.success(this.tracks) : errorMessage = null;

  const RailTrackFetchResult.failure(this.errorMessage) : tracks = const [];

  final List<RailTrack> tracks;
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

  static final RegExp _xmlAttrPattern =
      RegExp(r'''(\w+)\s*=\s*(?:"([^"]*)"|'([^']*)')''');
  static final RegExp _xmlRemarkPattern =
      RegExp(r'<remark>([\s\S]*?)</remark>', caseSensitive: false);
  static final RegExp _xmlParagraphPattern =
      RegExp(r'<p>([\s\S]*?)</p>', caseSensitive: false);
  static final RegExp _htmlTagPattern = RegExp(r'<[^>]+>');
  static final RegExp _whitespacePattern = RegExp(r'\s+');

  static List<TrainStation> _dedupeAndSort(List<_ParsedCandidate> candidates) {
    // Deduplicate: OSM often maps both a station node and a building/area way/relation.
    final deduped = <_ParsedCandidate>[];
    final byId = <String, int>{};
    final byNormName = <String, List<int>>{};

    for (final candidate in candidates) {
      var existingIdx = byId[candidate.station.id] ?? -1;
      final normName = candidate.hasExplicitName
          ? candidate.station.name.toLowerCase().trim()
          : '';
      if (existingIdx == -1 && candidate.hasExplicitName) {
        final sameNameIndices = byNormName[normName];
        if (sameNameIndices != null) {
          for (final idx in sameNameIndices) {
            final existing = deduped[idx];
            if (GeoMath.haversineMeters(
                  existing.station.location,
                  candidate.station.location,
                ) <
                300.0) {
              existingIdx = idx;
              break;
            }
          }
        }
      }

      if (existingIdx == -1) {
        final newIdx = deduped.length;
        deduped.add(candidate);
        byId[candidate.station.id] = newIdx;
        if (candidate.hasExplicitName) {
          byNormName.putIfAbsent(normName, () => <int>[]).add(newIdx);
        }
      } else if (_candidateScore(candidate) >
          _candidateScore(deduped[existingIdx])) {
        deduped[existingIdx] = candidate;
        byId[candidate.station.id] = existingIdx;
      }
    }

    final keyed = [
      for (final c in deduped)
        (station: c.station, sortKey: c.station.name.toLowerCase()),
    ]..sort((a, b) => a.sortKey.compareTo(b.sortKey));
    return [for (final k in keyed) k.station];
  }

  static Map<String, String> _parseXmlAttributes(String raw) {
    final result = <String, String>{};
    for (final m in _xmlAttrPattern.allMatches(raw)) {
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
    final remarkMatch = _xmlRemarkPattern.firstMatch(body);
    if (remarkMatch != null) {
      return _stripTags(remarkMatch.group(1) ?? '');
    }
    final pMatches = _xmlParagraphPattern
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
      _unescapeXml(raw.replaceAll(_htmlTagPattern, ' '))
          .replaceAll(_whitespacePattern, ' ')
          .trim();

  static int _candidateScore(_ParsedCandidate c) {
    var score = 0;
    if (c.isPrimaryStation) score += 4;
    if (c.isNode) score += 2;
    if (c.station.operatorName != null) score += 1;
    return score;
  }

  // ---------------------------------------------------------------------------
  // Public Transit Rail Tracks (Overpass `type=route` Passenger Railways)
  // ---------------------------------------------------------------------------

  static const String _railExclusionFilters =
      '["service"!~"^(yard|siding|spur|crossover)\$"]'
      '["usage"!~"^(freight|industrial|military|tourism)\$"]'
      '["passenger"!="no"]';

  static const Set<String> _excludedRailServices = {
    'yard',
    'siding',
    'spur',
    'crossover',
  };

  static const Set<String> _excludedRailUsages = {
    'freight',
    'industrial',
    'military',
    'tourism',
  };

  /// Fetches public-transit passenger rail tracks inside [regionPolygons].
  ///
  /// Uses OSM `type=route` passenger relations (`route=train` for heavy rail;
  /// `route=light_rail|subway|monorail|tram` for urban light rail & trams) so
  /// commercial freight lines, industrial spurs, and shunting yards are
  /// cleanly excluded. Trams and light-rail tracks are only queried when
  /// [filter] includes subway & light rail.
  Future<RailTrackFetchResult> fetchRailTracksInRegions(
    List<List<GeoPoint>> regionPolygons, {
    StationCategoryFilter filter = StationCategoryFilter.railOnly,
  }) async {
    final validPolygons =
        regionPolygons.where((poly) => poly.length >= 3).toList();
    if (validPolygons.isEmpty) {
      return const RailTrackFetchResult.failure(
        'Define a play region before loading rail lines.',
      );
    }

    final query = buildRailTracksOverpassQuery(validPolygons, filter: filter);
    if (query == null) {
      return const RailTrackFetchResult.failure('Play region has no bounds.');
    }

    final primary = await _executeRailOverpassQuery(
      query,
      regionPolygons: validPolygons,
      filter: filter,
    );
    if (!primary.isSuccess) return primary;

    // Fallback for sparsely-mapped regions outside Europe/Japan where passenger
    // rail lines lack `type=route` relations: only runs when heavy rail was
    // requested and the passenger-route query returned zero heavy-rail tracks.
    final needsHeavyFallback =
        filter != StationCategoryFilter.subwayAndLightRailOnly &&
            !primary.tracks
                .any((t) => t.category == RailTrackCategory.heavyRail);
    if (needsHeavyFallback) {
      final fallbackQuery = buildFallbackHeavyRailOverpassQuery(validPolygons);
      if (fallbackQuery != null) {
        final fallback = await _executeRailOverpassQuery(
          fallbackQuery,
          regionPolygons: validPolygons,
          filter: StationCategoryFilter.railOnly,
        );
        if (fallback.isSuccess && fallback.tracks.isNotEmpty) {
          return RailTrackFetchResult.success([
            ...primary.tracks,
            ...fallback.tracks,
          ]);
        }
      }
    }

    return primary;
  }

  Future<RailTrackFetchResult> _executeRailOverpassQuery(
    String query, {
    required List<List<GeoPoint>> regionPolygons,
    required StationCategoryFilter filter,
  }) async {
    final endpoints = <Uri>[
      Uri.parse('https://overpass-api.de/api/interpreter'),
      ..._overpassEndpoints.where((u) => u.host != 'overpass-api.de'),
    ];
    final errors = <String>[];

    for (final endpoint in endpoints) {
      try {
        final response = await _client
            .post(
              endpoint,
              headers: const {
                'Content-Type': 'application/x-www-form-urlencoded',
                'Accept': 'application/json',
                'User-Agent': 'JetLagHideAndSeekTracker/1.0',
              },
              body: 'data=${Uri.encodeQueryComponent(query)}',
            )
            .timeout(const Duration(seconds: 30));

        final bodyText = utf8.decode(response.bodyBytes, allowMalformed: true);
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

        final tracks = parseOverpassRailResponse(
          decoded,
          regionPolygons: regionPolygons,
          filter: filter,
        );
        return RailTrackFetchResult.success(tracks);
      } catch (e) {
        errors.add('${endpoint.host}: $e');
      }
    }

    return RailTrackFetchResult.failure(
      errors.isEmpty
          ? 'Unable to reach OpenStreetMap Overpass API.'
          : 'Failed to load rail lines (${errors.join(' | ')})',
    );
  }

  /// Builds an Overpass QL query for passenger rail ways inside [polygons].
  static String? buildRailTracksOverpassQuery(
    List<List<GeoPoint>> polygons, {
    StationCategoryFilter filter = StationCategoryFilter.railOnly,
  }) {
    final boxes = _mergedBoxStrings(polygons);
    if (boxes.isEmpty) return null;

    final includeHeavy = filter != StationCategoryFilter.subwayAndLightRailOnly;
    final includeLight = filter != StationCategoryFilter.railOnly;
    final buf = StringBuffer('[out:json][timeout:30];\n');

    if (includeHeavy) {
      buf.writeln('(');
      for (final b in boxes) {
        buf.writeln('  rel["type"="route"]["route"="train"]($b);');
      }
      buf.writeln(')->.train_rels;');
      buf.writeln('(');
      for (final b in boxes) {
        buf.writeln(
          '  way(r.train_rels)($b)["railway"="rail"]$_railExclusionFilters;',
        );
      }
      buf.writeln(includeLight ? ')->.train_ways;' : ');');
    }

    if (includeLight) {
      buf.writeln('(');
      for (final b in boxes) {
        buf.writeln(
          '  rel["type"="route"]["route"~"^(light_rail|subway|monorail|tram)\$"]($b);',
        );
      }
      buf.writeln(')->.lr_rels;');
      buf.writeln('(');
      for (final b in boxes) {
        buf.writeln(
          '  way(r.lr_rels)($b)["railway"~"^(light_rail|subway|monorail|tram)\$"]$_railExclusionFilters;',
        );
      }
      buf.writeln(includeHeavy ? ')->.lr_ways;' : ');');
    }

    if (includeHeavy && includeLight) {
      buf.writeln('(.train_ways;.lr_ways;);');
    }
    buf.writeln('out geom;');
    return buf.toString();
  }

  /// Fallback heavy-rail query for regions lacking passenger `type=route`
  /// relations (strictly excludes freight/industrial/service tracks).
  static String? buildFallbackHeavyRailOverpassQuery(
    List<List<GeoPoint>> polygons,
  ) {
    final boxes = _mergedBoxStrings(polygons);
    if (boxes.isEmpty) return null;
    final buf = StringBuffer('[out:json][timeout:30];\n(\n');
    for (final b in boxes) {
      buf.writeln(
        '  way["railway"="rail"]["usage"~"^(main|branch)\$"]["service"!~"."]["passenger"!="no"]($b);',
      );
    }
    buf.writeln(');\nout geom;');
    return buf.toString();
  }

  static List<String> _mergedBoxStrings(List<List<GeoPoint>> polygons) {
    final rawBoxes =
        <({double minLat, double minLng, double maxLat, double maxLng})>[];
    for (final poly in polygons) {
      final bbox = MapGeometryEngine.boundingBox(poly);
      if (bbox != null) rawBoxes.add(bbox);
    }
    if (rawBoxes.isEmpty) return const [];
    final merged = _mergeNearbyBoxes(rawBoxes, maxGapDegrees: 0.05);
    return [
      for (final b in merged)
        '${b.minLat.toStringAsFixed(5)},${b.minLng.toStringAsFixed(5)},${b.maxLat.toStringAsFixed(5)},${b.maxLng.toStringAsFixed(5)}',
    ];
  }

  /// Parses an Overpass `out geom;` JSON response into clipped, stitched, and
  /// simplified public-transit [RailTrack] polylines.
  static List<RailTrack> parseOverpassRailResponse(
    Map<String, dynamic> decoded, {
    List<List<GeoPoint>> regionPolygons = const [],
    StationCategoryFilter filter = StationCategoryFilter.all,
  }) {
    final elements = decoded['elements'];
    if (elements is! List<dynamic>) return const [];

    final validPolygons =
        regionPolygons.where((poly) => poly.length >= 3).toList();
    final heavySegments = <List<GeoPoint>>[];
    final lightSegments = <List<GeoPoint>>[];
    final seenWayIds = <int>{};

    for (final raw in elements) {
      if (raw is! Map<String, dynamic>) continue;
      if (raw['type'] != 'way') continue;
      final wayId = raw['id'];
      if (wayId is int && !seenWayIds.add(wayId)) continue;

      final rawTags = raw['tags'] as Map<String, dynamic>? ?? const {};
      final railway = (rawTags['railway'] ?? '').toString().trim().toLowerCase();
      final service = (rawTags['service'] ?? '').toString().trim().toLowerCase();
      final usage = (rawTags['usage'] ?? '').toString().trim().toLowerCase();
      final passenger =
          (rawTags['passenger'] ?? '').toString().trim().toLowerCase();
      final preserved =
          (rawTags['railway:preserved'] ?? '').toString().trim().toLowerCase();
      final disused = (rawTags['disused'] ?? '').toString().trim().toLowerCase();
      final abandoned =
          (rawTags['abandoned'] ?? '').toString().trim().toLowerCase();

      if (_excludedRailServices.contains(service) ||
          _excludedRailUsages.contains(usage) ||
          passenger == 'no' ||
          preserved == 'yes' ||
          disused == 'yes' ||
          abandoned == 'yes') {
        continue;
      }

      final RailTrackCategory? category;
      if (railway == 'rail') {
        category = RailTrackCategory.heavyRail;
      } else if (railway == 'light_rail' ||
          railway == 'subway' ||
          railway == 'monorail' ||
          railway == 'tram') {
        category = RailTrackCategory.lightRail;
      } else {
        category = null;
      }
      if (category == null) continue;

      if (filter == StationCategoryFilter.railOnly &&
          category != RailTrackCategory.heavyRail) {
        continue;
      }
      if (filter == StationCategoryFilter.subwayAndLightRailOnly &&
          category != RailTrackCategory.lightRail) {
        continue;
      }

      final geom = raw['geometry'];
      if (geom is! List<dynamic> || geom.length < 2) continue;
      final pts = <GeoPoint>[];
      for (final node in geom) {
        if (node is! Map<String, dynamic>) continue;
        final lat = (node['lat'] as num?)?.toDouble();
        final lon = (node['lon'] as num?)?.toDouble();
        if (lat != null && lon != null) {
          pts.add(GeoPoint(lat, lon));
        }
      }
      if (pts.length < 2) continue;

      final clipped = validPolygons.isEmpty
          ? <List<GeoPoint>>[pts]
          : _clipPolylineToPolygons(pts, validPolygons);
      for (final seg in clipped) {
        if (seg.length < 2) continue;
        if (category == RailTrackCategory.heavyRail) {
          heavySegments.add(seg);
        } else {
          lightSegments.add(seg);
        }
      }
    }

    final result = <RailTrack>[];
    for (final chain in _stitchPolylines(heavySegments)) {
      final simplified = GeoMath.simplifyPolyline(
        chain,
        toleranceMeters: 15.0,
        maxPoints: 120,
      );
      if (simplified.length >= 2) {
        result.add(
          RailTrack(
            category: RailTrackCategory.heavyRail,
            points: simplified,
          ),
        );
      }
    }
    for (final chain in _stitchPolylines(lightSegments)) {
      final simplified = GeoMath.simplifyPolyline(
        chain,
        toleranceMeters: 15.0,
        maxPoints: 120,
      );
      if (simplified.length >= 2) {
        result.add(
          RailTrack(
            category: RailTrackCategory.lightRail,
            points: simplified,
          ),
        );
      }
    }
    return result;
  }

  /// Keeps contiguous sub-polylines of [points] whose edges touch or cross
  /// any polygon in [polygons].
  static List<List<GeoPoint>> _clipPolylineToPolygons(
    List<GeoPoint> points,
    List<List<GeoPoint>> polygons,
  ) {
    final bboxes = [for (final poly in polygons) GeoMath.ringBBox(poly)];
    bool isInside(GeoPoint pt) {
      final lat = pt.latitude;
      final lng = pt.longitude;
      for (var i = 0; i < polygons.length; i++) {
        final bb = bboxes[i];
        if (bb != null &&
            (lat < bb.minLat ||
                lat > bb.maxLat ||
                lng < bb.minLng ||
                lng > bb.maxLng)) {
          continue;
        }
        if (GeoMath.isPointInRing(pt, polygons[i])) return true;
      }
      return false;
    }

    final insideFlags = [for (final p in points) isInside(p)];
    final result = <List<GeoPoint>>[];
    List<GeoPoint>? current;

    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1];
      final b = points[i];
      var edgeIncluded = insideFlags[i - 1] || insideFlags[i];
      if (!edgeIncluded) {
        final mid = GeoPoint(
          (a.latitude + b.latitude) * 0.5,
          (a.longitude + b.longitude) * 0.5,
        );
        edgeIncluded = isInside(mid);
      }
      if (edgeIncluded) {
        if (current == null) {
          current = [a, b];
        } else {
          current.add(b);
        }
      } else if (current != null) {
        if (current.length >= 2) result.add(current);
        current = null;
      }
    }
    if (current != null && current.length >= 2) {
      result.add(current);
    }
    return result;
  }

  /// Greedily stitches OSM way segments that share quantized endpoints
  /// (~1 m precision) into longer continuous polylines before simplification.
  static List<List<GeoPoint>> _stitchPolylines(List<List<GeoPoint>> segments) {
    if (segments.length <= 1) return segments;

    String ptKey(GeoPoint p) =>
        '${(p.latitude * 100000).round()}_${(p.longitude * 100000).round()}';

    final endpointMap = <String, List<int>>{};
    for (var i = 0; i < segments.length; i++) {
      final seg = segments[i];
      if (seg.length < 2) continue;
      final kStart = ptKey(seg.first);
      final kEnd = ptKey(seg.last);
      endpointMap.putIfAbsent(kStart, () => <int>[]).add(i);
      if (kEnd != kStart) {
        endpointMap.putIfAbsent(kEnd, () => <int>[]).add(i);
      }
    }

    final used = List<bool>.filled(segments.length, false);
    final stitched = <List<GeoPoint>>[];

    for (var i = 0; i < segments.length; i++) {
      if (used[i] || segments[i].length < 2) continue;
      used[i] = true;
      final chain = List<GeoPoint>.from(segments[i]);

      // Extend forward from chain.last
      while (true) {
        final tailKey = ptKey(chain.last);
        final candidates = endpointMap[tailKey];
        if (candidates == null) break;
        int? nextIdx;
        var reverse = false;
        for (final idx in candidates) {
          if (used[idx]) continue;
          final cand = segments[idx];
          if (ptKey(cand.first) == tailKey) {
            nextIdx = idx;
            reverse = false;
            break;
          }
          if (ptKey(cand.last) == tailKey) {
            nextIdx = idx;
            reverse = true;
            break;
          }
        }
        if (nextIdx == null) break;
        used[nextIdx] = true;
        final seg = segments[nextIdx];
        if (reverse) {
          for (var j = seg.length - 2; j >= 0; j--) {
            chain.add(seg[j]);
          }
        } else {
          for (var j = 1; j < seg.length; j++) {
            chain.add(seg[j]);
          }
        }
      }

      // Extend backward from chain.first
      final prefix = <GeoPoint>[];
      while (true) {
        final headPt = prefix.isEmpty ? chain.first : prefix.last;
        final headKey = ptKey(headPt);
        final candidates = endpointMap[headKey];
        if (candidates == null) break;
        int? prevIdx;
        var reverse = false;
        for (final idx in candidates) {
          if (used[idx]) continue;
          final cand = segments[idx];
          if (ptKey(cand.last) == headKey) {
            prevIdx = idx;
            reverse = false;
            break;
          }
          if (ptKey(cand.first) == headKey) {
            prevIdx = idx;
            reverse = true;
            break;
          }
        }
        if (prevIdx == null) break;
        used[prevIdx] = true;
        final seg = segments[prevIdx];
        if (reverse) {
          for (var j = 1; j < seg.length; j++) {
            prefix.add(seg[j]);
          }
        } else {
          for (var j = seg.length - 2; j >= 0; j--) {
            prefix.add(seg[j]);
          }
        }
      }

      if (prefix.isNotEmpty) {
        stitched.add([...prefix.reversed, ...chain]);
      } else {
        stitched.add(chain);
      }
    }

    return stitched;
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
