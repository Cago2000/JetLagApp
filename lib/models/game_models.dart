import 'dart:math' as math;

import 'geo_models.dart';
import 'lobby_models.dart';
import 'question_models.dart';
import 'station_models.dart';

export 'lobby_models.dart' show PlayerRole, LobbyPlayer;

/// High-level lifecycle stage of a Jet Lag game.
enum GamePhase {
  setup('Setup'),
  lobby('Lobby'),
  hiding('Hiding Period'),
  selectingZone('Selecting Zone'),
  playing('Playing'),
  endingRound('Round Over'),
  gameOver('Game Over');

  const GamePhase(this.label);
  final String label;
}

/// App-wide appearance mode selectable in Settings.
enum AppThemeMode {
  jetLag('JetLag'),
  light('Light Mode'),
  dark('Dark Mode');

  const AppThemeMode(this.label);
  final String label;
}

enum DeckCardType {
  timeBonus('Time Bonus'),
  powerup('Powerup'),
  curse('Curse');

  const DeckCardType(this.label);
  final String label;
}

class HiderCard {
  const HiderCard({
    required this.id,
    required this.name,
    required this.type,
    required this.description,
    this.castingCost,
    this.bonusMinutes = 0,
    this.durationMinutes,
    this.expiresAtEpochMs,
    this.isInHand = true,
    this.isPlayed = false,
    this.blocksQuestions = false,
    this.clearedByRole,
    this.clearedAtEpochMs,
  });

  final String id;
  final String name;
  final DeckCardType type;
  final String description;
  final String? castingCost;
  final int bonusMinutes;
  final int? durationMinutes;
  final int? expiresAtEpochMs;
  final bool isInHand;
  final bool isPlayed;
  final bool blocksQuestions;
  final String? clearedByRole;
  final int? clearedAtEpochMs;

  /// Whether this active curse has a running auto-expiry countdown timer.
  bool get hasTimer =>
      type == DeckCardType.curse && !isPlayed && expiresAtEpochMs != null;

  /// Remaining countdown seconds until automatic expiration (0 when expired).
  int remainingSeconds([DateTime? now]) {
    if (expiresAtEpochMs == null || isPlayed) return 0;
    final currentMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final diffMs = expiresAtEpochMs! - currentMs;
    if (diffMs <= 0) return 0;
    return (diffMs / 1000).ceil();
  }

  /// Whether this active timed curse's countdown has reached zero.
  bool isExpired([DateTime? now]) =>
      hasTimer &&
      (now ?? DateTime.now()).millisecondsSinceEpoch >= expiresAtEpochMs!;

  /// Whether this curse was cleared automatically by its timer expiring.
  bool get wasAutoExpired => clearedByRole == 'timer';

  /// Returns `true` when [text] describes a curse that forbids asking
  /// questions until the curse is cleared.
  static bool descriptionBlocksQuestions(String text) {
    final lower = text.toLowerCase();
    if (lower.contains('before asking') ||
        lower.contains('before they can ask') ||
        lower.contains('or ask another question') ||
        lower.contains('cannot ask another question') ||
        lower.contains("can't ask another question") ||
        lower.contains('cant ask another question') ||
        lower.contains('unable to ask') ||
        lower.contains('may not ask') ||
        lower.contains('must not ask') ||
        lower.contains('blocked from asking') ||
        lower.contains('no questions')) {
      return true;
    }
    // Partial or situational restrictions (e.g. banning 3 specific questions or
    // banning questions only while on transit) do not block all questions.
    if (lower.contains('cannot ask those') ||
        lower.contains('cannot ask questions when') ||
        lower.contains('cannot ask questions while')) {
      return false;
    }
    return lower.contains('cannot ask') ||
        lower.contains("can't ask") ||
        lower.contains('cant ask');
  }

  /// Whether this curse prevents Seekers from asking questions while active.
  bool get effectiveBlocksQuestions =>
      type == DeckCardType.curse &&
      (blocksQuestions || descriptionBlocksQuestions(description));

  HiderCard copyWith({
    String? description,
    String? castingCost,
    int? durationMinutes,
    int? expiresAtEpochMs,
    bool clearExpiresAt = false,
    bool? isInHand,
    bool? isPlayed,
    bool? blocksQuestions,
    String? clearedByRole,
    int? clearedAtEpochMs,
  }) =>
      HiderCard(
        id: id,
        name: name,
        type: type,
        description: description ?? this.description,
        castingCost: castingCost ?? this.castingCost,
        bonusMinutes: bonusMinutes,
        durationMinutes: durationMinutes ?? this.durationMinutes,
        expiresAtEpochMs: clearExpiresAt
            ? null
            : (expiresAtEpochMs ?? this.expiresAtEpochMs),
        isInHand: isInHand ?? this.isInHand,
        isPlayed: isPlayed ?? this.isPlayed,
        blocksQuestions: blocksQuestions ?? this.blocksQuestions,
        clearedByRole: clearedByRole ?? this.clearedByRole,
        clearedAtEpochMs: clearedAtEpochMs ?? this.clearedAtEpochMs,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'type': type.name,
        'description': description,
        if (castingCost != null && castingCost!.trim().isNotEmpty)
          'castingCost': castingCost,
        'bonusMinutes': bonusMinutes,
        if (durationMinutes != null && durationMinutes! > 0)
          'durationMinutes': durationMinutes,
        if (expiresAtEpochMs != null) 'expiresAtEpochMs': expiresAtEpochMs,
        'isInHand': isInHand,
        'isPlayed': isPlayed,
        if (blocksQuestions) 'blocksQuestions': true,
        if (clearedByRole != null) 'clearedByRole': clearedByRole,
        if (clearedAtEpochMs != null) 'clearedAtEpochMs': clearedAtEpochMs,
      };

  factory HiderCard.fromJson(Map<String, dynamic> json) => HiderCard(
        id: json['id'] as String,
        name: json['name'] as String,
        type: DeckCardType.values.firstWhere(
          (t) => t.name == json['type'],
          orElse: () => DeckCardType.powerup,
        ),
        description: json['description'] as String? ?? '',
        castingCost: json['castingCost'] as String?,
        bonusMinutes: json['bonusMinutes'] as int? ?? 0,
        durationMinutes: (json['durationMinutes'] as num?)?.toInt(),
        expiresAtEpochMs: (json['expiresAtEpochMs'] as num?)?.toInt(),
        isInHand: json['isInHand'] as bool? ?? true,
        isPlayed: json['isPlayed'] as bool? ?? false,
        blocksQuestions: json['blocksQuestions'] as bool? ?? false,
        clearedByRole: json['clearedByRole'] as String?,
        clearedAtEpochMs: json['clearedAtEpochMs'] as int?,
      );
}

class CountdownTimerState {
  const CountdownTimerState({
    required this.totalSeconds,
    required this.remainingSeconds,
    required this.isRunning,
    this.lastStartedAtEpochMs,
  });

  final int totalSeconds;
  final int remainingSeconds;
  final bool isRunning;
  final int? lastStartedAtEpochMs;

  int effectiveRemainingSeconds([DateTime? now]) {
    if (!isRunning || lastStartedAtEpochMs == null) return remainingSeconds;
    final currentMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final elapsedSeconds = ((currentMs - lastStartedAtEpochMs!) / 1000).floor();
    return (remainingSeconds - elapsedSeconds).clamp(0, totalSeconds);
  }

  CountdownTimerState copyWith({
    int? totalSeconds,
    int? remainingSeconds,
    bool? isRunning,
    int? lastStartedAtEpochMs,
    bool clearStart = false,
  }) =>
      CountdownTimerState(
        totalSeconds: totalSeconds ?? this.totalSeconds,
        remainingSeconds: remainingSeconds ?? this.remainingSeconds,
        isRunning: isRunning ?? this.isRunning,
        lastStartedAtEpochMs: clearStart
            ? null
            : (lastStartedAtEpochMs ?? this.lastStartedAtEpochMs),
      );

  Map<String, dynamic> toJson() => {
        'totalSeconds': totalSeconds,
        'remainingSeconds': remainingSeconds,
        'isRunning': isRunning,
        'lastStartedAtEpochMs': lastStartedAtEpochMs,
      };

