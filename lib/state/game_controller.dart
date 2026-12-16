import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../geometry/map_geometry_engine.dart';
import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../models/lobby_invite.dart';
import '../models/lobby_models.dart';
import '../models/location_info_models.dart';
import '../models/map_layer_models.dart';
import '../models/question_models.dart';
import '../models/station_models.dart';
import '../services/elevation_service.dart';
import '../services/game_storage_service.dart';
import '../services/game_transfer_service.dart';
import '../services/landmark_search_service.dart';
import '../services/lobby_sync_service.dart';
import '../services/local_notification_service.dart';
import '../services/location_service.dart';
import '../services/region_search_service.dart';
import '../services/train_station_service.dart';

enum MapPlacementTool {
  none,
  drawGameArea,
  radarCenter,
  thermometerStart,
  thermometerEnd,
  measuringSeeker,
  measuringLandmark,
  hidingStation,
  customStation,
  mockGps,
  seekerGroupGps,
  hiderGroupGps,
}

enum QuestionMapPreviewType {
  radar,
  thermometer,
  measuring,
  matching,
  tentacles,
}

enum MatchingPreviewMode {
  transitAirport,
  transitStationNameLength,
  district,
  landmarks,
}

/// Summary returned by [GameController.loadSelectedRegionData].
class RegionDataLoadResult {
  const RegionDataLoadResult({
    this.stationsFetched,
    this.districtsFetched,
    this.landmarkResults = const {},
    this.errors = const [],
  });

  final int? stationsFetched;
  final int? districtsFetched;
  final Map<MeasuringCategory, LandmarkFetchResult> landmarkResults;
  final List<String> errors;

  int get totalLandmarksLoaded =>
      landmarkResults.values.fold(0, (s, r) => s + r.landmarks.length);
}

/// Central reactive state controller for the Jet Lag Hide & Seek app.
class GameController extends ChangeNotifier {
  GameController({
    GameStorageService? storage,
    LocationService? locationService,
    TrainStationService? stationService,
    RegionSearchService? regionSearchService,
    GameTransferService? transferService,
    LandmarkSearchService? landmarkService,
    ElevationService? elevationService,
    LobbySyncService? lobbySyncService,
    LocalNotificationService? notificationService,
  })  : _storage = storage ?? GameStorageService(),
        _locationService = locationService ?? LocationService(),
        _stationService = stationService ?? TrainStationService(),
        _regionSearchService = regionSearchService ?? RegionSearchService(),
        _transferService = transferService ?? GameTransferService(),
        _landmarkService = landmarkService ?? LandmarkSearchService(),
        _elevationService = elevationService ?? ElevationService(),
        _lobbySyncService = lobbySyncService ?? LobbySyncService(),
        _notificationService =
            notificationService ?? LocalNotificationService();

  static const _uuid = Uuid();

  final GameStorageService _storage;
  final LocationService _locationService;
  final TrainStationService _stationService;
  final RegionSearchService _regionSearchService;
  final GameTransferService _transferService;
  final LandmarkSearchService _landmarkService;
  final ElevationService _elevationService;
  final LobbySyncService _lobbySyncService;
  final LocalNotificationService _notificationService;

  List<JetLagGame> _games = [];
  late JetLagGame _activeGame;
  String? _stashedRunningGameId;
  String? _draftHostGameId;
  RegionAnalysis _analysis = const RegionAnalysis.empty();

  bool _isInitialized = false;
  bool _isDisposed = false;
  bool _isLocating = false;
  GeoPoint? _currentLocation;
  DateTime? _lastLocationFetchedAt;
  String? _locationError;
  bool _useMockGps = false;
  MapTerrainLayer _terrainLayer = MapTerrainLayer.standard;
  bool _gpsSharingEnabled = false;
  bool _gpsSharingOptedOut = false;
  GeoPoint _mockGpsLocation = const GeoPoint(47.3769, 8.5417);
  StreamSubscription<GeoPoint>? _locationStreamSub;
  bool _isStartingLocationStream = false;

  // Train station fetching state
  bool _isFetchingStations = false;
  String? _stationFetchError;
  bool _includeSubwayAndLightRail = false;

  // City / region search state
  bool _isSearchingRegions = false;
  bool _isFetchingDistricts = false;
  String? _regionSearchError;
  List<RegionPlace> _regionSearchResults = const [];

  // Measuring landmark fetching state
  bool _isFetchingLandmarks = false;
  String? _landmarkFetchError;
  String? _landmarkFetchStatus;

  // Unified region API loading state (stations + districts + landmarks/water/elevation)
  bool _isLoadingRegionData = false;
  String? _regionDataCurrentAspect;
  String? _regionDataLoadStatus;
  int _regionDataLoadCompleted = 0;
  int _regionDataLoadTotal = 0;
  List<String> _regionDataLoadErrors = const [];
  bool _stationsNeedsReload = false;
  final Set<String> _loadedEmptyRegionAspects = <String>{};

  // Lobby sync state
  final String _lobbyClientId = _uuid.v4();
  String _defaultRelayBaseUrl = GameLobbyState.defaultRelayBaseUrl;
  bool _isSyncingLobby = false;
  StreamSubscription<void>? _firebaseStreamSub;
  String? _firebaseStreamKey;
  Timer? _firebaseDebounceTimer;
  Timer? _firebaseReconnectTimer;
  String? _lobbySyncError;
  DateTime? _lastLobbySyncAt;
  DateTime? _lobbyBackoffUntil;
  int _consecutiveLobby429s = 0;
  int? _lastPollUnixSeconds;
  String? _lastPublishedRoomCode;
  PlayerRole? _lastPublishedTeam;
  GeoPoint? _lastPublishedLocation;
  DateTime? _lastPublishedAt;
  int _lastSyncedQuestionsUpdatedAtMs = 0;
  final Set<String> _appliedQuestionsBatchIds = <String>{};
  bool _hasPendingQuestionsPublish = false;
  int _lastAppliedControlTs = 0;
  final Set<String> _appliedControlEventIds = <String>{};
  LobbyControlEvent? _pendingControlEvent;
  bool _hasPendingSetupPublish = false;
  bool _hasPendingPresencePublish = false;
  String? _lastPublishedPresenceSignature;

  // Interactive map placement / draft state
  MapPlacementTool _activeTool = MapPlacementTool.none;
  List<GeoPoint> _draftAreaPoints = [];
  GeoPoint? _draftRadarCenter;
  GeoPoint? _draftThermoStart;
  GeoPoint? _draftThermoEnd;
  double? _draftThermoTargetMeters;
  GeoPoint? _draftMeasuringSeeker;
  final List<GeoPoint> _draftMeasuringLandmarks = [];
  final List<String> _draftMeasuringLandmarkNames = [];
  double? _draftRadarRadiusMeters;
  bool _draftRadarIsCustom = false;
  MeasuringCategory? _previewLandmarkCategory;
  QuestionMapPreviewType? _activeQuestionPreview;
  QuestionMapPreviewType? _pendingSeekerReturnSheet;
  MatchingPreviewMode? _draftMatchingMode;
  MeasuringCategory? _draftMatchingLandmarkCategory;
  DistrictBoundary? _draftPreviewDistrict;
  TentacleCategory? _draftPreviewTentacleCategory;
  bool _debugRevealHiderToSeeker = false;
  bool _showLandmarkPreviewsOnMap = false;
  bool _showQuestionIcons = true;
  bool _showQuestionLines = true;
  bool _debugDisableQuestionWait = false;
  bool _isRevealingPendingQuestions = false;
  bool _isFinishingHidingTimer = false;
  final List<TrackedQuestion> _redoQuestions = <TrackedQuestion>[];
  final Set<String> _hiderPreviewPendingQuestionIds = <String>{};
  static int pendingQuestionNotificationId(String questionId) =>
      questionId.hashCode & 0x7fffffff;

  static int answeredQuestionNotificationId(String questionId) =>
      (questionId.hashCode ^ 0x1337) & 0x7fffffff;

  static int curseReceivedNotificationId(String curseId) =>
      (curseId.hashCode ^ 0x5A5A) & 0x7fffffff;

  final List<HiderCard> _pendingClearedCurseAlerts = <HiderCard>[];
  final Set<String> _acknowledgedClearedCurseIds = <String>{};
  final List<HiderCard> _pendingSeekerCurseAlerts = <HiderCard>[];
  final Set<String> _notifiedSeekerCurseIds = <String>{};
  final List<TrackedQuestion> _pendingSeekerAnswerAlerts = <TrackedQuestion>[];
  final List<TrackedQuestion> _pendingHiderAnswerAlerts = <TrackedQuestion>[];
  final Set<String> _notifiedHiderQuestionIds = <String>{};
  final Set<String> _notifiedSeekerPendingQuestionIds = <String>{};
  final Set<String> _notifiedHeldGpsQuestionIds = <String>{};
  final Set<String> _notifiedSeekerAnswerIds = <String>{};
  final Set<String> _notifiedHiderAnswerIds = <String>{};
  final Set<String> _waitAcknowledgedQuestionIds = <String>{};
  final Map<String, int> _activePendingNotificationIds = <String, int>{};

  Timer? _ticker;
  Timer? _lobbyTimer;

  bool get isInitialized => _isInitialized;
  List<JetLagGame> get games => List.unmodifiable(_games);
  JetLagGame get activeGame => _activeGame;
  bool get hasStashedRunningGame => _stashedRunningGameId != null;
  String? get stashedRunningGameName {
    final id = _stashedRunningGameId;
    if (id == null) return null;
    return _games.where((g) => g.id == id).firstOrNull?.name;
  }
  bool get isSetupLocked => _activeGame.isSetupComplete;
  GamePhase get phase => _activeGame.phase;
  int get roundNumber => _activeGame.roundNumber;
  RegionAnalysis get analysis => _analysis;

  bool get isLocating => _isLocating;
  bool get isBackgroundTrackingActive => _locationStreamSub != null;
  GeoPoint? get currentLocation =>
      _useMockGps ? _mockGpsLocation : _currentLocation;
  String? get locationError => _locationError;
  bool get useMockGps => _useMockGps;
  GeoPoint get mockGpsLocation => _mockGpsLocation;

  MapPlacementTool get activeTool => _activeTool;
  List<GeoPoint> get draftAreaPoints => List.unmodifiable(_draftAreaPoints);
  GeoPoint? get draftRadarCenter => _draftRadarCenter;
  double? get draftRadarRadiusMeters => _draftRadarRadiusMeters;
  bool get draftRadarIsCustom => _draftRadarIsCustom;
  GeoPoint? get draftThermoStart => _draftThermoStart;
  GeoPoint? get draftThermoEnd => _draftThermoEnd;
  double? get draftThermoTargetMeters => _draftThermoTargetMeters;
  GeoPoint? get draftMeasuringSeeker => _draftMeasuringSeeker;
  List<GeoPoint> get draftMeasuringLandmarks =>
      List.unmodifiable(_draftMeasuringLandmarks);
  List<String> get draftMeasuringLandmarkNames =>
      List.unmodifiable(_draftMeasuringLandmarkNames);
  MeasuringCategory? get previewLandmarkCategory => _previewLandmarkCategory;
  QuestionMapPreviewType? get activeQuestionPreview => _activeQuestionPreview;
  bool get isPreviewingQuestionOnMap => _activeQuestionPreview != null;
  QuestionMapPreviewType? get pendingSeekerReturnSheet =>
      _pendingSeekerReturnSheet;
  MatchingPreviewMode? get draftMatchingMode => _draftMatchingMode;
  MeasuringCategory? get draftMatchingLandmarkCategory =>
      _draftMatchingLandmarkCategory;
  DistrictBoundary? get draftPreviewDistrict => _draftPreviewDistrict;
  TentacleCategory? get draftPreviewTentacleCategory =>
      _draftPreviewTentacleCategory;
  bool get debugRevealHiderToSeeker => _debugRevealHiderToSeeker;
  bool get showLandmarkPreviewsOnMap => _showLandmarkPreviewsOnMap;
  bool get showQuestionIcons => _showQuestionIcons;
  bool get showQuestionLines => _showQuestionLines;
  bool get debugDisableQuestionWait => _debugDisableQuestionWait;
  bool get isDebugModeEnabled => _activeGame.lobby.debugModeEnabled;
  bool get canRedoQuestion => _redoQuestions.isNotEmpty;
  List<HiderCard> get pendingClearedCurseAlerts =>
      List.unmodifiable(_pendingClearedCurseAlerts);
  List<HiderCard> get pendingSeekerCurseAlerts =>
      List.unmodifiable(_pendingSeekerCurseAlerts);
  List<TrackedQuestion> get pendingSeekerAnswerAlerts =>
      List.unmodifiable(_pendingSeekerAnswerAlerts);
  List<TrackedQuestion> get pendingHiderAnswerAlerts =>
      List.unmodifiable(_pendingHiderAnswerAlerts);

  void setOnNotificationResponse(
    void Function(String? payload, String? actionId)? handler,
  ) {
    _notificationService.setOnNotificationResponse(handler);
  }

  bool isQuestionWaitAcknowledged(String questionId) =>
      _waitAcknowledgedQuestionIds.contains(questionId);

  /// Handles interactive notification actions ("Send Answer" or "Wait" on a
  /// pending Hider question notification).
  Future<bool> handleNotificationAction({
    required String? payload,
    required String? actionId,
  }) async {
    if (payload == null || !payload.startsWith('pending:')) {
      return false;
    }
    final qId = payload.substring('pending:'.length);
    if (actionId == LocalNotificationService.answerQuestionActionId) {
      return answerQuestionEarly(qId);
    }
    if (actionId == LocalNotificationService.waitQuestionActionId) {
      _waitAcknowledgedQuestionIds.add(qId);
      notifyListeners();
      return true;
    }
    return false;
  }

  void dismissSeekerAnswerAlert(String questionId) {
    _pendingSeekerAnswerAlerts.removeWhere((q) => q.id == questionId);
  }

  void dismissHiderAnswerAlert(String questionId) {
    _pendingHiderAnswerAlerts.removeWhere((q) => q.id == questionId);
  }

  bool get hasPendingQuestionAnswer =>
      _activeGame.questions.any((q) => q.isWaitingForAnswer);

  bool get hasQuestionHeldForGps =>
      _activeGame.questions.any((q) => q.isHeldForMissingGps);

  int get questionWaitRemainingSeconds {
    if (_debugDisableQuestionWait) return 0;
    var maxSecs = 0;
    for (final q in _activeGame.questions) {
      final w = q.answerWaitRemainingSeconds;
      if (w > maxSecs) maxSecs = w;
    }
    if (_activeGame.questionTimer.isRunning) {
      final t = _activeGame.questionTimer.effectiveRemainingSeconds();
      if (t > maxSecs) maxSecs = t;
    }
    return maxSecs;
  }

  bool get isQuestionWaitActive =>
      !_debugDisableQuestionWait && questionWaitRemainingSeconds > 0;

  /// All candidate landmarks (draft measuring pins first, otherwise cached
  /// preloaded landmarks matching [previewLandmarkCategory] or all cached).
  List<({GeoPoint location, String name, MeasuringCategory category})>
      get allCandidateLandmarksForMap {
    if (_draftMeasuringLandmarks.isNotEmpty) {
      final cat = _previewLandmarkCategory ?? MeasuringCategory.custom;
      return [
        for (var i = 0; i < _draftMeasuringLandmarks.length; i++)
          (
            location: _draftMeasuringLandmarks[i],
            name: i < _draftMeasuringLandmarkNames.length
                ? _draftMeasuringLandmarkNames[i]
                : 'Pin ${i + 1}',
            category: cat,
          ),
      ];
    }
    final cats = _previewLandmarkCategory != null
        ? [_previewLandmarkCategory!]
        : _activeGame.cachedLandmarks.keys
            .map(
              (k) => MeasuringCategory.values
                  .where((c) => c.name == k)
                  .firstOrNull,
            )
            .whereType<MeasuringCategory>()
            .toList();
    return [
      for (final cat in cats)
        for (final lm in _activeGame.landmarksForCategory(cat))
          (location: lm.location, name: lm.name, category: cat),
    ];
  }

  /// Named landmarks to render on the map when all-landmark icons are enabled
  /// or when previewing Measuring/Matching/Tentacles on the map.
  List<({GeoPoint location, String name, MeasuringCategory category})>
      get previewLandmarksForMap {
    if (_activeQuestionPreview == QuestionMapPreviewType.tentacles &&
        _draftPreviewTentacleCategory != null) {
      final cat = _draftPreviewTentacleCategory!;
      final seeker = _draftMeasuringSeeker ??
          effectiveSeekerGroupLocation ??
          currentLocation;
      if (seeker == null) return const [];
      return [
        for (final lm in tentacleCandidatesInRange(
          seekerPosition: seeker,
          category: cat,
        ))
          (
            location: lm.location,
            name: lm.name,
            category: cat.landmarkCategory,
          ),
      ];
    }
    if (_activeQuestionPreview == QuestionMapPreviewType.matching) {
      if (_draftMatchingMode == MatchingPreviewMode.district ||
          _draftMatchingMode == MatchingPreviewMode.transitStationNameLength) {
        return const [];
      }
      final cat = _draftMatchingMode == MatchingPreviewMode.transitAirport
          ? MeasuringCategory.commercialAirport
          : _draftMatchingLandmarkCategory;
      if (cat == null) return const [];
      if (cat == MeasuringCategory.railStation &&
          _activeGame.landmarksForCategory(cat).isEmpty) {
        return [
          for (final st in _activeGame.activeStations)
            (location: st.location, name: st.name, category: cat),
        ];
      }
      return [
        for (final lm in _activeGame.landmarksForCategory(cat))
          (location: lm.location, name: lm.name, category: cat),
      ];
    }
    if (_activeQuestionPreview == QuestionMapPreviewType.measuring) {
      final cat = _previewLandmarkCategory;
      if (cat == null ||
          cat == MeasuringCategory.border ||
          cat == MeasuringCategory.coastlineOrWater ||
          cat == MeasuringCategory.seaLevel) {
        return const [];
      }
      return allCandidateLandmarksForMap;
    }
    if (!_showLandmarkPreviewsOnMap) return const [];
    return allCandidateLandmarksForMap;
  }

  /// Resolves a human-readable name for [location] from cached landmarks of
  /// [category] or loaded stations, falling back to [fallback] or category label.
  String resolveLandmarkName(
    MeasuringCategory category,
    GeoPoint location, {
    String fallback = '',
  }) {
    for (final pin in _activeGame.landmarksForCategory(category)) {
      if (GeoMath.haversineMeters(pin.location, location) < 1.0) {
        return pin.name;
      }
    }
    if (category == MeasuringCategory.railStation) {
      for (final station in _activeGame.activeStations) {
        if (GeoMath.haversineMeters(station.location, location) < 1.0) {
          return station.name;
        }
      }
    }
    return fallback.trim().isNotEmpty ? fallback.trim() : category.label;
  }

  bool isPendingQuestionPreviewEnabled(String questionId) =>
      _activeGame.role == PlayerRole.hider &&
      _hiderPreviewPendingQuestionIds.contains(questionId);

  /// 1-based repeat cost multiplier for the existing question at [index]
  /// (1st ask = 1x, 2nd ask of same question = 2x, 3rd ask = 3x, etc.).
  int questionCostMultiplierAt(int index) {
    final questions = _activeGame.questions;
    if (index < 0 || index >= questions.length) return 1;
    final key = questions[index].costKey;
    var count = 0;
    for (var i = 0; i <= index; i++) {
      if (questions[i].costKey == key) count++;
    }
    return count < 1 ? 1 : count;
  }

  /// 1-based repeat cost multiplier for an existing question with [questionId].
  int questionCostMultiplierById(String questionId) {
    final idx = _activeGame.questions.indexWhere((q) => q.id == questionId);
    if (idx < 0) return 1;
    return questionCostMultiplierAt(idx);
  }

  /// 1-based repeat cost multiplier if a new question with [costKey] is asked now.
  int nextQuestionCostMultiplier(String costKey) {
    final existingCount =
        _activeGame.questions.where((q) => q.costKey == costKey).length;
    return existingCount + 1;
  }

  String formatQuestionCost(QuestionType type, int multiplier) {
    final m = multiplier < 1 ? 1 : multiplier;
    final rule = type.cardDrawRuleForMultiplier(m);
    return m > 1 ? '$rule (${m}x)' : rule;
  }

  /// Questions projected onto the map and geometry engine. For Hiders, any
  /// pending question toggled ON for preview is evaluated live against the
  /// Hider's current GPS position so they can see the difference immediately.
  List<TrackedQuestion> get effectiveQuestionsForMap {
    final isHider = _activeGame.role == PlayerRole.hider;
    final hiderPos = isHider ? effectiveHiderGroupLocation : null;
    if (!isHider ||
        _hiderPreviewPendingQuestionIds.isEmpty ||
        hiderPos == null) {
      return _activeGame.questions;
    }
    return _activeGame.questions.map((q) {
      if (q.isWaitingForAnswer &&
          _hiderPreviewPendingQuestionIds.contains(q.id)) {
        return _evaluateQuestionAgainstHiderPos(
          q,
          hiderPos,
          clearAnswerWait: true,
        ).copyWith(isActive: true);
      }
      return q;
    }).toList();
  }

  /// Candidate landmarks restricted strictly to categories that have actually
  /// been asked in active, revealed [MeasuringQuestion]s or [MatchingQuestion]s
  /// (plus any pending question the Hider is currently previewing).
  List<({GeoPoint location, String name, MeasuringCategory category})>
      get askedMeasuringCandidateLandmarksForMap {
    final mapQuestions = effectiveQuestionsForMap;
    final askedMeasuring = mapQuestions
        .whereType<MeasuringQuestion>()
        .where((q) => q.isActive && q.isAnswerRevealed)
        .toList();
    final askedMatching = mapQuestions
        .whereType<MatchingQuestion>()
        .where(
          (q) =>
              q.isActive &&
              q.isAnswerRevealed &&
              !q.isDistrictMatch &&
              !q.isStationNameLength,
        )
        .toList();
    final askedTentacles = mapQuestions
        .whereType<TentacleQuestion>()
        .where((q) => q.isActive && q.isAnswerRevealed)
        .toList();
    if (askedMeasuring.isEmpty &&
        askedMatching.isEmpty &&
        askedTentacles.isEmpty) {
      return const [];
    }

    final askedCategories = {
      ...askedMeasuring.map((q) => q.category),
      ...askedMatching.map((q) => q.category),
      ...askedTentacles.map((q) => q.category.landmarkCategory),
    };
    final result =
        <({GeoPoint location, String name, MeasuringCategory category})>[];
    final seen = <String>{};

    void addCandidate(
      GeoPoint location,
      String name,
      MeasuringCategory category,
    ) {
      final key =
          '${category.name}:${location.latitude.toStringAsFixed(6)},${location.longitude.toStringAsFixed(6)}';
      if (seen.add(key)) {
        result.add((location: location, name: name, category: category));
      }
    }

    for (final cat in askedCategories) {
      for (final lm in _activeGame.landmarksForCategory(cat)) {
        addCandidate(lm.location, lm.name, cat);
      }
      if (cat == MeasuringCategory.railStation) {
        for (final st in _activeGame.activeStations) {
          addCandidate(st.location, st.name, cat);
        }
      }
    }
    for (final q in askedMeasuring) {
      for (final loc in q.landmarks) {
        addCandidate(
          loc,
          resolveLandmarkName(q.category, loc, fallback: q.categoryDisplay),
          q.category,
        );
      }
    }
    for (final q in askedMatching) {
      for (final loc in q.landmarks) {
        addCandidate(
          loc,
          resolveLandmarkName(q.category, loc, fallback: q.categoryDisplay),
          q.category,
        );
      }
    }
    for (final q in askedTentacles) {
      for (var i = 0; i < q.candidateLocations.length; i++) {
        final loc = q.candidateLocations[i];
        final name = i < q.candidateNames.length
            ? q.candidateNames[i]
            : resolveLandmarkName(
                q.category.landmarkCategory,
                loc,
                fallback: q.category.label,
              );
        addCandidate(loc, name, q.category.landmarkCategory);
      }
    }
    return result;
  }

  bool get isFetchingLandmarks => _isFetchingLandmarks;
  String? get landmarkFetchError => _landmarkFetchError;
  String? get landmarkFetchStatus => _landmarkFetchStatus;

  bool get isLoadingRegionData =>
      _isLoadingRegionData ||
      _isFetchingStations ||
      _isFetchingDistricts ||
      _isFetchingLandmarks;
  String? get regionDataCurrentAspect => _regionDataCurrentAspect;
  String? get regionDataLoadStatus =>
      _regionDataLoadStatus ??
      (_isFetchingStations
          ? 'Loading Train Stations...'
          : _isFetchingDistricts
              ? 'Loading Districts...'
              : _landmarkFetchStatus);
  int get regionDataLoadCompleted => _regionDataLoadCompleted;
  int get regionDataLoadTotal => _regionDataLoadTotal;
  List<String> get regionDataLoadErrors =>
      List.unmodifiable(_regionDataLoadErrors);

  bool get isTrainStationsLoadedForRegion =>
      _activeGame.apiStations.isNotEmpty && !_stationsNeedsReload;

  bool get isDistrictsLoadedForRegion =>
      _activeGame.districts.isNotEmpty ||
      _loadedEmptyRegionAspects.contains('Districts');

  bool isLandmarkCategoryLoadedForRegion(MeasuringCategory category) {
    if (category == MeasuringCategory.seaLevel) {
      return _activeGame.hasElevationGrid;
    }
    if (category == MeasuringCategory.coastlineOrWater) {
      return _activeGame.waterFeatures.isNotEmpty ||
          _loadedEmptyRegionAspects.contains(category.name);
    }
    return _activeGame.cachedLandmarks.containsKey(category.name);
  }

