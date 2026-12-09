import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../geometry/map_geometry_engine.dart';
import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../models/lobby_models.dart';
import '../models/question_models.dart';
import '../models/station_models.dart';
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

/// Central reactive state controller for the Jet Lag Hide & Seek app.
class GameController extends ChangeNotifier {
  GameController({
    GameStorageService? storage,
    LocationService? locationService,
    TrainStationService? stationService,
    RegionSearchService? regionSearchService,
    GameTransferService? transferService,
    LandmarkSearchService? landmarkService,
    LobbySyncService? lobbySyncService,
    LocalNotificationService? notificationService,
  })  : _storage = storage ?? GameStorageService(),
        _locationService = locationService ?? LocationService(),
        _stationService = stationService ?? TrainStationService(),
        _regionSearchService = regionSearchService ?? RegionSearchService(),
        _transferService = transferService ?? GameTransferService(),
        _landmarkService = landmarkService ?? LandmarkSearchService(),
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
  final LobbySyncService _lobbySyncService;
  final LocalNotificationService _notificationService;

  List<JetLagGame> _games = [];
  late JetLagGame _activeGame;
  RegionAnalysis _analysis = const RegionAnalysis.empty();

  bool _isInitialized = false;
  bool _isDisposed = false;
  bool _isLocating = false;
  GeoPoint? _currentLocation;
  String? _locationError;
  bool _useMockGps = false;
  GeoPoint _mockGpsLocation = const GeoPoint(47.3769, 8.5417);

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

  // Lobby sync state
  final String _lobbyClientId = _uuid.v4();
  bool _isSyncingLobby = false;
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
  String? _lastAppliedQuestionsBatchId;
  bool _hasPendingQuestionsPublish = false;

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
  MeasuringCategory? _previewLandmarkCategory;
  bool _debugRevealHiderToSeeker = false;
  bool _showLandmarkPreviewsOnMap = true;
  bool _showQuestionIcons = true;
  bool _showQuestionLines = true;
  bool _debugDisableQuestionWait = false;
  bool _isRevealingPendingQuestions = false;
  final List<TrackedQuestion> _redoQuestions = <TrackedQuestion>[];
  final List<HiderCard> _pendingClearedCurseAlerts = <HiderCard>[];
  final Set<String> _acknowledgedClearedCurseIds = <String>{};
  final List<TrackedQuestion> _pendingSeekerAnswerAlerts = <TrackedQuestion>[];
  final Set<String> _notifiedHiderQuestionIds = <String>{};
  final Set<String> _notifiedSeekerAnswerIds = <String>{};

  Timer? _ticker;
  Timer? _lobbyTimer;

  bool get isInitialized => _isInitialized;
  List<JetLagGame> get games => List.unmodifiable(_games);
  JetLagGame get activeGame => _activeGame;
  RegionAnalysis get analysis => _analysis;

  bool get isLocating => _isLocating;
  GeoPoint? get currentLocation =>
      _useMockGps ? _mockGpsLocation : _currentLocation;
  String? get locationError => _locationError;
  bool get useMockGps => _useMockGps;
  GeoPoint get mockGpsLocation => _mockGpsLocation;

  MapPlacementTool get activeTool => _activeTool;
  List<GeoPoint> get draftAreaPoints => List.unmodifiable(_draftAreaPoints);
  GeoPoint? get draftRadarCenter => _draftRadarCenter;
  double? get draftRadarRadiusMeters => _draftRadarRadiusMeters;
  GeoPoint? get draftThermoStart => _draftThermoStart;
  GeoPoint? get draftThermoEnd => _draftThermoEnd;
  double? get draftThermoTargetMeters => _draftThermoTargetMeters;
  GeoPoint? get draftMeasuringSeeker => _draftMeasuringSeeker;
  List<GeoPoint> get draftMeasuringLandmarks =>
      List.unmodifiable(_draftMeasuringLandmarks);
  List<String> get draftMeasuringLandmarkNames =>
      List.unmodifiable(_draftMeasuringLandmarkNames);
  MeasuringCategory? get previewLandmarkCategory => _previewLandmarkCategory;
  bool get debugRevealHiderToSeeker => _debugRevealHiderToSeeker;
  bool get showLandmarkPreviewsOnMap => _showLandmarkPreviewsOnMap;
  bool get showQuestionIcons => _showQuestionIcons;
  bool get showQuestionLines => _showQuestionLines;
  bool get debugDisableQuestionWait => _debugDisableQuestionWait;
  bool get canRedoQuestion => _redoQuestions.isNotEmpty;
  List<HiderCard> get pendingClearedCurseAlerts =>
      List.unmodifiable(_pendingClearedCurseAlerts);
  List<TrackedQuestion> get pendingSeekerAnswerAlerts =>
      List.unmodifiable(_pendingSeekerAnswerAlerts);

