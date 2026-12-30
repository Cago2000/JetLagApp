import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import 'api_cache.dart';

import '../geometry/map_geometry_engine.dart';
import '../models/geo_models.dart';
import '../models/question_models.dart';
import 'train_station_service.dart';

export '../models/geo_models.dart' show LandmarkPin;

/// Result returned when fetching landmarks for a Measuring category.
class LandmarkFetchResult {
  const LandmarkFetchResult.success(
    this.landmarks, {
    this.fromCache = false,
  }) : errorMessage = null;

  const LandmarkFetchResult.failure(this.errorMessage)
      : landmarks = const [],
        fromCache = false;

  final List<LandmarkPin> landmarks;
  final String? errorMessage;
  final bool fromCache;

  bool get isSuccess => errorMessage == null;
}

/// Result returned when fetching coastlines, lakes, and major rivers via Overpass.
class WaterFetchResult {
  const WaterFetchResult.success(
    this.features, {
    this.fromCache = false,
  }) : errorMessage = null;

  const WaterFetchResult.failure(this.errorMessage)
      : features = const [],
        fromCache = false;

  final List<WaterFeature> features;
  final String? errorMessage;
  final bool fromCache;

  bool get isSuccess => errorMessage == null;
}

/// Fetches Measuring question landmarks (hospitals, museums, libraries, airports,
/// peaks, parks, stations, custom queries) from OpenStreetMap APIs, strictly
/// filtered to the selected game region when a region is defined.
class LandmarkSearchService {
  LandmarkSearchService({
    http.Client? client,
    TrainStationService? stationService,
    ApiCache? emptyResultCache,
  })  : _client = client ?? CachingHttpClient(http.Client()),
        _stationService = stationService ?? TrainStationService(client: client),
        _emptyResultCache = emptyResultCache ??
            (client == null ? ApiCache.shared : null);

  final http.Client _client;
  final TrainStationService _stationService;
  final ApiCache? _emptyResultCache;
  bool _lastNominatimFromCache = false;

  static final Uri _nominatimUri =
      Uri.parse('https://nominatim.openstreetmap.org/search');
  static final List<Uri> _overpassEndpoints = [
    Uri.parse('https://maps.vk.com/osm/tools/overpass/api/interpreter'),
    Uri.parse('https://overpass-api.de/api/interpreter'),
    Uri.parse('https://overpass.private.coffee/api/interpreter'),
  ];

  /// Categories that can be preloaded in bulk during Game Setup.
  static const List<MeasuringCategory> preloadableCategories = [
    MeasuringCategory.hospital,
    MeasuringCategory.museum,
    MeasuringCategory.library,
    MeasuringCategory.movieTheater,
    MeasuringCategory.park,
    MeasuringCategory.mountainOrPeak,
    MeasuringCategory.zoo,
    MeasuringCategory.aquarium,
    MeasuringCategory.amusementPark,
    MeasuringCategory.commercialAirport,
    MeasuringCategory.coastlineOrWater,
    MeasuringCategory.seaLevel,
  ];

  /// Whether [category] can be loaded via OpenStreetMap APIs.
  static bool supportsApiLookup(MeasuringCategory category) =>
      switch (category) {
        MeasuringCategory.commercialAirport ||
        MeasuringCategory.railStation ||
        MeasuringCategory.coastlineOrWater ||
        MeasuringCategory.seaLevel ||
        MeasuringCategory.mountainOrPeak ||
        MeasuringCategory.park ||
        MeasuringCategory.hospital ||
        MeasuringCategory.museum ||
        MeasuringCategory.library ||
        MeasuringCategory.movieTheater ||
        MeasuringCategory.zoo ||
        MeasuringCategory.aquarium ||
        MeasuringCategory.amusementPark ||
        MeasuringCategory.custom =>
          true,
        MeasuringCategory.highSpeedTrainLine ||
        MeasuringCategory.border =>
          false,
      };