  GameLobbyState get lobby => _activeGame.lobby;
  String get localPlayerId => _activeGame.lobby.localPlayerId.isNotEmpty
      ? _activeGame.lobby.localPlayerId
      : _lobbyClientId;
  List<LobbyPlayer> get hiderPlayers => _activeGame.lobby.hiderPlayers;
  List<LobbyPlayer> get seekerPlayers => _activeGame.lobby.seekerPlayers;
  LobbyPlayer? get leadHider => _activeGame.lobby.leadHider;
  bool get isLeadHider => _activeGame.lobby.isLeadHider(localPlayerId);
  bool get isTeamsLocked =>
      _activeGame.lobby.enabled &&
      (_activeGame.phase == GamePhase.hiding ||
          _activeGame.phase == GamePhase.selectingZone ||
          _activeGame.phase == GamePhase.playing);
  bool get canHostStartGame =>
      _activeGame.lobby.isHost &&
      _activeGame.phase == GamePhase.lobby &&
      _activeGame.lobby.hiderPlayers.isNotEmpty;
  bool get isSyncingLobby => _isSyncingLobby;
  String get defaultRelayBaseUrl => _defaultRelayBaseUrl;
  bool get isUsingFirebaseRelay =>
      LobbySyncService.isFirebaseUrl(_activeGame.lobby.relayBaseUrl);
  bool get isFirebaseStreamActive => _firebaseStreamSub != null;
  String? get lobbySyncError => _lobbySyncError;
  DateTime? get lastLobbySyncAt => _lastLobbySyncAt;

  GeoPoint? get effectiveSeekerGroupLocation {
    if (_activeGame.lobby.enabled && _activeGame.lobby.seekerGroupGps != null) {
      return _activeGame.lobby.seekerGroupGps!.location;
    }
    if (_activeGame.role == PlayerRole.seeker) return currentLocation;
    return null;
  }

  GeoPoint? get effectiveHiderGroupLocation {
    if (_activeGame.lobby.enabled && _activeGame.lobby.hiderGroupGps != null) {
      return _activeGame.lobby.hiderGroupGps!.location;
    }
    if (_activeGame.role == PlayerRole.hider) return currentLocation;
    return null;
  }

  bool get shouldShowHiderGroupPinOnMap {
    final l = _activeGame.lobby;
    if (!l.enabled || l.hiderGroupGps == null) return false;
    if (_debugRevealHiderToSeeker) return true;
    if (_activeGame.role == PlayerRole.hider) return true;
    return !l.hideHiderPinFromSeeker;
  }

  void setDebugRevealHiderToSeeker(bool reveal) {
    if (_debugRevealHiderToSeeker == reveal) return;
    _debugRevealHiderToSeeker = reveal;
    notifyListeners();
  }

  void setDebugDisableQuestionWait(bool disabled) {
    if (_debugDisableQuestionWait == disabled) return;
    _debugDisableQuestionWait = disabled;
    if (disabled) {
      unawaited(revealPendingQuestionAnswersNow());
    }
    notifyListeners();
  }

  void setShowLandmarkPreviewsOnMap(bool show) {
    if (_showLandmarkPreviewsOnMap == show) return;
    _showLandmarkPreviewsOnMap = show;
    notifyListeners();
  }

  void setShowQuestionIcons(bool show) {
    if (_showQuestionIcons == show) return;
    _showQuestionIcons = show;
    notifyListeners();
  }

  void setShowQuestionLines(bool show) {
    if (_showQuestionLines == show) return;
    _showQuestionLines = show;
    notifyListeners();
  }

  void setPreviewLandmarkCategory(MeasuringCategory? category) {
    if (_previewLandmarkCategory == category) return;
    _previewLandmarkCategory = category;
    notifyListeners();
  }

  bool get isFetchingStations => _isFetchingStations;
  String? get stationFetchError => _stationFetchError;
  bool get includeSubwayAndLightRail => _includeSubwayAndLightRail;

  bool get isSearchingRegions => _isSearchingRegions;
  bool get isFetchingDistricts => _isFetchingDistricts;
  String? get regionSearchError => _regionSearchError;
  List<RegionPlace> get regionSearchResults =>
      List.unmodifiable(_regionSearchResults);

  List<TrainStation> get activeStations => _activeGame.activeStations;

  bool isStationInValidRegion(TrainStation station) {
    if (!_activeGame.hasGameArea) return true;
    return MapGeometryEngine.isCircleIntersectingValidRegion(
      station.location,
      _activeGame.effectiveHidingZoneRadiusMeters,
      _analysis,
    );
  }

  bool isStationPointInValidRegion(TrainStation station) {
    if (!_activeGame.hasGameArea) return true;
    return MapGeometryEngine.isPointInValidRegion(station.location, _analysis);
  }

  int get validActiveStationCount {
    final stations = activeStations;
    if (!_activeGame.hasGameArea) return stations.length;
    return stations.where(isStationInValidRegion).length;
  }

  bool isRegionPlaceSelected(RegionPlace place) =>
      _activeGame.selectedRegions.any((r) => r.id == place.id);

  Future<void> initialize({bool restorePendingNotifications = true}) async {
    if (_isInitialized) return;
    unawaited(_notificationService.initialize());
    try {
      final savedRelay = await _storage.loadDefaultRelayUrl();
      if (savedRelay != null && savedRelay.isNotEmpty) {
        _defaultRelayBaseUrl = savedRelay;
      }
      final loaded = await _storage.loadAll().timeout(
            const Duration(seconds: 5),
            onTimeout: () => (games: <JetLagGame>[], activeGameId: null),
          );
      if (loaded.games.isEmpty) {
        final starter = JetLagGame.createDefault(
          id: _uuid.v4(),
          name: 'Game 1 (Medium)',
          size: GameSize.medium,
        ).copyWith(
          lobby: GameLobbyState(relayBaseUrl: _defaultRelayBaseUrl),
        );
        _games = [starter];
        _activeGame = starter;
        try {
          await _persist();
        } catch (e) {
          debugPrint('JetLagGame initial persist warning: $e');
        }
      } else {
        // Migrate saved games that still pointed at the old default ntfy.sh relay
        // onto the built-in Firebase Realtime Database when no custom override is saved.
        final shouldMigrateLegacyNtfy = savedRelay == null;
        _games = loaded.games.map((g) {
          if (shouldMigrateLegacyNtfy &&
              g.lobby.relayBaseUrl.trim().replaceAll(RegExp(r'/+$'), '') ==
                  GameLobbyState.legacyNtfyRelayBaseUrl) {
            return g.copyWith(
              lobby: g.lobby.copyWith(relayBaseUrl: _defaultRelayBaseUrl),
            );
          }
          return g;
        }).toList();
        _activeGame = _games.firstWhere(
          (g) => g.id == loaded.activeGameId,
          orElse: () => _games.first,
        );
      }
    } catch (e) {
      debugPrint('GameController.initialize recovery after error: $e');
      final fallback = JetLagGame.createDefault(
        id: _uuid.v4(),
        name: 'Game 1 (Medium)',
        size: GameSize.medium,
      );
      _games = [fallback];
      _activeGame = fallback;
    }

    if (_activeGame.phase == GamePhase.hiding &&
        _activeGame.hidingTimer.effectiveRemainingSeconds() <= 0) {
      _activeGame = _activeGame.copyWith(
        phase: GamePhase.selectingZone,
        hidingTimer: _activeGame.hidingTimer.copyWith(
          remainingSeconds: 0,
          isRunning: false,
          clearStart: true,
        ),
      );
      _games = _games
          .map((g) => g.id == _activeGame.id ? _activeGame : g)
          .toList();
    }

    _recomputeRegion();
    _syncTicker();
    _syncLobbyTicker();
    if (restorePendingNotifications) {
      _reconcilePendingQuestionNotifications(restoreMissingForHider: true);
    }
    _isInitialized = true;
    notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _ticker?.cancel();
    _lobbyTimer?.cancel();
    _stopFirebaseStream();
    unawaited(_stopBackgroundLocationTracking());
    super.dispose();
  }

  /// Called when the app returns to the foreground (e.g. after unlocking
  /// the screen) so background tracking, timers, and lobby sync catch up
  /// immediately.
  void onAppResumed() {
    if (_isDisposed || !_isInitialized) return;
    _syncTicker();
    _syncLobbyTicker();
    _reconcilePendingQuestionNotifications(restoreMissingForHider: true);
    final l = _activeGame.lobby;
    if (l.enabled &&
        l.liveSyncEnabled &&
        l.roomCode.trim().isNotEmpty &&
        _activeGame.phase != GamePhase.setup &&
        !_isSyncingLobby &&
        !_isLobbyBackedOff) {
      unawaited(syncLobbyNow(fetchLocationFirst: false));
    }
  }

  // ---------------------------------------------------------------------------
  // GPS Location
  // ---------------------------------------------------------------------------

  Future<GeoPoint?> fetchCurrentLocation() async {
    if (_useMockGps) {
      _locationError = null;
      _currentLocation = _mockGpsLocation;
      if (_activeGame.lobby.enabled) {
        await _recordOwnGroupLocation(_mockGpsLocation, publishIfLive: false);
      }
      notifyListeners();
      return _mockGpsLocation;
    }

    _isLocating = true;
    _locationError = null;
    notifyListeners();

    final res = await _locationService.getCurrentLocation();
    _isLocating = false;
    if (res.isSuccess) {
      _currentLocation = res.point;
      _lastLocationFetchedAt = DateTime.now();
      if (_activeGame.lobby.enabled && res.point != null) {
        await _recordOwnGroupLocation(res.point!, publishIfLive: true);
      }
      _syncBackgroundLocationTracking();
    } else {
      _locationError = res.errorMessage;
    }
    notifyListeners();
    return res.point;
  }

  /// Whether the user switched on GPS sharing in the lobby. While on, the
  /// device position is tracked continuously and shared with the team.
  bool get gpsSharingEnabled => _gpsSharingEnabled;

  /// Turns lobby GPS sharing on or off. Turning it on fetches a fix right away
  /// (requesting permission if needed) and starts live tracking; turning it
  /// off stops tracking until it is re-enabled.
  Future<void> setGpsSharingEnabled(bool enabled) async {
    _gpsSharingEnabled = enabled;
    _gpsSharingOptedOut = !enabled;
    if (!enabled) {
      await _stopBackgroundLocationTracking();
      notifyListeners();
      return;
    }
    notifyListeners();
    await fetchCurrentLocation();
    if (_gpsSharingEnabled) {
      _syncBackgroundLocationTracking(requestPermission: true);
    }
    await publishLobbyPresence();
  }

  bool get _shouldRunBackgroundLocationTracking {
    if (_isDisposed || _useMockGps) return false;
    final l = _activeGame.lobby;
    if (!l.enabled || l.roomCode.trim().isEmpty) return false;
    if (_gpsSharingEnabled) return true;
    if (_gpsSharingOptedOut || !l.liveSyncEnabled) return false;
    return _activeGame.phase == GamePhase.hiding ||
        _activeGame.phase == GamePhase.selectingZone ||
        _activeGame.phase == GamePhase.playing;
  }

  void _syncBackgroundLocationTracking({bool requestPermission = false}) {
    if (_shouldRunBackgroundLocationTracking) {
      if (_locationStreamSub != null || _isStartingLocationStream) return;
      _isStartingLocationStream = true;
      unawaited(
        _startBackgroundLocationTracking(requestPermission: requestPermission),
      );
    } else if (_locationStreamSub != null) {
      unawaited(_stopBackgroundLocationTracking());
    }
  }

  Future<void> _startBackgroundLocationTracking({
    required bool requestPermission,
  }) async {
    try {
      final stream = await _locationService.watchPositionStream(
        enableBackground: true,
        requestPermissionIfDenied: requestPermission,
      );
      if (_isDisposed || !_shouldRunBackgroundLocationTracking || stream == null) {
        return;
      }
      _locationStreamSub = stream.listen(
        (point) {
          if (_isDisposed || _useMockGps) return;
          _currentLocation = point;
          _lastLocationFetchedAt = DateTime.now();
          _locationError = null;
          if (_activeGame.lobby.enabled) {
            unawaited(_recordOwnGroupLocation(point, publishIfLive: true));
            final lastSync = _lastLobbySyncAt;
            final syncDue = lastSync == null ||
                DateTime.now().difference(lastSync) >=
                    const Duration(seconds: 20);
            if (syncDue && !_isSyncingLobby && !_isLobbyBackedOff) {
              unawaited(syncLobbyNow(fetchLocationFirst: false));
            }
          }
          notifyListeners();
        },
        onError: (Object err) {
          if (_isDisposed) return;
          _locationError = 'Background GPS interrupted: $err';
          unawaited(_stopBackgroundLocationTracking());
          notifyListeners();
        },
        onDone: () {
          _locationStreamSub = null;
          if (!_isDisposed) notifyListeners();
        },
      );
      notifyListeners();
    } finally {
      _isStartingLocationStream = false;
    }
  }

  Future<void> _stopBackgroundLocationTracking() async {
    final sub = _locationStreamSub;
    _locationStreamSub = null;
    if (sub != null) {
      await sub.cancel();
    }
  }

  /// Mock GPS and live device GPS are mutually exclusive: using the mock turns
  /// the lobby's live GPS toggle off and stops device tracking.
  void _turnOffLiveGpsForMock() {
    _gpsSharingEnabled = false;
    _gpsSharingOptedOut = true;
  }

  void setMockGpsEnabled(bool enabled, {GeoPoint? initialLocation}) {
    _useMockGps = enabled;
    if (initialLocation != null) {
      _mockGpsLocation = initialLocation;
    }
    if (enabled) {
      _turnOffLiveGpsForMock();
      _locationError = null;
      _currentLocation = _mockGpsLocation;
    }
    _syncBackgroundLocationTracking();
    notifyListeners();
  }

  void setMockGpsLocation(GeoPoint point) {
    _useMockGps = true;
    _turnOffLiveGpsForMock();
    _mockGpsLocation = point;
    _locationError = null;
    _currentLocation = point;
    _syncBackgroundLocationTracking();
    if (_activeGame.lobby.enabled) {
      unawaited(_recordOwnGroupLocation(point, publishIfLive: true));
    }
    notifyListeners();
  }

  void moveMockGps({required double meters, required double bearingRadians}) {
    final moved = GeoMath.destinationPoint(
      _mockGpsLocation,
      meters,
      bearingRadians,
    );
    setMockGpsLocation(moved);
  }

  // ---------------------------------------------------------------------------
  // Map Placement Tools
  // ---------------------------------------------------------------------------

  void setActiveTool(MapPlacementTool tool) {
    if (isSetupLocked &&
        (tool == MapPlacementTool.drawGameArea ||
            tool == MapPlacementTool.customStation)) {
      return;
    }
    if (tool == MapPlacementTool.drawGameArea &&
        _activeTool != MapPlacementTool.drawGameArea) {
      _draftAreaPoints = List<GeoPoint>.from(_activeGame.gameAreaPoints);
    }
    _activeTool = tool;
    notifyListeners();
  }

  void cancelPlacement() {
    switch (_activeTool) {
      case MapPlacementTool.radarCenter:
        _draftRadarCenter = null;
        _draftRadarRadiusMeters = null;
        _draftRadarIsCustom = false;
      case MapPlacementTool.thermometerStart:
      case MapPlacementTool.thermometerEnd:
        _draftThermoStart = null;
        _draftThermoEnd = null;
        _draftThermoTargetMeters = null;
      case MapPlacementTool.measuringSeeker:
      case MapPlacementTool.measuringLandmark:
        _draftMeasuringSeeker = null;
        _draftMeasuringLandmarks.clear();
        _draftMeasuringLandmarkNames.clear();
        _previewLandmarkCategory = null;
        _draftMatchingMode = null;
        _draftMatchingLandmarkCategory = null;
        _draftPreviewDistrict = null;
        _draftPreviewTentacleCategory = null;
        _pendingSeekerReturnSheet = null;
      default:
        break;
    }
    _activeTool = MapPlacementTool.none;
    _draftAreaPoints = [];
    notifyListeners();
  }

  void handleMapTap(GeoPoint point) {
    switch (_activeTool) {
      case MapPlacementTool.none:
        return;
      case MapPlacementTool.drawGameArea:
        _draftAreaPoints = [..._draftAreaPoints, point];
        notifyListeners();
      case MapPlacementTool.radarCenter:
        _draftRadarCenter = point;
        // Stay on the map previewing the radius at the tapped spot until the
        // user presses the return icon to go back to the Radar sheet.
        notifyListeners();
      case MapPlacementTool.thermometerStart:
        _draftThermoStart = point;
        _activeTool = _draftThermoEnd == null
            ? MapPlacementTool.thermometerEnd
            : MapPlacementTool.none;
        notifyListeners();
      case MapPlacementTool.thermometerEnd:
        _draftThermoEnd = point;
        _activeTool = MapPlacementTool.none;
        notifyListeners();
      case MapPlacementTool.measuringSeeker:
        _draftMeasuringSeeker = point;
        final returnToOtherSheet = _pendingSeekerReturnSheet != null &&
            _pendingSeekerReturnSheet != QuestionMapPreviewType.measuring;
        if (returnToOtherSheet) {
          if (_pendingSeekerReturnSheet == QuestionMapPreviewType.matching &&
              _draftMatchingMode == MatchingPreviewMode.district) {
            _draftPreviewDistrict = findDistrictForPoint(point);
          }
          _activeTool = MapPlacementTool.none;
        } else {
          _activeTool = (_draftMeasuringLandmarks.isEmpty &&
                  _previewLandmarkCategory != MeasuringCategory.border &&
                  _previewLandmarkCategory !=
                      MeasuringCategory.coastlineOrWater &&
                  _previewLandmarkCategory != MeasuringCategory.seaLevel)
              ? MapPlacementTool.measuringLandmark
              : MapPlacementTool.none;
        }
        notifyListeners();
      case MapPlacementTool.measuringLandmark:
        _draftMeasuringLandmarks.add(point);
        _draftMeasuringLandmarkNames
            .add('Pin ${_draftMeasuringLandmarks.length}');
        notifyListeners();
      case MapPlacementTool.hidingStation:
        setHidingStation(point);
        _activeTool = MapPlacementTool.none;
      case MapPlacementTool.customStation:
        addCustomStation(
          name: 'Custom Station ${_activeGame.customStations.length + 1}',
          location: point,
        );
      case MapPlacementTool.mockGps:
        setMockGpsLocation(point);
        _activeTool = MapPlacementTool.none;
      case MapPlacementTool.seekerGroupGps:
        setGroupGpsManual(
          team: PlayerRole.seeker,
          location: point,
          sender: 'Mock Map',
          publishIfLive: true,
        );
        _activeTool = MapPlacementTool.none;
      case MapPlacementTool.hiderGroupGps:
        setGroupGpsManual(
          team: PlayerRole.hider,
          location: point,
          sender: 'Mock Map',
          publishIfLive: true,
        );
        _activeTool = MapPlacementTool.none;
    }
  }

  // Game Area Drawing & Presets
  void undoDraftAreaPoint() {
    if (_draftAreaPoints.isEmpty) return;
    _draftAreaPoints = _draftAreaPoints.sublist(0, _draftAreaPoints.length - 1);
    notifyListeners();
  }

  void clearDraftAreaPoints() {
    _draftAreaPoints = [];
    notifyListeners();
  }

  void _resetRegionLoadTracking() {
    _stationsNeedsReload = false;
    _loadedEmptyRegionAspects.clear();
    _regionDataLoadErrors = const [];
  }

  Future<void> saveDraftGameArea() async {
    if (isSetupLocked || _draftAreaPoints.length < 3) return;
    _resetRegionLoadTracking();
    await _updateActiveGame(
      _activeGame.copyWith(
        gameAreaPoints: _draftAreaPoints,
        selectedRegions: const [],
        cachedLandmarks: const {},
        waterFeatures: const [],
        clearElevationGrid: true,
      ),
      recompute: true,
    );
    _draftAreaPoints = [];
    _activeTool = MapPlacementTool.none;
    notifyListeners();
  }

  Future<void> setPresetCircleGameArea(GeoPoint center, double radiusMeters) async {
    if (isSetupLocked) return;
    _resetRegionLoadTracking();
    final ring = GeoMath.circleRing(center, radiusMeters, segments: 32);
    await _updateActiveGame(
      _activeGame.copyWith(
        gameAreaPoints: ring,
        selectedRegions: const [],
        cachedLandmarks: const {},
        waterFeatures: const [],
        clearElevationGrid: true,
      ),
      recompute: true,
    );
    _draftAreaPoints = [];
    _activeTool = MapPlacementTool.none;
    notifyListeners();
  }

  Future<void> setGameAreaPoints(List<GeoPoint> points) async {
    if (isSetupLocked || points.length < 3) return;
    _resetRegionLoadTracking();
    await _updateActiveGame(
      _activeGame.copyWith(
        gameAreaPoints: List<GeoPoint>.from(points),
        selectedRegions: const [],
        cachedLandmarks: const {},
        waterFeatures: const [],
        clearElevationGrid: true,
      ),
      recompute: true,
    );
    _draftAreaPoints = [];
    _activeTool = MapPlacementTool.none;
    notifyListeners();
  }

  Future<RegionSearchResult> searchRegions(String query) async {
    _isSearchingRegions = true;
    _regionSearchError = null;
    notifyListeners();

    final result = await _regionSearchService.searchPlaces(query);
    _isSearchingRegions = false;
    if (result.isSuccess) {
      _regionSearchResults = result.places;
    } else {
      _regionSearchError = result.errorMessage;
    }
    notifyListeners();
    return result;
  }

  void clearRegionSearchResults() {
    _regionSearchResults = const [];
    _regionSearchError = null;
    notifyListeners();
  }

  Future<void> applyRegionPlace(
    RegionPlace place, {
    double bufferMeters = 0,
    bool replaceExisting = false,
  }) async {
    if (isSetupLocked) return;
    final points = bufferMeters.abs() >= 1.0
        ? MapGeometryEngine.bufferPolygon(place.boundaryPolygon, bufferMeters)
        : place.boundaryPolygon;
    if (points.length < 3) return;

    final region = SelectedRegion(
      id: place.id,
      name: place.name,
      points: points,
    );

    final updatedRegions = replaceExisting
        ? [region]
        : [
            ..._activeGame.selectedRegions.where((r) => r.id != region.id),
            region,
          ];

    _resetRegionLoadTracking();
    await _updateActiveGame(
      _activeGame.copyWith(
        selectedRegions: updatedRegions,
        gameAreaPoints: updatedRegions.first.points,
        districts: const [],
        apiStations: const [],
        cachedLandmarks: const {},
        waterFeatures: const [],
        clearElevationGrid: true,
        clearStationsFetchedAt: true,
      ),
      recompute: true,
    );
    _draftAreaPoints = [];
    _activeTool = MapPlacementTool.none;
    notifyListeners();
  }

  Future<List<DistrictBoundary>> fetchDistrictsInRegion() async {
    if (isSetupLocked || _isFetchingDistricts) return _activeGame.districts;
    final polys = _activeGame.effectiveRegionPolygons;
    if (polys.isEmpty) return const [];

    _isFetchingDistricts = true;
    notifyListeners();
    try {
      final fetched = await _regionSearchService.fetchDistrictsInRegions(polys);
      if (_isDisposed) return const [];
      if (_activeGame.effectiveRegionPolygons.isNotEmpty) {
        await _updateActiveGame(
          _activeGame.copyWith(districts: fetched),
        );
      }
      return fetched;
    } finally {
      _isFetchingDistricts = false;
      if (!_isDisposed) {
        notifyListeners();
      }
    }
  }

  Future<void> clearDistricts() async {
    if (isSetupLocked || _activeGame.districts.isEmpty) return;
    await _updateActiveGame(_activeGame.copyWith(districts: const []));
    notifyListeners();
  }

  @visibleForTesting
  Future<void> setStationsAndDistrictsForTest({
    List<TrainStation>? stations,
    List<DistrictBoundary>? districts,
  }) async {
    await _updateActiveGame(
      _activeGame.copyWith(
        apiStations: stations,
        districts: districts,
      ),
    );
    notifyListeners();
  }

  Future<void> removeSelectedRegion(String regionId) async {
    if (isSetupLocked) return;
    final updatedRegions =
        _activeGame.selectedRegions.where((r) => r.id != regionId).toList();
    final remainingPolys = updatedRegions.map((r) => r.points).toList();
    final filteredStations = remainingPolys.isEmpty
        ? const <TrainStation>[]
        : _activeGame.apiStations
            .where(
              (s) => remainingPolys.any(
                (poly) => MapGeometryEngine.isPointInRing(s.location, poly),
              ),
            )
            .toList();
    final filteredDistricts = remainingPolys.isEmpty
        ? const <DistrictBoundary>[]
        : _activeGame.districts
            .where(
              (d) =>
                  d.points.length >= 3 &&
                  remainingPolys.any(
                    (poly) => MapGeometryEngine.isPointInRing(
                      RegionSearchService.ringCentroid(d.points),
                      poly,
                    ),
                  ),
            )
            .toList();

    _resetRegionLoadTracking();
    await _updateActiveGame(
      _activeGame.copyWith(
        selectedRegions: updatedRegions,
        gameAreaPoints:
            updatedRegions.isEmpty ? const [] : updatedRegions.first.points,
        districts: filteredDistricts,
        apiStations: filteredStations,
        cachedLandmarks: updatedRegions.isEmpty
            ? const {}
            : _activeGame.cachedLandmarks,
        waterFeatures: updatedRegions.isEmpty
            ? const []
            : _activeGame.waterFeatures,
        clearElevationGrid: updatedRegions.isEmpty,
        clearStationsFetchedAt: updatedRegions.isEmpty,
      ),
      recompute: true,
    );
    notifyListeners();
  }

  Future<void> toggleRegionPlace(RegionPlace place) async {
    if (isRegionPlaceSelected(place)) {
      await removeSelectedRegion(place.id);
    } else {
      await applyRegionPlace(place);
    }
  }

  Future<void> bufferActiveGameArea(double bufferMeters) async {
    if (isSetupLocked) return;
    if (_activeGame.selectedRegions.isNotEmpty) {
      final bufferedRegions = _activeGame.selectedRegions
          .map(
            (r) => r.copyWith(
              points: MapGeometryEngine.bufferPolygon(r.points, bufferMeters),
            ),
          )
          .toList();
      await _updateActiveGame(
        _activeGame.copyWith(
          selectedRegions: bufferedRegions,
          gameAreaPoints: bufferedRegions.first.points,
        ),
        recompute: true,
      );
      notifyListeners();
      return;
    }

    if (_activeGame.gameAreaPoints.length < 3) return;
    final updated = MapGeometryEngine.bufferPolygon(
      _activeGame.gameAreaPoints,
      bufferMeters,
    );
    if (updated.length < 3) return;
    await _updateActiveGame(
      _activeGame.copyWith(gameAreaPoints: updated),
      recompute: true,
    );
    notifyListeners();
  }