  void dismissSeekerAnswerAlert(String questionId) {
    _pendingSeekerAnswerAlerts.removeWhere((q) => q.id == questionId);
  }

  bool get hasPendingQuestionAnswer =>
      _activeGame.questions.any((q) => q.isWaitingForAnswer);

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

  /// Named landmarks to render on the map when all-landmark icons are enabled.
  List<({GeoPoint location, String name, MeasuringCategory category})>
      get previewLandmarksForMap {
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

  /// Candidate landmarks restricted strictly to categories that have actually
  /// been asked in active, revealed [MeasuringQuestion]s or [MatchingQuestion]s.
  List<({GeoPoint location, String name, MeasuringCategory category})>
      get askedMeasuringCandidateLandmarksForMap {
    final askedMeasuring = _activeGame.questions
        .whereType<MeasuringQuestion>()
        .where((q) => q.isActive && q.isAnswerRevealed)
        .toList();
    final askedMatching = _activeGame.questions
        .whereType<MatchingQuestion>()
        .where((q) => q.isActive && q.isAnswerRevealed)
        .toList();
    if (askedMeasuring.isEmpty && askedMatching.isEmpty) return const [];

    final askedCategories = {
      ...askedMeasuring.map((q) => q.category),
      ...askedMatching.map((q) => q.category),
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
    return result;
  }

  bool get isFetchingLandmarks => _isFetchingLandmarks;
  String? get landmarkFetchError => _landmarkFetchError;
  String? get landmarkFetchStatus => _landmarkFetchStatus;

  GameLobbyState get lobby => _activeGame.lobby;
  bool get isSyncingLobby => _isSyncingLobby;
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
    return MapGeometryEngine.isPointInValidRegion(station.location, _analysis);
  }

  int get validActiveStationCount {
    final stations = activeStations;
    if (!_activeGame.hasGameArea) return stations.length;
    return stations.where(isStationInValidRegion).length;
  }

  bool isRegionPlaceSelected(RegionPlace place) =>
      _activeGame.selectedRegions.any((r) => r.id == place.id);

  Future<void> initialize() async {
    if (_isInitialized) return;
    unawaited(_notificationService.initialize());
    try {
      final loaded = await _storage.loadAll().timeout(
            const Duration(seconds: 5),
            onTimeout: () => (games: <JetLagGame>[], activeGameId: null),
          );
      if (loaded.games.isEmpty) {
        final starter = JetLagGame.createDefault(
          id: _uuid.v4(),
          name: 'Game 1 (Medium)',
          size: GameSize.medium,
        );
        _games = [starter];
        _activeGame = starter;
        try {
          await _persist();
        } catch (e) {
          debugPrint('JetLagGame initial persist warning: $e');
        }
      } else {
        _games = loaded.games;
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

    _recomputeRegion();
    _syncTicker();
    _syncLobbyTicker();
    _isInitialized = true;
    notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _ticker?.cancel();
    _lobbyTimer?.cancel();
    super.dispose();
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
      if (_activeGame.lobby.enabled && res.point != null) {
        await _recordOwnGroupLocation(res.point!, publishIfLive: true);
      }
    } else {
      _locationError = res.errorMessage;
    }
    notifyListeners();
    return res.point;
  }

  void setMockGpsEnabled(bool enabled, {GeoPoint? initialLocation}) {
    _useMockGps = enabled;
    if (initialLocation != null) {
      _mockGpsLocation = initialLocation;
    }
    if (enabled) {
      _locationError = null;
      _currentLocation = _mockGpsLocation;
    }
    notifyListeners();
  }

  void setMockGpsLocation(GeoPoint point) {
    _useMockGps = true;
    _mockGpsLocation = point;
    _locationError = null;
    _currentLocation = point;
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
    if (tool == MapPlacementTool.drawGameArea &&
        _activeTool != MapPlacementTool.drawGameArea) {
      _draftAreaPoints = List<GeoPoint>.from(_activeGame.gameAreaPoints);
    }
    _activeTool = tool;
    notifyListeners();
  }

  void cancelPlacement() {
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
        _activeTool = MapPlacementTool.none;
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
        _activeTool = _draftMeasuringLandmarks.isEmpty
            ? MapPlacementTool.measuringLandmark
            : MapPlacementTool.none;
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

  Future<void> saveDraftGameArea() async {
    if (_draftAreaPoints.length < 3) return;
    await _updateActiveGame(
      _activeGame.copyWith(
        gameAreaPoints: _draftAreaPoints,
        selectedRegions: const [],
        cachedLandmarks: const {},
      ),
      recompute: true,
    );
    _draftAreaPoints = [];
    _activeTool = MapPlacementTool.none;
    notifyListeners();
  }

  Future<void> setPresetCircleGameArea(GeoPoint center, double radiusMeters) async {
    final ring = GeoMath.circleRing(center, radiusMeters, segments: 32);
    await _updateActiveGame(
      _activeGame.copyWith(
        gameAreaPoints: ring,
        selectedRegions: const [],
        cachedLandmarks: const {},
      ),
      recompute: true,
    );
    _draftAreaPoints = [];
    _activeTool = MapPlacementTool.none;
    notifyListeners();
  }

  Future<void> setGameAreaPoints(List<GeoPoint> points) async {
    if (points.length < 3) return;
    await _updateActiveGame(
      _activeGame.copyWith(
        gameAreaPoints: List<GeoPoint>.from(points),
        selectedRegions: const [],
        cachedLandmarks: const {},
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

    await _updateActiveGame(
      _activeGame.copyWith(
        selectedRegions: updatedRegions,
        gameAreaPoints: updatedRegions.first.points,
        districts: const [],
        apiStations: const [],
        cachedLandmarks: const {},
        clearStationsFetchedAt: true,
      ),
      recompute: true,
    );
    _draftAreaPoints = [];
    _activeTool = MapPlacementTool.none;
    notifyListeners();
    unawaited(fetchDistrictsInRegion());
  }

  Future<List<DistrictBoundary>> fetchDistrictsInRegion() async {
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
    if (_activeGame.districts.isEmpty) return;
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
    await _updateActiveGame(
      _activeGame.copyWith(
        gameAreaPoints: const [],
        selectedRegions: const [],
        districts: const [],
        apiStations: const [],
        cachedLandmarks: const {},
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
    _includeSubwayAndLightRail = value;
    notifyListeners();
  }

  Future<StationFetchResult> fetchStationsInRegion({
    bool? includeSubwayAndLightRail,
  }) async {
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
    final updated =
        _activeGame.customStations.where((s) => s.id != stationId).toList();
    await _updateActiveGame(
      _activeGame.copyWith(customStations: updated),
    );
    notifyListeners();
  }

  Future<void> clearCustomStations() async {
    if (_activeGame.customStations.isEmpty) return;
    await _updateActiveGame(
      _activeGame.copyWith(customStations: const []),
    );
    notifyListeners();
  }

  Future<void> clearApiStations() async {
    if (_activeGame.apiStations.isEmpty) return;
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

  void setDraftRadarRadius(double? meters) {
    if (_draftRadarRadiusMeters == meters) return;
    _draftRadarRadiusMeters = meters;
    notifyListeners();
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
    if (!_activeGame.hasGameArea || categories.isEmpty) return results;

    _isFetchingLandmarks = true;
    _landmarkFetchError = null;
    final nextCache = Map<String, List<LandmarkPin>>.from(
      _activeGame.cachedLandmarks,
    );

    for (var i = 0; i < categories.length; i++) {
      final category = categories[i];
      _landmarkFetchStatus =
          'Loading ${category.label} (${i + 1}/${categories.length})...';
      notifyListeners();

      if (i > 0) {
        await Future<void>.delayed(const Duration(milliseconds: 1050));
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

    await _updateActiveGame(_activeGame.copyWith(cachedLandmarks: nextCache));
    _isFetchingLandmarks = false;
    _landmarkFetchStatus = null;
    notifyListeners();
    return results;
  }

  Future<void> clearCachedLandmarks() async {
    if (_activeGame.cachedLandmarks.isEmpty) return;
    await _updateActiveGame(
      _activeGame.copyWith(cachedLandmarks: const {}),
    );
    notifyListeners();
  }

  void clearQuestionDrafts() {
    _draftRadarCenter = null;
    _draftRadarRadiusMeters = null;
    _draftThermoStart = null;
    _draftThermoEnd = null;
    _draftThermoTargetMeters = null;
    _draftMeasuringSeeker = null;
    _draftMeasuringLandmarks.clear();
    _draftMeasuringLandmarkNames.clear();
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
    );
    await _appendQuestion(question);
    _draftRadarCenter = null;
    _draftRadarRadiusMeters = null;
  }

  Future<void> addThermometerQuestion({
    required GeoPoint start,
    required GeoPoint end,
    required bool isHotter,
    double? targetDistanceMeters,
    String notes = '',
    int? answerAvailableAtEpochMs,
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
    );
    await _appendQuestion(question);
    _draftThermoStart = null;
    _draftThermoEnd = null;
    _draftThermoTargetMeters = null;
  }

  Future<void> addMeasuringQuestion({
    required GeoPoint seekerPosition,
    required List<GeoPoint> landmarks,
    required MeasuringCategory category,
    required bool isCloser,
    String customLabel = '',
    String notes = '',
    int? answerAvailableAtEpochMs,
  }) async {
    final question = MeasuringQuestion(
      id: _uuid.v4(),
      createdAt: DateTime.now(),
      isActive: true,
      seekerPosition: seekerPosition,
      landmarks: List<GeoPoint>.from(landmarks),
      category: category,
      isCloser: isCloser,
      customLabel: customLabel,
      notes: notes,
      answerAvailableAtEpochMs: answerAvailableAtEpochMs,
    );
    await _appendQuestion(question);
    _draftMeasuringSeeker = null;
    _draftMeasuringLandmarks.clear();
    _draftMeasuringLandmarkNames.clear();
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
    );
    await _appendQuestion(question);
    _draftMeasuringSeeker = null;
    _draftMeasuringLandmarks.clear();
    _draftMeasuringLandmarkNames.clear();
    _landmarkFetchError = null;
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

  Future<void> addDistrictMatchingQuestion({
    required GeoPoint seekerPosition,
    required DistrictBoundary district,
    required bool isSame,
    String notes = '',
    int? answerAvailableAtEpochMs,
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
    );
    await _appendQuestion(question);
    _draftMeasuringSeeker = null;
    _landmarkFetchError = null;
  }

  // ---------------------------------------------------------------------------
  // Lobby (2-Group GPS Tracking & Auto-Answer)
  // ---------------------------------------------------------------------------

  Future<LobbyPublishResult> hostLobby({
    String? roomCode,
    bool publishSetup = true,
  }) async {
    final code = (roomCode != null && roomCode.trim().isNotEmpty)
        ? roomCode.trim().toUpperCase()
        : (_activeGame.lobby.roomCode.trim().isNotEmpty
            ? _activeGame.lobby.roomCode.trim().toUpperCase()
            : LobbySyncService.generateRoomCode());
    await updateLobbyConfig(
      enabled: true,
      isHost: true,
      roomCode: code,
      liveSyncEnabled: true,
    );
    if (!publishSetup) {
      return const LobbyPublishResult.success();
    }
    return publishGameSetupToLobby();
  }

  Future<GameImportResult> joinLobbyAndPullSetup(String roomCode) async {
    final clean = roomCode.trim().toUpperCase();
    if (clean.isEmpty) {
      return const GameImportResult.failure('Enter the host room code first.');
    }
    await updateLobbyConfig(
      enabled: true,
      isHost: false,
      roomCode: clean,
      liveSyncEnabled: true,
    );
    return pullGameSetupFromLobby();
  }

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
  }) async {
    final nextLobby = _activeGame.lobby.copyWith(
      enabled: enabled,
      isHost: isHost,
      roomCode: roomCode?.trim().toUpperCase(),
      playerName: playerName,
      relayBaseUrl: relayBaseUrl,
      liveSyncEnabled: liveSyncEnabled,
      autoAnswerEnabled: autoAnswerEnabled,
      hideHiderPinFromSeeker: hideHiderPinFromSeeker,
    );
    await _updateActiveGame(_activeGame.copyWith(lobby: nextLobby));
    _syncLobbyTicker();
    notifyListeners();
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
    final nextLobby = team == PlayerRole.seeker
        ? _activeGame.lobby.copyWith(seekerGroupGps: reading)
        : _activeGame.lobby.copyWith(hiderGroupGps: reading);
    await _updateActiveGame(_activeGame.copyWith(lobby: nextLobby));
    if (publishIfLive &&
        nextLobby.enabled &&
        nextLobby.liveSyncEnabled &&
        nextLobby.roomCode.trim().isNotEmpty) {
      unawaited(
        _lobbySyncService.publishGroupLocation(
          roomCode: nextLobby.roomCode,
          team: team,
          location: location,
          playerName: reading.updatedBy,
          relayBaseUrl: nextLobby.relayBaseUrl,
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
    if (now.difference(_lastPublishedAt!) >= const Duration(seconds: 60)) {
      return true;
    }
    return GeoMath.haversineMeters(_lastPublishedLocation!, point) >= 15.0;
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
    notifyListeners();

    if (_hasPendingQuestionsPublish) {
      await _publishQuestionsToLobby();
    }

    if (fetchLocationFirst) {
      final loc = currentLocation ?? await fetchCurrentLocation();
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
    _isSyncingLobby = false;

    if (poll.isSuccess) {
      _consecutiveLobby429s = 0;
      _lobbyBackoffUntil = null;
      if (poll.latestServerEventTimeSeconds != null) {
        _lastPollUnixSeconds = poll.latestServerEventTimeSeconds;
      }
      var nextLobby = _activeGame.lobby;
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

      var nextQuestions = _activeGame.questions;
      var nextCards = _activeGame.cards;
      var questionsChanged = false;
      final incomingQuestions = poll.sharedQuestions;
      final incomingCards = poll.sharedCards;
      final incomingTs = poll.sharedQuestionsUpdatedAtMs ?? 0;
      final incomingBatchId = poll.sharedQuestionsBatchId;
      final fromSelf = poll.sharedQuestionsClientId != null &&
          poll.sharedQuestionsClientId == _lobbyClientId;
      final isNewBatch = incomingBatchId != null &&
          incomingBatchId.isNotEmpty &&
          incomingBatchId != _lastAppliedQuestionsBatchId;
      if (incomingQuestions != null &&
          !fromSelf &&
          !_hasPendingQuestionsPublish &&
          (incomingTs > _lastSyncedQuestionsUpdatedAtMs ||
              (isNewBatch && incomingTs >= _lastSyncedQuestionsUpdatedAtMs))) {
        _lastSyncedQuestionsUpdatedAtMs = incomingTs;
        _lastAppliedQuestionsBatchId = incomingBatchId;
        nextQuestions = incomingQuestions;
        if (incomingCards != null) {
          if (_activeGame.role == PlayerRole.hider) {
            for (final card in incomingCards) {
              if (card.type == DeckCardType.curse &&
                  card.isPlayed &&
                  card.clearedByRole == PlayerRole.seeker.name &&
                  !_acknowledgedClearedCurseIds.contains(card.id) &&
                  !_pendingClearedCurseAlerts.any((a) => a.id == card.id)) {
                _pendingClearedCurseAlerts.add(card);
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
      await _updateActiveGame(
        _activeGame.copyWith(
          lobby: nextLobby,
          questions: nextQuestions,
          cards: nextCards,
          questionTimer: syncedTimer,
        ),
        recompute: questionsChanged,
      );
      if (questionsChanged) {
        _notifyQuestionChanges(previous: prevQuestions, next: nextQuestions);
      }
      if (questionsChanged) {
        _syncTicker();
      }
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
      return const LobbyPublishResult.failure('Enable Lobby & set a room code first.');
    }
    _isSyncingLobby = true;
    _lobbySyncError = null;
    notifyListeners();

    final res = await _lobbySyncService.publishGameSetup(
      roomCode: _activeGame.lobby.roomCode,
      game: _activeGame,
      relayBaseUrl: _activeGame.lobby.relayBaseUrl,
    );
    _isSyncingLobby = false;
    if (!res.isSuccess) {
      _lobbySyncError = res.errorMessage;
    } else {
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
    final merged = shared.copyWith(
      role: _activeGame.role,
      questions: poll.sharedQuestions ?? _activeGame.questions,
      cards: poll.sharedCards ?? _activeGame.cards,
      lobby: _activeGame.lobby.copyWith(
        seekerGroupGps: poll.seekerGps ?? _activeGame.lobby.seekerGroupGps,
        hiderGroupGps: poll.hiderGps ?? _activeGame.lobby.hiderGroupGps,
      ),
      isSetupComplete: _activeGame.isSetupComplete,
    );
    await _updateActiveGame(merged, recompute: true);
    notifyListeners();
    return GameImportResult.success([merged]);
  }

  Future<({bool isHit, double distanceMeters})?> autoAnswerRadar({
    required GeoPoint center,
    required double radiusMeters,
    String notes = '',
  }) async {
    final hiderPos = effectiveHiderGroupLocation;
    if (hiderPos == null) return null;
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
      answerAvailableAtEpochMs: _debugDisableQuestionWait
          ? null
          : DateTime.now()
              .add(const Duration(minutes: 5))
              .millisecondsSinceEpoch,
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
    if (hiderPos == null) return null;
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
      answerAvailableAtEpochMs: _debugDisableQuestionWait
          ? null
          : DateTime.now()
              .add(const Duration(minutes: 5))
              .millisecondsSinceEpoch,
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
    String customLabel = '',
    String notes = '',
  }) async {
    final hiderPos = effectiveHiderGroupLocation;
    if (hiderPos == null) return null;
    final eval = AutoAnswerEngine.evaluateMeasuring(
      seekerPosition: seekerPosition,
      hiderPosition: hiderPos,
      landmarks: landmarks,
    );
    if (eval == null) return null;
    await addMeasuringQuestion(
      seekerPosition: seekerPosition,
      landmarks: landmarks,
      category: category,
      isCloser: eval.isCloser,
      customLabel: customLabel,
      notes: notes,
      answerAvailableAtEpochMs: _debugDisableQuestionWait
          ? null
          : DateTime.now()
              .add(const Duration(minutes: 5))
              .millisecondsSinceEpoch,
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
    final hiderPos = effectiveHiderGroupLocation;
    if (hiderPos == null) return null;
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
      answerAvailableAtEpochMs: _debugDisableQuestionWait
          ? null
          : DateTime.now()
              .add(const Duration(minutes: 5))
              .millisecondsSinceEpoch,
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
    final hiderPos = effectiveHiderGroupLocation;
    if (hiderPos == null) return null;
    final eval = AutoAnswerEngine.evaluateMatchingDistrict(
      seekerPosition: seekerPosition,
      hiderPosition: hiderPos,
      districts: _activeGame.districts,
      overrideSeekerDistrict: district,
    );
    if (eval == null) return null;
    await addDistrictMatchingQuestion(
      seekerPosition: seekerPosition,
      district: eval.seekerDistrict,
      isSame: eval.isSame,
      notes: notes,
      answerAvailableAtEpochMs: _debugDisableQuestionWait
          ? null
          : DateTime.now()
              .add(const Duration(minutes: 5))
              .millisecondsSinceEpoch,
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
    final nextLobby = _activeGame.role == PlayerRole.seeker
        ? _activeGame.lobby.copyWith(seekerGroupGps: reading)
        : _activeGame.lobby.copyWith(hiderGroupGps: reading);
    await _updateActiveGame(_activeGame.copyWith(lobby: nextLobby));
    if (publishIfLive &&
        nextLobby.liveSyncEnabled &&
        nextLobby.roomCode.trim().isNotEmpty) {
      await _lobbySyncService.publishGroupLocation(
        roomCode: nextLobby.roomCode,
        team: _activeGame.role,
        location: point,
        playerName: nextLobby.playerName,
        relayBaseUrl: nextLobby.relayBaseUrl,
      );
    }
  }

  Future<void> _publishQuestionsToLobby() async {
    final l = _activeGame.lobby;
    if (!l.enabled || l.roomCode.trim().isEmpty) {
      _hasPendingQuestionsPublish = false;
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
      _lastAppliedQuestionsBatchId = batchId;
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
      final revealed = _activeGame.questions
          .map((q) => q.copyWith(clearAnswerWait: true))
          .toList();
      final nextTimer = _debugDisableQuestionWait || hasAnyPendingField
          ? const CountdownTimerState(
              totalSeconds: 300,
              remainingSeconds: 300,
              isRunning: false,
            )
          : _activeGame.questionTimer;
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

  void _notifyQuestionChanges({
    required List<TrackedQuestion> previous,
    required List<TrackedQuestion> next,
  }) {
    final prevById = {for (final q in previous) q.id: q};
    if (_activeGame.role == PlayerRole.hider) {
      for (final q in next) {
        if (!prevById.containsKey(q.id) &&
            _notifiedHiderQuestionIds.add(q.id)) {
          final notes = q.notes.trim();
          final body = notes.isNotEmpty
              ? '${q.title} · $notes'
              : (q.isWaitingForAnswer
                  ? '${q.title} — Tap to view or send answer early'
                  : q.title);
          unawaited(
            _notificationService.showPush(
              id: q.id.hashCode & 0x7fffffff,
              title: 'New Question',
              body: body,
            ),
          );
        }
      }
    } else if (_activeGame.role == PlayerRole.seeker) {
      for (final q in next) {
        final prev = prevById[q.id];
        final newlyAnswered =
            q.isAnswerRevealed && (prev == null || prev.isWaitingForAnswer);
        if (newlyAnswered && _notifiedSeekerAnswerIds.add(q.id)) {
          _pendingSeekerAnswerAlerts.add(q);
          unawaited(
            _notificationService.showPush(
              id: (q.id.hashCode ^ 0x1337) & 0x7fffffff,
              title: 'Answer Arrived',
              body: '${q.title}: ${q.answerLabel}',
            ),
          );
        }
      }
    }
  }

  CountdownTimerState _nextTimerForQuestions(List<TrackedQuestion> questions) {
    final stillWaiting = questions.any((q) => q.isWaitingForAnswer);
    return (stillWaiting && !_debugDisableQuestionWait)
        ? _activeGame.questionTimer
        : const CountdownTimerState(
            totalSeconds: 300,
            remainingSeconds: 300,
            isRunning: false,
          );
  }

  /// Lets the Hider choose or confirm the answer to a pending [questionId]
  /// early, ending its waiting timer, recomputing map area, and syncing to Seekers.
  Future<void> answerQuestionEarly(
    String questionId, {
    bool? outcome,
  }) async {
    if (_activeGame.role != PlayerRole.hider) return;
    final updated = _activeGame.questions.map((q) {
      if (q.id != questionId) return q;
      return q.copyWith(
        positiveOutcome: outcome ?? q.currentOutcome,
        clearAnswerWait: true,
      );
    }).toList();
    await _updateActiveGame(
      _activeGame.copyWith(
        questions: updated,
        questionTimer: _nextTimerForQuestions(updated),
      ),
      recompute: true,
    );
    _syncTicker();
    if (_activeGame.lobby.enabled &&
        _activeGame.lobby.roomCode.trim().isNotEmpty) {
      _hasPendingQuestionsPublish = true;
      await _publishQuestionsToLobby();
    }
    notifyListeners();
  }

  Future<void> _appendQuestion(TrackedQuestion question) async {
    _redoQuestions.clear();
    final nextTimer = _debugDisableQuestionWait
        ? _activeGame.questionTimer
        : CountdownTimerState(
            totalSeconds: 300,
            remainingSeconds: 300,
            isRunning: true,
            lastStartedAtEpochMs: DateTime.now().millisecondsSinceEpoch,
          );
    await _updateActiveGame(
      _activeGame.copyWith(
        questions: [..._activeGame.questions, question],
        questionTimer: nextTimer,
      ),
      recompute: true,
    );
    _activeTool = MapPlacementTool.none;
    _syncTicker();
    if (_activeGame.lobby.enabled &&
        _activeGame.lobby.roomCode.trim().isNotEmpty) {
      _hasPendingQuestionsPublish = true;
      await _publishQuestionsToLobby();
    }
    notifyListeners();
  }

  Future<void> _applyQuestionListChange(List<TrackedQuestion> updated) async {
    await _updateActiveGame(
      _activeGame.copyWith(
        questions: updated,
        questionTimer: _nextTimerForQuestions(updated),
      ),
      recompute: true,
    );
    _syncTicker();
    _hasPendingQuestionsPublish = true;
    notifyListeners();
    await _publishQuestionsToLobby();
  }

  Future<void> toggleQuestionActive(String id) async {
    final updated = _activeGame.questions
        .map((q) => q.id == id ? q.copyWith(isActive: !q.isActive) : q)
        .toList();
    await _updateActiveGame(
      _activeGame.copyWith(questions: updated),
      recompute: true,
    );
    _hasPendingQuestionsPublish = true;
    await _publishQuestionsToLobby();
    notifyListeners();
  }

  Future<void> removeQuestion(String id) async {
    final updated = _activeGame.questions.where((q) => q.id != id).toList();
    await _applyQuestionListChange(updated);
  }

  Future<void> undoLastQuestion() async {
    if (_activeGame.questions.isEmpty) return;
    _redoQuestions.add(_activeGame.questions.last);
    final updated = _activeGame.questions
        .sublist(0, _activeGame.questions.length - 1);
    await _applyQuestionListChange(updated);
  }

  Future<void> redoLastQuestion() async {
    if (_redoQuestions.isEmpty) return;
    final restored = _redoQuestions.removeLast();
    await _applyQuestionListChange([..._activeGame.questions, restored]);
  }

  Future<void> clearAllQuestions() async {
    if (_activeGame.questions.isEmpty) return;
    _redoQuestions.clear();
    await _applyQuestionListChange(const []);
  }

  // ---------------------------------------------------------------------------
  // Game Settings, Role, Hiding Station & Multi-Game Persistence
  // ---------------------------------------------------------------------------

  Future<void> setGameSize(GameSize size) async {
    final hidingSeconds = size.hidingPeriodMinutes * 60;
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

  Future<void> setRole(PlayerRole role) async {
    await _updateActiveGame(_activeGame.copyWith(role: role));
    notifyListeners();
  }

  Future<void> completeSetup() => setSetupComplete(true);

  Future<void> reopenSetup() => setSetupComplete(false);

  Future<void> setSetupComplete(bool complete) async {
    await _updateActiveGame(_activeGame.copyWith(isSetupComplete: complete));
    _activeTool = MapPlacementTool.none;
    if (complete &&
        _activeGame.lobby.enabled &&
        _activeGame.lobby.isHost &&
        _activeGame.lobby.roomCode.trim().isNotEmpty) {
      unawaited(publishGameSetupToLobby());
    }
    notifyListeners();
  }

  Future<void> setHidingStation(GeoPoint? station) async {
    await _updateActiveGame(
      station == null
          ? _activeGame.copyWith(clearHidingStation: true)
          : _activeGame.copyWith(hidingStation: station),
    );
    notifyListeners();
  }

  Future<void> createGame({
    required String name,
    required GameSize size,
  }) async {
    final created = JetLagGame.createDefault(
      id: _uuid.v4(),
      name: name.trim().isEmpty ? 'Hide & Seek (${size.label})' : name.trim(),
      size: size,
    );
    _games = [created, ..._games];
    _activeGame = created;
    clearQuestionDrafts();
    _recomputeRegion();
    _syncTicker();
    _syncLobbyTicker();
    await _persist();
    notifyListeners();
  }

  Future<void> switchGame(String gameId) async {
    final found = _games.where((g) => g.id == gameId).firstOrNull;
    if (found == null) return;
    _activeGame = found;
    clearQuestionDrafts();
    _recomputeRegion();
    _syncTicker();
    _syncLobbyTicker();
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
  }) {
    return _transferService.encodeGame(
      game ?? _activeGame,
      settingsAndStationsOnly: settingsAndStationsOnly,
    );
  }

  Future<GameExportResult> exportGameToFile({
    JetLagGame? game,
    bool settingsAndStationsOnly = false,
    String? customDirectoryOrPath,
  }) {
    return _transferService.exportGameToFile(
      game ?? _activeGame,
      settingsAndStationsOnly: settingsAndStationsOnly,
      customDirectoryOrPath: customDirectoryOrPath,
    );
  }

  Future<List<ExportedFileInfo>> listExportedGameFiles() =>
      _transferService.listAvailableExportFiles();

  Future<GameImportResult> importGamesFromJson(
    String rawJson, {
    bool openInSetup = false,
  }) async {
    final result = _transferService.decodeGames(
      rawJson,
      idGenerator: _uuid.v4,
    );
    return _commitImportedGames(result, openInSetup: openInSetup);
  }

  Future<GameImportResult> importGamesFromFile(
    String filePath, {
    bool openInSetup = false,
  }) async {
    final result = await _transferService.importGamesFromFile(
      filePath,
      idGenerator: _uuid.v4,
    );
    return _commitImportedGames(result, openInSetup: openInSetup);
  }

  Future<GameImportResult> _commitImportedGames(
    GameImportResult result, {
    required bool openInSetup,
  }) async {
    if (!result.isSuccess) return result;
    final imported = openInSetup
        ? result.games.map((g) => g.copyWith(isSetupComplete: false)).toList()
        : result.games;
    _games = [...imported, ..._games];
    _activeGame = imported.first;
    clearQuestionDrafts();
    _recomputeRegion();
    _syncTicker();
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

  /// Marks a curse cleared so it disappears from active curses and notifies Hiders if Seekers cleared it.
  Future<void> clearCurse(String curseId) async {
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
        questions: _activeGame.questions,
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
    final needsTick =
        _activeGame.questionTimer.isRunning || hasPendingQuestionAnswer;
    if (needsTick && _ticker == null) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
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

  void _syncLobbyTicker() {
    final l = _activeGame.lobby;
    final needsLobbyPoll =
        l.enabled && l.liveSyncEnabled && l.roomCode.trim().isNotEmpty;
    if (needsLobbyPoll && _lobbyTimer == null) {
      _lobbyTimer = Timer.periodic(const Duration(seconds: 20), (_) {
        final backedOff = _lobbyBackoffUntil != null &&
            DateTime.now().isBefore(_lobbyBackoffUntil!);
        if (!_isSyncingLobby && !backedOff) {
          unawaited(syncLobbyNow());
        }
      });
    } else if (!needsLobbyPoll) {
      _lobbyTimer?.cancel();
      _lobbyTimer = null;
    }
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
    await _storage.saveAll(_games, _activeGame.id);
  }
}
