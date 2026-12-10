import 'geo_models.dart';

/// Game scale presets matching Jet Lag: Hide & Seek / lifack.ch rules.
enum GameSize {
  small(
    label: 'Small',
    scopeDescription: 'Town / small city (30–100 stations)',
    estimatedDuration: '4–8 hours',
    hidingPeriodMinutes: 30,
    hidingZoneRadiusMeters: 500,
    radarPresetsMeters: [400, 800, 1600, 3000, 5000, 8000, 16000],
    thermometerPresetsMeters: [500, 1000, 2000, 5000],
  ),
  medium(
    label: 'Medium',
    scopeDescription: 'Major city / metro (100–500 stations)',
    estimatedDuration: '~1 day',
    hidingPeriodMinutes: 60,
    hidingZoneRadiusMeters: 500,
    radarPresetsMeters: [400, 800, 1600, 5000, 8000, 16000, 40000],
    thermometerPresetsMeters: [1000, 3500, 5000, 10000, 15000],
  ),
  large(
    label: 'Large',
    scopeDescription: 'Region / country',
    estimatedDuration: '2–4 days',
    hidingPeriodMinutes: 180,
    hidingZoneRadiusMeters: 1000,
    radarPresetsMeters: [800, 1600, 5000, 16000, 40000, 80000, 160000],
    thermometerPresetsMeters: [5000, 10000, 25000, 50000, 100000],
  ),
  custom(
    label: 'Custom',
    scopeDescription: 'Custom hiding time & station zone',
    estimatedDuration: 'Custom',
    hidingPeriodMinutes: 60,
    hidingZoneRadiusMeters: 500,
    radarPresetsMeters: [400, 800, 1600, 3000, 5000, 8000, 16000, 40000],
    thermometerPresetsMeters: [500, 1000, 2000, 5000, 10000, 25000],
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
}

/// Standard Measuring question landmark categories from the Investigation Book.
enum MeasuringCategory {
  commercialAirport('Commercial Airport'),
  highSpeedTrainLine('High-Speed Train Line'),
  railStation('Rail Station'),
  border('Country / Cantonal / State Border'),
  coastlineOrWater('Coastline / Major Body of Water'),
  mountainOrPeak('Mountain / Peak'),
  park('National / Regional Park'),
  hospital('Hospital'),
  museum('Museum'),
  library('Library'),
  zooOrThemePark('Zoo / Amusement Park'),
  custom('Custom Landmark');

  const MeasuringCategory(this.label);
  final String label;
}

enum QuestionType {
  radar('Radar', baseDrawCount: 2, baseKeepCount: 1),
  thermometer('Thermometer', baseDrawCount: 2, baseKeepCount: 1),
  measuring('Measuring', baseDrawCount: 3, baseKeepCount: 1),
  matching('Matching', baseDrawCount: 3, baseKeepCount: 1);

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

  QuestionType get type;
  String get title;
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

  bool get isWaitingForAnswer =>
      isAwaitingHiderGps ||
      (answerAvailableAtEpochMs != null &&
          DateTime.now().millisecondsSinceEpoch < answerAvailableAtEpochMs!);

  bool get isHeldForMissingGps =>
      isAwaitingHiderGps && answerWaitRemainingSeconds <= 0;

  bool get isAnswerRevealed => !isWaitingForAnswer;

  int get answerWaitRemainingSeconds {
    final target = answerAvailableAtEpochMs;
    if (target == null) return 0;
    final diffMs = target - DateTime.now().millisecondsSinceEpoch;
    if (diffMs <= 0) return 0;
    return (diffMs / 1000).ceil();
  }

  TrackedQuestion copyWith({
    bool? isActive,
    String? notes,
    bool? positiveOutcome,
    int? answerAvailableAtEpochMs,
    bool clearAnswerWait = false,
    bool? isAwaitingHiderGps,
  });

  Map<String, dynamic> toJson();

  static TrackedQuestion fromJson(Map<String, dynamic> json) {
    final kind = json['type'] as String;
    return switch (kind) {
      'radar' => RadarQuestion.fromJson(json),
      'thermometer' => ThermometerQuestion.fromJson(json),
      'measuring' => MeasuringQuestion.fromJson(json),
      'matching' => MatchingQuestion.fromJson(json),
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
  });

