import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../geometry/map_geometry_engine.dart';
import '../models/cached_region_models.dart';
import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../models/lobby_invite.dart';
import '../models/lobby_models.dart';
import '../models/location_info_models.dart';
import '../models/map_layer_models.dart';
import '../models/question_models.dart';
import '../models/station_models.dart';
import '../services/api_cache.dart';
import '../services/app_tile_provider.dart';
import '../services/background_lobby_service.dart';
import '../services/elevation_service.dart';
import '../services/firebase_security_service.dart';
import '../services/game_storage_service.dart';
import '../services/game_transfer_service.dart';
import '../services/landmark_search_service.dart';
import '../services/lobby_sync_service.dart';
import '../services/local_notification_service.dart';
import '../services/location_service.dart';
import '../services/region_search_service.dart';
import '../services/train_station_service.dart';


part 'game_controller_gps.dart';
part 'game_controller_regions.dart';
part 'game_controller_cache.dart';
part 'game_controller_questions.dart';
part 'game_controller_lobby.dart';
part 'game_controller_auto_answer.dart';
part 'game_controller_session.dart';
part 'game_controller_cards.dart';
const _uuid = Uuid();
final RegExp _legacyGameNamePattern =
    RegExp(r'^(Game \d+) \((Small|Medium|Large|Custom)\)$');

enum MapPlacementTool {
  none,
  drawGameArea,
  radarCenter,
  radarEdge,
  thermometerStart,
  thermometerEnd,
  measuringSeeker,
  measuringLandmark,
  hidingStation,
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
  city,
  landmarks,
}

/// Summary returned by [GameController.loadSelectedRegionData].
class RegionDataLoadResult {
  const RegionDataLoadResult({
    this.stationsFetched,
    this.subwayLightRailFetched,
    this.railTracksFetched,
    this.districtsFetched,
    this.landmarkResults = const {},
    this.errors = const [],
  });

  final int? stationsFetched;
  final int? subwayLightRailFetched;
  final int? railTracksFetched;
  final int? districtsFetched;
  final Map<MeasuringCategory, LandmarkFetchResult> landmarkResults;
  final List<String> errors;

  int get totalLandmarksLoaded =>
      landmarkResults.values.fold(0, (s, r) => s + r.landmarks.length);
}

/// Central reactive state controller for the Jet Lag Hide & Seek app.
typedef RandomizedQuestionAlert = ({
  TrackedQuestion? original,
  TrackedQuestion replacement,
});

typedef EndgameAlert = ({
  String eventId,
  bool isStarted,
  String stationName,
});

abstract class _GameControllerBase extends ChangeNotifier {
  _GameControllerBase({
    GameStorageService? storage,
    LocationService? locationService,
    TrainStationService? stationService,
    RegionSearchService? regionSearchService,
    GameTransferService? transferService,
    LandmarkSearchService? landmarkService,
    ElevationService? elevationService,
    FirebaseSecurityService? firebaseSecurityService,
    LobbySyncService? lobbySyncService,
    LocalNotificationService? notificationService,
    ApiCache? apiCache,
    this.isHeadlessBackground = false,
  })  : _storage = storage ?? GameStorageService(),
        _locationService = locationService ?? LocationService(),
        _stationService = stationService ?? TrainStationService(),
        _regionSearchService = regionSearchService ?? RegionSearchService(),
        _transferService = transferService ?? GameTransferService(),
        _landmarkService = landmarkService ?? LandmarkSearchService(),
        _elevationService = elevationService ?? ElevationService(),
        _firebaseSecurityService =
            firebaseSecurityService ?? FirebaseSecurityService(),
        _notificationService =
            notificationService ?? LocalNotificationService(),
        _apiCache = apiCache ?? ApiCache.shared {
    _lobbySyncService = lobbySyncService ??
        LobbySyncService(firebaseSecurityService: _firebaseSecurityService);
  }

  final GameStorageService _storage;
  final LocationService _locationService;
  final TrainStationService _stationService;
  final RegionSearchService _regionSearchService;
  final GameTransferService _transferService;
  final LandmarkSearchService _landmarkService;
  final ElevationService _elevationService;
  final FirebaseSecurityService _firebaseSecurityService;
  late final LobbySyncService _lobbySyncService;
  final LocalNotificationService _notificationService;
  final ApiCache _apiCache;
  final bool isHeadlessBackground;

  List<JetLagGame> _games = [];
  List<CachedRegionData> _cachedRegions = [];
  late JetLagGame _activeGame;
  String? _stashedRunningGameId;
  String? _draftHostGameId;
  String? _draftJoinGameId;
  RegionAnalysis _analysis = const RegionAnalysis.empty();
  bool _analysisDirty = false;

  bool _isInitialized = false;
  bool _isDisposed = false;
  bool _isLocating = false;
  GeoPoint? _currentLocation;
  DateTime? _lastLocationFetchedAt;
  String? _locationError;
  bool _useMockGps = false;
  MapTerrainLayer _terrainLayer = MapTerrainLayer.standard;
  GpsTrackingMode _gpsTrackingMode = GpsTrackingMode.off;
  bool _isAppInBackground = false;
  GeoPoint _mockGpsLocation = GeoMath.defaultCenter;
  StreamSubscription<GeoPoint>? _locationStreamSub;
  Timer? _locationStreamRetryTimer;
  bool _isStartingLocationStream = false;
  int _locationStreamGeneration = 0;
  DateTime? _lastGpsPersistAt;
  bool _hasUnpersistedGpsUpdate = false;
  bool _fgsLocationPermSynced = false;

  // Train station & rail track fetching state
  bool _isFetchingStations = false;
  String? _stationFetchError;
  bool _includeSubwayAndLightRail = false;
  bool _isFetchingRailTracks = false;
  String? _railTrackFetchError;

  // City / region search state
  static const List<String> defaultRecentCities = [
    'Essen',
    'Zürich',
    'Bern',
    'Basel',
    'Geneva',
    'Winterthur',
    'Berlin',
  ];
  bool _isSearchingRegions = false;
  bool _isFetchingDistricts = false;
  String? _regionSearchError;
  List<RegionPlace> _regionSearchResults = const [];
  List<String> _recentRegionSearches = List<String>.from(defaultRecentCities);

  // Measuring landmark fetching state
  bool _isFetchingLandmarks = false;
  String? _landmarkFetchStatus;

  // Unified region API loading state (stations + districts + landmarks/water/elevation)
  bool _isLoadingRegionData = false;
  String? _regionDataCurrentAspect;
  String? _regionDataLoadStatus;
  List<String> _regionDataLoadErrors = const [];
  bool _stationsNeedsReload = false;
  final Set<String> _loadedEmptyRegionAspects = <String>{};

  // Lobby sync state
  final String _lobbyClientId = _uuid.v4();
  int _lobbySessionEpoch = 0;
  String _defaultRelayBaseUrl = GameLobbyState.defaultRelayBaseUrl;
  String _defaultPlayerName = '';
  bool _draftRelayExplicitlySet = false;
  bool _isSyncingLobby = false;
  bool _isSyncingActiveLobbies = false;
  Future<int>? _inFlightActiveLobbiesSync;
  int _manualLobbySyncDepth = 0;
  StreamSubscription<FirebaseRoomStreamEvent>? _firebaseStreamSub;
  String? _firebaseStreamKey;
  bool _isFirebaseLiveStreamConnected = false;
  bool _applyingStreamSnapshot = false;
  LobbyPollResult? _queuedStreamSnapshot;
  DateTime? _lastFirebaseFallbackPollAt;
  Timer? _firebaseDebounceTimer;
  Timer? _firebaseReconnectTimer;
  int _firebaseReconnectAttempt = 0;
  String? _lobbySyncError;
  DateTime? _lastLobbySyncAt;
  DateTime? _lobbyBackoffUntil;
  int _consecutiveLobby429s = 0;
  int? _lastPollUnixSeconds;
  final Map<String, ({GeoPoint point, DateTime at})> _lastPublishedByRoomKey =
      <String, ({GeoPoint point, DateTime at})>{};
  final Set<String> _inFlightGpsPublishKeys = <String>{};
  int _lastSyncedQuestionsUpdatedAtMs = 0;
  final Set<String> _appliedQuestionsBatchIds = <String>{};
  bool _hasPendingQuestionsPublish = false;
  bool _isPublishingQuestions = false;
  bool _questionsPublishResyncNeeded = false;
  Timer? _questionsRetryTimer;
  int _localQuestionsMutationEpoch = 0;
  int _pollStartedQuestionsEpoch = 0;
  bool _awaitingInitialLobbyQuestionPull = false;
  int _lastSyncedCardsUpdatedAtMs = 0;
  final Set<String> _appliedCardsBatchIds = <String>{};
  bool _hasPendingCardsPublish = false;
  bool _isPublishingCards = false;
  bool _cardsPublishResyncNeeded = false;
  Timer? _cardsRetryTimer;
  bool _firebaseResyncPending = false;
  int _lastAppliedControlTs = 0;
  final Set<String> _appliedControlEventIds = <String>{};
  final Map<String, int> _leftPlayersAtMs = <String, int>{};
  final Map<String, int> _lastLeftAtMsByRoom = <String, int>{};
  LobbyControlEvent? _pendingControlEvent;
  bool _hasPendingSetupPublish = false;
  bool _hasPendingPresencePublish = false;
  String? _lastPublishedPresenceSignature;
  Timer? _firebaseDeleteTimer;
  ({String roomCode, String relayBaseUrl})? _pendingFirebaseRoomDelete;
  String? _lastForegroundSyncSignature;