  factory CountdownTimerState.fromJson(Map<String, dynamic> json) =>
      CountdownTimerState(
        totalSeconds: json['totalSeconds'] as int? ?? 1800,
        remainingSeconds: json['remainingSeconds'] as int? ?? 1800,
        isRunning: json['isRunning'] as bool? ?? false,
        lastStartedAtEpochMs: json['lastStartedAtEpochMs'] as int?,
      );
}

class JetLagGame {
  const JetLagGame({
    required this.id,
    required this.name,
    required this.updatedAt,
    required this.size,
    required this.role,
    required this.gameAreaPoints,
    required this.questions,
    required this.hidingTimer,
    required this.questionTimer,
    required this.runElapsedSeconds,
    required this.runTimerRunning,
    required this.cards,
    this.runLastStartedAtEpochMs,
    this.hidingStation,
    this.endgameStation,
    this.endgameBeforeQuestionIds = const {},
    this.stationSourceMode = StationSourceMode.api,
    this.apiStations = const [],
    this.customStations = const [],
    this.showStationsOnMap = true,
    this.showStationHidingZones = false,
    this.showRailsOnMap = false,
    this.stationsFetchedAt,
    this.isSetupComplete = false,
    this.phase = GamePhase.setup,
    this.roundNumber = 1,
    this.selectedRegions = const [],
    this.cities = const [],
    this.districts = const [],
    this.waterFeatures = const [],
    this.railTracks = const [],
    this.elevationGrid,
    this.cachedLandmarks = const {},
      this.lobby = const GameLobbyState(),
    this.customHidingPeriodMinutes = 60,
    this.customHidingZoneRadiusMeters = 500,
    this.disabledQuestionKeys = const {},
    this.customQuestionCosts = const {},
    this.expertModeEnabled = false,
    this.undoQuestionHistory = const [],
    this.redoQuestionHistory = const [],
    this.undoCardHistory = const [],
    this.redoCardHistory = const [],
    this.roundHistory = const [],
    this.vetoTokens = 0,
    this.randomizeTokens = 0,
  });

  final String id;
  final String name;
  final DateTime updatedAt;
  final GameSize size;
  final int customHidingPeriodMinutes;
  final double customHidingZoneRadiusMeters;
  final Set<String> disabledQuestionKeys;
  final Map<String, QuestionCostOverride> customQuestionCosts;
  final bool expertModeEnabled;
  final PlayerRole role;
  final List<GeoPoint> gameAreaPoints;
  final List<TrackedQuestion> questions;
  final List<List<TrackedQuestion>> undoQuestionHistory;
  final List<List<TrackedQuestion>> redoQuestionHistory;
  final List<List<HiderCard>> undoCardHistory;
  final List<List<HiderCard>> redoCardHistory;
  final List<RoundRecord> roundHistory;
  final int vetoTokens;
  final int randomizeTokens;
  final CountdownTimerState hidingTimer;
  final CountdownTimerState questionTimer;
  final int runElapsedSeconds;
  final bool runTimerRunning;
  final int? runLastStartedAtEpochMs;
  final List<HiderCard> cards;
  final GeoPoint? hidingStation;
  final GeoPoint? endgameStation;
  final Set<String> endgameBeforeQuestionIds;
  final StationSourceMode stationSourceMode;
  final List<TrainStation> apiStations;
  final List<TrainStation> customStations;
  final bool showStationsOnMap;
  final bool showStationHidingZones;
  final bool showRailsOnMap;
  final DateTime? stationsFetchedAt;
  final bool isSetupComplete;
  final GamePhase phase;
  final int roundNumber;
  final List<SelectedRegion> selectedRegions;
  final List<DistrictBoundary> cities;
  final List<DistrictBoundary> districts;
  final List<WaterFeature> waterFeatures;
  final List<RailTrack> railTracks;
  final ElevationGrid? elevationGrid;
  final Map<String, List<LandmarkPin>> cachedLandmarks;
  final GameLobbyState lobby;

  int get effectiveHidingPeriodMinutes => size == GameSize.custom
      ? (customHidingPeriodMinutes < 1 ? 1 : customHidingPeriodMinutes)
      : size.hidingPeriodMinutes;

  double get effectiveHidingZoneRadiusMeters => size == GameSize.custom
      ? (customHidingZoneRadiusMeters < 50 ? 50 : customHidingZoneRadiusMeters)
      : size.hidingZoneRadiusMeters;

  int effectiveBaseDrawCount(QuestionType type) {
    if (size != GameSize.custom) return type.baseDrawCount;
    final custom = customQuestionCosts[type.name];
    if (custom == null) return type.baseDrawCount;
    return custom.drawCount.clamp(1, 50);
  }

  int effectiveBaseKeepCount(QuestionType type) {
    final draw = effectiveBaseDrawCount(type);
    if (size != GameSize.custom) return type.baseKeepCount;
    final custom = customQuestionCosts[type.name];
    if (custom == null) return type.baseKeepCount;
    return custom.keepCount.clamp(0, draw);
  }

  String effectiveCardDrawRule(QuestionType type, {int multiplier = 1}) {
    final m = multiplier < 1 ? 1 : multiplier;
    return 'Draw ${effectiveBaseDrawCount(type) * m}, Keep ${effectiveBaseKeepCount(type) * m}';
  }

  static final Expando<List<SelectedRegion>> _effectiveCityRegionsCache =
      Expando<List<SelectedRegion>>('effectiveCityRegions');
  static final Expando<List<List<GeoPoint>>> _effectiveRegionPolygonsCache =
      Expando<List<List<GeoPoint>>>('effectiveRegionPolygons');

  static GeoPoint _ringCentroid(List<GeoPoint> ring) {
    var sumLat = 0.0;
    var sumLng = 0.0;
    for (final p in ring) {
      sumLat += p.latitude;
      sumLng += p.longitude;
    }
    return GeoPoint(sumLat / ring.length, sumLng / ring.length);
  }

  static bool _isPointInRing(GeoPoint point, List<GeoPoint> ring) {
    if (ring.length < 3) return false;
    var inside = false;
    final x = point.longitude;
    final y = point.latitude;
    for (var i = 0, j = ring.length - 1; i < ring.length; j = i++) {
      final xi = ring[i].longitude;
      final yi = ring[i].latitude;
      final xj = ring[j].longitude;
      final yj = ring[j].latitude;
      final intersect = ((yi > y) != (yj > y)) &&
          (x <
              (xj - xi) * (y - yi) / ((yj - yi) == 0 ? 1e-12 : (yj - yi)) +
                  xi);
      if (intersect) inside = !inside;
    }
    return inside;
  }

  /// Resolves the active play region into constituent city regions whenever an
  /// aggregate non-city region (such as Ruhrgebiet) has 2+ constituent cities
  /// loaded in [cities]. Single cities and manually selected multiple cities
  /// remain intact; mixed selections expand only aggregate regions.
  List<SelectedRegion> get effectiveCityRegions {
    final cached = _effectiveCityRegionsCache[this];
    if (cached != null) return cached;
    if (selectedRegions.isEmpty) {
      _effectiveCityRegionsCache[this] = const [];
      return const [];
    }
    final validCities = [
      for (final c in cities)
        if (c.points.length >= 3) c,
    ];
    if (validCities.length < 2) {
      final result = List<SelectedRegion>.unmodifiable(selectedRegions);
      _effectiveCityRegionsCache[this] = result;
      return result;
    }
    final expanded = <SelectedRegion>[];
    final seenIds = <String>{};
    for (final r in selectedRegions) {
      if (r.isCityPlace || r.points.length < 3) {
        if (seenIds.add(r.id)) expanded.add(r);
        continue;
      }
      final inside = <DistrictBoundary>[];
      for (final c in validCities) {
        if (_isPointInRing(_ringCentroid(c.points), r.points)) {
          inside.add(c);
        }
      }
      if (inside.length >= 2) {
        for (final c in inside) {
          if (seenIds.add(c.id)) {
            expanded.add(
              SelectedRegion(
                id: c.id,
                name: c.name,
                placeType: 'city',
                points: c.points,
              ),
            );
          }
        }
      } else {
        if (seenIds.add(r.id)) expanded.add(r);
      }
    }
    final result = List<SelectedRegion>.unmodifiable(
      expanded.isNotEmpty ? expanded : selectedRegions,
    );
    _effectiveCityRegionsCache[this] = result;
    return result;
  }

