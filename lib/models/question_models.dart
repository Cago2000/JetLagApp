import 'dart:math' as math;

import 'geo_models.dart';

/// Game scale presets matching Jet Lag: Hide & Seek / lifack.ch rules.
enum GameSize {
  small(
    label: 'Small',
    scopeDescription: 'Town / small city (30–100 stations)',
    estimatedDuration: '4–8 hours',
    hidingPeriodMinutes: 30,
    hidingZoneRadiusMeters: 500,
    radarPresetsMeters: [
      400,
      800,
      1600,
      5000,
      8000,
      16000,
      40000,
      80000,
      160000,
    ],
    thermometerPresetsMeters: [800, 5000],
  ),
  medium(
    label: 'Medium',
    scopeDescription: 'Major city / metro (100–500 stations)',
    estimatedDuration: '~1 day',
    hidingPeriodMinutes: 60,
    hidingZoneRadiusMeters: 500,
    radarPresetsMeters: [
      400,
      800,
      1600,
      5000,
      8000,
      16000,
      40000,
      80000,
      160000,
    ],
    thermometerPresetsMeters: [800, 5000, 16000],
  ),
  large(
    label: 'Large',
    scopeDescription: 'Region / country',
    estimatedDuration: '2–4 days',
    hidingPeriodMinutes: 180,
    hidingZoneRadiusMeters: 1000,
    radarPresetsMeters: [
      400,
      800,
      1600,
      5000,
      8000,
      16000,
      40000,
      80000,
      160000,
    ],
    thermometerPresetsMeters: [800, 5000, 16000, 80000],
  ),
  custom(
    label: 'Custom',
    scopeDescription: 'Custom hiding time, zone & questions',
    estimatedDuration: 'Custom',
    hidingPeriodMinutes: 60,
    hidingZoneRadiusMeters: 500,
    radarPresetsMeters: [
      400,
      800,
      1600,
      5000,
      8000,
      16000,
      40000,
      80000,
      160000,
    ],
    thermometerPresetsMeters: [800, 5000, 16000, 80000],
  );

  const GameSize({
    required this.label,
    required this.scopeDescription,
    required this.estimatedDuration,
    required this.hidingPeriodMinutes,
    required this.hidingZoneRadiusMeters,
    required this.radarPresetsMeters,
    required this.thermometerPresetsMeters,
  });

  final String label;
  final String scopeDescription;
  final String estimatedDuration;
  final int hidingPeriodMinutes;
  final double hidingZoneRadiusMeters;
  final List<double> radarPresetsMeters;
  final List<double> thermometerPresetsMeters;

  /// The three standard scales exposed in Game Setup, each acting as a
  /// customizable preset (auto-filling hiding time, zone radius & questions).
  static const List<GameSize> selectablePresets = [
    GameSize.small,
    GameSize.medium,
    GameSize.large,
  ];
}

/// Standard landmark categories from the Investigation Book.
enum MeasuringCategory {
  commercialAirport('Commercial Airport'),
  highSpeedTrainLine('High-Speed Train Line'),
  railStation('Rail Station'),
  border('City Border'),
  coastlineOrWater('Coastline / Major Body of Water'),
  seaLevel('Sea Level'),
  mountainOrPeak('Mountain / Peak'),
  park('National / Regional Park'),
  hospital('Hospital'),
  museum('Museum'),
  library('Library'),
  movieTheater('Movie Theater'),
  zoo('Zoo'),
  aquarium('Aquarium'),
  amusementPark('Amusement Park'),
  custom('Custom Landmark');

  const MeasuringCategory(this.label);
  final String label;

  static MeasuringCategory fromNameOrLegacy(String? raw) {
    if (raw == 'zooOrThemePark') return MeasuringCategory.zoo;
    return MeasuringCategory.values.firstWhere(
      (c) => c.name == raw,
      orElse: () => MeasuringCategory.custom,
    );
  }
}

/// Tentacle question categories from the Investigation Book (lifack.ch).
///
/// Small games have no Tentacle questions. Medium games unlock 1-mile (~1.6 km)
/// categories; Large games add 15-mile (~24 km) categories.
enum TentacleCategory {
  museums(
    label: 'Museums',
    landmarkCategory: MeasuringCategory.museum,
    radiusMeters: 1600,
    minGameSize: GameSize.medium,
  ),
  libraries(
    label: 'Libraries',
    landmarkCategory: MeasuringCategory.library,
    radiusMeters: 1600,
    minGameSize: GameSize.medium,
  ),
  movieTheaters(
    label: 'Movie Theaters',
    landmarkCategory: MeasuringCategory.movieTheater,
    radiusMeters: 1600,
    minGameSize: GameSize.medium,
  ),
  hospitals(
    label: 'Hospitals',
    landmarkCategory: MeasuringCategory.hospital,
    radiusMeters: 1600,
    minGameSize: GameSize.medium,
  ),
  zoos(
    label: 'Zoos',
    landmarkCategory: MeasuringCategory.zoo,
    radiusMeters: 24000,
    minGameSize: GameSize.large,
  ),
  aquariums(
    label: 'Aquariums',
    landmarkCategory: MeasuringCategory.aquarium,
    radiusMeters: 24000,
    minGameSize: GameSize.large,
  ),
  amusementParks(
    label: 'Amusement Parks',
    landmarkCategory: MeasuringCategory.amusementPark,
    radiusMeters: 24000,
    minGameSize: GameSize.large,
  );

  const TentacleCategory({
    required this.label,
    required this.landmarkCategory,
    required this.radiusMeters,
    required this.minGameSize,
  });

  final String label;
  final MeasuringCategory landmarkCategory;
  final double radiusMeters;
  final GameSize minGameSize;
}

enum QuestionType {
  radar('Radar', baseDrawCount: 2, baseKeepCount: 1),
  thermometer('Thermometer', baseDrawCount: 2, baseKeepCount: 1),
  measuring('Measuring', baseDrawCount: 3, baseKeepCount: 1),
  matching('Matching', baseDrawCount: 3, baseKeepCount: 1),
  tentacles('Tentacles', baseDrawCount: 4, baseKeepCount: 2),
  photo('Photo', baseDrawCount: 1, baseKeepCount: 1);

  const QuestionType(
    this.label, {
    required this.baseDrawCount,
    required this.baseKeepCount,
  });

  final String label;
  final int baseDrawCount;
  final int baseKeepCount;

  String get cardDrawRule => cardDrawRuleForMultiplier(1);

  String cardDrawRuleForMultiplier(int multiplier) {
    final m = multiplier < 1 ? 1 : multiplier;
    return 'Draw ${baseDrawCount * m}, Keep ${baseKeepCount * m}';
  }
}

/// Custom base Draw/Keep counts configured for a [QuestionType] in Custom games.
class QuestionCostOverride {
  const QuestionCostOverride({
    required this.drawCount,
    required this.keepCount,
  });

  final int drawCount;
  final int keepCount;

  QuestionCostOverride copyWith({int? drawCount, int? keepCount}) =>
      QuestionCostOverride(
        drawCount: drawCount ?? this.drawCount,
        keepCount: keepCount ?? this.keepCount,
      );

  Map<String, dynamic> toJson() => {
        'drawCount': drawCount,
        'keepCount': keepCount,
      };

  factory QuestionCostOverride.fromJson(Map<String, dynamic> json) {
    final rawDraw = (json['drawCount'] as num?)?.toInt() ?? 1;
    final draw = rawDraw.clamp(1, 50);
    final rawKeep = (json['keepCount'] as num?)?.toInt() ?? 1;
    final keep = rawKeep.clamp(0, draw);
    return QuestionCostOverride(drawCount: draw, keepCount: keep);
  }

  @override
  bool operator ==(Object other) =>
      other is QuestionCostOverride &&
      other.drawCount == drawCount &&
      other.keepCount == keepCount;

  @override
  int get hashCode => Object.hash(drawCount, keepCount);
}

/// Photo question categories from the Jet Lag: Hide + Seek Investigation Book (lifack.ch).
///
/// Small games include 6 core photo prompts (10 min limit). Medium adds 8 zone
/// prompts (10 min limit). Large adds 4 regional prompts (20 min limit).
/// The 8 cardinal and intercardinal compass directions used for rolled prompts.
enum CompassDirection {
  north('North', 'N', 0.0),
  northEast('Northeast', 'NE', math.pi * 0.25),
  east('East', 'E', math.pi * 0.5),
  southEast('Southeast', 'SE', math.pi * 0.75),
  south('South', 'S', math.pi),
  southWest('Southwest', 'SW', math.pi * 1.25),
  west('West', 'W', math.pi * 1.5),
  northWest('Northwest', 'NW', math.pi * 1.75);

  const CompassDirection(this.label, this.shortLabel, this.bearingRadians);

  final String label;
  final String shortLabel;
  final double bearingRadians;
}

