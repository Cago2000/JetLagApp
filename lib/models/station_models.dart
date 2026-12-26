import 'geo_models.dart';

/// Origin of a tracked train station marker.
enum StationSource {
  api('API'),
  custom('Custom');

  const StationSource(this.label);
  final String label;
}

/// Which train station set is active on the map and in station lists.
enum StationSourceMode {
  api('API (Region)', 'Grab all train stations inside the region via API'),
  custom('Custom List', 'Use only your custom list of station GPS coordinates'),
  both('API + Custom', 'Combine API region stations with your custom list');

  const StationSourceMode(this.label, this.description);
  final String label;
  final String description;
}

/// A train/transit station marked inside or near the game region.
class TrainStation {
  const TrainStation({
    required this.id,
    required this.name,
    required this.location,
    required this.source,
    this.operatorName,
    this.isSubwayOrLightRail = false,
  });

  final String id;
  final String name;
  final GeoPoint location;
  final StationSource source;
  final String? operatorName;
  final bool isSubwayOrLightRail;

  TrainStation copyWith({
    String? id,
    String? name,
    GeoPoint? location,
    StationSource? source,
    String? operatorName,
    bool? isSubwayOrLightRail,
  }) =>
      TrainStation(
        id: id ?? this.id,
        name: name ?? this.name,
        location: location ?? this.location,
        source: source ?? this.source,
        operatorName: operatorName ?? this.operatorName,
        isSubwayOrLightRail: isSubwayOrLightRail ?? this.isSubwayOrLightRail,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'location': location.toJson(),
        'source': source.name,
        'operatorName': operatorName,
        if (isSubwayOrLightRail) 'isSubwayOrLightRail': true,
      };

  factory TrainStation.fromJson(Map<String, dynamic> json) => TrainStation(
        id: json['id'] as String,
        name: json['name'] as String? ?? 'Unnamed Station',
        location: GeoPoint.fromJson(json['location'] as Map<String, dynamic>),
        source: StationSource.values.firstWhere(
          (s) => s.name == json['source'],
          orElse: () => StationSource.api,
        ),
        operatorName: json['operatorName'] as String?,
        isSubwayOrLightRail: json['isSubwayOrLightRail'] as bool? ?? false,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TrainStation &&
          id == other.id &&
          name == other.name &&
          location == other.location &&
          source == other.source;

  @override
  int get hashCode => Object.hash(id, name, location, source);
}

/// Result of parsing a bulk text list of custom stations and GPS coordinates.
class StationParseResult {
  const StationParseResult({
    required this.stations,
    required this.errors,
  });

  final List<TrainStation> stations;
  final List<String> errors;
}

/// Parses user-supplied station coordinate lists in flexible text formats.
///
/// Supported line formats:
/// - `Zurich HB, 47.3779, 8.5402`
/// - `Zurich HB; 47.3779; 8.5402`
/// - `Zurich HB\t47.3779\t8.5402`
/// - `Zurich HB: 47.3779, 8.5402`
/// - `47.3779, 8.5402, Zurich HB`
/// - `47.3779, 8.5402` (auto-named)
class StationListParser {
  static final RegExp _lineBreakPattern = RegExp(r'\r?\n');
  static final RegExp _delimiterPattern = RegExp(r'[,;\t|]');
  static final RegExp _whitespacePattern = RegExp(r'\s+');

  static StationParseResult parse(
    String rawText, {
    required String Function() idGenerator,
    int startingCustomIndex = 1,
  }) {
    final stations = <TrainStation>[];
    final errors = <String>[];
    final lines = rawText.split(_lineBreakPattern);
    var customNumber = startingCustomIndex;

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty || line.startsWith('#')) continue;

      final parsed = _parseLine(
        line,
        id: idGenerator(),
        fallbackName: 'Custom Station $customNumber',
      );
      if (parsed == null) {
        errors.add('Line ${i + 1}: "$line"');
      } else {
        stations.add(parsed);
        customNumber++;
      }
    }

    return StationParseResult(stations: stations, errors: errors);
  }

  static TrainStation? _parseLine(
    String line, {
    required String id,
    required String fallbackName,
  }) {
    // Handle `Name: lat, lng`
    final colonIdx = line.indexOf(':');
    if (colonIdx > 0) {
      final left = _cleanName(line.substring(0, colonIdx));
      final right = line.substring(colonIdx + 1).trim();
      final rightCoords = _parseDelimitedOrSpaced(right);
      if (rightCoords != null && left.isNotEmpty) {
        final pair = _extractLatLngPair(rightCoords);
        if (pair != null && rightCoords.length == 2) {
          return TrainStation(
            id: id,
            name: left,
            location: pair,
            source: StationSource.custom,
          );
        }
      }
    }

    final parts = _splitParts(line);
    if (parts.length == 2) {
      final pair = _extractLatLngPair(parts);
      if (pair != null) {
        return TrainStation(
          id: id,
          name: fallbackName,
          location: pair,
          source: StationSource.custom,
        );
      }
      return null;
    }

    if (parts.length >= 3) {
      // Case A: Name..., lat, lng
      final tailPair = _extractLatLngPair(parts.sublist(parts.length - 2));
      if (tailPair != null) {
        final name = _cleanName(parts.sublist(0, parts.length - 2).join(', '));
        return TrainStation(
          id: id,
          name: name.isEmpty ? fallbackName : name,
          location: tailPair,
          source: StationSource.custom,
        );
      }

      // Case B: lat, lng, Name...
      final headPair = _extractLatLngPair(parts.sublist(0, 2));
      if (headPair != null) {
        final name = _cleanName(parts.sublist(2).join(', '));
        return TrainStation(
          id: id,
          name: name.isEmpty ? fallbackName : name,
          location: headPair,
          source: StationSource.custom,
        );
      }
    }

    return null;
  }

  static List<String>? _parseDelimitedOrSpaced(String input) {
    final parts = _splitParts(input);
    return parts.isEmpty ? null : parts;
  }

  static List<String> _splitParts(String input) {
    if (_delimiterPattern.hasMatch(input)) {
      return input
          .split(_delimiterPattern)
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
    }
    return input
        .split(_whitespacePattern)
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  static GeoPoint? _extractLatLngPair(List<String> twoTokens) {
    if (twoTokens.length != 2) return null;
    final lat = double.tryParse(twoTokens[0]);
    final lng = double.tryParse(twoTokens[1]);
    if (lat == null || lng == null || lat.isNaN || lng.isNaN) return null;
    if (lat < -90.0 || lat > 90.0 || lng < -180.0 || lng > 180.0) return null;
    return GeoPoint(lat, lng);
  }

  static String _cleanName(String raw) {
    var cleaned = raw.trim();
    if (cleaned.length >= 2 &&
        ((cleaned.startsWith('"') && cleaned.endsWith('"')) ||
            (cleaned.startsWith("'") && cleaned.endsWith("'")))) {
      cleaned = cleaned.substring(1, cleaned.length - 1).trim();
    }
    return cleaned;
  }
}