  /// `true` when only a single city boundary is selected (so `Matching -> City`
  /// is not meaningful and stays hidden from Custom Questions & Question sheet).
  bool get isSingleCityRegion =>
      effectiveCityRegions.length == 1 &&
      effectiveCityRegions.first.isCityPlace;

  /// `true` when the active play region can support the `Matching -> City`
  /// question (multiple cities or an aggregate non-city region).
  bool get supportsCityMatchingQuestion => !isSingleCityRegion;

  bool isCatalogItemAvailableForRegion(QuestionCatalogItem item) =>
      supportsCityMatchingQuestion ||
      item.key != TrackedQuestion.cityMatchingCostKey();

  List<QuestionCatalogItem> get availableCatalogItems => [
        for (final item in QuestionCatalog.items)
          if (isCatalogItemAvailableForRegion(item)) item,
      ];

  List<QuestionCatalogItem> availableCatalogItemsForType(QuestionType type) =>
      [
        for (final item in QuestionCatalog.itemsForType(type))
          if (isCatalogItemAvailableForRegion(item)) item,
      ];

  bool isQuestionKeyEnabled(String key) {
    if (!supportsCityMatchingQuestion &&
        key == TrackedQuestion.cityMatchingCostKey()) {
      return false;
    }
    return QuestionCatalog.isKeyEnabledForSize(
      key,
      size,
      disabledKeys: disabledQuestionKeys,
    );
  }

  List<double> get enabledRadarPresetsMeters => [
        for (final d in QuestionCatalog.allRadarDistancesMeters)
          if (isQuestionKeyEnabled(TrackedQuestion.radarCostKey(d))) d,
      ];

  bool get isCustomRadarEnabled =>
      isQuestionKeyEnabled(TrackedQuestion.customRadarCostKey);

  List<double> get enabledThermometerPresetsMeters => [
        for (final d in QuestionCatalog.allThermometerDistancesMeters)
          if (isQuestionKeyEnabled(TrackedQuestion.thermometerCostKey(d))) d,
      ];

  List<MeasuringCategory> get enabledMeasuringCategories => [
        for (final c in MeasuringCategory.values)
          if (c != MeasuringCategory.custom &&
              isQuestionKeyEnabled(TrackedQuestion.measuringCostKey(c)))
            c,
      ];

  bool hasDataForMeasuringCategory(MeasuringCategory category) =>
      switch (category) {
        MeasuringCategory.railStation => activeStations.isNotEmpty ||
            landmarksForCategory(MeasuringCategory.railStation).isNotEmpty,
        MeasuringCategory.border => hasGameArea,
        MeasuringCategory.coastlineOrWater => waterFeatures.isNotEmpty,
        MeasuringCategory.seaLevel => hasElevationGrid,
        _ => landmarksForCategory(category).isNotEmpty,
      };

  List<MeasuringCategory> get availableMeasuringCategories => [
        for (final c in enabledMeasuringCategories)
          if (hasDataForMeasuringCategory(c)) c,
      ];

  List<MeasuringCategory> get enabledMatchingLandmarkCategories => [
        for (final c in QuestionCatalog.matchingLandmarkCategories)
          if (isQuestionKeyEnabled(TrackedQuestion.landmarkMatchingCostKey(c)))
            c,
      ];

  bool hasDataForMatchingLandmarkCategory(MeasuringCategory category) =>
      category == MeasuringCategory.railStation
          ? (activeStations.length >= 2 ||
              landmarksForCategory(category).length >= 2)
          : landmarksForCategory(category).length >= 2;

  List<MeasuringCategory> get availableMatchingLandmarkCategories => [
        for (final c in enabledMatchingLandmarkCategories)
          if (hasDataForMatchingLandmarkCategory(c)) c,
      ];

  bool get isDistrictMatchingEnabled =>
      isQuestionKeyEnabled(TrackedQuestion.districtMatchingCostKey());

  bool get hasDistrictMatchingData =>
      isDistrictMatchingEnabled && districts.length >= 2;

  /// Constituent city boundaries for City matching and `[City]-[District]` pin labels.
  /// Prefers Overpass-loaded cities inside regions; falls back to multiple city
  /// boundaries when the user added 2+ city regions directly in Step 2.
  List<DistrictBoundary> get effectiveCitiesForMatching {
    if (cities.length >= 2) return cities;
    final cityRegions = [
      for (final r in selectedRegions)
        if (r.isCityPlace && r.points.length >= 3)
          DistrictBoundary(id: r.id, name: r.name, points: r.points),
    ];
    if (cityRegions.length >= 2) return cityRegions;
    if (cities.isNotEmpty && selectedRegions.any((r) => !r.isCityPlace)) {
      return cities;
    }
    return const [];
  }

  bool get isCityMatchingEnabled =>
      isQuestionKeyEnabled(TrackedQuestion.cityMatchingCostKey());

  bool get hasCityMatchingData =>
      isCityMatchingEnabled && effectiveCitiesForMatching.length >= 2;

  bool get isCommercialAirportMatchingEnabled => isQuestionKeyEnabled(
        TrackedQuestion.landmarkMatchingCostKey(
          MeasuringCategory.commercialAirport,
        ),
      );

  bool get hasCommercialAirportMatchingData =>
      isCommercialAirportMatchingEnabled &&
      landmarksForCategory(MeasuringCategory.commercialAirport).length >= 2;

  bool get isStationNameLengthMatchingEnabled =>
      isQuestionKeyEnabled(TrackedQuestion.stationNameLengthMatchingCostKey());

  bool get hasStationNameLengthMatchingData =>
      isStationNameLengthMatchingEnabled &&
      {
        for (final s in activeStations)
          MatchingQuestion.stationNameLength(s.name),
      }.length >=
          2;

  List<TentacleCategory> get enabledTentacleCategories => [
        for (final c in TentacleCategory.values)
          if (isQuestionKeyEnabled(TrackedQuestion.tentacleCostKey(c))) c,
      ];

  List<TentacleCategory> get availableTentacleCategories => [
        for (final c in enabledTentacleCategories)
          if (landmarksForCategory(c.landmarkCategory).isNotEmpty) c,
      ];

  List<PhotoCategory> get enabledPhotoCategories => [
        for (final c in PhotoCategory.values)
          if (isQuestionKeyEnabled(TrackedQuestion.photoCostKey(c))) c,
      ];

  /// Photo response time limit per lifack.ch rules: 10 min (Small/Medium/Custom), 20 min (Large).
  int get effectivePhotoTimeLimitMinutes => size == GameSize.large ? 20 : 10;

  bool hasAnyEnabledQuestion(QuestionType type) =>
      availableCatalogItemsForType(type)
          .any((item) => isQuestionKeyEnabled(item.key));

  int get enabledQuestionCount => availableCatalogItems
      .where((item) => isQuestionKeyEnabled(item.key))
      .length;

  List<LandmarkPin> landmarksForCategory(MeasuringCategory category) {
    final direct = cachedLandmarks[category.name];
    if (direct != null && direct.isNotEmpty) return direct;
    if (category == MeasuringCategory.zoo) {
      return cachedLandmarks['zooOrThemePark'] ?? const [];
    }
    return const [];
  }

  List<List<GeoPoint>> get allWaterPolylines => [
        for (final wf in waterFeatures) ...wf.polylines,
      ];

  bool get hasElevationGrid => elevationGrid != null && elevationGrid!.isValid;

