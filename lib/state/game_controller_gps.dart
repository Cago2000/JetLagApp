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
          _activeGame.phase != GamePhase.setup &&
          _activeGame.phase != GamePhase.gameOver;
      _syncForegroundLobbyService(l, needsLobbyPoll);
      if (l.enabled && res.point != null) {
        await _recordOwnGroupLocation(res.point!, publishIfLive: true);
      }
      _syncBackgroundLocationTracking();
    } else if (!silent) {
      _locationError = res.errorMessage;
    }
    if (!silent) {
      notifyListeners();
    } else if (res.isSuccess) {
      notifyListeners();
    }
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
    await _updateActiveGame(
      _activeGame.copyWith(
        lobby: _activeGame.lobby.copyWith(
          gpsSharingEnabled: enabled,
          gpsSharingOptedOut: !enabled,
        ),
      ),
    );
    if (!enabled) {
      await _stopBackgroundLocationTracking();
      notifyListeners();
      return;
    }
    notifyListeners();
    await fetchCurrentLocation();
    if (_gpsSharingEnabled) {
      _startLocationStreamIfNeeded(requestPermission: true);
    }
    await publishLobbyPresence();
  }

  @override
  bool get _shouldRunBackgroundLocationTracking {
    if (_isDisposed || _useMockGps) return false;
    if (_activeGame.phase == GamePhase.setup ||
        _activeGame.phase == GamePhase.gameOver) {
      return false;
    }
    final l = _activeGame.lobby;
    if (!l.enabled || !l.liveSyncEnabled || l.roomCode.trim().isEmpty) {
      return false;
    }
    if (_gpsSharingEnabled) return true;
    if (_gpsSharingOptedOut) return false;
    return _activeGame.phase == GamePhase.hiding ||
        _activeGame.phase == GamePhase.selectingZone ||
        _activeGame.phase == GamePhase.playing;
  }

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
          final now = DateTime.now();
          _currentLocation = point;
          _lastLocationFetchedAt = now;
          _locationError = null;
          _fgsLocationPermSynced = true;
          if (_activeGame.lobby.enabled) {
            final persistNow = _lastGpsPersistAt == null ||
                now.difference(_lastGpsPersistAt!) >=
                    const Duration(seconds: 15);
            unawaited(
              _recordOwnGroupLocation(
                point,
                publishIfLive: true,
                persist: persistNow,
              ),
            );
            final lastSync = _lastLobbySyncAt;
            final syncDue = lastSync == null ||
                now.difference(lastSync) >= const Duration(seconds: 20);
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
      _isStartingLocationStream = false;
    }
  }

  @override
  Future<void> _stopBackgroundLocationTracking() async {
    final sub = _locationStreamSub;
    _locationStreamSub = null;
    if (sub != null) {
      await sub.cancel();
    }
  }

  /// Mock GPS and live device GPS are mutually exclusive: using the mock turns
  /// the lobby's live GPS toggle off and stops device tracking.
  @override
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

  @override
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

}