  Future<void> clearGameArea() async {
    if (isSetupLocked) return;
    _resetRegionLoadTracking();
    await _updateActiveGame(
      _activeGame.copyWith(
        gameAreaPoints: const [],
        selectedRegions: const [],
        districts: const [],
        apiStations: const [],
        cachedLandmarks: const {},
        waterFeatures: const [],
        clearElevationGrid: true,
        clearStationsFetchedAt: true,
      ),
      recompute: true,
    );
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Train Stations (Region API & Custom List)
  // ---------------------------------------------------------------------------

  void setIncludeSubwayAndLightRail(bool value) {
    if (_includeSubwayAndLightRail == value) return;
    _includeSubwayAndLightRail = value;
    if (_activeGame.apiStations.isNotEmpty) {
      _stationsNeedsReload = true;
    }
    notifyListeners();
  }

  Future<StationFetchResult> fetchStationsInRegion({
    bool? includeSubwayAndLightRail,
  }) async {
    if (isSetupLocked) {
      return const StationFetchResult.failure(
        'Game Setup is locked for this game. Start a new game to change stations.',
      );
    }
    if (includeSubwayAndLightRail != null) {
      _includeSubwayAndLightRail = includeSubwayAndLightRail;
    }
    _isFetchingStations = true;
    _stationFetchError = null;
    notifyListeners();

    final result = await _stationService.fetchStationsInRegions(
      _activeGame.effectiveRegionPolygons,
      includeSubwayAndLightRail: _includeSubwayAndLightRail,
    );

    _isFetchingStations = false;
    if (result.isSuccess) {
      _stationsNeedsReload = false;
      await _updateActiveGame(
        _activeGame.copyWith(
          apiStations: result.stations,
          stationsFetchedAt: DateTime.now(),
          showStationsOnMap: true,
        ),
      );
    } else {
      _stationFetchError = result.errorMessage;
    }
    notifyListeners();
    return result;
  }

  Future<void> setStationSourceMode(StationSourceMode mode) async {
    if (isSetupLocked) return;
    await _updateActiveGame(
      _activeGame.copyWith(stationSourceMode: mode),
    );
    notifyListeners();
  }

  Future<void> setShowStationsOnMap(bool show) async {
    await _updateActiveGame(
      _activeGame.copyWith(showStationsOnMap: show),
    );
    notifyListeners();
  }

  Future<void> setShowStationHidingZones(bool show) async {
    await _updateActiveGame(
      _activeGame.copyWith(showStationHidingZones: show),
    );
    notifyListeners();
  }

  Future<void> addCustomStation({
    required String name,
    required GeoPoint location,
  }) async {
    if (isSetupLocked) return;
    final trimmed = name.trim();
    final station = TrainStation(
      id: _uuid.v4(),
      name: trimmed.isEmpty
          ? 'Custom Station ${_activeGame.customStations.length + 1}'
          : trimmed,
      location: location,
      source: StationSource.custom,
    );
    await _updateActiveGame(
      _activeGame.copyWith(
        customStations: [..._activeGame.customStations, station],
        showStationsOnMap: true,
      ),
    );
    notifyListeners();
  }

  Future<void> addCustomStations(
    List<TrainStation> stations, {
    bool replaceExisting = false,
  }) async {
    if (isSetupLocked) return;
    final updated = replaceExisting
        ? List<TrainStation>.from(stations)
        : [..._activeGame.customStations, ...stations];
    await _updateActiveGame(
      _activeGame.copyWith(
        customStations: updated,
        showStationsOnMap: true,
      ),
    );
    notifyListeners();
  }

  Future<StationParseResult> importCustomStationsFromText(
    String rawText, {
    bool replaceExisting = false,
  }) async {
    if (isSetupLocked) {
      return const StationParseResult(
        stations: [],
        errors: ['Game Setup is locked for this game.'],
      );
    }
    final startIdx = replaceExisting ? 1 : _activeGame.customStations.length + 1;
    final parsed = StationListParser.parse(
      rawText,
      idGenerator: _uuid.v4,
      startingCustomIndex: startIdx,
    );
    if (parsed.stations.isNotEmpty || replaceExisting) {
      await addCustomStations(
        parsed.stations,
        replaceExisting: replaceExisting,
      );
    }
    return parsed;
  }

  Future<void> removeCustomStation(String stationId) async {
    if (isSetupLocked) return;
    final updated =
        _activeGame.customStations.where((s) => s.id != stationId).toList();
    await _updateActiveGame(
      _activeGame.copyWith(customStations: updated),
    );
    notifyListeners();
  }

  Future<void> clearCustomStations() async {
    if (isSetupLocked || _activeGame.customStations.isEmpty) return;
    await _updateActiveGame(
      _activeGame.copyWith(customStations: const []),
    );
    notifyListeners();
  }

  Future<void> clearApiStations() async {
    if (isSetupLocked || _activeGame.apiStations.isEmpty) return;
    await _updateActiveGame(
      _activeGame.copyWith(
        apiStations: const [],
        clearStationsFetchedAt: true,
      ),
    );
    notifyListeners();
  }

  // Draft point setters (for GPS / explicit updates)
  void setDraftRadarCenter(GeoPoint point) {
    _draftRadarCenter = point;
    notifyListeners();
  }

  void setDraftRadarRadius(double? meters, {bool? isCustom}) {
    final nextCustom = isCustom ?? _draftRadarIsCustom;
    if (_draftRadarRadiusMeters == meters && _draftRadarIsCustom == nextCustom) {
      return;
    }
    _draftRadarRadiusMeters = meters;
    _draftRadarIsCustom = nextCustom;
    notifyListeners();
  }

  /// Clears any unsubmitted Radar center/radius preview from the map.
  void clearDraftRadar() {
    final clearedPreview = _activeQuestionPreview == QuestionMapPreviewType.radar;
    if (_draftRadarCenter == null &&
        _draftRadarRadiusMeters == null &&
        !_draftRadarIsCustom &&
        !clearedPreview) {
      return;
    }
    _draftRadarCenter = null;
    _draftRadarRadiusMeters = null;
    _draftRadarIsCustom = false;
    if (clearedPreview) _activeQuestionPreview = null;
    notifyListeners();
  }

  /// Clears any unsubmitted Thermometer draft markers/lines/circle from the map.
  void clearDraftThermo() {
    final clearedPreview =
        _activeQuestionPreview == QuestionMapPreviewType.thermometer;
    if (_draftThermoStart == null &&
        _draftThermoEnd == null &&
        _draftThermoTargetMeters == null &&
        !clearedPreview) {
      return;
    }
    _draftThermoStart = null;
    _draftThermoEnd = null;
    _draftThermoTargetMeters = null;
    if (clearedPreview) _activeQuestionPreview = null;
    notifyListeners();
  }

  /// Clears any unsubmitted Measuring seeker/landmarks/category draft.
  void clearDraftMeasuring() {
    final clearedPreview =
        _activeQuestionPreview == QuestionMapPreviewType.measuring;
    if (_draftMeasuringSeeker == null &&
        _draftMeasuringLandmarks.isEmpty &&
        _draftMeasuringLandmarkNames.isEmpty &&
        _previewLandmarkCategory == null &&
        !clearedPreview) {
      return;
    }
    _draftMeasuringSeeker = null;
    _draftMeasuringLandmarks.clear();
    _draftMeasuringLandmarkNames.clear();
    _previewLandmarkCategory = null;
    _pendingSeekerReturnSheet = null;
    if (clearedPreview) _activeQuestionPreview = null;
    notifyListeners();
  }

  /// Updates the active Matching draft preview context (e.g. current district
  /// outline or landmark/airport category) without notifying unnecessarily.
  void setDraftMatchingContext({
    MatchingPreviewMode? mode,
    MeasuringCategory? landmarkCategory,
    DistrictBoundary? district,
  }) {
    final changed = _draftMatchingMode != mode ||
        _draftMatchingLandmarkCategory != landmarkCategory ||
        _draftPreviewDistrict?.id != district?.id;
    if (!changed) return;
    _draftMatchingMode = mode;
    _draftMatchingLandmarkCategory = landmarkCategory;
    _draftPreviewDistrict = district;
    notifyListeners();
  }

  /// Clears any unsubmitted Matching preview/draft state from the map.
  void clearDraftMatching() {
    final clearedPreview =
        _activeQuestionPreview == QuestionMapPreviewType.matching;
    if (_draftMeasuringSeeker == null &&
        _draftMatchingMode == null &&
        _draftMatchingLandmarkCategory == null &&
        _draftPreviewDistrict == null &&
        !clearedPreview) {
      return;
    }
    _draftMeasuringSeeker = null;
    _draftMatchingMode = null;
    _draftMatchingLandmarkCategory = null;
    _draftPreviewDistrict = null;
    _pendingSeekerReturnSheet = null;
    if (clearedPreview) _activeQuestionPreview = null;
    notifyListeners();
  }

  void setDraftTentacleCategory(TentacleCategory? category) {
    if (_draftPreviewTentacleCategory == category) return;
    _draftPreviewTentacleCategory = category;
    notifyListeners();
  }

  /// Clears any unsubmitted Tentacles preview/draft state from the map.
  void clearDraftTentacles() {
    final clearedPreview =
        _activeQuestionPreview == QuestionMapPreviewType.tentacles;
    if (_draftMeasuringSeeker == null &&
        _draftPreviewTentacleCategory == null &&
        !clearedPreview) {
      return;
    }
    _draftMeasuringSeeker = null;
    _draftPreviewTentacleCategory = null;
    _pendingSeekerReturnSheet = null;
    if (clearedPreview) _activeQuestionPreview = null;
    notifyListeners();
  }

  void setPendingSeekerReturnSheet(QuestionMapPreviewType? sheet) {
    _pendingSeekerReturnSheet = sheet;
  }

  /// Enters map preview mode for [type], hiding the bottom questions panel and
  /// terrain layer switcher while showing a "Go Back" banner.
  void startQuestionPreview(QuestionMapPreviewType type) {
    _activeQuestionPreview = type;
    notifyListeners();
  }

  /// Exits the map preview banner so the user can return to the question sheet
  /// while keeping the draft inputs intact.
  void pauseQuestionPreviewForReopen() {
    if (_activeQuestionPreview == null) return;
    _activeQuestionPreview = null;
    notifyListeners();
  }

  /// Cancels an active map preview and clears all unsubmitted question drafts.
  void cancelQuestionPreview() {
    clearQuestionDrafts();
  }

  void setDraftThermoStart(GeoPoint point) {
    _draftThermoStart = point;
    notifyListeners();
  }

  void setDraftThermoEnd(GeoPoint point) {
    _draftThermoEnd = point;
    notifyListeners();
  }

  void setDraftThermoTargetMeters(double? meters) {
    if (_draftThermoTargetMeters == meters) return;
    _draftThermoTargetMeters = meters;
    notifyListeners();
  }

  void setDraftMeasuringSeeker(GeoPoint point) {
    _draftMeasuringSeeker = point;
    notifyListeners();
  }

  void addDraftMeasuringLandmark(GeoPoint point, {String? label}) {
    _draftMeasuringLandmarks.add(point);
    _draftMeasuringLandmarkNames.add(
      (label != null && label.trim().isNotEmpty)
          ? label.trim()
          : 'Pin ${_draftMeasuringLandmarks.length}',
    );
    notifyListeners();
  }

  void removeDraftMeasuringLandmark(int index) {
    if (index < 0 || index >= _draftMeasuringLandmarks.length) return;
    _draftMeasuringLandmarks.removeAt(index);
    if (index < _draftMeasuringLandmarkNames.length) {
      _draftMeasuringLandmarkNames.removeAt(index);
    }
    notifyListeners();
  }

  void clearDraftMeasuringLandmarks() {
    _draftMeasuringLandmarks.clear();
    _draftMeasuringLandmarkNames.clear();
    _landmarkFetchError = null;
    notifyListeners();
  }

  void useLoadedStationsAsMeasuringLandmarks() {
    final stations = _activeGame.activeStations;
    if (stations.isEmpty) return;
    _draftMeasuringLandmarks
      ..clear()
      ..addAll(stations.map((s) => s.location));
    _draftMeasuringLandmarkNames
      ..clear()
      ..addAll(stations.map((s) => s.name));
    _landmarkFetchError = null;
    notifyListeners();
  }

  bool applyCachedLandmarksToMeasuringDraft(MeasuringCategory category) {
    _previewLandmarkCategory = category;
    final cached = _activeGame.landmarksForCategory(category);
    if (cached.isNotEmpty) {
      _draftMeasuringLandmarks
        ..clear()
        ..addAll(cached.map((l) => l.location));
      _draftMeasuringLandmarkNames
        ..clear()
        ..addAll(cached.map((l) => l.name));
      _landmarkFetchError = null;
      notifyListeners();
      return true;
    }
    if (category == MeasuringCategory.railStation &&
        _activeGame.activeStations.isNotEmpty) {
      useLoadedStationsAsMeasuringLandmarks();
      return true;
    }
    notifyListeners();
    return false;
  }

  Future<LandmarkFetchResult> fetchMeasuringLandmarks({
    required MeasuringCategory category,
    GeoPoint? seekerPosition,
    String customLabel = '',
  }) async {
    _isFetchingLandmarks = true;
    _landmarkFetchError = null;
    _landmarkFetchStatus = 'Loading ${category.label}s...';
    notifyListeners();

    final result = await _landmarkService.fetchLandmarks(
      category: category,
      seekerPosition: seekerPosition,
      regionPolygons: _activeGame.effectiveRegionPolygons,
      customQuery: customLabel,
    );

    _isFetchingLandmarks = false;
    _landmarkFetchStatus = null;
    if (result.isSuccess) {
      _draftMeasuringLandmarks
        ..clear()
        ..addAll(result.landmarks.map((l) => l.location));
      _draftMeasuringLandmarkNames
        ..clear()
        ..addAll(result.landmarks.map((l) => l.name));
      if (category != MeasuringCategory.custom) {
        final nextCache = Map<String, List<LandmarkPin>>.from(
          _activeGame.cachedLandmarks,
        )..[category.name] = result.landmarks;
        await _updateActiveGame(
          _activeGame.copyWith(cachedLandmarks: nextCache),
        );
      }
    } else {
      _landmarkFetchError = result.errorMessage;
    }
    notifyListeners();
    return result;
  }

  Future<Map<MeasuringCategory, LandmarkFetchResult>>
      preloadLandmarkCategories(List<MeasuringCategory> categories) async {
    final results = <MeasuringCategory, LandmarkFetchResult>{};
    if (isSetupLocked || !_activeGame.hasGameArea || categories.isEmpty) {
      return results;
    }

    _isFetchingLandmarks = true;
    _landmarkFetchError = null;
    final nextCache = Map<String, List<LandmarkPin>>.from(
      _activeGame.cachedLandmarks,
    );
    var nextWaterFeatures = _activeGame.waterFeatures;
    var nextElevationGrid = _activeGame.elevationGrid;

    for (var i = 0; i < categories.length; i++) {
      final category = categories[i];
      _landmarkFetchStatus =
          'Loading ${category.label} (${i + 1}/${categories.length})...';
      notifyListeners();

      if (i > 0) {
        await Future<void>.delayed(const Duration(milliseconds: 1050));
      }

      if (category == MeasuringCategory.seaLevel) {
        final elevRes = await _elevationService.fetchElevationGrid(
          regionPolygons: _activeGame.effectiveRegionPolygons,
        );
        if (elevRes.isSuccess && elevRes.grid != null) {
          nextElevationGrid = elevRes.grid;
          results[category] = LandmarkFetchResult.success([
            LandmarkPin(
              name: 'Sea Level Elevation',
              location: GeoPoint(
                (elevRes.grid!.minLat + elevRes.grid!.maxLat) / 2,
                (elevRes.grid!.minLng + elevRes.grid!.maxLng) / 2,
              ),
            ),
          ]);
        } else {
          results[category] = LandmarkFetchResult.failure(
            elevRes.errorMessage ?? 'Could not load elevation grid.',
          );
          _landmarkFetchError = elevRes.errorMessage;
        }
        continue;
      }

      if (category == MeasuringCategory.coastlineOrWater) {
        final waterRes = await _landmarkService.fetchWaterFeatures(
          regionPolygons: _activeGame.effectiveRegionPolygons,
        );
        if (waterRes.isSuccess) {
          nextWaterFeatures = waterRes.features;
          final repPins = [
            for (final wf in waterRes.features)
              if (wf.polylines.isNotEmpty && wf.polylines.first.isNotEmpty)
                LandmarkPin(name: wf.name, location: wf.polylines.first.first),
          ];
          results[category] = LandmarkFetchResult.success(repPins);
        } else {
          results[category] = LandmarkFetchResult.failure(
            waterRes.errorMessage ?? 'Could not load bodies of water.',
          );
          _landmarkFetchError = waterRes.errorMessage;
        }
        continue;
      }

      final res = await _landmarkService.fetchLandmarks(
        category: category,
        regionPolygons: _activeGame.effectiveRegionPolygons,
      );
      results[category] = res;
      if (res.isSuccess) {
        nextCache[category.name] = res.landmarks;
      } else {
        _landmarkFetchError = res.errorMessage;
      }
    }

    await _updateActiveGame(
      _activeGame.copyWith(
        cachedLandmarks: nextCache,
        waterFeatures: nextWaterFeatures,
        elevationGrid: nextElevationGrid,
      ),
    );
    _isFetchingLandmarks = false;
    _landmarkFetchStatus = null;
    notifyListeners();
    return results;
  }

  /// Loads all selected region API aspects (Train Stations, Districts,
  /// Landmarks, Bodies of Water, Sea Level) sequentially from a single trigger,
  /// updating [regionDataCurrentAspect], [regionDataLoadStatus], and progress
  /// counters as each aspect runs.
  Future<RegionDataLoadResult> loadSelectedRegionData({
    bool includeStations = false,
    bool includeDistricts = false,
    List<MeasuringCategory> landmarkCategories = const [],
    bool onlyMissing = true,
  }) async {
    final needStations =
        includeStations && (!onlyMissing || !isTrainStationsLoadedForRegion);
    final needDistricts =
        includeDistricts && (!onlyMissing || !isDistrictsLoadedForRegion);
    final neededLandmarks = onlyMissing
        ? landmarkCategories
            .where((c) => !isLandmarkCategoryLoadedForRegion(c))
            .toList()
        : List<MeasuringCategory>.from(landmarkCategories);

    final total = (needStations ? 1 : 0) +
        (needDistricts ? 1 : 0) +
        neededLandmarks.length;
    if (isSetupLocked || !_activeGame.hasGameArea || total == 0) {
      return const RegionDataLoadResult();
    }

    _isLoadingRegionData = true;
    _regionDataLoadCompleted = 0;
    _regionDataLoadTotal = total;
    _regionDataLoadErrors = const [];
    _stationFetchError = null;
    _landmarkFetchError = null;
    notifyListeners();

    int? stationsFetched;
    int? districtsFetched;
    final landmarkResults = <MeasuringCategory, LandmarkFetchResult>{};
    final errors = <String>[];
    var stepIndex = 0;
    var lastWasOsmCall = false;

    try {
      if (needStations) {
        stepIndex++;
        _regionDataCurrentAspect = 'Train Stations';
        _regionDataLoadStatus = 'Loading Train Stations ($stepIndex/$total)...';
        notifyListeners();

        final res = await fetchStationsInRegion();
        if (res.isSuccess) {
          stationsFetched = res.stations.length;
        } else if (res.errorMessage != null) {
          errors.add('Train Stations: ${res.errorMessage}');
        }
        lastWasOsmCall = true;
        _regionDataLoadCompleted = stepIndex;
        notifyListeners();
      }

      if (needDistricts) {
        if (lastWasOsmCall) {
          await Future<void>.delayed(const Duration(milliseconds: 600));
        }
        stepIndex++;
        _regionDataCurrentAspect = 'Districts';
        _regionDataLoadStatus = 'Loading Districts ($stepIndex/$total)...';
        notifyListeners();

        final fetched = await fetchDistrictsInRegion();
        districtsFetched = fetched.length;
        if (fetched.isEmpty) {
          _loadedEmptyRegionAspects.add('Districts');
        } else {
          _loadedEmptyRegionAspects.remove('Districts');
        }
        lastWasOsmCall = true;
        _regionDataLoadCompleted = stepIndex;
        notifyListeners();
      }

      if (neededLandmarks.isNotEmpty) {
        _isFetchingLandmarks = true;
        final nextCache = Map<String, List<LandmarkPin>>.from(
          _activeGame.cachedLandmarks,
        );
        var nextWaterFeatures = _activeGame.waterFeatures;
        var nextElevationGrid = _activeGame.elevationGrid;

        for (final category in neededLandmarks) {
          final isAwsOnly = category == MeasuringCategory.seaLevel;
          if (lastWasOsmCall && !isAwsOnly) {
            await Future<void>.delayed(const Duration(milliseconds: 1050));
          }
          stepIndex++;
          _regionDataCurrentAspect = category.label;
          _regionDataLoadStatus =
              'Loading ${category.label} ($stepIndex/$total)...';
          _landmarkFetchStatus = _regionDataLoadStatus;
          notifyListeners();

          if (category == MeasuringCategory.seaLevel) {
            final elevRes = await _elevationService.fetchElevationGrid(
              regionPolygons: _activeGame.effectiveRegionPolygons,
            );
            if (elevRes.isSuccess && elevRes.grid != null) {
              nextElevationGrid = elevRes.grid;
              landmarkResults[category] = LandmarkFetchResult.success([
                LandmarkPin(
                  name: 'Sea Level Elevation',
                  location: GeoPoint(
                    (elevRes.grid!.minLat + elevRes.grid!.maxLat) / 2,
                    (elevRes.grid!.minLng + elevRes.grid!.maxLng) / 2,
                  ),
                ),
              ]);
            } else {
              final err = elevRes.errorMessage ?? 'Could not load elevation.';
              landmarkResults[category] = LandmarkFetchResult.failure(err);
              errors.add('${category.label}: $err');
            }
            lastWasOsmCall = false;
          } else if (category == MeasuringCategory.coastlineOrWater) {
            final waterRes = await _landmarkService.fetchWaterFeatures(
              regionPolygons: _activeGame.effectiveRegionPolygons,
            );
            if (waterRes.isSuccess) {
              nextWaterFeatures = waterRes.features;
              if (waterRes.features.isEmpty) {
                _loadedEmptyRegionAspects.add(category.name);
              } else {
                _loadedEmptyRegionAspects.remove(category.name);
              }
              final repPins = [
                for (final wf in waterRes.features)
                  if (wf.polylines.isNotEmpty && wf.polylines.first.isNotEmpty)
                    LandmarkPin(
                      name: wf.name,
                      location: wf.polylines.first.first,
                    ),
              ];
              landmarkResults[category] = LandmarkFetchResult.success(repPins);
            } else {
              final err =
                  waterRes.errorMessage ?? 'Could not load bodies of water.';
              landmarkResults[category] = LandmarkFetchResult.failure(err);
              errors.add('${category.label}: $err');
            }
            lastWasOsmCall = true;
          } else {
            final res = await _landmarkService.fetchLandmarks(
              category: category,
              regionPolygons: _activeGame.effectiveRegionPolygons,
            );
            landmarkResults[category] = res;
            if (res.isSuccess) {
              nextCache[category.name] = res.landmarks;
            } else if (res.errorMessage != null) {
              errors.add('${category.label}: ${res.errorMessage}');
            }
            lastWasOsmCall = true;
          }

          await _updateActiveGame(
            _activeGame.copyWith(
              cachedLandmarks: nextCache,
              waterFeatures: nextWaterFeatures,
              elevationGrid: nextElevationGrid,
            ),
          );
          _regionDataLoadCompleted = stepIndex;
          notifyListeners();
        }
        _isFetchingLandmarks = false;
        _landmarkFetchStatus = null;
      }
    } finally {
      _isLoadingRegionData = false;
      _isFetchingLandmarks = false;
      _regionDataCurrentAspect = null;
      _regionDataLoadStatus = null;
      _landmarkFetchStatus = null;
      _regionDataLoadErrors = errors;
      if (!_isDisposed) {
        notifyListeners();
      }
    }

    return RegionDataLoadResult(
      stationsFetched: stationsFetched,
      districtsFetched: districtsFetched,
      landmarkResults: landmarkResults,
      errors: errors,
    );
  }

  /// Clears all API-loaded region data (API stations, districts, landmarks,
  /// bodies of water, and elevation grid) while keeping any custom station list.
  Future<void> clearAllLoadedRegionData() async {
    if (isSetupLocked) return;
    _stationsNeedsReload = false;
    _loadedEmptyRegionAspects.clear();
    await _updateActiveGame(
      _activeGame.copyWith(
        apiStations: const [],
        districts: const [],
        cachedLandmarks: const {},
        waterFeatures: const [],
        clearElevationGrid: true,
        clearStationsFetchedAt: true,
      ),
    );
    _regionDataLoadErrors = const [];
    notifyListeners();
  }

  /// Ensures the compact 20×20 elevation grid is loaded (lazily fetching it if
  /// not preloaded during Game Setup) so Sea Level questions can clip the map.
  Future<ElevationGrid?> ensureElevationGridLoaded() async {
    if (_activeGame.hasElevationGrid) return _activeGame.elevationGrid;
    if (!_activeGame.hasGameArea) return null;
    final res = await _elevationService.fetchElevationGrid(
      regionPolygons: _activeGame.effectiveRegionPolygons,
    );
    if (!res.isSuccess || res.grid == null) return null;
    await _updateActiveGame(_activeGame.copyWith(elevationGrid: res.grid));
    return res.grid;
  }

  /// Terrain layers that currently have data loaded. [MapTerrainLayer.standard]
  /// is always available; [MapTerrainLayer.seaLevel] only when the game has an
  /// elevation grid.
  List<MapTerrainLayer> get availableTerrainLayers => [
        MapTerrainLayer.standard,
        if (_activeGame.hasElevationGrid) MapTerrainLayer.seaLevel,
      ];

  /// The selected layer, falling back to Standard if its data is not loaded
  /// (visual only, not persisted).
  MapTerrainLayer get terrainLayer =>
      availableTerrainLayers.contains(_terrainLayer)
          ? _terrainLayer
          : MapTerrainLayer.standard;

  /// Switches the map terrain layer; ignored if that layer has no data loaded.
  void setTerrainLayer(MapTerrainLayer layer) {
    if (!availableTerrainLayers.contains(layer)) return;
    _terrainLayer = layer;
    notifyListeners();
  }

  /// Fetches exact elevation in meters for [point], falling back to the cached
  /// game elevation grid if offline.
  Future<double?> fetchElevationMeters(GeoPoint point) async {
    final live = await _elevationService.fetchSingleElevation(point);
    if (live != null) return live;
    return _activeGame.elevationGrid?.sampleMeters(point);
  }

  Future<void> clearCachedLandmarks() async {
    if (isSetupLocked ||
        (_activeGame.cachedLandmarks.isEmpty &&
            _activeGame.waterFeatures.isEmpty &&
            !_activeGame.hasElevationGrid)) {
      return;
    }
    await _updateActiveGame(
      _activeGame.copyWith(
        cachedLandmarks: const {},
        waterFeatures: const [],
        clearElevationGrid: true,
      ),
    );
    notifyListeners();
  }

  void clearQuestionDrafts() {
    _draftRadarCenter = null;
    _draftRadarRadiusMeters = null;
    _draftRadarIsCustom = false;
    _draftThermoStart = null;
    _draftThermoEnd = null;
    _draftThermoTargetMeters = null;
    _draftMeasuringSeeker = null;
    _draftMeasuringLandmarks.clear();
    _draftMeasuringLandmarkNames.clear();
    _previewLandmarkCategory = null;
    _draftMatchingMode = null;
    _draftMatchingLandmarkCategory = null;
    _draftPreviewDistrict = null;
    _draftPreviewTentacleCategory = null;
    _activeQuestionPreview = null;
    _pendingSeekerReturnSheet = null;
    _landmarkFetchError = null;
    _redoQuestions.clear();
    _activeTool = MapPlacementTool.none;
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Questions & Region Elimination
  // ---------------------------------------------------------------------------

  Future<void> addRadarQuestion({
    required GeoPoint center,
    required double radiusMeters,
    required bool isHit,
    String notes = '',
    int? answerAvailableAtEpochMs,
    bool isAwaitingHiderGps = false,
    bool isCustomRadius = false,
  }) async {
    final question = RadarQuestion(
      id: _uuid.v4(),
      createdAt: DateTime.now(),
      isActive: true,
      center: center,
      radiusMeters: radiusMeters,
      isHit: isHit,
      notes: notes,
      answerAvailableAtEpochMs: answerAvailableAtEpochMs,
      isAwaitingHiderGps: isAwaitingHiderGps,
      questionKey: TrackedQuestion.radarCostKey(
        radiusMeters,
        isCustom: isCustomRadius,
      ),
    );
    await _appendQuestion(question);
    _draftRadarCenter = null;
    _draftRadarRadiusMeters = null;
    _draftRadarIsCustom = false;
    if (_activeQuestionPreview == QuestionMapPreviewType.radar) {
      _activeQuestionPreview = null;
    }
  }

  Future<void> addThermometerQuestion({
    required GeoPoint start,
    required GeoPoint end,
    required bool isHotter,
    double? targetDistanceMeters,
    String notes = '',
    int? answerAvailableAtEpochMs,
    bool isAwaitingHiderGps = false,
  }) async {
    final question = ThermometerQuestion(
      id: _uuid.v4(),
      createdAt: DateTime.now(),
      isActive: true,
      start: start,
      end: end,
      isHotter: isHotter,
      targetDistanceMeters: targetDistanceMeters,
      notes: notes,
      answerAvailableAtEpochMs: answerAvailableAtEpochMs,
      isAwaitingHiderGps: isAwaitingHiderGps,
      questionKey: TrackedQuestion.thermometerCostKey(targetDistanceMeters),
    );
    await _appendQuestion(question);
    _draftThermoStart = null;
    _draftThermoEnd = null;
    _draftThermoTargetMeters = null;
    if (_activeQuestionPreview == QuestionMapPreviewType.thermometer) {
      _activeQuestionPreview = null;
    }
  }

  Future<void> addMeasuringQuestion({
    required GeoPoint seekerPosition,
    required List<GeoPoint> landmarks,
    required MeasuringCategory category,
    required bool isCloser,
    List<List<GeoPoint>> borderPolygons = const [],
    List<List<GeoPoint>> waterPolylines = const [],
    double? seekerElevationMeters,
    ElevationGrid? elevationGrid,
    String customLabel = '',
    String notes = '',
    int? answerAvailableAtEpochMs,
    bool isAwaitingHiderGps = false,
  }) async {
    final effectiveBorders = category == MeasuringCategory.border &&
            borderPolygons.isEmpty
        ? _activeGame.effectiveRegionPolygons
        : borderPolygons;
    final effectiveWater = category == MeasuringCategory.coastlineOrWater &&
            waterPolylines.isEmpty
        ? _activeGame.allWaterPolylines
        : waterPolylines;
    final effectiveGrid = category == MeasuringCategory.seaLevel
        ? (elevationGrid ?? _activeGame.elevationGrid)
        : null;
    final effectiveSeekerElevation = category == MeasuringCategory.seaLevel
        ? (seekerElevationMeters ?? effectiveGrid?.sampleMeters(seekerPosition))
        : null;
    final seaLevelPolygons = (category == MeasuringCategory.seaLevel &&
            effectiveGrid != null &&
            effectiveGrid.isValid &&
            effectiveSeekerElevation != null)
        ? MapGeometryEngine.buildElevationContourPolygons(
            grid: effectiveGrid,
            thresholdMeters: effectiveSeekerElevation,
            clipPolygons: _activeGame.effectiveRegionPolygons,
          )
        : const <GeoPolygon>[];
    final question = MeasuringQuestion(
      id: _uuid.v4(),
      createdAt: DateTime.now(),
      isActive: true,
      seekerPosition: seekerPosition,
      landmarks: List<GeoPoint>.from(landmarks),
      borderPolygons: effectiveBorders
          .map((ring) => List<GeoPoint>.from(ring))
          .toList(),
      waterPolylines: effectiveWater
          .map((line) => List<GeoPoint>.from(line))
          .toList(),
      seekerElevationMeters: effectiveSeekerElevation,
      elevationGrid: effectiveGrid,
      seaLevelPolygons: seaLevelPolygons,
      category: category,
      isCloser: isCloser,
      customLabel: customLabel,
      notes: notes,
      answerAvailableAtEpochMs: answerAvailableAtEpochMs,
      isAwaitingHiderGps: isAwaitingHiderGps,
    );
    await _appendQuestion(question);
    _draftMeasuringSeeker = null;
    _draftMeasuringLandmarks.clear();
    _draftMeasuringLandmarkNames.clear();
    _previewLandmarkCategory = null;
    _pendingSeekerReturnSheet = null;
    if (_activeQuestionPreview == QuestionMapPreviewType.measuring) {
      _activeQuestionPreview = null;
    }
    _landmarkFetchError = null;
  }

  Future<void> addMatchingQuestion({
    required GeoPoint seekerPosition,
    required List<GeoPoint> landmarks,
    required MeasuringCategory category,
    required bool isSame,
    String customLabel = '',
    String notes = '',
    int? answerAvailableAtEpochMs,
    bool isAwaitingHiderGps = false,
  }) async {
    final question = MatchingQuestion(
      id: _uuid.v4(),
      createdAt: DateTime.now(),
      isActive: true,
      seekerPosition: seekerPosition,
      landmarks: List<GeoPoint>.from(landmarks),
      category: category,
      isSame: isSame,
      customLabel: customLabel,
      notes: notes,
      answerAvailableAtEpochMs: answerAvailableAtEpochMs,
      isAwaitingHiderGps: isAwaitingHiderGps,
    );
    await _appendQuestion(question);
    _draftMeasuringSeeker = null;
    _draftMeasuringLandmarks.clear();
    _draftMeasuringLandmarkNames.clear();
    _draftMatchingMode = null;
    _draftMatchingLandmarkCategory = null;
    _draftPreviewDistrict = null;
    _pendingSeekerReturnSheet = null;
    if (_activeQuestionPreview == QuestionMapPreviewType.matching) {
      _activeQuestionPreview = null;
    }
    _landmarkFetchError = null;
  }

  /// Info about [point] built only from data already on the device (loaded
  /// regions, districts, elevation grid, stations). Instant and offline.
  GpsLocationInfo localLocationInfo(GeoPoint point) {
    String? city;
    for (final r in _activeGame.selectedRegions) {
      if (r.points.length >= 3 &&
          MapGeometryEngine.isPointInRing(point, r.points)) {
        city = r.name;
        break;
      }
    }

    final polygons = _activeGame.effectiveRegionPolygons;
    final GpsAreaStatus status;
    if (polygons.isEmpty) {
      status = GpsAreaStatus.noArea;
    } else if (MapGeometryEngine.isPointInValidRegion(point, _analysis)) {
      status = GpsAreaStatus.remaining;
    } else if (polygons.any(
      (ring) => ring.length >= 3 && MapGeometryEngine.isPointInRing(point, ring),
    )) {
      status = GpsAreaStatus.eliminated;
    } else {
      status = GpsAreaStatus.outside;
    }

    final station = findNearestStation(point);
    return GpsLocationInfo(
      position: point,
      city: city,
      district: findDistrictForPoint(point)?.name,
      elevationMeters: _activeGame.elevationGrid?.sampleMeters(point),
      nearestStationName: station?.name,
      nearestStationMeters:
          station == null ? null : GeoMath.haversineMeters(point, station.location),
      areaStatus: status,
      isMock: _useMockGps,
      updatedAt: _useMockGps ? null : _lastLocationFetchedAt,
    );
  }

  /// Completes [base] with city/district (reverse geocoding when the loaded
  /// region data doesn't cover [base].position) and elevation (live lookup when
  /// no cached grid covers it). Never throws.
  Future<GpsLocationInfo> resolveLocationInfo(
    GpsLocationInfo base, {
    bool reverseGeocode = true,
  }) async {
    String? city = base.city;
    String? district = base.district;
    if (reverseGeocode && (city == null || district == null)) {
      final rev = await _regionSearchService.reverseGeocode(base.position);
      city ??= rev?.city;
      district ??= rev?.district;
    }
    double? elevation = base.elevationMeters;
    elevation ??= await _elevationService.fetchSingleElevation(base.position);
    return base.copyWith(
      city: city,
      district: district,
      elevationMeters: elevation,
    );
  }

  DistrictBoundary? findDistrictForPoint(GeoPoint point) {
    for (final d in _activeGame.districts) {
      if (d.points.length >= 3 &&
          MapGeometryEngine.isPointInRing(point, d.points)) {
        return d;
      }
    }
    return null;
  }

  TrainStation? findNearestStation(
    GeoPoint point, [
    List<TrainStation>? stations,
  ]) {
    final list = stations ?? _activeGame.activeStations;
    if (list.isEmpty) return null;
    var best = list.first;
    var bestDist = GeoMath.haversineMeters(point, best.location);
    for (final station in list.skip(1)) {
      final d = GeoMath.haversineMeters(point, station.location);
      if (d < bestDist) {
        bestDist = d;
        best = station;
      }
    }
    return best;
  }

  Future<void> addDistrictMatchingQuestion({
    required GeoPoint seekerPosition,
    required DistrictBoundary district,
    required bool isSame,
    String notes = '',
    int? answerAvailableAtEpochMs,
    bool isAwaitingHiderGps = false,
  }) async {
    final question = MatchingQuestion(
      id: _uuid.v4(),
      createdAt: DateTime.now(),
      isActive: true,
      seekerPosition: seekerPosition,
      landmarks: const [],
      category: MeasuringCategory.custom,
      isSame: isSame,
      districtName: district.name,
      districtPolygon: List<GeoPoint>.from(district.points),
      notes: notes,
      answerAvailableAtEpochMs: answerAvailableAtEpochMs,
      isAwaitingHiderGps: isAwaitingHiderGps,
    );
    await _appendQuestion(question);
    _draftMeasuringSeeker = null;
    _draftMatchingMode = null;
    _draftMatchingLandmarkCategory = null;
    _draftPreviewDistrict = null;
    _pendingSeekerReturnSheet = null;
    if (_activeQuestionPreview == QuestionMapPreviewType.matching) {
      _activeQuestionPreview = null;
    }
    _landmarkFetchError = null;
  }

  Future<void> addStationNameLengthMatchingQuestion({
    required GeoPoint seekerPosition,
    required List<TrainStation> stations,
    required bool isSame,
    String notes = '',
    int? answerAvailableAtEpochMs,
    bool isAwaitingHiderGps = false,
  }) async {
    final question = MatchingQuestion(
      id: _uuid.v4(),
      createdAt: DateTime.now(),
      isActive: true,
      seekerPosition: seekerPosition,
      landmarks: stations.map((s) => s.location).toList(),
      landmarkNames: stations.map((s) => s.name).toList(),
      category: MeasuringCategory.railStation,
      isStationNameLength: true,
      isSame: isSame,
      notes: notes,
      answerAvailableAtEpochMs: answerAvailableAtEpochMs,
      isAwaitingHiderGps: isAwaitingHiderGps,
    );
    await _appendQuestion(question);
    _draftMeasuringSeeker = null;
    _draftMatchingMode = null;
    _draftMatchingLandmarkCategory = null;
    _draftPreviewDistrict = null;
    _pendingSeekerReturnSheet = null;
    if (_activeQuestionPreview == QuestionMapPreviewType.matching) {
      _activeQuestionPreview = null;
    }
    _landmarkFetchError = null;
  }

  Future<void> addTentacleQuestion({
    required GeoPoint seekerPosition,
    required TentacleCategory category,
    required List<LandmarkPin> inRangeCandidates,
    int? matchedCandidateIndex,
    String notes = '',
    int? answerAvailableAtEpochMs,
    bool isAwaitingHiderGps = false,
  }) async {
    final question = TentacleQuestion(
      id: _uuid.v4(),
      createdAt: DateTime.now(),
      isActive: true,
      seekerPosition: seekerPosition,
      radiusMeters: category.radiusMeters,
      category: category,
      candidateLocations: inRangeCandidates.map((p) => p.location).toList(),
      candidateNames: inRangeCandidates.map((p) => p.name).toList(),
      matchedCandidateIndex: matchedCandidateIndex,
      notes: notes,
      answerAvailableAtEpochMs: answerAvailableAtEpochMs,
      isAwaitingHiderGps: isAwaitingHiderGps,
    );
    await _appendQuestion(question);
    _draftMeasuringSeeker = null;
    _draftPreviewTentacleCategory = null;
    _pendingSeekerReturnSheet = null;
    if (_activeQuestionPreview == QuestionMapPreviewType.tentacles) {
      _activeQuestionPreview = null;
    }
    _landmarkFetchError = null;
  }

  /// Sends a Photo question for tracking & countdown notifications only.
  /// Photo questions are never answered automatically in-app — photos are sent
  /// via external chat messenger. When the timer expires, both Hiders and
  /// Seekers receive a push notification and in-app popup.
  Future<PhotoQuestion> addPhotoQuestion({
    required PhotoCategory category,
    String notes = '',
    int? answerAvailableAtEpochMs,
  }) async {
    final limitMinutes = _activeGame.effectivePhotoTimeLimitMinutes;
    final effectiveWaitMs = answerAvailableAtEpochMs ??
        (_debugDisableQuestionWait
            ? null
            : DateTime.now()
                .add(Duration(minutes: limitMinutes))
                .millisecondsSinceEpoch);
    final question = PhotoQuestion(
      id: _uuid.v4(),
      createdAt: DateTime.now(),
      isActive: true,
      category: category,
      timeLimitMinutes: limitMinutes,
      notes: notes,
      answerAvailableAtEpochMs: effectiveWaitMs,
    );
    await _appendQuestion(question);
    return question;
  }

  /// Filters preloaded landmarks of [category] to those within [category.radiusMeters]
  /// of [seekerPosition], sorted nearest-first.
  List<LandmarkPin> tentacleCandidatesInRange({
    required GeoPoint seekerPosition,
    required TentacleCategory category,
  }) {
    final all = _activeGame.landmarksForCategory(category.landmarkCategory);
    final inRange = all
        .where(
          (p) =>
              GeoMath.haversineMeters(seekerPosition, p.location) <=
              category.radiusMeters,
        )
        .toList()
      ..sort(
        (a, b) => GeoMath.haversineMeters(seekerPosition, a.location)
            .compareTo(GeoMath.haversineMeters(seekerPosition, b.location)),
      );
    return inRange;
  }

  // ---------------------------------------------------------------------------
  // Lobby (2-Group GPS Tracking & Auto-Answer)
  // ---------------------------------------------------------------------------

  GameLobbyState _withLocalPlayerUpserted(
    GameLobbyState lobby, {
    PlayerRole? roleOverride,
  }) {
    if (!lobby.enabled) return lobby;
    final id = lobby.localPlayerId.isNotEmpty
        ? lobby.localPlayerId
        : _lobbyClientId;
    final role = roleOverride ?? _activeGame.role;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final existingIdx = lobby.players.indexWhere((p) => p.id == id);
    final existing = existingIdx >= 0 ? lobby.players[existingIdx] : null;
    final hasGps = currentLocation != null ||
        (role == PlayerRole.hider
            ? lobby.hiderGroupGps != null
            : lobby.seekerGroupGps != null);
    final updatedPlayer = LobbyPlayer(
      id: id,
      name: lobby.playerName.trim().isEmpty
          ? (lobby.isHost ? 'Host' : 'Player')
          : lobby.playerName.trim(),
      role: role,
      isHost: lobby.isHost,
      joinedAtEpochMs: existing?.joinedAtEpochMs ?? nowMs,
      updatedAtEpochMs: nowMs,
      hasGps: hasGps,
    );
    final nextPlayers = List<LobbyPlayer>.from(lobby.players);
    if (existingIdx >= 0) {
      nextPlayers[existingIdx] = updatedPlayer;
    } else {
      nextPlayers.add(updatedPlayer);
    }
    return lobby.copyWith(
      localPlayerId: id,
      players: nextPlayers,
    );
  }

  List<LobbyPlayer> _mergePlayerUpdates(
    List<LobbyPlayer> current,
    List<LobbyPlayer> incoming, {
    required bool sortDeterministically,
  }) {
    final result = List<LobbyPlayer>.from(current);
    final newcomers = <LobbyPlayer>[];
    for (final p in incoming) {
      if (p.id.isEmpty || p.id == localPlayerId) continue;
      final idx = result.indexWhere((existing) => existing.id == p.id);
      if (idx >= 0) {
        if (p.updatedAtEpochMs >= result[idx].updatedAtEpochMs) {
          result[idx] = p.copyWith(
            joinedAtEpochMs: result[idx].joinedAtEpochMs > 0
                ? result[idx].joinedAtEpochMs
                : p.joinedAtEpochMs,
          );
        }
      } else {
        newcomers.add(p);
      }
    }
    int comparePlayers(LobbyPlayer a, LobbyPlayer b) {
      final joinedCmp = a.joinedAtEpochMs.compareTo(b.joinedAtEpochMs);
      if (joinedCmp != 0) return joinedCmp;
      final hostCmp = (a.isHost ? 0 : 1).compareTo(b.isHost ? 0 : 1);
      if (hostCmp != 0) return hostCmp;
      return a.id.compareTo(b.id);
    }

    if (sortDeterministically) {
      result.addAll(newcomers);
      result.sort(comparePlayers);
    } else {
      newcomers.sort(comparePlayers);
      result.addAll(newcomers);
    }
    return result;
  }

  bool get _isLobbyBackedOff =>
      _lobbyBackoffUntil != null && DateTime.now().isBefore(_lobbyBackoffUntil!);

  int _nextMonotonicControlTs() {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final next =
        nowMs > _lastAppliedControlTs ? nowMs : _lastAppliedControlTs + 1;
    _lastAppliedControlTs = next;
    return next;
  }

  void _queuePendingControlEvent(LobbyControlEvent event) {
    // Don't let a settings-only toggle overwrite a pending phase transition.
    if (_pendingControlEvent != null &&
        event.action == 'lobby_settings' &&
        _pendingControlEvent!.action != 'lobby_settings') {
      return;
    }
    _pendingControlEvent = event;
  }

  Future<LobbyPublishResult> _publishOrQueueControlEvent(
    LobbyControlEvent event,
  ) async {
    _appliedControlEventIds.add(event.effectiveEventId);
    if (event.ts > _lastAppliedControlTs) {
      _lastAppliedControlTs = event.ts;
    }
    final l = _activeGame.lobby;
    if (!l.enabled || !l.liveSyncEnabled || l.roomCode.trim().isEmpty) {
      return const LobbyPublishResult.success();
    }
    if (_isLobbyBackedOff) {
      _queuePendingControlEvent(event);
      final secsLeft =
          _lobbyBackoffUntil!.difference(DateTime.now()).inSeconds + 1;
      return LobbyPublishResult.failure(
        'Lobby rate-limited (HTTP 429). Update queued — retrying in ${secsLeft}s.',
        isRateLimited: true,
        retryAfterSeconds: secsLeft,
      );
    }
    final res = await _lobbySyncService.publishGameControl(
      roomCode: l.roomCode,
      relayBaseUrl: l.relayBaseUrl,
      event: event,
    );
    if (_isDisposed) return res;
    if (res.isSuccess) {
      if (_pendingControlEvent?.effectiveEventId == event.effectiveEventId) {
        _pendingControlEvent = null;
      }
    } else {
      _queuePendingControlEvent(event);
      if (res.isRateLimited) {
        _applyLobbyRateLimit(res.retryAfterSeconds);
      } else {
        _lobbySyncError = res.errorMessage;
      }
      notifyListeners();
    }
    return res;
  }

  Future<LobbyPublishResult> publishLobbyPresence({bool force = false}) async {
    final l = _activeGame.lobby;
    if (!l.enabled || l.roomCode.trim().isEmpty) {
      _hasPendingPresencePublish = false;
      return const LobbyPublishResult.failure(
        'Enable Lobby & set a room code first.',
      );
    }
    final syncedLobby = _withLocalPlayerUpserted(l);
    final self = syncedLobby.players
        .where((p) => p.id == syncedLobby.localPlayerId)
        .firstOrNull;
    if (self == null) {
      _hasPendingPresencePublish = false;
      return const LobbyPublishResult.success();
    }

    final sig =
        '${syncedLobby.roomCode}|${self.id}|${self.name}|${self.role.name}|${self.isHost}|${self.hasGps}';
    // Avoid redundant periodic presence POSTs when nothing has changed.
    if (!force &&
        !_hasPendingPresencePublish &&
        _lastPublishedPresenceSignature == sig) {
      return const LobbyPublishResult.success();
    }

    if (_isLobbyBackedOff) {
      _hasPendingPresencePublish = true;
      final secsLeft =
          _lobbyBackoffUntil!.difference(DateTime.now()).inSeconds + 1;
      return LobbyPublishResult.failure(
        'Lobby rate-limited (HTTP 429). Retrying in ${secsLeft}s.',
        isRateLimited: true,
        retryAfterSeconds: secsLeft,
      );
    }

    final res = await _lobbySyncService.publishPlayerPresence(
      roomCode: syncedLobby.roomCode,
      player: self,
      relayBaseUrl: syncedLobby.relayBaseUrl,
    );
    if (_isDisposed) return res;
    if (res.isSuccess) {
      _lastPublishedPresenceSignature = sig;
      _hasPendingPresencePublish = false;
    } else {
      _hasPendingPresencePublish = true;
      if (res.isRateLimited) {
        _applyLobbyRateLimit(res.retryAfterSeconds);
        notifyListeners();
      }
    }
    return res;
  }

  /// Host changes (or regenerates) the room code, notifies any
  /// connected players on the previous room code so they follow automatically,
  /// and automatically publishes the locked Game Setup & Host presence to the
  /// new room code.
  Future<LobbyPublishResult> changeHostRoomCode(String? newRoomCode) async {
    if (!_activeGame.lobby.isHost) {
      return const LobbyPublishResult.failure(
        'Only the Host can change the room code.',
      );
    }
    final oldCode = LobbySyncService.normalizeRoomCode(_activeGame.lobby.roomCode);
    final trimmed = LobbySyncService.normalizeRoomCode(newRoomCode ?? '');
    final nextCode =
        trimmed.isNotEmpty ? trimmed : LobbySyncService.generateRoomCode();

    if (oldCode.isNotEmpty &&
        oldCode != nextCode &&
        _activeGame.lobby.enabled &&
        _activeGame.lobby.liveSyncEnabled &&
        !_isLobbyBackedOff) {
      final nowMs = _nextMonotonicControlTs();
      final event = LobbyControlEvent(
        action: 'room_code_changed',
        phase: _activeGame.phase,
        roundNumber: _activeGame.roundNumber,
        ts: nowMs,
        eventId: _uuid.v4(),
        senderId: localPlayerId,
        newRoomCode: nextCode,
      );
      _appliedControlEventIds.add(event.effectiveEventId);
      await _lobbySyncService.publishGameControl(
        roomCode: oldCode,
        relayBaseUrl: _activeGame.lobby.relayBaseUrl,
        event: event,
      );
      if (_isDisposed) return const LobbyPublishResult.failure('Disposed');
    }

    _lastPollUnixSeconds = null;
    _lastPublishedPresenceSignature = null;
    _hasPendingSetupPublish = true;
    _hasPendingPresencePublish = true;
    await updateLobbyConfig(
      enabled: true,
      isHost: true,
      roomCode: nextCode,
      liveSyncEnabled: true,
    );
    final res = await publishGameSetupToLobby();
    if (res.isSuccess && !_isDisposed) {
      await publishLobbyPresence(force: true);
    }
    return res;
  }

  /// Persists the preferred sync server URL (e.g. a Firebase Realtime Database
  /// URL like `https://my-app-default-rtdb.europe-west1.firebasedatabase.app`)
  /// and applies it immediately to the active game.
  Future<void> setDefaultRelayBaseUrl(String rawUrl) async {
    final trimmed = rawUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final effective =
        trimmed.isEmpty ? GameLobbyState.defaultRelayBaseUrl : trimmed;
    _defaultRelayBaseUrl = effective;
    await _storage.saveDefaultRelayUrl(
      effective == GameLobbyState.defaultRelayBaseUrl ? '' : effective,
    );
    await updateLobbyConfig(relayBaseUrl: effective);
  }

  Future<LobbyPublishResult> hostLobby({
    String? roomCode,
    bool publishSetup = true,
  }) async {
    final requested = LobbySyncService.normalizeRoomCode(roomCode ?? '');
    final existing = LobbySyncService.normalizeRoomCode(_activeGame.lobby.roomCode);
    final code = requested.isNotEmpty
        ? requested
        : (existing.isNotEmpty
            ? existing
            : LobbySyncService.generateRoomCode());
    final effectiveRelay =
        _activeGame.lobby.relayBaseUrl == GameLobbyState.defaultRelayBaseUrl &&
                _defaultRelayBaseUrl != GameLobbyState.defaultRelayBaseUrl
            ? _defaultRelayBaseUrl
            : null;
    await updateLobbyConfig(
      enabled: true,
      isHost: true,
      roomCode: code,
      relayBaseUrl: effectiveRelay,
      liveSyncEnabled: true,
    );
    if (!publishSetup) {
      return const LobbyPublishResult.success();
    }
    final res = await publishGameSetupToLobby();
    if (res.isSuccess && !_isDisposed) {
      await publishLobbyPresence(force: true);
    }
    return res;
  }

  Future<GameImportResult> joinLobbyAndPullSetup(String roomCode) async {
    final clean = LobbySyncService.normalizeRoomCode(roomCode);
    if (clean.isEmpty) {
      return const GameImportResult.failure('Enter the host room code first.');
    }
    final effectiveRelay =
        _activeGame.lobby.relayBaseUrl == GameLobbyState.defaultRelayBaseUrl &&
                _defaultRelayBaseUrl != GameLobbyState.defaultRelayBaseUrl
            ? _defaultRelayBaseUrl
            : null;
    await updateLobbyConfig(
      enabled: true,
      isHost: false,
      roomCode: clean,
      relayBaseUrl: effectiveRelay,
      liveSyncEnabled: true,
    );
    final res = await pullGameSetupFromLobby();
    if (res.isSuccess && !_isDisposed) {
      await publishLobbyPresence(force: true);
    }
    return res;
  }

  /// Joins the lobby from a scanned/opened invite link. If a game is already
  /// running, the join happens in a fresh temporary game so the running game
  /// is restored untouched when the join fails.
  Future<GameImportResult> joinLobbyFromInvite(LobbyInvite invite) async {
    final hadRunningGame = isSetupLocked || phase != GamePhase.setup;
    final previousGameId = hadRunningGame ? _activeGame.id : null;
    String? tempGameId;
    if (hadRunningGame) {
      await createGame(
        name: 'Joined Hide & Seek Game',
        size: _activeGame.size,
      );
      tempGameId = _activeGame.id;
    }
    await updateLobbyConfig(
      enabled: true,
      isHost: false,
      relayBaseUrl: invite.relayBaseUrl,
    );
    final res = await joinLobbyAndPullSetup(invite.roomCode);
    if (!res.isSuccess && previousGameId != null) {
      await switchGame(previousGameId);
      if (tempGameId != null) {
        await deleteGame(tempGameId);
      }
    }
    return res;
  }

  /// Whether joining another lobby would abort a game that is already running.
  bool get wouldAbortGameOnJoin => isSetupLocked || phase != GamePhase.setup;

  Future<void> createLobbyRoom({String? roomCode}) async {
    await hostLobby(roomCode: roomCode, publishSetup: false);
  }

  Future<void> updateLobbyConfig({
    bool? enabled,
    bool? isHost,
    String? roomCode,
    String? playerName,
    String? relayBaseUrl,
    bool? liveSyncEnabled,
    bool? autoAnswerEnabled,
    bool? hideHiderPinFromSeeker,
    bool? debugModeEnabled,
  }) async {
    final rawNext = _activeGame.lobby.copyWith(
      enabled: enabled,
      isHost: isHost,
      roomCode: roomCode == null
          ? null
          : LobbySyncService.normalizeRoomCode(roomCode),
      playerName: playerName,
      relayBaseUrl: relayBaseUrl,
      liveSyncEnabled: liveSyncEnabled,
      autoAnswerEnabled: autoAnswerEnabled,
      hideHiderPinFromSeeker: hideHiderPinFromSeeker,
      debugModeEnabled: debugModeEnabled,
    );
    if (debugModeEnabled == false) {
      _clearLocalDebugOverrides();
    }
    final nextLobby = _withLocalPlayerUpserted(rawNext);
    if (relayBaseUrl != null && relayBaseUrl.trim().isNotEmpty) {
      final cleanRelay = relayBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
      if (cleanRelay != _defaultRelayBaseUrl) {
        _defaultRelayBaseUrl = cleanRelay;
        unawaited(
          _storage.saveDefaultRelayUrl(
            cleanRelay == GameLobbyState.defaultRelayBaseUrl ? '' : cleanRelay,
          ),
        );
      }
    }
    await _updateActiveGame(_activeGame.copyWith(lobby: nextLobby));
    _syncLobbyTicker();
    notifyListeners();
  }

  void _clearLocalDebugOverrides() {
    _debugRevealHiderToSeeker = false;
    _debugDisableQuestionWait = false;
    _useMockGps = false;
  }

  /// Host-only toggle for lobby Debug Mode. When enabled, all players in the
  /// lobby gain access to the Debug Menu; synced to joined clients.
  Future<LobbyPublishResult> setLobbyDebugMode(bool enabled) async {
    if (!_activeGame.lobby.isHost) {
      return const LobbyPublishResult.failure(
        'Only the Host can toggle Debug Mode.',
      );
    }
    if (!enabled) {
      _clearLocalDebugOverrides();
    }
    final nextLobby = _withLocalPlayerUpserted(
      _activeGame.lobby.copyWith(debugModeEnabled: enabled),
    );
    final nowMs = _nextMonotonicControlTs();
    await _updateActiveGame(_activeGame.copyWith(lobby: nextLobby));
    notifyListeners();

    return _publishOrQueueControlEvent(
      LobbyControlEvent(
        action: 'lobby_settings',
        phase: _activeGame.phase,
        roundNumber: _activeGame.roundNumber,
        ts: nowMs,
        eventId: _uuid.v4(),
        senderId: localPlayerId,
        debugModeEnabled: enabled,
      ),
    );
  }

  Future<LobbyPublishResult> _publishGroupLocationWithBackoff({
    required GameLobbyState lobby,
    required PlayerRole team,
    required GeoPoint location,
    required String playerName,
  }) async {
    if (_isLobbyBackedOff) {
      final secsLeft =
          _lobbyBackoffUntil!.difference(DateTime.now()).inSeconds + 1;
      return LobbyPublishResult.failure(
        'Lobby rate-limited (HTTP 429). Retrying in ${secsLeft}s.',
        isRateLimited: true,
        retryAfterSeconds: secsLeft,
      );
    }
    final res = await _lobbySyncService.publishGroupLocation(
      roomCode: lobby.roomCode,
      team: team,
      location: location,
      playerName: playerName,
      relayBaseUrl: lobby.relayBaseUrl,
    );
    if (_isDisposed) return res;
    if (res.isSuccess) {
      if (team == _activeGame.role) {
        _recordPublishedLocation(lobby.roomCode, team, location);
      }
    } else if (res.isRateLimited) {
      _applyLobbyRateLimit(res.retryAfterSeconds);
      notifyListeners();
    }
    return res;
  }

  Future<void> setGroupGpsManual({
    required PlayerRole team,
    required GeoPoint location,
    String? sender,
    bool publishIfLive = false,
  }) async {
    final reading = GroupGpsReading(
      location: location,
      updatedAt: DateTime.now(),
      updatedBy: sender ?? '${team.label} Group',
    );
    final rawNext = team == PlayerRole.seeker
        ? _activeGame.lobby.copyWith(seekerGroupGps: reading)
        : _activeGame.lobby.copyWith(hiderGroupGps: reading);
    final nextLobby = _withLocalPlayerUpserted(rawNext);
    final shouldRecomputePreview = team == PlayerRole.hider &&
        _activeGame.role == PlayerRole.hider &&
        _hiderPreviewPendingQuestionIds.isNotEmpty;
    await _updateActiveGame(
      _activeGame.copyWith(lobby: nextLobby),
      recompute: shouldRecomputePreview,
    );
    if (team == PlayerRole.hider) {
      await _resolveAwaitingGpsQuestionsIfPossible(
        publishToLobby: publishIfLive,
      );
    }
    if (publishIfLive &&
        nextLobby.enabled &&
        nextLobby.liveSyncEnabled &&
        nextLobby.roomCode.trim().isNotEmpty &&
        (team != _activeGame.role ||
            _shouldPublishLocation(nextLobby.roomCode, team, location))) {
      unawaited(
        _publishGroupLocationWithBackoff(
          lobby: nextLobby,
          team: team,
          location: location,
          playerName: reading.updatedBy,
        ),
      );
    }
    notifyListeners();
  }

  /// Applies the controller's Mock GPS position directly to [team] for debug/testing.
  Future<void> applyMockGpsToTeam(PlayerRole team) async {
    if (!_useMockGps) {
      final seed = _currentLocation ??
          _activeGame.hidingStation ??
          _activeGame.activeStations.firstOrNull?.location ??
          (_activeGame.effectiveRegionPolygons.isNotEmpty &&
                  _activeGame.effectiveRegionPolygons.first.isNotEmpty
              ? _activeGame.effectiveRegionPolygons.first.first
              : _mockGpsLocation);
      _useMockGps = true;
      _turnOffLiveGpsForMock();
      _mockGpsLocation = seed;
      _currentLocation = seed;
      _locationError = null;
    }
    await setGroupGpsManual(
      team: team,
      location: _mockGpsLocation,
      sender: 'Mock Debug',
      publishIfLive: true,
    );
  }

  bool _shouldPublishLocation(String roomCode, PlayerRole team, GeoPoint point) {
    final now = DateTime.now();
    if (_lastPublishedRoomCode != roomCode ||
        _lastPublishedTeam != team ||
        _lastPublishedLocation == null ||
        _lastPublishedAt == null) {
      return true;
    }
    if (now.difference(_lastPublishedAt!) >= const Duration(seconds: 180)) {
      return true;
    }
    return GeoMath.haversineMeters(_lastPublishedLocation!, point) >= 10.0;
  }

  void _recordPublishedLocation(
    String roomCode,
    PlayerRole team,
    GeoPoint point,
  ) {
    _lastPublishedRoomCode = roomCode;
    _lastPublishedTeam = team;
    _lastPublishedLocation = point;
    _lastPublishedAt = DateTime.now();
  }

  void _applyLobbyRateLimit(int? serverRetrySeconds) {
    _consecutiveLobby429s += 1;
    final exp = (25 * (1 << (_consecutiveLobby429s - 1))).clamp(25, 120);
    final delaySecs = (serverRetrySeconds != null && serverRetrySeconds > exp)
        ? serverRetrySeconds
        : exp;
    _lobbyBackoffUntil = DateTime.now().add(Duration(seconds: delaySecs));
    _lobbySyncError =
        'Lobby rate-limited (HTTP 429). Retrying automatically in ${delaySecs}s.';
  }

  Future<LobbyPollResult> syncLobbyNow({
    bool fetchLocationFirst = true,
    bool forcePoll = false,
    String? since,
  }) async {
    if (!_activeGame.lobby.enabled ||
        _activeGame.lobby.roomCode.trim().isEmpty) {
      return const LobbyPollResult.failure('Enable Lobby & set a room code first.');
    }

    final now = DateTime.now();
    if (!forcePoll &&
        _lobbyBackoffUntil != null &&
        now.isBefore(_lobbyBackoffUntil!)) {
      final secsLeft = _lobbyBackoffUntil!.difference(now).inSeconds + 1;
      return LobbyPollResult.failure(
        'Lobby rate-limited (HTTP 429). Retrying in ${secsLeft}s.',
        isRateLimited: true,
        retryAfterSeconds: secsLeft,
      );
    }

    _isSyncingLobby = true;
    _lobbySyncError = null;
    if (forcePoll) {
      _lobbyBackoffUntil = null;
    }
    notifyListeners();

    if (_hasPendingSetupPublish && _activeGame.lobby.isHost) {
      final setupRes = await publishGameSetupToLobby();
      if (_isDisposed) return const LobbyPollResult.failure('Disposed');
      if (setupRes.isRateLimited) {
        _isSyncingLobby = false;
        notifyListeners();
        return LobbyPollResult.failure(
          _lobbySyncError ?? setupRes.errorMessage!,
          isRateLimited: true,
          retryAfterSeconds: setupRes.retryAfterSeconds,
        );
      }
    }

    if (_pendingControlEvent != null) {
      final ctrlRes = await _publishOrQueueControlEvent(_pendingControlEvent!);
      if (_isDisposed) return const LobbyPollResult.failure('Disposed');
      if (ctrlRes.isRateLimited) {
        _isSyncingLobby = false;
        notifyListeners();
        return LobbyPollResult.failure(
          _lobbySyncError ?? ctrlRes.errorMessage!,
          isRateLimited: true,
          retryAfterSeconds: ctrlRes.retryAfterSeconds,
        );
      }
    }

    if (_hasPendingQuestionsPublish) {
      await _publishQuestionsToLobby();
      if (_isDisposed) return const LobbyPollResult.failure('Disposed');
      if (_isLobbyBackedOff) {
        _isSyncingLobby = false;
        notifyListeners();
        return LobbyPollResult.failure(
          _lobbySyncError ?? 'Lobby rate-limited (HTTP 429).',
          isRateLimited: true,
          retryAfterSeconds:
              _lobbyBackoffUntil!.difference(DateTime.now()).inSeconds + 1,
        );
      }
    }

    if (_activeGame.lobby.liveSyncEnabled &&
        (_hasPendingPresencePublish ||
            (_activeGame.phase == GamePhase.lobby &&
                _lastPublishedPresenceSignature == null))) {
      final pres = await publishLobbyPresence();
      if (_isDisposed) return const LobbyPollResult.failure('Disposed');
      if (pres.isRateLimited) {
        _isSyncingLobby = false;
        notifyListeners();
        return LobbyPollResult.failure(
          _lobbySyncError ?? pres.errorMessage!,
          isRateLimited: true,
          retryAfterSeconds: pres.retryAfterSeconds,
        );
      }
    }

    if (fetchLocationFirst) {
      final isStale = _lastLocationFetchedAt == null ||
          DateTime.now().difference(_lastLocationFetchedAt!) >=
              const Duration(seconds: 60);
      final needsFreshFetch = !_useMockGps &&
          _locationStreamSub == null &&
          (_currentLocation == null || isStale);
      final loc = needsFreshFetch
          ? (await fetchCurrentLocation() ?? currentLocation)
          : (currentLocation ?? await fetchCurrentLocation());
      if (loc != null) {
        await _recordOwnGroupLocation(loc, publishIfLive: false);
        if (_shouldPublishLocation(
          _activeGame.lobby.roomCode,
          _activeGame.role,
          loc,
        )) {
          final pub = await _lobbySyncService.publishGroupLocation(
            roomCode: _activeGame.lobby.roomCode,
            team: _activeGame.role,
            location: loc,
            playerName: _activeGame.lobby.playerName,
            relayBaseUrl: _activeGame.lobby.relayBaseUrl,
          );
          if (pub.isSuccess) {
            _recordPublishedLocation(
              _activeGame.lobby.roomCode,
              _activeGame.role,
              loc,
            );
          } else if (pub.isRateLimited) {
            _isSyncingLobby = false;
            _applyLobbyRateLimit(pub.retryAfterSeconds);
            notifyListeners();
            return LobbyPollResult.failure(
              _lobbySyncError!,
              isRateLimited: true,
              retryAfterSeconds: pub.retryAfterSeconds,
            );
          }
        }
      }
    }

    final overlapSince = _lastPollUnixSeconds != null
        ? (_lastPollUnixSeconds! > 10 ? _lastPollUnixSeconds! - 10 : 0)
            .toString()
        : '30m';
    final effectiveSince = since ?? overlapSince;
    final poll = await _lobbySyncService.pollRoom(
      roomCode: _activeGame.lobby.roomCode,
      relayBaseUrl: _activeGame.lobby.relayBaseUrl,
      since: effectiveSince,
    );
    if (_isDisposed) return poll;
    _isSyncingLobby = false;

    if (poll.isSuccess) {
      _consecutiveLobby429s = 0;
      _lobbyBackoffUntil = null;
      if (poll.latestServerEventTimeSeconds != null) {
        _lastPollUnixSeconds = poll.latestServerEventTimeSeconds;
      }
      var nextLobby = _withLocalPlayerUpserted(_activeGame.lobby);
      if (poll.seekerGps != null &&
          (nextLobby.seekerGroupGps == null ||
              !poll.seekerGps!.updatedAt
                  .isBefore(nextLobby.seekerGroupGps!.updatedAt))) {
        nextLobby = nextLobby.copyWith(seekerGroupGps: poll.seekerGps);
      }
      if (poll.hiderGps != null &&
          (nextLobby.hiderGroupGps == null ||
              !poll.hiderGps!.updatedAt
                  .isBefore(nextLobby.hiderGroupGps!.updatedAt))) {
        nextLobby = nextLobby.copyWith(hiderGroupGps: poll.hiderGps);
      }
      if (poll.playerUpdates != null && poll.playerUpdates!.isNotEmpty) {
        nextLobby = nextLobby.copyWith(
          players: _mergePlayerUpdates(
            nextLobby.players,
            poll.playerUpdates!,
            sortDeterministically: _activeGame.roundNumber == 1 &&
                _activeGame.phase == GamePhase.lobby,
          ),
        );
      }

      var nextPhase = _activeGame.phase;
      var nextRoundNumber = _activeGame.roundNumber;
      var nextRole = _activeGame.role;
      var nextSetupComplete = _activeGame.isSetupComplete;
      var nextHidingStation = _activeGame.hidingStation;
      var clearHidingStation = false;
      var roundWasReset = false;
      CountdownTimerState? syncedHidingTimer;

      final incomingControls = poll.controlEvents ??
          (poll.controlEvent != null
              ? <LobbyControlEvent>[poll.controlEvent!]
              : const <LobbyControlEvent>[]);
      for (final control in incomingControls) {
        final eventId = control.effectiveEventId;
        if (_appliedControlEventIds.contains(eventId)) continue;
        _appliedControlEventIds.add(eventId);
        if (control.ts > _lastAppliedControlTs) {
          _lastAppliedControlTs = control.ts;
        }
        // Events originated by this device were already applied locally.
        if (control.senderId.isNotEmpty && control.senderId == localPlayerId) {
          continue;
        }
        if (control.debugModeEnabled != null) {
          nextLobby = nextLobby.copyWith(
            debugModeEnabled: control.debugModeEnabled!,
          );
          if (!control.debugModeEnabled!) {
            _clearLocalDebugOverrides();
          }
        }
        if (control.action == 'lobby_settings') {
          continue;
        }
        if (control.action == 'room_code_changed') {
          final migrated = control.newRoomCode?.trim().toUpperCase();
          if (migrated != null &&
              migrated.isNotEmpty &&
              migrated != nextLobby.roomCode) {
            nextLobby = nextLobby.copyWith(roomCode: migrated);
            _lastPollUnixSeconds = null;
            _lastPublishedPresenceSignature = null;
            _hasPendingPresencePublish = true;
          }
          continue;
        }

        if (control.action == 'round_over') {
          nextPhase = control.phase;
          nextRoundNumber = control.roundNumber;
          if (control.phase != GamePhase.setup) {
            nextSetupComplete = true;
          }
          // Round-over is the ONLY event that authoritatively rotates teams.
          if (control.players != null && control.players!.isNotEmpty) {
            final selfEntry = control.players!
                .where((p) => p.id == localPlayerId)
                .firstOrNull;
            if (selfEntry != null) {
              nextRole = selfEntry.role;
            }
            nextLobby = _withLocalPlayerUpserted(
              nextLobby.copyWith(players: control.players),
              roleOverride: nextRole,
            );
          }
          nextHidingStation = null;
          clearHidingStation = true;
          roundWasReset = true;
          _lastPublishedPresenceSignature = null;
          if (control.ts > _lastSyncedQuestionsUpdatedAtMs) {
            _lastSyncedQuestionsUpdatedAtMs = control.ts;
          }
          _redoQuestions.clear();
          _hiderPreviewPendingQuestionIds.clear();
          _pendingClearedCurseAlerts.clear();
          _pendingSeekerCurseAlerts.clear();
          _notifiedSeekerCurseIds.clear();
          _pendingSeekerAnswerAlerts.clear();
          _pendingHiderAnswerAlerts.clear();
        } else if (control.action == 'start_game') {
          nextPhase = control.phase;
          nextRoundNumber = control.roundNumber;
          if (control.phase != GamePhase.setup) {
            nextSetupComplete = true;
          }
          // Merge other players without ever overwriting local player's chosen role
          // or dropping players that joined right before Start Game.
          if (control.players != null && control.players!.isNotEmpty) {
            nextLobby = nextLobby.copyWith(
              players: _mergePlayerUpdates(
                nextLobby.players,
                control.players!,
                sortDeterministically: false,
              ),
            );
          }
          nextHidingStation = null;
          clearHidingStation = true;
          final totalSecs = _activeGame.effectiveHidingPeriodMinutes * 60;
          if (control.phase == GamePhase.hiding) {
            final nowMs = DateTime.now().millisecondsSinceEpoch;
            final endsAt =
                control.hidingEndsAtEpochMs ?? (control.ts + totalSecs * 1000);
            final remSecs = ((endsAt - nowMs) / 1000).ceil().clamp(0, totalSecs);
            if (remSecs <= 0) {
              nextPhase = GamePhase.selectingZone;
              syncedHidingTimer = CountdownTimerState(
                totalSeconds: totalSecs,
                remainingSeconds: 0,
                isRunning: false,
              );
            } else {
              syncedHidingTimer = CountdownTimerState(
                totalSeconds: totalSecs,
                remainingSeconds: remSecs,
                isRunning: true,
                lastStartedAtEpochMs: nowMs,
              );
            }
          }
        } else if (control.action == 'hiding_timer_aborted') {
          // Never overwrite teams/roles when skipping the hiding countdown.
          nextPhase = GamePhase.selectingZone;
          nextRoundNumber = control.roundNumber;
          nextSetupComplete = true;
          final totalSecs = _activeGame.effectiveHidingPeriodMinutes * 60;
          syncedHidingTimer = CountdownTimerState(
            totalSeconds: totalSecs,
            remainingSeconds: 0,
            isRunning: false,
          );
        } else if (control.action == 'zone_selected') {
          // Never overwrite teams/roles when the Hiding Zone is confirmed.
          nextPhase = GamePhase.playing;
          nextRoundNumber = control.roundNumber;
          nextSetupComplete = true;
          // Keep the Hiding Zone strictly secret from Seekers.
          if (nextRole == PlayerRole.hider && control.hidingStation != null) {
            nextHidingStation = control.hidingStation;
            clearHidingStation = false;
          } else if (nextRole == PlayerRole.seeker) {
            nextHidingStation = null;
            clearHidingStation = true;
          }
        } else {
          nextPhase = control.phase;
          nextRoundNumber = control.roundNumber;
          if (control.phase != GamePhase.setup) {
            nextSetupComplete = true;
          }
        }
      }
      nextLobby = _withLocalPlayerUpserted(nextLobby, roleOverride: nextRole);

      var nextQuestions = roundWasReset
          ? const <TrackedQuestion>[]
          : _activeGame.questions;
      var nextCards = roundWasReset
          ? const <HiderCard>[]
          : _activeGame.cards;
      var questionsChanged = roundWasReset;
      final incomingQuestions = poll.sharedQuestions;
      final incomingCards = poll.sharedCards;
      final incomingTs = poll.sharedQuestionsUpdatedAtMs ?? 0;
      final incomingBatchId = poll.sharedQuestionsBatchId;
      final fromSelf = poll.sharedQuestionsClientId != null &&
          poll.sharedQuestionsClientId == _lobbyClientId;
      final hasBatchId = incomingBatchId != null && incomingBatchId.isNotEmpty;
      final isNewQuestionsUpdate = hasBatchId
          ? !_appliedQuestionsBatchIds.contains(incomingBatchId)
          : incomingTs > _lastSyncedQuestionsUpdatedAtMs;
      if (incomingQuestions != null &&
          !fromSelf &&
          !_hasPendingQuestionsPublish &&
          isNewQuestionsUpdate) {
        if (incomingTs > _lastSyncedQuestionsUpdatedAtMs) {
          _lastSyncedQuestionsUpdatedAtMs = incomingTs;
        }
        if (hasBatchId) {
          _appliedQuestionsBatchIds.add(incomingBatchId);
        }
        nextQuestions = incomingQuestions;
        if (incomingCards != null) {
          if (nextRole == PlayerRole.hider) {
            for (final card in incomingCards) {
              if (card.type == DeckCardType.curse &&
                  card.isPlayed &&
                  card.clearedByRole == PlayerRole.seeker.name &&
                  !_acknowledgedClearedCurseIds.contains(card.id) &&
                  !_pendingClearedCurseAlerts.any((a) => a.id == card.id)) {
                _pendingClearedCurseAlerts.add(card);
              }
            }
          } else if (nextRole == PlayerRole.seeker) {
            final prevActiveCurseIds = _activeGame.cards
                .where((c) => c.type == DeckCardType.curse && !c.isPlayed)
                .map((c) => c.id)
                .toSet();
            for (final card in incomingCards) {
              if (card.type == DeckCardType.curse &&
                  !card.isPlayed &&
                  !prevActiveCurseIds.contains(card.id) &&
                  !_notifiedSeekerCurseIds.contains(card.id)) {
                _notifiedSeekerCurseIds.add(card.id);
                if (!_pendingSeekerCurseAlerts.any((a) => a.id == card.id)) {
                  _pendingSeekerCurseAlerts.add(card);
                }
                final body = card.description.trim().isNotEmpty
                    ? card.description.trim()
                    : 'The Hider played a curse! Check the Curses tab.';
                unawaited(
                  _notificationService.showPush(
                    id: curseReceivedNotificationId(card.id),
                    title: 'Curse Played: ${card.name}',
                    body: body,
                    ongoing: false,
                    autoCancel: false,
                    payload: 'curse:${card.id}',
                  ),
                );
              }
            }
          }
          nextCards = incomingCards;
        }
        questionsChanged = true;
      }

      CountdownTimerState? syncedTimer;
      if (questionsChanged) {
        final maxWait = nextQuestions.fold<int>(
          0,
          (m, q) =>
              q.answerWaitRemainingSeconds > m ? q.answerWaitRemainingSeconds : m,
        );
        if (maxWait > 0 && !_debugDisableQuestionWait) {
          syncedTimer = CountdownTimerState(
            totalSeconds: 300,
            remainingSeconds: maxWait,
            isRunning: true,
            lastStartedAtEpochMs: DateTime.now().millisecondsSinceEpoch,
          );
        } else {
          syncedTimer = const CountdownTimerState(
            totalSeconds: 300,
            remainingSeconds: 300,
            isRunning: false,
          );
        }
      }

      final prevQuestions = _activeGame.questions;
      _lastLobbySyncAt = DateTime.now();
      final hidingSeconds = _activeGame.effectiveHidingPeriodMinutes * 60;
      final shouldRecomputeForPreview = _activeGame.role == PlayerRole.hider &&
          _hiderPreviewPendingQuestionIds.isNotEmpty &&
          poll.hiderGps != null;
      await _updateActiveGame(
        _activeGame.copyWith(
          role: nextRole,
          isSetupComplete: nextSetupComplete,
          phase: nextPhase,
          roundNumber: nextRoundNumber,
          hidingStation: nextHidingStation,
          clearHidingStation: clearHidingStation,
          lobby: nextLobby,
          questions: nextQuestions,
          cards: nextCards,
          hidingTimer: roundWasReset
              ? CountdownTimerState(
                  totalSeconds: hidingSeconds,
                  remainingSeconds: hidingSeconds,
                  isRunning: false,
                )
              : syncedHidingTimer,
          questionTimer: roundWasReset
              ? const CountdownTimerState(
                  totalSeconds: 300,
                  remainingSeconds: 300,
                  isRunning: false,
                )
              : syncedTimer,
          runElapsedSeconds: roundWasReset ? 0 : null,
          runTimerRunning: roundWasReset ? false : null,
          clearRunStart: roundWasReset,
        ),
        recompute: questionsChanged || shouldRecomputeForPreview,
      );
      if (questionsChanged) {
        _notifyQuestionChanges(
          previous: prevQuestions,
          next: nextQuestions,
          fromLobbySync: true,
        );
      } else {
        _reconcilePendingQuestionNotifications();
      }
      if (questionsChanged || syncedHidingTimer != null) {
        _syncTicker();
      }
      _syncBackgroundLocationTracking();
      await _resolveAwaitingGpsQuestionsIfPossible();
    } else {
      if (poll.isRateLimited) {
        _applyLobbyRateLimit(poll.retryAfterSeconds);
      } else {
        _lobbySyncError = poll.errorMessage;
      }
    }

    notifyListeners();
    return poll;
  }

  Future<LobbyPublishResult> publishGameSetupToLobby() async {
    if (!_activeGame.lobby.enabled ||
        _activeGame.lobby.roomCode.trim().isEmpty) {
      _hasPendingSetupPublish = false;
      return const LobbyPublishResult.failure(
        'Enable Lobby & set a room code first.',
      );
    }
    if (_isLobbyBackedOff) {
      _hasPendingSetupPublish = true;
      final secsLeft =
          _lobbyBackoffUntil!.difference(DateTime.now()).inSeconds + 1;
      return LobbyPublishResult.failure(
        'Lobby rate-limited (HTTP 429). Retrying in ${secsLeft}s.',
        isRateLimited: true,
        retryAfterSeconds: secsLeft,
      );
    }
    final wasSyncing = _isSyncingLobby;
    _isSyncingLobby = true;
    _lobbySyncError = null;
    notifyListeners();

    final res = await _lobbySyncService.publishGameSetup(
      roomCode: _activeGame.lobby.roomCode,
      game: _activeGame,
      relayBaseUrl: _activeGame.lobby.relayBaseUrl,
    );
    if (_isDisposed) return res;
    _isSyncingLobby = wasSyncing;
    if (!res.isSuccess) {
      _hasPendingSetupPublish = true;
      if (res.isRateLimited) {
        _applyLobbyRateLimit(res.retryAfterSeconds);
      } else {
        _lobbySyncError = res.errorMessage;
      }
    } else {
      _hasPendingSetupPublish = false;
      _lastLobbySyncAt = DateTime.now();
    }
    notifyListeners();
    return res;
  }

  Future<GameImportResult> pullGameSetupFromLobby() async {
    final poll = await syncLobbyNow(
      fetchLocationFirst: false,
      forcePoll: true,
      since: '12h',
    );
    if (!poll.isSuccess) {
      return GameImportResult.failure(poll.errorMessage);
    }
    if (poll.sharedGameJson == null) {
      return const GameImportResult.failure(
        'No shared game setup found in this lobby yet.',
      );
    }
    final decoded = _transferService.decodeGames(
      poll.sharedGameJson!,
      idGenerator: _uuid.v4,
    );
    if (!decoded.isSuccess) return decoded;

    final shared = decoded.games.first;
    final nextPhase = _activeGame.phase == GamePhase.setup
        ? GamePhase.lobby
        : _activeGame.phase;
    final mergedLobby = _withLocalPlayerUpserted(
      _activeGame.lobby.copyWith(
        debugModeEnabled: poll.controlEvent?.debugModeEnabled ??
            shared.lobby.debugModeEnabled,
        seekerGroupGps: poll.seekerGps ?? _activeGame.lobby.seekerGroupGps,
        hiderGroupGps: poll.hiderGps ?? _activeGame.lobby.hiderGroupGps,
        players: poll.playerUpdates != null
            ? _mergePlayerUpdates(
                _activeGame.lobby.players,
                poll.playerUpdates!,
                sortDeterministically: _activeGame.roundNumber == 1 &&
                    nextPhase == GamePhase.lobby,
              )
            : _activeGame.lobby.players,
      ),
    );
    final merged = shared.copyWith(
      role: _activeGame.role,
      questions: poll.sharedQuestions ?? _activeGame.questions,
      cards: poll.sharedCards ?? _activeGame.cards,
      lobby: mergedLobby,
      isSetupComplete: true,
      phase: nextPhase,
      roundNumber: _activeGame.roundNumber,
    );
    await _updateActiveGame(merged, recompute: true);
    _syncLobbyTicker();
    notifyListeners();
    return GameImportResult.success([merged]);
  }

  int? _newQuestionAnswerAvailableAtMs() => _debugDisableQuestionWait
      ? null
      : DateTime.now().add(const Duration(minutes: 5)).millisecondsSinceEpoch;

  /// Evaluates [q] against [hiderPos] without mutating state (works for both
  /// awaiting-GPS questions and live re-evaluation during the 5-minute window).
  TrackedQuestion _evaluateQuestionAgainstHiderPos(
    TrackedQuestion q,
    GeoPoint hiderPos, {
    required bool clearAnswerWait,
  }) {
    switch (q) {
      case RadarQuestion r:
        final eval = AutoAnswerEngine.evaluateRadar(
          center: r.center,
          radiusMeters: r.radiusMeters,
          hiderPosition: hiderPos,
        );
        return r.copyWith(
          positiveOutcome: eval.isHit,
          isAwaitingHiderGps: false,
          clearAnswerWait: clearAnswerWait,
        );
      case ThermometerQuestion t:
        final eval = AutoAnswerEngine.evaluateThermometer(
          start: t.start,
          end: t.end,
          hiderPosition: hiderPos,
        );
        return t.copyWith(
          positiveOutcome: eval.isHotter,
          isAwaitingHiderGps: false,
          clearAnswerWait: clearAnswerWait,
        );
      case MeasuringQuestion m:
        final eval = AutoAnswerEngine.evaluateMeasuring(
          seekerPosition: m.seekerPosition,
          hiderPosition: hiderPos,
          landmarks: m.landmarks,
          borderPolygons: m.borderPolygons,
          waterPolylines: m.waterPolylines,
          seekerElevationMeters: m.seekerElevationMeters,
          elevationGrid: m.elevationGrid ?? _activeGame.elevationGrid,
        );
        if (eval == null) return q;
        return m.copyWith(
          positiveOutcome: eval.isCloser,
          isAwaitingHiderGps: false,
          clearAnswerWait: clearAnswerWait,
        );
      case MatchingQuestion m:
        if (m.isDistrictMatch) {
          final same = m.districtPolygon.length >= 3 &&
              MapGeometryEngine.isPointInRing(hiderPos, m.districtPolygon);
          return m.copyWith(
            positiveOutcome: same,
            isAwaitingHiderGps: false,
            clearAnswerWait: clearAnswerWait,
          );
        }
        if (m.isStationNameLength) {
          final eval = AutoAnswerEngine.evaluateMatchingStationNameLength(
            seekerPosition: m.seekerPosition,
            hiderPosition: hiderPos,
            stationLocations: m.landmarks,
            stationNames: m.landmarkNames,
          );
          if (eval == null) return q;
          return m.copyWith(
            positiveOutcome: eval.isSame,
            isAwaitingHiderGps: false,
            clearAnswerWait: clearAnswerWait,
          );
        }
        final eval = AutoAnswerEngine.evaluateMatchingLandmark(
          seekerPosition: m.seekerPosition,
          hiderPosition: hiderPos,
          landmarks: m.landmarks,
        );
        if (eval == null) return q;
        return m.copyWith(
          positiveOutcome: eval.isSame,
          isAwaitingHiderGps: false,
          clearAnswerWait: clearAnswerWait,
        );
      case TentacleQuestion t:
        final eval = AutoAnswerEngine.evaluateTentacles(
          seekerPosition: t.seekerPosition,
          hiderPosition: hiderPos,
          radiusMeters: t.radiusMeters,
          candidateLocations: t.candidateLocations,
          candidateNames: t.candidateNames,
        );
        return t.copyWith(
          matchedCandidateIndex: eval.matchedIndex,
          clearMatchedCandidate: !eval.isInRange,
          isAwaitingHiderGps: false,
          clearAnswerWait: clearAnswerWait,
        );
      case PhotoQuestion p:
        return p.copyWith(clearAnswerWait: clearAnswerWait);
    }
  }

  /// Returns the live GPS-evaluated answer label for a pending question [q]
  /// based on the Hider's current GPS position (or `null` if awaiting GPS).
  String? livePendingAnswerLabel(TrackedQuestion q) {
    if (q is PhotoQuestion) return null;
    final hiderPos = effectiveHiderGroupLocation;
    if (hiderPos != null && q.isWaitingForAnswer) {
      return _evaluateQuestionAgainstHiderPos(
        q,
        hiderPos,
        clearAnswerWait: false,
      ).answerLabel;
    }
    if (q.isAwaitingHiderGps) return null;
    return q.answerLabel;
  }

  /// Evaluates questions that were **held** past the 5-minute countdown due to
  /// missing Hider GPS (`isHeldForMissingGps`, or when Debug Skip Wait is on)
  /// as soon as Hider GPS arrives. Questions whose 5-minute timer is still
  /// running are NOT answered early so the Hider can move and choose when to answer.
  Future<void> _resolveAwaitingGpsQuestionsIfPossible({
    bool publishToLobby = true,
  }) async {
    final hiderPos = effectiveHiderGroupLocation;
    if (hiderPos == null) return;
    final hasReadyHeld = _activeGame.questions.any(
      (q) =>
          q.isAwaitingHiderGps &&
          (q.isHeldForMissingGps || _debugDisableQuestionWait),
    );
    if (!hasReadyHeld) return;

    final prevQuestions = _activeGame.questions;
    var anyChanged = false;
    final resolved = prevQuestions.map((q) {
      if (!q.isAwaitingHiderGps) return q;
      if (!q.isHeldForMissingGps && !_debugDisableQuestionWait) {
        // Keep waiting while the 5-minute timer is still active so Hiders can move.
        return q;
      }
      final next = _evaluateQuestionAgainstHiderPos(
        q,
        hiderPos,
        clearAnswerWait: true,
      );
      if (!next.isAwaitingHiderGps) {
        anyChanged = true;
      }
      return next;
    }).toList();
    if (!anyChanged) return;

    await _updateActiveGame(
      _activeGame.copyWith(
        questions: resolved,
        questionTimer: _nextTimerForQuestions(resolved),
      ),
      recompute: true,
    );
    _syncTicker();
    _notifyQuestionChanges(previous: prevQuestions, next: resolved);
    if (publishToLobby &&
        _activeGame.lobby.enabled &&
        _activeGame.lobby.roomCode.trim().isNotEmpty) {
      _hasPendingQuestionsPublish = true;
      await _publishQuestionsToLobby();
    }
    notifyListeners();
  }

  Future<({bool isHit, double distanceMeters})?> autoAnswerRadar({
    required GeoPoint center,
    required double radiusMeters,
    String notes = '',
    bool isCustomRadius = false,
  }) async {
    final hiderPos = effectiveHiderGroupLocation;
    if (hiderPos == null) {
      await addRadarQuestion(
        center: center,
        radiusMeters: radiusMeters,
        isHit: false,
        notes: notes,
        answerAvailableAtEpochMs: _newQuestionAnswerAvailableAtMs(),
        isAwaitingHiderGps: true,
        isCustomRadius: isCustomRadius,
      );
      return null;
    }
    final eval = AutoAnswerEngine.evaluateRadar(
      center: center,
      radiusMeters: radiusMeters,
      hiderPosition: hiderPos,
    );
    await addRadarQuestion(
      center: center,
      radiusMeters: radiusMeters,
      isHit: eval.isHit,
      notes: notes,
      answerAvailableAtEpochMs: _newQuestionAnswerAvailableAtMs(),
      isCustomRadius: isCustomRadius,
    );
    return eval;
  }

  Future<
      ({
        bool isHotter,
        double startDistanceMeters,
        double endDistanceMeters,
      })?> autoAnswerThermometer({
    required GeoPoint start,
    required GeoPoint end,
    double? targetDistanceMeters,
    String notes = '',
  }) async {
    final hiderPos = effectiveHiderGroupLocation;
    if (hiderPos == null) {
      await addThermometerQuestion(
        start: start,
        end: end,
        isHotter: false,
        targetDistanceMeters: targetDistanceMeters,
        notes: notes,
        answerAvailableAtEpochMs: _newQuestionAnswerAvailableAtMs(),
        isAwaitingHiderGps: true,
      );
      return null;
    }
    final eval = AutoAnswerEngine.evaluateThermometer(
      start: start,
      end: end,
      hiderPosition: hiderPos,
    );
    await addThermometerQuestion(
      start: start,
      end: end,
      isHotter: eval.isHotter,
      targetDistanceMeters: targetDistanceMeters,
      notes: notes,
      answerAvailableAtEpochMs: _newQuestionAnswerAvailableAtMs(),
    );
    return eval;
  }

  Future<
      ({
        bool isCloser,
        double seekerMinMeters,
        double hiderMinMeters,
      })?> autoAnswerMeasuring({
    required GeoPoint seekerPosition,
    required List<GeoPoint> landmarks,
    required MeasuringCategory category,
    List<List<GeoPoint>> borderPolygons = const [],
    List<List<GeoPoint>> waterPolylines = const [],
    double? seekerElevationMeters,
    String customLabel = '',
    String notes = '',
  }) async {
    if (category == MeasuringCategory.seaLevel) {
      final grid = await ensureElevationGridLoaded();
      final hiderPos = effectiveHiderGroupLocation;

      double? sElev = seekerElevationMeters;
      double? hElev;
      if (hiderPos != null) {
        final pair = await _elevationService.fetchElevations([
          seekerPosition,
          hiderPos,
        ]);
        if (pair.isSuccess && pair.elevationsMeters.length == 2) {
          sElev ??= pair.elevationsMeters[0];
          hElev = pair.elevationsMeters[1];
        }
      } else {
        sElev ??= await _elevationService.fetchSingleElevation(seekerPosition);
      }
      sElev ??= grid?.sampleMeters(seekerPosition);
      if (hiderPos != null) {
        hElev ??= grid?.sampleMeters(hiderPos);
      }
      if (sElev == null) return null;

      if (hiderPos == null || hElev == null) {
        await addMeasuringQuestion(
          seekerPosition: seekerPosition,
          landmarks: const [],
          category: category,
          isCloser: false,
          seekerElevationMeters: sElev,
          elevationGrid: grid,
          customLabel: customLabel,
          notes: notes,
          answerAvailableAtEpochMs: _newQuestionAnswerAvailableAtMs(),
          isAwaitingHiderGps: true,
        );
        return null;
      }

      final eval = AutoAnswerEngine.evaluateMeasuring(
        seekerPosition: seekerPosition,
        hiderPosition: hiderPos,
        landmarks: const [],
        seekerElevationMeters: sElev,
        hiderElevationMeters: hElev,
        elevationGrid: grid,
      );
      if (eval == null) return null;
      await addMeasuringQuestion(
        seekerPosition: seekerPosition,
        landmarks: const [],
        category: category,
        isCloser: eval.isCloser,
        seekerElevationMeters: sElev,
        elevationGrid: grid,
        customLabel: customLabel,
        notes: notes,
        answerAvailableAtEpochMs: _newQuestionAnswerAvailableAtMs(),
      );
      return eval;
    }

    final effectiveBorders = category == MeasuringCategory.border &&
            borderPolygons.isEmpty
        ? _activeGame.effectiveRegionPolygons
        : borderPolygons;
    final effectiveWater = category == MeasuringCategory.coastlineOrWater &&
            waterPolylines.isEmpty
        ? _activeGame.allWaterPolylines
        : waterPolylines;
    if (landmarks.isEmpty &&
        effectiveBorders.isEmpty &&
        effectiveWater.isEmpty) {
      return null;
    }
    final hiderPos = effectiveHiderGroupLocation;
    if (hiderPos == null) {
      await addMeasuringQuestion(
        seekerPosition: seekerPosition,
        landmarks: landmarks,
        borderPolygons: effectiveBorders,
        waterPolylines: effectiveWater,
        category: category,
        isCloser: false,
        customLabel: customLabel,
        notes: notes,
        answerAvailableAtEpochMs: _newQuestionAnswerAvailableAtMs(),
        isAwaitingHiderGps: true,
      );
      return null;
    }
    final eval = AutoAnswerEngine.evaluateMeasuring(
      seekerPosition: seekerPosition,
      hiderPosition: hiderPos,
      landmarks: landmarks,
      borderPolygons: effectiveBorders,
      waterPolylines: effectiveWater,
    );
    if (eval == null) return null;
    await addMeasuringQuestion(
      seekerPosition: seekerPosition,
      landmarks: landmarks,
      borderPolygons: effectiveBorders,
      waterPolylines: effectiveWater,
      category: category,
      isCloser: eval.isCloser,
      customLabel: customLabel,
      notes: notes,
      answerAvailableAtEpochMs: _newQuestionAnswerAvailableAtMs(),
    );
    return eval;
  }

  Future<
      ({
        bool isSame,
        int seekerNearestIndex,
        int hiderNearestIndex,
        double seekerMinMeters,
        double hiderMinMeters,
      })?> autoAnswerMatching({
    required GeoPoint seekerPosition,
    required List<GeoPoint> landmarks,
    required MeasuringCategory category,
    String customLabel = '',
    String notes = '',
  }) async {
    if (landmarks.isEmpty) return null;
    final hiderPos = effectiveHiderGroupLocation;
    if (hiderPos == null) {
      await addMatchingQuestion(
        seekerPosition: seekerPosition,
        landmarks: landmarks,
        category: category,
        isSame: false,
        customLabel: customLabel,
        notes: notes,
        answerAvailableAtEpochMs: _newQuestionAnswerAvailableAtMs(),
        isAwaitingHiderGps: true,
      );
      return null;
    }
    final eval = AutoAnswerEngine.evaluateMatchingLandmark(
      seekerPosition: seekerPosition,
      hiderPosition: hiderPos,
      landmarks: landmarks,
    );
    if (eval == null) return null;
    await addMatchingQuestion(
      seekerPosition: seekerPosition,
      landmarks: landmarks,
      category: category,
      isSame: eval.isSame,
      customLabel: customLabel,
      notes: notes,
      answerAvailableAtEpochMs: _newQuestionAnswerAvailableAtMs(),
    );
    return eval;
  }

  Future<
      ({
        bool isSame,
        DistrictBoundary seekerDistrict,
        DistrictBoundary? hiderDistrict,
      })?> autoAnswerDistrictMatching({
    required GeoPoint seekerPosition,
    DistrictBoundary? district,
    String notes = '',
  }) async {
    final seekerDistrict = district ?? findDistrictForPoint(seekerPosition);
    if (seekerDistrict == null) return null;
    final hiderPos = effectiveHiderGroupLocation;
    if (hiderPos == null) {
      await addDistrictMatchingQuestion(
        seekerPosition: seekerPosition,
        district: seekerDistrict,
        isSame: false,
        notes: notes,
        answerAvailableAtEpochMs: _newQuestionAnswerAvailableAtMs(),
        isAwaitingHiderGps: true,
      );
      return null;
    }
    final eval = AutoAnswerEngine.evaluateMatchingDistrict(
      seekerPosition: seekerPosition,
      hiderPosition: hiderPos,
      districts: _activeGame.districts,
      overrideSeekerDistrict: seekerDistrict,
    );
    if (eval == null) return null;
    await addDistrictMatchingQuestion(
      seekerPosition: seekerPosition,
      district: eval.seekerDistrict,
      isSame: eval.isSame,
      notes: notes,
      answerAvailableAtEpochMs: _newQuestionAnswerAvailableAtMs(),
    );
    return eval;
  }

  Future<
      ({
        bool isSame,
        int seekerNearestIndex,
        int hiderNearestIndex,
        String seekerStationName,
        String hiderStationName,
        int seekerLength,
        int hiderLength,
        double seekerMinMeters,
        double hiderMinMeters,
      })?> autoAnswerStationNameLengthMatching({
    required GeoPoint seekerPosition,
    List<TrainStation>? stations,
    String notes = '',
  }) async {
    final list = stations ?? _activeGame.activeStations;
    if (list.isEmpty) return null;
    final hiderPos = effectiveHiderGroupLocation;
    if (hiderPos == null) {
      await addStationNameLengthMatchingQuestion(
        seekerPosition: seekerPosition,
        stations: list,
        isSame: false,
        notes: notes,
        answerAvailableAtEpochMs: _newQuestionAnswerAvailableAtMs(),
        isAwaitingHiderGps: true,
      );
      return null;
    }
    final eval = AutoAnswerEngine.evaluateMatchingStationNameLength(
      seekerPosition: seekerPosition,
      hiderPosition: hiderPos,
      stationLocations: list.map((s) => s.location).toList(),
      stationNames: list.map((s) => s.name).toList(),
    );
    if (eval == null) return null;
    await addStationNameLengthMatchingQuestion(
      seekerPosition: seekerPosition,
      stations: list,
      isSame: eval.isSame,
      notes: notes,
      answerAvailableAtEpochMs: _newQuestionAnswerAvailableAtMs(),
    );
    return eval;
  }

  Future<
      ({
        bool isInRange,
        int? matchedIndex,
        String? matchedName,
        double seekerToHiderMeters,
        double? hiderToMatchedMeters,
      })?> autoAnswerTentacles({
    required GeoPoint seekerPosition,
    required TentacleCategory category,
    List<LandmarkPin>? inRangeCandidates,
    String notes = '',
  }) async {
    final candidates = inRangeCandidates ??
        tentacleCandidatesInRange(
          seekerPosition: seekerPosition,
          category: category,
        );
    final hiderPos = effectiveHiderGroupLocation;
    if (hiderPos == null) {
      await addTentacleQuestion(
        seekerPosition: seekerPosition,
        category: category,
        inRangeCandidates: candidates,
        matchedCandidateIndex: null,
        notes: notes,
        answerAvailableAtEpochMs: _newQuestionAnswerAvailableAtMs(),
        isAwaitingHiderGps: true,
      );
      return null;
    }
    final eval = AutoAnswerEngine.evaluateTentacles(
      seekerPosition: seekerPosition,
      hiderPosition: hiderPos,
      radiusMeters: category.radiusMeters,
      candidateLocations: candidates.map((p) => p.location).toList(),
      candidateNames: candidates.map((p) => p.name).toList(),
    );
    await addTentacleQuestion(
      seekerPosition: seekerPosition,
      category: category,
      inRangeCandidates: candidates,
      matchedCandidateIndex: eval.matchedIndex,
      notes: notes,
      answerAvailableAtEpochMs: _newQuestionAnswerAvailableAtMs(),
    );
    return eval;
  }

  Future<void> _recordOwnGroupLocation(
    GeoPoint point, {
    required bool publishIfLive,
  }) async {
    final reading = GroupGpsReading(
      location: point,
      updatedAt: DateTime.now(),
      updatedBy: _activeGame.lobby.playerName,
    );
    final rawNext = _activeGame.role == PlayerRole.seeker
        ? _activeGame.lobby.copyWith(seekerGroupGps: reading)
        : _activeGame.lobby.copyWith(hiderGroupGps: reading);
    final nextLobby = _withLocalPlayerUpserted(rawNext);
    final shouldRecomputePreview = _activeGame.role == PlayerRole.hider &&
        _hiderPreviewPendingQuestionIds.isNotEmpty;
    await _updateActiveGame(
      _activeGame.copyWith(lobby: nextLobby),
      recompute: shouldRecomputePreview,
    );
    if (_activeGame.role == PlayerRole.hider) {
      await _resolveAwaitingGpsQuestionsIfPossible(
        publishToLobby: publishIfLive,
      );
    }
    if (publishIfLive &&
        nextLobby.liveSyncEnabled &&
        nextLobby.roomCode.trim().isNotEmpty &&
        _shouldPublishLocation(nextLobby.roomCode, _activeGame.role, point)) {
      await _publishGroupLocationWithBackoff(
        lobby: nextLobby,
        team: _activeGame.role,
        location: point,
        playerName: nextLobby.playerName,
      );
    }
  }

  Future<void> _publishQuestionsToLobby() async {
    final l = _activeGame.lobby;
    if (!l.enabled || l.roomCode.trim().isEmpty) {
      _hasPendingQuestionsPublish = false;
      return;
    }
    if (_isLobbyBackedOff) {
      _hasPendingQuestionsPublish = true;
      return;
    }
    final batchId = _uuid.v4();
    final sentAtMs = DateTime.now().millisecondsSinceEpoch;
    final res = await _lobbySyncService.publishQuestions(
      roomCode: l.roomCode,
      questions: _activeGame.questions,
      cards: _activeGame.cards,
      clientId: _lobbyClientId,
      batchId: batchId,
      relayBaseUrl: l.relayBaseUrl,
    );
    if (res.isSuccess) {
      _hasPendingQuestionsPublish = false;
      _appliedQuestionsBatchIds.add(batchId);
      if (sentAtMs > _lastSyncedQuestionsUpdatedAtMs) {
        _lastSyncedQuestionsUpdatedAtMs = sentAtMs;
      }
    } else {
      _hasPendingQuestionsPublish = true;
      if (res.isRateLimited) {
        _applyLobbyRateLimit(res.retryAfterSeconds);
      } else {
        _lobbySyncError = res.errorMessage;
      }
      notifyListeners();
    }
  }

  /// Resolves any pending 5-minute waiting questions immediately (e.g. timer
  /// elapsed, Hider sends early answer, or Debug Skip Wait enabled).
  /// Questions still missing Hider GPS are evaluated if GPS is now available;
  /// otherwise their timer ends and they remain held until Hider GPS arrives.
  Future<void> revealPendingQuestionAnswersNow({
    bool publishToLobby = true,
  }) async {
    if (_isRevealingPendingQuestions) return;
    final hasAnyPendingField =
        _activeGame.questions.any((q) => q.answerAvailableAtEpochMs != null);
    if (!hasAnyPendingField && !_activeGame.questionTimer.isRunning) return;

    _isRevealingPendingQuestions = true;
    try {
      final prevQuestions = _activeGame.questions;
      final hiderPos = effectiveHiderGroupLocation;
      final revealed = prevQuestions.map((q) {
        if (!q.isWaitingForAnswer && q.answerAvailableAtEpochMs == null) {
          return q;
        }
        if (q is PhotoQuestion) {
          // Photo questions are never auto-answered; clearing the wait marks time expired.
          return q.copyWith(clearAnswerWait: true);
        }
        if (hiderPos != null) {
          // Evaluate against the Hider's GPS at the moment the timer expires.
          return _evaluateQuestionAgainstHiderPos(
            q,
            hiderPos,
            clearAnswerWait: true,
          );
        }
        if (q.isAwaitingHiderGps) {
          // Timer elapsed, but Hider GPS is still missing: hold question until GPS arrives.
          return q.copyWith(clearAnswerWait: true, isAwaitingHiderGps: true);
        }
        return q.copyWith(clearAnswerWait: true);
      }).toList();
      final nextTimer = _debugDisableQuestionWait || hasAnyPendingField
          ? const CountdownTimerState(
              totalSeconds: 300,
              remainingSeconds: 300,
              isRunning: false,
            )
          : _activeGame.questionTimer;
      _hiderPreviewPendingQuestionIds.removeWhere(
        (id) => !revealed.any((q) => q.id == id && q.isWaitingForAnswer),
      );
      await _updateActiveGame(
        _activeGame.copyWith(
          questions: revealed,
          questionTimer: nextTimer,
        ),
        recompute: true,
      );
      _syncTicker();
      _notifyQuestionChanges(previous: prevQuestions, next: revealed);
      if (publishToLobby &&
          _activeGame.lobby.enabled &&
          _activeGame.lobby.roomCode.trim().isNotEmpty) {
        _hasPendingQuestionsPublish = true;
        await _publishQuestionsToLobby();
      }
      notifyListeners();
    } finally {
      _isRevealingPendingQuestions = false;
    }
  }

  String _pendingQuestionPushBody(TrackedQuestion q, {required bool isHider}) {
    if (q is PhotoQuestion) {
      final notes = q.notes.trim();
      final suffix = notes.isNotEmpty ? ' · $notes' : '';
      return isHider
          ? '${q.title} (${q.timeLimitMinutes} min) — Send via chat or tap to mark answered$suffix'
          : '${q.title} (${q.timeLimitMinutes} min) — Waiting for photo in chat$suffix';
    }
    if (q.isHeldForMissingGps) {
      return isHider
          ? '${q.title} — Held, enable GPS to answer'
          : '${q.title} — Held, waiting for Hider GPS';
    }
    final notes = q.notes.trim();
    if (notes.isNotEmpty) {
      return '${q.title} · $notes';
    }
    if (q.isWaitingForAnswer) {
      return isHider
          ? '${q.title} — Tap to view or send answer early'
          : '${q.title} — Waiting for Hider answer';
    }
    return q.title;
  }

  void _showPendingQuestionNotification(
    TrackedQuestion q, {
    required bool isHider,
    bool onlyAlertOnce = false,
  }) {
    final id = pendingQuestionNotificationId(q.id);
    _activePendingNotificationIds[q.id] = id;
    if (q.isHeldForMissingGps) {
      _notifiedHeldGpsQuestionIds.add(q.id);
    }
    final isPhoto = q is PhotoQuestion;
    unawaited(
      _notificationService.showPush(
        id: id,
        title: isPhoto
            ? (isHider ? 'New Photo Question' : 'Pending Photo Question')
            : (isHider ? 'New Question' : 'Pending Question'),
        body: _pendingQuestionPushBody(q, isHider: isHider),
        ongoing: true,
        autoCancel: false,
        onlyAlertOnce: onlyAlertOnce,
        includeAnswerAction: isHider,
        countdownToEpochMs:
            q.isHeldForMissingGps ? null : q.answerAvailableAtEpochMs,
        payload: 'pending:${q.id}',
      ),
    );
  }

  void _cancelPendingQuestionNotification(
    String questionId, {
    bool force = false,
  }) {
    final id = _activePendingNotificationIds.remove(questionId);
    _notifiedHeldGpsQuestionIds.remove(questionId);
    if (id != null || force) {
      unawaited(
        _notificationService.cancel(
          id ?? pendingQuestionNotificationId(questionId),
        ),
      );
    }
  }

  void _reconcilePendingQuestionNotifications({
    bool restoreMissingForHider = false,
  }) {
    final waitingIds = <String>{
      for (final q in _activeGame.questions)
        if (q.isWaitingForAnswer) q.id,
    };
    final staleIds = _activePendingNotificationIds.keys
        .where((id) => !waitingIds.contains(id))
        .toList();
    for (final id in staleIds) {
      _cancelPendingQuestionNotification(id);
    }
    if (restoreMissingForHider &&
        _activeGame.role == PlayerRole.hider &&
        _activeGame.phase == GamePhase.playing) {
      for (final q in _activeGame.questions) {
        if (q.isWaitingForAnswer &&
            !_activePendingNotificationIds.containsKey(q.id)) {
          _notifiedHiderQuestionIds.add(q.id);
          _showPendingQuestionNotification(
            q,
            isHider: true,
            onlyAlertOnce: true,
          );
        }
      }
    }
  }

  void _notifyQuestionChanges({
    required List<TrackedQuestion> previous,
    required List<TrackedQuestion> next,
    bool fromLobbySync = false,
  }) {
    final prevById = {for (final q in previous) q.id: q};
    if (_activeGame.role == PlayerRole.hider) {
      for (final q in next) {
        final prev = prevById[q.id];
        if (prev == null && _notifiedHiderQuestionIds.add(q.id)) {
          if (q.isWaitingForAnswer) {
            _showPendingQuestionNotification(q, isHider: true);
          } else {
            final isPhoto = q is PhotoQuestion;
            unawaited(
              _notificationService.showPush(
                id: pendingQuestionNotificationId(q.id),
                title: isPhoto ? 'New Photo Question' : 'New Question',
                body: _pendingQuestionPushBody(q, isHider: true),
                ongoing: false,
                payload: 'answered:${q.id}',
              ),
            );
          }
        } else if (q.isHeldForMissingGps &&
            _notifiedHeldGpsQuestionIds.add(q.id)) {
          _showPendingQuestionNotification(
            q,
            isHider: true,
            onlyAlertOnce: false,
          );
        }

        final newlyAnswered =
            q.isAnswerRevealed && prev != null && prev.isWaitingForAnswer;
        if (newlyAnswered) {
          _cancelPendingQuestionNotification(q.id);
          if (_notifiedHiderAnswerIds.add(q.id)) {
            _pendingHiderAnswerAlerts.add(q);
            final photo = q is PhotoQuestion ? q : null;
            unawaited(
              _notificationService.showPush(
                id: answeredQuestionNotificationId(q.id),
                title: photo != null
                    ? (photo.isAnswered
                        ? 'Photo Answered'
                        : 'Photo Time Ran Out')
                    : 'Question Answered',
                body: photo != null
                    ? (photo.isAnswered
                        ? '${photo.title}: ${photo.answerLabel}'
                        : 'Time ran out for ${photo.title} (${photo.timeLimitMinutes} min).')
                    : '${q.title}: ${q.answerLabel}',
                ongoing: false,
                payload: 'answered:${q.id}',
              ),
            );
          }
        }
      }
    } else if (_activeGame.role == PlayerRole.seeker) {
      for (final q in next) {
        final prev = prevById[q.id];
        if (fromLobbySync &&
            prev == null &&
            q.isWaitingForAnswer &&
            _notifiedSeekerPendingQuestionIds.add(q.id)) {
          _showPendingQuestionNotification(q, isHider: false);
        }
        final newlyAnswered =
            q.isAnswerRevealed && (prev == null || prev.isWaitingForAnswer);
        if (newlyAnswered) {
          _cancelPendingQuestionNotification(q.id);
          if (_notifiedSeekerAnswerIds.add(q.id)) {
            _pendingSeekerAnswerAlerts.add(q);
            final photo = q is PhotoQuestion ? q : null;
            unawaited(
              _notificationService.showPush(
                id: answeredQuestionNotificationId(q.id),
                title: photo != null
                    ? (photo.isAnswered
                        ? 'Photo Answered'
                        : 'Photo Time Ran Out')
                    : 'Answer Arrived',
                body: photo != null
                    ? (photo.isAnswered
                        ? '${photo.title}: ${photo.answerLabel}'
                        : 'Time ran out for ${photo.title} (${photo.timeLimitMinutes} min).')
                    : '${q.title}: ${q.answerLabel}',
                ongoing: false,
                autoCancel: false,
                payload: 'answered:${q.id}',
              ),
            );
          }
        }
      }
    }
    _reconcilePendingQuestionNotifications();
  }

  CountdownTimerState _nextTimerForQuestions(List<TrackedQuestion> questions) {
    final stillCountingDown =
        questions.any((q) => q.answerWaitRemainingSeconds > 0);
    return (stillCountingDown && !_debugDisableQuestionWait)
        ? _activeGame.questionTimer
        : const CountdownTimerState(
            totalSeconds: 300,
            remainingSeconds: 300,
            isRunning: false,
          );
  }

  /// Lets the Hider choose or confirm the answer to a pending [questionId]
  /// early, ending its waiting timer, recomputing map area, and syncing to Seekers.
  /// If the question is still awaiting Hider GPS and no explicit [outcome] was
  /// provided, attempts to fetch Hider GPS first; returns `false` if still unavailable.
  Future<bool> answerQuestionEarly(
    String questionId, {
    bool? outcome,
  }) async {
    if (_activeGame.role != PlayerRole.hider) return false;
    final target = _activeGame.questions
        .where((q) => q.id == questionId)
        .firstOrNull;
    if (target == null) return false;

    if (target is PhotoQuestion) {
      final updated = _activeGame.questions.map((q) {
        if (q.id != questionId) return q;
        return q.copyWith(
          positiveOutcome: outcome ?? true,
          isAwaitingHiderGps: false,
          clearAnswerWait: true,
        );
      }).toList();
      _hiderPreviewPendingQuestionIds.remove(questionId);
      _notifiedHiderAnswerIds.add(questionId);
      _cancelPendingQuestionNotification(questionId, force: true);
      await _updateActiveGame(
        _activeGame.copyWith(
          questions: updated,
          questionTimer: _nextTimerForQuestions(updated),
        ),
        recompute: true,
      );
      _syncTicker();
      _reconcilePendingQuestionNotifications();
      if (_activeGame.lobby.enabled &&
          _activeGame.lobby.roomCode.trim().isNotEmpty) {
        _hasPendingQuestionsPublish = true;
        await _publishQuestionsToLobby();
      }
      notifyListeners();
      return true;
    }

    GeoPoint? hiderPos = effectiveHiderGroupLocation;
    if (target.isAwaitingHiderGps && outcome == null && hiderPos == null) {
      hiderPos = await fetchCurrentLocation();
      if (hiderPos == null) return false;
    }

    final updated = _activeGame.questions.map((q) {
      if (q.id != questionId) return q;
      if (outcome == null && hiderPos != null) {
        // Always evaluate from the Hider's current GPS at the moment they answer.
        return _evaluateQuestionAgainstHiderPos(
          q,
          hiderPos,
          clearAnswerWait: true,
        );
      }
      return q.copyWith(
        positiveOutcome: outcome ?? q.currentOutcome,
        isAwaitingHiderGps: false,
        clearAnswerWait: true,
      );
    }).toList();
    _hiderPreviewPendingQuestionIds.remove(questionId);
    _notifiedHiderAnswerIds.add(questionId);
    _cancelPendingQuestionNotification(questionId, force: true);
    await _updateActiveGame(
      _activeGame.copyWith(
        questions: updated,
        questionTimer: _nextTimerForQuestions(updated),
      ),
      recompute: true,
    );
    _syncTicker();
    _reconcilePendingQuestionNotifications();
    if (_activeGame.lobby.enabled &&
        _activeGame.lobby.roomCode.trim().isNotEmpty) {
      _hasPendingQuestionsPublish = true;
      await _publishQuestionsToLobby();
    }
    notifyListeners();
    return true;
  }

  Future<void> _appendQuestion(TrackedQuestion question) async {
    _redoQuestions.clear();
    final prevQuestions = _activeGame.questions;
    final nextQuestions = [...prevQuestions, question];
    final waitSeconds = question is PhotoQuestion
        ? question.timeLimitMinutes * 60
        : 300;
    final nextTimer = _debugDisableQuestionWait
        ? _activeGame.questionTimer
        : CountdownTimerState(
            totalSeconds: waitSeconds,
            remainingSeconds: waitSeconds,
            isRunning: true,
            lastStartedAtEpochMs: DateTime.now().millisecondsSinceEpoch,
          );
    await _updateActiveGame(
      _activeGame.copyWith(
        questions: nextQuestions,
        questionTimer: nextTimer,
      ),
      recompute: true,
    );
    _activeTool = MapPlacementTool.none;
    _syncTicker();
    if (_activeGame.role == PlayerRole.hider) {
      _notifyQuestionChanges(previous: prevQuestions, next: nextQuestions);
    }
    if (_activeGame.lobby.enabled &&
        _activeGame.lobby.roomCode.trim().isNotEmpty) {
      _hasPendingQuestionsPublish = true;
      await _publishQuestionsToLobby();
    }
    notifyListeners();
  }

  Future<void> _applyQuestionListChange(List<TrackedQuestion> updated) async {
    _hiderPreviewPendingQuestionIds.removeWhere(
      (id) => !updated.any((q) => q.id == id && q.isWaitingForAnswer),
    );
    await _updateActiveGame(
      _activeGame.copyWith(
        questions: updated,
        questionTimer: _nextTimerForQuestions(updated),
      ),
      recompute: true,
    );
    _syncTicker();
    _reconcilePendingQuestionNotifications();
    _hasPendingQuestionsPublish = true;
    notifyListeners();
    await _publishQuestionsToLobby();
  }

  Future<void> toggleQuestionActive(String id) async {
    final target =
        _activeGame.questions.where((q) => q.id == id).firstOrNull;
    if (target == null) return;

    if (target.isWaitingForAnswer) {
      // Only Hiders can locally toggle pending questions to preview how
      // answering from their current GPS affects the map.
      if (_activeGame.role != PlayerRole.hider) return;
      if (_hiderPreviewPendingQuestionIds.contains(id)) {
        _hiderPreviewPendingQuestionIds.remove(id);
      } else {
        _hiderPreviewPendingQuestionIds.add(id);
      }
      _recomputeRegion();
      notifyListeners();
      return;
    }

    final updated = _activeGame.questions
        .map((q) => q.id == id ? q.copyWith(isActive: !q.isActive) : q)
        .toList();
    await _updateActiveGame(
      _activeGame.copyWith(questions: updated),
      recompute: true,
    );
    // Only Seekers sync question active toggles to the lobby; Hiders toggle locally.
    if (_activeGame.role != PlayerRole.hider) {
      _hasPendingQuestionsPublish = true;
      await _publishQuestionsToLobby();
    }
    notifyListeners();
  }

  Future<void> removeQuestion(String id) async {
    if (_activeGame.role == PlayerRole.hider) return;
    _hiderPreviewPendingQuestionIds.remove(id);
    final updated = _activeGame.questions.where((q) => q.id != id).toList();
    await _applyQuestionListChange(updated);
  }

  Future<void> undoLastQuestion() async {
    if (_activeGame.role == PlayerRole.hider) return;
    if (_activeGame.questions.isEmpty) return;
    _redoQuestions.add(_activeGame.questions.last);
    final updated = _activeGame.questions
        .sublist(0, _activeGame.questions.length - 1);
    await _applyQuestionListChange(updated);
  }

  Future<void> redoLastQuestion() async {
    if (_activeGame.role == PlayerRole.hider) return;
    if (_redoQuestions.isEmpty) return;
    final restored = _redoQuestions.removeLast();
    await _applyQuestionListChange([..._activeGame.questions, restored]);
  }

  Future<void> clearAllQuestions() async {
    if (_activeGame.role == PlayerRole.hider) return;
    if (_activeGame.questions.isEmpty) return;
    _redoQuestions.clear();
    _hiderPreviewPendingQuestionIds.clear();
    await _applyQuestionListChange(const []);
  }

  // ---------------------------------------------------------------------------
  // Game Settings, Role, Hiding Station & Multi-Game Persistence
  // ---------------------------------------------------------------------------

  Future<void> setGameSize(GameSize size) async {
    if (isSetupLocked) return;
    final effectiveMinutes = size == GameSize.custom
        ? _activeGame.customHidingPeriodMinutes
        : size.hidingPeriodMinutes;
    final hidingSeconds = effectiveMinutes * 60;
    await _updateActiveGame(
      _activeGame.copyWith(
        size: size,
        hidingTimer: CountdownTimerState(
          totalSeconds: hidingSeconds,
          remainingSeconds: hidingSeconds,
          isRunning: false,
        ),
      ),
    );
    notifyListeners();
  }

  /// Updates the Custom Game Size settings (hiding period in minutes and
  /// station hiding zone radius in meters) while Game Setup is unlocked.
  Future<void> setCustomGameSizeSettings({
    int? hidingMinutes,
    double? hidingZoneRadiusMeters,
  }) async {
    if (isSetupLocked) return;
    final nextMinutes = hidingMinutes != null
        ? hidingMinutes.clamp(1, 10080)
        : _activeGame.customHidingPeriodMinutes;
    final nextRadius = hidingZoneRadiusMeters != null
        ? hidingZoneRadiusMeters.clamp(50.0, 50000.0)
        : _activeGame.customHidingZoneRadiusMeters;
    final updated = _activeGame.copyWith(
      customHidingPeriodMinutes: nextMinutes,
      customHidingZoneRadiusMeters: nextRadius,
    );
    final hidingSeconds = updated.effectiveHidingPeriodMinutes * 60;
    await _updateActiveGame(
      updated.copyWith(
        hidingTimer: CountdownTimerState(
          totalSeconds: hidingSeconds,
          remainingSeconds: hidingSeconds,
          isRunning: false,
        ),
      ),
    );
    notifyListeners();
  }

  /// Enables or disables a single question key for Custom games while setup is unlocked.
  Future<void> setCustomQuestionEnabled(String key, bool enabled) async {
    if (isSetupLocked) return;
    final next = Set<String>.from(_activeGame.disabledQuestionKeys);
    if (enabled) {
      next.remove(key);
    } else {
      next.add(key);
    }
    await _updateActiveGame(_activeGame.copyWith(disabledQuestionKeys: next));
    notifyListeners();
  }

  /// Enables or disables all questions of [type] for Custom games while setup is unlocked.
  Future<void> setCustomQuestionTypeEnabled(
    QuestionType type,
    bool enabled,
  ) async {
    if (isSetupLocked) return;
    final next = Set<String>.from(_activeGame.disabledQuestionKeys);
    for (final item in QuestionCatalog.itemsForType(type)) {
      if (enabled) {
        next.remove(item.key);
      } else {
        next.add(item.key);
      }
    }
    await _updateActiveGame(_activeGame.copyWith(disabledQuestionKeys: next));
    notifyListeners();
  }

  /// Replaces the Custom game's disabled question set (e.g. applying a preset template).
  Future<void> setCustomDisabledQuestionKeys(Set<String> disabledKeys) async {
    if (isSetupLocked) return;
    await _updateActiveGame(
      _activeGame.copyWith(
        disabledQuestionKeys: Set<String>.from(disabledKeys),
      ),
    );
    notifyListeners();
  }

  Future<void> setRole(PlayerRole role, {bool forceDebug = false}) async {
    if (isTeamsLocked && !forceDebug) return;
    final nextLobby = _withLocalPlayerUpserted(
      _activeGame.lobby,
      roleOverride: role,
    );
    await _updateActiveGame(
      _activeGame.copyWith(role: role, lobby: nextLobby),
    );
    if (role != PlayerRole.hider) {
      for (final id in _activePendingNotificationIds.keys.toList()) {
        _cancelPendingQuestionNotification(id);
      }
    } else {
      _reconcilePendingQuestionNotifications(restoreMissingForHider: true);
    }
    if (nextLobby.enabled &&
        nextLobby.liveSyncEnabled &&
        nextLobby.roomCode.trim().isNotEmpty &&
        _activeGame.phase == GamePhase.lobby) {
      _hasPendingPresencePublish = true;
      unawaited(publishLobbyPresence());
    }
    notifyListeners();
  }

  Future<void> completeSetup() => setSetupComplete(true);

  Future<void> setSetupComplete(bool complete) async {
    // Once Game Setup is finalized for a game, it remains locked until a new game is started.
    if (!complete && _activeGame.isSetupComplete) return;
    final nextPhase = complete
        ? (_activeGame.phase == GamePhase.setup
            ? GamePhase.playing
            : _activeGame.phase)
        : GamePhase.setup;
    await _updateActiveGame(
      _activeGame.copyWith(
        isSetupComplete: complete,
        phase: nextPhase,
      ),
    );
    _activeTool = MapPlacementTool.none;
    _syncLobbyTicker();
    if (complete &&
        _activeGame.lobby.enabled &&
        _activeGame.lobby.isHost &&
        _activeGame.lobby.roomCode.trim().isNotEmpty) {
      unawaited(publishGameSetupToLobby());
    }
    notifyListeners();
  }

  /// Finalizes & locks Host Game Setup, generates/keeps a room code,
  /// opens the Lobby Waiting Room, and publishes the setup for players to join.
  /// Requires at least 1 active train station so Hiding Zone selection can run.
  Future<LobbyPublishResult> finishHostSetupAndOpenLobby({
    String? roomCode,
    bool publishSetup = true,
  }) async {
    if (_activeGame.activeStations.isEmpty) {
      return const LobbyPublishResult.failure(
        'Add or load at least 1 train station before opening the lobby.',
      );
    }
    final existingCode =
        LobbySyncService.normalizeRoomCode(_activeGame.lobby.roomCode);
    final requestedCode = LobbySyncService.normalizeRoomCode(roomCode ?? '');
    final chosenCode = requestedCode.isNotEmpty
        ? requestedCode
        : (existingCode.isNotEmpty
            ? existingCode
            : LobbySyncService.generateRoomCode());
    final nextLobby = _withLocalPlayerUpserted(
      _activeGame.lobby.copyWith(
        enabled: true,
        isHost: true,
        roomCode: chosenCode,
        liveSyncEnabled: true,
      ),
    );
    _stashedRunningGameId = null;
    _draftHostGameId = null;
    await _updateActiveGame(
      _activeGame.copyWith(
        isSetupComplete: true,
        phase: GamePhase.lobby,
        lobby: nextLobby,
      ),
    );
    _activeTool = MapPlacementTool.none;
    _syncLobbyTicker();
    if (publishSetup) {
      _hasPendingSetupPublish = true;
      unawaited(() async {
        final res = await publishGameSetupToLobby();
        if (res.isSuccess && !_isDisposed) {
          await publishLobbyPresence(force: true);
        }
      }());
    }
    notifyListeners();
    return const LobbyPublishResult.success();
  }

  /// Host-authoritative transition out of the Lobby Waiting Room.
  /// Starts the hiding period countdown timer (`GamePhase.hiding`) — or skips
  /// straight to `GamePhase.selectingZone` if Debug Skip Hiding Timer is active.
  Future<LobbyPublishResult> startGameFromLobby({
    int? hidingDurationSecondsOverride,
  }) async {
    var nextLobby = _withLocalPlayerUpserted(_activeGame.lobby);
    // Pull any recent guest role/presence updates before locking teams.
    if (nextLobby.enabled &&
        nextLobby.isHost &&
        nextLobby.liveSyncEnabled &&
        nextLobby.roomCode.trim().isNotEmpty &&
        !_isSyncingLobby &&
        !_isLobbyBackedOff) {
      final quickPoll = await _lobbySyncService.pollRoom(
        roomCode: nextLobby.roomCode,
        relayBaseUrl: nextLobby.relayBaseUrl,
        since: '5m',
      );
      if (_isDisposed) return const LobbyPublishResult.failure('Disposed');
      if (quickPoll.isSuccess) {
        if (quickPoll.latestServerEventTimeSeconds != null) {
          _lastPollUnixSeconds = quickPoll.latestServerEventTimeSeconds;
        }
        if (quickPoll.playerUpdates != null &&
            quickPoll.playerUpdates!.isNotEmpty) {
          nextLobby = _withLocalPlayerUpserted(
            nextLobby.copyWith(
              players: _mergePlayerUpdates(
                nextLobby.players,
                quickPoll.playerUpdates!,
                sortDeterministically: _activeGame.roundNumber == 1,
              ),
            ),
          );
        }
      } else if (quickPoll.isRateLimited) {
        _applyLobbyRateLimit(quickPoll.retryAfterSeconds);
      }
    }

    if (_activeGame.activeStations.isEmpty) {
      return const LobbyPublishResult.failure(
        'Cannot start game without at least 1 train station.',
      );
    }
    if (nextLobby.enabled &&
        nextLobby.isHost &&
        nextLobby.hiderPlayers.isEmpty) {
      return const LobbyPublishResult.failure(
        'Assign at least 1 Hider before starting the game.',
      );
    }
    final nowMs = _nextMonotonicControlTs();
    final hidingSeconds = hidingDurationSecondsOverride ??
        (_activeGame.effectiveHidingPeriodMinutes * 60);
    final skipTimer = hidingSeconds <= 0;
    final nextPhase = skipTimer ? GamePhase.selectingZone : GamePhase.hiding;
    final nextHidingTimer = skipTimer
        ? CountdownTimerState(
            totalSeconds: hidingSeconds > 0 ? hidingSeconds : 0,
            remainingSeconds: 0,
            isRunning: false,
          )
        : CountdownTimerState(
            totalSeconds: hidingSeconds,
            remainingSeconds: hidingSeconds,
            isRunning: true,
            lastStartedAtEpochMs: nowMs,
          );
    final hidingEndsAtMs = skipTimer ? null : (nowMs + hidingSeconds * 1000);

    await _updateActiveGame(
      _activeGame.copyWith(
        isSetupComplete: true,
        phase: nextPhase,
        clearHidingStation: true,
        hidingTimer: nextHidingTimer,
        lobby: nextLobby,
      ),
    );
    _activeTool = MapPlacementTool.none;
    _syncTicker();
    _syncLobbyTicker();
    notifyListeners();

    return _publishOrQueueControlEvent(
      LobbyControlEvent(
        action: 'start_game',
        phase: nextPhase,
        roundNumber: _activeGame.roundNumber,
        ts: nowMs,
        eventId: _uuid.v4(),
        senderId: localPlayerId,
        players: nextLobby.players,
        hidingEndsAtEpochMs: hidingEndsAtMs,
        debugModeEnabled: nextLobby.debugModeEnabled,
      ),
    );
  }

  /// Finishes the hiding countdown and advances to the Hiding Zone selection step.
  /// Set [broadcastToLobby] to `true` when manually aborted early so synced
  /// lobby devices advance together.
  Future<void> completeHidingTimerNow({bool broadcastToLobby = false}) async {
    if (_isFinishingHidingTimer || _activeGame.phase != GamePhase.hiding) {
      return;
    }
    _isFinishingHidingTimer = true;
    try {
      final nowMs = broadcastToLobby
          ? _nextMonotonicControlTs()
          : DateTime.now().millisecondsSinceEpoch;
      await _updateActiveGame(
        _activeGame.copyWith(
          phase: GamePhase.selectingZone,
          hidingTimer: _activeGame.hidingTimer.copyWith(
            remainingSeconds: 0,
            isRunning: false,
            clearStart: true,
          ),
        ),
      );
      _syncTicker();
      if (!_isDisposed) {
        notifyListeners();
      }
      if (broadcastToLobby) {
        final l = _activeGame.lobby;
        unawaited(
          _publishOrQueueControlEvent(
            LobbyControlEvent(
              action: 'hiding_timer_aborted',
              phase: GamePhase.selectingZone,
              roundNumber: _activeGame.roundNumber,
              ts: nowMs,
              eventId: _uuid.v4(),
              senderId: localPlayerId,
              debugModeEnabled: l.debugModeEnabled,
            ),
          ),
        );
      }
    } finally {
      _isFinishingHidingTimer = false;
    }
  }

  /// Lead Hider confirms the round's Hiding Zone and transitions all devices
  /// into active gameplay (`GamePhase.playing`).
  Future<LobbyPublishResult> confirmHidingZoneAndStartPlaying({
    GeoPoint? station,
  }) async {
    if (_activeGame.phase != GamePhase.selectingZone) {
      return const LobbyPublishResult.failure(
        'Game is not in the Hiding Zone selection step.',
      );
    }
    if (_activeGame.lobby.enabled &&
        _activeGame.lobby.players.isNotEmpty &&
        !isLeadHider) {
      return const LobbyPublishResult.failure(
        'Only the first person in the Hider Team list can select the Hiding Zone.',
      );
    }
    final chosen = station ?? _activeGame.hidingStation;
    if (chosen == null) {
      return const LobbyPublishResult.failure(
        'Select one of the loaded train stations to pick a Hiding Zone first.',
      );
    }
    final stations = _activeGame.activeStations;
    if (stations.isEmpty) {
      return const LobbyPublishResult.failure(
        'No train stations loaded — a Hiding Zone must be one of the train stations.',
      );
    }
    final matchingStation = stations
        .where((s) => GeoMath.haversineMeters(s.location, chosen) < 1.0)
        .firstOrNull;
    if (matchingStation == null) {
      return const LobbyPublishResult.failure(
        'Hiding Zone must be centered on one of the loaded train stations.',
      );
    }

    final nowMs = _nextMonotonicControlTs();
    await _updateActiveGame(
      _activeGame.copyWith(
        hidingStation: matchingStation.location,
        phase: GamePhase.playing,
        isSetupComplete: true,
      ),
    );
    _activeTool = MapPlacementTool.none;
    notifyListeners();

    final l = _activeGame.lobby;
    return _publishOrQueueControlEvent(
      LobbyControlEvent(
        action: 'zone_selected',
        phase: GamePhase.playing,
        roundNumber: _activeGame.roundNumber,
        ts: nowMs,
        eventId: _uuid.v4(),
        senderId: localPlayerId,
        hidingStation: matchingStation.location,
        debugModeEnabled: l.debugModeEnabled,
      ),
    );
  }

  /// Ends the active round (Hider-only), resets per-round progress while
  /// keeping Game Setup locked, rotates teams round-robin preserving Hider team
  /// size, and returns everyone to the Lobby for the next round.
  Future<LobbyPublishResult> endRoundAndPrepareNextRound() async {
    if (_activeGame.phase != GamePhase.playing) {
      return const LobbyPublishResult.failure(
        'Cannot end round outside of active gameplay.',
      );
    }
    if (_activeGame.role != PlayerRole.hider) {
      return const LobbyPublishResult.failure(
        'Only Hiders can mark the round as over.',
      );
    }

    final nowMs = _nextMonotonicControlTs();
    final currentLobby = _withLocalPlayerUpserted(_activeGame.lobby);
    final rotatedPlayers = GameLobbyState.rotateTeamsRoundRobin(
      currentLobby.players,
    ).map((p) => p.copyWith(updatedAtEpochMs: nowMs)).toList();
    final nextLobby = currentLobby.copyWith(players: rotatedPlayers);
    final selfEntry = rotatedPlayers
        .where((p) => p.id == localPlayerId)
        .firstOrNull;
    final nextRole = selfEntry?.role ?? PlayerRole.seeker;
    final nextRound = _activeGame.roundNumber + 1;
    final hidingSeconds = _activeGame.effectiveHidingPeriodMinutes * 60;

    if (nowMs > _lastSyncedQuestionsUpdatedAtMs) {
      _lastSyncedQuestionsUpdatedAtMs = nowMs;
    }
    _hasPendingQuestionsPublish = false;
    _lastPublishedPresenceSignature = null;
    _redoQuestions.clear();
    _hiderPreviewPendingQuestionIds.clear();
    _pendingClearedCurseAlerts.clear();
    _pendingSeekerCurseAlerts.clear();
    _notifiedSeekerCurseIds.clear();
    _pendingSeekerAnswerAlerts.clear();
    _pendingHiderAnswerAlerts.clear();
    for (final id in _activePendingNotificationIds.keys.toList()) {
      _cancelPendingQuestionNotification(id);
    }
    _draftRadarCenter = null;
    _draftRadarRadiusMeters = null;
    _draftRadarIsCustom = false;
    _draftThermoStart = null;
    _draftThermoEnd = null;
    _draftThermoTargetMeters = null;
    _draftMeasuringSeeker = null;
    _draftMeasuringLandmarks.clear();
    _draftMeasuringLandmarkNames.clear();
    _previewLandmarkCategory = null;
    _draftMatchingMode = null;
    _draftMatchingLandmarkCategory = null;
    _draftPreviewDistrict = null;
    _draftPreviewTentacleCategory = null;
    _activeQuestionPreview = null;
    _pendingSeekerReturnSheet = null;
    _activeTool = MapPlacementTool.none;

    await _updateActiveGame(
      _activeGame.copyWith(
        role: nextRole,
        phase: GamePhase.lobby,
        roundNumber: nextRound,
        isSetupComplete: true,
        questions: const [],
        cards: const [],
        clearHidingStation: true,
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
        clearRunStart: true,
        lobby: nextLobby,
      ),
      recompute: true,
    );
    _syncTicker();
    _syncLobbyTicker();
    notifyListeners();

    return _publishOrQueueControlEvent(
      LobbyControlEvent(
        action: 'round_over',
        phase: GamePhase.lobby,
        roundNumber: nextRound,
        ts: nowMs,
        eventId: _uuid.v4(),
        senderId: localPlayerId,
        players: rotatedPlayers,
        debugModeEnabled: nextLobby.debugModeEnabled,
      ),
    );
  }

  Future<void> setHidingStation(GeoPoint? station) async {
    if (_activeGame.phase == GamePhase.playing) return;
    await _updateActiveGame(
      station == null
          ? _activeGame.copyWith(clearHidingStation: true)
          : _activeGame.copyWith(hidingStation: station),
    );
    notifyListeners();
  }

  /// Starts a temporary in-memory Host setup draft without discarding or
  /// overwriting a currently running game on disk. The running game is only
  /// replaced once [finishHostSetupAndOpenLobby] succeeds.
  Future<void> beginHostSetupDraft() async {
    if (_stashedRunningGameId == null &&
        (_activeGame.isSetupComplete || _activeGame.phase != GamePhase.setup)) {
      _stashedRunningGameId = _activeGame.id;
      final draft = JetLagGame.createDefault(
        id: _uuid.v4(),
        name: 'New Hide & Seek Game',
        size: _activeGame.size,
      ).copyWith(
        lobby: GameLobbyState(
          enabled: true,
          isHost: true,
          relayBaseUrl: _defaultRelayBaseUrl,
        ),
      );
      _draftHostGameId = draft.id;
      _games = [draft, ..._games];
      _activeGame = draft;
      _hiderPreviewPendingQuestionIds.clear();
      clearQuestionDrafts();
      _recomputeRegion();
      _syncTicker();
      _syncLobbyTicker();
      notifyListeners();
      return;
    }
    await updateLobbyConfig(enabled: true, isHost: true);
  }

  /// Cancels an uncommitted Host setup draft and restores the previously
  /// running game intact.
  Future<void> cancelHostSetupDraft() async {
    final stashedId = _stashedRunningGameId;
    final draftId = _draftHostGameId;
    _stashedRunningGameId = null;
    _draftHostGameId = null;
    if (draftId != null) {
      _games = _games.where((g) => g.id != draftId).toList();
    }
    if (stashedId != null) {
      final restored = _games.where((g) => g.id == stashedId).firstOrNull;
      if (restored != null) {
        _activeGame = restored;
      }
    }
    _hiderPreviewPendingQuestionIds.clear();
    clearQuestionDrafts();
    _recomputeRegion();
    _syncTicker();
    _syncLobbyTicker();
    _reconcilePendingQuestionNotifications(restoreMissingForHider: true);
    await _persist();
    notifyListeners();
  }

  Future<void> createGame({
    required String name,
    required GameSize size,
    int customHidingPeriodMinutes = 60,
    double customHidingZoneRadiusMeters = 500,
  }) async {
    final created = JetLagGame.createDefault(
      id: _uuid.v4(),
      name: name.trim().isEmpty ? 'Hide & Seek (${size.label})' : name.trim(),
      size: size,
      customHidingPeriodMinutes: customHidingPeriodMinutes,
      customHidingZoneRadiusMeters: customHidingZoneRadiusMeters,
    ).copyWith(
      lobby: GameLobbyState(relayBaseUrl: _defaultRelayBaseUrl),
    );
    _games = [created, ..._games];
    _activeGame = created;
    _hiderPreviewPendingQuestionIds.clear();
    clearQuestionDrafts();
    _recomputeRegion();
    _syncTicker();
    _syncLobbyTicker();
    _reconcilePendingQuestionNotifications(restoreMissingForHider: true);
    await _persist();
    notifyListeners();
  }

  Future<void> switchGame(String gameId) async {
    final found = _games.where((g) => g.id == gameId).firstOrNull;
    if (found == null) return;
    _activeGame = found;
    _hiderPreviewPendingQuestionIds.clear();
    clearQuestionDrafts();
    _recomputeRegion();
    _syncTicker();
    _syncLobbyTicker();
    _reconcilePendingQuestionNotifications(restoreMissingForHider: true);
    await _persist();
    notifyListeners();
  }

  Future<void> renameActiveGame(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    await _updateActiveGame(_activeGame.copyWith(name: trimmed));
    notifyListeners();
  }

  Future<void> deleteGame(String gameId) async {
    if (_games.length <= 1) return;
    _games = _games.where((g) => g.id != gameId).toList();
    if (_activeGame.id == gameId) {
      _activeGame = _games.first;
      clearQuestionDrafts();
      _recomputeRegion();
      _syncTicker();
      _syncLobbyTicker();
      _reconcilePendingQuestionNotifications(restoreMissingForHider: true);
    }
    await _persist();
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Import & Export (.json file / shareable settings)
  // ---------------------------------------------------------------------------

  String exportGameJson({
    JetLagGame? game,
    bool settingsAndStationsOnly = false,
    GameExportOptions? options,
  }) {
    return _transferService.encodeGame(
      game ?? _activeGame,
      settingsAndStationsOnly: settingsAndStationsOnly,
      options: options,
    );
  }

  Future<GameExportResult> exportGameToFile({
    JetLagGame? game,
    bool settingsAndStationsOnly = false,
    GameExportOptions? options,
    String? customDirectoryOrPath,
  }) {
    return _transferService.exportGameToFile(
      game ?? _activeGame,
      settingsAndStationsOnly: settingsAndStationsOnly,
      options: options,
      customDirectoryOrPath: customDirectoryOrPath,
    );
  }

  GameTransferPreview inspectImportJson(String rawJson) =>
      _transferService.inspectJson(rawJson);

  Future<GameTransferPreview> inspectImportFile(String filePath) =>
      _transferService.inspectFile(filePath);

  Future<List<ExportedFileInfo>> listExportedGameFiles() =>
      _transferService.listAvailableExportFiles();

  Future<GameImportResult> importGamesFromJson(
    String rawJson, {
    bool openInSetup = false,
    bool stripRunProgress = false,
    bool preserveHostLobbyMode = false,
    bool replaceActiveSetup = false,
  }) async {
    final result = _transferService.decodeGames(
      rawJson,
      idGenerator: _uuid.v4,
    );
    return _commitImportedGames(
      result,
      openInSetup: openInSetup,
      stripRunProgress: stripRunProgress,
      preserveHostLobbyMode: preserveHostLobbyMode,
      replaceActiveSetup: replaceActiveSetup,
    );
  }

  Future<GameImportResult> importGamesFromFile(
    String filePath, {
    bool openInSetup = false,
    bool stripRunProgress = false,
    bool preserveHostLobbyMode = false,
    bool replaceActiveSetup = false,
  }) async {
    final result = await _transferService.importGamesFromFile(
      filePath,
      idGenerator: _uuid.v4,
    );
    return _commitImportedGames(
      result,
      openInSetup: openInSetup,
      stripRunProgress: stripRunProgress,
      preserveHostLobbyMode: preserveHostLobbyMode,
      replaceActiveSetup: replaceActiveSetup,
    );
  }

  Future<GameImportResult> _commitImportedGames(
    GameImportResult result, {
    required bool openInSetup,
    required bool stripRunProgress,
    required bool preserveHostLobbyMode,
    required bool replaceActiveSetup,
  }) async {
    if (!result.isSuccess) return result;
    final currentPlayerName = _activeGame.lobby.playerName;
    final imported = result.games.map((raw) {
      var g = stripRunProgress
          ? GameTransferService.stripRunProgressForSetupTemplate(raw)
          : raw;
      if (openInSetup) {
        g = g.copyWith(
          isSetupComplete: false,
          phase: GamePhase.setup,
        );
      }
      if (preserveHostLobbyMode) {
        g = g.copyWith(
          lobby: _withLocalPlayerUpserted(
            g.lobby.copyWith(
              enabled: true,
              isHost: true,
              playerName: currentPlayerName,
            ),
            roleOverride: g.role,
          ),
        );
      }
      return g;
    }).toList();

    if (replaceActiveSetup && !_activeGame.isSetupComplete) {
      final remaining =
          _games.where((g) => g.id != _activeGame.id).toList();
      _games = [...imported, ...remaining];
    } else {
      _games = [...imported, ..._games];
    }
    _activeGame = imported.first;
    clearQuestionDrafts();
    _recomputeRegion();
    _syncTicker();
    _syncLobbyTicker();
    await _persist();
    notifyListeners();
    return GameImportResult.success(imported);
  }

  // ---------------------------------------------------------------------------
  // Cards & Curses
  // ---------------------------------------------------------------------------

  Future<void> addCardFromCatalog(HiderCard template) async {
    final instance = HiderCard(
      id: _uuid.v4(),
      name: template.name,
      type: template.type,
      description: template.description,
      bonusMinutes: template.bonusMinutes,
      isInHand: true,
      isPlayed: false,
    );
    await _updateActiveGame(
      _activeGame.copyWith(cards: [..._activeGame.cards, instance]),
    );
    _hasPendingQuestionsPublish = true;
    await _publishQuestionsToLobby();
    notifyListeners();
  }

  Future<void> addCustomCard({
    required String name,
    required DeckCardType type,
    required String description,
    int bonusMinutes = 0,
  }) async {
    final card = HiderCard(
      id: _uuid.v4(),
      name: name.trim(),
      type: type,
      description: description.trim(),
      bonusMinutes: bonusMinutes,
      isInHand: true,
      isPlayed: false,
    );
    await _updateActiveGame(
      _activeGame.copyWith(cards: [..._activeGame.cards, card]),
    );
    _hasPendingQuestionsPublish = true;
    await _publishQuestionsToLobby();
    notifyListeners();
  }

  /// Marks a curse cleared so it disappears from active curses and notifies Hiders.
  /// Only Seekers are allowed to clear curses.
  Future<void> clearCurse(String curseId) async {
    if (_activeGame.role != PlayerRole.seeker) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final updated = _activeGame.cards
        .map((c) => c.id == curseId
            ? c.copyWith(
                isPlayed: true,
                isInHand: false,
                clearedByRole: _activeGame.role.name,
                clearedAtEpochMs: nowMs,
              )
            : c)
        .toList();
    await _updateActiveGame(_activeGame.copyWith(cards: updated));
    _hasPendingQuestionsPublish = true;
    await _publishQuestionsToLobby();
    notifyListeners();
  }

  void dismissClearedCurseAlert(String curseId) {
    _acknowledgedClearedCurseIds.add(curseId);
    _pendingClearedCurseAlerts.removeWhere((c) => c.id == curseId);
    notifyListeners();
  }

  void dismissSeekerCurseAlert(String curseId) {
    _notifiedSeekerCurseIds.add(curseId);
    _pendingSeekerCurseAlerts.removeWhere((c) => c.id == curseId);
  }

  Future<void> toggleCardPlayed(String cardId) async {
    final updated = _activeGame.cards
        .map((c) => c.id == cardId
            ? c.copyWith(isPlayed: !c.isPlayed, isInHand: c.isPlayed)
            : c)
        .toList();
    await _updateActiveGame(_activeGame.copyWith(cards: updated));
    _hasPendingQuestionsPublish = true;
    await _publishQuestionsToLobby();
    notifyListeners();
  }

  Future<void> removeCard(String cardId) async {
    final updated = _activeGame.cards.where((c) => c.id != cardId).toList();
    await _updateActiveGame(_activeGame.copyWith(cards: updated));
    _hasPendingQuestionsPublish = true;
    await _publishQuestionsToLobby();
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Internals
  // ---------------------------------------------------------------------------

  void _recomputeRegion() {
    try {
      _analysis = MapGeometryEngine.analyze(
        gameAreaOuter: _activeGame.gameAreaPoints,
        gameAreaPolygons: _activeGame.effectiveRegionPolygons,
        questions: effectiveQuestionsForMap,
        elevationGrid: _activeGame.elevationGrid,
      );
    } catch (e) {
      debugPrint('Region recompute fallback after geometry error: $e');
      final rawPolys = _activeGame.effectiveRegionPolygons
          .map((ring) => GeoPolygon(outer: ring))
          .toList();
      _analysis = RegionAnalysis(
        validPolygons: rawPolys,
        eliminatedPolygons: const [],
        outsideMaskPolygons: const [],
        totalAreaSqKm: 0,
        remainingAreaSqKm: 0,
        eliminatedAreaSqKm: 0,
      );
    }
  }

  void _syncTicker() {
    final hasActiveQuestionCountdown =
        _activeGame.questions.any((q) => q.answerAvailableAtEpochMs != null);
    final needsTick = _activeGame.questionTimer.isRunning ||
        hasActiveQuestionCountdown ||
        (_activeGame.phase == GamePhase.hiding &&
            _activeGame.hidingTimer.isRunning);
    if (needsTick && _ticker == null) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (_activeGame.phase == GamePhase.hiding &&
            _activeGame.hidingTimer.effectiveRemainingSeconds() <= 0) {
          unawaited(completeHidingTimerNow());
          return;
        }
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final readyToReveal = _activeGame.questions.any(
          (q) =>
              q.answerAvailableAtEpochMs != null &&
              nowMs >= q.answerAvailableAtEpochMs!,
        );
        if (readyToReveal) {
          unawaited(revealPendingQuestionAnswersNow());
        } else {
          notifyListeners();
        }
      });
    } else if (!needsTick) {
      _ticker?.cancel();
      _ticker = null;
    }
  }

  void _stopFirebaseStream() {
    _firebaseDebounceTimer?.cancel();
    _firebaseDebounceTimer = null;
    _firebaseReconnectTimer?.cancel();
    _firebaseReconnectTimer = null;
    _firebaseStreamSub?.cancel();
    _firebaseStreamSub = null;
    _firebaseStreamKey = null;
  }

  void _syncFirebaseStream(GameLobbyState l, bool needsLobbyPoll) {
    final useFirebase = needsLobbyPoll &&
        _lobbySyncService.supportsRealtimeStream &&
        LobbySyncService.isFirebaseUrl(l.relayBaseUrl);
    if (!useFirebase) {
      _stopFirebaseStream();
      return;
    }
    final key = '${l.relayBaseUrl}|${LobbySyncService.normalizeRoomCode(l.roomCode)}';
    if (_firebaseStreamKey == key && _firebaseStreamSub != null) {
      return;
    }
    _stopFirebaseStream();
    _firebaseStreamKey = key;
    var sawInitialEvent = false;
    _firebaseStreamSub = _lobbySyncService
        .openFirebaseRoomStream(
          roomCode: l.roomCode,
          relayBaseUrl: l.relayBaseUrl,
        )
        .listen(
      (_) {
        if (_isDisposed) return;
        // Skip redundant immediate sync on initial SSE connect if already syncing.
        if (!sawInitialEvent) {
          sawInitialEvent = true;
          if (_isSyncingLobby) return;
        }
        _firebaseDebounceTimer?.cancel();
        _firebaseDebounceTimer = Timer(const Duration(milliseconds: 250), () {
          if (!_isDisposed && !_isSyncingLobby) {
            unawaited(syncLobbyNow());
          }
        });
      },
      onDone: () {
        _firebaseStreamSub = null;
        if (_isDisposed) return;
        _firebaseReconnectTimer?.cancel();
        _firebaseReconnectTimer = Timer(const Duration(seconds: 3), () {
          if (!_isDisposed) {
            _syncLobbyTicker();
          }
        });
      },
      onError: (_) {
        _firebaseStreamSub = null;
      },
    );
  }

  void _syncLobbyTicker() {
    final l = _activeGame.lobby;
    final needsLobbyPoll = l.enabled &&
        l.liveSyncEnabled &&
        l.roomCode.trim().isNotEmpty &&
        _activeGame.phase != GamePhase.setup;
    _syncFirebaseStream(l, needsLobbyPoll);
    if (needsLobbyPoll && _lobbyTimer == null) {
      // Firebase uses real-time SSE streaming with a gentle 15s fallback heartbeat;
      // ntfy.sh uses a jittered 24-29s interval to stay within public rate limits.
      final intervalSecs = LobbySyncService.isFirebaseUrl(l.relayBaseUrl)
          ? 15
          : (24 + math.Random().nextInt(6));
      _lobbyTimer = Timer.periodic(Duration(seconds: intervalSecs), (_) {
        if (!_isSyncingLobby && !_isLobbyBackedOff) {
          unawaited(syncLobbyNow());
        }
      });
    } else if (!needsLobbyPoll) {
      _lobbyTimer?.cancel();
      _lobbyTimer = null;
    }
    _syncBackgroundLocationTracking();
  }

  Future<void> _updateActiveGame(
    JetLagGame updated, {
    bool recompute = false,
  }) async {
    _activeGame = updated.copyWith(updatedAt: DateTime.now());
    _games = _games
        .map((g) => g.id == _activeGame.id ? _activeGame : g)
        .toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    if (recompute) {
      _recomputeRegion();
    }
    await _persist();
  }

  Future<void> _persist() async {
    final persistedActiveId = _stashedRunningGameId ?? _activeGame.id;
    final persistedGames = _draftHostGameId == null
        ? _games
        : _games.where((g) => g.id != _draftHostGameId).toList();
    await _storage.saveAll(persistedGames, persistedActiveId);
  }
}