  /// Default search radius around the seeker when no game region polygon is set.
  static double defaultSearchRadiusMeters(MeasuringCategory category) =>
      switch (category) {
        MeasuringCategory.commercialAirport => 60000,
        MeasuringCategory.zoo ||
        MeasuringCategory.aquarium ||
        MeasuringCategory.amusementPark =>
          35000,
        MeasuringCategory.mountainOrPeak => 25000,
        _ => 18000,
      };

  /// Fetches landmarks for [category].
  ///
  /// When [regionPolygons] is non-empty, searches strictly within the selected
  /// region bounding boxes and discards any landmark outside [regionPolygons].
  /// Otherwise falls back to a search box around [seekerPosition].
  Future<LandmarkFetchResult> fetchLandmarks({
    required MeasuringCategory category,
    GeoPoint? seekerPosition,
    List<List<GeoPoint>> regionPolygons = const [],
    String customQuery = '',
    double? searchRadiusMeters,
  }) async {
    if (!supportsApiLookup(category)) {
      return LandmarkFetchResult.failure(
        '${category.label} is a continuous line/border — mark nearest points on the map.',
      );
    }

    if (category == MeasuringCategory.custom && customQuery.trim().isEmpty) {
      return const LandmarkFetchResult.failure(
        'Enter a custom landmark name to search via API.',
      );
    }

    final validPolygons =
        regionPolygons.where((poly) => poly.length >= 3).toList();

    if (validPolygons.isEmpty && seekerPosition == null) {
      return const LandmarkFetchResult.failure(
        'Select a play region or set Seeker Position before loading landmarks.',
      );
    }

    final sortOrigin = seekerPosition ?? _centroidOfPolygons(validPolygons);

    if (category == MeasuringCategory.railStation) {
      final stationRes = validPolygons.isNotEmpty
          ? await _stationService.fetchStationsInRegions(validPolygons)
          : await _stationService.fetchStationsInRegions([
              _boxToPolygon(
                _radiusBox(
                  seekerPosition!,
                  searchRadiusMeters ?? defaultSearchRadiusMeters(category),
                ),
              ),
            ]);
      if (stationRes.isSuccess && stationRes.stations.isNotEmpty) {
        final pins = stationRes.stations
            .map((s) => LandmarkPin(name: s.name, location: s.location))
            .toList();
        return LandmarkFetchResult.success(
          _dedupeFilterAndSort(
            pins,
            validPolygons: validPolygons,
            sortOrigin: sortOrigin,
          ),
        );
      }
    }

    final boxes = validPolygons.isNotEmpty
        ? _boxesForPolygons(validPolygons)
        : [
            _radiusBox(
              seekerPosition!,
              searchRadiusMeters ?? defaultSearchRadiusMeters(category),
            ),
          ];

    final queries = _nominatimQueriesFor(category, customQuery);
    final collected = <LandmarkPin>[];
    String? lastError;
    var anyNominatimSuccess = false;
    var allNominatimSucceeded = queries.isNotEmpty && boxes.isNotEmpty;
    var allNominatimFromCache = queries.isNotEmpty && boxes.isNotEmpty;

    var requestCount = 0;
    for (final box in boxes) {
      for (final q in queries) {
        // Nominatim's 1 req/s policy only matters for real network calls.
        if (requestCount > 0 && !_lastNominatimFromCache) {
          await Future<void>.delayed(const Duration(milliseconds: 1050));
        }
        requestCount++;
        final res = await _queryNominatimBox(
          query: q,
          box: box,
          fallbackLabel: category.label,
        );
        if (!_lastNominatimFromCache) {
          allNominatimFromCache = false;
        }
        if (res.isSuccess) {
          anyNominatimSuccess = true;
          collected.addAll(res.landmarks);
        } else {
          allNominatimSucceeded = false;
          lastError = res.errorMessage;
        }
      }
    }

    final filteredNominatim = _dedupeFilterAndSort(
      collected,
      validPolygons: validPolygons,
      sortOrigin: sortOrigin,
    );
    if (filteredNominatim.isNotEmpty) {
      return LandmarkFetchResult.success(
        filteredNominatim,
        fromCache: allNominatimFromCache,
      );
    }

    final emptyKey = _emptyLookupKey(category, boxes, customQuery);
    if (allNominatimSucceeded &&
        allNominatimFromCache &&
        _emptyResultCache != null &&
        await _emptyResultCache.get(emptyKey) != null) {
      return const LandmarkFetchResult.success([], fromCache: true);
    }

    // Overpass node fallback if Nominatim failed or returned empty
    final clauses = boxes
        .map((box) => _overpassNodeClausesFor(category, box))
        .whereType<String>()
        .join();
    if (clauses.isNotEmpty) {
      final ovRes = await _queryOverpassNodes(
        clauses,
        fallbackLabel: category.label,
      );
      if (ovRes.isSuccess) {
        final filteredOv = _dedupeFilterAndSort(
          ovRes.landmarks,
          validPolygons: validPolygons,
          sortOrigin: sortOrigin,
        );
        if (filteredOv.isNotEmpty) {
          return LandmarkFetchResult.success(
            filteredOv,
            fromCache: allNominatimFromCache && ovRes.fromCache,
          );
        }
        if (allNominatimSucceeded && _emptyResultCache != null) {
          await _emptyResultCache.put(emptyKey, utf8.encode('empty'));
        }
        return LandmarkFetchResult.success(
          const [],
          fromCache: allNominatimFromCache && ovRes.fromCache,
        );
      } else {
        lastError ??= ovRes.errorMessage;
      }
    }

    // Only treat an Overpass outage as an empty success (and cache empty) when
    // EVERY Nominatim query succeeded cleanly; partial Nominatim failures
    // (e.g. HTTP 429 on 1 of 2 boxes) must surface an error instead of
    // poisoning the 30-day cache.
    if (allNominatimSucceeded && anyNominatimSuccess) {
      if (_emptyResultCache != null) {
        await _emptyResultCache.put(emptyKey, utf8.encode('empty'));
      }
      return LandmarkFetchResult.success(
        const [],
        fromCache: allNominatimFromCache,
      );
    }

    if (collected.isNotEmpty || lastError == null) {
      return const LandmarkFetchResult.success([]);
    }
    return LandmarkFetchResult.failure(lastError);
  }