  final GeoPoint center;
  final double radiusMeters;

  /// `true` = Yes (Hider is inside the circle); `false` = No (outside).
  final bool isHit;

  @override
  QuestionType get type => QuestionType.radar;

  @override
  String get title => 'Radar ${GeoMath.formatMeters(radiusMeters)}';

  @override
  String get answerLabel => isHit ? positiveAnswerLabel : negativeAnswerLabel;

  @override
  String get positiveAnswerLabel => 'YES (Inside)';

  @override
  String get negativeAnswerLabel => 'NO (Outside)';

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
  String get title =>
      'Thermometer ${GeoMath.formatMeters(targetDistanceMeters ?? actualDistanceMeters)}';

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
    super.notes,
    super.answerAvailableAtEpochMs,
    super.isAwaitingHiderGps,
  });

  final GeoPoint seekerPosition;

  /// One or more nearest target landmarks marked on the map.
  final List<GeoPoint> landmarks;
  final MeasuringCategory category;
  final String customLabel;

  /// `true` = Closer to the landmark(s) than seeker; `false` = Further.
  final bool isCloser;

  String get categoryDisplay =>
      category == MeasuringCategory.custom && customLabel.trim().isNotEmpty
          ? customLabel.trim()
          : category.label;

  /// Seeker's minimum distance to any of [landmarks].
  double get seekerNearestDistanceMeters {
    if (landmarks.isEmpty) return 0;
    var minDist = double.infinity;
    for (final landmark in landmarks) {
      final d = GeoMath.haversineMeters(seekerPosition, landmark);
      if (d < minDist) minDist = d;
    }
    return minDist.isFinite ? minDist : 0;
  }

  @override
  QuestionType get type => QuestionType.measuring;

  @override
  String get title => 'Measuring: $categoryDisplay';

  @override
  String get answerLabel => isCloser ? positiveAnswerLabel : negativeAnswerLabel;

  @override
  String get positiveAnswerLabel => 'CLOSER';

  @override
  String get negativeAnswerLabel => 'FURTHER';

  @override
  bool get currentOutcome => isCloser;

  @override
  String get summary =>
      '$categoryDisplay (${GeoMath.formatMeters(seekerNearestDistanceMeters)}) -> ${isCloser ? 'Closer' : 'Further'}';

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
  }) =>
      MeasuringQuestion(
        id: id,
        createdAt: createdAt,
        isActive: isActive ?? this.isActive,
        seekerPosition: seekerPosition,
        landmarks: landmarks,
        category: category,
        isCloser: positiveOutcome ?? isCloser,
        customLabel: customLabel,
        notes: notes ?? this.notes,
        answerAvailableAtEpochMs: clearAnswerWait
            ? null
            : (answerAvailableAtEpochMs ?? this.answerAvailableAtEpochMs),
        isAwaitingHiderGps: isAwaitingHiderGps ?? this.isAwaitingHiderGps,
      );

  @override
  Map<String, dynamic> toJson() => {
        'type': 'measuring',
        'id': id,
        'createdAt': createdAt.toIso8601String(),
        'isActive': isActive,
        'seekerPosition': seekerPosition.toJson(),
        'landmarks': landmarks.map((l) => l.toJson()).toList(),
        'category': category.name,
        'customLabel': customLabel,
        'isCloser': isCloser,
        'notes': notes,
        'answerAvailableAtEpochMs': answerAvailableAtEpochMs,
        'isAwaitingHiderGps': isAwaitingHiderGps,
      };

  factory MeasuringQuestion.fromJson(Map<String, dynamic> json) =>
      MeasuringQuestion(
        id: json['id'] as String,
        createdAt: DateTime.parse(json['createdAt'] as String),
        isActive: json['isActive'] as bool? ?? true,
        seekerPosition:
            GeoPoint.fromJson(json['seekerPosition'] as Map<String, dynamic>),
        landmarks: (json['landmarks'] as List<dynamic>)
            .map((e) => GeoPoint.fromJson(e as Map<String, dynamic>))
            .toList(),
        category: MeasuringCategory.values.firstWhere(
          (c) => c.name == json['category'],
          orElse: () => MeasuringCategory.custom,
        ),
        customLabel: json['customLabel'] as String? ?? '',
        isCloser: json['isCloser'] as bool,
        notes: json['notes'] as String? ?? '',
        answerAvailableAtEpochMs:
            (json['answerAvailableAtEpochMs'] as num?)?.toInt(),
        isAwaitingHiderGps: json['isAwaitingHiderGps'] as bool? ?? false,
      );
}