  factory JetLagGame.createDefault({
    required String id,
    String name = 'New Hide & Seek Game',
    GameSize size = GameSize.medium,
    int customHidingPeriodMinutes = 60,
    double customHidingZoneRadiusMeters = 500,
  }) {
    final safeCustomMinutes =
        customHidingPeriodMinutes < 1 ? 1 : customHidingPeriodMinutes;
    final safeCustomRadius =
        customHidingZoneRadiusMeters < 50 ? 50.0 : customHidingZoneRadiusMeters;
    final effectiveMinutes = size == GameSize.custom
        ? safeCustomMinutes
        : size.hidingPeriodMinutes;
    final hidingSeconds = effectiveMinutes * 60;
    return JetLagGame(
      id: id,
      name: name,
      updatedAt: DateTime.now(),
      size: size,
      customHidingPeriodMinutes: safeCustomMinutes,
      customHidingZoneRadiusMeters: safeCustomRadius,
      role: PlayerRole.seeker,
      gameAreaPoints: const [],
      questions: const [],
      hidingTimer: CountdownTimerState(
        totalSeconds: hidingSeconds,
        remainingSeconds: hidingSeconds,
        isRunning: false,
      ),
      questionTimer: const CountdownTimerState(
        totalSeconds: 300,
        remainingSeconds: 300,
        isRunning: false,
      ),
      runElapsedSeconds: 0,
      runTimerRunning: false,
      cards: const [],
    );
  }

  int effectiveRunElapsedSeconds([DateTime? now]) {
    final base = runElapsedSeconds < 0 ? 0 : runElapsedSeconds;
    if (!runTimerRunning || runLastStartedAtEpochMs == null) return base;
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final delta = ((nowMs - runLastStartedAtEpochMs!) / 1000).floor();
    return delta > 0 ? base + delta : base;
  }

  static String formatRoundDuration(
    int totalSeconds, {
    bool alwaysIncludeHours = false,
  }) {
    final clamped = totalSeconds < 0 ? 0 : totalSeconds;
    final hours = clamped ~/ 3600;
    final mins = (clamped % 3600) ~/ 60;
    final secs = clamped % 60;
    final hStr = hours.toString().padLeft(2, '0');
    final mStr = mins.toString().padLeft(2, '0');
    final sStr = secs.toString().padLeft(2, '0');
    if (alwaysIncludeHours || hours > 0) {
      return '${alwaysIncludeHours ? hStr : '$hours'}:$mStr:$sStr';
    }
    return '$mStr:$sStr';
  }

  int get totalBonusMinutes => cards
      .where((c) => c.type == DeckCardType.timeBonus && c.isInHand)
      .fold(0, (sum, c) => sum + c.bonusMinutes);

  List<HiderCard> get activeCurses => cards
      .where((c) => c.type == DeckCardType.curse && !c.isPlayed)
      .toList();

  List<HiderCard> get clearedCurses {
    final cleared = cards
        .where((c) => c.type == DeckCardType.curse && c.isPlayed)
        .toList();
    cleared.sort(
      (a, b) => (b.clearedAtEpochMs ?? 0).compareTo(a.clearedAtEpochMs ?? 0),
    );
    return cleared;
  }

  bool get hasQuestionBlockingCurse =>
      activeCurses.any((c) => c.effectiveBlocksQuestions);

  List<TrainStation> get activeStations => switch (stationSourceMode) {
        StationSourceMode.api => apiStations,
        StationSourceMode.custom => customStations,
        StationSourceMode.both => [...apiStations, ...customStations],
      };

  bool get hasRailTracks => railTracks.isNotEmpty;

  bool get hasHeavyRailTracks =>
      railTracks.any((t) => t.category == RailTrackCategory.heavyRail);

  bool get hasLightRailTracks =>
      railTracks.any((t) => t.category == RailTrackCategory.lightRail);

  /// Public-transit rail polylines to draw on the map.
  ///
  /// Trams and light-rail tracks are only displayed when subway/light-rail
  /// stations are included in the game (never when only heavy rail stations are
  /// loaded).
  List<RailTrack> get visibleRailTracks {
    if (!showRailsOnMap || railTracks.isEmpty) return const [];
    final hasLightRailStations =
        apiStations.any((s) => s.isSubwayOrLightRail);
    final hasHeavyRailStations =
        apiStations.any((s) => !s.isSubwayOrLightRail);
    if (hasHeavyRailStations && !hasLightRailStations) {
      return [
        for (final t in railTracks)
          if (t.category == RailTrackCategory.heavyRail) t,
      ];
    }
    return railTracks;
  }

  /// All outer polygon rings that form the active play region.
  /// When an aggregate region (e.g. Ruhrgebiet) has constituent city polygons
  /// loaded in [cities], uses those constituent city polygons instead of a
  /// single outer region polygon.
  List<List<GeoPoint>> get effectiveRegionPolygons {
    final cached = _effectiveRegionPolygonsCache[this];
    if (cached != null) return cached;
    final cityRegions = effectiveCityRegions;
    final List<List<GeoPoint>> result;
    if (cityRegions.isNotEmpty) {
      result = List<List<GeoPoint>>.unmodifiable(
        cityRegions
            .where((r) => r.points.length >= 3)
            .map((r) => r.points),
      );
    } else if (gameAreaPoints.length >= 3) {
      result = List<List<GeoPoint>>.unmodifiable([gameAreaPoints]);
    } else {
      result = const [];
    }
    _effectiveRegionPolygonsCache[this] = result;
    return result;
  }

  bool get hasGameArea => effectiveRegionPolygons.isNotEmpty;

  List<GeoPoint> get allRegionBoundaryPoints => [
        for (final poly in effectiveRegionPolygons) ...poly,
      ];

