part of 'game_controller.dart';

mixin _GameControllerGps on _GameControllerBase {
  // ---------------------------------------------------------------------------
  // GPS Location
  // ---------------------------------------------------------------------------

  @override
  Future<GeoPoint?> fetchCurrentLocation({bool silent = false}) async {
    if (_useMockGps) {
      _locationError = null;
      _currentLocation = _mockGpsLocation;
      if (_activeGame.lobby.enabled) {
        await _recordOwnGroupLocation(_mockGpsLocation, publishIfLive: false);
      }
      if (!silent) notifyListeners();
      return _mockGpsLocation;
    }

    if (silent &&
        (_gpsTrackingMode == GpsTrackingMode.off ||
            ((isHeadlessBackground || _isAppInBackground) &&
                _gpsTrackingMode != GpsTrackingMode.background))) {
      return null;
    }

    if (isHeadlessBackground &&
        !await _locationService.hasLocationPermission()) {
      return null;
    }

    if (!silent) {
      _isLocating = true;
      _locationError = null;
      _notifyWithoutOverlayInvalidation();
    }

    final res = (isHeadlessBackground || silent)
        ? await _locationService.getBackgroundLocation()
        : await _locationService.getCurrentLocation();
    if (!silent) {
      _isLocating = false;
    }
    if (res.isSuccess) {
      _currentLocation = res.point;
      _lastLocationFetchedAt = DateTime.now();
      _locationError = null;
      _fgsLocationPermSynced = true;
      final l = _activeGame.lobby;
      final needsLobbyPoll = l.enabled &&
          l.liveSyncEnabled &&
          l.roomCode.trim().isNotEmpty &&
          l.relayBaseUrl.trim().isNotEmpty &&
          _activeGame.phase != GamePhase.setup &&
          _activeGame.phase != GamePhase.gameOver;
      _syncForegroundLobbyService(l, needsLobbyPoll);
      if (res.point != null) {
        _appendLocalGpsTrailPoint(res.point!);
        if (_shouldTrackGameLocation(_activeGame)) {
          await _recordOwnGroupLocation(res.point!, publishIfLive: true);
        }
      }
      _syncBackgroundLocationTracking();
    } else if (!silent) {
      _locationError = res.errorMessage;
    }
    if (!silent) {
      _gpsPinRevisionNotifier.value++;
      notifyListeners();
    } else if (res.isSuccess) {
      _notifyGpsPinChanged();
    }
    return res.point;
  }

  /// Updates the global GPS mode controlled from Settings:
  /// - [GpsTrackingMode.off]: disables GPS tracking and sharing everywhere.
  /// - [GpsTrackingMode.whileUsingApp]: shares GPS in active lobbies only while
  ///   the app is open in the foreground.
  /// - [GpsTrackingMode.background]: shares GPS in active lobbies while open
  ///   and in the background/closed.
  Future<void> setGpsTrackingMode(GpsTrackingMode mode) async {
    final prev = _gpsTrackingMode;
    _gpsTrackingMode = mode;
    if (mode != GpsTrackingMode.off) {
      _useMockGps = false;
    } else {
      _locationError = null;
    }
    if (prev != mode) {
      await _storage.saveGpsTrackingMode(mode);
      if (_isDisposed) return;
    }
    _lastForegroundSyncSignature = null;

    if (mode == GpsTrackingMode.off) {
      await _stopBackgroundLocationTracking();
      _syncLobbyTicker();
      if (_activeGame.lobby.enabled &&
          _activeGame.lobby.liveSyncEnabled &&
          _activeGame.lobby.roomCode.trim().isNotEmpty) {
        unawaited(publishLobbyPresence());
      }
      notifyListeners();
      return;
    }

    final bgModeChanged = (prev == GpsTrackingMode.background) !=
        (mode == GpsTrackingMode.background);
    if (bgModeChanged &&
        (_locationStreamSub != null || _isStartingLocationStream)) {
      await _stopBackgroundLocationTracking();
    }

    notifyListeners();

    final canPromptForeground = !isHeadlessBackground && !_isAppInBackground;
    if (canPromptForeground) {
      await fetchCurrentLocation();
    }
    if (_isDisposed) return;

    if (_gpsTrackingMode != GpsTrackingMode.off) {
      if (_shouldRunBackgroundLocationTracking) {
        _startLocationStreamIfNeeded(
          requestPermission: canPromptForeground,
        );
      }
      _syncLobbyTicker();
      if (_activeGame.lobby.enabled &&
          _activeGame.lobby.liveSyncEnabled &&
          _activeGame.lobby.roomCode.trim().isNotEmpty) {
        await publishLobbyPresence();
      }
    }
    notifyListeners();
  }

  /// Compatibility helper mapping legacy boolean background GPS calls to
  /// [GpsTrackingMode.background] or [GpsTrackingMode.off].
  Future<void> setBackgroundGpsEnabled(bool enabled) => setGpsTrackingMode(
        enabled ? GpsTrackingMode.background : GpsTrackingMode.off,
      );

  /// Compatibility helper mapping legacy GPS sharing toggles to
  /// [GpsTrackingMode.whileUsingApp] (preserving [GpsTrackingMode.background]
  /// if already selected) or [GpsTrackingMode.off].
  Future<void> setGpsSharingEnabled(bool enabled) => setGpsTrackingMode(
        enabled
            ? (_gpsTrackingMode == GpsTrackingMode.background
                ? GpsTrackingMode.background
                : GpsTrackingMode.whileUsingApp)
            : GpsTrackingMode.off,
      );

  @override
  bool _shouldTrackGameLocation(JetLagGame g) {
    if (_isDisposed || _useMockGps) return false;
    if (_gpsTrackingMode == GpsTrackingMode.off) return false;
    if ((isHeadlessBackground || _isAppInBackground) &&
        _gpsTrackingMode != GpsTrackingMode.background) {
      return false;
    }
    if (g.phase == GamePhase.setup || g.phase == GamePhase.gameOver) {
      return false;
    }
    final l = g.lobby;
    if (!l.enabled ||
        !l.liveSyncEnabled ||
        l.roomCode.trim().isEmpty ||
        l.relayBaseUrl.trim().isEmpty) {
      return false;
    }
    return true;
  }

  @override
  bool get _shouldRunBackgroundLocationTracking =>
      _shouldTrackGameLocation(_activeGame) ||
      activeLobbyGames.any(_shouldTrackGameLocation);

  void _startLocationStreamIfNeeded({bool requestPermission = false}) {
    if (!_shouldRunBackgroundLocationTracking ||
        _locationStreamSub != null ||
        _isStartingLocationStream) {
      return;
    }
    _isStartingLocationStream = true;
    unawaited(
      _startBackgroundLocationTracking(requestPermission: requestPermission),
    );
  }

  @override
  void _syncBackgroundLocationTracking() {
    if (_shouldRunBackgroundLocationTracking) {
      _startLocationStreamIfNeeded();
    } else if (_locationStreamSub != null) {
      unawaited(_stopBackgroundLocationTracking());
    }
  }

  @override
  void _onNativeLocationUpdate(GeoPoint point) {
    if (!_shouldRunBackgroundLocationTracking) return;
    _handleIncomingLiveLocation(point);
  }

  @override
  Future<void> _broadcastToSecondaryOpenLobbies(GeoPoint point) async {
    if (_isDisposed || _useMockGps) return;
    for (final g in activeLobbyGames) {
      if (g.id == _activeGame.id || !_shouldTrackGameLocation(g)) continue;
      final room = g.lobby.roomCode;
      final currentPin = g.role == PlayerRole.seeker
          ? g.lobby.seekerGroupGps
          : g.lobby.hiderGroupGps;
      if (!_shouldPublishLocation(
        room,
        g.role,
        point,
        lobbyOverride: g.lobby,
        relayBaseUrl: g.lobby.relayBaseUrl,
        currentPinSenderId: currentPin?.senderId,
      )) {
        continue;
      }
      final fixAt = _lastLocationFetchedAt ?? DateTime.now();
      final cacheKey =
          '${LobbySyncService.normalizeRoomCode(room)}|${g.role.name}';
      if (_inFlightGpsPublishKeys.contains(cacheKey)) continue;
      _inFlightGpsPublishKeys.add(cacheKey);
      final senderId = g.lobby.localPlayerId.trim().isNotEmpty
          ? g.lobby.localPlayerId
          : _lobbyClientId;
      final LobbyPublishResult res;
      try {
        res = await _lobbySyncService.publishGroupLocation(
          roomCode: room,
          team: g.role,
          location: point,
          playerName: g.lobby.playerName,
          senderId: senderId,
          relayBaseUrl: g.lobby.relayBaseUrl,
        );
      } finally {
        _inFlightGpsPublishKeys.remove(cacheKey);
      }
      if (_isDisposed) return;
      if (res.isSuccess) {
        _recordPublishedLocation(room, g.role, point, fixAt: fixAt);
      }
    }
  }

  void _handleIncomingLiveLocation(GeoPoint point) {
    if (_isDisposed || _useMockGps) return;
    final now = DateTime.now();
    _currentLocation = point;
    _lastLocationFetchedAt = now;
    _locationError = null;
    _fgsLocationPermSynced = true;
    _appendLocalGpsTrailPoint(point);
    if (_activeGame.lobby.enabled && _shouldTrackGameLocation(_activeGame)) {
      final persistNow = _lastGpsPersistAt == null ||
          now.difference(_lastGpsPersistAt!) >= const Duration(seconds: 60);
      if (!persistNow) {
        _hasUnpersistedGpsUpdate = true;
      }
      unawaited(
        _recordOwnGroupLocation(
          point,
          publishIfLive: true,
          persist: persistNow,
        ),
      );
      if (!_isFirebaseLiveStreamConnected) {
        final lastSync = _lastLobbySyncAt;
        final syncDue = lastSync == null ||
            now.difference(lastSync) >= const Duration(seconds: 20);
        if (syncDue && !_isSyncingLobby && !_isLobbyBackedOff) {
          unawaited(syncLobbyNow(fetchLocationFirst: false));
        }
      }
    }
    unawaited(_broadcastToSecondaryOpenLobbies(point));
    _notifyGpsPinChanged();
  }

  void _scheduleLocationStreamRetry() {
    if (_shouldRunBackgroundLocationTracking &&
        _locationStreamRetryTimer == null) {
      _locationStreamRetryTimer = Timer(
        const Duration(seconds: 15),
        () {
          _locationStreamRetryTimer = null;
          if (!_isDisposed && _shouldRunBackgroundLocationTracking) {
            _syncBackgroundLocationTracking();
          }
        },
      );
    }
  }

  Future<void> _startBackgroundLocationTracking({
    required bool requestPermission,
  }) async {
    final generation = ++_locationStreamGeneration;
    try {
      final stream = await _locationService.watchPositionStream(
        enableBackground: _gpsTrackingMode == GpsTrackingMode.background,
        requestPermissionIfDenied: requestPermission,
      );
      if (_isDisposed ||
          !_shouldRunBackgroundLocationTracking ||
          generation != _locationStreamGeneration ||
          stream == null) {
        return;
      }
      _locationStreamRetryTimer?.cancel();
      _locationStreamRetryTimer = null;
      _locationStreamSub = stream.listen(
        _handleIncomingLiveLocation,
        onError: (Object err) {
          if (_isDisposed) return;
          _locationError = 'Background GPS interrupted: $err';
          unawaited(_stopBackgroundLocationTracking(cancelRetry: false));
          _scheduleLocationStreamRetry();
          notifyListeners();
        },
        onDone: () {
          _locationStreamSub = null;
          if (_isDisposed) return;
          _scheduleLocationStreamRetry();
          notifyListeners();
        },
      );
      _syncForegroundLobbyService(
        _activeGame.lobby,
        _activeGame.lobby.enabled &&
            _activeGame.lobby.liveSyncEnabled &&
            _activeGame.lobby.roomCode.trim().isNotEmpty &&
            _activeGame.phase != GamePhase.setup &&
            _activeGame.phase != GamePhase.gameOver,
      );
      notifyListeners();
    } finally {
      if (generation == _locationStreamGeneration) {
        _isStartingLocationStream = false;
      }
    }
  }

  @override
  Future<void> _stopBackgroundLocationTracking({
    bool cancelRetry = true,
  }) async {
    _locationStreamGeneration++;
    _isStartingLocationStream = false;
    if (cancelRetry) {
      _locationStreamRetryTimer?.cancel();
      _locationStreamRetryTimer = null;
    }
    final sub = _locationStreamSub;
    _locationStreamSub = null;
    if (sub != null) {
      await sub.cancel();
    }
  }

  /// Mock GPS and live device GPS are mutually exclusive: using the mock turns
  /// live GPS tracking off and stops device tracking.
  @override
  void _turnOffLiveGpsForMock() {
    if (_gpsTrackingMode != GpsTrackingMode.off) {
      _gpsTrackingMode = GpsTrackingMode.off;
      unawaited(_storage.saveGpsTrackingMode(GpsTrackingMode.off));
    }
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
    _syncLobbyTicker();
    notifyListeners();
  }

  @override
  void setMockGpsLocation(GeoPoint point) {
    _useMockGps = true;
    _turnOffLiveGpsForMock();
    _mockGpsLocation = point;
    _locationError = null;
    _currentLocation = point;
    _appendLocalGpsTrailPoint(point);
    _syncLobbyTicker();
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

}
