part of 'game_controller.dart';

mixin _GameControllerLobby on _GameControllerBase {
  // ---------------------------------------------------------------------------
  // Lobby (2-Group GPS Tracking & Auto-Answer)
  // ---------------------------------------------------------------------------

  @override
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

  @override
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

  @override
  bool get _isLobbyBackedOff =>
      _lobbyBackoffUntil != null && DateTime.now().isBefore(_lobbyBackoffUntil!);

  @override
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

  @override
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

  @override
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
    if (isRoomCodeLocked) {
      return const LobbyPublishResult.failure(
        'Room code cannot be changed after Round 1 has started.',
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

  @override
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
      playerName: isPlayerNameLocked ? null : playerName,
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

  @override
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

  @override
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

  @override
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

  @override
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

  @override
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
    _notifyWithoutOverlayInvalidation();

    final flushFailure = await _flushPendingLobbyOutbound();
    if (flushFailure != null) return flushFailure;

    if (fetchLocationFirst) {
      final locFailure = await _republishLocationForSync();
      if (locFailure != null) return locFailure;
    }

    final overlapSince = _lastPollUnixSeconds != null
        ? (_lastPollUnixSeconds! > 10 ? _lastPollUnixSeconds! - 10 : 0)
            .toString()
        : '30m';
    final poll = await _lobbySyncService.pollRoom(
      roomCode: _activeGame.lobby.roomCode,
      relayBaseUrl: _activeGame.lobby.relayBaseUrl,
      since: since ?? overlapSince,
    );
    if (_isDisposed) return poll;
    _isSyncingLobby = false;

    if (poll.isSuccess) {
      await _applySuccessfulLobbyPoll(poll);
    } else if (poll.isRateLimited) {
      _applyLobbyRateLimit(poll.retryAfterSeconds);
    } else {
      _lobbySyncError = poll.errorMessage;
    }

    notifyListeners();
    return poll;
  }

  LobbyPollResult _abortSyncRateLimited(
    String fallbackMessage, {
    int? retryAfterSeconds,
  }) {
    _isSyncingLobby = false;
    notifyListeners();
    return LobbyPollResult.failure(
      _lobbySyncError ?? fallbackMessage,
      isRateLimited: true,
      retryAfterSeconds: retryAfterSeconds,
    );
  }

  Future<LobbyPollResult?> _flushPendingLobbyOutbound() async {
    if (_hasPendingSetupPublish && _activeGame.lobby.isHost) {
      final setupRes = await publishGameSetupToLobby();
      if (_isDisposed) return const LobbyPollResult.failure('Disposed');
      if (setupRes.isRateLimited) {
        return _abortSyncRateLimited(
          setupRes.errorMessage!,
          retryAfterSeconds: setupRes.retryAfterSeconds,
        );
      }
    }

    if (_pendingControlEvent != null) {
      final ctrlRes = await _publishOrQueueControlEvent(_pendingControlEvent!);
      if (_isDisposed) return const LobbyPollResult.failure('Disposed');
      if (ctrlRes.isRateLimited) {
        return _abortSyncRateLimited(
          ctrlRes.errorMessage!,
          retryAfterSeconds: ctrlRes.retryAfterSeconds,
        );
      }
    }

    if (_hasPendingQuestionsPublish) {
      await _publishQuestionsToLobby();
      if (_isDisposed) return const LobbyPollResult.failure('Disposed');
      if (_isLobbyBackedOff) {
        return _abortSyncRateLimited(
          'Lobby rate-limited (HTTP 429).',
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
        return _abortSyncRateLimited(
          pres.errorMessage!,
          retryAfterSeconds: pres.retryAfterSeconds,
        );
      }
    }

    return null;
  }

  Future<LobbyPollResult?> _republishLocationForSync() async {
    final isStale = _lastLocationFetchedAt == null ||
        DateTime.now().difference(_lastLocationFetchedAt!) >=
            const Duration(seconds: 60);
    final needsFreshFetch = !_useMockGps &&
        _locationStreamSub == null &&
        (_currentLocation == null || isStale);
    final loc = needsFreshFetch
        ? (await fetchCurrentLocation() ?? currentLocation)
        : (currentLocation ?? await fetchCurrentLocation());
    if (loc == null) return null;

    await _recordOwnGroupLocation(loc, publishIfLive: false);
    if (!_shouldPublishLocation(
      _activeGame.lobby.roomCode,
      _activeGame.role,
      loc,
    )) {
      return null;
    }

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
      return null;
    }
    if (pub.isRateLimited) {
      _isSyncingLobby = false;
      _applyLobbyRateLimit(pub.retryAfterSeconds);
      notifyListeners();
      return LobbyPollResult.failure(
        _lobbySyncError!,
        isRateLimited: true,
        retryAfterSeconds: pub.retryAfterSeconds,
      );
    }
    return null;
  }

  Future<void> _applySuccessfulLobbyPoll(LobbyPollResult poll) async {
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
    var nextRoundHistory = _activeGame.roundHistory;
    int? nextRunElapsedSeconds;
    bool? nextRunTimerRunning;
    int? nextRunLastStartedAtEpochMs;
    var clearRunStart = false;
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
      if (control.action == 'lobby_settings') continue;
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
        if (control.roundHistory != null) {
          nextRoundHistory = control.roundHistory!;
        }
        nextHidingStation = null;
        clearHidingStation = true;
        roundWasReset = true;
        nextRunElapsedSeconds = null;
        nextRunTimerRunning = null;
        nextRunLastStartedAtEpochMs = null;
        clearRunStart = false;
        _resetLocalRoundStateForSync(control.ts);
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
        if (control.roundHistory != null &&
            control.roundHistory!.length >= nextRoundHistory.length) {
          nextRoundHistory = control.roundHistory!;
        }
        nextHidingStation = null;
        clearHidingStation = true;
        final synced = _hidingTimerForStartEvent(control);
        if (synced != null) {
          syncedHidingTimer = synced;
          if (synced.remainingSeconds <= 0) {
            nextPhase = GamePhase.selectingZone;
            final totalSecs = _activeGame.effectiveHidingPeriodMinutes * 60;
            final endsAt =
                control.hidingEndsAtEpochMs ?? (control.ts + totalSecs * 1000);
            nextRunElapsedSeconds = 0;
            nextRunTimerRunning = true;
            nextRunLastStartedAtEpochMs = control.roundStartedAtEpochMs ?? endsAt;
            clearRunStart = false;
          } else {
            nextRunElapsedSeconds = 0;
            nextRunTimerRunning = false;
            nextRunLastStartedAtEpochMs = null;
            clearRunStart = true;
          }
        } else if (control.phase == GamePhase.selectingZone ||
            control.phase == GamePhase.playing) {
          nextRunElapsedSeconds = 0;
          nextRunTimerRunning = true;
          nextRunLastStartedAtEpochMs =
              control.roundStartedAtEpochMs ?? control.ts;
          clearRunStart = false;
        }
      } else if (control.action == 'hiding_timer_aborted') {
        // Never overwrite teams/roles when skipping the hiding countdown.
        nextPhase = GamePhase.selectingZone;
        nextRoundNumber = control.roundNumber;
        nextSetupComplete = true;
        if (control.roundHistory != null &&
            control.roundHistory!.length >= nextRoundHistory.length) {
          nextRoundHistory = control.roundHistory!;
        }
        final totalSecs = _activeGame.effectiveHidingPeriodMinutes * 60;
        syncedHidingTimer = CountdownTimerState(
          totalSeconds: totalSecs,
          remainingSeconds: 0,
          isRunning: false,
        );
        nextRunElapsedSeconds = 0;
        nextRunTimerRunning = true;
        nextRunLastStartedAtEpochMs =
            control.roundStartedAtEpochMs ?? control.ts;
        clearRunStart = false;
      } else if (control.action == 'zone_selected') {
        // Never overwrite teams/roles when the Hiding Zone is confirmed.
        nextPhase = GamePhase.playing;
        nextRoundNumber = control.roundNumber;
        nextSetupComplete = true;
        if (control.roundHistory != null &&
            control.roundHistory!.length >= nextRoundHistory.length) {
          nextRoundHistory = control.roundHistory!;
        }
        final alreadyRunning =
            nextRunTimerRunning ?? _activeGame.runTimerRunning;
        if (!alreadyRunning) {
          nextRunElapsedSeconds = 0;
          nextRunTimerRunning = true;
          nextRunLastStartedAtEpochMs =
              control.roundStartedAtEpochMs ?? control.ts;
          clearRunStart = false;
        } else if (control.roundStartedAtEpochMs != null &&
            nextRunLastStartedAtEpochMs == null &&
            _activeGame.runLastStartedAtEpochMs == null) {
          nextRunLastStartedAtEpochMs = control.roundStartedAtEpochMs;
        }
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
        _notifyIncomingCurseCards(incomingCards, role: nextRole);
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
        undoQuestionHistory: roundWasReset ? const [] : null,
        redoQuestionHistory: roundWasReset ? const [] : null,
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
        runElapsedSeconds: roundWasReset ? 0 : nextRunElapsedSeconds,
        runTimerRunning: roundWasReset ? false : nextRunTimerRunning,
        runLastStartedAtEpochMs:
            roundWasReset ? null : nextRunLastStartedAtEpochMs,
        clearRunStart: roundWasReset || clearRunStart,
        roundHistory: nextRoundHistory,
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
    if (questionsChanged ||
        syncedHidingTimer != null ||
        nextRunTimerRunning == true) {
      _syncTicker();
    }
    _syncBackgroundLocationTracking();
    await _resolveAwaitingGpsQuestionsIfPossible();
  }

  void _resetLocalRoundStateForSync(int controlTs) {
    _lastPublishedPresenceSignature = null;
    if (controlTs > _lastSyncedQuestionsUpdatedAtMs) {
      _lastSyncedQuestionsUpdatedAtMs = controlTs;
    }
    _hiderPreviewPendingQuestionIds.clear();
    _pendingClearedCurseAlerts.clear();
    _pendingSeekerCurseAlerts.clear();
    _notifiedSeekerCurseIds.clear();
    _pendingSeekerAnswerAlerts.clear();
    _pendingHiderAnswerAlerts.clear();
  }

  CountdownTimerState? _hidingTimerForStartEvent(LobbyControlEvent control) {
    if (control.phase != GamePhase.hiding) return null;
    final totalSecs = _activeGame.effectiveHidingPeriodMinutes * 60;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final endsAt =
        control.hidingEndsAtEpochMs ?? (control.ts + totalSecs * 1000);
    final remSecs = ((endsAt - nowMs) / 1000).ceil().clamp(0, totalSecs);
    return CountdownTimerState(
      totalSeconds: totalSecs,
      remainingSeconds: remSecs,
      isRunning: remSecs > 0,
      lastStartedAtEpochMs: remSecs > 0 ? nowMs : null,
    );
  }

  void _notifyIncomingCurseCards(
    List<HiderCard> incomingCards, {
    required PlayerRole role,
  }) {
    if (role == PlayerRole.hider) {
      for (final card in incomingCards) {
        if (card.type == DeckCardType.curse &&
            card.isPlayed &&
            card.clearedByRole == PlayerRole.seeker.name &&
            !_acknowledgedClearedCurseIds.contains(card.id) &&
            !_pendingClearedCurseAlerts.any((a) => a.id == card.id)) {
          _pendingClearedCurseAlerts.add(card);
        }
      }
      return;
    }
    if (role != PlayerRole.seeker) return;

    final prevActiveCurseIds = _activeGame.cards
        .where((c) => c.type == DeckCardType.curse && !c.isPlayed)
        .map((c) => c.id)
        .toSet();
    for (final card in incomingCards) {
      if (card.type != DeckCardType.curse ||
          card.isPlayed ||
          prevActiveCurseIds.contains(card.id) ||
          _notifiedSeekerCurseIds.contains(card.id)) {
        continue;
      }
      _notifiedSeekerCurseIds.add(card.id);
      if (!_pendingSeekerCurseAlerts.any((a) => a.id == card.id)) {
        _pendingSeekerCurseAlerts.add(card);
      }
      final body = card.description.trim().isNotEmpty
          ? card.description.trim()
          : 'The Hider played a curse! Check the Curses tab.';
      unawaited(
        _notificationService.showPush(
          id: GameController.curseReceivedNotificationId(card.id),
          title: 'Curse Played: ${card.name}',
          body: body,
          ongoing: false,
          autoCancel: false,
          payload: 'curse:${card.id}',
        ),
      );
    }
  }

  @override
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
      roundHistory: poll.controlEvent?.roundHistory ?? _activeGame.roundHistory,
    );
    await _updateActiveGame(merged, recompute: true);
    _syncLobbyTicker();
    notifyListeners();
    return GameImportResult.success([merged]);
  }
}