/// Official Jet Lag: Hide & Seek photo question prompts grouped by game size.
enum PhotoCategory {
  // Small / All Games
  aTree(
    label: 'A Tree',
    specification: 'Must include the entire tree.',
    minGameSize: GameSize.small,
  ),
  theSky(
    label: 'The Sky',
    specification:
        'Place phone flat on the ground and shoot straight up. Default lens, no zoom.',
    minGameSize: GameSize.small,
  ),
  you(
    label: 'You',
    specification:
        'Selfie mode. Phone perpendicular to ground, arm fully extended. Default lens, no zoom.',
    minGameSize: GameSize.small,
  ),
  widestStreet(
    label: 'Widest Street',
    specification:
        'Must include both sides of the street; background is not required.',
    minGameSize: GameSize.small,
  ),
  tallestStructureInSightline(
    label: 'Tallest Structure in Sightline',
    specification:
        'Tallest structure from your current perspective. Must include top and both sides, with top in the top ⅓ of the frame.',
    minGameSize: GameSize.small,
  ),
  anyBuildingFromStation(
    label: 'Any Building from Station',
    specification:
        'Stand directly outside a station entrance. Must include roof and both sides, with top in the top ⅓ of the frame.',
    minGameSize: GameSize.small,
  ),
  randomLocation(
    label: 'A Random Location',
    specification:
        'Roll one of 8 directions, a distance (10%–50% of hiding zone radius), and a photo direction. Go in that direction and distance, then take a photo facing the rolled direction.',
    minGameSize: GameSize.small,
  ),

  // Medium & Large
  tallestBuildingFromStation(
    label: 'Tallest Building from Station',
    specification:
        'Tallest building visible from your station. Must include top and both sides, with top in the top ⅓ of the frame.',
    minGameSize: GameSize.medium,
  ),
  traceNearestStreet(
    label: 'Trace Nearest Street / Path',
    specification:
        'Must be visible on a mapping app; trace the street or path from intersection to intersection.',
    minGameSize: GameSize.medium,
  ),
  twoBuildings(
    label: 'Two Buildings',
    specification: 'Include two buildings from the bottom up to four stories.',
    minGameSize: GameSize.medium,
  ),
  restaurantInterior(
    label: 'Restaurant Interior',
    specification:
        'No zoom; must be taken through a window from outside the restaurant.',
    minGameSize: GameSize.medium,
  ),
  trainPlatform(
    label: 'Train Platform',
    specification:
        'Must include a 5\' × 5\' section with at least 3 distinct verifiable elements.',
    minGameSize: GameSize.medium,
  ),
  park(
    label: 'Park',
    specification:
        'No zoom, phone perpendicular to ground, standing 5 feet from any obstruction.',
    minGameSize: GameSize.medium,
  ),
  groceryStoreAisle(
    label: 'Grocery Store Aisle',
    specification:
        'Stand at the end of the aisle and shoot directly down the row with no zoom.',
    minGameSize: GameSize.medium,
  ),
  placeOfWorship(
    label: 'Place of Worship',
    specification:
        'Must include a 5\' × 5\' section with at least 3 distinct verifiable elements.',
    minGameSize: GameSize.medium,
  ),

  // Large Only
  halfMileStreetsTraced(
    label: '½ Mile of Streets Traced',
    specification:
        'Continuous path on a mapping app with at least 5 turns, no doubling back, north-south oriented.',
    minGameSize: GameSize.large,
  ),
  tallestMountainFromStation(
    label: 'Tallest Mountain from Station',
    specification:
        'Tallest mountain in your sightline from the station. Max 3× zoom, top in the top ⅓ of the frame.',
    minGameSize: GameSize.large,
  ),
  biggestBodyOfWater(
    label: 'Biggest Body of Water',
    specification:
        'Biggest body of water in your zone. Max 3× zoom; must include both sides or the horizon.',
    minGameSize: GameSize.large,
  ),
  fiveBuildings(
    label: 'Five Buildings',
    specification:
        'Include five buildings from the bottom up to four stories.',
    minGameSize: GameSize.large,
  );

  const PhotoCategory({
    required this.label,
    required this.specification,
    required this.minGameSize,
  });

  final String label;
  final String specification;
  final GameSize minGameSize;
}

/// Metadata for a single configurable question in [QuestionCatalog].
class QuestionCatalogItem {
  const QuestionCatalogItem({
    required this.key,
    required this.type,
    required this.label,
    required this.groupLabel,
    required this.minGameSize,
    this.distanceMeters,
    this.measuringCategory,
    this.photoCategory,
  });

  final String key;
  final QuestionType type;
  final String label;
  final String groupLabel;
  final GameSize minGameSize;
  final double? distanceMeters;
  final MeasuringCategory? measuringCategory;
  final PhotoCategory? photoCategory;

  /// Human-readable size availability tag matching lifack.ch rules.
  String get sizeAvailabilityLabel => switch (minGameSize) {
        GameSize.small => 'All Games',
        GameSize.medium => 'Medium & Large',
        GameSize.large => 'Large Only',
        GameSize.custom => 'Custom',
      };

  /// Whether this question is included by default in the preset [size].
  bool isAvailableInPreset(GameSize size) => switch (size) {
        GameSize.small => minGameSize == GameSize.small,
        GameSize.medium =>
          minGameSize == GameSize.small || minGameSize == GameSize.medium,
        GameSize.large => true,
        GameSize.custom => true,
      };
}

/// Canonical catalog of all implemented Jet Lag investigation questions,
/// their lifack.ch preset size availability, and per-game toggle helpers.
class QuestionCatalog {
  static const List<double> allRadarDistancesMeters = [
    400,
    800,
    1600,
    5000,
    8000,
    16000,
    40000,
    80000,
    160000,
  ];

  static const List<double> allThermometerDistancesMeters = [
    800,
    5000,
    16000,
    80000,
  ];

  /// Landmark categories available in Matching → Landmarks (preloaded or loaded
  /// from Game Setup; Commercial Airport is grouped under Matching → Transit).
  static const List<MeasuringCategory> matchingLandmarkCategories = [
    MeasuringCategory.railStation,
    MeasuringCategory.mountainOrPeak,
    MeasuringCategory.park,
    MeasuringCategory.hospital,
    MeasuringCategory.museum,
    MeasuringCategory.library,
    MeasuringCategory.movieTheater,
    MeasuringCategory.zoo,
    MeasuringCategory.aquarium,
    MeasuringCategory.amusementPark,
  ];

