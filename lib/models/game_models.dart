import 'dart:math' as math;

import 'geo_models.dart';
import 'lobby_models.dart';
import 'question_models.dart';
import 'station_models.dart';

export 'card_catalog.dart';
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

/// Global GPS tracking and sharing mode selectable in Settings.
enum GpsTrackingMode {
  off('Off'),
  whileUsingApp('Only while using app'),
  background('Background GPS');

  const GpsTrackingMode(this.label);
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
  JetLagGame({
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
    this.showStationHidingZones = true,
    this.showRailsOnMap = true,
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
    int? customHidingPeriodMinutes,
    double? customHidingZoneRadiusMeters,
    Set<String>? disabledQuestionKeys,
    this.customQuestionCosts = const {},
    this.expertModeEnabled = false,
    this.undoQuestionHistory = const [],
    this.redoQuestionHistory = const [],
    this.undoCardHistory = const [],
    this.redoCardHistory = const [],
    this.roundHistory = const [],
    this.vetoTokens = 0,
    this.randomizeTokens = 0,
  })  : customHidingPeriodMinutes =
            customHidingPeriodMinutes ?? size.hidingPeriodMinutes,
        customHidingZoneRadiusMeters =
            customHidingZoneRadiusMeters ?? size.hidingZoneRadiusMeters,
        disabledQuestionKeys = disabledQuestionKeys ??
            QuestionCatalog.disabledKeysForPreset(size);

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

  int get effectiveHidingPeriodMinutes =>
      customHidingPeriodMinutes < 1 ? 1 : customHidingPeriodMinutes;

  double get effectiveHidingZoneRadiusMeters =>
      customHidingZoneRadiusMeters < 50 ? 50 : customHidingZoneRadiusMeters;

  int effectiveBaseDrawCount(QuestionType type) {
    final custom = customQuestionCosts[type.name];
    if (custom == null) return type.baseDrawCount;
    return custom.drawCount.clamp(1, 50);
  }