  JetLagGame copyWith({
    String? id,
    String? name,
    DateTime? updatedAt,
    GameSize? size,
    int? customHidingPeriodMinutes,
    double? customHidingZoneRadiusMeters,
    Set<String>? disabledQuestionKeys,
    Map<String, QuestionCostOverride>? customQuestionCosts,
    bool? expertModeEnabled,
    PlayerRole? role,
    List<GeoPoint>? gameAreaPoints,
    List<TrackedQuestion>? questions,
    List<List<TrackedQuestion>>? undoQuestionHistory,
    List<List<TrackedQuestion>>? redoQuestionHistory,
    List<List<HiderCard>>? undoCardHistory,
    List<List<HiderCard>>? redoCardHistory,
    List<RoundRecord>? roundHistory,
    int? vetoTokens,
    int? randomizeTokens,
    CountdownTimerState? hidingTimer,
    CountdownTimerState? questionTimer,
    int? runElapsedSeconds,
    bool? runTimerRunning,
    int? runLastStartedAtEpochMs,
    bool clearRunStart = false,
    List<HiderCard>? cards,
    GeoPoint? hidingStation,
    bool clearHidingStation = false,
    GeoPoint? endgameStation,
    bool clearEndgame = false,
    Set<String>? endgameBeforeQuestionIds,
    StationSourceMode? stationSourceMode,
    List<TrainStation>? apiStations,
    List<TrainStation>? customStations,
    bool? showStationsOnMap,
    bool? showStationHidingZones,
    bool? showRailsOnMap,
    DateTime? stationsFetchedAt,
    bool clearStationsFetchedAt = false,
    bool? isSetupComplete,
    GamePhase? phase,
    int? roundNumber,
    List<SelectedRegion>? selectedRegions,
    List<DistrictBoundary>? cities,
    List<DistrictBoundary>? districts,
    List<WaterFeature>? waterFeatures,
    List<RailTrack>? railTracks,
    ElevationGrid? elevationGrid,
    bool clearElevationGrid = false,
    Map<String, List<LandmarkPin>>? cachedLandmarks,
    GameLobbyState? lobby,
  }) =>
      JetLagGame(
        id: id ?? this.id,
        name: name ?? this.name,
        updatedAt: updatedAt ?? this.updatedAt,
        size: size ?? this.size,
        customHidingPeriodMinutes:
            customHidingPeriodMinutes ?? this.customHidingPeriodMinutes,
        customHidingZoneRadiusMeters:
            customHidingZoneRadiusMeters ?? this.customHidingZoneRadiusMeters,
        disabledQuestionKeys: disabledQuestionKeys ?? this.disabledQuestionKeys,
        customQuestionCosts: customQuestionCosts ?? this.customQuestionCosts,
        expertModeEnabled: expertModeEnabled ?? this.expertModeEnabled,
        role: role ?? this.role,
        gameAreaPoints: gameAreaPoints ?? this.gameAreaPoints,
        questions: questions ?? this.questions,
        undoQuestionHistory: undoQuestionHistory ?? this.undoQuestionHistory,
        redoQuestionHistory: redoQuestionHistory ?? this.redoQuestionHistory,
        undoCardHistory: undoCardHistory ?? this.undoCardHistory,
        redoCardHistory: redoCardHistory ?? this.redoCardHistory,
        roundHistory: roundHistory ?? this.roundHistory,
        vetoTokens: vetoTokens ?? this.vetoTokens,
        randomizeTokens: randomizeTokens ?? this.randomizeTokens,
        hidingTimer: hidingTimer ?? this.hidingTimer,
        questionTimer: questionTimer ?? this.questionTimer,
        runElapsedSeconds: runElapsedSeconds ?? this.runElapsedSeconds,
        runTimerRunning: runTimerRunning ?? this.runTimerRunning,
        runLastStartedAtEpochMs: clearRunStart
            ? null
            : (runLastStartedAtEpochMs ?? this.runLastStartedAtEpochMs),
        cards: cards ?? this.cards,
        hidingStation: clearHidingStation
            ? null
            : (hidingStation ?? this.hidingStation),
        endgameStation:
            clearEndgame ? null : (endgameStation ?? this.endgameStation),
        endgameBeforeQuestionIds:
            endgameBeforeQuestionIds ?? this.endgameBeforeQuestionIds,
        stationSourceMode: stationSourceMode ?? this.stationSourceMode,
        apiStations: apiStations ?? this.apiStations,
        customStations: customStations ?? this.customStations,
        showStationsOnMap: showStationsOnMap ?? this.showStationsOnMap,
        showStationHidingZones:
            showStationHidingZones ?? this.showStationHidingZones,
        showRailsOnMap: showRailsOnMap ?? this.showRailsOnMap,
        stationsFetchedAt: clearStationsFetchedAt
            ? null
            : (stationsFetchedAt ?? this.stationsFetchedAt),
        isSetupComplete: isSetupComplete ?? this.isSetupComplete,
        phase: phase ?? this.phase,
        roundNumber: roundNumber ?? this.roundNumber,
        selectedRegions: selectedRegions ?? this.selectedRegions,
        cities: cities ?? this.cities,
        districts: districts ?? this.districts,
        waterFeatures: waterFeatures ?? this.waterFeatures,
        railTracks: railTracks ?? this.railTracks,
        elevationGrid: clearElevationGrid
            ? null
            : (elevationGrid ?? this.elevationGrid),
        cachedLandmarks: cachedLandmarks ?? this.cachedLandmarks,
        lobby: lobby ?? this.lobby,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'updatedAt': updatedAt.toIso8601String(),
        'size': size.name,
        'customHidingPeriodMinutes': customHidingPeriodMinutes,
        'customHidingZoneRadiusMeters': customHidingZoneRadiusMeters,
        if (disabledQuestionKeys.isNotEmpty)
          'disabledQuestionKeys': disabledQuestionKeys.toList(),
        if (customQuestionCosts.isNotEmpty)
          'customQuestionCosts': customQuestionCosts.map(
            (k, v) => MapEntry(k, v.toJson()),
          ),
        if (expertModeEnabled) 'expertModeEnabled': true,
        'role': role.name,
        'gameAreaPoints': gameAreaPoints.map((p) => p.toJson()).toList(),
        'questions': questions.map((q) => q.toJson()).toList(),
        if (undoQuestionHistory.isNotEmpty)
          'undoQuestionHistory': undoQuestionHistory
              .map((snap) => snap.map((q) => q.toJson()).toList())
              .toList(),
        if (redoQuestionHistory.isNotEmpty)
          'redoQuestionHistory': redoQuestionHistory
              .map((snap) => snap.map((q) => q.toJson()).toList())
              .toList(),
        if (undoCardHistory.isNotEmpty)
          'undoCardHistory': undoCardHistory
              .map((snap) => snap.map((c) => c.toJson()).toList())
              .toList(),
        if (redoCardHistory.isNotEmpty)
          'redoCardHistory': redoCardHistory
              .map((snap) => snap.map((c) => c.toJson()).toList())
              .toList(),
        if (roundHistory.isNotEmpty)
          'roundHistory': roundHistory.map((r) => r.toJson()).toList(),
        if (vetoTokens > 0) 'vetoTokens': vetoTokens,
        if (randomizeTokens > 0) 'randomizeTokens': randomizeTokens,
        'hidingTimer': hidingTimer.toJson(),
        'questionTimer': questionTimer.toJson(),
        'runElapsedSeconds': runElapsedSeconds,
        'runTimerRunning': runTimerRunning,
        'runLastStartedAtEpochMs': runLastStartedAtEpochMs,
        'cards': cards.map((c) => c.toJson()).toList(),
        'hidingStation': hidingStation?.toJson(),
        if (endgameStation != null) 'endgameStation': endgameStation!.toJson(),
        if (endgameBeforeQuestionIds.isNotEmpty)
          'endgameBeforeQuestionIds': endgameBeforeQuestionIds.toList(),
        'stationSourceMode': stationSourceMode.name,
        'apiStations': apiStations.map((s) => s.toJson()).toList(),
        'customStations': customStations.map((s) => s.toJson()).toList(),
        'showStationsOnMap': showStationsOnMap,
        'showStationHidingZones': showStationHidingZones,
        if (showRailsOnMap) 'showRailsOnMap': true,
        'stationsFetchedAt': stationsFetchedAt?.toIso8601String(),
        'isSetupComplete': isSetupComplete,
        'phase': phase.name,
        'roundNumber': roundNumber,
        'selectedRegions': selectedRegions.map((r) => r.toJson()).toList(),
        if (cities.isNotEmpty)
          'cities': cities.map((c) => c.toJson()).toList(),
        'districts': districts.map((d) => d.toJson()).toList(),
        if (waterFeatures.isNotEmpty)
          'waterFeatures': waterFeatures.map((w) => w.toJson()).toList(),
        if (railTracks.isNotEmpty)
          'railTracks': railTracks.map((t) => t.toJson()).toList(),
        if (elevationGrid != null && elevationGrid!.isValid)
          'elevationGrid': elevationGrid!.toJson(),
        'cachedLandmarks': cachedLandmarks.map(
          (k, list) => MapEntry(k, list.map((p) => p.toJson()).toList()),
        ),
        'lobby': lobby.toJson(),
      };