  static final List<QuestionCatalogItem> items = List.unmodifiable([
    // Radar (All Games per lifack.ch)
    const QuestionCatalogItem(
      key: 'radar:400',
      type: QuestionType.radar,
      label: '400 m (¼ mi)',
      groupLabel: 'Radar',
      minGameSize: GameSize.small,
      distanceMeters: 400,
    ),
    const QuestionCatalogItem(
      key: 'radar:800',
      type: QuestionType.radar,
      label: '800 m (½ mi)',
      groupLabel: 'Radar',
      minGameSize: GameSize.small,
      distanceMeters: 800,
    ),
    const QuestionCatalogItem(
      key: 'radar:1600',
      type: QuestionType.radar,
      label: '1.60 km (1 mi)',
      groupLabel: 'Radar',
      minGameSize: GameSize.small,
      distanceMeters: 1600,
    ),
    const QuestionCatalogItem(
      key: 'radar:5000',
      type: QuestionType.radar,
      label: '5.00 km (3 mi)',
      groupLabel: 'Radar',
      minGameSize: GameSize.small,
      distanceMeters: 5000,
    ),
    const QuestionCatalogItem(
      key: 'radar:8000',
      type: QuestionType.radar,
      label: '8.00 km (5 mi)',
      groupLabel: 'Radar',
      minGameSize: GameSize.small,
      distanceMeters: 8000,
    ),
    const QuestionCatalogItem(
      key: 'radar:16000',
      type: QuestionType.radar,
      label: '16.0 km (10 mi)',
      groupLabel: 'Radar',
      minGameSize: GameSize.small,
      distanceMeters: 16000,
    ),
    const QuestionCatalogItem(
      key: 'radar:40000',
      type: QuestionType.radar,
      label: '40.0 km (25 mi)',
      groupLabel: 'Radar',
      minGameSize: GameSize.small,
      distanceMeters: 40000,
    ),
    const QuestionCatalogItem(
      key: 'radar:80000',
      type: QuestionType.radar,
      label: '80.0 km (50 mi)',
      groupLabel: 'Radar',
      minGameSize: GameSize.small,
      distanceMeters: 80000,
    ),
    const QuestionCatalogItem(
      key: 'radar:160000',
      type: QuestionType.radar,
      label: '160 km (100 mi)',
      groupLabel: 'Radar',
      minGameSize: GameSize.small,
      distanceMeters: 160000,
    ),
    const QuestionCatalogItem(
      key: TrackedQuestion.customRadarCostKey,
      type: QuestionType.radar,
      label: 'Custom Distance (Choose)',
      groupLabel: 'Radar',
      minGameSize: GameSize.small,
    ),

    // Thermometer (Small: ½ mi, 3 mi | Medium: +10 mi | Large: +50 mi)
    const QuestionCatalogItem(
      key: 'thermometer:800',
      type: QuestionType.thermometer,
      label: '800 m (½ mi)',
      groupLabel: 'Thermometer',
      minGameSize: GameSize.small,
      distanceMeters: 800,
    ),
    const QuestionCatalogItem(
      key: 'thermometer:5000',
      type: QuestionType.thermometer,
      label: '5.00 km (3 mi)',
      groupLabel: 'Thermometer',
      minGameSize: GameSize.small,
      distanceMeters: 5000,
    ),
    const QuestionCatalogItem(
      key: 'thermometer:16000',
      type: QuestionType.thermometer,
      label: '16.0 km (10 mi)',
      groupLabel: 'Thermometer',
      minGameSize: GameSize.medium,
      distanceMeters: 16000,
    ),
    const QuestionCatalogItem(
      key: 'thermometer:80000',
      type: QuestionType.thermometer,
      label: '80.0 km (50 mi)',
      groupLabel: 'Thermometer',
      minGameSize: GameSize.large,
      distanceMeters: 80000,
    ),

    // Measuring (All Games per lifack.ch)
    for (final c in MeasuringCategory.values)
      if (c != MeasuringCategory.custom)
        QuestionCatalogItem(
          key: TrackedQuestion.measuringCostKey(c),
          type: QuestionType.measuring,
          label: c.label,
          groupLabel: 'Measuring',
          minGameSize: GameSize.small,
          measuringCategory: c,
        ),

    // Matching — Transit (Commercial Airport & Station Name Length)
    QuestionCatalogItem(
      key: TrackedQuestion.landmarkMatchingCostKey(
        MeasuringCategory.commercialAirport,
      ),
      type: QuestionType.matching,
      label: 'Commercial Airport',
      groupLabel: 'Transit',
      minGameSize: GameSize.small,
      measuringCategory: MeasuringCategory.commercialAirport,
    ),
    QuestionCatalogItem(
      key: TrackedQuestion.stationNameLengthMatchingCostKey(),
      type: QuestionType.matching,
      label: 'Station Name Length',
      groupLabel: 'Transit',
      minGameSize: GameSize.small,
    ),

    // Matching — District & City
    QuestionCatalogItem(
      key: TrackedQuestion.cityMatchingCostKey(),
      type: QuestionType.matching,
      label: 'City',
      groupLabel: 'Administrative',
      minGameSize: GameSize.small,
    ),
    QuestionCatalogItem(
      key: TrackedQuestion.districtMatchingCostKey(),
      type: QuestionType.matching,
      label: 'District',
      groupLabel: 'District',
      minGameSize: GameSize.small,
    ),

    // Matching — Landmarks
    for (final c in matchingLandmarkCategories)
      QuestionCatalogItem(
        key: TrackedQuestion.landmarkMatchingCostKey(c),
        type: QuestionType.matching,
        label: c.label,
        groupLabel: 'Landmarks',
        minGameSize: GameSize.small,
        measuringCategory: c,
      ),

    // Tentacles (Medium & Large: 1.60 km | Large Only: 24.0 km)
    for (final t in TentacleCategory.values)
      QuestionCatalogItem(
        key: TrackedQuestion.tentacleCostKey(t),
        type: QuestionType.tentacles,
        label: '${t.label} (${GeoMath.formatMeters(t.radiusMeters)})',
        groupLabel: t.minGameSize == GameSize.large
            ? 'Large Only (${GeoMath.formatMeters(t.radiusMeters)})'
            : 'Medium & Large (${GeoMath.formatMeters(t.radiusMeters)})',
        minGameSize: t.minGameSize,
        distanceMeters: t.radiusMeters,
        measuringCategory: t.landmarkCategory,
      ),

    // Photos (Small: 6 | Medium: +8 | Large: +4 per lifack.ch)
    for (final p in PhotoCategory.values)
      QuestionCatalogItem(
        key: TrackedQuestion.photoCostKey(p),
        type: QuestionType.photo,
        label: p.label,
        groupLabel: switch (p.minGameSize) {
          GameSize.small => 'All Games',
          GameSize.medium => 'Medium & Large',
          GameSize.large => 'Large Only',
          GameSize.custom => 'Custom',
        },
        minGameSize: p.minGameSize,
        photoCategory: p,
      ),
  ]);

  static final Map<String, QuestionCatalogItem> _byKey = {
    for (final item in items) item.key: item,
  };

  static final Map<QuestionType, List<QuestionCatalogItem>> _itemsByType = {
    for (final type in QuestionType.values)
      type: List<QuestionCatalogItem>.unmodifiable(
        items.where((i) => i.type == type),
      ),
  };

  static QuestionCatalogItem? byKey(String key) => _byKey[key];

  static List<QuestionCatalogItem> itemsForType(QuestionType type) =>
      _itemsByType[type] ?? const [];

  static bool isKeyEnabledForSize(
    String key,
    GameSize size, {
    Set<String> disabledKeys = const {},
  }) {
    if (size == GameSize.custom) {
      return !disabledKeys.contains(key);
    }
    final item = _byKey[key];
    if (item == null) return true;
    return item.isAvailableInPreset(size);
  }

  /// Returns the set of disabled keys corresponding to a preset [size].
  static Set<String> disabledKeysForPreset(GameSize size) => {
        for (final item in items)
          if (!item.isAvailableInPreset(size)) item.key,
      };
}

/// Base class for all map-trackable Jet Lag investigation questions.
sealed class TrackedQuestion {
  const TrackedQuestion({
    required this.id,
    required this.createdAt,
    required this.isActive,
    this.notes = '',
    this.answerAvailableAtEpochMs,
    this.isAwaitingHiderGps = false,
    this.questionKey,
    this.isVetoed = false,
    this.isRandomizedReplaced = false,
    this.isRandomizedReplacement = false,
  });

  final String id;
  final DateTime createdAt;
  final bool isActive;
  final String notes;

  /// Optional epoch timestamp before which the question's answer is still
  /// inside the 5-minute waiting window and excluded from map elimination.
  final int? answerAvailableAtEpochMs;

  /// `true` when the question was sent before Hider GPS was available and is
  /// waiting to be evaluated once Hider GPS arrives.
  final bool isAwaitingHiderGps;

  /// Optional explicit internal question ID used for duplicate-cost tracking
  /// (e.g. `radar:custom`, `radar:400`, `thermometer:custom`).
  final String? questionKey;

  /// `true` when the Hider played a Veto card on this question (no answer
  /// revealed, excluded from map elimination, still counts for repeat 2x cost).
  final bool isVetoed;

  /// `true` when this question was replaced via a Randomize Question card.
  final bool isRandomizedReplaced;

  /// `true` when this question was created as a Randomize replacement and
  /// therefore cannot be vetoed or randomized again.
  final bool isRandomizedReplacement;

  Map<String, dynamic> get baseStatusJsonFields => {
        if (isVetoed) 'isVetoed': true,
        if (isRandomizedReplaced) 'isRandomizedReplaced': true,
        if (isRandomizedReplacement) 'isRandomizedReplacement': true,
      };

  QuestionType get type;
  String get title;

  /// Title formatted for popups and push notifications (with distance/context
  /// in parentheses when applicable).
  String get popupTitle => title;
  String get answerLabel;
  String get positiveAnswerLabel;
  String get negativeAnswerLabel;
  bool get currentOutcome;
  String get summary;

  /// Canonical key used to detect duplicate questions so repeat asks scale
  /// their card draw cost (2x on 2nd ask, 3x on 3rd ask, etc.).
  String get costKey;

  static const String customRadarCostKey = 'radar:custom';
  static const String customThermometerCostKey = 'thermometer:custom';

  static String radarCostKey(double radiusMeters, {bool isCustom = false}) =>
      isCustom ? customRadarCostKey : 'radar:${radiusMeters.round()}';

  static String thermometerCostKey(
    double? targetDistanceMeters, {
    bool isCustom = false,
  }) =>
      (isCustom || targetDistanceMeters == null)
          ? customThermometerCostKey
          : 'thermometer:${targetDistanceMeters.round()}';

  static String measuringCostKey(MeasuringCategory category) =>
      'measuring:${category.name}';

  static String landmarkMatchingCostKey(MeasuringCategory category) =>
      'matching:${category.name}';

  static String districtMatchingCostKey() => 'matching:district';

  static String cityMatchingCostKey() => 'matching:city';

  static String stationNameLengthMatchingCostKey() =>
      'matching:stationNameLength';

  static String tentacleCostKey(TentacleCategory category) =>
      'tentacles:${category.name}';

  static String photoCostKey(PhotoCategory category) =>
      'photo:${category.name}';

  bool get isWaitingForAnswer =>
      !isVetoed &&
      !isRandomizedReplaced &&
      (isAwaitingHiderGps ||
          (answerAvailableAtEpochMs != null &&
              DateTime.now().millisecondsSinceEpoch <
                  answerAvailableAtEpochMs!));

  bool get isHeldForMissingGps =>
      !isVetoed &&
      !isRandomizedReplaced &&
      isAwaitingHiderGps &&
      answerWaitRemainingSeconds <= 0;

  bool get isAnswerRevealed =>
      !isWaitingForAnswer && !isVetoed && !isRandomizedReplaced;

  /// Returns `true` when this question is a Radar (Outside), Thermometer
  /// (Colder), or Matching (No) question whose answer is negative, doubling
  /// its card draw/keep cost in Expert Mode.
  bool get isExpertNegativeAnswer =>
      (type == QuestionType.radar ||
          type == QuestionType.thermometer ||
          type == QuestionType.matching) &&
      !currentOutcome;

  bool get canBeVetoedOrRandomized =>
      isWaitingForAnswer &&
      !isVetoed &&
      !isRandomizedReplaced &&
      !isRandomizedReplacement;