  int effectiveBaseKeepCount(QuestionType type) {
    final draw = effectiveBaseDrawCount(type);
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
  static final Expando<List<TrainStation>> _activeStationsCache =
      Expando<List<TrainStation>>('activeStations');
  static final Expando<List<RailTrack>> _visibleRailTracksCache =
      Expando<List<RailTrack>>('visibleRailTracks');

  static GeoPoint _ringCentroid(List<GeoPoint> ring) =>
      GeoMath.ringCentroid(ring);

  static bool _isPointInRing(GeoPoint point, List<GeoPoint> ring) =>
      GeoMath.isPointInRing(point, ring);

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
    return !disabledQuestionKeys.contains(key);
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
    int? customHidingPeriodMinutes,
    double? customHidingZoneRadiusMeters,
    Set<String>? disabledQuestionKeys,
  }) {
    final safeMinutes =
        (customHidingPeriodMinutes ?? size.hidingPeriodMinutes).clamp(1, 10080);
    final safeRadius =
        (customHidingZoneRadiusMeters ?? size.hidingZoneRadiusMeters)
            .clamp(50.0, 50000.0);
    final hidingSeconds = safeMinutes * 60;
    return JetLagGame(
      id: id,
      name: name,
      updatedAt: DateTime.now(),
      size: size,
      customHidingPeriodMinutes: safeMinutes,
      customHidingZoneRadiusMeters: safeRadius,
      disabledQuestionKeys:
          disabledQuestionKeys ?? QuestionCatalog.disabledKeysForPreset(size),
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

  bool get hasQuestionBlockingCurse => cards.any(
        (c) =>
            c.type == DeckCardType.curse &&
            !c.isPlayed &&
            c.effectiveBlocksQuestions,
      );

  bool get hasTimedActiveCurse => cards.any((c) => c.hasTimer);

  bool hasExpiredActiveCurse([DateTime? now]) {
    final current = now ?? DateTime.now();
    return cards.any((c) => c.hasTimer && c.isExpired(current));
  }

  List<TrainStation> get activeStations => switch (stationSourceMode) {
        StationSourceMode.api => apiStations,
        StationSourceMode.custom => customStations,
        StationSourceMode.both => _activeStationsCache[this] ??=
            List<TrainStation>.unmodifiable([...apiStations, ...customStations]),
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
    final cached = _visibleRailTracksCache[this];
    if (cached != null) return cached;
    final hasLightRailStations =
        apiStations.any((s) => s.isSubwayOrLightRail);
    final hasHeavyRailStations =
        apiStations.any((s) => !s.isSubwayOrLightRail);
    final result = (hasHeavyRailStations && !hasLightRailStations)
        ? List<RailTrack>.unmodifiable([
            for (final t in railTracks)
              if (t.category == RailTrackCategory.heavyRail) t,
          ])
        : railTracks;
    _visibleRailTracksCache[this] = result;
    return result;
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
  }) {
    final next = JetLagGame(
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
      hidingStation:
          clearHidingStation ? null : (hidingStation ?? this.hidingStation),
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
    // Preserve expensive derived geometry/station caches across copyWith calls
    // (such as frequent GPS/lobby/question updates) so downstream map layers
    // hit O(1) reference identity instead of reallocating and re-hashing.
    if (identical(next.selectedRegions, this.selectedRegions) &&
        identical(next.cities, this.cities)) {
      final cachedCities = _effectiveCityRegionsCache[this];
      if (cachedCities != null) {
        _effectiveCityRegionsCache[next] = cachedCities;
      }
      if (identical(next.gameAreaPoints, this.gameAreaPoints)) {
        final cachedPolys = _effectiveRegionPolygonsCache[this];
        if (cachedPolys != null) {
          _effectiveRegionPolygonsCache[next] = cachedPolys;
        }
      }
    }
    if (identical(next.apiStations, this.apiStations) &&
        identical(next.customStations, this.customStations) &&
        next.stationSourceMode == this.stationSourceMode) {
      final cachedStations = _activeStationsCache[this];
      if (cachedStations != null) {
        _activeStationsCache[next] = cachedStations;
      }
    }
    if (identical(next.railTracks, this.railTracks) &&
        identical(next.apiStations, this.apiStations) &&
        next.stationSourceMode == this.stationSourceMode) {
      final cachedRails = _visibleRailTracksCache[this];
      if (cachedRails != null) {
        _visibleRailTracksCache[next] = cachedRails;
      }
    }
    return next;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'updatedAt': updatedAt.toIso8601String(),
        'size': size.name,
        'unifiedScalePresets': true,
        'customHidingPeriodMinutes': customHidingPeriodMinutes,
        'customHidingZoneRadiusMeters': customHidingZoneRadiusMeters,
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
        'showRailsOnMap': showRailsOnMap,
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
    final parsedSize = GameSize.values.firstWhere(
      (s) => s.name == json['size'],
      orElse: () => GameSize.medium,
    );
    final hasUnifiedPresets =
        json['unifiedScalePresets'] == true || parsedSize == GameSize.custom;
    final parsedHidingMinutes = hasUnifiedPresets
        ? ((json['customHidingPeriodMinutes'] as num?)?.toInt() ??
                parsedSize.hidingPeriodMinutes)
            .clamp(1, 10080)
        : parsedSize.hidingPeriodMinutes;
    final parsedHidingRadius = hasUnifiedPresets
        ? ((json['customHidingZoneRadiusMeters'] as num?)?.toDouble() ??
                parsedSize.hidingZoneRadiusMeters)
            .clamp(50.0, 50000.0)
        : parsedSize.hidingZoneRadiusMeters;
    final parsedDisabledKeys = hasUnifiedPresets
        ? (json['disabledQuestionKeys'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toSet()
        : QuestionCatalog.disabledKeysForPreset(parsedSize);
    return JetLagGame(
      id: json['id'] as String,
      name: json['name'] as String,
      updatedAt: DateTime.parse(json['updatedAt'] as String),
      size: parsedSize,
      customHidingPeriodMinutes: parsedHidingMinutes,
      customHidingZoneRadiusMeters: parsedHidingRadius,
      disabledQuestionKeys: parsedDisabledKeys,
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
      showStationHidingZones: json['showStationHidingZones'] as bool? ?? true,
      showRailsOnMap: json['showRailsOnMap'] as bool? ?? true,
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