/// Matching question: "Is your nearest [category] or [district] the same as mine?"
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
    super.notes,
    super.answerAvailableAtEpochMs,
    super.isAwaitingHiderGps,
  });

  final GeoPoint seekerPosition;
  final List<GeoPoint> landmarks;
  final MeasuringCategory category;
  final String customLabel;
  final String districtName;
  final List<GeoPoint> districtPolygon;

  /// `true` = Yes (same nearest landmark/district as seeker); `false` = No.
  final bool isSame;

  bool get isDistrictMatch =>
      districtPolygon.length >= 3 || districtName.trim().isNotEmpty;

  String get categoryDisplay =>
      category == MeasuringCategory.custom && customLabel.trim().isNotEmpty
          ? customLabel.trim()
          : category.label;

  GeoPoint? get seekerNearestLandmark {
    if (landmarks.isEmpty) return null;
    var best = landmarks.first;
    var bestDist = GeoMath.haversineMeters(seekerPosition, best);
    for (final lm in landmarks.skip(1)) {
      final d = GeoMath.haversineMeters(seekerPosition, lm);
      if (d < bestDist) {
        bestDist = d;
        best = lm;
      }
    }
    return best;
  }

  @override
  QuestionType get type => QuestionType.matching;

  @override
  String get title =>
      isDistrictMatch ? 'Matching: District' : 'Matching: $categoryDisplay';

  @override
  String get answerLabel => isSame ? positiveAnswerLabel : negativeAnswerLabel;

  @override
  String get positiveAnswerLabel => 'YES (Same)';

  @override
  String get negativeAnswerLabel => 'NO (Different)';

  @override
  bool get currentOutcome => isSame;

  @override
  String get summary => isDistrictMatch
      ? 'District${districtName.trim().isNotEmpty ? ' ($districtName)' : ''} -> ${isSame ? 'Same' : 'Different'}'
      : 'Nearest $categoryDisplay -> ${isSame ? 'Same' : 'Different'}';

  @override
  String get costKey => (questionKey != null && questionKey!.isNotEmpty)
      ? questionKey!
      : (isDistrictMatch
          ? TrackedQuestion.districtMatchingCostKey()
          : TrackedQuestion.landmarkMatchingCostKey(category));

  @override
  MatchingQuestion copyWith({
    bool? isActive,
    String? notes,
    bool? positiveOutcome,
    int? answerAvailableAtEpochMs,
    bool clearAnswerWait = false,
    bool? isAwaitingHiderGps,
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
        notes: notes ?? this.notes,
        answerAvailableAtEpochMs: clearAnswerWait
            ? null
            : (answerAvailableAtEpochMs ?? this.answerAvailableAtEpochMs),
        isAwaitingHiderGps: isAwaitingHiderGps ?? this.isAwaitingHiderGps,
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
        'isSame': isSame,
        'notes': notes,
        'answerAvailableAtEpochMs': answerAvailableAtEpochMs,
        'isAwaitingHiderGps': isAwaitingHiderGps,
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
        category: MeasuringCategory.values.firstWhere(
          (c) => c.name == json['category'],
          orElse: () => MeasuringCategory.custom,
        ),
        customLabel: json['customLabel'] as String? ?? '',
        districtName: json['districtName'] as String? ?? '',
        districtPolygon:
            (json['districtPolygon'] as List<dynamic>? ?? const [])
                .map((e) => GeoPoint.fromJson(e as Map<String, dynamic>))
                .toList(),
        isSame: json['isSame'] as bool,
        notes: json['notes'] as String? ?? '',
        answerAvailableAtEpochMs:
            (json['answerAvailableAtEpochMs'] as num?)?.toInt(),
        isAwaitingHiderGps: json['isAwaitingHiderGps'] as bool? ?? false,
      );
}