  int get answerWaitRemainingSeconds {
    final target = answerAvailableAtEpochMs;
    if (target == null) return 0;
    final diffMs = target - DateTime.now().millisecondsSinceEpoch;
    if (diffMs <= 0) return 0;
    return (diffMs / 1000).ceil();
  }

  /// Map coordinate from which this question was sent, or `null` for
  /// non-spatial questions (such as [PhotoQuestion]).
  GeoPoint? get originPosition => null;

  TrackedQuestion copyWith({
    bool? isActive,
    String? notes,
    bool? positiveOutcome,
    int? answerAvailableAtEpochMs,
    bool clearAnswerWait = false,
    bool? isAwaitingHiderGps,
    bool? isVetoed,
    bool? isRandomizedReplaced,
    bool? isRandomizedReplacement,
  });

  Map<String, dynamic> toJson();

  static TrackedQuestion fromJson(Map<String, dynamic> json) {
    final kind = json['type'] as String;
    return switch (kind) {
      'radar' => RadarQuestion.fromJson(json),
      'thermometer' => ThermometerQuestion.fromJson(json),
      'measuring' => MeasuringQuestion.fromJson(json),
      'matching' => MatchingQuestion.fromJson(json),
      'tentacles' => TentacleQuestion.fromJson(json),
      'photo' => PhotoQuestion.fromJson(json),
      _ => throw ArgumentError('Unknown question type: $kind'),
    };
  }
}

/// Radar question: "Are you within [radiusMeters] of me?"
class RadarQuestion extends TrackedQuestion {
  const RadarQuestion({
    required super.id,
    required super.createdAt,
    required super.isActive,
    required this.center,
    required this.radiusMeters,
    required this.isHit,
    super.notes,
    super.answerAvailableAtEpochMs,
    super.isAwaitingHiderGps,
    super.questionKey,
    super.isVetoed,
    super.isRandomizedReplaced,
    super.isRandomizedReplacement,
  });

  final GeoPoint center;
  final double radiusMeters;

  /// `true` = Yes (Hider is inside the circle); `false` = No (outside).
  final bool isHit;

  @override
  QuestionType get type => QuestionType.radar;

  @override
  GeoPoint get originPosition => center;

  @override
  String get title => 'Radar ${GeoMath.formatMeters(radiusMeters)}';

  @override
  String get popupTitle => 'Radar (${GeoMath.formatMeters(radiusMeters)})';

  @override
  String get answerLabel => isHit ? positiveAnswerLabel : negativeAnswerLabel;

  @override
  String get positiveAnswerLabel => 'INSIDE';

  @override
  String get negativeAnswerLabel => 'OUTSIDE';

  @override
  bool get currentOutcome => isHit;

  @override
  String get summary =>
      'Within ${GeoMath.formatMeters(radiusMeters)} -> ${isHit ? 'Hit' : 'Miss'}';

  @override
  String get costKey => (questionKey != null && questionKey!.isNotEmpty)
      ? questionKey!
      : TrackedQuestion.radarCostKey(radiusMeters);

  @override
  RadarQuestion copyWith({
    bool? isActive,
    String? notes,
    bool? positiveOutcome,
    int? answerAvailableAtEpochMs,
    bool clearAnswerWait = false,
    bool? isAwaitingHiderGps,
    bool? isVetoed,
    bool? isRandomizedReplaced,
    bool? isRandomizedReplacement,
  }) =>
      RadarQuestion(
        id: id,
        createdAt: createdAt,
        isActive: isActive ?? this.isActive,
        center: center,
        radiusMeters: radiusMeters,
        isHit: positiveOutcome ?? isHit,
        notes: notes ?? this.notes,
        answerAvailableAtEpochMs: clearAnswerWait
            ? null
            : (answerAvailableAtEpochMs ?? this.answerAvailableAtEpochMs),
        isAwaitingHiderGps: isAwaitingHiderGps ?? this.isAwaitingHiderGps,
        questionKey: questionKey,
        isVetoed: isVetoed ?? this.isVetoed,
        isRandomizedReplaced: isRandomizedReplaced ?? this.isRandomizedReplaced,
        isRandomizedReplacement:
            isRandomizedReplacement ?? this.isRandomizedReplacement,
      );

  @override
  Map<String, dynamic> toJson() => {
        'type': 'radar',
        'id': id,
        'createdAt': createdAt.toIso8601String(),
        'isActive': isActive,
        'center': center.toJson(),
        'radiusMeters': radiusMeters,
        'isHit': isHit,
        'notes': notes,
        'answerAvailableAtEpochMs': answerAvailableAtEpochMs,
        'isAwaitingHiderGps': isAwaitingHiderGps,
        if (questionKey != null) 'questionKey': questionKey,
        ...baseStatusJsonFields,
      };

  factory RadarQuestion.fromJson(Map<String, dynamic> json) => RadarQuestion(
        id: json['id'] as String,
        createdAt: DateTime.parse(json['createdAt'] as String),
        isActive: json['isActive'] as bool? ?? true,
        center: GeoPoint.fromJson(json['center'] as Map<String, dynamic>),
        radiusMeters: (json['radiusMeters'] as num).toDouble(),
        isHit: json['isHit'] as bool,
        notes: json['notes'] as String? ?? '',
        answerAvailableAtEpochMs:
            (json['answerAvailableAtEpochMs'] as num?)?.toInt(),
        isAwaitingHiderGps: json['isAwaitingHiderGps'] as bool? ?? false,
        questionKey: json['questionKey'] as String?,
        isVetoed: json['isVetoed'] as bool? ?? false,
        isRandomizedReplaced: json['isRandomizedReplaced'] as bool? ?? false,
        isRandomizedReplacement:
            json['isRandomizedReplacement'] as bool? ?? false,
      );
}

/// Thermometer question: "After traveling [distance], am I hotter or colder?"
class ThermometerQuestion extends TrackedQuestion {
  const ThermometerQuestion({
    required super.id,
    required super.createdAt,
    required super.isActive,
    required this.start,
    required this.end,
    required this.isHotter,
    this.targetDistanceMeters,
    super.notes,
    super.answerAvailableAtEpochMs,
    super.isAwaitingHiderGps,
    super.questionKey,
    super.isVetoed,
    super.isRandomizedReplaced,
    super.isRandomizedReplacement,
  });

  final GeoPoint start;
  final GeoPoint end;

  /// `true` = Hotter (closer to [end]); `false` = Colder (closer to [start]).
  final bool isHotter;

  /// Optional rule threshold (e.g., 1 km / 5 km / 10 km).
  final double? targetDistanceMeters;

  double get actualDistanceMeters => GeoMath.haversineMeters(start, end);

  @override
  QuestionType get type => QuestionType.thermometer;

  @override
  GeoPoint get originPosition => end;

  @override
  String get title =>
      'Thermometer ${GeoMath.formatMeters(targetDistanceMeters ?? actualDistanceMeters)}';

  @override
  String get popupTitle =>
      'Thermometer (${GeoMath.formatMeters(targetDistanceMeters ?? actualDistanceMeters)})';

  @override
  String get answerLabel => isHotter ? positiveAnswerLabel : negativeAnswerLabel;

  @override
  String get positiveAnswerLabel => 'HOTTER';

  @override
  String get negativeAnswerLabel => 'COLDER';

  @override
  bool get currentOutcome => isHotter;

  @override
  String get summary =>
      'Traveled ${GeoMath.formatMeters(actualDistanceMeters)} -> ${isHotter ? 'Hotter' : 'Colder'}';

  @override
  String get costKey => (questionKey != null && questionKey!.isNotEmpty)
      ? questionKey!
      : TrackedQuestion.thermometerCostKey(targetDistanceMeters);

  @override
  ThermometerQuestion copyWith({
    bool? isActive,
    String? notes,
    bool? positiveOutcome,
    int? answerAvailableAtEpochMs,
    bool clearAnswerWait = false,
    bool? isAwaitingHiderGps,
    bool? isVetoed,
    bool? isRandomizedReplaced,
    bool? isRandomizedReplacement,
  }) =>
      ThermometerQuestion(
        id: id,
        createdAt: createdAt,
        isActive: isActive ?? this.isActive,
        start: start,
        end: end,
        isHotter: positiveOutcome ?? isHotter,
        targetDistanceMeters: targetDistanceMeters,
        notes: notes ?? this.notes,
        answerAvailableAtEpochMs: clearAnswerWait
            ? null
            : (answerAvailableAtEpochMs ?? this.answerAvailableAtEpochMs),
        isAwaitingHiderGps: isAwaitingHiderGps ?? this.isAwaitingHiderGps,
        questionKey: questionKey,
        isVetoed: isVetoed ?? this.isVetoed,
        isRandomizedReplaced: isRandomizedReplaced ?? this.isRandomizedReplaced,
        isRandomizedReplacement:
            isRandomizedReplacement ?? this.isRandomizedReplacement,
      );

  @override
  Map<String, dynamic> toJson() => {
        'type': 'thermometer',
        'id': id,
        'createdAt': createdAt.toIso8601String(),
        'isActive': isActive,
        'start': start.toJson(),
        'end': end.toJson(),
        'isHotter': isHotter,
        'targetDistanceMeters': targetDistanceMeters,
        'notes': notes,
        'answerAvailableAtEpochMs': answerAvailableAtEpochMs,
        'isAwaitingHiderGps': isAwaitingHiderGps,
        if (questionKey != null) 'questionKey': questionKey,
        ...baseStatusJsonFields,
      };