  static String _emptyLookupKey(
    MeasuringCategory category,
    List<({double minLat, double minLng, double maxLat, double maxLng})> boxes,
    String customQuery,
  ) {
    final coords = boxes
        .map(
          (b) =>
              '${b.minLat.toStringAsFixed(4)},${b.minLng.toStringAsFixed(4)},${b.maxLat.toStringAsFixed(4)},${b.maxLng.toStringAsFixed(4)}',
        )
        .join(';');
    final suffix = category == MeasuringCategory.custom
        ? ':${customQuery.trim().toLowerCase()}'
        : '';
    return 'empty_landmark:${category.name}$suffix:$coords';
  }

  Future<LandmarkFetchResult> _queryNominatimBox({
    required String query,
    required ({double minLat, double minLng, double maxLat, double maxLng}) box,
    required String fallbackLabel,
  }) async {
    _lastNominatimFromCache = false;
    try {
      final viewbox =
          '${box.minLng.toStringAsFixed(6)},${box.maxLat.toStringAsFixed(6)},${box.maxLng.toStringAsFixed(6)},${box.minLat.toStringAsFixed(6)}';
      final uri = _nominatimUri.replace(
        queryParameters: {
          'q': query,
          'format': 'jsonv2',
          'viewbox': viewbox,
          'bounded': '1',
          'limit': '50',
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
      _lastNominatimFromCache = response.headers['x-api-cache'] == 'hit';

      if (response.statusCode != 200) {
        return LandmarkFetchResult.failure(
          'Landmark API returned HTTP ${response.statusCode}.',
        );
      }

      final bodyText = utf8.decode(response.bodyBytes, allowMalformed: true);
      final decoded = jsonDecode(bodyText);
      if (decoded is! List<dynamic>) {
        return const LandmarkFetchResult.failure(
          'Unexpected response from Landmark API.',
        );
      }

      final pins = <LandmarkPin>[];
      var unnamedIdx = 1;
      for (final raw in decoded) {
        if (raw is! Map<String, dynamic>) continue;
        final lat = double.tryParse(raw['lat']?.toString() ?? '');
        final lon = double.tryParse(raw['lon']?.toString() ?? '');
        if (lat == null || lon == null) continue;
        final rawName = (raw['name'] as String?)?.trim() ?? '';
        final display = (raw['display_name'] as String?)?.trim() ?? '';
        final name = rawName.isNotEmpty
            ? rawName
            : (display.split(',').firstOrNull?.trim().isNotEmpty == true
                ? display.split(',').first.trim()
                : '$fallbackLabel #${unnamedIdx++}');
        pins.add(LandmarkPin(name: name, location: GeoPoint(lat, lon)));
      }
      return LandmarkFetchResult.success(pins);
    } catch (e) {
      return LandmarkFetchResult.failure('Failed to load landmarks: $e');
    }
  }

  Future<LandmarkFetchResult> _queryOverpassNodes(
    String clauses, {
    required String fallbackLabel,
  }) async {
    final query = '[out:json][timeout:15];($clauses);out body;';
    String? lastError;

    for (final endpoint in _overpassEndpoints) {
      try {
        final uri = endpoint.replace(
          queryParameters: {'data': query},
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
          lastError = 'Overpass fallback returned HTTP ${response.statusCode}.';
          continue;
        }

        final bodyText = utf8.decode(response.bodyBytes, allowMalformed: true);
        if (bodyText.trimLeft().startsWith('<')) {
          lastError = 'Overpass fallback returned XML error.';
          continue;
        }

        final decoded = jsonDecode(bodyText);
        if (decoded is! Map<String, dynamic>) {
          lastError = 'Unexpected Overpass fallback response.';
          continue;
        }
        if (decoded['error'] != null) {
          lastError = 'Overpass fallback error: ${decoded['error']}';
          continue;
        }
        final remark = decoded['remark'];
        if (remark is String && remark.toLowerCase().contains('error')) {
          lastError = 'Overpass fallback timed out: $remark';
          continue;
        }
        final elements = decoded['elements'] as List<dynamic>? ?? const [];
        final pins = <LandmarkPin>[];
        var unnamedIdx = 1;
        for (final raw in elements) {
          if (raw is! Map<String, dynamic>) continue;
          final lat = (raw['lat'] as num?)?.toDouble();
          final lon = (raw['lon'] as num?)?.toDouble();
          if (lat == null || lon == null) continue;
          final tags = raw['tags'] as Map<String, dynamic>? ?? const {};
          final rawName = (tags['name'] as String?)?.trim() ?? '';
          pins.add(
            LandmarkPin(
              name: rawName.isNotEmpty
                  ? rawName
                  : '$fallbackLabel #${unnamedIdx++}',
              location: GeoPoint(lat, lon),
            ),
          );
        }
        return LandmarkFetchResult.success(
          pins,
          fromCache: response.headers['x-api-cache'] == 'hit',
        );
      } catch (e) {
        lastError = 'Overpass fallback failed: $e';
      }
    }

    return LandmarkFetchResult.failure(
      lastError ?? 'Overpass fallback failed.',
    );
  }

  static List<String> _nominatimQueriesFor(
    MeasuringCategory category,
    String customQuery,
  ) =>
      switch (category) {
        MeasuringCategory.commercialAirport => const ['[aeroway=aerodrome]'],
        MeasuringCategory.railStation => const ['[railway=station]'],
        MeasuringCategory.mountainOrPeak => const ['[natural=peak]'],
        MeasuringCategory.park => const ['[leisure=park]'],
        MeasuringCategory.hospital => const ['[amenity=hospital]'],
        MeasuringCategory.museum => const ['[tourism=museum]'],
        MeasuringCategory.library => const ['[amenity=library]'],
        MeasuringCategory.movieTheater => const ['[amenity=cinema]'],
        MeasuringCategory.zoo => const ['[tourism=zoo]'],
        MeasuringCategory.aquarium => const ['[tourism=aquarium]'],
        MeasuringCategory.amusementPark => const ['[tourism=theme_park]'],
        MeasuringCategory.custom => [customQuery.trim()],
        MeasuringCategory.highSpeedTrainLine ||
        MeasuringCategory.border ||
        MeasuringCategory.coastlineOrWater ||
        MeasuringCategory.seaLevel =>
          const [],
      };

  static String? _overpassNodeClausesFor(
    MeasuringCategory category,
    ({double minLat, double minLng, double maxLat, double maxLng}) box,
  ) {
    final b =
        '${box.minLat.toStringAsFixed(6)},${box.minLng.toStringAsFixed(6)},${box.maxLat.toStringAsFixed(6)},${box.maxLng.toStringAsFixed(6)}';
    return switch (category) {
      MeasuringCategory.commercialAirport => 'node["aeroway"="aerodrome"]($b);',
      MeasuringCategory.railStation =>
        'node["railway"="station"]($b);node["railway"="halt"]($b);',
      MeasuringCategory.mountainOrPeak => 'node["natural"="peak"]($b);',
      MeasuringCategory.park => 'node["leisure"="park"]($b);',
      MeasuringCategory.hospital => 'node["amenity"="hospital"]($b);',
      MeasuringCategory.museum => 'node["tourism"="museum"]($b);',
      MeasuringCategory.library => 'node["amenity"="library"]($b);',
      MeasuringCategory.movieTheater => 'node["amenity"="cinema"]($b);',
      MeasuringCategory.zoo => 'node["tourism"="zoo"]($b);',
      MeasuringCategory.aquarium => 'node["tourism"="aquarium"]($b);',
      MeasuringCategory.amusementPark => 'node["tourism"="theme_park"]($b);',
      _ => null,
    };
  }

  static List<({double minLat, double minLng, double maxLat, double maxLng})>
      _boxesForPolygons(List<List<GeoPoint>> polygons) {
    final boxes =
        <({double minLat, double minLng, double maxLat, double maxLng})>[];
    for (final poly in polygons) {
      final bbox = MapGeometryEngine.boundingBox(poly);
      if (bbox != null) boxes.add(bbox);
    }
    if (boxes.length <= 1) return boxes;
    var changed = true;
    while (changed) {
      changed = false;
      for (var i = 0; i < boxes.length; i++) {
        for (var j = i + 1; j < boxes.length; j++) {
          final a = boxes[i];
          final b = boxes[j];
          const gap = 0.05;
          if (a.minLat - gap <= b.maxLat &&
              b.minLat - gap <= a.maxLat &&
              a.minLng - gap <= b.maxLng &&
              b.minLng - gap <= a.maxLng) {
            boxes[i] = (
              minLat: math.min(a.minLat, b.minLat),
              minLng: math.min(a.minLng, b.minLng),
              maxLat: math.max(a.maxLat, b.maxLat),
              maxLng: math.max(a.maxLng, b.maxLng),
            );
            boxes.removeAt(j);
            changed = true;
            break;
          }
        }
        if (changed) break;
      }
    }
    return boxes;
  }

  static ({double minLat, double minLng, double maxLat, double maxLng})
      _radiusBox(GeoPoint center, double radiusMeters) {
    final north = GeoMath.destinationPoint(center, radiusMeters, 0);
    final south = GeoMath.destinationPoint(center, radiusMeters, math.pi);
    final east = GeoMath.destinationPoint(center, radiusMeters, math.pi / 2);
    final west =
        GeoMath.destinationPoint(center, radiusMeters, 3 * math.pi / 2);
    return (
      minLat: south.latitude,
      minLng: west.longitude,
      maxLat: north.latitude,
      maxLng: east.longitude,
    );
  }

  static List<GeoPoint> _boxToPolygon(
    ({double minLat, double minLng, double maxLat, double maxLng}) box,
  ) =>
      [
        GeoPoint(box.minLat, box.minLng),
        GeoPoint(box.minLat, box.maxLng),
        GeoPoint(box.maxLat, box.maxLng),
        GeoPoint(box.maxLat, box.minLng),
      ];

  static GeoPoint _centroidOfPolygons(List<List<GeoPoint>> polygons) =>
      GeoMath.polygonsCentroid(polygons);

  static final RegExp _waterIdSanitizer = RegExp(r'[^a-z0-9]+');

  static List<LandmarkPin> _dedupeFilterAndSort(
    List<LandmarkPin> pins, {
    required List<List<GeoPoint>> validPolygons,
    required GeoPoint sortOrigin,
  }) {
    final deduped = <({LandmarkPin pin, String normName, double distFromOrigin})>[];
    for (final pin in pins) {
      if (validPolygons.isNotEmpty &&
          !validPolygons.any(
            (poly) => MapGeometryEngine.isPointInRing(pin.location, poly),
          )) {
        continue;
      }

      final norm = pin.name.toLowerCase().trim();
      var duplicate = false;
      for (final existing in deduped) {
        // Fast degree-delta reject (~330 m in lat, >= 250 m in lng up to ~48°).
        final dLat = (existing.pin.location.latitude - pin.location.latitude).abs();
        if (dLat > 0.003) continue;
        final dLng =
            (existing.pin.location.longitude - pin.location.longitude).abs();
        if (dLng > 0.006) continue;
        final dist = GeoMath.haversineMeters(existing.pin.location, pin.location);
        if ((existing.normName == norm && dist < 250) || dist < 50) {
          duplicate = true;
          break;
        }
      }
      if (!duplicate) {
        deduped.add((
          pin: pin,
          normName: norm,
          distFromOrigin: GeoMath.haversineMeters(sortOrigin, pin.location),
        ));
      }
    }
    deduped.sort((a, b) => a.distFromOrigin.compareTo(b.distFromOrigin));
    return [for (final entry in deduped) entry.pin];
  }

  /// Fetches coastlines, lakes, reservoirs, canals, and major rivers inside or
  /// intersecting [regionPolygons] via OpenStreetMap Overpass API.
  Future<WaterFetchResult> fetchWaterFeatures({
    required List<List<GeoPoint>> regionPolygons,
  }) async {
    final validPolygons =
        regionPolygons.where((poly) => poly.length >= 3).toList();
    if (validPolygons.isEmpty) {
      return const WaterFetchResult.failure(
        'Select a play region before loading bodies of water.',
      );
    }

    final boxes = _boxesForPolygons(validPolygons);
    var minLat = boxes.first.minLat;
    var minLng = boxes.first.minLng;
    var maxLat = boxes.first.maxLat;
    var maxLng = boxes.first.maxLng;
    for (final b in boxes.skip(1)) {
      if (b.minLat < minLat) minLat = b.minLat;
      if (b.minLng < minLng) minLng = b.minLng;
      if (b.maxLat > maxLat) maxLat = b.maxLat;
      if (b.maxLng > maxLng) maxLng = b.maxLng;
    }
    final bbox =
        '${minLat.toStringAsFixed(5)},${minLng.toStringAsFixed(5)},${maxLat.toStringAsFixed(5)},${maxLng.toStringAsFixed(5)}';
    final query = '[out:json][timeout:25];\n'
        '(\n'
        '  way["natural"="coastline"]($bbox);\n'
        '  way["waterway"="river"]["name"]($bbox);\n'
        '  way["natural"="water"]["water"~"^(lake|reservoir|lagoon|river|canal|bay|sea)\$"]($bbox);\n'
        '  relation["natural"="water"]["water"~"^(lake|reservoir|lagoon|river|canal|bay|sea)\$"]($bbox);\n'
        '  way["natural"="water"]["name"]["water"!~"^(pond|basin|fountain|pool|reflecting_pool|wastewater|ditch|drain)\$"]($bbox);\n'
        '  relation["natural"="water"]["name"]["water"!~"^(pond|basin|fountain|pool|reflecting_pool|wastewater|ditch|drain)\$"]($bbox);\n'
        ');\n'
        'out geom;\n';

    final endpoints = <Uri>[
      Uri.parse('https://overpass-api.de/api/interpreter'),
      ..._overpassEndpoints.where(
        (u) => u.host != 'overpass-api.de',
      ),
    ];

    String? lastError;
    for (final uri in endpoints) {
      try {
        final response = await _client
            .post(
              uri,
              headers: const {
                'Content-Type': 'application/x-www-form-urlencoded',
                'Accept': 'application/json',
                'User-Agent': 'JetLagHideAndSeekTracker/1.0',
              },
              body: 'data=${Uri.encodeQueryComponent(query)}',
            )
            .timeout(const Duration(seconds: 25));
        if (response.statusCode != 200) {
          lastError = 'Water Overpass HTTP ${response.statusCode}';
          continue;
        }
        final decoded = jsonDecode(
          utf8.decode(response.bodyBytes, allowMalformed: true),
        );
        if (decoded is! Map<String, dynamic>) {
          lastError = 'Unexpected Overpass response for water bodies.';
          continue;
        }
        if (decoded['error'] != null) {
          lastError = 'Overpass water query error: ${decoded['error']}';
          continue;
        }
        final remark = decoded['remark'];
        if (remark is String && remark.toLowerCase().contains('error')) {
          lastError = 'Overpass water query timed out: $remark';
          continue;
        }
        final features = parseOverpassWaterResponse(
          decoded,
          regionPolygons: validPolygons,
        );
        return WaterFetchResult.success(
          features,
          fromCache: response.headers['x-api-cache'] == 'hit',
        );
      } catch (e) {
        lastError = 'Could not load bodies of water: $e';
      }
    }

    return WaterFetchResult.failure(
      lastError ?? 'Could not load bodies of water from OpenStreetMap.',
    );
  }

  /// Parses an Overpass `out geom;` JSON response into simplified, grouped
  /// [WaterFeature]s (excluding tiny ponds/basins and deduplicating by name).
  static List<WaterFeature> parseOverpassWaterResponse(
    Map<String, dynamic> decoded, {
    List<List<GeoPoint>> regionPolygons = const [],
  }) {
    final elements = decoded['elements'];
    if (elements is! List<dynamic>) return const [];

    final validRegionPolys =
        regionPolygons.where((p) => p.length >= 3).toList();
    final regionBoxes = [
      for (final ring in validRegionPolys)
        MapGeometryEngine.boundingBox(ring),
    ];
    final groupedByName = <String, ({String name, List<List<GeoPoint>> lines})>{};

    bool touchesRegion(List<GeoPoint> line) {
      if (validRegionPolys.isEmpty) return true;
      // Fast padded bbox reject first (~300m margin for coastlines/border rivers).
      const padDeg = 0.003;
      for (final p in line) {
        for (var i = 0; i < validRegionPolys.length; i++) {
          final b = regionBoxes[i];
          if (b != null &&
              (p.latitude < b.minLat - padDeg ||
                  p.latitude > b.maxLat + padDeg ||
                  p.longitude < b.minLng - padDeg ||
                  p.longitude > b.maxLng + padDeg)) {
            continue;
          }
          final ring = validRegionPolys[i];
          if (MapGeometryEngine.isPointInRing(p, ring)) {
            return true;
          }
          // Allow coastlines / border rivers closely hugging the region boundary.
          for (final v in ring) {
            if (GeoMath.haversineMeters(p, v) <= 250.0) {
              return true;
            }
          }
        }
      }
      return false;
    }

    void addLine(String name, List<GeoPoint> rawLine, {required bool isWaterPolygon}) {
      if (rawLine.length < 2) return;
      final spanMeters = _polylineSpanMeters(rawLine);
      // Exclude tiny decorative ponds/fountains (< 80 m across) while keeping
      // real lakes, reservoirs, rivers, canals, and coastlines.
      if (isWaterPolygon && spanMeters < 80.0) return;
      if (!isWaterPolygon && spanMeters < 40.0) return;

      final simplified = GeoMath.simplifyPolyline(
        rawLine,
        toleranceMeters: 35.0,
        maxPoints: 48,
      );
      if (simplified.length < 2) return;
      if (!touchesRegion(simplified)) return;

      final key = name.toLowerCase().trim();
      final bucket = groupedByName.putIfAbsent(
        key,
        () => (name: name.trim(), lines: <List<GeoPoint>>[]),
      );
      if (bucket.lines.length < 12) {
        bucket.lines.add(simplified);
      }
    }

    List<GeoPoint> parseGeomList(dynamic rawGeom) {
      if (rawGeom is! List<dynamic>) return const [];
      final pts = <GeoPoint>[];
      for (final node in rawGeom) {
        if (node is! Map<String, dynamic>) continue;
        final lat = (node['lat'] as num?)?.toDouble();
        final lon = (node['lon'] as num?)?.toDouble();
        if (lat == null || lon == null) continue;
        pts.add(GeoPoint(lat, lon));
      }
      return pts;
    }

    for (final raw in elements) {
      if (raw is! Map<String, dynamic>) continue;
      final type = raw['type'] as String? ?? '';
      final tags = raw['tags'] is Map<String, dynamic>
          ? raw['tags'] as Map<String, dynamic>
          : const <String, dynamic>{};
      final isCoastline = tags['natural'] == 'coastline';
      final isRiver = tags['waterway'] == 'river';
      final isWater = tags['natural'] == 'water';
      final rawName = (tags['name'] as String?)?.trim() ?? '';
      final name = rawName.isNotEmpty
          ? rawName
          : (isCoastline
              ? 'Coastline'
              : (isRiver ? 'River' : 'Body of Water'));

      if (type == 'way') {
        final pts = parseGeomList(raw['geometry']);
        addLine(name, pts, isWaterPolygon: isWater && !isRiver && !isCoastline);
      } else if (type == 'relation') {
        final members = raw['members'];
        if (members is List<dynamic>) {
          for (final member in members) {
            if (member is! Map<String, dynamic>) continue;
            final role = member['role'] as String? ?? '';
            if (role == 'inner') continue;
            final pts = parseGeomList(member['geometry']);
            addLine(
              name,
              pts,
              isWaterPolygon: isWater && !isRiver && !isCoastline,
            );
          }
        }
      }
    }

    final features = <WaterFeature>[];
    var idx = 0;
    for (final entry in groupedByName.entries) {
      if (entry.value.lines.isEmpty) continue;
      features.add(
        WaterFeature(
          id: 'water_${idx++}_${entry.key.replaceAll(_waterIdSanitizer, '_')}',
          name: entry.value.name,
          polylines: entry.value.lines,
        ),
      );
      if (features.length >= 30) break;
    }
    return features;
  }

  static double _polylineSpanMeters(List<GeoPoint> pts) {
    if (pts.length < 2) return 0;
    var minLat = pts.first.latitude;
    var maxLat = pts.first.latitude;
    var minLng = pts.first.longitude;
    var maxLng = pts.first.longitude;
    for (final p in pts.skip(1)) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLng) minLng = p.longitude;
      if (p.longitude > maxLng) maxLng = p.longitude;
    }
    return GeoMath.haversineMeters(
      GeoPoint(minLat, minLng),
      GeoPoint(maxLat, maxLng),
    );
  }
}