  // Interactive map placement / draft state
  MapPlacementTool _activeTool = MapPlacementTool.none;
  List<GeoPoint> _draftAreaPoints = [];
  GeoPoint? _draftRadarCenter;
  GeoPoint? _draftRadarEdge;
  GeoPoint? _draftThermoStart;
  GeoPoint? _draftThermoEnd;
  bool _draftThermoStartLockedByGps = false;
  double? _draftThermoTargetMeters;
  GeoPoint? _draftMeasuringSeeker;
  final List<GeoPoint> _draftMeasuringLandmarks = [];
  final List<String> _draftMeasuringLandmarkNames = [];
  double? _draftRadarRadiusMeters;
  bool _draftRadarIsCustom = false;
  MeasuringCategory? _previewLandmarkCategory;
  Set<MeasuringCategory>? _visibleLandmarkIconCategories;
  QuestionMapPreviewType? _activeQuestionPreview;
  QuestionMapPreviewType? _pendingSeekerReturnSheet;
  MatchingPreviewMode? _draftMatchingMode;
  MeasuringCategory? _draftMatchingLandmarkCategory;
  DistrictBoundary? _draftPreviewDistrict;
  DistrictBoundary? _draftPreviewCity;
  TentacleCategory? _draftPreviewTentacleCategory;
  final Map<QuestionType, String> _draftQuestionNotes =
      <QuestionType, String>{};
  bool _debugRevealHiderToSeeker = false;
  bool _showLandmarkPreviewsOnMap = false;
  bool _showQuestionIcons = true;
  bool _showQuestionLines = true;
  bool _showGpsTrail = false;
  bool _debugDisableQuestionWait = false;
  bool _isRevealingPendingQuestions = false;
  bool _isFinishingHidingTimer = false;
  bool _isExpiringTimedCurses = false;
  final Set<String> _hiderPreviewPendingQuestionIds = <String>{};
  final List<HiderCard> _pendingClearedCurseAlerts = <HiderCard>[];
  final List<HiderCard> _pendingExpiredCurseAlerts = <HiderCard>[];
  final Set<String> _acknowledgedClearedCurseIds = <String>{};
  final List<HiderCard> _pendingSeekerCurseAlerts = <HiderCard>[];
  final Set<String> _notifiedSeekerCurseIds = <String>{};
  final List<TrackedQuestion> _pendingSeekerAnswerAlerts = <TrackedQuestion>[];
  final List<TrackedQuestion> _pendingHiderAnswerAlerts = <TrackedQuestion>[];
  final List<TrackedQuestion> _pendingSeekerVetoAlerts = <TrackedQuestion>[];
  final List<RandomizedQuestionAlert> _pendingSeekerRandomizedAlerts =
      <RandomizedQuestionAlert>[];
  final List<EndgameAlert> _pendingEndgameAlerts = <EndgameAlert>[];
  final Set<String> _notifiedEndgameEventIds = <String>{};
  bool _showEndgameAreaMarking = true;
  final Set<String> _notifiedHiderQuestionIds = <String>{};
  final Set<String> _notifiedSeekerPendingQuestionIds = <String>{};
  final Set<String> _notifiedHeldGpsQuestionIds = <String>{};
  final Set<String> _notifiedSeekerAnswerIds = <String>{};
  final Set<String> _notifiedHiderAnswerIds = <String>{};
  final Set<String> _notifiedSeekerVetoIds = <String>{};
  final Set<String> _notifiedSeekerRandomizedIds = <String>{};
  final Set<String> _waitAcknowledgedQuestionIds = <String>{};
  final Set<String> _seenQuestionPopupIds = <String>{};
  final Set<String> _dismissedVetoPopupIds = <String>{};
  final Map<String, int> _activePendingNotificationIds = <String, int>{};
  final Map<String, String> _armedPushActionByQuestion = <String, String>{};

  Timer? _ticker;
  Timer? _lobbyTimer;
  int _mapOverlayRevision = 0;
  Set<String>? _cachedValidStationIds;
  Set<String>? _cachedActiveStationIds;
  RegionAnalysis? _cachedValidStationAnalysis;
  List<TrainStation>? _cachedValidStationList;
  double? _cachedValidStationRadiusMeters;
  GeoPoint? _cachedValidStationEndgame;
  final ValueNotifier<AppThemeMode> _themeModeNotifier =
      ValueNotifier<AppThemeMode>(AppThemeMode.jetLag);
  final ValueNotifier<int> _clockTickNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> _gpsPinRevisionNotifier = ValueNotifier<int>(0);

  bool get isInitialized => _isInitialized;
  int get mapOverlayRevision => _mapOverlayRevision;
  int get gpsPinRevision => _gpsPinRevisionNotifier.value;
  ValueListenable<int> get gpsPinListenable => _gpsPinRevisionNotifier;
  ValueListenable<int> get clockTickListenable => _clockTickNotifier;
  AppThemeMode get themeMode => _themeModeNotifier.value;
  ValueListenable<AppThemeMode> get themeModeListenable => _themeModeNotifier;

  GpsTrackingMode get gpsTrackingMode => _gpsTrackingMode;

  bool get backgroundGpsEnabled =>
      _gpsTrackingMode == GpsTrackingMode.background;

  bool get gpsSharingEnabled =>
      !_useMockGps && _gpsTrackingMode != GpsTrackingMode.off;

  Future<void> setThemeMode(AppThemeMode mode) async {
    if (_themeModeNotifier.value == mode) return;
    _themeModeNotifier.value = mode;
    await _storage.saveThemeMode(mode);
    notifyListeners();
  }

  @override
  void notifyListeners() {
    _mapOverlayRevision++;
    super.notifyListeners();
  }

  void _notifyWithoutOverlayInvalidation() {
    super.notifyListeners();
  }

  bool get _hasGpsDependentMapOverlays =>
      _activeQuestionPreview != null ||
      _activeTool != MapPlacementTool.none ||
      _draftRadarCenter != null ||
      _draftRadarRadiusMeters != null ||
      _draftThermoStart != null ||
      _draftThermoEnd != null ||
      _draftMeasuringSeeker != null ||
      _draftPreviewCity != null ||
      _draftPreviewDistrict != null ||
      _draftPreviewTentacleCategory != null ||
      _showLandmarkPreviewsOnMap ||
      (_activeGame.role == PlayerRole.hider &&
          _hiderPreviewPendingQuestionIds.isNotEmpty) ||
      (_showQuestionIcons &&
          _activeGame.questions.any(
            (q) =>
                q.isActive &&
                q.isAnswerRevealed &&
                (q is MeasuringQuestion ||
                    (q is MatchingQuestion &&
                        !q.isAdministrativeBoundaryMatch)),
          ));

  /// Notifies listeners of a GPS-only position update.
  ///
  /// Always increments [gpsPinListenable] so decoupled GPS map markers update
  /// immediately, while avoiding a full [_mapOverlayRevision] invalidation
  /// whenever no active preview/tool/landmark overlay depends on live GPS.
  void _notifyGpsPinChanged() {
    _gpsPinRevisionNotifier.value++;
    if (_hasGpsDependentMapOverlays) {
      notifyListeners();
    } else {
      _notifyWithoutOverlayInvalidation();
    }
  }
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
  RegionAnalysis get analysis {
    if (_analysisDirty) {
      _recomputeRegionNow();
    }
    return _analysis;
  }

  bool get isLocating => _isLocating;
  bool get isBackgroundTrackingActive => _locationStreamSub != null;
  GeoPoint? get currentLocation =>
      _useMockGps ? _mockGpsLocation : _currentLocation;
  DateTime? get lastLocationFetchedAt =>
      _useMockGps ? null : _lastLocationFetchedAt;
  String? get locationError => _locationError;
  bool get useMockGps => _useMockGps;
  GeoPoint get mockGpsLocation => _mockGpsLocation;

  MapPlacementTool get activeTool => _activeTool;
  List<GeoPoint> get draftAreaPoints => List.unmodifiable(_draftAreaPoints);
  GeoPoint? get draftRadarCenter => _draftRadarCenter;
  GeoPoint? get draftRadarEdge => _draftRadarEdge;
  double? get draftRadarRadiusMeters => _draftRadarRadiusMeters;
  bool get draftRadarIsCustom => _draftRadarIsCustom;
  GeoPoint? get draftThermoStart => _draftThermoStart;
  GeoPoint? get draftThermoEnd => _draftThermoEnd;
  bool get isDraftThermoStartLocked => _draftThermoStartLockedByGps;
  double? get draftThermoTargetMeters => _draftThermoTargetMeters;
  GeoPoint? get draftMeasuringSeeker => _draftMeasuringSeeker;
  List<GeoPoint> get draftMeasuringLandmarks =>
      List.unmodifiable(_draftMeasuringLandmarks);
  List<String> get draftMeasuringLandmarkNames =>
      List.unmodifiable(_draftMeasuringLandmarkNames);
  MeasuringCategory? get previewLandmarkCategory => _previewLandmarkCategory;
  QuestionMapPreviewType? get activeQuestionPreview => _activeQuestionPreview;
  QuestionMapPreviewType? get pendingSeekerReturnSheet =>
      _pendingSeekerReturnSheet;
  MatchingPreviewMode? get draftMatchingMode => _draftMatchingMode;
  MeasuringCategory? get draftMatchingLandmarkCategory =>
      _draftMatchingLandmarkCategory;
  DistrictBoundary? get draftPreviewDistrict => _draftPreviewDistrict;
  DistrictBoundary? get draftPreviewCity => _draftPreviewCity;
  TentacleCategory? get draftPreviewTentacleCategory =>
      _draftPreviewTentacleCategory;
  String draftQuestionNotes(QuestionType type) =>
      _draftQuestionNotes[type] ?? '';
  void setDraftQuestionNotes(QuestionType type, String notes) {
    if (notes.isEmpty) {
      _draftQuestionNotes.remove(type);
    } else {
      _draftQuestionNotes[type] = notes;
    }
  }
  bool get debugRevealHiderToSeeker => _debugRevealHiderToSeeker;
  bool get showLandmarkPreviewsOnMap => _showLandmarkPreviewsOnMap;
  bool get showQuestionIcons => _showQuestionIcons;
  bool get showQuestionLines => _showQuestionLines;
  bool get showGpsTrail => _showGpsTrail;
  List<GeoPoint> get gpsTrail => _activeGame.gpsTrail;
  bool get debugDisableQuestionWait => _debugDisableQuestionWait;
  bool get debugSkipAllTimers => _debugDisableQuestionWait;
  LocalNotificationService get notificationService => _notificationService;
  bool get isDebugModeEnabled => _activeGame.lobby.debugModeEnabled;
  bool get canUndoQuestion =>
      _activeGame.undoQuestionHistory.isNotEmpty ||
      _activeGame.questions.isNotEmpty;
  bool get canRedoQuestion => _activeGame.redoQuestionHistory.isNotEmpty;
  bool get canUndoCurse =>
      _activeGame.undoCardHistory.isNotEmpty ||
      _activeGame.cards.any((c) => c.type == DeckCardType.curse);
  bool get canRedoCurse => _activeGame.redoCardHistory.isNotEmpty;
  int get activeTimedCurseCount =>
      _activeGame.activeCurses.where((c) => c.hasTimer).length;
  List<HiderCard> get pendingClearedCurseAlerts =>
      List.unmodifiable(_pendingClearedCurseAlerts);
  List<HiderCard> get pendingExpiredCurseAlerts =>
      List.unmodifiable(_pendingExpiredCurseAlerts);
  List<HiderCard> get pendingSeekerCurseAlerts =>
      List.unmodifiable(_pendingSeekerCurseAlerts);
  List<TrackedQuestion> get pendingSeekerAnswerAlerts =>
      List.unmodifiable(_pendingSeekerAnswerAlerts);
  List<TrackedQuestion> get pendingHiderAnswerAlerts =>
      List.unmodifiable(_pendingHiderAnswerAlerts);
  List<TrackedQuestion> get pendingSeekerVetoAlerts =>
      List.unmodifiable(_pendingSeekerVetoAlerts);
  List<RandomizedQuestionAlert> get pendingSeekerRandomizedAlerts =>
      List.unmodifiable(_pendingSeekerRandomizedAlerts);
  List<EndgameAlert> get pendingEndgameAlerts =>
      List.unmodifiable(_pendingEndgameAlerts);
  bool get isInEndgame => _activeGame.endgameStation != null;
  bool get showEndgameAreaMarking => _showEndgameAreaMarking;
  GeoPoint? get effectiveEndgameStationForMap =>
      _showEndgameAreaMarking ? _activeGame.endgameStation : null;
  String get endgameStationDisplayName =>
      _stationNameForEndgame(_activeGame.endgameStation);
  int get vetoTokens => _activeGame.vetoTokens;
  int get randomizeTokens => _activeGame.randomizeTokens;