  factory ThermometerQuestion.fromJson(Map<String, dynamic> json) =>
      ThermometerQuestion(
        id: json['id'] as String,
        createdAt: DateTime.parse(json['createdAt'] as String),
        isActive: json['isActive'] as bool? ?? true,
        start: GeoPoint.fromJson(json['start'] as Map<String, dynamic>),
        end: GeoPoint.fromJson(json['end'] as Map<String, dynamic>),
        isHotter: json['isHotter'] as bool,
        targetDistanceMeters:
            (json['targetDistanceMeters'] as num?)?.toDouble(),
        notes: json['notes'] as String? ?? '',
        answerAvailableAtEpochMs:
            (json['answerAvailableAtEpochMs'] as num?)?.toInt(),
        isAwaitingHiderGps: json['isAwaitingHiderGps'] as bool? ?? false,
        questionKey: json['questionKey'] as String?,
        isVetoed: json['isVetoed'] as bool? ?? false,
        isRandomizedReplaced: json['isRandomizedReplaced'] as bool? ?? false,
        isRandomizedReplacement:
            json['isRandomizedReplacement'] as bool? ?? false,
      );
}

/// Measuring question: "Compared to me, are you closer to or further from [category]?"
class MeasuringQuestion extends TrackedQuestion {
  const MeasuringQuestion({
    required super.id,
    required super.createdAt,
    required super.isActive,
    required this.seekerPosition,
    required this.landmarks,
    required this.category,
    required this.isCloser,
    this.customLabel = '',
    this.borderPolygons = const [],
    this.waterPolylines = const [],
    this.seekerElevationMeters,
    this.elevationGrid,
    this.seaLevelPolygons = const [],
    super.notes,
    super.answerAvailableAtEpochMs,
    super.isAwaitingHiderGps,
    super.isVetoed,
    super.isRandomizedReplaced,
    super.isRandomizedReplacement,
  });

  final GeoPoint seekerPosition;

  /// One or more nearest target landmarks marked on the map.
  final List<GeoPoint> landmarks;

  /// Optional closed city border rings used when [category] is
  /// [MeasuringCategory.border].
  final List<List<GeoPoint>> borderPolygons;

  /// Optional coastline / river / lake polylines used when [category] is
  /// [MeasuringCategory.coastlineOrWater].
  final List<List<GeoPoint>> waterPolylines;

  /// Exact Seeker elevation in meters above sea level when [category] is
  /// [MeasuringCategory.seaLevel].
  final double? seekerElevationMeters;

  /// Optional compact elevation grid snapshot for map contour clipping when
  /// [category] is [MeasuringCategory.seaLevel].
  final ElevationGrid? elevationGrid;

  /// Pre-traced, smoothed contour polygons where `elevation <= seekerElevation`
  /// for [MeasuringCategory.seaLevel] (fast rendering & compact lobby sync).
  final List<GeoPolygon> seaLevelPolygons;
  final MeasuringCategory category;
  final String customLabel;

  /// `true` = Closer to the landmark(s) than seeker; `false` = Further.
  final bool isCloser;

  bool get isBorderMeasuring =>
      category == MeasuringCategory.border && borderPolygons.isNotEmpty;

  bool get isWaterMeasuring =>
      category == MeasuringCategory.coastlineOrWater &&
      waterPolylines.isNotEmpty;

  bool get isSeaLevelMeasuring =>
      category == MeasuringCategory.seaLevel && seekerElevationMeters != null;

  String get categoryDisplay =>
      category == MeasuringCategory.custom && customLabel.trim().isNotEmpty
          ? customLabel.trim()
          : category.label;

  static final Expando<double> _seekerNearestDistCache =
      Expando<double>('measuringSeekerNearestDist');

  /// Seeker's minimum distance to sea level, the city border, water body, or any of [landmarks].
  double get seekerNearestDistanceMeters {
    final cached = _seekerNearestDistCache[this];
    if (cached != null) return cached;
    final double computed;
    if (isSeaLevelMeasuring) {
      computed = seekerElevationMeters!.abs();
    } else if (borderPolygons.isNotEmpty) {
      computed = GeoMath.nearestPointOnPolygonsBoundary(
            seekerPosition,
            borderPolygons,
          )?.distanceMeters ??
          0;
    } else if (waterPolylines.isNotEmpty) {
      computed = GeoMath.nearestPointOnPolylines(
            seekerPosition,
            waterPolylines,
            closed: false,
          )?.distanceMeters ??
          0;
    } else if (landmarks.isEmpty) {
      computed = 0;
    } else {
      var minDist = double.infinity;
      for (final landmark in landmarks) {
        final d = GeoMath.haversineMeters(seekerPosition, landmark);
        if (d < minDist) minDist = d;
      }
      computed = minDist.isFinite ? minDist : 0;
    }
    try {
      _seekerNearestDistCache[this] = computed;
    } catch (_) {}
    return computed;
  }

  @override
  QuestionType get type => QuestionType.measuring;

  @override
  GeoPoint get originPosition => seekerPosition;

  @override
  String get title => 'Measuring: $categoryDisplay';

  @override
  String get answerLabel => isCloser ? positiveAnswerLabel : negativeAnswerLabel;

  @override
  String get positiveAnswerLabel => isSeaLevelMeasuring
      ? 'LOWER than ${seekerElevationMeters!.round()} m'
      : 'CLOSER';

  @override
  String get negativeAnswerLabel => isSeaLevelMeasuring
      ? 'HIGHER than ${seekerElevationMeters!.round()} m'
      : 'FURTHER';

  @override
  bool get currentOutcome => isCloser;

  @override
  String get summary {
    if (isSeaLevelMeasuring) {
      final elev = seekerElevationMeters!.round();
      return '$categoryDisplay (${elev}m) -> ${isCloser ? 'LOWER' : 'HIGHER'} than $elev m';
    }
    return '$categoryDisplay (${GeoMath.formatMeters(seekerNearestDistanceMeters)}) -> ${isCloser ? 'Closer' : 'Further'}';
  }

  @override
  String get costKey => (questionKey != null && questionKey!.isNotEmpty)
      ? questionKey!
      : TrackedQuestion.measuringCostKey(category);

  @override
  MeasuringQuestion copyWith({
    bool? isActive,
    String? notes,
    bool? positiveOutcome,
    int? answerAvailableAtEpochMs,
    bool clearAnswerWait = false,
    bool? isAwaitingHiderGps,
    bool? isVetoed,
    bool? isRandomizedReplaced,
    bool? isRandomizedReplacement,
  }) =>
      MeasuringQuestion(
        id: id,
        createdAt: createdAt,
        isActive: isActive ?? this.isActive,
        seekerPosition: seekerPosition,
        landmarks: landmarks,
        borderPolygons: borderPolygons,
        waterPolylines: waterPolylines,
        seekerElevationMeters: seekerElevationMeters,
        elevationGrid: elevationGrid,
        seaLevelPolygons: seaLevelPolygons,
        category: category,
        isCloser: positiveOutcome ?? isCloser,
        customLabel: customLabel,
        notes: notes ?? this.notes,
        answerAvailableAtEpochMs: clearAnswerWait
            ? null
            : (answerAvailableAtEpochMs ?? this.answerAvailableAtEpochMs),
        isAwaitingHiderGps: isAwaitingHiderGps ?? this.isAwaitingHiderGps,
        isVetoed: isVetoed ?? this.isVetoed,
        isRandomizedReplaced: isRandomizedReplaced ?? this.isRandomizedReplaced,
        isRandomizedReplacement:
            isRandomizedReplacement ?? this.isRandomizedReplacement,
      );

  @override
  Map<String, dynamic> toJson() => {
        'type': 'measuring',
        'id': id,
        'createdAt': createdAt.toIso8601String(),
        'isActive': isActive,
        'seekerPosition': seekerPosition.toJson(),
        'landmarks': landmarks.map((l) => l.toJson()).toList(),
        if (borderPolygons.isNotEmpty)
          'borderPolygons': borderPolygons
              .map((ring) => ring.map((p) => p.toJson()).toList())
              .toList(),
        if (waterPolylines.isNotEmpty)
          'waterPolylines': waterPolylines
              .map((line) => line.map((p) => p.toJson()).toList())
              .toList(),
        if (seekerElevationMeters != null)
          'seekerElevationMeters': seekerElevationMeters,
        if (elevationGrid != null &&
            elevationGrid!.isValid &&
            seaLevelPolygons.isEmpty)
          'elevationGrid': elevationGrid!.toJson(),
        if (seaLevelPolygons.isNotEmpty)
          'seaLevelPolygons': seaLevelPolygons.map((p) => p.toJson()).toList(),
        'category': category.name,
        'customLabel': customLabel,
        'isCloser': isCloser,
        'notes': notes,
        'answerAvailableAtEpochMs': answerAvailableAtEpochMs,
        'isAwaitingHiderGps': isAwaitingHiderGps,
        ...baseStatusJsonFields,
      };

