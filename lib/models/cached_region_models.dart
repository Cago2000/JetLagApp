import 'geo_models.dart';
import 'station_models.dart';

/// Offline cached data pack for a single city.
class CachedRegionData {
  const CachedRegionData({
    required this.id,
    required this.name,
    this.placeType = '',
    this.country = '',
    this.state = '',
    this.points = const [],
    required this.updatedAt,
    this.stations = const [],
    this.districts = const [],
    this.cities = const [],
    this.landmarks = const {},
    this.waterFeatures = const [],
    this.railTracks = const [],
    this.elevationGrid,
  });

  final String id;
  final String name;
  final String placeType;
  final String country;
  final String state;
  final List<GeoPoint> points;
  final DateTime updatedAt;
  final List<TrainStation> stations;
  final List<DistrictBoundary> districts;
  final List<DistrictBoundary> cities;
  final Map<String, List<LandmarkPin>> landmarks;
  final List<WaterFeature> waterFeatures;
  final List<RailTrack> railTracks;
  final ElevationGrid? elevationGrid;

  bool get isCityPlace {
    final t = placeType.trim().toLowerCase();
    return t.isEmpty || SelectedRegion.cityPlaceTypes.contains(t);
  }

  int get landmarkCount =>
      landmarks.values.fold<int>(0, (sum, list) => sum + list.length);

  int get totalItemCount =>
      stations.length +
      districts.length +
      cities.length +
      landmarkCount +
      waterFeatures.length +
      railTracks.length +
      (elevationGrid != null ? 1 : 0);

  bool get hasLoadedData => totalItemCount > 0;

  CachedRegionData copyWith({
    String? id,
    String? name,
    String? placeType,
    String? country,
    String? state,
    List<GeoPoint>? points,
    DateTime? updatedAt,
    List<TrainStation>? stations,
    List<DistrictBoundary>? districts,
    List<DistrictBoundary>? cities,
    Map<String, List<LandmarkPin>>? landmarks,
    List<WaterFeature>? waterFeatures,
    List<RailTrack>? railTracks,
    ElevationGrid? elevationGrid,
    bool clearElevationGrid = false,
  }) =>
      CachedRegionData(
        id: id ?? this.id,
        name: name ?? this.name,
        placeType: placeType ?? this.placeType,
        country: country ?? this.country,
        state: state ?? this.state,
        points: points ?? this.points,
        updatedAt: updatedAt ?? this.updatedAt,
        stations: stations ?? this.stations,
        districts: districts ?? this.districts,
        cities: cities ?? this.cities,
        landmarks: landmarks ?? this.landmarks,
        waterFeatures: waterFeatures ?? this.waterFeatures,
        railTracks: railTracks ?? this.railTracks,
        elevationGrid:
            clearElevationGrid ? null : (elevationGrid ?? this.elevationGrid),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        if (placeType.trim().isNotEmpty) 'placeType': placeType,
        if (country.trim().isNotEmpty) 'country': country,
        if (state.trim().isNotEmpty) 'state': state,
        'points': points.map((p) => p.toJson()).toList(),
        'updatedAt': updatedAt.toIso8601String(),
        'stations': stations.map((s) => s.toJson()).toList(),
        'districts': districts.map((d) => d.toJson()).toList(),
        'cities': cities.map((c) => c.toJson()).toList(),
        'landmarks': landmarks.map(
          (key, pins) => MapEntry(key, pins.map((p) => p.toJson()).toList()),
        ),
        'waterFeatures': waterFeatures.map((w) => w.toJson()).toList(),
        if (railTracks.isNotEmpty)
          'railTracks': railTracks.map((t) => t.toJson()).toList(),
        if (elevationGrid != null) 'elevationGrid': elevationGrid!.toJson(),
      };

  factory CachedRegionData.fromJson(Map<String, dynamic> json) {
    final rawLandmarks = json['landmarks'] as Map<String, dynamic>? ?? const {};
    final parsedLandmarks = <String, List<LandmarkPin>>{};
    rawLandmarks.forEach((key, value) {
      if (value is List<dynamic>) {
        parsedLandmarks[key] = value
            .whereType<Map<String, dynamic>>()
            .map(LandmarkPin.fromJson)
            .toList();
      }
    });
    final rawElev = json['elevationGrid'];
    return CachedRegionData(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? 'Region',
      placeType: json['placeType'] as String? ?? '',
      country: json['country'] as String? ?? '',
      state: json['state'] as String? ?? '',
      points: (json['points'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(GeoPoint.fromJson)
          .toList(),
      updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
          DateTime.now(),
      stations: (json['stations'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(TrainStation.fromJson)
          .toList(),
      districts: (json['districts'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(DistrictBoundary.fromJson)
          .toList(),
      cities: (json['cities'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(DistrictBoundary.fromJson)
          .toList(),
      landmarks: parsedLandmarks,
      waterFeatures: (json['waterFeatures'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(WaterFeature.fromJson)
          .toList(),
      railTracks: (json['railTracks'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(RailTrack.fromJson)
          .where((t) => t.points.length >= 2)
          .toList(),
      elevationGrid: rawElev is Map<String, dynamic>
          ? ElevationGrid.fromJson(rawElev)
          : null,
    );
  }
}