  Future<void> adjustVetoTokens(int delta) async {
    if (_activeGame.role != PlayerRole.hider) return;
    final next = (_activeGame.vetoTokens + delta).clamp(0, 99);
    if (next == _activeGame.vetoTokens) return;
    await _updateActiveGame(_activeGame.copyWith(vetoTokens: next));
    notifyListeners();
  }

  Future<void> adjustRandomizeTokens(int delta) async {
    if (_activeGame.role != PlayerRole.hider) return;
    final next = (_activeGame.randomizeTokens + delta).clamp(0, 99);
    if (next == _activeGame.randomizeTokens) return;
    await _updateActiveGame(_activeGame.copyWith(randomizeTokens: next));
    notifyListeners();
  }

  void setOnNotificationResponse(
    void Function(String? payload, String? actionId)? handler,
  ) {
    _notificationService.setOnNotificationResponse(handler);
  }

  bool isQuestionWaitAcknowledged(String questionId) =>
      _waitAcknowledgedQuestionIds.contains(questionId);

  bool isPendingQuestionPopupSeen(String questionId) =>
      _waitAcknowledgedQuestionIds.contains(questionId) ||
      _seenQuestionPopupIds.contains('pending:$questionId');

  void markPendingQuestionPopupSeen(String questionId) {
    if (_seenQuestionPopupIds.add('pending:$questionId')) {
      _persistSeenQuestionPopupIds();
    }
  }

  bool isVetoPopupDismissed(String questionId) =>
      _dismissedVetoPopupIds.contains(questionId);

  /// Handles interactive notification actions ("Send Answer", "Wait",
  /// two-tap "Veto", two-tap "Randomize", and "OK" on Seeker veto alert).
  Future<bool> handleNotificationAction({
    required String? payload,
    required String? actionId,
  }) async {
    if (payload == null) return false;
    if (payload.startsWith('vetoed:') &&
        actionId == LocalNotificationService.dismissVetoActionId) {
      final qId = payload.substring('vetoed:'.length);
      _dismissedVetoPopupIds.add(qId);
      dismissSeekerVetoAlert(qId);
      await _notificationService.cancel(
        GameController.answeredQuestionNotificationId(qId),
      );
      notifyListeners();
      return true;
    }
    if (payload.startsWith('cleared:') &&
        actionId == LocalNotificationService.dismissVetoActionId) {
      final curseId = payload.substring('cleared:'.length);
      dismissClearedCurseAlert(curseId);
      await _notificationService.cancel(
        GameController.curseReceivedNotificationId('cleared:$curseId'),
      );
      return true;
    }
    if (payload.startsWith('endgame:') &&
        actionId == LocalNotificationService.dismissVetoActionId) {
      final parsed = GameController.parseEndgameNotificationPayload(payload);
      if (parsed != null) {
        dismissEndgameAlert(parsed.eventId);
        await _notificationService.cancel(
          GameController.endgameNotificationId(parsed.eventId),
        );
        return true;
      }
    }
    if (!payload.startsWith('pending:')) {
      return false;
    }
    final qId = payload.substring('pending:'.length);
    if (actionId == LocalNotificationService.answerQuestionActionId) {
      _armedPushActionByQuestion.remove(qId);
      return answerQuestionEarly(qId);
    }
    if (actionId == LocalNotificationService.cannotSendPhotoActionId) {
      _armedPushActionByQuestion.remove(qId);
      return answerQuestionEarly(qId, cannotSendPhoto: true);
    }
    if (actionId == LocalNotificationService.vetoQuestionActionId) {
      final q = _activeGame.questions.where((e) => e.id == qId).firstOrNull;
      if (q == null || !q.canBeVetoedOrRandomized || vetoTokens <= 0) {
        return false;
      }
      _armedPushActionByQuestion[qId] = 'veto';
      await _showPendingQuestionNotification(
        q,
        isHider: true,
        onlyAlertOnce: true,
      );
      notifyListeners();
      return true;
    }
    if (actionId == LocalNotificationService.confirmVetoQuestionActionId) {
      _armedPushActionByQuestion.remove(qId);
      return vetoQuestion(qId);
    }
    if (actionId == LocalNotificationService.randomizeQuestionActionId) {
      final q = _activeGame.questions.where((e) => e.id == qId).firstOrNull;
      if (q == null ||
          !q.canBeVetoedOrRandomized ||
          randomizeTokens <= 0 ||
          !canRandomizeQuestion(q)) {
        return false;
      }
      _armedPushActionByQuestion[qId] = 'randomize';
      await _showPendingQuestionNotification(
        q,
        isHider: true,
        onlyAlertOnce: true,
      );
      notifyListeners();
      return true;
    }
    if (actionId == LocalNotificationService.confirmRandomizeQuestionActionId) {
      _armedPushActionByQuestion.remove(qId);
      final replacement = await randomizeQuestion(qId);
      return replacement != null;
    }
    if (actionId == LocalNotificationService.cancelPowerupActionId) {
      _armedPushActionByQuestion.remove(qId);
      final q = _activeGame.questions.where((e) => e.id == qId).firstOrNull;
      if (q != null && q.isWaitingForAnswer) {
        await _showPendingQuestionNotification(
          q,
          isHider: true,
          onlyAlertOnce: true,
        );
      }
      notifyListeners();
      return true;
    }
    if (actionId == LocalNotificationService.waitQuestionActionId) {
      _armedPushActionByQuestion.remove(qId);
      _waitAcknowledgedQuestionIds.add(qId);
      markPendingQuestionPopupSeen(qId);
      notifyListeners();
      return true;
    }
    return false;
  }

  void dismissSeekerAnswerAlert(String questionId) {
    _pendingSeekerAnswerAlerts.removeWhere((q) => q.id == questionId);
    _notifiedSeekerAnswerIds.add(questionId);
    if (_seenQuestionPopupIds.add('answered_seeker:$questionId')) {
      _persistSeenQuestionPopupIds();
    }
  }

  void dismissHiderAnswerAlert(String questionId) {
    _pendingHiderAnswerAlerts.removeWhere((q) => q.id == questionId);
    _notifiedHiderAnswerIds.add(questionId);
    if (_seenQuestionPopupIds.add('answered_hider:$questionId')) {
      _persistSeenQuestionPopupIds();
    }
  }

  void dismissSeekerVetoAlert(String questionId) {
    _pendingSeekerVetoAlerts.removeWhere((q) => q.id == questionId);
  }

  void dismissSeekerRandomizedAlert(String replacementId) {
    _pendingSeekerRandomizedAlerts
        .removeWhere((a) => a.replacement.id == replacementId);
  }

  void dismissEndgameAlert(String eventId) {
    final added = _notifiedEndgameEventIds.add(eventId);
    _pendingEndgameAlerts.removeWhere((a) => a.eventId == eventId);
    if (added) {
      _persistSeenEndgameEventIds();
    }
  }

  /// Locally toggles whether the active Endgame hiding-zone clipping is applied
  /// on the map, letting players inspect the remaining pre-endgame area without
  /// exiting Endgame.
  void toggleEndgameAreaMarking([bool? value]) {
    if (_activeGame.endgameStation == null) return;
    final next = value ?? !_showEndgameAreaMarking;
    if (next == _showEndgameAreaMarking) return;
    _showEndgameAreaMarking = next;
    _recomputeRegion();
    _mapOverlayRevision++;
    notifyListeners();
  }

  String _stationNameForEndgame(
    GeoPoint? location, {
    String? fallbackName,
  }) {
    if (location != null) {
      for (final station in _activeGame.activeStations) {
        if (GeoMath.haversineMeters(station.location, location) < 1.0) {
          final trimmed = station.name.trim();
          if (trimmed.isNotEmpty) return trimmed;
        }
      }
    }
    final fallback = fallbackName?.trim() ?? '';
    if (fallback.isNotEmpty) return fallback;
    return 'Selected Station';
  }

  bool _emitEndgameAlert({
    required String eventId,
    required bool isStarted,
    required String stationName,
  }) {
    if (!_notifiedEndgameEventIds.add(eventId)) return false;
    _persistSeenEndgameEventIds();
    final cleanName =
        stationName.trim().isEmpty ? 'Selected Station' : stationName.trim();
    if (!_pendingEndgameAlerts.any((a) => a.eventId == eventId)) {
      _pendingEndgameAlerts.add((
        eventId: eventId,
        isStarted: isStarted,
        stationName: cleanName,
      ));
    }
    unawaited(
      _notificationService.showPush(
        id: GameController.endgameNotificationId(eventId),
        title: isStarted ? 'Endgame Started' : 'Endgame Ended',
        body: isStarted
            ? 'Endgame was started at: $cleanName'
            : 'Endgame was aborted at: $cleanName',
        ongoing: false,
        autoCancel: true,
        includeDismissAction: true,
        payload: GameController.buildEndgameNotificationPayload(
          eventId: eventId,
          isStarted: isStarted,
          stationName: cleanName,
        ),
      ),
    );
    return true;
  }