  factory MeasuringQuestion.fromJson(Map<String, dynamic> json) =>
      MeasuringQuestion(
        id: json['id'] as String,
        createdAt: DateTime.parse(json['createdAt'] as String),
        isActive: json['isActive'] as bool? ?? true,
        seekerPosition:
            GeoPoint.fromJson(json['seekerPosition'] as Map<String, dynamic>),
        landmarks: (json['landmarks'] as List<dynamic>? ?? const [])
            .map((e) => GeoPoint.fromJson(e as Map<String, dynamic>))
            .toList(),
        borderPolygons: (json['borderPolygons'] as List<dynamic>? ?? const [])
            .whereType<List<dynamic>>()
            .map(
              (ring) => ring
                  .whereType<Map<String, dynamic>>()
                  .map(GeoPoint.fromJson)
                  .toList(),
            )
            .where((ring) => ring.length >= 2)
            .toList(),
        waterPolylines: (json['waterPolylines'] as List<dynamic>? ?? const [])
            .whereType<List<dynamic>>()
            .map(
              (line) => line
                  .whereType<Map<String, dynamic>>()
                  .map(GeoPoint.fromJson)
                  .toList(),
            )
            .where((line) => line.length >= 2)
            .toList(),
        seekerElevationMeters:
            (json['seekerElevationMeters'] as num?)?.toDouble(),
        elevationGrid: ElevationGrid.fromJson(
          json['elevationGrid'] as Map<String, dynamic>?,
        ),
        seaLevelPolygons:
            (json['seaLevelPolygons'] as List<dynamic>? ?? const [])
                .whereType<Map<String, dynamic>>()
                .map(GeoPolygon.fromJson)
                .where((p) => p.outer.length >= 3)
                .toList(),
        category: MeasuringCategory.fromNameOrLegacy(
          json['category'] as String?,
        ),
        customLabel: json['customLabel'] as String? ?? '',
        isCloser: json['isCloser'] as bool,
        notes: json['notes'] as String? ?? '',
        answerAvailableAtEpochMs:
            (json['answerAvailableAtEpochMs'] as num?)?.toInt(),
        isAwaitingHiderGps: json['isAwaitingHiderGps'] as bool? ?? false,
        isVetoed: json['isVetoed'] as bool? ?? false,
        isRandomizedReplaced: json['isRandomizedReplaced'] as bool? ?? false,
        isRandomizedReplacement:
            json['isRandomizedReplacement'] as bool? ?? false,
      );
}

/// Matching question: "Is your nearest [category], [district], or [station name length] the same as mine?"
class MatchingQuestion extends TrackedQuestion {
  const MatchingQuestion({
    required super.id,
    required super.createdAt,
    required super.isActive,
    required this.seekerPosition,
    required this.landmarks,
    required this.category,
    required this.isSame,
    this.customLabel = '',
    this.districtName = '',
    this.districtPolygon = const [],
    this.landmarkNames = const [],
    this.isStationNameLength = false,
    this.isCityMatch = false,
    super.notes,
    super.answerAvailableAtEpochMs,
    super.isAwaitingHiderGps,
    super.questionKey,
    super.isVetoed,
    super.isRandomizedReplaced,
    super.isRandomizedReplacement,
  });

  final GeoPoint seekerPosition;
  final List<GeoPoint> landmarks;
  final MeasuringCategory category;
  final String customLabel;
  final String districtName;
  final List<GeoPoint> districtPolygon;
  final List<String> landmarkNames;
  final bool isStationNameLength;
  final bool isCityMatch;

  /// `true` = Yes (same nearest landmark/district/city/station name length as seeker); `false` = No.
  final bool isSame;

  /// Character count of a station name per Jet Lag / lifack.ch rules
  /// (counts all characters in the trimmed name, including spaces and hyphens).
  static int stationNameLength(String name) => name.trim().runes.length;

  bool get isCityBoundaryMatch =>
      isCityMatch &&
      (districtPolygon.length >= 3 || districtName.trim().isNotEmpty);

  bool get isDistrictMatch =>
      !isCityMatch &&
      (districtPolygon.length >= 3 || districtName.trim().isNotEmpty);

  bool get isAdministrativeBoundaryMatch =>
      isDistrictMatch || isCityBoundaryMatch;

  String get categoryDisplay =>
      category == MeasuringCategory.custom && customLabel.trim().isNotEmpty
          ? customLabel.trim()
          : category.label;

  static final Expando<int> _nearestLandmarkIdxCache =
      Expando<int>('matchingNearestLandmarkIdx');

  int? get seekerNearestLandmarkIndex {
    if (landmarks.isEmpty) return null;
    final cached = _nearestLandmarkIdxCache[this];
    if (cached != null) return cached;
    var bestIdx = 0;
    var bestDist = GeoMath.haversineMeters(seekerPosition, landmarks.first);
    for (var i = 1; i < landmarks.length; i++) {
      final d = GeoMath.haversineMeters(seekerPosition, landmarks[i]);
      if (d < bestDist) {
        bestDist = d;
        bestIdx = i;
      }
    }
    try {
      _nearestLandmarkIdxCache[this] = bestIdx;
    } catch (_) {}
    return bestIdx;
  }

  GeoPoint? get seekerNearestLandmark {
    final idx = seekerNearestLandmarkIndex;
    return idx == null ? null : landmarks[idx];
  }

  String? get seekerNearestLandmarkName {
    final idx = seekerNearestLandmarkIndex;
    if (idx == null || idx >= landmarkNames.length) return null;
    return landmarkNames[idx];
  }

  int? get targetStationNameLength {
    if (!isStationNameLength) return null;
    final name = seekerNearestLandmarkName;
    if (name == null) return null;
    return stationNameLength(name);
  }

  @override
  QuestionType get type => QuestionType.matching;

  @override
  GeoPoint get originPosition => seekerPosition;

  @override
  String get title {
    if (isCityBoundaryMatch) {
      final c = districtName.trim();
      return c.isNotEmpty ? 'Matching: City ($c)' : 'Matching: City';
    }
    if (isDistrictMatch) {
      final d = districtName.trim();
      return d.isNotEmpty ? 'Matching: District ($d)' : 'Matching: District';
    }
    if (isStationNameLength) {
      final len = targetStationNameLength;
      return len != null
          ? 'Matching: Station Name Length ($len)'
          : 'Matching: Station Name Length';
    }
    final nearest = seekerNearestLandmarkName?.trim() ?? '';
    return nearest.isNotEmpty
        ? 'Matching: $categoryDisplay ($nearest)'
        : 'Matching: $categoryDisplay';
  }

  @override
  String get answerLabel => isSame ? positiveAnswerLabel : negativeAnswerLabel;

  @override
  String get positiveAnswerLabel => 'SAME';

  @override
  String get negativeAnswerLabel => 'DIFFERENT';

  @override
  bool get currentOutcome => isSame;

  @override
  String get summary {
    if (isCityBoundaryMatch) {
      return 'City${districtName.trim().isNotEmpty ? ' ($districtName)' : ''} -> ${isSame ? 'Same' : 'Different'}';
    }
    if (isDistrictMatch) {
      return 'District${districtName.trim().isNotEmpty ? ' ($districtName)' : ''} -> ${isSame ? 'Same' : 'Different'}';
    }
    if (isStationNameLength) {
      final name = seekerNearestLandmarkName;
      final len = targetStationNameLength;
      final detail = (name != null && len != null)
          ? '$name ($len)'
          : (len != null ? '$len letters' : 'Station Name Length');
      return 'Station Name Length: $detail -> ${isSame ? 'Same' : 'Different'}';
    }
    return 'Nearest $categoryDisplay -> ${isSame ? 'Same' : 'Different'}';
  }

  @override
  String get costKey => (questionKey != null && questionKey!.isNotEmpty)
      ? questionKey!
      : (isCityBoundaryMatch
          ? TrackedQuestion.cityMatchingCostKey()
          : isDistrictMatch
              ? TrackedQuestion.districtMatchingCostKey()
              : isStationNameLength
                  ? TrackedQuestion.stationNameLengthMatchingCostKey()
                  : TrackedQuestion.landmarkMatchingCostKey(category));

  @override
  MatchingQuestion copyWith({
    bool? isActive,
    String? notes,
    bool? positiveOutcome,
    int? answerAvailableAtEpochMs,
    bool clearAnswerWait = false,
    bool? isAwaitingHiderGps,
    bool? isVetoed,
    bool? isRandomizedReplaced,
    bool? isRandomizedReplacement,
  }) =>
      MatchingQuestion(
        id: id,
        createdAt: createdAt,
        isActive: isActive ?? this.isActive,
        seekerPosition: seekerPosition,
        landmarks: landmarks,
        category: category,
        isSame: positiveOutcome ?? isSame,
        customLabel: customLabel,
        districtName: districtName,
        districtPolygon: districtPolygon,
        landmarkNames: landmarkNames,
        isStationNameLength: isStationNameLength,
        isCityMatch: isCityMatch,
        notes: notes ?? this.notes,
        answerAvailableAtEpochMs: clearAnswerWait
            ? null
            : (answerAvailableAtEpochMs ?? this.answerAvailableAtEpochMs),
        isAwaitingHiderGps: isAwaitingHiderGps ?? this.isAwaitingHiderGps,
        questionKey: questionKey,
        isVetoed: isVetoed ?? this.isVetoed,
        isRandomizedReplaced: isRandomizedReplaced ?? this.isRandomizedReplaced,
        isRandomizedReplacement:
            isRandomizedReplacement ?? this.isRandomizedReplacement,
      );

