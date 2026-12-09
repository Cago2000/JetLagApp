import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import '../geometry/map_geometry_engine.dart';
import '../models/geo_models.dart';
import '../models/question_models.dart';
import 'train_station_service.dart';

export '../models/geo_models.dart' show LandmarkPin;

/// Result returned when fetching landmarks for a Measuring category.
class LandmarkFetchResult {
  const LandmarkFetchResult.success(this.landmarks) : errorMessage = null;

  const LandmarkFetchResult.failure(this.errorMessage) : landmarks = const [];

  final List<LandmarkPin> landmarks;
  final String? errorMessage;

  bool get isSuccess => errorMessage == null;
}

/// Fetches Measuring question landmarks (hospitals, museums, libraries, airports,
/// peaks, parks, stations, custom queries) from OpenStreetMap APIs, strictly
/// filtered to the selected game region when a region is defined.
class LandmarkSearchService {
  LandmarkSearchService({
    http.Client? client,
    TrainStationService? stationService,
  })  : _client = client ?? http.Client(),
        _stationService = stationService ?? TrainStationService(client: client);

  final http.Client _client;
  final TrainStationService _stationService;

  static final Uri _nominatimUri =
      Uri.parse('https://nominatim.openstreetmap.org/search');
  static final Uri _overpassFallbackUri =
      Uri.parse('https://maps.vk.com/osm/tools/overpass/api/interpreter');

  /// Categories that can be preloaded in bulk during Game Setup.
  static const List<MeasuringCategory> preloadableCategories = [
    MeasuringCategory.hospital,
    MeasuringCategory.museum,
    MeasuringCategory.library,
    MeasuringCategory.park,
    MeasuringCategory.mountainOrPeak,
    MeasuringCategory.zooOrThemePark,
    MeasuringCategory.commercialAirport,
  ];

  /// Whether [category] maps to discrete point/venue POIs that can be queried via API.
  static bool supportsApiLookup(MeasuringCategory category) =>
      switch (category) {
        MeasuringCategory.commercialAirport ||
        MeasuringCategory.railStation ||
        MeasuringCategory.mountainOrPeak ||
        MeasuringCategory.park ||
        MeasuringCategory.hospital ||
        MeasuringCategory.museum ||
        MeasuringCategory.library ||
        MeasuringCategory.zooOrThemePark ||
        MeasuringCategory.custom =>
          true,
        MeasuringCategory.highSpeedTrainLine ||
        MeasuringCategory.border ||
        MeasuringCategory.coastlineOrWater =>
          false,
      };

  /// Default search radius around the seeker when no game region polygon is set.
  static double defaultSearchRadiusMeters(MeasuringCategory category) =>
      switch (category) {
        MeasuringCategory.commercialAirport => 60000,
        MeasuringCategory.zooOrThemePark => 35000,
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

    var requestCount = 0;
    for (final box in boxes) {
      for (final q in queries) {
        if (requestCount > 0) {
          await Future<void>.delayed(const Duration(milliseconds: 1050));
        }
        requestCount++;
        final res = await _queryNominatimBox(
          query: q,
          box: box,
          fallbackLabel: category.label,
        );
        if (res.isSuccess) {
          collected.addAll(res.landmarks);
        } else {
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
      return LandmarkFetchResult.success(filteredNominatim);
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
          return LandmarkFetchResult.success(filteredOv);
        }
      } else {
        lastError ??= ovRes.errorMessage;
      }
    }

    if (collected.isNotEmpty || lastError == null) {
      return const LandmarkFetchResult.success([]);
    }
    return LandmarkFetchResult.failure(lastError);
  }

  Future<LandmarkFetchResult> _queryNominatimBox({
    required String query,
    required ({double minLat, double minLng, double maxLat, double maxLng}) box,
    required String fallbackLabel,
  }) async {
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
    try {
      final query = '[out:json][timeout:20];($clauses);out body;';
      final uri = _overpassFallbackUri.replace(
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
          .timeout(const Duration(seconds: 20));

      if (response.statusCode != 200) {
        return LandmarkFetchResult.failure(
          'Overpass fallback returned HTTP ${response.statusCode}.',
        );
      }

      final bodyText = utf8.decode(response.bodyBytes, allowMalformed: true);
      if (bodyText.trimLeft().startsWith('<')) {
        return const LandmarkFetchResult.failure(
          'Overpass fallback returned XML error.',
        );
      }

      final decoded = jsonDecode(bodyText);
      if (decoded is! Map<String, dynamic>) {
        return const LandmarkFetchResult.failure(
          'Unexpected Overpass fallback response.',
        );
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
      return LandmarkFetchResult.success(pins);
    } catch (e) {
      return LandmarkFetchResult.failure('Overpass fallback failed: $e');
    }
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
        MeasuringCategory.zooOrThemePark => const [
            '[tourism=zoo]',
            '[tourism=theme_park]',
          ],
        MeasuringCategory.custom => [customQuery.trim()],
        MeasuringCategory.highSpeedTrainLine ||
        MeasuringCategory.border ||
        MeasuringCategory.coastlineOrWater =>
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
      MeasuringCategory.zooOrThemePark =>
        'node["tourism"="zoo"]($b);node["tourism"="theme_park"]($b);',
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

  static GeoPoint _centroidOfPolygons(List<List<GeoPoint>> polygons) {
    var sumLat = 0.0;
    var sumLng = 0.0;
    var count = 0;
    for (final poly in polygons) {
      for (final p in poly) {
        sumLat += p.latitude;
        sumLng += p.longitude;
        count++;
      }
    }
    if (count == 0) return const GeoPoint(0, 0);
    return GeoPoint(sumLat / count, sumLng / count);
  }

  static List<LandmarkPin> _dedupeFilterAndSort(
    List<LandmarkPin> pins, {
    required List<List<GeoPoint>> validPolygons,
    required GeoPoint sortOrigin,
  }) {
    final deduped = <LandmarkPin>[];
    for (final pin in pins) {
      if (validPolygons.isNotEmpty &&
          !validPolygons.any(
            (poly) => MapGeometryEngine.isPointInRing(pin.location, poly),
          )) {
        continue;
      }

      final norm = pin.name.toLowerCase().trim();
      final duplicate = deduped.any((existing) {
        final dist = GeoMath.haversineMeters(existing.location, pin.location);
        if (existing.name.toLowerCase().trim() == norm && dist < 250) {
          return true;
        }
        return dist < 50;
      });
      if (!duplicate) {
        deduped.add(pin);
      }
    }
    deduped.sort(
      (a, b) => GeoMath.haversineMeters(sortOrigin, a.location)
          .compareTo(GeoMath.haversineMeters(sortOrigin, b.location)),
    );
    return deduped;
  }
}