  void dismissClearedCurseAlert(String curseId);
  void dismissExpiredCurseAlert(String curseId);
  Future<int> expireTimedCursesNow({DateTime? now, bool forceAllTimed = false});
  Future<int> skipAllCurseTimers();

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

  bool get isHidingPeriod => _activeGame.phase == GamePhase.hiding;

  bool get isSelectingHidingZone =>
      _activeGame.phase == GamePhase.selectingZone;

  /// Whether any active curse currently blocks the Seeker from sending questions.
  bool get hasActiveQuestionBlockingCurse =>
      _activeGame.hasQuestionBlockingCurse;

  bool get isCursedQuestionBlocked =>
      _activeGame.role == PlayerRole.seeker &&
      _activeGame.phase == GamePhase.playing &&
      _activeGame.hasQuestionBlockingCurse;

  bool get isQuestionSendingLocked =>
      isQuestionWaitActive ||
      isCursedQuestionBlocked ||
      isHidingPeriod ||
      isSelectingHidingZone;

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
          _draftMatchingMode == MatchingPreviewMode.city ||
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
    final cachedCats = cachedLandmarkIconCategories;
    if (cachedCats.isNotEmpty) {
      final selectedCats = _visibleLandmarkIconCategories == null
          ? cachedCats
          : [
              for (final cat in cachedCats)
                if (_visibleLandmarkIconCategories!.contains(cat)) cat,
            ];
      return [
        for (final cat in selectedCats)
          for (final lm in _activeGame.landmarksForCategory(cat))
            (location: lm.location, name: lm.name, category: cat),
      ];
    }
    return allCandidateLandmarksForMap;
  }

  /// Resolves a human-readable name for [location] from cached landmarks of
  /// [category] or loaded stations, falling back to [fallback] or category label.
  String resolveLandmarkName(
    MeasuringCategory category,
    GeoPoint location, {
    String fallback = '',
  }) {
    final lat = location.latitude;
    final lng = location.longitude;
    for (final pin in _activeGame.landmarksForCategory(category)) {
      if ((pin.location.latitude - lat).abs() < 0.0001 &&
          (pin.location.longitude - lng).abs() < 0.0002 &&
          GeoMath.haversineMeters(pin.location, location) < 1.0) {
        return pin.name;
      }
    }
    if (category == MeasuringCategory.railStation) {
      for (final station in _activeGame.activeStations) {
        if ((station.location.latitude - lat).abs() < 0.0001 &&
            (station.location.longitude - lng).abs() < 0.0002 &&
            GeoMath.haversineMeters(station.location, location) < 1.0) {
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
      if (questions[i].costKey == key && !questions[i].isRandomizedReplaced) {
        count++;
      }
    }
    return count < 1 ? 1 : count;
  }

  /// 1-based repeat cost multiplier for an existing question with [questionId].
  int questionCostMultiplierById(String questionId) {
    final idx = _activeGame.questions.indexWhere((q) => q.id == questionId);
    if (idx < 0) return 1;
    return questionCostMultiplierAt(idx);
  }

  bool get isExpertModeEnabled => _activeGame.expertModeEnabled;

  int effectiveBaseDrawCount(QuestionType type) =>
      _activeGame.effectiveBaseDrawCount(type);

  int effectiveBaseKeepCount(QuestionType type) =>
      _activeGame.effectiveBaseKeepCount(type);

  /// Total cost multiplier for the existing question at [index], stacking
  /// repeat asks (`2x`, `3x`, ...) with Expert Mode's 2x negative-answer
  /// penalty on Radar / Thermometer / Matching once the answer is revealed.
  int effectiveQuestionCostMultiplierAt(int index) {
    final questions = _activeGame.questions;
    if (index < 0 || index >= questions.length) return 1;
    final repeat = questionCostMultiplierAt(index);
    final q = questions[index];
    if (_activeGame.expertModeEnabled &&
        q.isAnswerRevealed &&
        q.isExpertNegativeAnswer) {
      return repeat * 2;
    }
    return repeat;
  }

  /// Total cost multiplier (including Expert Mode negative-answer 2x penalty)
  /// for an existing question with [questionId].
  int effectiveQuestionCostMultiplierById(String questionId) {
    final idx = _activeGame.questions.indexWhere((q) => q.id == questionId);
    if (idx < 0) return 1;
    return effectiveQuestionCostMultiplierAt(idx);
  }

  /// 1-based repeat cost multiplier if a new question with [costKey] is asked now.
  int nextQuestionCostMultiplier(String costKey) {
    final existingCount = _activeGame.questions
        .where((q) => q.costKey == costKey && !q.isRandomizedReplaced)
        .length;
    return existingCount + 1;
  }

  String formatQuestionCost(QuestionType type, int multiplier) {
    final m = multiplier < 1 ? 1 : multiplier;
    final rule = _activeGame.effectiveCardDrawRule(type, multiplier: m);
    return m > 1 ? '$rule (${m}x)' : rule;
  }

  /// Cumulative Hider card-draw economy earned from all non-replaced questions
  /// asked in the current round (accounting for repeat multipliers and Expert
  /// Mode negative-answer penalties).
  ({int totalDraw, int totalKeep, int billedQuestionCount})
      get roundCardEconomy {
    var totalDraw = 0;
    var totalKeep = 0;
    var count = 0;
    final qs = _activeGame.questions;
    for (var i = 0; i < qs.length; i++) {
      final q = qs[i];
      if (q.isRandomizedReplaced) continue;
      final mult = effectiveQuestionCostMultiplierAt(i);
      totalDraw += effectiveBaseDrawCount(q.type) * mult;
      totalKeep += effectiveBaseKeepCount(q.type) * mult;
      count++;
    }
    return (
      totalDraw: totalDraw,
      totalKeep: totalKeep,
      billedQuestionCount: count,
    );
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
              !q.isAdministrativeBoundaryMatch &&
              !q.isStationNameLength,
        )
        .toList();
    if (askedMeasuring.isEmpty && askedMatching.isEmpty) {
      return const [];
    }

    final askedCategories = {
      ...askedMeasuring.map((q) => q.category),
      ...askedMatching.map((q) => q.category),
    };
    final result =
        <({GeoPoint location, String name, MeasuringCategory category})>[];
    final seen = <(MeasuringCategory, int, int)>{};

    void addCandidate(
      GeoPoint location,
      MeasuringCategory category,
      String Function() nameBuilder,
    ) {
      final key = (
        category,
        (location.latitude * 1e6).round(),
        (location.longitude * 1e6).round(),
      );
      if (seen.add(key)) {
        result.add(
          (location: location, name: nameBuilder(), category: category),
        );
      }
    }

    for (final cat in askedCategories) {
      for (final lm in _activeGame.landmarksForCategory(cat)) {
        addCandidate(lm.location, cat, () => lm.name);
      }
      if (cat == MeasuringCategory.railStation) {
        for (final st in _activeGame.activeStations) {
          addCandidate(st.location, cat, () => st.name);
        }
      }
    }
    for (final q in askedMeasuring) {
      for (final loc in q.landmarks) {
        addCandidate(
          loc,
          q.category,
          () => resolveLandmarkName(
            q.category,
            loc,
            fallback: q.categoryDisplay,
          ),
        );
      }
    }
    for (final q in askedMatching) {
      for (final loc in q.landmarks) {
        addCandidate(
          loc,
          q.category,
          () => resolveLandmarkName(
            q.category,
            loc,
            fallback: q.categoryDisplay,
          ),
        );
      }
    }
    return result;
  }

  bool get isLoadingRegionData =>
      _isLoadingRegionData ||
      _isFetchingStations ||
      _isFetchingRailTracks ||
      _isFetchingDistricts ||
      _isFetchingLandmarks;
  String? get regionDataCurrentAspect => _regionDataCurrentAspect;
  String? get regionDataLoadStatus =>
      _regionDataLoadStatus ??
      (_isFetchingStations
          ? 'Loading Train Stations...'
          : _isFetchingRailTracks
              ? 'Loading Rail Lines...'
              : _isFetchingDistricts
                  ? 'Loading Districts...'
                  : _landmarkFetchStatus);
  List<String> get regionDataLoadErrors =>
      List.unmodifiable(_regionDataLoadErrors);
  List<CachedRegionData> get cachedRegions =>
      List.unmodifiable(_cachedRegions);

  bool get isTrainStationsLoadedForRegion =>
      (_activeGame.apiStations.any((s) => !s.isSubwayOrLightRail) ||
          _loadedEmptyRegionAspects.contains('Train Stations')) &&
      !_stationsNeedsReload;

  bool get isSubwayLightRailLoadedForRegion =>
      _activeGame.apiStations.any((s) => s.isSubwayOrLightRail) ||
      _loadedEmptyRegionAspects.contains('Subway & Light Rail');

  bool get isHeavyRailTracksLoadedForRegion =>
      _activeGame.hasHeavyRailTracks ||
      _loadedEmptyRegionAspects.contains('Rail Lines (Heavy)');

  bool get isLightRailTracksLoadedForRegion =>
      _activeGame.hasLightRailTracks ||
      _loadedEmptyRegionAspects.contains('Rail Lines (Light)');

  bool isRailLinesLoadedForRegion({
    bool includeHeavy = true,
    bool includeLight = false,
  }) {
    final needHeavy = includeHeavy || !includeLight;
    if (needHeavy && !isHeavyRailTracksLoadedForRegion) return false;
    if (includeLight && !isLightRailTracksLoadedForRegion) return false;
    return true;
  }

  int get railStationCount =>
      _activeGame.apiStations.where((s) => !s.isSubwayOrLightRail).length;

  int get subwayLightRailStationCount =>
      _activeGame.apiStations.where((s) => s.isSubwayOrLightRail).length;

  int get railTrackCount => _activeGame.railTracks.length;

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
    return _activeGame.cachedLandmarks.containsKey(category.name) ||
        (category == MeasuringCategory.zoo &&
            _activeGame.cachedLandmarks.containsKey('zooOrThemePark'));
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
          _activeGame.phase == GamePhase.playing ||
          _activeGame.phase == GamePhase.endingRound);
  bool get hasFirstRoundStarted =>
      _activeGame.roundNumber > 1 ||
      _activeGame.roundHistory.isNotEmpty ||
      _activeGame.phase == GamePhase.hiding ||
      _activeGame.phase == GamePhase.selectingZone ||
      _activeGame.phase == GamePhase.playing ||
      _activeGame.phase == GamePhase.endingRound;
  bool get isPlayerNameLocked =>
      _activeGame.lobby.enabled &&
      hasFirstRoundStarted &&
      !_activeGame.lobby.joinedMidRound;
  bool get isRoomCodeLocked =>
      _activeGame.lobby.enabled && hasFirstRoundStarted;
  bool get isRelayUrlLocked =>
      _activeGame.lobby.enabled &&
      (!_activeGame.lobby.isHost || hasFirstRoundStarted);
  bool get canHostStartGame =>
      _activeGame.lobby.isHost &&
      _activeGame.phase == GamePhase.lobby &&
      _activeGame.lobby.hiderPlayers.isNotEmpty;
  bool get isSyncingLobby => _isSyncingLobby;
  bool get isSyncingActiveLobbies => _isSyncingActiveLobbies;
  bool get isManualSyncingLobby => _manualLobbySyncDepth > 0;
  bool get isFirebaseSecurityActive => _firebaseSecurityService.isAuthenticated;
  FirebaseSecurityService get firebaseSecurityService =>
      _firebaseSecurityService;
  String get defaultRelayBaseUrl => _defaultRelayBaseUrl;
  String get defaultPlayerName => _defaultPlayerName;

  static bool _isPlaceholderPlayerName(String name) {
    final clean = name.trim();
    return clean.isEmpty || clean == 'Player' || clean == 'Host';
  }

  String get _initialLobbyPlayerName =>
      _defaultPlayerName.isNotEmpty ? _defaultPlayerName : 'Player';

  String _resolvedDefaultPlayerName(String currentName) {
    if (_defaultPlayerName.isNotEmpty &&
        _isPlaceholderPlayerName(currentName)) {
      return _defaultPlayerName;
    }
    return currentName;
  }
  bool get hasConfiguredRelayUrl =>
      _defaultRelayBaseUrl.trim().isNotEmpty ||
      _activeGame.lobby.relayBaseUrl.trim().isNotEmpty;
  bool get isUsingFirebaseRelay =>
      LobbySyncService.isFirebaseUrl(_activeGame.lobby.relayBaseUrl);
  String? get lobbySyncError => _lobbySyncError;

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

  void setDebugSkipAllTimers(bool skip) => setDebugDisableQuestionWait(skip);

  void setDebugDisableQuestionWait(bool disabled) {
    if (_debugDisableQuestionWait == disabled) return;
    _debugDisableQuestionWait = disabled;
    if (disabled) {
      if (_activeGame.phase == GamePhase.hiding) {
        unawaited(completeHidingTimerNow(broadcastToLobby: true));
      }
      unawaited(revealPendingQuestionAnswersNow());
      if (activeTimedCurseCount > 0) {
        unawaited(skipAllCurseTimers());
      }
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

  void setShowGpsTrail(bool show) {
    if (_showGpsTrail == show) return;
    _showGpsTrail = show;
    _gpsPinRevisionNotifier.value++;
    notifyListeners();
  }

  Future<void> clearGpsTrail() async {
    if (_activeGame.gpsTrail.isEmpty) return;
    await _updateActiveGame(
      _activeGame.copyWith(gpsTrail: const []),
      recompute: false,
    );
    _gpsPinRevisionNotifier.value++;
    notifyListeners();
  }

  void _appendLocalGpsTrailPoint(GeoPoint point) {
    final phase = _activeGame.phase;
    if (phase != GamePhase.hiding &&
        phase != GamePhase.selectingZone &&
        phase != GamePhase.playing) {
      return;
    }
    final existing = _activeGame.gpsTrail;
    if (existing.isNotEmpty) {
      final moved = GeoMath.haversineMeters(existing.last, point);
      if (moved < JetLagGame.minGpsTrailStepMeters) {
        return;
      }
    }
    final nextTrail = existing.length >= JetLagGame.maxGpsTrailPoints
        ? [
            ...existing.sublist(
              existing.length - JetLagGame.maxGpsTrailPoints + 1,
            ),
            point,
          ]
        : [...existing, point];
    final updated = _activeGame.copyWith(gpsTrail: nextTrail);
    _activeGame = updated;
    final idx = _games.indexWhere((g) => g.id == updated.id);
    if (idx >= 0) {
      _games[idx] = updated;
    }
    _hasUnpersistedGpsUpdate = true;
    _gpsPinRevisionNotifier.value++;
  }

  void setPreviewLandmarkCategory(MeasuringCategory? category) {
    if (_previewLandmarkCategory == category) return;
    _previewLandmarkCategory = category;
    notifyListeners();
  }

  /// Cached landmark categories available for the Settings "Landmark Icons"
  /// filter chips.
  List<MeasuringCategory> get cachedLandmarkIconCategories => [
        for (final c in MeasuringCategory.values)
          if (_activeGame.landmarksForCategory(c).isNotEmpty) c,
      ];

  /// Whether all cached landmark categories are currently enabled under
  /// Settings > Landmark Icons.
  bool get isAllLandmarkIconsSelected {
    final cached = cachedLandmarkIconCategories;
    if (cached.isEmpty) return false;
    final selected = _visibleLandmarkIconCategories;
    if (selected == null) return true;
    return cached.every(selected.contains);
  }

  /// Whether [category] is currently visible under Settings > Landmark Icons.
  bool isLandmarkIconCategorySelected(MeasuringCategory category) {
    final selected = _visibleLandmarkIconCategories;
    if (selected == null) return true;
    return selected.contains(category);
  }

  /// Toggles all cached landmark icon categories ON (if any are off) or OFF
  /// (if all are currently selected).
  void toggleAllLandmarkIconCategories() {
    final cached = cachedLandmarkIconCategories;
    if (cached.isEmpty) return;
    _visibleLandmarkIconCategories =
        isAllLandmarkIconsSelected ? <MeasuringCategory>{} : null;
    notifyListeners();
  }

  /// Toggles a single landmark category under Settings > Landmark Icons.
  void toggleLandmarkIconCategory(MeasuringCategory category) {
    final cached = cachedLandmarkIconCategories;
    if (cached.isEmpty) return;
    final next = _visibleLandmarkIconCategories == null
        ? cached.toSet()
        : Set<MeasuringCategory>.from(_visibleLandmarkIconCategories!);
    if (!next.add(category)) {
      next.remove(category);
    }
    _visibleLandmarkIconCategories = cached.every(next.contains) ? null : next;
    notifyListeners();
  }

  bool get isFetchingStations => _isFetchingStations;
  String? get stationFetchError => _stationFetchError;
  bool get includeSubwayAndLightRail => _includeSubwayAndLightRail;
  bool get isFetchingRailTracks => _isFetchingRailTracks;
  String? get railTrackFetchError => _railTrackFetchError;

  bool get isSearchingRegions => _isSearchingRegions;
  bool get isFetchingDistricts => _isFetchingDistricts;
  List<String> get recentRegionSearches =>
      List.unmodifiable(_recentRegionSearches);
  String? get regionSearchError => _regionSearchError;
  List<RegionPlace> get regionSearchResults =>
      List.unmodifiable(_regionSearchResults);

  List<TrainStation> get activeStations => _activeGame.activeStations;

  Set<String> _ensureValidStationIds() {
    final currentAnalysis = analysis;
    final stations = activeStations;
    final radiusMeters = _activeGame.effectiveHidingZoneRadiusMeters;
    final endgame = effectiveEndgameStationForMap;
    if (_cachedValidStationIds != null &&
        identical(_cachedValidStationAnalysis, currentAnalysis) &&
        identical(_cachedValidStationList, stations) &&
        _cachedValidStationRadiusMeters == radiusMeters &&
        _cachedValidStationEndgame == endgame) {
      return _cachedValidStationIds!;
    }
    final valid = <String>{};
    final allActiveIds = <String>{};
    for (final s in stations) {
      allActiveIds.add(s.id);
      if (endgame != null &&
          GeoMath.haversineMeters(s.location, endgame) >= 1.0) {
        continue;
      }
      if (MapGeometryEngine.isCircleIntersectingValidRegion(
        s.location,
        radiusMeters,
        currentAnalysis,
      )) {
        valid.add(s.id);
      }
    }
    _cachedValidStationIds = valid;
    _cachedActiveStationIds = allActiveIds;
    _cachedValidStationAnalysis = currentAnalysis;
    _cachedValidStationList = stations;
    _cachedValidStationRadiusMeters = radiusMeters;
    _cachedValidStationEndgame = endgame;
    return valid;
  }

  bool isStationInValidRegion(TrainStation station) {
    if (!_activeGame.hasGameArea) return true;
    // Fast O(1) lookup for active stations; direct geometry fallback for ad-hoc instances.
    final validIds = _ensureValidStationIds();
    if (validIds.contains(station.id)) return true;
    if (_cachedActiveStationIds?.contains(station.id) ?? false) return false;
    final endgame = effectiveEndgameStationForMap;
    if (endgame != null &&
        GeoMath.haversineMeters(station.location, endgame) >= 1.0) {
      return false;
    }
    return MapGeometryEngine.isCircleIntersectingValidRegion(
      station.location,
      _activeGame.effectiveHidingZoneRadiusMeters,
      analysis,
    );
  }

  bool isStationPointInValidRegion(TrainStation station) {
    if (!_activeGame.hasGameArea) return true;
    return MapGeometryEngine.isPointInValidRegion(station.location, analysis);
  }

  int get effectiveRunElapsedSeconds =>
      _activeGame.effectiveRunElapsedSeconds();
  bool get isRoundTimerRunning => _activeGame.runTimerRunning;
  List<RoundRecord> get roundHistory =>
      List.unmodifiable(_activeGame.roundHistory);

  int get validActiveStationCount {
    final stations = activeStations;
    if (!_activeGame.hasGameArea) return stations.length;
    return _ensureValidStationIds().length;
  }

  bool isRegionPlaceSelected(RegionPlace place) =>
      _activeGame.selectedRegions.any((r) => r.id == place.id);

  Future<void> initialize({bool restorePendingNotifications = true}) async {
    if (_isInitialized) return;
    unawaited(_notificationService.initialize());
    // Start Firebase Auth/AppCheck initialization concurrently so slow outdoor
    // networks never stall cold startup; LobbySyncService awaits initialize()
    // before issuing any authenticated Firebase request.
    unawaited(_firebaseSecurityService.initialize());
    try {
      final (
        (
          themeMode,
          gpsMode,
          savedRecentCities,
          seenCurses,
          seenClearedCurses,
          seenQuestionPopups,
        ),
        (
          seenEndgameEvents,
          savedRelay,
          savedDefaultName,
          cachedRegions,
          loaded,
        ),
      ) = await (
        (
          _storage.loadThemeMode(),
          _storage.loadGpsTrackingMode().catchError((_) => GpsTrackingMode.off),
          _storage
              .loadRecentRegionSearches()
              .catchError((_) => const <String>[]),
          _storage.loadSeenSeekerCurseIds().catchError((_) => const <String>{}),
          _storage
              .loadSeenClearedCurseIds()
              .catchError((_) => const <String>{}),
          _storage
              .loadSeenQuestionPopupIds()
              .catchError((_) => const <String>{}),
        ).wait,
        (
          _storage
              .loadSeenEndgameEventIds()
              .catchError((_) => const <String>{}),
          _storage.loadDefaultRelayUrl().catchError((_) => null),
          _storage.loadDefaultPlayerName().catchError((_) => null),
          _storage
              .loadCachedRegions()
              .catchError((_) => const <CachedRegionData>[]),
          _storage.loadAll().timeout(
                const Duration(seconds: 5),
                onTimeout: () => (games: <JetLagGame>[], activeGameId: null),
              ),
        ).wait,
      ).wait;

      _themeModeNotifier.value = themeMode;
      _gpsTrackingMode = gpsMode;
      if (savedRecentCities.isNotEmpty) {
        _recentRegionSearches = savedRecentCities.take(7).toList();
      }
      _notifiedSeekerCurseIds.addAll(seenCurses);
      _acknowledgedClearedCurseIds.addAll(seenClearedCurses);
      _notifiedEndgameEventIds.addAll(seenEndgameEvents);
      _seenQuestionPopupIds.addAll(seenQuestionPopups);
      for (final entry in seenQuestionPopups) {
        if (entry.startsWith('answered_hider:')) {
          _notifiedHiderAnswerIds.add(entry.substring('answered_hider:'.length));
        } else if (entry.startsWith('answered_seeker:')) {
          _notifiedSeekerAnswerIds
              .add(entry.substring('answered_seeker:'.length));
        }
      }
      if (savedRelay != null && savedRelay.isNotEmpty) {
        _defaultRelayBaseUrl = savedRelay;
      }
      if (savedDefaultName != null && savedDefaultName.isNotEmpty) {
        _defaultPlayerName = savedDefaultName;
      }
      _cachedRegions = List<CachedRegionData>.from(cachedRegions);
      if (loaded.games.isEmpty) {
        final starter = JetLagGame.createDefault(
          id: _uuid.v4(),
          name: 'Game 1',
          size: GameSize.medium,
        ).copyWith(
          lobby: GameLobbyState(
            relayBaseUrl: _defaultRelayBaseUrl,
            playerName: _initialLobbyPlayerName,
          ),
        );
        _games = [starter];
        _activeGame = starter;
        try {
          await _persist();
        } catch (e) {
          debugPrint('JetLagGame initial persist warning: $e');
        }
      } else {
        // Migrate saved games that pointed at the legacy ntfy.sh relay ONLY when
        // a custom/default Firebase relay URL is actually configured, and strip
        // legacy "(Small|Medium|Large|Custom)" suffixes from default "Game N" names.
        final shouldMigrateLegacyNtfy =
            savedRelay == null && _defaultRelayBaseUrl.trim().isNotEmpty;
        _games = loaded.games.map((g) {
          var next = g;
          if (shouldMigrateLegacyNtfy &&
              LobbySyncService.normalizeRelayUrl(next.lobby.relayBaseUrl) ==
                  GameLobbyState.legacyNtfyRelayBaseUrl) {
            next = next.copyWith(
              lobby: next.lobby.copyWith(relayBaseUrl: _defaultRelayBaseUrl),
            );
          }
          final legacyNameMatch =
              _legacyGameNamePattern.firstMatch(next.name.trim());
          if (legacyNameMatch != null) {
            next = next.copyWith(name: legacyNameMatch.group(1)!);
          }
          return next;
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
        name: 'Game 1',
        size: GameSize.medium,
      );
      _games = [fallback];
      _activeGame = fallback;
    }

    if (_activeGame.phase == GamePhase.hiding &&
        _activeGame.hidingTimer.effectiveRemainingSeconds() <= 0) {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final timerStart = _activeGame.hidingTimer.lastStartedAtEpochMs;
      final expectedEndMs = timerStart != null
          ? timerStart + _activeGame.hidingTimer.remainingSeconds * 1000
          : nowMs;
      final roundStartMs = expectedEndMs <= nowMs ? expectedEndMs : nowMs;
      _activeGame = _activeGame.copyWith(
        phase: GamePhase.selectingZone,
        hidingTimer: _activeGame.hidingTimer.copyWith(
          remainingSeconds: 0,
          isRunning: false,
          clearStart: true,
        ),
        runElapsedSeconds: 0,
        runTimerRunning: true,
        runLastStartedAtEpochMs:
            _activeGame.runTimerRunning && _activeGame.runLastStartedAtEpochMs != null
                ? _activeGame.runLastStartedAtEpochMs
                : roundStartMs,
      );
      _games = _games
          .map((g) => g.id == _activeGame.id ? _activeGame : g)
          .toList();
    }

    for (final q in _activeGame.questions) {
      if (q.isAnswerRevealed) {
        _notifiedHiderAnswerIds.add(q.id);
        _notifiedSeekerAnswerIds.add(q.id);
      }
    }
    for (final c in _activeGame.cards) {
      if (c.type == DeckCardType.curse) {
        if (!c.isPlayed) {
          _notifiedSeekerCurseIds.add(c.id);
        } else if (c.clearedByRole == PlayerRole.seeker.name) {
          _acknowledgedClearedCurseIds.add(c.id);
        } else if (c.clearedByRole == 'timer') {
          _acknowledgedClearedCurseIds.add('expired:${c.id}');
        }
      }
    }
    _recomputeRegion();
    if (_cachedRegions.isEmpty) {
      await _seedCachedRegionsFromGames();
    }
    _syncTicker();
    _syncLobbyTicker();
    BackgroundLobbyService.addLocationUpdateListener(_onNativeLocationUpdate);
    if (restorePendingNotifications) {
      _reconcilePendingQuestionNotifications(restoreMissingForHider: true);
    }
    _isInitialized = true;
    notifyListeners();
    if (_activeGame.activeCurses.any((c) => c.isExpired())) {
      unawaited(expireTimedCursesNow());
    }
    final l = _activeGame.lobby;
    if (l.enabled &&
        l.liveSyncEnabled &&
        l.roomCode.trim().isNotEmpty &&
        l.relayBaseUrl.trim().isNotEmpty &&
        _activeGame.phase != GamePhase.setup &&
        _activeGame.phase != GamePhase.gameOver) {
      _awaitingInitialLobbyQuestionPull = true;
      unawaited(syncLobbyNow(fetchLocationFirst: false, forcePoll: true));
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    BackgroundLobbyService.removeLocationUpdateListener(_onNativeLocationUpdate);
    _ticker?.cancel();
    _lobbyTimer?.cancel();
    _locationStreamRetryTimer?.cancel();
    _questionsRetryTimer?.cancel();
    _cardsRetryTimer?.cancel();
    _firebaseDeleteTimer?.cancel();
    _stopFirebaseStream();
    unawaited(_stopBackgroundLocationTracking());
    _clockTickNotifier.dispose();
    _gpsPinRevisionNotifier.dispose();
    _themeModeNotifier.dispose();
    super.dispose();
  }

  /// Called when the app moves into the background or is detached so GPS
  /// tracking pauses immediately whenever [gpsTrackingMode] is not background.
  void onAppPaused() {
    if (_isDisposed || !_isInitialized) return;
    _isAppInBackground = true;
    _syncTicker();
    if (_hasUnpersistedGpsUpdate) {
      unawaited(_persist());
    }
    if (_gpsTrackingMode != GpsTrackingMode.background) {
      unawaited(_stopBackgroundLocationTracking());
      _syncLobbyTicker();
    }
  }

  /// Called when the app returns to the foreground (e.g. after unlocking
  /// the screen) so background tracking, timers, and lobby sync catch up
  /// immediately.
  void onAppResumed() {
    if (_isDisposed || !_isInitialized) return;
    _isAppInBackground = false;
    _lastForegroundSyncSignature = null;
    _syncTicker();
    _syncLobbyTicker();
    if (_shouldRunBackgroundLocationTracking &&
        (_lastLocationFetchedAt == null ||
            DateTime.now().difference(_lastLocationFetchedAt!) >=
                const Duration(seconds: 8))) {
      unawaited(fetchCurrentLocation(silent: true));
    }
    _reconcilePendingQuestionNotifications(restoreMissingForHider: true);
    final l = _activeGame.lobby;
    if (l.enabled &&
        l.liveSyncEnabled &&
        l.roomCode.trim().isNotEmpty &&
        l.relayBaseUrl.trim().isNotEmpty &&
        _activeGame.phase != GamePhase.setup &&
        _activeGame.phase != GamePhase.gameOver &&
        !_isSyncingLobby &&
        !_isLobbyBackedOff) {
      _awaitingInitialLobbyQuestionPull = true;
      unawaited(syncLobbyNow(fetchLocationFirst: false));
    }
  }


  // Cross-mixin abstract method contracts used across domain parts.
  Future<void> _appendQuestion(TrackedQuestion question);
  void _applyLobbyRateLimit(int? serverRetrySeconds);
  void _cancelPendingQuestionNotification(String questionId);
  TrackedQuestion _evaluateQuestionAgainstHiderPos(
    TrackedQuestion q,
    GeoPoint hiderPos, {
    required bool clearAnswerWait,
  });
  bool get _isLobbyBackedOff;
  List<LobbyPlayer> _mergePlayerUpdates(
    List<LobbyPlayer> current,
    List<LobbyPlayer> incoming, {
    required bool sortDeterministically,
  });
  int _nextMonotonicControlTs();
  void _notifyQuestionChanges({
    required List<TrackedQuestion> previous,
    required List<TrackedQuestion> next,
    bool fromLobbySync = false,
  });
  Future<LobbyPublishResult> _publishGroupLocationWithBackoff({
    required GameLobbyState lobby,
    required PlayerRole team,
    required GeoPoint location,
    required String playerName,
  });
  Future<LobbyPublishResult> _publishOrQueueControlEvent(
    LobbyControlEvent event,
  );
  Future<void> _publishQuestionsToLobby();
  Future<void> _publishCardsToLobby();
  void _reconcilePendingQuestionNotifications({
    bool restoreMissingForHider = false,
  });
  void _resetLobbySyncStateForNewSession();
  Future<void> _seedCachedRegionsFromGames();
  Future<void> _syncActiveRegionsToCache();
  List<CachedRegionData>? _cachedEntriesForSelectedRegions();
  Future<void> _recordOwnGroupLocation(
    GeoPoint point, {
    required bool publishIfLive,
    bool persist = true,
    bool forceUpdateLocal = false,
  });
  Future<void> _resolveAwaitingGpsQuestionsIfPossible({
    bool publishToLobby = true,
  });
  bool _isTeamPinOwnedByOtherActiveTeammate(
    GameLobbyState lobby,
    PlayerRole team,
  );
  bool _shouldPublishLocation(
    String roomCode,
    PlayerRole team,
    GeoPoint point, {
    GameLobbyState? lobbyOverride,
    String? relayBaseUrl,
    String? currentPinSenderId,
  });
  bool get _shouldRunBackgroundLocationTracking;
  Future<void> _stopBackgroundLocationTracking();
  void _onNativeLocationUpdate(GeoPoint point);
  bool _shouldTrackGameLocation(JetLagGame game);
  Future<void> _broadcastToSecondaryOpenLobbies(GeoPoint point);
  void _recordPublishedLocation(
    String roomCode,
    PlayerRole team,
    GeoPoint point, {
    DateTime? fixAt,
  });
  List<JetLagGame> get activeLobbyGames;
  void _syncBackgroundLocationTracking();
  void _turnOffLiveGpsForMock();
  GameLobbyState _withLocalPlayerUpserted(
    GameLobbyState lobby, {
    PlayerRole? roleOverride,
  });
  Future<void> addDistrictMatchingQuestion({
    required GeoPoint seekerPosition,
    required DistrictBoundary district,
    required bool isSame,
    String notes = '',
    int? answerAvailableAtEpochMs,
    bool isAwaitingHiderGps = false,
  });
  Future<void> addCityMatchingQuestion({
    required GeoPoint seekerPosition,
    required DistrictBoundary city,
    required bool isSame,
    String notes = '',
    int? answerAvailableAtEpochMs,
    bool isAwaitingHiderGps = false,
  });
  Future<void> addMatchingQuestion({
    required GeoPoint seekerPosition,
    required List<GeoPoint> landmarks,
    required MeasuringCategory category,
    required bool isSame,
    String customLabel = '',
    String notes = '',
    int? answerAvailableAtEpochMs,
    bool isAwaitingHiderGps = false,
  });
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
  });
  Future<void> addRadarQuestion({
    required GeoPoint center,
    required double radiusMeters,
    required bool isHit,
    String notes = '',
    int? answerAvailableAtEpochMs,
    bool isAwaitingHiderGps = false,
    bool isCustomRadius = false,
  });
  Future<void> addStationNameLengthMatchingQuestion({
    required GeoPoint seekerPosition,
    required List<TrainStation> stations,
    required bool isSame,
    String notes = '',
    int? answerAvailableAtEpochMs,
    bool isAwaitingHiderGps = false,
  });
  Future<void> addTentacleQuestion({
    required GeoPoint seekerPosition,
    required TentacleCategory category,
    required List<LandmarkPin> inRangeCandidates,
    int? matchedCandidateIndex,
    String notes = '',
    int? answerAvailableAtEpochMs,
    bool isAwaitingHiderGps = false,
  });
  Future<void> addThermometerQuestion({
    required GeoPoint start,
    required GeoPoint end,
    required bool isHotter,
    double? targetDistanceMeters,
    String notes = '',
    int? answerAvailableAtEpochMs,
    bool isAwaitingHiderGps = false,
  });
  Future<bool> answerQuestionEarly(
    String questionId, {
    bool? outcome,
    bool cannotSendPhoto = false,
  });
  bool canRandomizeQuestion(TrackedQuestion question);
  Future<bool> vetoQuestion(String questionId);
  Future<TrackedQuestion?> randomizeQuestion(String questionId);
  Future<void> _showPendingQuestionNotification(
    TrackedQuestion q, {
    required bool isHider,
    bool onlyAlertOnce = false,
  });
  void clearQuestionDrafts();
  Future<void> completeHidingTimerNow({bool broadcastToLobby = false});
  Future<void> createGame({
    required String name,
    required GameSize size,
    int? customHidingPeriodMinutes,
    double? customHidingZoneRadiusMeters,
  });
  Future<void> deleteGame(String gameId);
  Future<ElevationGrid?> ensureElevationGridLoaded();
  Future<LobbyPublishResult> endRoundAndPrepareNextRound({
    int bonusMinutes = 0,
    int? baseElapsedSeconds,
  });
  Future<GeoPoint?> fetchCurrentLocation({bool silent = false});
  DistrictBoundary? findDistrictForPoint(GeoPoint point);
  DistrictBoundary? findCityForPoint(GeoPoint point);
  Future<RegionDataLoadResult> loadSelectedRegionData({
    bool includeStations = false,
    bool includeSubwayAndLightRail = false,
    bool includeRailLines = false,
    bool includeDistricts = false,
    List<MeasuringCategory> landmarkCategories = const [],
    bool onlyMissing = true,
  });
  Future<LobbyPublishResult> publishGameSetupToLobby({bool manual = false});
  Future<LobbyPublishResult> publishLobbyPresence({bool force = false});
  Future<void> revealPendingQuestionAnswersNow({
    bool publishToLobby = true,
    bool fromAutoTick = false,
  });
  Future<void> setGroupGpsManual({
    required PlayerRole team,
    required GeoPoint location,
    String? sender,
    bool publishIfLive = false,
  });
  Future<void> setHidingStation(GeoPoint? station);
  void setMockGpsLocation(GeoPoint point);
  Future<void> switchGame(String gameId);
  Future<LobbyPollResult> syncLobbyNow({
    bool fetchLocationFirst = true,
    bool forcePoll = false,
    String? since,
    bool manual = false,
  });
  Future<void> _applyLiveStreamSnapshot(LobbyPollResult snapshot);
  Future<void> _flushOutboundAndGpsOnly();
  List<LandmarkPin> tentacleCandidatesInRange({
    required GeoPoint seekerPosition,
    required TentacleCategory category,
  });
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
  });

  // ---------------------------------------------------------------------------
  // Internals
  // ---------------------------------------------------------------------------

  static const int _maxUndoHistoryEntries = 50;

  List<List<T>> _pushBoundedHistory<T>(
    List<List<T>> history,
    List<T> snapshot,
  ) {
    final next = [...history, List<T>.unmodifiable(snapshot)];
    if (next.length > _maxUndoHistoryEntries) {
      return next.sublist(next.length - _maxUndoHistoryEntries);
    }
    return next;
  }

  void _recomputeRegion() {
    if (isHeadlessBackground) {
      _analysisDirty = true;
      return;
    }
    _recomputeRegionNow();
  }

  void _recomputeRegionNow() {
    _analysisDirty = false;
    try {
      _analysis = MapGeometryEngine.analyze(
        gameAreaOuter: _activeGame.gameAreaPoints,
        gameAreaPolygons: _activeGame.effectiveRegionPolygons,
        questions: effectiveQuestionsForMap,
        elevationGrid: _activeGame.elevationGrid,
        hidingZoneRadiusMeters: _activeGame.effectiveHidingZoneRadiusMeters,
        endgameStation: effectiveEndgameStationForMap,
        endgameBeforeQuestionIds: effectiveEndgameStationForMap != null
            ? _activeGame.endgameBeforeQuestionIds
            : const {},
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
    final hasTimedActiveCurse = _activeGame.hasTimedActiveCurse;
    final isActiveRoundRunning = _activeGame.runTimerRunning &&
        (_activeGame.phase == GamePhase.selectingZone ||
            _activeGame.phase == GamePhase.playing);
    final hidingExpired = _activeGame.phase == GamePhase.hiding &&
        _activeGame.hidingTimer.effectiveRemainingSeconds() <= 0;
    final hasCountdownNeedingTick = _activeGame.questionTimer.isRunning ||
        hasActiveQuestionCountdown ||
        hasTimedActiveCurse ||
        (_activeGame.phase == GamePhase.hiding &&
            (_activeGame.hidingTimer.isRunning || hidingExpired));
    // While backgrounded, the round stopwatch computes wall-clock elapsed time
    // on resume without needing 1 Hz wakeups; only keep ticking for active
    // expirations (hiding timer, question wait, timed curses).
    final needsTick = hasCountdownNeedingTick ||
        (!_isAppInBackground && !isHeadlessBackground && isActiveRoundRunning);
    if (needsTick && _ticker == null) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (_activeGame.phase == GamePhase.hiding &&
            _activeGame.hidingTimer.effectiveRemainingSeconds() <= 0) {
          unawaited(completeHidingTimerNow());
          return;
        }
        final now = DateTime.now();
        final nowMs = now.millisecondsSinceEpoch;
        final hasExpiredCurse = _activeGame.hasExpiredActiveCurse(now);
        if (hasExpiredCurse) {
          unawaited(expireTimedCursesNow(now: now));
        }
        final readyToReveal = _activeGame.questions.any(
          (q) =>
              q.answerAvailableAtEpochMs != null &&
              nowMs >= q.answerAvailableAtEpochMs!,
        );
        if (readyToReveal) {
          unawaited(revealPendingQuestionAnswersNow(fromAutoTick: true));
        } else if (!hasExpiredCurse &&
            !_isAppInBackground &&
            !isHeadlessBackground) {
          _clockTickNotifier.value = _clockTickNotifier.value + 1;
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
    _firebaseReconnectAttempt = 0;
    _isFirebaseLiveStreamConnected = false;
    _queuedStreamSnapshot = null;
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
      (event) {
        if (_isDisposed) return;
        _firebaseReconnectAttempt = 0;
        if (event.hasSnapshot) {
          _isFirebaseLiveStreamConnected = true;
          sawInitialEvent = true;
          unawaited(_applyLiveStreamSnapshot(event.snapshot!));
          return;
        }
        // Fallback for notification-only stream events without inline data:
        // skip redundant immediate sync on initial SSE connect if already syncing,
        // but queue a resync if updates arrive while a sync is already in flight.
        if (!sawInitialEvent) {
          sawInitialEvent = true;
          if (_isSyncingLobby) return;
        }
        _firebaseDebounceTimer?.cancel();
        _firebaseDebounceTimer = Timer(const Duration(milliseconds: 250), () {
          if (_isDisposed) return;
          if (_isSyncingLobby) {
            _firebaseResyncPending = true;
          } else {
            unawaited(syncLobbyNow(fetchLocationFirst: false));
          }
        });
      },
      onDone: () {
        _firebaseStreamSub = null;
        _isFirebaseLiveStreamConnected = false;
        if (_isDisposed) return;
        _scheduleFirebaseReconnect();
      },
      onError: (_) {
        _firebaseStreamSub = null;
        _isFirebaseLiveStreamConnected = false;
        if (_isDisposed) return;
        _scheduleFirebaseReconnect();
      },
    );
  }

  void _scheduleFirebaseReconnect() {
    const backoffSeconds = [3, 6, 12, 24, 45, 60];
    final idx = _firebaseReconnectAttempt.clamp(0, backoffSeconds.length - 1);
    _firebaseReconnectAttempt =
        (_firebaseReconnectAttempt + 1).clamp(0, backoffSeconds.length);
    final delaySecs = backoffSeconds[idx];
    _firebaseReconnectTimer?.cancel();
    _firebaseReconnectTimer = Timer(Duration(seconds: delaySecs), () {
      if (!_isDisposed) {
        _syncLobbyTicker();
      }
    });
  }

  void _persistSeenCurseIds() {
    unawaited(_storage.saveSeenSeekerCurseIds(_notifiedSeekerCurseIds));
    unawaited(_storage.saveSeenClearedCurseIds(_acknowledgedClearedCurseIds));
  }

  void _persistSeenEndgameEventIds() {
    unawaited(_storage.saveSeenEndgameEventIds(_notifiedEndgameEventIds));
  }

  void _persistSeenQuestionPopupIds() {
    unawaited(_storage.saveSeenQuestionPopupIds(_seenQuestionPopupIds));
  }

  void _syncForegroundLobbyService(GameLobbyState l, bool needsLobbyPoll) {
    final allLiveGames = <JetLagGame>[
      if (needsLobbyPoll) _activeGame,
      for (final g in activeLobbyGames)
        if (!needsLobbyPoll || g.id != _activeGame.id) g,
    ];
    if (allLiveGames.isEmpty) {
      if (_lastForegroundSyncSignature != null) {
        _lastForegroundSyncSignature = null;
        unawaited(BackgroundLobbyService.stop());
      }
      return;
    }
    final primaryGame = allLiveGames.first;
    final room = LobbySyncService.normalizeRoomCode(primaryGame.lobby.roomCode);
    final roleLabel = primaryGame.role.label;
    final phaseLabel = primaryGame.phase.label;
    final allowBackgroundGps =
        _gpsTrackingMode == GpsTrackingMode.background;
    final liveTargets = <LiveLobbyGpsTarget>[
      if (allowBackgroundGps)
        for (final g in allLiveGames)
          if (_shouldTrackGameLocation(g))
            LiveLobbyGpsTarget(
              roomCode: LobbySyncService.normalizeRoomCode(g.lobby.roomCode),
              relayBaseUrl: g.lobby.relayBaseUrl,
              team: g.role.name,
              playerName: g.lobby.playerName,
              playerId: g.lobby.localPlayerId.trim().isNotEmpty
                  ? g.lobby.localPlayerId
                  : _lobbyClientId,
              allowStationaryFallback:
                  !_isTeamPinOwnedByOtherActiveTeammate(g.lobby, g.role),
            ),
    ];
    final trackGps = allowBackgroundGps && liveTargets.isNotEmpty;
    final gpsTrackFlag = trackGps
        ? (_locationStreamSub != null ? 'gps' : 'track')
        : (_fgsLocationPermSynced ? 'perm' : 'nogps');
    final targetsSig = liveTargets
        .map(
          (t) =>
              '${t.roomCode}:${t.team}:${t.relayBaseUrl}:${t.playerId}:${t.playerName}:${t.allowStationaryFallback}',
        )
        .join(',');
    final sig =
        '$room|$roleLabel|$phaseLabel|gpsMode=${_gpsTrackingMode.name}|$gpsTrackFlag|$targetsSig';
    if (sig == _lastForegroundSyncSignature) return;
    _lastForegroundSyncSignature = sig;
    unawaited(
      BackgroundLobbyService.startOrUpdate(
        roomCode: room,
        roleLabel: roleLabel,
        phaseLabel: phaseLabel,
        trackGps: trackGps,
        liveLobbies: liveTargets,
      ),
    );
  }

  void _syncLobbyTicker() {
    final l = _activeGame.lobby;
    final needsLobbyPoll = l.enabled &&
        l.liveSyncEnabled &&
        l.roomCode.trim().isNotEmpty &&
        l.relayBaseUrl.trim().isNotEmpty &&
        _activeGame.phase != GamePhase.setup &&
        _activeGame.phase != GamePhase.gameOver;
    _syncForegroundLobbyService(l, needsLobbyPoll);
    _syncFirebaseStream(l, needsLobbyPoll);
    if (needsLobbyPoll && _lobbyTimer == null) {
      // Firebase uses real-time subpath SSE streaming; when connected, 15s ticks
      // only flush outbound queues/GPS and run a lightweight safety poll every 60s.
      // ntfy.sh uses a jittered 24-29s interval to stay within public rate limits.
      final isFirebase = LobbySyncService.isFirebaseUrl(l.relayBaseUrl);
      final intervalSecs =
          isFirebase ? 15 : (24 + math.Random().nextInt(6));
      _lobbyTimer = Timer.periodic(Duration(seconds: intervalSecs), (_) {
        if (_isSyncingLobby || _isLobbyBackedOff) return;
        if (isFirebase &&
            _isFirebaseLiveStreamConnected &&
            !_awaitingInitialLobbyQuestionPull) {
          final lastFallback = _lastFirebaseFallbackPollAt;
          final fallbackRecent = lastFallback != null &&
              DateTime.now().difference(lastFallback) <
                  const Duration(seconds: 180);
          if (fallbackRecent) {
            unawaited(_flushOutboundAndGpsOnly());
            return;
          }
        }
        unawaited(syncLobbyNow());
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
    bool persist = true,
  }) async {
    _activeGame = updated.copyWith(updatedAt: DateTime.now());
    _games = _games
        .map((g) => g.id == _activeGame.id ? _activeGame : g)
        .toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    if (recompute) {
      _recomputeRegion();
    }
    if (persist) {
      _lastGpsPersistAt = DateTime.now();
      await _persist();
    }
  }

  Future<void> _persist() async {
    _hasUnpersistedGpsUpdate = false;
    final persistedActiveId = _stashedRunningGameId ?? _activeGame.id;
    final omittedDraftId = _draftHostGameId ?? _draftJoinGameId;
    final rawPersistedGames = omittedDraftId == null
        ? _games
        : _games.where((g) => g.id != omittedDraftId).toList();
    // Compact bulky duplicated geometry inside undo/redo history snapshots
    // before writing to SharedPreferences; undo/redo re-hydrates from the game.
    final persistedGames = [
      for (final g in rawPersistedGames)
        (g.undoQuestionHistory.isEmpty && g.redoQuestionHistory.isEmpty)
            ? g
            : g.copyWith(
                undoQuestionHistory: [
                  for (final snap in g.undoQuestionHistory)
                    LobbySyncService.compactQuestionsForSync(snap, g),
                ],
                redoQuestionHistory: [
                  for (final snap in g.redoQuestionHistory)
                    LobbySyncService.compactQuestionsForSync(snap, g),
                ],
              ),
    ];
    await _storage.saveAll(persistedGames, persistedActiveId);
  }
}

/// Central reactive state controller for the Jet Lag Hide & Seek app.
class GameController extends _GameControllerBase
    with
        _GameControllerGps,
        _GameControllerRegions,
        _GameControllerCache,
        _GameControllerQuestions,
        _GameControllerLobby,
        _GameControllerAutoAnswer,
        _GameControllerSession,
        _GameControllerCards {
  GameController({
    super.storage,
    super.locationService,
    super.stationService,
    super.regionSearchService,
    super.transferService,
    super.landmarkService,
    super.elevationService,
    super.firebaseSecurityService,
    super.lobbySyncService,
    super.notificationService,
    super.apiCache,
    super.isHeadlessBackground,
  });

  static int pendingQuestionNotificationId(String questionId) =>
      questionId.hashCode & 0x7fffffff;

  static int answeredQuestionNotificationId(String questionId) =>
      (questionId.hashCode ^ 0x1337) & 0x7fffffff;

  static int curseReceivedNotificationId(String curseId) =>
      (curseId.hashCode ^ 0x5A5A) & 0x7fffffff;

  static int endgameNotificationId(String eventId) =>
      (eventId.hashCode ^ 0x6E64) & 0x7fffffff;

  static String buildEndgameNotificationPayload({
    required String eventId,
    required bool isStarted,
    required String stationName,
  }) =>
      'endgame:${isStarted ? 'start' : 'end'}|$eventId|$stationName';

  static EndgameAlert? parseEndgameNotificationPayload(String payload) {
    if (!payload.startsWith('endgame:')) return null;
    final raw = payload.substring('endgame:'.length);
    final firstSep = raw.indexOf('|');
    if (firstSep < 0) return null;
    final kind = raw.substring(0, firstSep);
    final rest = raw.substring(firstSep + 1);
    final secondSep = rest.indexOf('|');
    if (secondSep < 0) return null;
    final eventId = rest.substring(0, secondSep);
    final stationName = rest.substring(secondSep + 1);
    if (eventId.isEmpty) return null;
    return (
      eventId: eventId,
      isStarted: kind == 'start',
      stationName:
          stationName.trim().isEmpty ? 'Selected Station' : stationName.trim(),
    );
  }

  static String normalizeRelayUrlInput(String rawUrl) =>
      _GameControllerLobby.normalizeRelayUrlInput(rawUrl);

  static bool isValidRelayUrlInput(String rawUrl) =>
      _GameControllerLobby.isValidRelayUrlInput(rawUrl);
}