  @override
  Map<String, dynamic> toJson() => {
        'type': 'matching',
        'id': id,
        'createdAt': createdAt.toIso8601String(),
        'isActive': isActive,
        'seekerPosition': seekerPosition.toJson(),
        'landmarks': landmarks.map((l) => l.toJson()).toList(),
        'category': category.name,
        'customLabel': customLabel,
        'districtName': districtName,
        'districtPolygon': districtPolygon.map((p) => p.toJson()).toList(),
        if (landmarkNames.isNotEmpty) 'landmarkNames': landmarkNames,
        if (isStationNameLength) 'isStationNameLength': isStationNameLength,
        if (isCityMatch) 'isCityMatch': true,
        'isSame': isSame,
        'notes': notes,
        'answerAvailableAtEpochMs': answerAvailableAtEpochMs,
        'isAwaitingHiderGps': isAwaitingHiderGps,
        if (questionKey != null) 'questionKey': questionKey,
        ...baseStatusJsonFields,
      };

  factory MatchingQuestion.fromJson(Map<String, dynamic> json) =>
      MatchingQuestion(
        id: json['id'] as String,
        createdAt: DateTime.parse(json['createdAt'] as String),
        isActive: json['isActive'] as bool? ?? true,
        seekerPosition:
            GeoPoint.fromJson(json['seekerPosition'] as Map<String, dynamic>),
        landmarks: (json['landmarks'] as List<dynamic>? ?? const [])
            .map((e) => GeoPoint.fromJson(e as Map<String, dynamic>))
            .toList(),
        category: MeasuringCategory.fromNameOrLegacy(
          json['category'] as String?,
        ),
        customLabel: json['customLabel'] as String? ?? '',
        districtName: json['districtName'] as String? ?? '',
        districtPolygon:
            (json['districtPolygon'] as List<dynamic>? ?? const [])
                .map((e) => GeoPoint.fromJson(e as Map<String, dynamic>))
                .toList(),
        landmarkNames: (json['landmarkNames'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        isStationNameLength: json['isStationNameLength'] as bool? ?? false,
        isCityMatch: json['isCityMatch'] as bool? ?? false,
        isSame: json['isSame'] as bool,
        notes: json['notes'] as String? ?? '',
        answerAvailableAtEpochMs:
            (json['answerAvailableAtEpochMs'] as num?)?.toInt(),
        isAwaitingHiderGps: json['isAwaitingHiderGps'] as bool? ?? false,
        questionKey: json['questionKey'] as String?,
        isVetoed: json['isVetoed'] as bool? ?? false,
        isRandomizedReplaced: json['isRandomizedReplaced'] as bool? ?? false,
        isRandomizedReplacement:
            json['isRandomizedReplacement'] as bool? ?? false,
      );
}

/// Tentacles question: "Of all the [category] within [radiusMeters] of me,
/// which are you closest to? (You must also be within [radiusMeters].)"
///
/// Answer is either the matched place's name or `"Not in range"`.
class TentacleQuestion extends TrackedQuestion {
  const TentacleQuestion({
    required super.id,
    required super.createdAt,
    required super.isActive,
    required this.seekerPosition,
    required this.radiusMeters,
    required this.category,
    required this.candidateLocations,
    required this.candidateNames,
    this.matchedCandidateIndex,
    super.notes,
    super.answerAvailableAtEpochMs,
    super.isAwaitingHiderGps,
    super.questionKey,
    super.isVetoed,
    super.isRandomizedReplaced,
    super.isRandomizedReplacement,
  });

  final GeoPoint seekerPosition;
  final double radiusMeters;
  final TentacleCategory category;

  /// Places of [category] located within [radiusMeters] of [seekerPosition].
  final List<GeoPoint> candidateLocations;
  final List<String> candidateNames;

  /// Index into [candidateLocations]/[candidateNames] when Hider is in range,
  /// or `null` when the answer is `"Not in range"`.
  final int? matchedCandidateIndex;

  bool get isInRange =>
      matchedCandidateIndex != null &&
      matchedCandidateIndex! >= 0 &&
      matchedCandidateIndex! < candidateLocations.length;

  String? get matchedPlaceName =>
      (isInRange && matchedCandidateIndex! < candidateNames.length)
          ? candidateNames[matchedCandidateIndex!]
          : null;

  GeoPoint? get matchedPlaceLocation =>
      isInRange ? candidateLocations[matchedCandidateIndex!] : null;

  @override
  QuestionType get type => QuestionType.tentacles;

  @override
  GeoPoint get originPosition => seekerPosition;

  @override
  String get title =>
      'Tentacles: ${category.label} (${GeoMath.formatMeters(radiusMeters)})';

  @override
  String get answerLabel =>
      isInRange ? (matchedPlaceName ?? 'In range') : negativeAnswerLabel;

  @override
  String get positiveAnswerLabel => matchedPlaceName ?? 'In range';

  @override
  String get negativeAnswerLabel => 'Not in range';

  @override
  bool get currentOutcome => isInRange;

  @override
  String get summary =>
      '${category.label} (${GeoMath.formatMeters(radiusMeters)}) -> $answerLabel';

  @override
  String get costKey => (questionKey != null && questionKey!.isNotEmpty)
      ? questionKey!
      : TrackedQuestion.tentacleCostKey(category);

  @override
  TentacleQuestion copyWith({
    bool? isActive,
    String? notes,
    bool? positiveOutcome,
    int? matchedCandidateIndex,
    bool clearMatchedCandidate = false,
    int? answerAvailableAtEpochMs,
    bool clearAnswerWait = false,
    bool? isAwaitingHiderGps,
    bool? isVetoed,
    bool? isRandomizedReplaced,
    bool? isRandomizedReplacement,
  }) {
    int? nextMatched = this.matchedCandidateIndex;
    if (clearMatchedCandidate) {
      nextMatched = null;
    } else if (matchedCandidateIndex != null) {
      nextMatched = matchedCandidateIndex;
    } else if (positiveOutcome != null) {
      if (!positiveOutcome) {
        nextMatched = null;
      } else if (nextMatched == null && candidateLocations.isNotEmpty) {
        nextMatched = 0;
      }
    }
    return TentacleQuestion(
      id: id,
      createdAt: createdAt,
      isActive: isActive ?? this.isActive,
      seekerPosition: seekerPosition,
      radiusMeters: radiusMeters,
      category: category,
      candidateLocations: candidateLocations,
      candidateNames: candidateNames,
      matchedCandidateIndex: nextMatched,
      notes: notes ?? this.notes,
      answerAvailableAtEpochMs: clearAnswerWait
          ? null
          : (answerAvailableAtEpochMs ?? this.answerAvailableAtEpochMs),
      isAwaitingHiderGps: isAwaitingHiderGps ?? this.isAwaitingHiderGps,
      questionKey: questionKey,
      isVetoed: isVetoed ?? this.isVetoed,
      isRandomizedReplaced: isRandomizedReplaced ?? this.isRandomizedReplaced,
      isRandomizedReplacement:
          isRandomizedReplacement ?? this.isRandomizedReplacement,
    );
  }

  @override
  Map<String, dynamic> toJson() => {
        'type': 'tentacles',
        'id': id,
        'createdAt': createdAt.toIso8601String(),
        'isActive': isActive,
        'seekerPosition': seekerPosition.toJson(),
        'radiusMeters': radiusMeters,
        'category': category.name,
        'candidateLocations':
            candidateLocations.map((l) => l.toJson()).toList(),
        'candidateNames': candidateNames,
        'matchedCandidateIndex': matchedCandidateIndex,
        'notes': notes,
        'answerAvailableAtEpochMs': answerAvailableAtEpochMs,
        'isAwaitingHiderGps': isAwaitingHiderGps,
        if (questionKey != null) 'questionKey': questionKey,
        ...baseStatusJsonFields,
      };

  factory TentacleQuestion.fromJson(Map<String, dynamic> json) =>
      TentacleQuestion(
        id: json['id'] as String,
        createdAt: DateTime.parse(json['createdAt'] as String),
        isActive: json['isActive'] as bool? ?? true,
        seekerPosition:
            GeoPoint.fromJson(json['seekerPosition'] as Map<String, dynamic>),
        radiusMeters: (json['radiusMeters'] as num).toDouble(),
        category: TentacleCategory.values.firstWhere(
          (c) => c.name == json['category'],
          orElse: () => TentacleCategory.museums,
        ),
        candidateLocations:
            (json['candidateLocations'] as List<dynamic>? ?? const [])
                .map((e) => GeoPoint.fromJson(e as Map<String, dynamic>))
                .toList(),
        candidateNames: (json['candidateNames'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        matchedCandidateIndex:
            (json['matchedCandidateIndex'] as num?)?.toInt(),
        notes: json['notes'] as String? ?? '',
        answerAvailableAtEpochMs:
            (json['answerAvailableAtEpochMs'] as num?)?.toInt(),
        isAwaitingHiderGps: json['isAwaitingHiderGps'] as bool? ?? false,
        questionKey: json['questionKey'] as String?,
        isVetoed: json['isVetoed'] as bool? ?? false,
        isRandomizedReplaced: json['isRandomizedReplaced'] as bool? ?? false,
        isRandomizedReplacement:
            json['isRandomizedReplacement'] as bool? ?? false,
      );
}

/// Photo question: "Send me a photo of [category.label]."
///
/// Tracked in-app for timer countdowns, notifications, and question history,
/// while the actual photo is exchanged externally via chat messenger (never
/// answered automatically or used for map elimination).
class PhotoQuestion extends TrackedQuestion {
  const PhotoQuestion({
    required super.id,
    required super.createdAt,
    required super.isActive,
    required this.category,
    this.timeLimitMinutes = 10,
    this.isAnswered = false,
    this.cannotSend = false,
    this.walkDirection,
    this.walkDistanceMeters,
    this.walkDistancePercent,
    this.photoDirection,
    super.notes,
    super.answerAvailableAtEpochMs,
    super.isAwaitingHiderGps = false,
    super.questionKey,
    super.isVetoed,
    super.isRandomizedReplaced,
    super.isRandomizedReplacement,
  });

  final PhotoCategory category;
  final int timeLimitMinutes;

  /// `true` when the Hider marked the photo as answered early; `false` when
  /// still waiting, marked cannot send, or when the timer ran out.
  final bool isAnswered;

  /// `true` when the Hider indicated they cannot send this photo.
  final bool cannotSend;

  /// Rolled movement direction, distance, percentage (10–50%), and camera
  /// direction for [PhotoCategory.randomLocation].
  final CompassDirection? walkDirection;
  final int? walkDistanceMeters;
  final int? walkDistancePercent;
  final CompassDirection? photoDirection;

  bool get hasRandomLocationRoll =>
      walkDirection != null &&
      walkDistanceMeters != null &&
      photoDirection != null;

  /// Computes the target photo GPS coordinate starting from [hidingStation]
  /// along [walkDirection] for [walkDistanceMeters] (for Hider map guidance).
  GeoPoint? randomLocationTargetPoint(GeoPoint? hidingStation) {
    if (hidingStation == null || !hasRandomLocationRoll) return null;
    return GeoMath.destinationPoint(
      hidingStation,
      walkDistanceMeters!.toDouble(),
      walkDirection!.bearingRadians,
    );
  }

  /// Rolls one of 8 compass directions to walk, a random distance in 10 m steps
  /// between 10% and 50% (inclusive) of [hidingZoneRadiusMeters], and one of 8
  /// compass directions to face when taking the photo.
  static ({
    CompassDirection walkDirection,
    int walkDistanceMeters,
    int walkDistancePercent,
    CompassDirection photoDirection,
  }) rollRandomLocation({
    required double hidingZoneRadiusMeters,
    math.Random? random,
  }) {
    final rng = random ?? math.Random();
    final directions = CompassDirection.values;
    final walkDir = directions[rng.nextInt(directions.length)];
    final minMeters = hidingZoneRadiusMeters * 0.10;
    final maxMeters = hidingZoneRadiusMeters * 0.50;
    final minStep = (minMeters / 10.0).ceil();
    final maxStep = (maxMeters / 10.0).floor();
    final int distMeters;
    if (maxStep >= minStep && minStep > 0) {
      final step = minStep + rng.nextInt(maxStep - minStep + 1);
      distMeters = step * 10;
    } else {
      final raw = minMeters + rng.nextDouble() * (maxMeters - minMeters);
      distMeters = ((raw / 10.0).round() * 10).clamp(10, 1000000);
    }
    final pct = hidingZoneRadiusMeters > 0
        ? ((distMeters / hidingZoneRadiusMeters) * 100.0).round().clamp(1, 100)
        : 10;
    final photoDir = directions[rng.nextInt(directions.length)];
    return (
      walkDirection: walkDir,
      walkDistanceMeters: distMeters,
      walkDistancePercent: pct,
      photoDirection: photoDir,
    );
  }

  /// Effective prompt instruction shown to Hiders and Seekers (uses the rolled
  /// directions & distance for [PhotoCategory.randomLocation]).
  String get effectiveSpecification {
    if (hasRandomLocationRoll) {
      final distText = GeoMath.formatMeters(walkDistanceMeters!.toDouble());
      return 'Go ${walkDirection!.label} for $distText and take a photo facing ${photoDirection!.label}.';
    }
    return category.specification;
  }

  @override
  QuestionType get type => QuestionType.photo;

  @override
  String get title => 'Photo: ${category.label}';

  @override
  String get answerLabel => isWaitingForAnswer
      ? 'Waiting for photo in chat'
      : (isAnswered
          ? positiveAnswerLabel
          : (cannotSend ? 'Cannot send photo' : negativeAnswerLabel));

  @override
  String get positiveAnswerLabel => 'SENT';

  @override
  String get negativeAnswerLabel => 'Time ran out';

  @override
  bool get currentOutcome => isAnswered;

  @override
  String get summary {
    if (hasRandomLocationRoll) {
      final distText = GeoMath.formatMeters(walkDistanceMeters!.toDouble());
      return 'Go ${walkDirection!.shortLabel} $distText, photo ${photoDirection!.shortLabel} ($timeLimitMinutes min)';
    }
    return '${category.label} ($timeLimitMinutes min)';
  }

  @override
  String get costKey => (questionKey != null && questionKey!.isNotEmpty)
      ? questionKey!
      : TrackedQuestion.photoCostKey(category);

  @override
  PhotoQuestion copyWith({
    bool? isActive,
    String? notes,
    bool? positiveOutcome,
    bool? cannotSend,
    int? answerAvailableAtEpochMs,
    bool clearAnswerWait = false,
    bool? isAwaitingHiderGps,
    bool? isVetoed,
    bool? isRandomizedReplaced,
    bool? isRandomizedReplacement,
  }) =>
      PhotoQuestion(
        id: id,
        createdAt: createdAt,
        isActive: isActive ?? this.isActive,
        category: category,
        timeLimitMinutes: timeLimitMinutes,
        isAnswered: cannotSend == true ? false : (positiveOutcome ?? isAnswered),
        cannotSend: cannotSend ?? (positiveOutcome == true ? false : this.cannotSend),
        walkDirection: walkDirection,
        walkDistanceMeters: walkDistanceMeters,
        walkDistancePercent: walkDistancePercent,
        photoDirection: photoDirection,
        notes: notes ?? this.notes,
        answerAvailableAtEpochMs: clearAnswerWait
            ? null
            : (answerAvailableAtEpochMs ?? this.answerAvailableAtEpochMs),
        isAwaitingHiderGps: false,
        questionKey: questionKey,
        isVetoed: isVetoed ?? this.isVetoed,
        isRandomizedReplaced: isRandomizedReplaced ?? this.isRandomizedReplaced,
        isRandomizedReplacement:
            isRandomizedReplacement ?? this.isRandomizedReplacement,
      );

  @override
  Map<String, dynamic> toJson() => {
        'type': 'photo',
        'id': id,
        'createdAt': createdAt.toIso8601String(),
        'isActive': isActive,
        'category': category.name,
        'timeLimitMinutes': timeLimitMinutes,
        'isAnswered': isAnswered,
        if (cannotSend) 'cannotSend': true,
        if (walkDirection != null) 'walkDirection': walkDirection!.name,
        if (walkDistanceMeters != null) 'walkDistanceMeters': walkDistanceMeters,
        if (walkDistancePercent != null)
          'walkDistancePercent': walkDistancePercent,
        if (photoDirection != null) 'photoDirection': photoDirection!.name,
        'notes': notes,
        'answerAvailableAtEpochMs': answerAvailableAtEpochMs,
        'isAwaitingHiderGps': false,
        if (questionKey != null) 'questionKey': questionKey,
        ...baseStatusJsonFields,
      };

  static CompassDirection? _parseCompassDirection(Object? raw) {
    if (raw is! String) return null;
    for (final dir in CompassDirection.values) {
      if (dir.name == raw) return dir;
    }
    return null;
  }

  factory PhotoQuestion.fromJson(Map<String, dynamic> json) => PhotoQuestion(
        id: json['id'] as String,
        createdAt: DateTime.parse(json['createdAt'] as String),
        isActive: json['isActive'] as bool? ?? true,
        category: PhotoCategory.values.firstWhere(
          (c) => c.name == json['category'],
          orElse: () => PhotoCategory.aTree,
        ),
        timeLimitMinutes: (json['timeLimitMinutes'] as num?)?.toInt() ?? 10,
        isAnswered: json['isAnswered'] as bool? ?? false,
        cannotSend: json['cannotSend'] as bool? ?? false,
        walkDirection: _parseCompassDirection(json['walkDirection']),
        walkDistanceMeters: (json['walkDistanceMeters'] as num?)?.toInt(),
        walkDistancePercent: (json['walkDistancePercent'] as num?)?.toInt(),
        photoDirection: _parseCompassDirection(json['photoDirection']),
        notes: json['notes'] as String? ?? '',
        answerAvailableAtEpochMs:
            (json['answerAvailableAtEpochMs'] as num?)?.toInt(),
        isAwaitingHiderGps: false,
        questionKey: json['questionKey'] as String?,
        isVetoed: json['isVetoed'] as bool? ?? false,
        isRandomizedReplaced: json['isRandomizedReplaced'] as bool? ?? false,
        isRandomizedReplacement:
            json['isRandomizedReplacement'] as bool? ?? false,
      );
}