  factory JetLagGame.fromJson(Map<String, dynamic> json) {
    final areaPoints = (json['gameAreaPoints'] as List<dynamic>? ?? const [])
        .map((e) => GeoPoint.fromJson(e as Map<String, dynamic>))
        .toList();
    final regions = (json['selectedRegions'] as List<dynamic>? ?? const [])
        .map((e) => SelectedRegion.fromJson(e as Map<String, dynamic>))
        .toList();
    final rawCachedLandmarks =
        json['cachedLandmarks'] as Map<String, dynamic>? ?? const {};
    final parsedLandmarks = <String, List<LandmarkPin>>{
      for (final entry in rawCachedLandmarks.entries)
        if (entry.value is List<dynamic>)
          entry.key: (entry.value as List<dynamic>)
              .map((e) => LandmarkPin.fromJson(e as Map<String, dynamic>))
              .toList(),
    };
    final setupComplete = json['isSetupComplete'] as bool? ??
        (areaPoints.length >= 3 || regions.isNotEmpty);
    final rawPhase = json['phase'] as String?;
    final parsedPhase = rawPhase != null
        ? GamePhase.values.firstWhere(
            (p) => p.name == rawPhase,
            orElse: () => setupComplete ? GamePhase.playing : GamePhase.setup,
          )
        : (setupComplete ? GamePhase.playing : GamePhase.setup);
    final rawRound = json['roundNumber'] as int? ?? 1;
    return JetLagGame(
      id: json['id'] as String,
      name: json['name'] as String,
      updatedAt: DateTime.parse(json['updatedAt'] as String),
      size: GameSize.values.firstWhere(
        (s) => s.name == json['size'],
        orElse: () => GameSize.medium,
      ),
      customHidingPeriodMinutes:
          ((json['customHidingPeriodMinutes'] as num?)?.toInt() ?? 60)
              .clamp(1, 10080),
      customHidingZoneRadiusMeters:
          ((json['customHidingZoneRadiusMeters'] as num?)?.toDouble() ?? 500.0)
              .clamp(50.0, 50000.0),
      disabledQuestionKeys:
          (json['disabledQuestionKeys'] as List<dynamic>? ?? const [])
              .map((e) => e.toString())
              .toSet(),
      customQuestionCosts: _parseCustomQuestionCosts(
        json['customQuestionCosts'],
      ),
      expertModeEnabled: json['expertModeEnabled'] as bool? ?? false,
      role: PlayerRole.values.firstWhere(
        (r) => r.name == json['role'],
        orElse: () => PlayerRole.seeker,
      ),
      gameAreaPoints: areaPoints,
      questions: (json['questions'] as List<dynamic>? ?? const [])
          .map((e) => TrackedQuestion.fromJson(e as Map<String, dynamic>))
          .toList(),
      undoQuestionHistory: _parseQuestionHistory(json['undoQuestionHistory']),
      redoQuestionHistory: _parseQuestionHistory(json['redoQuestionHistory']),
      undoCardHistory: _parseCardHistory(json['undoCardHistory']),
      redoCardHistory: _parseCardHistory(json['redoCardHistory']),
      roundHistory: (json['roundHistory'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(RoundRecord.fromJson)
          .toList(),
      vetoTokens: ((json['vetoTokens'] as num?)?.toInt() ?? 0).clamp(0, 99),
      randomizeTokens:
          ((json['randomizeTokens'] as num?)?.toInt() ?? 0).clamp(0, 99),
      hidingTimer: json['hidingTimer'] != null
          ? CountdownTimerState.fromJson(
              json['hidingTimer'] as Map<String, dynamic>,
            )
          : const CountdownTimerState(
              totalSeconds: 3600,
              remainingSeconds: 3600,
              isRunning: false,
            ),
      questionTimer: json['questionTimer'] != null
          ? CountdownTimerState.fromJson(
              json['questionTimer'] as Map<String, dynamic>,
            )
          : const CountdownTimerState(
              totalSeconds: 300,
              remainingSeconds: 300,
              isRunning: false,
            ),
      runElapsedSeconds: json['runElapsedSeconds'] as int? ?? 0,
      runTimerRunning: json['runTimerRunning'] as bool? ?? false,
      runLastStartedAtEpochMs: json['runLastStartedAtEpochMs'] as int?,
      cards: (json['cards'] as List<dynamic>? ?? const [])
          .map((e) => HiderCard.fromJson(e as Map<String, dynamic>))
          .toList(),
      hidingStation: json['hidingStation'] != null
          ? GeoPoint.fromJson(json['hidingStation'] as Map<String, dynamic>)
          : null,
      endgameStation: json['endgameStation'] != null
          ? GeoPoint.fromJson(json['endgameStation'] as Map<String, dynamic>)
          : null,
      endgameBeforeQuestionIds:
          (json['endgameBeforeQuestionIds'] as List<dynamic>? ?? const [])
              .map((e) => e.toString())
              .toSet(),
      stationSourceMode: StationSourceMode.values.firstWhere(
        (m) => m.name == json['stationSourceMode'],
        orElse: () => StationSourceMode.api,
      ),
      apiStations: (json['apiStations'] as List<dynamic>? ?? const [])
          .map((e) => TrainStation.fromJson(e as Map<String, dynamic>))
          .toList(),
      customStations: (json['customStations'] as List<dynamic>? ?? const [])
          .map((e) => TrainStation.fromJson(e as Map<String, dynamic>))
          .toList(),
      showStationsOnMap: json['showStationsOnMap'] as bool? ?? true,
      showStationHidingZones: json['showStationHidingZones'] as bool? ?? false,
      showRailsOnMap: json['showRailsOnMap'] as bool? ?? false,
      stationsFetchedAt: json['stationsFetchedAt'] != null
          ? DateTime.tryParse(json['stationsFetchedAt'] as String)
          : null,
      isSetupComplete: setupComplete,
      phase: parsedPhase,
      roundNumber: rawRound < 1 ? 1 : rawRound,
      selectedRegions: regions,
      cities: (json['cities'] as List<dynamic>? ?? const [])
          .map((e) => DistrictBoundary.fromJson(e as Map<String, dynamic>))
          .toList(),
      districts: (json['districts'] as List<dynamic>? ?? const [])
          .map((e) => DistrictBoundary.fromJson(e as Map<String, dynamic>))
          .toList(),
      waterFeatures: (json['waterFeatures'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(WaterFeature.fromJson)
          .where((w) => w.polylines.isNotEmpty)
          .toList(),
      railTracks: (json['railTracks'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(RailTrack.fromJson)
          .where((t) => t.points.length >= 2)
          .toList(),
      elevationGrid: ElevationGrid.fromJson(
        json['elevationGrid'] as Map<String, dynamic>?,
      ),
      cachedLandmarks: parsedLandmarks,
      lobby: json['lobby'] != null
          ? GameLobbyState.fromJson(json['lobby'] as Map<String, dynamic>)
          : const GameLobbyState(),
    );
  }
  static List<List<TrackedQuestion>> _parseQuestionHistory(dynamic raw) {
    if (raw is! List<dynamic>) return const [];
    return [
      for (final snap in raw)
        if (snap is List<dynamic>)
          [
            for (final item in snap)
              if (item is Map<String, dynamic>) TrackedQuestion.fromJson(item),
          ],
    ];
  }

  static List<List<HiderCard>> _parseCardHistory(dynamic raw) {
    if (raw is! List<dynamic>) return const [];
    return [
      for (final snap in raw)
        if (snap is List<dynamic>)
          [
            for (final item in snap)
              if (item is Map<String, dynamic>) HiderCard.fromJson(item),
          ],
    ];
  }

  static Map<String, QuestionCostOverride> _parseCustomQuestionCosts(
    dynamic raw,
  ) {
    if (raw is! Map<String, dynamic>) return const {};
    return {
      for (final entry in raw.entries)
        if (entry.value is Map<String, dynamic>)
          entry.key: QuestionCostOverride.fromJson(
            entry.value as Map<String, dynamic>,
          ),
    };
  }
}

/// Completed round summary recording the Hider team and round duration.
class RoundRecord {
  const RoundRecord({
    required this.roundNumber,
    required this.hiderTeamNames,
    required this.durationSeconds,
  });

  final int roundNumber;
  final List<String> hiderTeamNames;
  final int durationSeconds;

  Map<String, dynamic> toJson() => {
        'roundNumber': roundNumber,
        'hiderTeamNames': hiderTeamNames,
        'durationSeconds': durationSeconds,
      };

  factory RoundRecord.fromJson(Map<String, dynamic> json) => RoundRecord(
        roundNumber:
            ((json['roundNumber'] as num?)?.toInt() ?? 1).clamp(1, 999),
        hiderTeamNames: (json['hiderTeamNames'] as List<dynamic>? ?? const [])
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList(),
        durationSeconds: math.max(
          0,
          (json['durationSeconds'] as num?)?.toInt() ?? 0,
        ),
      );
}

/// Catalog of standard cards inspired by Jet Lag: Hide & Seek / lifack.ch.
class CardCatalog {
  /// Active-duration timers (in minutes) per game size for curses that afflict
  /// Seekers for a fixed duration and automatically expire when time runs out.
  static const Map<String, ({int small, int medium, int large})>
      timedCurseDurationsMinutes = {
    'curse_gambler': (small: 20, medium: 40, large: 60),
    'curse_jammed_door': (small: 30, medium: 60, large: 180),
    'curse_right_turn': (small: 20, medium: 40, large: 60),
  };

  /// Returns the Small/Medium/Large duration tiers (in minutes) for a timed
  /// catalog curse, or `null` if [curseId] is not a timed curse.
  static ({int small, int medium, int large})? durationTiersForCurse(
    String curseId,
  ) =>
      timedCurseDurationsMinutes[curseId];

  /// Returns the concrete timer duration in minutes for [curseId] under [size],
  /// or `null` when untimed or when [size] is [GameSize.custom].
  static int? durationMinutesForCurse(String curseId, GameSize size) {
    final tiers = timedCurseDurationsMinutes[curseId];
    if (tiers == null) return null;
    return switch (size) {
      GameSize.small => tiers.small,
      GameSize.medium => tiers.medium,
      GameSize.large => tiers.large,
      GameSize.custom => null,
    };
  }

  /// Formats a duration in minutes concisely (e.g. `20m`, `1h`, `3h`, `1h 30m`).
  static String formatDurationMinutes(int minutes) {
    if (minutes <= 0) return '0m';
    if (minutes % 60 == 0) return '${minutes ~/ 60}h';
    if (minutes > 60) {
      return '${minutes ~/ 60}h ${minutes % 60}m';
    }
    return '${minutes}m';
  }

  /// Formats remaining countdown seconds as `MM:SS` or `H:MM:SS`.
  static String formatCountdownSeconds(int totalSeconds) {
    final clamped = totalSeconds < 0 ? 0 : totalSeconds;
    final hours = clamped ~/ 3600;
    final minutes = (clamped % 3600) ~/ 60;
    final seconds = clamped % 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
  }

  static List<HiderCard> get curses =>
      templates.where((c) => c.type == DeckCardType.curse).toList();

  /// Returns all 24 curses adapted to [size] (resolving Small/Medium/Large
  /// tier values into single metric values, while keeping S/M/L options for
  /// [GameSize.custom]).
  static List<HiderCard> cursesForSize(GameSize size) => [
        for (final c in curses) resolveForGameSize(c, size),
      ];

  static final RegExp _tierPattern = RegExp(
    r'S:\s*([^/|)]+?)\s*/\s*M:\s*([^/|)]+?)\s*/\s*L:\s*([^/|)]+?)(?=\s*(?:\)|$|[.,;]|(?:\s+[a-zA-Z])))',
  );

  /// Replaces inline `(S: a / M: b / L: c)` tier brackets in [card] with the
  /// concrete tier for [size] when [size] is Small, Medium, or Large, and
  /// attaches the matching timer duration for timed curses.
  static HiderCard resolveForGameSize(HiderCard card, GameSize size) {
    if (size == GameSize.custom) return card;
    final tierIndex = switch (size) {
      GameSize.small => 1,
      GameSize.medium => 2,
      GameSize.large => 3,
      GameSize.custom => 0,
    };

    String resolveText(String input) {
      var out = input.replaceAllMapped(
        RegExp(
          r'\(S:\s*([^/)]+?)\s*/\s*M:\s*([^/)]+?)\s*/\s*L:\s*([^/)]+?)\)',
        ),
        (m) => m.group(tierIndex)!.trim(),
      );
      out = out.replaceAllMapped(
        _tierPattern,
        (m) => m.group(tierIndex)!.trim(),
      );
      return out
          .replaceAll('1 losses', '1 loss')
          .replaceAll('1 hours', '1 hour')
          .replaceAll('1 minutes', '1 minute');
    }

    final resolvedDuration =
        card.durationMinutes ?? durationMinutesForCurse(card.id, size);
    return card.copyWith(
      description: resolveText(card.description),
      castingCost:
          card.castingCost == null ? null : resolveText(card.castingCost!),
      durationMinutes: resolvedDuration,
    );
  }

  static const List<HiderCard> templates = [
    HiderCard(
      id: 'bonus_2',
      name: '+2 Min Time Bonus',
      type: DeckCardType.timeBonus,
      description: 'Adds 2 minutes (Small) / 3 min (Med) / 5 min (Large) to your final hiding time.',
      bonusMinutes: 2,
    ),
    HiderCard(
      id: 'bonus_4',
      name: '+4 Min Time Bonus',
      type: DeckCardType.timeBonus,
      description: 'Adds 4 minutes to your final hiding time if kept in hand when caught.',
      bonusMinutes: 4,
    ),
    HiderCard(
      id: 'bonus_8',
      name: '+8 Min Time Bonus',
      type: DeckCardType.timeBonus,
      description: 'Adds 8 minutes to your final hiding time if kept in hand when caught.',
      bonusMinutes: 8,
    ),
    HiderCard(
      id: 'bonus_12',
      name: '+12 Min Time Bonus',
      type: DeckCardType.timeBonus,
      description: 'Adds 12 minutes to your final hiding time if kept in hand when caught.',
      bonusMinutes: 12,
    ),
    HiderCard(
      id: 'veto',
      name: 'Veto Question',
      type: DeckCardType.powerup,
      description: 'Cancel the current question without answering. Seekers do not get a refund.',
    ),
    HiderCard(
      id: 'randomize',
      name: 'Randomize Question',
      type: DeckCardType.powerup,
      description: 'Force the seekers to ask a randomly chosen question from the same category.',
    ),
    HiderCard(
      id: 'duplicate',
      name: 'Duplicate Card',
      type: DeckCardType.powerup,
      description: 'Duplicate another card currently in your hand.',
    ),
    HiderCard(
      id: 'move',
      name: 'Move',
      type: DeckCardType.powerup,
      description: 'Establish a new hiding zone within a fresh travel window.',
    ),
    // -------------------------------------------------------------------------
    // All 24 Curses from lifack.ch/cards/ (Metric units)
    // -------------------------------------------------------------------------
    HiderCard(
      id: 'curse_ransom',
      name: 'Curse of the Ransom Note',
      type: DeckCardType.curse,
      description:
          'The next question that the seekers ask must be composed of words and letters cut out of any printed material. The question must be coherent and include at least 5 words.',
      castingCost: 'Spell out "ransom note" as a ransom note (without using this card).',
    ),
    HiderCard(
      id: 'curse_bird',
      name: 'Curse of the Bird Guide',
      type: DeckCardType.curse,
      description:
          'You have one chance to film a bird for as long as possible, up to (S: 5 / M: 10 / L: 15) minutes straight. If at any point the bird leaves the frame, your timer stops. The seekers must then film a bird for the same amount of time or longer before asking another question.',
      castingCost: 'Film a bird.',
      blocksQuestions: true,
    ),
    HiderCard(
      id: 'curse_bridge_troll',
      name: 'Curse of the Bridge Troll',
      type: DeckCardType.curse,
      description: 'The seekers must ask their next question from under a bridge.',
      castingCost: 'Seekers must be at least (S: 1.6 km / M: 8 km / L: 48 km) from you.',
      blocksQuestions: true,
    ),
    HiderCard(
      id: 'curse_cairn',
      name: 'Curse of the Cairn',
      type: DeckCardType.curse,
      description:
          'You have one attempt to stack as many rocks on top of each other as you can in a freestanding tower. Each rock may only touch one other rock, and once added it may not be removed. Before adding another rock, the tower must stand for at least 5 seconds. Once any rock other than the base touches the ground, tell the seekers how high it last stood for 5 seconds. They must build a rock tower of the same height under the same rules before asking another question (restarting if it falls). Rocks must be found in nature and dispersed afterward.',
      castingCost: 'Build a rock tower.',
      blocksQuestions: true,
    ),
    HiderCard(
      id: 'curse_distant_cuisine',
      name: 'Curse of the Distant Cuisine',
      type: DeckCardType.curse,
      description:
          'Find a restaurant within your zone that explicitly serves food from a specific foreign country. The seekers must visit a restaurant serving food from a country that is an equal or greater distance away before asking another question.',
      castingCost: 'You must be at the restaurant.',
      blocksQuestions: true,
    ),
    HiderCard(
      id: 'curse_drained_brain',
      name: 'Curse of the Drained Brain',
      type: DeckCardType.curse,
      description:
          'Choose three questions in different categories. The seekers cannot ask those questions for the rest of your run.',
      castingCost: 'Discard your hand.',
    ),
    HiderCard(
      id: 'curse_egg_partner',
      name: 'Curse of the Egg Partner',
      type: DeckCardType.curse,
      description:
          'The seekers must acquire an egg before asking another question. This egg is treated as an official team member of the seekers. If the egg is abandoned or cracked before the end of your run, you are awarded an extra (S: 30 / M: 45 / L: 60) minutes. Cannot be played during the endgame.',
      castingCost: 'Discard two cards.',
      blocksQuestions: true,
    ),
    HiderCard(
      id: 'curse_endless_tumble',
      name: 'Curse of the Endless Tumble',
      type: DeckCardType.curse,
      description:
          'Seekers must roll a die at least 30 meters and have it land on a 5 or a 6 before they can ask another question. The die must roll the full 30 meters unaided using only the initial throw and gravity. If the seekers accidentally hit someone with the die, you are awarded a (S: 10 / M: 20 / L: 30)-minute bonus.',
      castingCost: "Roll a die. If it's a 5 or a 6, this card has no effect.",
      blocksQuestions: true,
    ),
    HiderCard(
      id: 'curse_gambler',
      name: "Curse of the Gambler's Feet",
      type: DeckCardType.curse,
      description:
          'For the next (S: 20 / M: 40 / L: 60) minutes, seekers must roll a die before they take any steps in any direction. They may take that many steps before rolling again.',
      castingCost: "Roll a die. If it's an even number, this curse has no effect.",
    ),
    HiderCard(
      id: 'curse_hangman',
      name: 'Curse of the Hidden Hangman',
      type: DeckCardType.curse,
      description:
          'Before asking another question or boarding another form of transportation, seekers must beat the hider in a game of hangman. The hider chooses a 5-letter word (ends on correct guess or 7 wrong letters: head, body, two arms, two legs, hat) and must reply within 30 seconds. Seekers cannot challenge again for 10 minutes after a loss. After (S: 1 / M: 2 / L: 3) losses, seekers wait 10 more minutes and the curse is cleared.',
      castingCost: 'Discard 2 cards.',
      blocksQuestions: true,
    ),
    HiderCard(
      id: 'curse_impressionable_consumer',
      name: 'Curse of the Impressionable Consumer',
      type: DeckCardType.curse,
      description:
          "Seekers must enter and gain admission (if applicable) to a location or buy a product that they saw an advertisement for before asking another question. The advertisement must be found out in the world, not on a seeker's device, and must be at least 30 meters from the product or location itself.",
      castingCost: "The seekers' next question is free.",
      blocksQuestions: true,
    ),
    HiderCard(
      id: 'curse_jammed_door',
      name: 'Curse of the Jammed Door',
      type: DeckCardType.curse,
      description:
          'For the next (S: 30 minutes / M: 1 hour / L: 3 hours), whenever the seekers want to pass through a doorway into a building, business, train, or other vehicle, they must first roll 2 dice. If they do not roll a 7 or higher, they cannot enter that space (including through other doorways). Any given doorway can be re-attempted after (S: 5 / M: 10 / L: 15) minutes.',
      castingCost: 'Discard two cards.',
    ),
    HiderCard(
      id: 'curse_labyrinth',
      name: 'Curse of the Labyrinth',
      type: DeckCardType.curse,
      description:
          'Spend up to (S: 10 / M: 20 / L: 30) minutes drawing a solvable maze and send a photo of it to the seekers. You cannot use the internet to research maze designs. The seekers must solve the maze before asking another question.',
      castingCost: 'Draw a maze.',
      blocksQuestions: true,
    ),
    HiderCard(
      id: 'curse_lemon_phylactery',
      name: 'Curse of the Lemon Phylactery',
      type: DeckCardType.curse,
      description:
          'Before asking another question, the seekers must each find a lemon and affix it to the outermost layer of their clothes or skin. If at any point one of these lemons is no longer touching a seeker, you are awarded an extra (S: 30 / M: 45 / L: 60) minutes. Cannot be played during the endgame.',
      castingCost: 'Discard a powerup.',
      blocksQuestions: true,
    ),
    HiderCard(
      id: 'curse_luxury_car',
      name: 'Curse of the Luxury Car',
      type: DeckCardType.curse,
      description:
          'Take a photo of a car. The seekers must take a photo of a more expensive car before asking another question.',
      castingCost: 'A photo of a car.',
      blocksQuestions: true,
    ),
    HiderCard(
      id: 'curse_mediocre_travel_agent',
      name: 'Curse of the Mediocre Travel Agent',
      type: DeckCardType.curse,
      description:
          "Choose any publicly-accessible place within (S: 400 meters / M: 400 meters / L: 800 meters) of the seekers' current location (they cannot currently be on transit). They must go there and spend at least (S: 5 / M: 5 / L: 10) minutes there before asking another question, send at least 3 vacation photos, and bring you a souvenir. If the souvenir is lost before delivery, you are awarded an extra (S: 30 / M: 45 / L: 60) minutes.",
      castingCost: 'Their vacation destination must be further from you than their current location.',
      blocksQuestions: true,
    ),
    HiderCard(
      id: 'curse_chalice',
      name: 'Curse of the Overflowing Chalice',
      type: DeckCardType.curse,
      description:
          'For the next three questions, you may draw (not keep) an additional card when drawing from the hider deck.',
      castingCost: 'Discard a card.',
    ),
    HiderCard(
      id: 'curse_right_turn',
      name: 'Curse of the Right Turn',
      type: DeckCardType.curse,
      description:
          'For the next (S: 20 / M: 40 / L: 60) minutes, the seekers can only turn right at any street intersection. If they reach a dead end where they cannot continue forward or turn right for another 300 meters, they may do a full 180. A right turn is any road veering to the right of the seekers.',
      castingCost: 'Discard a card.',
    ),
    HiderCard(
      id: 'curse_spotty_memory',
      name: 'Curse of Spotty Memory',
      type: DeckCardType.curse,
      description:
          'For the rest of your run, one random category of questions is disabled at all times. Roll a die when played to disable a category; it remains disabled until the next question is asked, then roll again to choose a new category (the same category can repeat).',
      castingCost: 'Discard a time bonus.',
    ),
    HiderCard(
      id: 'curse_unguided_tourist',
      name: 'Curse of the Unguided Tourist',
      type: DeckCardType.curse,
      description:
          'Send the seekers an unzoomed Google Street View image from a street within 150 meters of where they are now (parallel to the horizon, including at least one human-built structure other than a road). Without using the internet for research, they must find it in real life and send a verification photo before they can use transportation or ask another question.',
      castingCost: 'Seekers must be outside.',
      blocksQuestions: true,
    ),
    HiderCard(
      id: 'curse_uturn',
      name: 'Curse of the U-Turn',
      type: DeckCardType.curse,
      description:
          'The seekers must disembark their current mode of transportation at the next station (as long as that station is serviced by another form of transit in the next (S: 30 minutes / M: 30 minutes / L: 1 hour)).',
      castingCost: 'Seekers must be heading the wrong way (their next station is further from you than they are).',
    ),
    HiderCard(
      id: 'curse_urban_explorer',
      name: 'Curse of the Urban Explorer',
      type: DeckCardType.curse,
      description:
          'For the rest of your run, seekers cannot ask questions when they are on transit or in a transit station.',
      castingCost: 'Discard 2 cards.',
    ),
    HiderCard(
      id: 'curse_water_weight',
      name: 'Curse of Water Weight',
      type: DeckCardType.curse,
      description:
          'The seekers must acquire and carry at least 2 liters of liquid per seeker for the rest of your run. They cannot ask another question until they have acquired the liquid (may be distributed between seekers as they see fit). If lost or abandoned afterward, the hider is awarded a (S: 30 / M: 30 / L: 60)-minute bonus.',
      castingCost: 'Seekers must be within 300 meters of a body of water.',
      blocksQuestions: true,
    ),
    HiderCard(
      id: 'curse_zoologist',
      name: 'Curse of the Zoologist',
      type: DeckCardType.curse,
      description:
          'Take a photo of a wild fish, bird, mammal, reptile, amphibian, or bug. The seekers must take a picture of a wild animal in the same category before asking another question.',
      castingCost: 'A photo of an animal.',
      blocksQuestions: true,
    ),
  ];
}
