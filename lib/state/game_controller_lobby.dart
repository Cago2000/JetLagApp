part of 'game_controller.dart';

mixin _GameControllerLobby on _GameControllerBase {
  // ---------------------------------------------------------------------------
  // Lobby (2-Group GPS Tracking & Auto-Answer)
  // ---------------------------------------------------------------------------

  @override
  void _resetLobbySyncStateForNewSession() {
    _lastPollUnixSeconds = null;
    _appliedControlEventIds.clear();
    _lastAppliedControlTs = 0;
    _leftPlayersAtMs.clear();
    _lastSyncedQuestionsUpdatedAtMs = 0;
    _appliedQuestionsBatchIds.clear();
    _hasPendingQuestionsPublish = false;
    _questionsPublishResyncNeeded = false;
    _questionsRetryTimer?.cancel();
    _awaitingInitialLobbyQuestionPull = false;
    _lastSyncedCardsUpdatedAtMs = 0;
    _appliedCardsBatchIds.clear();
    _hasPendingCardsPublish = false;
    _cardsPublishResyncNeeded = false;
    _cardsRetryTimer?.cancel();
    _pendingControlEvent = null;
    _firebaseResyncPending = false;
    _firebaseReconnectAttempt = 0;
    _lastPublishedPresenceSignature = null;
    _hasPendingSetupPublish = false;
    _hasPendingPresencePublish = false;
  }

  static int _questionProgressionRank(TrackedQuestion q) {
    if (q.isVetoed || q.isRandomizedReplaced) return 4;
    if (q.isAnswerRevealed) return 3;
    if (q.isHeldForMissingGps) return 2;
    if (!q.isAwaitingHiderGps) return 1;
    return 0;
  }

  /// Merges an incoming remote questions list into [local] when a local
  /// outbound publish is still pending, preserving monotonic remote resolutions
  /// (veto, randomize + replacement, early answer) without resurrecting locally
  /// deleted questions. Returns `null` when nothing in [local] changed.
  static List<TrackedQuestion>? _mergeConcurrentQuestions(
    List<TrackedQuestion> local,
    List<TrackedQuestion> remote,
  ) {
    final remoteById = {for (final q in remote) q.id: q};
    final localIds = {for (final q in local) q.id};
    var changed = false;
    final merged = <TrackedQuestion>[];
    var sawRemoteRandomize = false;

    for (final lq in local) {
      final rq = remoteById[lq.id];
      if (rq != null &&
          _questionProgressionRank(rq) > _questionProgressionRank(lq)) {
        merged.add(rq);
        changed = true;
        if (rq.isRandomizedReplaced && !lq.isRandomizedReplaced) {
          sawRemoteRandomize = true;
        }
      } else {
        merged.add(lq);
      }
    }

    if (sawRemoteRandomize) {
      for (final rq in remote) {
        if (rq.isRandomizedReplacement && !localIds.contains(rq.id)) {
          merged.add(rq);
          changed = true;
        }
      }
    }
    return changed ? merged : null;
  }

  /// Merges an incoming remote cards list into [local] during a concurrent
  /// pending publish so a Seeker clearing curse C1 and a Hider playing curse C2
  /// simultaneously preserve both mutations. Returns `null` when unchanged.
  static List<HiderCard>? _mergeConcurrentCards(
    List<HiderCard> local,
    List<HiderCard> remote,
  ) {
    final remoteById = {for (final c in remote) c.id: c};
    final localIds = {for (final c in local) c.id};
    var changed = false;
    final merged = <HiderCard>[];

    for (final lc in local) {
      final rc = remoteById[lc.id];
      if (rc != null &&
          lc.type == DeckCardType.curse &&
          !lc.isPlayed &&
          rc.isPlayed) {
        merged.add(rc);
        changed = true;
      } else {
        merged.add(lc);
      }
    }

    for (final rc in remote) {
      if (rc.type == DeckCardType.curse &&
          !rc.isPlayed &&
          !localIds.contains(rc.id)) {
        merged.add(rc);
        changed = true;
      }
    }
    return changed ? merged : null;
  }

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
    final rawNowMs = DateTime.now().millisecondsSinceEpoch;
    final roomCode = LobbySyncService.normalizeRoomCode(lobby.roomCode);
    final leftMinMs = (_lastLeftAtMsByRoom[roomCode] ?? 0) + 1;
    final controlMinMs = _lastAppliedControlTs > 0 ? _lastAppliedControlTs + 1 : 0;
    final minJoinMs = leftMinMs >= controlMinMs ? leftMinMs : controlMinMs;
    final nowMs = rawNowMs >= minJoinMs ? rawNowMs : minJoinMs;
    final existingIdx = lobby.players.indexWhere((p) => p.id == id);
    final existing = existingIdx >= 0 ? lobby.players[existingIdx] : null;
    final existingJoined = existing?.joinedAtEpochMs ?? 0;
    final joinedAtMs = existingJoined > 0 ? existingJoined : nowMs;
    final hasGps = (gpsSharingEnabled && currentLocation != null) ||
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
      joinedAtEpochMs: joinedAtMs,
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

  /// Ensures exactly one active player holds host status: honors [preferredHostId]
  /// when present, resolves any split-brain ties deterministically, and otherwise
  /// promotes the player who has been in the lobby the longest (or the first
  /// player joining an empty lobby).
  GameLobbyState _reconcileLobbyHost(
    GameLobbyState lobby, {
    String? preferredHostId,
  }) {
    if (!lobby.enabled || lobby.players.isEmpty) return lobby;
    final validPlayers = lobby.players.where((p) => p.id.isNotEmpty).toList();
    if (validPlayers.isEmpty) return lobby;

    LobbyPlayer? chosenHost;
    if (preferredHostId != null && preferredHostId.isNotEmpty) {
      chosenHost =
          validPlayers.where((p) => p.id == preferredHostId).firstOrNull;
    }
    if (chosenHost == null) {
      final existingHosts = validPlayers.where((p) => p.isHost).toList();
      if (existingHosts.length == 1) {
        chosenHost = existingHosts.first;
      } else if (existingHosts.length > 1) {
        chosenHost = GameLobbyState.electHostPlayer(existingHosts);
      } else {
        chosenHost = GameLobbyState.electHostPlayer(validPlayers);
      }
    }
    if (chosenHost == null) return lobby;

    final targetHostId = chosenHost.id;
    final nextIsHost = targetHostId == localPlayerId;
    var playersChanged = false;
    final updatedPlayers = <LobbyPlayer>[];
    for (final p in lobby.players) {
      final shouldBeHost = p.id == targetHostId;
      if (p.isHost != shouldBeHost) {
        playersChanged = true;
        updatedPlayers.add(p.copyWith(isHost: shouldBeHost));
      } else {
        updatedPlayers.add(p);
      }
    }
    if (!playersChanged && nextIsHost == lobby.isHost) return lobby;
    return lobby.copyWith(
      isHost: nextIsHost,
      players: playersChanged ? updatedPlayers : null,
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
      final leftAt = _leftPlayersAtMs[p.id] ?? 0;
      if (leftAt > 0) {
        if (p.updatedAtEpochMs <= leftAt) continue;
        _leftPlayersAtMs.remove(p.id);
      }
      final idx = result.indexWhere((existing) => existing.id == p.id);
      if (idx >= 0) {
        if (p.updatedAtEpochMs >= result[idx].updatedAtEpochMs) {
          final currentJoined = result[idx].joinedAtEpochMs;
          final nextJoined = currentJoined <= 0
              ? p.joinedAtEpochMs
              : (p.joinedAtEpochMs > currentJoined
                  ? p.joinedAtEpochMs
                  : currentJoined);
          result[idx] = p.copyWith(joinedAtEpochMs: nextJoined);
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
    if (!l.enabled ||
        !l.liveSyncEnabled ||
        l.roomCode.trim().isEmpty ||
        l.relayBaseUrl.trim().isEmpty) {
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

    final sig = _presenceSignature(syncedLobby, self);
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
    final res = await publishGameSetupToLobby(manual: true);
    if (res.isSuccess && !_isDisposed) {
      await publishLobbyPresence(force: true);
    }
    return res;
  }

  /// Normalizes a user-entered Firebase RTDB / relay base URL cleanly.
  static String normalizeRelayUrlInput(String rawUrl) =>
      LobbySyncService.normalizeRelayUrl(rawUrl);

  /// Validates a normalized or raw Firebase RTDB / sync relay URL.
  /// Empty strings are considered valid (representing an unset/local URL).
  static bool isValidRelayUrlInput(String rawUrl) =>
      LobbySyncService.isValidRelayUrl(rawUrl);

  /// Host updates the active lobby's Firebase Database URL before Round 1 starts.
  ///
  /// Only affects the current lobby (never overwrites the user's default URL in
  /// Settings) and republishes the lobby setup & presence to the new database.
  Future<LobbyPublishResult> changeHostRelayBaseUrl(String rawUrl) async {
    if (!_activeGame.lobby.isHost) {
      return const LobbyPublishResult.failure(
        'Only the Host can change the lobby Firebase URL.',
      );
    }
    if (hasFirstRoundStarted) {
      return const LobbyPublishResult.failure(
        'Firebase URL cannot be changed after Round 1 has started.',
      );
    }
    if (!isValidRelayUrlInput(rawUrl)) {
      return const LobbyPublishResult.failure(
        'Enter a valid https:// Firebase Database URL.',
      );
    }
    final cleaned = normalizeRelayUrlInput(rawUrl);
    if (cleaned == _activeGame.lobby.relayBaseUrl.trim()) {
      return const LobbyPublishResult.success();
    }

    _lastPollUnixSeconds = null;
    _lastPublishedPresenceSignature = null;
    _hasPendingSetupPublish = cleaned.isNotEmpty;
    _hasPendingPresencePublish = cleaned.isNotEmpty;
    await updateLobbyConfig(
      enabled: true,
      isHost: true,
      relayBaseUrl: cleaned,
      liveSyncEnabled: cleaned.isNotEmpty,
    );
    if (cleaned.isEmpty) {
      return const LobbyPublishResult.success();
    }
    final res = await publishGameSetupToLobby(manual: true);
    if (res.isSuccess && !_isDisposed) {
      await publishLobbyPresence(force: true);
    }
    return res;
  }

  /// Persists the user's default player name in Settings so hosting or joining
  /// lobbies autofills to it without overwriting locked or active rounds.
  Future<void> setDefaultPlayerName(String rawName) async {
    final trimmed = rawName.trim();
    final cleaned = trimmed.length > 32 ? trimmed.substring(0, 32) : trimmed;
    if (cleaned == _defaultPlayerName) return;
    final previous = _defaultPlayerName;
    _defaultPlayerName = cleaned;
    await _storage.saveDefaultPlayerName(cleaned);
    final nextSlotName = _initialLobbyPlayerName;
    bool shouldUpdateSlot(JetLagGame g) =>
        g.phase == GamePhase.setup &&
        !g.isSetupComplete &&
        (_GameControllerBase._isPlaceholderPlayerName(g.lobby.playerName) ||
            (previous.isNotEmpty && g.lobby.playerName.trim() == previous));
    _games = _games.map((g) {
      if (shouldUpdateSlot(g)) {
        return g.copyWith(
          lobby: g.lobby.copyWith(playerName: nextSlotName),
        );
      }
      return g;
    }).toList();
    if (shouldUpdateSlot(_activeGame)) {
      await _updateActiveGame(
        _activeGame.copyWith(
          lobby: _activeGame.lobby.copyWith(playerName: nextSlotName),
        ),
        recompute: false,
      );
    } else {
      await _persist();
    }
    notifyListeners();
  }

  /// Persists the user's default Firebase Database URL in Settings so newly
  /// created lobbies autofill to it. Never overwrites already-opened, joined,
  /// or in-progress lobbies.
  Future<void> setDefaultRelayBaseUrl(String rawUrl) async {
    final cleaned = normalizeRelayUrlInput(rawUrl);
    final effective =
        cleaned.isEmpty ? GameLobbyState.defaultRelayBaseUrl : cleaned;
    _defaultRelayBaseUrl = effective;
    await _storage.saveDefaultRelayUrl(
      effective == GameLobbyState.defaultRelayBaseUrl ? '' : effective,
    );
    _games = _games.map((g) {
      if (g.phase == GamePhase.setup && !g.isSetupComplete) {
        return g.copyWith(
          lobby: g.lobby.copyWith(relayBaseUrl: effective),
        );
      }
      return g;
    }).toList();
    if (_activeGame.phase == GamePhase.setup && !_activeGame.isSetupComplete) {
      await _updateActiveGame(
        _activeGame.copyWith(
          lobby: _activeGame.lobby.copyWith(relayBaseUrl: effective),
        ),
        recompute: false,
      );
      _syncLobbyTicker();
    } else {
      await _persist();
    }
    notifyListeners();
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
    final activeRelay = _activeGame.lobby.relayBaseUrl.trim();
    final effectiveRelay =
        (activeRelay.isEmpty || activeRelay == GameLobbyState.defaultRelayBaseUrl) &&
                _defaultRelayBaseUrl.trim().isNotEmpty
            ? _defaultRelayBaseUrl
            : null;
    final resolvedRelay = effectiveRelay ?? activeRelay;
    if (publishSetup && resolvedRelay.isEmpty) {
      return const LobbyPublishResult.failure(
        'Set your Firebase Realtime Database URL in Settings first.',
      );
    }
    await updateLobbyConfig(
      enabled: true,
      isHost: true,
      roomCode: code,
      playerName: _resolvedDefaultPlayerName(_activeGame.lobby.playerName),
      relayBaseUrl: effectiveRelay,
      liveSyncEnabled: true,
    );
    if (!publishSetup) {
      return const LobbyPublishResult.success();
    }
    final res = await publishGameSetupToLobby(manual: true);
    if (res.isSuccess && !_isDisposed) {
      await publishLobbyPresence(force: true);
    }
    return res;
  }

  Future<GameImportResult> joinLobbyAndPullSetup(
    String roomCode, {
    String? playerName,
    PlayerRole? role,
    String? relayBaseUrl,
  }) async {
    final clean = LobbySyncService.normalizeRoomCode(roomCode);
    if (clean.isEmpty) {
      return const GameImportResult.failure('Enter the host room code first.');
    }
    final explicitRelay = relayBaseUrl != null && relayBaseUrl.trim().isNotEmpty
        ? normalizeRelayUrlInput(relayBaseUrl)
        : '';
    final activeRelay = normalizeRelayUrlInput(_activeGame.lobby.relayBaseUrl);
    final effectiveRelay = explicitRelay.isNotEmpty
        ? explicitRelay
        : ((activeRelay.isEmpty ||
                    activeRelay == GameLobbyState.defaultRelayBaseUrl) &&
                _defaultRelayBaseUrl.trim().isNotEmpty
            ? _defaultRelayBaseUrl
            : null);
    final resolvedRelay = effectiveRelay ?? activeRelay;
    if (resolvedRelay.isEmpty) {
      return const GameImportResult.failure(
        'Set your Firebase Realtime Database URL in Settings or use a host invite link.',
      );
    }
    if (role != null && role != _activeGame.role) {
      await _updateActiveGame(_activeGame.copyWith(role: role));
    }
    if (_activeGame.phase == GamePhase.setup) {
      _resetLobbySyncStateForNewSession();
      await _updateActiveGame(
        _activeGame.copyWith(
          lobby: _activeGame.lobby.copyWith(
            localPlayerId: _lobbyClientId,
            players: const <LobbyPlayer>[],
          ),
        ),
      );
    }
    await updateLobbyConfig(
      enabled: true,
      isHost: false,
      roomCode: clean,
      playerName: playerName,
      relayBaseUrl: effectiveRelay,
      liveSyncEnabled: true,
    );
    final res = await pullGameSetupFromLobby();
    if (res.isSuccess && !_isDisposed) {
      await publishLobbyPresence(force: true);
    }
    return res;
  }

  /// Returns `true` when [rawInput] resolves to the lobby room this device
  /// is currently joined to as a non-host player.
  bool isSameJoinedLobbyRoom(String rawInput) {
    final parsed = LobbyInvite.tryParseString(rawInput);
    final cleanCode =
        LobbySyncService.normalizeRoomCode(parsed?.roomCode ?? rawInput);
    final currentCode =
        LobbySyncService.normalizeRoomCode(_activeGame.lobby.roomCode);
    return _activeGame.lobby.enabled &&
        !_activeGame.lobby.isHost &&
        _activeGame.phase != GamePhase.setup &&
        cleanCode.isNotEmpty &&
        cleanCode == currentCode;
  }

  /// Joins a room from a raw room code or invite link string.
  ///
  /// When already connected as a non-host to that exact room, pulls & resyncs
  /// setup/state in place without aborting or creating a temporary game.
  /// When switching from another running game, keeps the previous game
  /// stashed on disk until the new room pull succeeds.
  Future<GameImportResult> joinLobbyFromCode(
    String rawInput, {
    String? relayBaseUrl,
    String? playerName,
    PlayerRole? role,
  }) async {
    final parsed = LobbyInvite.tryParseString(rawInput);
    final cleanCode =
        LobbySyncService.normalizeRoomCode(parsed?.roomCode ?? rawInput);
    final rawEffectiveRelay = relayBaseUrl ?? parsed?.relayBaseUrl;
    final effectiveRelay =
        rawEffectiveRelay != null && rawEffectiveRelay.trim().isNotEmpty
            ? normalizeRelayUrlInput(rawEffectiveRelay)
            : null;
    if (isSameJoinedLobbyRoom(cleanCode)) {
      if (effectiveRelay != null && effectiveRelay.isNotEmpty) {
        await updateLobbyConfig(relayBaseUrl: effectiveRelay);
      }
      return joinLobbyAndPullSetup(
        cleanCode,
        playerName: playerName,
        role: role,
        relayBaseUrl: effectiveRelay,
      );
    }

    _lobbySessionEpoch++;
    final hadRunningGame = isSetupLocked || phase != GamePhase.setup;
    final previousGameId = hadRunningGame ? _activeGame.id : null;
    String? tempGameId;
    if (hadRunningGame && cleanCode.isNotEmpty) {
      _stashedRunningGameId = previousGameId;
      final cleanName = playerName?.trim();
      final effectiveName = (cleanName != null && cleanName.isNotEmpty)
          ? cleanName
          : (_defaultPlayerName.isNotEmpty
              ? _defaultPlayerName
              : _activeGame.lobby.playerName);
      final temp = JetLagGame.createDefault(
        id: _uuid.v4(),
        name: 'Joined Hide & Seek Game',
        size: _activeGame.size,
      ).copyWith(
        role: role ?? _activeGame.role,
        lobby: GameLobbyState(
          enabled: true,
          isHost: false,
          playerName: effectiveName,
          relayBaseUrl: effectiveRelay?.trim().isNotEmpty == true
              ? LobbySyncService.normalizeRelayUrl(effectiveRelay!)
              : _defaultRelayBaseUrl,
        ),
      );
      tempGameId = temp.id;
      _draftJoinGameId = tempGameId;
      _games = [temp, ..._games];
      _activeGame = temp;
      clearQuestionDrafts();
      _recomputeRegion();
      _syncTicker();
      _syncLobbyTicker();
      notifyListeners();
    } else {
      final cleanName = playerName?.trim();
      final effectiveName = (cleanName != null && cleanName.isNotEmpty)
          ? cleanName
          : _resolvedDefaultPlayerName(_activeGame.lobby.playerName);
      await updateLobbyConfig(
        enabled: true,
        isHost: false,
        playerName: effectiveName,
        relayBaseUrl: effectiveRelay,
      );
    }

    final res = await joinLobbyAndPullSetup(
      cleanCode,
      playerName: playerName,
      role: role,
      relayBaseUrl: effectiveRelay,
    );
    if (_isDisposed) return res;
    if (res.isSuccess) {
      if (tempGameId != null) {
        _stashedRunningGameId = null;
        _draftJoinGameId = null;
        await _persist();
      }
      return res;
    }

    if (previousGameId != null && tempGameId != null) {
      _stashedRunningGameId = null;
      _draftJoinGameId = null;
      _games = _games.where((g) => g.id != tempGameId).toList();
      final restored = _games.where((g) => g.id == previousGameId).firstOrNull;
      if (restored != null) {
        _activeGame = restored;
      }
      clearQuestionDrafts();
      _recomputeRegion();
      _syncTicker();
      _syncLobbyTicker();
      _reconcilePendingQuestionNotifications(restoreMissingForHider: true);
      await _persist();
      notifyListeners();
    }
    return res;
  }

  /// Joins the lobby from a scanned/opened invite link. If a game is already
  /// running, the join happens in a temporary game so the running game
  /// is restored untouched when the join fails.
  ///
  /// Uses the invite's host lobby Firebase URL directly without modifying the
  /// joiner's own default Firebase URL in Settings.
  Future<GameImportResult> joinLobbyFromInvite(LobbyInvite invite) =>
      joinLobbyFromCode(
        invite.roomCode,
        relayBaseUrl: invite.relayBaseUrl,
      );

  bool _isActiveLobbyGame(JetLagGame g) =>
      g.lobby.enabled &&
      g.lobby.liveSyncEnabled &&
      LobbySyncService.normalizeRoomCode(g.lobby.roomCode).isNotEmpty &&
      g.phase != GamePhase.setup &&
      g.phase != GamePhase.gameOver;

  /// All active live lobbies stored on this device, ordered newest first so
  /// index 0 is the most recently updated lobby.
  @override
  List<JetLagGame> get activeLobbyGames {
    final active = _games.where(_isActiveLobbyGame).toList()
      ..sort((a, b) {
        final cmp = b.updatedAt.compareTo(a.updatedAt);
        if (cmp != 0) return cmp;
        if (a.id == _activeGame.id) return -1;
        if (b.id == _activeGame.id) return 1;
        return 0;
      });
    return List.unmodifiable(active);
  }

  /// The game offered by the Main Menu Resume card: the current game when
  /// active, otherwise the most recent active lobby stored on this device.
  JetLagGame? get resumableGame {
    if (_activeGame.phase != GamePhase.setup &&
        _activeGame.phase != GamePhase.gameOver) {
      return _activeGame;
    }
    return activeLobbyGames.firstOrNull;
  }

  /// Activates [resumableGame] (for instance when returning to the most recent
  /// saved active lobby while [_activeGame] holds an unstarted setup slot).
  Future<void> activateResumableGame() async {
    final target = resumableGame;
    if (target == null || target.id == _activeGame.id) return;
    final prevId = _activeGame.id;
    final dropPlaceholder = _activeGame.phase == GamePhase.setup &&
        !_activeGame.isSetupComplete &&
        !_activeGame.lobby.enabled &&
        _activeGame.questions.isEmpty;
    _stashedRunningGameId = null;
    _draftHostGameId = null;
    _draftJoinGameId = null;
    _resetLobbySyncStateForNewSession();
    _activeGame = target;
    if (dropPlaceholder) {
      _games = _games.where((g) => g.id != prevId).toList();
    }
    _recomputeRegion();
    _syncTicker();
    _syncLobbyTicker();
    _reconcilePendingQuestionNotifications(restoreMissingForHider: true);
    await _persist();
    notifyListeners();
  }

  Future<void> _publishLeaveForGame(JetLagGame target) async {
    final l = target.lobby;
    final roomCode = LobbySyncService.normalizeRoomCode(l.roomCode);
    final wasLive = l.enabled &&
        l.liveSyncEnabled &&
        roomCode.isNotEmpty &&
        l.relayBaseUrl.trim().isNotEmpty;
    final myId = l.localPlayerId.trim().isNotEmpty
        ? l.localPlayerId
        : _lobbyClientId;
    final nowMs = _nextMonotonicControlTs();
    final remainingPlayers = l.players
        .where((p) => p.id.isNotEmpty && p.id != myId)
        .toList();
    final nextHost = l.isHost
        ? GameLobbyState.electHostPlayer(remainingPlayers)
        : null;
    if (roomCode.isNotEmpty) {
      _lastLeftAtMsByRoom[roomCode] = nowMs;
    }
    if (!wasLive) return;
    await Future.wait([
      _lobbySyncService.removePlayerPresence(
        roomCode: roomCode,
        playerId: myId,
        relayBaseUrl: l.relayBaseUrl,
      ),
      _lobbySyncService.publishGameControl(
        roomCode: roomCode,
        relayBaseUrl: l.relayBaseUrl,
        event: LobbyControlEvent(
          action: 'player_left',
          phase: target.phase,
          roundNumber: target.roundNumber,
          ts: nowMs,
          eventId: _uuid.v4(),
          senderId: myId,
          leftPlayerId: myId,
          newHostId: nextHost?.id,
        ),
      ),
    ]).timeout(
      const Duration(seconds: 2),
      onTimeout: () => const <LobbyPublishResult>[],
    );
    await _lobbySyncService
        .removeRoomMembership(
          roomCode: roomCode,
          relayBaseUrl: l.relayBaseUrl,
        )
        .timeout(
          const Duration(seconds: 2),
          onTimeout: () => const LobbyPublishResult.success(),
        );
  }

  /// Verifies all Firebase-backed active lobbies cached on this device against
  /// Firebase Realtime Database and prunes any rooms that were deleted remotely
  /// (for instance via Firebase Console, room eviction, or host End Game).
  ///
  /// Never removes lobbies when offline or when a request fails; only removes
  /// lobbies Firebase affirmatively confirms no longer exist, and never writes
  /// `player_left` back into deleted rooms.
  Future<int> syncActiveLobbiesWithFirebase() {
    final existing = _inFlightActiveLobbiesSync;
    if (existing != null) return existing;
    final future = _performSyncActiveLobbiesWithFirebase();
    _inFlightActiveLobbiesSync = future;
    future.whenComplete(() {
      if (identical(_inFlightActiveLobbiesSync, future)) {
        _inFlightActiveLobbiesSync = null;
      }
    });
    return future;
  }

  Future<int> _performSyncActiveLobbiesWithFirebase() async {
    final candidates = activeLobbyGames.where((g) {
      final l = g.lobby;
      return l.liveSyncEnabled &&
          LobbySyncService.normalizeRoomCode(l.roomCode).isNotEmpty &&
          LobbySyncService.isFirebaseUrl(l.relayBaseUrl);
    }).toList();
    if (candidates.isEmpty) return 0;

    _isSyncingActiveLobbies = true;
    notifyListeners();
    try {
      final results = await Future.wait(
        candidates.map(
          (g) => _lobbySyncService
              .checkFirebaseRoomExists(
                roomCode: g.lobby.roomCode,
                relayBaseUrl: g.lobby.relayBaseUrl,
              )
              .then((exists) => (gameId: g.id, exists: exists)),
        ),
      );
      if (_isDisposed) return 0;

      final deletedIds = <String>{
        for (final r in results)
          if (r.exists == false) r.gameId,
      };
      if (deletedIds.isEmpty) return 0;

      // Only remove games that are still present in _games.
      final actualDeletedIds = <String>{
        for (final g in _games)
          if (deletedIds.contains(g.id)) g.id,
      };
      if (actualDeletedIds.isEmpty) return 0;

      if (actualDeletedIds.contains(_activeGame.id)) {
        _lobbySessionEpoch++;
        final leavingGame = _activeGame;
        await _stopBackgroundLocationTracking();
        _resetLobbySyncStateForNewSession();
        _hasPendingSetupPublish = false;
        _hasPendingPresencePublish = false;
        _hiderPreviewPendingQuestionIds.clear();
        for (final c in _activeGame.activeCurses) {
          if (c.hasTimer) {
            unawaited(
              _notificationService.cancel(
                GameController.curseReceivedNotificationId(c.id),
              ),
            );
          }
        }
        _pendingClearedCurseAlerts.clear();
        _pendingExpiredCurseAlerts.clear();
        _pendingSeekerCurseAlerts.clear();
        _pendingSeekerAnswerAlerts.clear();
        _pendingHiderAnswerAlerts.clear();
        _pendingSeekerVetoAlerts.clear();
        _notifiedSeekerVetoIds.clear();
        _dismissedVetoPopupIds.clear();
        _pendingSeekerRandomizedAlerts.clear();
        _notifiedSeekerRandomizedIds.clear();
        _pendingEndgameAlerts.clear();
        _showEndgameAreaMarking = true;
        _armedPushActionByQuestion.clear();
        for (final id in _activePendingNotificationIds.keys.toList()) {
          _cancelPendingQuestionNotification(id);
        }
        unawaited(_notificationService.cancelAll());
        unawaited(BackgroundLobbyService.stop());

        final clean = JetLagGame.createDefault(
          id: _uuid.v4(),
          name: 'Game 1',
          size: leavingGame.size,
          customHidingPeriodMinutes: leavingGame.customHidingPeriodMinutes,
          customHidingZoneRadiusMeters:
              leavingGame.customHidingZoneRadiusMeters,
        ).copyWith(
          lobby: GameLobbyState(
          relayBaseUrl: _defaultRelayBaseUrl,
          playerName: _initialLobbyPlayerName,
        ),
        );
        _stashedRunningGameId = null;
        _draftHostGameId = null;
        _draftJoinGameId = null;
        _games = [
          clean,
          for (final g in _games)
            if (!actualDeletedIds.contains(g.id)) g,
        ];
        _activeGame = clean;
        clearQuestionDrafts();
        _recomputeRegion();
        _lastForegroundSyncSignature = null;
        _syncTicker();
        _syncLobbyTicker();
      } else {
        _games =
            _games.where((g) => !actualDeletedIds.contains(g.id)).toList();
        if (_stashedRunningGameId != null &&
            actualDeletedIds.contains(_stashedRunningGameId)) {
          _stashedRunningGameId = null;
        }
        _syncLobbyTicker();
        if (!_shouldRunBackgroundLocationTracking) {
          await _stopBackgroundLocationTracking();
        }
      }
      if (_isDisposed) return actualDeletedIds.length;
      await _persist();
      return actualDeletedIds.length;
    } finally {
      _isSyncingActiveLobbies = false;
      if (!_isDisposed) {
        notifyListeners();
      }
    }
  }

  /// Leaves any active lobby stored on this device by its [gameId].
  /// If [gameId] is the currently open game, delegates to [leaveLobby];
  /// otherwise notifies the room (removing presence and transferring host if
  /// needed) and removes the lobby from saved local games.
  Future<void> leaveLobbyByGameId(String gameId) async {
    if (gameId == _activeGame.id) {
      await leaveLobby();
      return;
    }
    final target = _games.where((g) => g.id == gameId).firstOrNull;
    if (target == null) return;
    await _publishLeaveForGame(target);
    _games = _games.where((g) => g.id != gameId).toList();
    if (_stashedRunningGameId == gameId) {
      _stashedRunningGameId = null;
    }
    _syncLobbyTicker();
    if (!_shouldRunBackgroundLocationTracking) {
      await _stopBackgroundLocationTracking();
    }
    await _persist();
    notifyListeners();
  }

  /// Leaves the current joined/hosted lobby cleanly for this device, removing
  /// local presence from Firebase, stopping background sync/GPS, and returning
  /// to a clean unconfigured home state without affecting other players' game.
  Future<void> leaveLobby() async {
    _lobbySessionEpoch++;
    final leavingGame = _activeGame;
    final leftGameId = leavingGame.id;

    await _stopBackgroundLocationTracking();
    _resetLobbySyncStateForNewSession();
    _hasPendingSetupPublish = false;
    _hasPendingPresencePublish = false;
    _hiderPreviewPendingQuestionIds.clear();
    for (final c in _activeGame.activeCurses) {
      if (c.hasTimer) {
        unawaited(
          _notificationService.cancel(
            GameController.curseReceivedNotificationId(c.id),
          ),
        );
      }
    }
    _pendingClearedCurseAlerts.clear();
    _pendingExpiredCurseAlerts.clear();
    _pendingSeekerCurseAlerts.clear();
    _pendingSeekerAnswerAlerts.clear();
    _pendingHiderAnswerAlerts.clear();
    _pendingSeekerVetoAlerts.clear();
    _notifiedSeekerVetoIds.clear();
    _dismissedVetoPopupIds.clear();
    _pendingSeekerRandomizedAlerts.clear();
    _notifiedSeekerRandomizedIds.clear();
    _pendingEndgameAlerts.clear();
    _showEndgameAreaMarking = true;
    _armedPushActionByQuestion.clear();
    for (final id in _activePendingNotificationIds.keys.toList()) {
      _cancelPendingQuestionNotification(id);
    }
    unawaited(_notificationService.cancelAll());
    final hasOtherLiveLobbies = _games.any(
      (g) =>
          g.id != leftGameId &&
          g.lobby.enabled &&
          g.lobby.liveSyncEnabled &&
          g.lobby.roomCode.trim().isNotEmpty &&
          g.lobby.relayBaseUrl.trim().isNotEmpty &&
          g.phase != GamePhase.setup &&
          g.phase != GamePhase.gameOver,
    );
    if (!hasOtherLiveLobbies) {
      unawaited(BackgroundLobbyService.stop());
    }

    await _publishLeaveForGame(leavingGame);

    final clean = JetLagGame.createDefault(
      id: _uuid.v4(),
      name: 'Game 1',
      size: leavingGame.size,
      customHidingPeriodMinutes: leavingGame.customHidingPeriodMinutes,
      customHidingZoneRadiusMeters: leavingGame.customHidingZoneRadiusMeters,
    ).copyWith(
      lobby: GameLobbyState(relayBaseUrl: _defaultRelayBaseUrl),
    );
    _stashedRunningGameId = null;
    _draftHostGameId = null;
    _draftJoinGameId = null;
    _games = [
      clean,
      for (final g in _games)
        if (g.id != leftGameId) g,
    ];
    _activeGame = clean;
    clearQuestionDrafts();
    _recomputeRegion();
    _lastForegroundSyncSignature = null;
    _syncTicker();
    _syncLobbyTicker();
    await _persist();
    notifyListeners();
  }

  /// Whether joining another lobby would abort a game that is already running.
  bool get wouldAbortGameOnJoin =>
      (isSetupLocked || phase != GamePhase.setup) && phase != GamePhase.gameOver;

  String _presenceSignature(GameLobbyState lobby, LobbyPlayer self) =>
      '${lobby.roomCode}|${self.id}|${self.name}|${self.role.name}|${self.isHost}|${self.hasGps}';

  void _markPresencePendingIfChanged(GameLobbyState nextLobby) {
    final self = nextLobby.players
        .where((p) => p.id == nextLobby.localPlayerId)
        .firstOrNull;
    if (self == null) return;
    if (nextLobby.enabled &&
        nextLobby.liveSyncEnabled &&
        nextLobby.roomCode.trim().isNotEmpty &&
        _presenceSignature(nextLobby, self) !=
            _lastPublishedPresenceSignature) {
      _hasPendingPresencePublish = true;
    }
  }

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
    final normalizedRoom = roomCode == null
        ? null
        : LobbySyncService.normalizeRoomCode(roomCode);
    final roomChanged = normalizedRoom != null &&
        normalizedRoom != _activeGame.lobby.roomCode;
    final relayChanged = relayBaseUrl != null &&
        relayBaseUrl.trim() != _activeGame.lobby.relayBaseUrl.trim();
    final rawNext = _activeGame.lobby.copyWith(
      enabled: enabled,
      isHost: isHost,
      roomCode: normalizedRoom,
      clearLastSetupSyncedAtMs: roomChanged || relayChanged,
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
    _markPresencePendingIfChanged(nextLobby);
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
    String? senderId,
    bool recordOwnPublish = true,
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
    final fixAt = _lastLocationFetchedAt ?? DateTime.now();
    final cacheKey = _publishCacheKey(lobby.roomCode, team);
    final trackInFlight = recordOwnPublish && team == _activeGame.role;
    if (trackInFlight) {
      if (_inFlightGpsPublishKeys.contains(cacheKey)) {
        return const LobbyPublishResult.success();
      }
      _inFlightGpsPublishKeys.add(cacheKey);
    }
    try {
      final res = await _lobbySyncService.publishGroupLocation(
        roomCode: lobby.roomCode,
        team: team,
        location: location,
        playerName: playerName,
        senderId: senderId ??
            (lobby.localPlayerId.trim().isNotEmpty
                ? lobby.localPlayerId
                : _lobbyClientId),
        relayBaseUrl: lobby.relayBaseUrl,
      );
      if (_isDisposed) return res;
      if (res.isSuccess) {
        if (trackInFlight) {
          _recordPublishedLocation(
            lobby.roomCode,
            team,
            location,
            fixAt: fixAt,
          );
        }
      } else if (res.isRateLimited) {
        _applyLobbyRateLimit(res.retryAfterSeconds);
        notifyListeners();
      }
      return res;
    } finally {
      if (trackInFlight) {
        _inFlightGpsPublishKeys.remove(cacheKey);
      }
    }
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
      senderId: sender == 'Mock Debug' ? 'mock_debug' : localPlayerId,
    );
    final rawNext = team == PlayerRole.seeker
        ? _activeGame.lobby.copyWith(seekerGroupGps: reading)
        : _activeGame.lobby.copyWith(hiderGroupGps: reading);
    final nextLobby = _withLocalPlayerUpserted(rawNext);
    _markPresencePendingIfChanged(nextLobby);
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
            sender == 'Mock Debug' ||
            _shouldPublishLocation(nextLobby.roomCode, team, location))) {
      unawaited(
        _publishGroupLocationWithBackoff(
          lobby: nextLobby,
          team: team,
          location: location,
          playerName: reading.updatedBy,
          senderId: reading.senderId,
          recordOwnPublish: sender != 'Mock Debug',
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

  static String _publishCacheKey(String roomCode, PlayerRole team) =>
      '${LobbySyncService.normalizeRoomCode(roomCode)}|${team.name}';

  @override
  bool _isTeamPinOwnedByOtherActiveTeammate(
    GameLobbyState lobby,
    PlayerRole team, {
    String? senderIdOverride,
  }) {
    final pin = team == PlayerRole.seeker
        ? lobby.seekerGroupGps
        : lobby.hiderGroupGps;
    final ownerId = senderIdOverride ?? pin?.senderId ?? '';
    final myId = lobby.localPlayerId.trim().isNotEmpty
        ? lobby.localPlayerId
        : localPlayerId;
    if (ownerId.isEmpty || ownerId == myId) return false;
    final isSameTeamTeammate = lobby.players.any(
      (p) => p.id == ownerId && p.id != myId && p.role == team,
    );
    if (!isSameTeamTeammate || pin == null) return false;
    return DateTime.now().difference(pin.updatedAt) <=
        const Duration(seconds: 15);
  }

  @override
  bool _shouldPublishLocation(
    String roomCode,
    PlayerRole team,
    GeoPoint point, {
    GameLobbyState? lobbyOverride,
    String? relayBaseUrl,
    String? currentPinSenderId,
  }) {
    final cacheKey = _publishCacheKey(roomCode, team);
    if (_inFlightGpsPublishKeys.contains(cacheKey)) {
      return false;
    }
    final now = DateTime.now();
    final prev = _lastPublishedByRoomKey[cacheKey];
    if (prev == null) {
      return true;
    }
    final lobby = lobbyOverride ?? _activeGame.lobby;
    final isFirebase = LobbySyncService.isFirebaseUrl(
      relayBaseUrl ?? lobby.relayBaseUrl,
    );
    final elapsed = now.difference(prev.at);
    final distMeters = GeoMath.haversineMeters(prev.point, point);
    if (distMeters >= LocationService.liveDistanceFilterMeters &&
        elapsed >= const Duration(seconds: 3) &&
        isFirebase) {
      return true;
    }
    if (distMeters >= 10.0) {
      return true;
    }
    // Stationary timestamp refresh:
    // - If another non-teammate overrode our team pin (e.g. opposing-team Pick
    //   Map override or stale session senderId), reclaim quickly after 4s so
    //   open-app GPS never stalls.
    // - Once we already own our own team pin and haven't moved, widen the
    //   stationary heartbeat to 45s so cellular radios can drop to RRC_IDLE
    //   instead of waking every peer every 4s.
    if (isFirebase && elapsed >= const Duration(seconds: 4)) {
      final localId = lobby.localPlayerId.trim().isNotEmpty
          ? lobby.localPlayerId
          : _lobbyClientId;
      final pin = team == PlayerRole.seeker
          ? lobby.seekerGroupGps
          : lobby.hiderGroupGps;
      final effectiveSenderId =
          (currentPinSenderId ?? pin?.senderId ?? '').trim();
      final ownedBySelf =
          effectiveSenderId.isNotEmpty && effectiveSenderId == localId;
      final requiredIdle = ownedBySelf
          ? const Duration(seconds: 45)
          : const Duration(seconds: 4);
      if (elapsed >= requiredIdle) {
        final lastFix = _lastLocationFetchedAt;
        final hasFresherFix = lastFix != null &&
            lastFix.isAfter(prev.at) &&
            now.difference(lastFix) <= const Duration(seconds: 15);
        final ownedByOtherActiveTeammate = _isTeamPinOwnedByOtherActiveTeammate(
          lobby,
          team,
          senderIdOverride: currentPinSenderId,
        );
        if (hasFresherFix && !ownedByOtherActiveTeammate) {
          return true;
        }
      }
    }
    return false;
  }

  @override
  void _recordPublishedLocation(
    String roomCode,
    PlayerRole team,
    GeoPoint point, {
    DateTime? fixAt,
  }) {
    _lastPublishedByRoomKey[_publishCacheKey(roomCode, team)] = (
      point: point,
      at: fixAt ?? DateTime.now(),
    );
    unawaited(
      BackgroundLobbyService.markDartLocationPublished(
        roomCode: roomCode,
        team: team.name,
        location: point,
      ),
    );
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

  Future<T> _runWithManualSyncFlag<T>(
    bool manual,
    Future<T> Function() action,
  ) async {
    if (!manual) return action();
    _manualLobbySyncDepth += 1;
    _lobbySyncError = null;
    _notifyWithoutOverlayInvalidation();
    try {
      return await action();
    } finally {
      if (_manualLobbySyncDepth > 0) {
        _manualLobbySyncDepth -= 1;
      }
      if (!_isDisposed) {
        notifyListeners();
      }
    }
  }

  Future<LobbyPollResult> _pollLobbyRaw({
    bool fetchLocationFirst = true,
    bool forcePoll = false,
    String? since,
    bool manual = false,
    bool forceFetchSetup = false,
  }) async {
    if (!_activeGame.lobby.enabled ||
        _activeGame.lobby.roomCode.trim().isEmpty) {
      return const LobbyPollResult.failure('Enable Lobby & set a room code first.');
    }
    if (_activeGame.lobby.relayBaseUrl.trim().isEmpty) {
      return const LobbyPollResult.failure(
        'Set your Firebase Realtime Database URL in Settings first.',
      );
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

    final hadSyncError = _lobbySyncError != null;
    _isSyncingLobby = true;
    _lobbySyncError = null;
    if (forcePoll) {
      _lobbyBackoffUntil = null;
    }
    if (manual || hadSyncError) {
      _notifyWithoutOverlayInvalidation();
    }

    try {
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
      _pollStartedQuestionsEpoch = _localQuestionsMutationEpoch;
      final isHostWithArea =
          _activeGame.lobby.isHost && _activeGame.hasGameArea;
      final poll = await _lobbySyncService.pollRoom(
        roomCode: _activeGame.lobby.roomCode,
        relayBaseUrl: _activeGame.lobby.relayBaseUrl,
        since: since ?? overlapSince,
        knownSetupTs:
            forceFetchSetup ? null : _activeGame.lobby.lastSetupSyncedAtMs,
        includeSetup: forceFetchSetup || !isHostWithArea,
        checkSetupUpdates: forceFetchSetup || !_activeGame.lobby.isHost,
      );
      if (poll.isSuccess &&
          LobbySyncService.isFirebaseUrl(_activeGame.lobby.relayBaseUrl)) {
        _lastFirebaseFallbackPollAt = DateTime.now();
      }
      return poll;
    } finally {
      _isSyncingLobby = false;
    }
  }

  @override
  Future<void> _applyLiveStreamSnapshot(LobbyPollResult snapshot) async {
    if (_applyingStreamSnapshot) {
      _queuedStreamSnapshot = snapshot;
      return;
    }
    final sessionEpoch = _lobbySessionEpoch;
    _applyingStreamSnapshot = true;
    try {
      var current = snapshot;
      while (!_isDisposed &&
          sessionEpoch == _lobbySessionEpoch &&
          _activeGame.lobby.enabled) {
        final hadSyncError = _lobbySyncError != null;
        final hasNonGpsChange = await _applySuccessfulLobbyPoll(current);
        _awaitingInitialLobbyQuestionPull = false;
        _lastFirebaseFallbackPollAt ??= DateTime.now();
        var revealed = false;
        if (!_isDisposed &&
            _activeGame.questions.any(
              (q) =>
                  q.answerAvailableAtEpochMs != null &&
                  DateTime.now().millisecondsSinceEpoch >=
                      q.answerAvailableAtEpochMs!,
            )) {
          await revealPendingQuestionAnswersNow();
          revealed = true;
        }
        if (hasNonGpsChange || revealed || hadSyncError) {
          notifyListeners();
        } else {
          _notifyGpsPinChanged();
        }
        final next = _queuedStreamSnapshot;
        _queuedStreamSnapshot = null;
        if (next == null) break;
        current = next;
      }
    } finally {
      _applyingStreamSnapshot = false;
    }
  }

  @override
  Future<void> _flushOutboundAndGpsOnly() async {
    if (_isDisposed ||
        !_activeGame.lobby.enabled ||
        _activeGame.lobby.roomCode.trim().isEmpty ||
        _activeGame.lobby.relayBaseUrl.trim().isEmpty ||
        _isSyncingLobby ||
        _isLobbyBackedOff) {
      return;
    }
    _isSyncingLobby = true;
    try {
      final flushFailure = await _flushPendingLobbyOutbound();
      if (flushFailure != null && flushFailure.isRateLimited) {
        _applyLobbyRateLimit(flushFailure.retryAfterSeconds);
        return;
      }
      final locFailure = await _republishLocationForSync();
      if (locFailure != null && locFailure.isRateLimited) {
        _applyLobbyRateLimit(locFailure.retryAfterSeconds);
      }
    } finally {
      _isSyncingLobby = false;
    }
    if (!_isDisposed &&
        _activeGame.questions.any(
          (q) =>
              q.answerAvailableAtEpochMs != null &&
              DateTime.now().millisecondsSinceEpoch >=
                  q.answerAvailableAtEpochMs!,
        )) {
      await revealPendingQuestionAnswersNow();
    }
  }

  @override
  Future<LobbyPollResult> syncLobbyNow({
    bool fetchLocationFirst = true,
    bool forcePoll = false,
    String? since,
    bool manual = false,
  }) {
    return _runWithManualSyncFlag(manual, () async {
      final sessionEpoch = _lobbySessionEpoch;
      final poll = await _pollLobbyRaw(
        fetchLocationFirst: fetchLocationFirst,
        forcePoll: forcePoll,
        since: since,
        manual: manual,
      );
      if (_isDisposed ||
          sessionEpoch != _lobbySessionEpoch ||
          !_activeGame.lobby.enabled) {
        _isSyncingLobby = false;
        return poll;
      }

      var hasNonGpsChange = true;
      if (poll.isSuccess) {
        hasNonGpsChange = await _applySuccessfulLobbyPoll(
          poll,
          ignoreStaleQuestions:
              _localQuestionsMutationEpoch != _pollStartedQuestionsEpoch,
        );
        _awaitingInitialLobbyQuestionPull = false;
      } else if (poll.isRateLimited) {
        _awaitingInitialLobbyQuestionPull = false;
        _applyLobbyRateLimit(poll.retryAfterSeconds);
      } else {
        _awaitingInitialLobbyQuestionPull = false;
        _lobbySyncError = poll.errorMessage;
      }

      var revealed = false;
      if (!_isDisposed &&
          _activeGame.questions.any(
            (q) =>
                q.answerAvailableAtEpochMs != null &&
                DateTime.now().millisecondsSinceEpoch >=
                    q.answerAvailableAtEpochMs!,
          )) {
        await revealPendingQuestionAnswersNow();
        revealed = true;
      }

      if (hasNonGpsChange || revealed || manual) {
        notifyListeners();
      } else {
        _notifyGpsPinChanged();
      }
      if (_firebaseResyncPending &&
          !_isDisposed &&
          sessionEpoch == _lobbySessionEpoch &&
          _activeGame.lobby.enabled &&
          !_isSyncingLobby &&
          !_isLobbyBackedOff) {
        _firebaseResyncPending = false;
        unawaited(syncLobbyNow(fetchLocationFirst: false));
      }
      return poll;
    });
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

    if (_hasPendingCardsPublish) {
      await _publishCardsToLobby();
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
    final trackActive = _shouldTrackGameLocation(_activeGame);
    final trackSecondary = activeLobbyGames.any(
      (g) => g.id != _activeGame.id && _shouldTrackGameLocation(g),
    );
    if (!trackActive && !trackSecondary) {
      _syncBackgroundLocationTracking();
      return null;
    }
    _syncBackgroundLocationTracking();
    final staleThreshold =
        LobbySyncService.isFirebaseUrl(_activeGame.lobby.relayBaseUrl)
            ? const Duration(seconds: 4)
            : const Duration(seconds: 30);
    final isStale = _lastLocationFetchedAt == null ||
        DateTime.now().difference(_lastLocationFetchedAt!) >= staleThreshold;
    final needsFreshFetch = !_useMockGps &&
        (_currentLocation == null || isStale);
    final loc = needsFreshFetch
        ? (await fetchCurrentLocation(silent: true) ?? currentLocation)
        : (currentLocation ?? await fetchCurrentLocation(silent: true));
    if (loc == null) return null;

    await _broadcastToSecondaryOpenLobbies(loc);
    if (!trackActive) {
      return null;
    }
    final currentPin = _activeGame.role == PlayerRole.seeker
        ? _activeGame.lobby.seekerGroupGps
        : _activeGame.lobby.hiderGroupGps;
    final shouldPublish = _shouldPublishLocation(
      _activeGame.lobby.roomCode,
      _activeGame.role,
      loc,
      currentPinSenderId: currentPin?.senderId,
    );
    await _recordOwnGroupLocation(
      loc,
      publishIfLive: false,
      forceUpdateLocal: shouldPublish,
    );
    if (!shouldPublish) {
      return null;
    }

    final fixAt = _lastLocationFetchedAt ?? DateTime.now();
    final cacheKey = _publishCacheKey(
      _activeGame.lobby.roomCode,
      _activeGame.role,
    );
    if (_inFlightGpsPublishKeys.contains(cacheKey)) return null;
    _inFlightGpsPublishKeys.add(cacheKey);
    final LobbyPublishResult pub;
    try {
      pub = await _lobbySyncService.publishGroupLocation(
        roomCode: _activeGame.lobby.roomCode,
        team: _activeGame.role,
        location: loc,
        playerName: _activeGame.lobby.playerName,
        senderId: localPlayerId,
        relayBaseUrl: _activeGame.lobby.relayBaseUrl,
      );
    } finally {
      _inFlightGpsPublishKeys.remove(cacheKey);
    }
    if (pub.isSuccess) {
      _recordPublishedLocation(
        _activeGame.lobby.roomCode,
        _activeGame.role,
        loc,
        fixAt: fixAt,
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

  Future<bool> _applySuccessfulLobbyPoll(
    LobbyPollResult poll, {
    bool forceRecompute = false,
    bool suppressHistoricalResolvedNotifications = false,
    bool forceReplayOwnControls = false,
    bool ignoreStaleQuestions = false,
    bool applySharedSetup = true,
  }) async {
    _consecutiveLobby429s = 0;
    _lobbyBackoffUntil = null;
    if (poll.latestServerEventTimeSeconds != null) {
      _lastPollUnixSeconds = poll.latestServerEventTimeSeconds;
    }

    final prevLocalIsHost = _activeGame.lobby.isHost;
    String? preferredHostId;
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

    final hidingSeconds = _activeGame.effectiveHidingPeriodMinutes * 60;
    var nextPhase = _activeGame.phase;
    var nextRoundNumber = _activeGame.roundNumber;
    var nextRole = _activeGame.role;
    var nextSetupComplete = _activeGame.isSetupComplete;
    var nextHidingStation = _activeGame.hidingStation;
    var clearHidingStation = false;
    final prevEndgameStation = _activeGame.endgameStation;
    var nextEndgameStation = _activeGame.endgameStation;
    var clearEndgame = false;
    Set<String>? nextEndgameBeforeQuestionIds;
    var endgameChanged = false;
    final pendingRemoteEndgameAlerts = <EndgameAlert>[];
    final batchEndgameEventIds = <String>{};
    var resetRoundLocalCollections = false;
    var nextRoundHistory = _activeGame.roundHistory;
    var nextQuestions = _activeGame.questions;
    var nextCards = _activeGame.cards;
    var questionsChanged = false;
    int? nextRunElapsedSeconds;
    bool? nextRunTimerRunning;
    int? nextRunLastStartedAtEpochMs;
    var clearRunStart = false;
    CountdownTimerState? syncedHidingTimer;
    CountdownTimerState? syncedQuestionTimer;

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
      // Events originated by this device during the current session were already
      // applied locally; when joining/rejoining fresh, replay full history.
      if (!forceReplayOwnControls &&
          control.senderId.isNotEmpty &&
          control.senderId == localPlayerId) {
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
      if (control.action == 'player_left') {
        final leftId = control.leftPlayerId ?? control.senderId;
        if (leftId.isNotEmpty && leftId != localPlayerId) {
          final prevLeftAt = _leftPlayersAtMs[leftId] ?? 0;
          if (control.ts > prevLeftAt) {
            _leftPlayersAtMs[leftId] = control.ts;
          }
          nextLobby = nextLobby.copyWith(
            players: nextLobby.players
                .where(
                  (p) =>
                      p.id != leftId || p.updatedAtEpochMs > control.ts,
                )
                .toList(),
          );
        }
        if (preferredHostId == leftId) {
          preferredHostId = null;
        }
        if (control.newHostId != null &&
            control.newHostId!.isNotEmpty &&
            control.newHostId != leftId) {
          preferredHostId = control.newHostId;
        }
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
      if (control.action == 'endgame_started' ||
          control.action == 'endgame_cleared') {
        batchEndgameEventIds.add(control.effectiveEventId);
        if (nextPhase != GamePhase.gameOver &&
            control.roundNumber == nextRoundNumber) {
          if (control.action == 'endgame_started' &&
              control.endgameStation != null) {
            nextEndgameStation = control.endgameStation;
            clearEndgame = false;
            nextEndgameBeforeQuestionIds = control.endgameBeforeQuestionIds ??
                {for (final q in nextQuestions) q.id};
            _showEndgameAreaMarking = true;
            endgameChanged = true;
            if (!suppressHistoricalResolvedNotifications &&
                !forceReplayOwnControls &&
                !_notifiedEndgameEventIds.contains(control.effectiveEventId)) {
              pendingRemoteEndgameAlerts.add((
                eventId: control.effectiveEventId,
                isStarted: true,
                stationName: _stationNameForEndgame(
                  control.endgameStation,
                  fallbackName: control.endgameStationName,
                ),
              ));
            }
          } else if (control.action == 'endgame_cleared') {
            final clearedName = _stationNameForEndgame(
              nextEndgameStation,
              fallbackName: control.endgameStationName,
            );
            nextEndgameStation = null;
            clearEndgame = true;
            nextEndgameBeforeQuestionIds = const {};
            _showEndgameAreaMarking = true;
            endgameChanged = true;
            if (!suppressHistoricalResolvedNotifications &&
                !forceReplayOwnControls &&
                !_notifiedEndgameEventIds.contains(control.effectiveEventId)) {
              pendingRemoteEndgameAlerts.add((
                eventId: control.effectiveEventId,
                isStarted: false,
                stationName: clearedName,
              ));
            }
          }
        }
        continue;
      }
      // Never allow historical events from earlier rounds/phases (e.g. a
      // previous round's round_over from another device when this device's own
      // newer start_game/zone_selected events were skipped after app restart)
      // to rewind an active round back into Lobby.
      if (!_isControlForwardTransition(
        control,
        currentRoundNumber: nextRoundNumber,
        currentPhase: nextPhase,
      )) {
        continue;
      }

      if (control.action == 'round_over') {
        nextPhase = control.phase;
        nextRoundNumber = control.roundNumber;
        if (control.phase != GamePhase.setup) {
          nextSetupComplete = true;
        }
        // Round-over is the ONLY event that authoritatively rotates teams;
        // preserve any newer players who joined in the next round.
        if (control.players != null && control.players!.isNotEmpty) {
          final localBeforeRoundOver = nextLobby.players
              .where((p) => p.id == localPlayerId)
              .firstOrNull;
          final joinedAfterRoundOver = localBeforeRoundOver != null &&
              localBeforeRoundOver.joinedAtEpochMs > control.ts;
          final selfEntry = control.players!
              .where((p) => p.id == localPlayerId)
              .firstOrNull;
          if (!joinedAfterRoundOver && selfEntry != null) {
            nextRole = selfEntry.role;
          }
          if (!joinedAfterRoundOver && nextLobby.joinedMidRound) {
            nextLobby = nextLobby.copyWith(joinedMidRound: false);
          }
          final newerJoiners = [
            for (final p in nextLobby.players)
              if (p.id.isNotEmpty &&
                  p.id != localPlayerId &&
                  p.updatedAtEpochMs > control.ts)
                p,
          ];
          final updatedPlayersForRound = _mergePlayerUpdates(
            control.players!,
            newerJoiners,
            sortDeterministically: false,
          );
          nextLobby = _withLocalPlayerUpserted(
            nextLobby.copyWith(players: updatedPlayersForRound),
            roleOverride: nextRole,
          );
          if (joinedAfterRoundOver) {
            nextLobby = nextLobby.copyWith(
              players: [
                for (final p in nextLobby.players)
                  if (p.id == localPlayerId)
                    p.copyWith(
                      joinedAtEpochMs: localBeforeRoundOver.joinedAtEpochMs,
                    )
                  else
                    p,
              ],
            );
          }
        }
        if (control.roundHistory != null) {
          nextRoundHistory = control.roundHistory!;
        }
        nextHidingStation = null;
        clearHidingStation = true;
        nextEndgameStation = null;
        clearEndgame = true;
        nextEndgameBeforeQuestionIds = const {};
        pendingRemoteEndgameAlerts.clear();
        resetRoundLocalCollections = true;
        nextQuestions = const <TrackedQuestion>[];
        nextCards = const <HiderCard>[];
        questionsChanged = true;
        syncedHidingTimer = CountdownTimerState(
          totalSeconds: hidingSeconds,
          remainingSeconds: hidingSeconds,
          isRunning: false,
        );
        syncedQuestionTimer = const CountdownTimerState(
          totalSeconds: 300,
          remainingSeconds: 300,
          isRunning: false,
        );
        nextRunElapsedSeconds = 0;
        nextRunTimerRunning = false;
        nextRunLastStartedAtEpochMs = null;
        clearRunStart = true;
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
      } else if (control.action == 'round_ending') {
        if (control.roundNumber >= nextRoundNumber) {
          final frozenElapsed = control.runElapsedSeconds ??
              _activeGame.effectiveRunElapsedSeconds();
          if (control.runElapsedSeconds != null ||
              nextRunElapsedSeconds == null ||
              frozenElapsed > nextRunElapsedSeconds) {
            nextRunElapsedSeconds = frozenElapsed;
          }
          nextPhase = GamePhase.endingRound;
          nextRoundNumber = control.roundNumber;
          nextSetupComplete = true;
          nextRunTimerRunning = false;
          nextRunLastStartedAtEpochMs = null;
          clearRunStart = true;
          if (control.roundHistory != null &&
              control.roundHistory!.length >= nextRoundHistory.length) {
            nextRoundHistory = control.roundHistory!;
          }
          _resetDraftToolsForSync();
        }
      } else if (control.action == 'game_over') {
        nextPhase = GamePhase.gameOver;
        nextRoundNumber = control.roundNumber;
        nextSetupComplete = true;
        nextRunTimerRunning = false;
        nextRunLastStartedAtEpochMs = null;
        clearRunStart = true;
        syncedHidingTimer = _activeGame.hidingTimer.copyWith(
          isRunning: false,
          clearStart: true,
        );
        syncedQuestionTimer = const CountdownTimerState(
          totalSeconds: 300,
          remainingSeconds: 300,
          isRunning: false,
        );
        if (control.roundHistory != null &&
            control.roundHistory!.length >= nextRoundHistory.length) {
          nextRoundHistory = control.roundHistory!;
        }
        _hasPendingSetupPublish = false;
        _hasPendingPresencePublish = false;
        _hasPendingQuestionsPublish = false;
        _hasPendingCardsPublish = false;
        _cardsRetryTimer?.cancel();
        _pendingControlEvent = null;
        nextEndgameStation = null;
        clearEndgame = true;
        nextEndgameBeforeQuestionIds = const {};
        pendingRemoteEndgameAlerts.clear();
        _resetLocalRoundStateForSync(control.ts);
      } else {
        nextPhase = control.phase;
        nextRoundNumber = control.roundNumber;
        if (control.phase != GamePhase.setup) {
          nextSetupComplete = true;
        }
      }
    }
    nextLobby = _withLocalPlayerUpserted(nextLobby, roleOverride: nextRole);
    nextLobby = _reconcileLobbyHost(
      nextLobby,
      preferredHostId: preferredHostId,
    );
    _markPresencePendingIfChanged(nextLobby);

    final prevSetupSyncedAtMs = nextLobby.lastSetupSyncedAtMs;
    final hasNewerFirebaseSetup = poll.sharedSetupTs != null &&
        (prevSetupSyncedAtMs == null ||
            poll.sharedSetupTs! > prevSetupSyncedAtMs);
    if (poll.sharedSetupTs != null &&
        poll.sharedSetupTs != nextLobby.lastSetupSyncedAtMs) {
      nextLobby = nextLobby.copyWith(lastSetupSyncedAtMs: poll.sharedSetupTs);
    }
    if (applySharedSetup &&
        hasNewerFirebaseSetup &&
        poll.sharedGameJson != null &&
        !nextLobby.isHost &&
        _activeGame.phase == GamePhase.lobby &&
        !forceReplayOwnControls) {
      final decodedSetup = _transferService.decodeGames(
        poll.sharedGameJson!,
        idGenerator: _uuid.v4,
      );
      if (decodedSetup.isSuccess) {
        final shared = decodedSetup.games.first;
        _activeGame = shared.copyWith(
          id: _activeGame.id,
          role: _activeGame.role,
          questions: _activeGame.questions,
          undoQuestionHistory: _activeGame.undoQuestionHistory,
          redoQuestionHistory: _activeGame.redoQuestionHistory,
          undoCardHistory: _activeGame.undoCardHistory,
          redoCardHistory: _activeGame.redoCardHistory,
          cards: _activeGame.cards,
          lobby: nextLobby.copyWith(
            autoAnswerEnabled: shared.lobby.autoAnswerEnabled,
            hideHiderPinFromSeeker: shared.lobby.hideHiderPinFromSeeker,
          ),
          isSetupComplete: _activeGame.isSetupComplete,
          phase: _activeGame.phase,
          roundNumber: _activeGame.roundNumber,
          roundHistory: _activeGame.roundHistory,
          hidingStation: _activeGame.hidingStation,
          endgameStation: _activeGame.endgameStation,
          endgameBeforeQuestionIds: _activeGame.endgameBeforeQuestionIds,
          hidingTimer: _activeGame.hidingTimer,
          questionTimer: _activeGame.questionTimer,
          runElapsedSeconds: _activeGame.runElapsedSeconds,
          runTimerRunning: _activeGame.runTimerRunning,
          runLastStartedAtEpochMs: _activeGame.runLastStartedAtEpochMs,
          vetoTokens: _activeGame.vetoTokens,
          randomizeTokens: _activeGame.randomizeTokens,
          railTracks: shared.railTracks.isNotEmpty
              ? shared.railTracks
              : _activeGame.railTracks,
          showRailsOnMap: _activeGame.showRailsOnMap,
        );
        nextLobby = _activeGame.lobby;
        forceRecompute = true;
      }
    }

    final incomingQuestions = poll.sharedQuestions;
    final incomingTs = poll.sharedQuestionsUpdatedAtMs ?? 0;
    final incomingBatchId = poll.sharedQuestionsBatchId;
    final fromSelf = poll.sharedQuestionsClientId != null &&
        poll.sharedQuestionsClientId == _lobbyClientId;
    final hasBatchId = incomingBatchId != null && incomingBatchId.isNotEmpty;
    final isNewQuestionsUpdate = hasBatchId
        ? !_appliedQuestionsBatchIds.contains(incomingBatchId)
        : incomingTs > _lastSyncedQuestionsUpdatedAtMs;
    if (!ignoreStaleQuestions &&
        incomingQuestions != null &&
        !fromSelf &&
        isNewQuestionsUpdate) {
      final hydrated = LobbySyncService.hydrateQuestionsFromGame(
        incomingQuestions,
        _activeGame,
      );
      if (incomingTs > _lastSyncedQuestionsUpdatedAtMs) {
        _lastSyncedQuestionsUpdatedAtMs = incomingTs;
      }
      if (hasBatchId) {
        _appliedQuestionsBatchIds.add(incomingBatchId);
      }
      if (!_hasPendingQuestionsPublish) {
        nextQuestions = hydrated;
        questionsChanged = true;
      } else {
        final merged = _mergeConcurrentQuestions(nextQuestions, hydrated);
        if (merged != null) {
          nextQuestions = merged;
          questionsChanged = true;
          _questionsPublishResyncNeeded = true;
        }
      }
    }

    final incomingCards = poll.sharedCards;
    final incomingCardsTs = poll.sharedCardsUpdatedAtMs ?? incomingTs;
    final incomingCardsBatchId = poll.sharedCardsBatchId;
    final cardsClientId =
        poll.sharedCardsClientId ?? poll.sharedQuestionsClientId;
    final cardsFromSelf =
        cardsClientId != null && cardsClientId == _lobbyClientId;
    final hasCardsBatchId =
        incomingCardsBatchId != null && incomingCardsBatchId.isNotEmpty;
    final isNewCardsUpdate = hasCardsBatchId
        ? !_appliedCardsBatchIds.contains(incomingCardsBatchId)
        : incomingCardsTs > _lastSyncedCardsUpdatedAtMs;
    var cardsChanged = false;
    if (incomingCards != null && !cardsFromSelf && isNewCardsUpdate) {
      if (incomingCardsTs > _lastSyncedCardsUpdatedAtMs) {
        _lastSyncedCardsUpdatedAtMs = incomingCardsTs;
      }
      if (hasCardsBatchId) {
        _appliedCardsBatchIds.add(incomingCardsBatchId);
      }
      if (!_hasPendingCardsPublish) {
        _notifyIncomingCurseCards(incomingCards, role: nextRole);
        nextCards = incomingCards;
        cardsChanged = true;
      } else {
        final mergedCards = _mergeConcurrentCards(nextCards, incomingCards);
        if (mergedCards != null) {
          _notifyIncomingCurseCards(mergedCards, role: nextRole);
          nextCards = mergedCards;
          cardsChanged = true;
          _cardsPublishResyncNeeded = true;
        }
      }
    }

    if (questionsChanged && !resetRoundLocalCollections ||
        (questionsChanged && nextQuestions.isNotEmpty)) {
      var maxWait = 0;
      var maxLimitSeconds = 300;
      for (final q in nextQuestions) {
        final rem = q.answerWaitRemainingSeconds;
        if (rem > maxWait) maxWait = rem;
        if (rem > 0 && q is PhotoQuestion) {
          final limitSec = q.timeLimitMinutes * 60;
          if (limitSec > maxLimitSeconds) maxLimitSeconds = limitSec;
        }
      }
      if (maxWait > 0 && !_debugDisableQuestionWait) {
        syncedQuestionTimer = CountdownTimerState(
          totalSeconds: math.max(maxLimitSeconds, maxWait),
          remainingSeconds: maxWait,
          isRunning: true,
          lastStartedAtEpochMs: DateTime.now().millisecondsSinceEpoch,
        );
      } else {
        syncedQuestionTimer = const CountdownTimerState(
          totalSeconds: 300,
          remainingSeconds: 300,
          isRunning: false,
        );
      }
    }

    final prevQuestions = _activeGame.questions;
    final prevPhase = _activeGame.phase;
    final prevRoundNumber = _activeGame.roundNumber;
    final phaseChanged = nextPhase != prevPhase;
    final now = DateTime.now();
    _lastLobbySyncAt = now;
    final shouldRecomputeForPreview = _activeGame.role == PlayerRole.hider &&
        _hiderPreviewPendingQuestionIds.isNotEmpty &&
        poll.hiderGps != null;
    final hasDurableChange = phaseChanged ||
        nextRoundNumber != prevRoundNumber ||
        nextRole != _activeGame.role ||
        nextSetupComplete != _activeGame.isSetupComplete ||
        questionsChanged ||
        cardsChanged ||
        endgameChanged ||
        forceRecompute ||
        resetRoundLocalCollections ||
        clearHidingStation ||
        nextHidingStation != _activeGame.hidingStation ||
        syncedHidingTimer != null ||
        nextRunTimerRunning != null ||
        nextLobby.roomCode != _activeGame.lobby.roomCode ||
        nextLobby.isHost != _activeGame.lobby.isHost ||
        nextLobby.debugModeEnabled != _activeGame.lobby.debugModeEnabled ||
        nextLobby.players.length != _activeGame.lobby.players.length ||
        nextRoundHistory.length != _activeGame.roundHistory.length ||
        poll.sharedGameJson != null;
    final shouldPersistPoll = hasDurableChange ||
        _lastGpsPersistAt == null ||
        now.difference(_lastGpsPersistAt!) >= const Duration(seconds: 60);
    if (shouldPersistPoll) {
      _lastGpsPersistAt = now;
    } else {
      _hasUnpersistedGpsUpdate = true;
    }
    await _updateActiveGame(
      _activeGame.copyWith(
        role: nextRole,
        isSetupComplete: nextSetupComplete,
        phase: nextPhase,
        roundNumber: nextRoundNumber,
        hidingStation: nextHidingStation,
        clearHidingStation: clearHidingStation,
        endgameStation:
            (resetRoundLocalCollections || clearEndgame) ? null : nextEndgameStation,
        clearEndgame: resetRoundLocalCollections || clearEndgame,
        endgameBeforeQuestionIds: resetRoundLocalCollections
            ? const {}
            : nextEndgameBeforeQuestionIds,
        lobby: nextLobby,
        questions: nextQuestions,
        undoQuestionHistory: resetRoundLocalCollections ? const [] : null,
        redoQuestionHistory: resetRoundLocalCollections ? const [] : null,
        undoCardHistory: resetRoundLocalCollections ? const [] : null,
        redoCardHistory: resetRoundLocalCollections ? const [] : null,
        cards: nextCards,
        hidingTimer: syncedHidingTimer,
        questionTimer: syncedQuestionTimer,
        runElapsedSeconds: nextRunElapsedSeconds,
        runTimerRunning: nextRunTimerRunning,
        runLastStartedAtEpochMs: nextRunLastStartedAtEpochMs,
        clearRunStart: clearRunStart,
        vetoTokens: resetRoundLocalCollections ? 0 : null,
        randomizeTokens: resetRoundLocalCollections ? 0 : null,
        roundHistory: nextRoundHistory,
      ),
      recompute: forceRecompute ||
          questionsChanged ||
          endgameChanged ||
          shouldRecomputeForPreview,
      persist: shouldPersistPoll,
    );
    var emittedEndgameAlert = false;
    var seenEndgameIdsChanged = false;
    final finalEndgameStation = (resetRoundLocalCollections || clearEndgame)
        ? null
        : nextEndgameStation;
    final endgameStateActuallyChanged = switch ((
      prevEndgameStation,
      finalEndgameStation,
    )) {
      (null, null) => false,
      (final GeoPoint a, final GeoPoint b) =>
        GeoMath.haversineMeters(a, b) >= 1.0,
      _ => true,
    };
    final latestEndgameAlert = pendingRemoteEndgameAlerts.isNotEmpty
        ? pendingRemoteEndgameAlerts.last
        : null;
    for (final id in batchEndgameEventIds) {
      if (latestEndgameAlert != null && id == latestEndgameAlert.eventId) {
        continue;
      }
      if (_notifiedEndgameEventIds.add(id)) {
        seenEndgameIdsChanged = true;
      }
    }
    if (latestEndgameAlert != null) {
      if (nextRole == PlayerRole.hider && endgameStateActuallyChanged) {
        if (_emitEndgameAlert(
          eventId: latestEndgameAlert.eventId,
          isStarted: latestEndgameAlert.isStarted,
          stationName: latestEndgameAlert.stationName,
        )) {
          emittedEndgameAlert = true;
        }
      } else if (_notifiedEndgameEventIds.add(latestEndgameAlert.eventId)) {
        seenEndgameIdsChanged = true;
      }
    }
    if (seenEndgameIdsChanged) {
      _persistSeenEndgameEventIds();
    }
    if (emittedEndgameAlert) {
      notifyListeners();
    }
    if (questionsChanged) {
      if (suppressHistoricalResolvedNotifications) {
        for (final q in nextQuestions) {
          if (q.isAnswerRevealed) {
            _notifiedSeekerAnswerIds.add(q.id);
            _notifiedHiderAnswerIds.add(q.id);
            _notifiedHiderQuestionIds.add(q.id);
          }
          if (q.isVetoed) {
            _notifiedSeekerVetoIds.add(q.id);
            _notifiedHiderQuestionIds.add(q.id);
          }
          if (q.isRandomizedReplacement) {
            _notifiedSeekerRandomizedIds.add(q.id);
          }
        }
      }
      _notifyQuestionChanges(
        previous: prevQuestions,
        next: nextQuestions,
        fromLobbySync: true,
      );
    } else {
      _reconcilePendingQuestionNotifications();
    }
    if (phaseChanged) {
      _notifyPhaseTransitionPush(
        prevPhase: prevPhase,
        nextPhase: nextPhase,
        prevRoundNumber: prevRoundNumber,
        nextRoundNumber: nextRoundNumber,
        role: nextRole,
      );
    }
    if (questionsChanged ||
        cardsChanged ||
        syncedHidingTimer != null ||
        nextRunTimerRunning == true ||
        phaseChanged ||
        forceRecompute) {
      _syncTicker();
    }
    if (cardsChanged &&
        nextCards.any(
          (c) => c.hasTimer && (_debugDisableQuestionWait || c.isExpired()),
        )) {
      unawaited(
        expireTimedCursesNow(forceAllTimed: _debugDisableQuestionWait),
      );
    }
    if (nextPhase == GamePhase.gameOver) {
      _syncLobbyTicker();
    }
    if (nextLobby.enabled &&
        nextLobby.liveSyncEnabled &&
        !prevLocalIsHost &&
        nextLobby.isHost) {
      unawaited(
        _lobbySyncService.claimFirebaseRoomAsHost(
          roomCode: nextLobby.roomCode,
          relayBaseUrl: nextLobby.relayBaseUrl,
        ),
      );
      if (_hasPendingPresencePublish) {
        unawaited(publishLobbyPresence(force: true));
      }
    }
    _syncBackgroundLocationTracking();
    _awaitingInitialLobbyQuestionPull = false;
    await _resolveAwaitingGpsQuestionsIfPossible();
    if (!_isDisposed &&
        _activeGame.phase == GamePhase.endingRound &&
        _activeGame.role != PlayerRole.hider &&
        _activeGame.lobby.hiderPlayers.isEmpty &&
        (_activeGame.lobby.isHost || _activeGame.lobby.players.length <= 1)) {
      unawaited(endRoundAndPrepareNextRound(bonusMinutes: 0));
    }
    return hasDurableChange ||
        shouldRecomputeForPreview ||
        emittedEndgameAlert ||
        syncedQuestionTimer != null;
  }

  static GamePhase _effectiveTargetPhase(LobbyControlEvent control) =>
      switch (control.action) {
        'hiding_timer_aborted' => GamePhase.selectingZone,
        'zone_selected' => GamePhase.playing,
        'round_ending' => GamePhase.endingRound,
        'game_over' => GamePhase.gameOver,
        _ => control.phase,
      };

  static int _phaseStageOrder(GamePhase phase) => switch (phase) {
        GamePhase.setup => 0,
        GamePhase.lobby => 1,
        GamePhase.hiding => 2,
        GamePhase.selectingZone => 3,
        GamePhase.playing => 4,
        GamePhase.endingRound => 5,
        GamePhase.gameOver => 99,
      };

  static bool _isControlForwardTransition(
    LobbyControlEvent control, {
    required int currentRoundNumber,
    required GamePhase currentPhase,
  }) {
    if (currentPhase == GamePhase.gameOver) return false;
    final targetPhase = _effectiveTargetPhase(control);
    if (targetPhase == GamePhase.gameOver) return true;
    if (control.roundNumber > currentRoundNumber) return true;
    if (control.roundNumber < currentRoundNumber) return false;
    return _phaseStageOrder(targetPhase) > _phaseStageOrder(currentPhase);
  }

  void _resetDraftToolsForSync() {
    _draftRadarCenter = null;
    _draftRadarEdge = null;
    _draftRadarRadiusMeters = null;
    _draftRadarIsCustom = false;
    _draftThermoStart = null;
    _draftThermoEnd = null;
    _draftThermoStartLockedByGps = false;
    _draftThermoTargetMeters = null;
    _draftMeasuringSeeker = null;
    _draftMeasuringLandmarks.clear();
    _draftMeasuringLandmarkNames.clear();
    _previewLandmarkCategory = null;
    _draftMatchingMode = null;
    _draftMatchingLandmarkCategory = null;
    _draftPreviewDistrict = null;
    _draftPreviewCity = null;
    _draftPreviewTentacleCategory = null;
    _draftQuestionNotes.clear();
    _activeQuestionPreview = null;
    _pendingSeekerReturnSheet = null;
    _activeTool = MapPlacementTool.none;
  }

  void _resetLocalRoundStateForSync(int controlTs) {
    _lastPublishedPresenceSignature = null;
    _hasPendingPresencePublish = true;
    if (controlTs > _lastSyncedQuestionsUpdatedAtMs) {
      _lastSyncedQuestionsUpdatedAtMs = controlTs;
    }
    if (controlTs > _lastSyncedCardsUpdatedAtMs) {
      _lastSyncedCardsUpdatedAtMs = controlTs;
    }
    _hasPendingCardsPublish = false;
    _cardsRetryTimer?.cancel();
    _hiderPreviewPendingQuestionIds.clear();
    for (final c in _activeGame.activeCurses) {
      if (c.hasTimer) {
        unawaited(
          _notificationService.cancel(
            GameController.curseReceivedNotificationId(c.id),
          ),
        );
      }
    }
    _pendingClearedCurseAlerts.clear();
    _pendingExpiredCurseAlerts.clear();
    _pendingSeekerCurseAlerts.clear();
    _pendingSeekerAnswerAlerts.clear();
    _pendingHiderAnswerAlerts.clear();
    _pendingSeekerVetoAlerts.clear();
    _notifiedSeekerVetoIds.clear();
    _dismissedVetoPopupIds.clear();
    _pendingSeekerRandomizedAlerts.clear();
    _notifiedSeekerRandomizedIds.clear();
    _pendingEndgameAlerts.clear();
    _showEndgameAreaMarking = true;
    _armedPushActionByQuestion.clear();
    _resetDraftToolsForSync();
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

  void _notifyPhaseTransitionPush({
    required GamePhase prevPhase,
    required GamePhase nextPhase,
    required int prevRoundNumber,
    required int nextRoundNumber,
    required PlayerRole role,
  }) {
    String title;
    String body;
    String payload = 'phase:${nextPhase.name}';
    switch (nextPhase) {
      case GamePhase.lobby:
        if (nextRoundNumber <= prevRoundNumber) return;
        title = 'Round $prevRoundNumber Complete';
        body =
            'Teams rotated (${role.label}). Ready for Round $nextRoundNumber in the Lobby!';
        break;
      case GamePhase.hiding:
        title = 'Round $nextRoundNumber Started';
        body = role == PlayerRole.hider
            ? 'Go hide! ${_activeGame.effectiveHidingPeriodMinutes} min hiding timer is running.'
            : 'Hiding period (${_activeGame.effectiveHidingPeriodMinutes} min) has started.';
        break;
      case GamePhase.selectingZone:
        title = 'Hiding Time Ended';
        body = role == PlayerRole.hider && isLeadHider
            ? 'Pick your Hiding Zone now!'
            : 'Waiting for Lead Hider to lock in the Hiding Zone.';
        break;
      case GamePhase.playing:
        title = 'Seeking Started';
        body = role == PlayerRole.hider
            ? 'Your Hiding Zone is locked in — Seekers are on the move!'
            : 'Hiding Zone locked in — start asking questions!';
        break;
      case GamePhase.endingRound:
        title = 'Round $nextRoundNumber Ended';
        body = role == PlayerRole.hider
            ? 'Enter any time bonus minutes to finish the round.'
            : 'Waiting for Hiders to enter their time bonus.';
        break;
      case GamePhase.gameOver:
        title = 'Game Over';
        body = 'Final standings and top 3 podium are ready!';
        break;
      case GamePhase.setup:
        return;
    }
    unawaited(
      _notificationService.showPush(
        id: GameController.curseReceivedNotificationId(
          'phase:$nextRoundNumber:${nextPhase.name}',
        ),
        title: title,
        body: body,
        ongoing: false,
        autoCancel: true,
        payload: payload,
      ),
    );
  }

  void _notifyIncomingCurseCards(
    List<HiderCard> incomingCards, {
    required PlayerRole role,
  }) {
    var seenChanged = false;
    final prevActiveCurseIds = _activeGame.cards
        .where((c) => c.type == DeckCardType.curse && !c.isPlayed)
        .map((c) => c.id)
        .toSet();
    final incomingIds = {
      for (final c in incomingCards) c.id,
    };
    for (final prevId in prevActiveCurseIds) {
      if (!incomingIds.contains(prevId)) {
        unawaited(
          _notificationService.cancel(
            GameController.curseReceivedNotificationId(prevId),
          ),
        );
      }
    }
    if (role == PlayerRole.hider) {
      final prevClearedCurseIds = _activeGame.cards
          .where(
            (c) =>
                c.type == DeckCardType.curse &&
                c.isPlayed &&
                c.clearedByRole == PlayerRole.seeker.name,
          )
          .map((c) => c.id)
          .toSet();
      for (final card in incomingCards) {
        if (card.type != DeckCardType.curse || !card.isPlayed) continue;
        if (card.clearedByRole == 'timer') {
          unawaited(
            _notificationService.cancel(
              GameController.curseReceivedNotificationId(card.id),
            ),
          );
          final dedupeKey = 'expired:${card.id}';
          if (prevActiveCurseIds.contains(card.id) &&
              !_acknowledgedClearedCurseIds.contains(dedupeKey)) {
            _acknowledgedClearedCurseIds.add(dedupeKey);
            seenChanged = true;
            final resolved =
                CardCatalog.resolveForGameSize(card, _activeGame.size);
            if (!_pendingExpiredCurseAlerts.any((a) => a.id == resolved.id)) {
              _pendingExpiredCurseAlerts.add(resolved);
            }
            unawaited(
              _notificationService.showPush(
                id: GameController.curseReceivedNotificationId(dedupeKey),
                title: 'Curse Expired',
                body:
                    '${resolved.name} has expired. Seekers are no longer afflicted by this curse.',
                ongoing: false,
                autoCancel: true,
                includeDismissAction: true,
                payload: dedupeKey,
              ),
            );
          }
          continue;
        }
        if (card.clearedByRole == PlayerRole.seeker.name &&
            !prevClearedCurseIds.contains(card.id) &&
            !_acknowledgedClearedCurseIds.contains(card.id) &&
            !_pendingClearedCurseAlerts.any((a) => a.id == card.id)) {
          _acknowledgedClearedCurseIds.add(card.id);
          seenChanged = true;
          _pendingClearedCurseAlerts.add(card);
          unawaited(
            _notificationService.showPush(
              id: GameController.curseReceivedNotificationId(
                'cleared:${card.id}',
              ),
              title: 'Curse Cleared',
              body: 'Seekers cleared "${card.name}".',
              ongoing: false,
              autoCancel: false,
              includeDismissAction: true,
              payload: 'cleared:${card.id}',
            ),
          );
        }
      }
      if (seenChanged) {
        _persistSeenCurseIds();
      }
      return;
    }
    if (role != PlayerRole.seeker) return;

    for (final card in incomingCards) {
      if (card.type != DeckCardType.curse) continue;
      if (card.isPlayed && card.clearedByRole == 'timer') {
        unawaited(
          _notificationService.cancel(
            GameController.curseReceivedNotificationId(card.id),
          ),
        );
        final dedupeKey = 'expired:${card.id}';
        final wasKnownActive = prevActiveCurseIds.contains(card.id) ||
            _notifiedSeekerCurseIds.contains(card.id);
        if (wasKnownActive &&
            !_acknowledgedClearedCurseIds.contains(dedupeKey)) {
          _acknowledgedClearedCurseIds.add(dedupeKey);
          seenChanged = true;
          final resolved =
              CardCatalog.resolveForGameSize(card, _activeGame.size);
          if (!_pendingExpiredCurseAlerts.any((a) => a.id == resolved.id)) {
            _pendingExpiredCurseAlerts.add(resolved);
          }
          unawaited(
            _notificationService.showPush(
              id: GameController.curseReceivedNotificationId(dedupeKey),
              title: 'Curse Expired',
              body:
                  '${resolved.name} has expired. You are no longer afflicted by this curse.',
              ongoing: false,
              autoCancel: true,
              includeDismissAction: true,
              payload: dedupeKey,
            ),
          );
        }
        continue;
      }
      if (card.isPlayed) {
        if (prevActiveCurseIds.contains(card.id)) {
          unawaited(
            _notificationService.cancel(
              GameController.curseReceivedNotificationId(card.id),
            ),
          );
          if (card.clearedByRole == PlayerRole.seeker.name &&
              !_acknowledgedClearedCurseIds.contains(card.id) &&
              !_pendingClearedCurseAlerts.any((a) => a.id == card.id)) {
            _acknowledgedClearedCurseIds.add(card.id);
            seenChanged = true;
            _pendingClearedCurseAlerts.add(card);
            unawaited(
              _notificationService.showPush(
                id: GameController.curseReceivedNotificationId(
                  'cleared:${card.id}',
                ),
                title: 'Curse Cleared',
                body: 'Seekers cleared "${card.name}".',
                ongoing: false,
                autoCancel: false,
                includeDismissAction: true,
                payload: 'cleared:${card.id}',
              ),
            );
          }
        }
        continue;
      }
      if (prevActiveCurseIds.contains(card.id) ||
          _notifiedSeekerCurseIds.contains(card.id)) {
        continue;
      }
      _notifiedSeekerCurseIds.add(card.id);
      seenChanged = true;
      final resolved = CardCatalog.resolveForGameSize(card, _activeGame.size);
      if (resolved.effectiveBlocksQuestions) {
        _resetDraftToolsForSync();
      }
      if (!_pendingSeekerCurseAlerts.any((a) => a.id == resolved.id)) {
        _pendingSeekerCurseAlerts.add(resolved);
      }
      final desc = resolved.description.trim();
      final cost = (resolved.castingCost ?? '').trim();
      final parts = <String>[
        if (desc.isNotEmpty) desc,
        if (cost.isNotEmpty) 'Casting cost: $cost',
      ];
      final body = parts.isNotEmpty
          ? parts.join('\n')
          : 'The Hider played a curse! Check the Curses tab.';
      final hasActiveTimer = resolved.hasTimer && !resolved.isExpired();
      unawaited(
        _notificationService.showPush(
          id: GameController.curseReceivedNotificationId(resolved.id),
          title: 'Curse Played: ${resolved.name}',
          body: body,
          ongoing: hasActiveTimer,
          autoCancel: false,
          countdownToEpochMs:
              hasActiveTimer ? resolved.expiresAtEpochMs : null,
          payload: 'curse:${resolved.id}',
        ),
      );
    }
    if (seenChanged) {
      _persistSeenCurseIds();
    }
  }

  @override
  Future<LobbyPublishResult> publishGameSetupToLobby({bool manual = false}) {
    return _runWithManualSyncFlag(manual, () async {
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
      if (manual) {
        _notifyWithoutOverlayInvalidation();
      }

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
        if (res.setupTs != null &&
            res.setupTs != _activeGame.lobby.lastSetupSyncedAtMs) {
          await _updateActiveGame(
            _activeGame.copyWith(
              lobby: _activeGame.lobby.copyWith(
                lastSetupSyncedAtMs: res.setupTs,
              ),
            ),
            persist: false,
          );
        }
      }
      notifyListeners();
      return res;
    });
  }

  Future<GameImportResult> pullGameSetupFromLobby({bool manual = true}) {
    return _runWithManualSyncFlag(manual, () async {
      final poll = await _pollLobbyRaw(
        fetchLocationFirst: false,
        forcePoll: true,
        since: '12h',
        manual: manual,
        forceFetchSetup: true,
      );
      if (_isDisposed) {
        return const GameImportResult.failure('Disposed');
      }
      if (!poll.isSuccess) {
        if (poll.isRateLimited) {
          _applyLobbyRateLimit(poll.retryAfterSeconds);
        } else {
          _lobbySyncError = poll.errorMessage;
        }
        notifyListeners();
        return GameImportResult.failure(poll.errorMessage);
      }
      if (poll.sharedGameJson == null) {
        notifyListeners();
        return const GameImportResult.failure(
          'No shared game setup found in this lobby yet.',
        );
      }
      final decoded = _transferService.decodeGames(
        poll.sharedGameJson!,
        idGenerator: _uuid.v4,
      );
      if (!decoded.isSuccess) {
        notifyListeners();
        return decoded;
      }

      final shared = decoded.games.first;
      final wasSetup = _activeGame.phase == GamePhase.setup;
      final initialPhase = wasSetup ? GamePhase.lobby : _activeGame.phase;
      final sharedHidingSeconds = shared.effectiveHidingPeriodMinutes * 60;
      final mergedLobby = _withLocalPlayerUpserted(
        _activeGame.lobby.copyWith(
          autoAnswerEnabled: shared.lobby.autoAnswerEnabled,
          hideHiderPinFromSeeker: shared.lobby.hideHiderPinFromSeeker,
          debugModeEnabled: shared.lobby.debugModeEnabled,
          lastSetupSyncedAtMs: poll.sharedSetupTs,
        ),
      );
      // Apply host's static setup configuration (size, hiding duration, stations,
      // regions, landmarks) BEFORE replaying controlEvents so hiding/round timers
      // and phase transitions use the authoritative setup and stay running.
      _activeGame = shared.copyWith(
        id: _activeGame.id,
        role: _activeGame.role,
        questions: _activeGame.questions,
        undoQuestionHistory: _activeGame.undoQuestionHistory,
        redoQuestionHistory: _activeGame.redoQuestionHistory,
        undoCardHistory: _activeGame.undoCardHistory,
        redoCardHistory: _activeGame.redoCardHistory,
        cards: _activeGame.cards,
        lobby: mergedLobby,
        isSetupComplete: true,
        phase: initialPhase,
        roundNumber: _activeGame.roundNumber,
        roundHistory: _activeGame.roundHistory,
        hidingStation: _activeGame.hidingStation,
        hidingTimer: wasSetup
            ? CountdownTimerState(
                totalSeconds: sharedHidingSeconds,
                remainingSeconds: sharedHidingSeconds,
                isRunning: false,
              )
            : _activeGame.hidingTimer,
        questionTimer: _activeGame.questionTimer,
        runElapsedSeconds: _activeGame.runElapsedSeconds,
        runTimerRunning: _activeGame.runTimerRunning,
        runLastStartedAtEpochMs: _activeGame.runLastStartedAtEpochMs,
        vetoTokens: _activeGame.vetoTokens,
        randomizeTokens: _activeGame.randomizeTokens,
      );
      _games = _games
          .map((g) => g.id == _activeGame.id ? _activeGame : g)
          .toList();

      await _applySuccessfulLobbyPoll(
        poll,
        forceRecompute: true,
        suppressHistoricalResolvedNotifications: wasSetup,
        forceReplayOwnControls: wasSetup,
        applySharedSetup: false,
      );
      if (wasSetup && hasFirstRoundStarted && !_activeGame.lobby.joinedMidRound) {
        await _updateActiveGame(
          _activeGame.copyWith(
            lobby: _activeGame.lobby.copyWith(joinedMidRound: true),
          ),
        );
      }
      _syncTicker();
      _syncLobbyTicker();
      notifyListeners();
      return GameImportResult.success([_activeGame]);
    });
  }
}
