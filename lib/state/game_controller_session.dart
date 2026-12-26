part of 'game_controller.dart';

mixin _GameControllerSession on _GameControllerBase {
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
    for (final item in _activeGame.availableCatalogItemsForType(type)) {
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

  /// Updates the Custom game's Draw/Keep card cost for [type]. Removing an
  /// override restores the type's default cost.
  Future<void> setCustomQuestionCost(
    QuestionType type, {
    int? drawCount,
    int? keepCount,
  }) async {
    if (isSetupLocked) return;
    final currentDraw = _activeGame.effectiveBaseDrawCount(type);
    final currentKeep = _activeGame.effectiveBaseKeepCount(type);
    final nextDraw = (drawCount ?? currentDraw).clamp(1, 50);
    final nextKeep = (keepCount ?? currentKeep).clamp(0, nextDraw);
    final nextCosts =
        Map<String, QuestionCostOverride>.from(_activeGame.customQuestionCosts);
    if (nextDraw == type.baseDrawCount && nextKeep == type.baseKeepCount) {
      nextCosts.remove(type.name);
    } else {
      nextCosts[type.name] = QuestionCostOverride(
        drawCount: nextDraw,
        keepCount: nextKeep,
      );
    }
    await _updateActiveGame(
      _activeGame.copyWith(customQuestionCosts: nextCosts),
    );
    notifyListeners();
  }

  /// Resets the Custom game's Draw/Keep card cost for [type] back to default.
  Future<void> resetCustomQuestionCost(QuestionType type) async {
    if (isSetupLocked) return;
    if (!_activeGame.customQuestionCosts.containsKey(type.name)) return;
    final nextCosts =
        Map<String, QuestionCostOverride>.from(_activeGame.customQuestionCosts)
          ..remove(type.name);
    await _updateActiveGame(
      _activeGame.copyWith(customQuestionCosts: nextCosts),
    );
    notifyListeners();
  }

  /// Toggles Expert Mode (doubles Radar, Thermometer, and Matching costs
  /// when their answer is negative: Outside / Colder / No).
  Future<void> setExpertModeEnabled(bool enabled) async {
    if (isSetupLocked) return;
    await _updateActiveGame(
      _activeGame.copyWith(expertModeEnabled: enabled),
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
    final startLocalRoundTimer = complete &&
        _activeGame.phase == GamePhase.setup &&
        !_activeGame.lobby.enabled &&
        !_activeGame.runTimerRunning;
    await _updateActiveGame(
      _activeGame.copyWith(
        isSetupComplete: complete,
        phase: nextPhase,
        runElapsedSeconds: startLocalRoundTimer ? 0 : null,
        runTimerRunning: startLocalRoundTimer ? true : null,
        runLastStartedAtEpochMs: startLocalRoundTimer
            ? DateTime.now().millisecondsSinceEpoch
            : null,
      ),
    );
    _activeTool = MapPlacementTool.none;
    _syncTicker();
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
  /// Updates the draft lobby's Firebase Database URL during Game Setup without
  /// modifying the user's saved default Firebase URL in Settings.
  Future<void> setDraftLobbyRelayBaseUrl(String rawUrl) async {
    if (isSetupLocked) return;
    _draftRelayExplicitlySet = true;
    final cleaned = _GameControllerLobby.normalizeRelayUrlInput(rawUrl);
    await updateLobbyConfig(relayBaseUrl: cleaned);
  }

  Future<LobbyPublishResult> finishHostSetupAndOpenLobby({
    String? roomCode,
    String? relayBaseUrl,
    bool publishSetup = true,
  }) async {
    if (_activeGame.activeStations.isEmpty) {
      return const LobbyPublishResult.failure(
        'Add or load at least 1 train station before opening the lobby.',
      );
    }
    if (relayBaseUrl != null &&
        !_GameControllerLobby.isValidRelayUrlInput(relayBaseUrl)) {
      return const LobbyPublishResult.failure(
        'Enter a valid https:// Firebase Database URL.',
      );
    }
    final activeRelay = _activeGame.lobby.relayBaseUrl.trim();
    final effectiveRelay = relayBaseUrl != null
        ? _GameControllerLobby.normalizeRelayUrlInput(relayBaseUrl)
        : (!_draftRelayExplicitlySet &&
                (activeRelay.isEmpty ||
                    activeRelay == GameLobbyState.defaultRelayBaseUrl) &&
                _defaultRelayBaseUrl.trim().isNotEmpty
            ? _defaultRelayBaseUrl.trim()
            : activeRelay);
    _draftRelayExplicitlySet = false;
    final hasRemoteRelay = effectiveRelay.isNotEmpty;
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
        relayBaseUrl: effectiveRelay,
        liveSyncEnabled: hasRemoteRelay,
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
    _resetLobbySyncStateForNewSession();
    _syncLobbyTicker();
    if (publishSetup && hasRemoteRelay) {
      _hasPendingSetupPublish = true;
      _hasPendingPresencePublish = true;
      unawaited(
        Future.wait([
          publishLobbyPresence(force: true),
          publishGameSetupToLobby(),
        ]),
      );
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
        includeSetup: false,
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
    final skipTimer = hidingSeconds <= 0 || _debugDisableQuestionWait;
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
    final roundStartedAtMs = skipTimer ? nowMs : null;

    await _updateActiveGame(
      _activeGame.copyWith(
        isSetupComplete: true,
        phase: nextPhase,
        clearHidingStation: true,
        hidingTimer: nextHidingTimer,
        runElapsedSeconds: 0,
        runTimerRunning: skipTimer,
        runLastStartedAtEpochMs: roundStartedAtMs,
        clearRunStart: !skipTimer,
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
        roundStartedAtEpochMs: roundStartedAtMs,
        roundHistory: _activeGame.roundHistory,
        debugModeEnabled: nextLobby.debugModeEnabled,
      ),
    );
  }

  /// Finishes the hiding countdown and advances to the Hiding Zone selection step.
  /// Set [broadcastToLobby] to `true` when manually aborted early so synced
  /// lobby devices advance together.
  @override
  Future<void> completeHidingTimerNow({bool broadcastToLobby = false}) async {
    if (_isFinishingHidingTimer || _activeGame.phase != GamePhase.hiding) {
      return;
    }
    _isFinishingHidingTimer = true;
    try {
      final nowMs = broadcastToLobby
          ? _nextMonotonicControlTs()
          : DateTime.now().millisecondsSinceEpoch;
      final timerStart = _activeGame.hidingTimer.lastStartedAtEpochMs;
      final expectedEndMs = !broadcastToLobby && timerStart != null
          ? timerStart + _activeGame.hidingTimer.remainingSeconds * 1000
          : nowMs;
      final roundStartMs = expectedEndMs <= nowMs ? expectedEndMs : nowMs;
      await _updateActiveGame(
        _activeGame.copyWith(
          phase: GamePhase.selectingZone,
          hidingTimer: _activeGame.hidingTimer.copyWith(
            remainingSeconds: 0,
            isRunning: false,
            clearStart: true,
          ),
          runElapsedSeconds: 0,
          runTimerRunning: true,
          runLastStartedAtEpochMs: roundStartMs,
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
              roundStartedAtEpochMs: roundStartMs,
              roundHistory: _activeGame.roundHistory,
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
    final roundStartMs = _activeGame.runTimerRunning &&
            _activeGame.runLastStartedAtEpochMs != null
        ? _activeGame.runLastStartedAtEpochMs!
        : nowMs;
    await _updateActiveGame(
      _activeGame.copyWith(
        hidingStation: matchingStation.location,
        phase: GamePhase.playing,
        isSetupComplete: true,
        runElapsedSeconds: _activeGame.runTimerRunning ? null : 0,
        runTimerRunning: true,
        runLastStartedAtEpochMs: roundStartMs,
      ),
    );
    _activeTool = MapPlacementTool.none;
    _syncTicker();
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
        roundStartedAtEpochMs: roundStartMs,
        roundHistory: _activeGame.roundHistory,
        debugModeEnabled: l.debugModeEnabled,
      ),
    );
  }

  bool get _hasActiveHiderInLobby =>
      _activeGame.lobby.enabled &&
      _withLocalPlayerUpserted(_activeGame.lobby).hiderPlayers.isNotEmpty;

  /// Moves the active round into Time Bonus entry (`GamePhase.endingRound`) —
  /// usable by either Hiders or Seekers — freezing the run timer and
  /// broadcasting so Hiders enter bonus minutes and Seekers wait.
  /// If no Hider is present (e.g. single-device debugging), skips the time
  /// bonus wait screen and advances directly to the next round lobby.
  Future<LobbyPublishResult> beginRoundOverTimeBonus({
    int? baseElapsedSeconds,
  }) async {
    if (_activeGame.phase != GamePhase.playing) {
      return const LobbyPublishResult.failure(
        'Cannot mark round over outside of active gameplay.',
      );
    }
    if (_activeGame.role != PlayerRole.hider && !_hasActiveHiderInLobby) {
      return endRoundAndPrepareNextRound(
        bonusMinutes: 0,
        baseElapsedSeconds: baseElapsedSeconds,
      );
    }

    final nowMs = _nextMonotonicControlTs();
    final elapsed =
        baseElapsedSeconds ?? _activeGame.effectiveRunElapsedSeconds();
    _activeTool = MapPlacementTool.none;
    _activeQuestionPreview = null;
    await _updateActiveGame(
      _activeGame.copyWith(
        phase: GamePhase.endingRound,
        runElapsedSeconds: elapsed,
        runTimerRunning: false,
        clearRunStart: true,
      ),
    );
    _syncTicker();
    _syncLobbyTicker();
    notifyListeners();

    return _publishOrQueueControlEvent(
      LobbyControlEvent(
        action: 'round_ending',
        phase: GamePhase.endingRound,
        roundNumber: _activeGame.roundNumber,
        ts: nowMs,
        eventId: _uuid.v4(),
        senderId: localPlayerId,
        roundHistory: _activeGame.roundHistory,
        debugModeEnabled: _activeGame.lobby.debugModeEnabled,
      ),
    );
  }

  /// Ends the active round (Hider-only when Hiders exist), resets per-round progress while
  /// keeping Game Setup locked, rotates teams round-robin preserving Hider team
  /// size, and returns everyone to the Lobby for the next round.
  @override
  Future<LobbyPublishResult> endRoundAndPrepareNextRound({
    int bonusMinutes = 0,
    int? baseElapsedSeconds,
  }) async {
    if (_activeGame.phase != GamePhase.playing &&
        _activeGame.phase != GamePhase.endingRound) {
      return const LobbyPublishResult.failure(
        'Cannot end round outside of active gameplay.',
      );
    }
    if (_activeGame.role != PlayerRole.hider && _hasActiveHiderInLobby) {
      return const LobbyPublishResult.failure(
        'Only Hiders can mark the round as over.',
      );
    }

    final nowMs = _nextMonotonicControlTs();
    final currentLobby = _withLocalPlayerUpserted(_activeGame.lobby);
    final safeBonus = bonusMinutes < 0 ? 0 : bonusMinutes;
    final elapsed = baseElapsedSeconds ?? _activeGame.effectiveRunElapsedSeconds();
    final finishedElapsed = elapsed + safeBonus * 60;
    final roundHiders = currentLobby.hiderPlayers
        .map((p) => p.displayName)
        .toList();
    final nextRoundHistory = [
      ..._activeGame.roundHistory,
      RoundRecord(
        roundNumber: _activeGame.roundNumber,
        hiderTeamNames: roundHiders,
        durationSeconds: finishedElapsed,
      ),
    ];
    final rotatedPlayers = GameLobbyState.rotateTeamsRoundRobin(
      currentLobby.players,
    ).map((p) => p.copyWith(updatedAtEpochMs: nowMs)).toList();
    final nextLobby = currentLobby.copyWith(
      players: rotatedPlayers,
      joinedMidRound: false,
    );
    final selfEntry = rotatedPlayers
        .where((p) => p.id == localPlayerId)
        .firstOrNull;
    final nextRole = selfEntry?.role ?? PlayerRole.seeker;
    final nextRound = _activeGame.roundNumber + 1;
    final hidingSeconds = _activeGame.effectiveHidingPeriodMinutes * 60;

    if (nowMs > _lastSyncedQuestionsUpdatedAtMs) {
      _lastSyncedQuestionsUpdatedAtMs = nowMs;
    }
    if (nowMs > _lastSyncedCardsUpdatedAtMs) {
      _lastSyncedCardsUpdatedAtMs = nowMs;
    }
    _hasPendingQuestionsPublish = false;
    _hasPendingCardsPublish = false;
    _cardsRetryTimer?.cancel();
    _lastPublishedPresenceSignature = null;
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
    _armedPushActionByQuestion.clear();
    for (final id in _activePendingNotificationIds.keys.toList()) {
      _cancelPendingQuestionNotification(id);
    }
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
    _visibleLandmarkIconCategories = null;
    _draftMatchingMode = null;
    _draftMatchingLandmarkCategory = null;
    _draftPreviewDistrict = null;
    _draftPreviewCity = null;
    _draftPreviewTentacleCategory = null;
    _draftQuestionNotes.clear();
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
        undoQuestionHistory: const [],
        redoQuestionHistory: const [],
        undoCardHistory: const [],
        redoCardHistory: const [],
        cards: const [],
        clearHidingStation: true,
        clearEndgame: true,
        endgameBeforeQuestionIds: const {},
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
        vetoTokens: 0,
        randomizeTokens: 0,
        roundHistory: nextRoundHistory,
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
        roundHistory: nextRoundHistory,
        debugModeEnabled: nextLobby.debugModeEnabled,
      ),
    );
  }

  /// Ends the entire multiplayer/solo game (Host-only when in a lobby),
  /// broadcasts [GamePhase.gameOver] so all devices display the Top 3 Podium,
  /// and deletes the room from Firebase Realtime Database.
  Future<LobbyPublishResult> endGameAndDeleteFromRelay({
    Duration firebaseDeleteDelay = const Duration(seconds: 2),
  }) async {
    if (_activeGame.lobby.enabled && !_activeGame.lobby.isHost) {
      return const LobbyPublishResult.failure(
        'Only the Host can end the game.',
      );
    }

    final nowMs = _nextMonotonicControlTs();
    final currentLobby = _activeGame.lobby;
    final roomCode = currentLobby.roomCode;
    final relayBaseUrl = currentLobby.relayBaseUrl;
    final wasLiveLobby = currentLobby.enabled &&
        currentLobby.liveSyncEnabled &&
        roomCode.trim().isNotEmpty &&
        relayBaseUrl.trim().isNotEmpty;
    final shouldDeleteFirebase = currentLobby.enabled &&
        LobbySyncService.isFirebaseUrl(relayBaseUrl) &&
        roomCode.trim().isNotEmpty;

    _lobbySessionEpoch++;
    _gpsSharingEnabled = false;
    _hasPendingSetupPublish = false;
    _hasPendingPresencePublish = false;
    _hasPendingQuestionsPublish = false;
    _hasPendingCardsPublish = false;
    _cardsRetryTimer?.cancel();
    _pendingControlEvent = null;
    for (final id in _activePendingNotificationIds.keys.toList()) {
      _cancelPendingQuestionNotification(id);
    }
    _activeTool = MapPlacementTool.none;
    _activeQuestionPreview = null;

    await _updateActiveGame(
      _activeGame.copyWith(
        phase: GamePhase.gameOver,
        isSetupComplete: true,
        hidingTimer: _activeGame.hidingTimer.copyWith(
          isRunning: false,
          clearStart: true,
        ),
        questionTimer: const CountdownTimerState(
          totalSeconds: 300,
          remainingSeconds: 300,
          isRunning: false,
        ),
        runTimerRunning: false,
        clearRunStart: true,
      ),
    );
    _syncTicker();
    _syncLobbyTicker();
    notifyListeners();

    LobbyPublishResult publishRes = const LobbyPublishResult.success();
    if (wasLiveLobby) {
      final event = LobbyControlEvent(
        action: 'game_over',
        phase: GamePhase.gameOver,
        roundNumber: _activeGame.roundNumber,
        ts: nowMs,
        eventId: _uuid.v4(),
        senderId: localPlayerId,
        roundHistory: _activeGame.roundHistory,
        debugModeEnabled: currentLobby.debugModeEnabled,
      );
      _appliedControlEventIds.add(event.effectiveEventId);
      publishRes = await _lobbySyncService.publishGameControl(
        roomCode: roomCode,
        relayBaseUrl: relayBaseUrl,
        event: event,
      );
    }

    if (shouldDeleteFirebase && !_isDisposed) {
      _pendingFirebaseRoomDelete = (
        roomCode: roomCode,
        relayBaseUrl: relayBaseUrl,
      );
      _firebaseDeleteTimer?.cancel();
      if (firebaseDeleteDelay <= Duration.zero) {
        await _executePendingFirebaseDelete();
      } else {
        _firebaseDeleteTimer = Timer(
          firebaseDeleteDelay,
          () => unawaited(_executePendingFirebaseDelete()),
        );
      }
    }
    return publishRes;
  }

  Future<void> _executePendingFirebaseDelete() async {
    _firebaseDeleteTimer?.cancel();
    _firebaseDeleteTimer = null;
    final pending = _pendingFirebaseRoomDelete;
    _pendingFirebaseRoomDelete = null;
    if (pending == null || _isDisposed) return;
    await _lobbySyncService.deleteFirebaseRoom(
      roomCode: pending.roomCode,
      relayBaseUrl: pending.relayBaseUrl,
    );
  }

  /// Dismisses the Top 3 Podium after Game Over, ensuring any scheduled
  /// Firebase room deletion completes and returning to a clean setup slot.
  Future<void> finishEndedGameAndReturnToMenu() async {
    await _executePendingFirebaseDelete();
    if (_isDisposed) return;
    final endedId = _activeGame.id;
    await createGame(
      name: 'Game 1',
      size: _activeGame.size,
      customHidingPeriodMinutes: _activeGame.customHidingPeriodMinutes,
      customHidingZoneRadiusMeters: _activeGame.customHidingZoneRadiusMeters,
    );
    if (_games.length > 1) {
      _games = _games.where((g) => g.id != endedId).toList();
      await _persist();
      notifyListeners();
    }
  }

  @override
  Future<void> setHidingStation(GeoPoint? station) async {
    if (_activeGame.phase == GamePhase.playing ||
        _activeGame.phase == GamePhase.endingRound) {
      return;
    }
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
    _draftRelayExplicitlySet = false;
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
    await updateLobbyConfig(
      enabled: true,
      isHost: true,
      relayBaseUrl: _activeGame.lobby.relayBaseUrl.trim().isEmpty &&
              _defaultRelayBaseUrl.trim().isNotEmpty
          ? _defaultRelayBaseUrl
          : null,
    );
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

  @override
  Future<void> createGame({
    required String name,
    required GameSize size,
    int customHidingPeriodMinutes = 60,
    double customHidingZoneRadiusMeters = 500,
  }) async {
    _lobbySessionEpoch++;
    _draftRelayExplicitlySet = false;
    final created = JetLagGame.createDefault(
      id: _uuid.v4(),
      name: name.trim().isEmpty ? 'Hide & Seek' : name.trim(),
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

  @override
  Future<void> switchGame(String gameId) async {
    final found = _games.where((g) => g.id == gameId).firstOrNull;
    if (found == null) return;
    _lobbySessionEpoch++;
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

  @override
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

  static const int _maxCardHistoryEntries = 50;

  List<List<HiderCard>> _pushCardHistorySnapshot(
    List<List<HiderCard>> history,
    List<HiderCard> snapshot,
  ) {
    final next = [...history, List<HiderCard>.unmodifiable(snapshot)];
    if (next.length > _maxCardHistoryEntries) {
      return next.sublist(next.length - _maxCardHistoryEntries);
    }
    return next;
  }

  Future<void> _applyCardListChange(
    List<HiderCard> updated, {
    List<List<HiderCard>>? undoHistory,
    List<List<HiderCard>>? redoHistory,
    bool autoExpireIfSkipAllTimers = false,
  }) async {
    final nextActiveIds = {
      for (final c in updated)
        if (c.type == DeckCardType.curse && !c.isPlayed) c.id,
    };
    for (final prev in _activeGame.cards) {
      if (prev.type == DeckCardType.curse &&
          !prev.isPlayed &&
          !nextActiveIds.contains(prev.id)) {
        unawaited(
          _notificationService.cancel(
            GameController.curseReceivedNotificationId(prev.id),
          ),
        );
      }
    }
    await _updateActiveGame(
      _activeGame.copyWith(
        cards: updated,
        undoCardHistory: undoHistory,
        redoCardHistory: redoHistory,
      ),
    );
    _syncTicker();
    _hasPendingCardsPublish = true;
    notifyListeners();
    if (autoExpireIfSkipAllTimers &&
        _debugDisableQuestionWait &&
        updated.any((c) => c.hasTimer)) {
      await expireTimedCursesNow(forceAllTimed: true);
      return;
    }
    await _publishCardsToLobby();
  }

  Future<void> addCardFromCatalog(
    HiderCard template, {
    int? durationMinutesOverride,
  }) async {
    final resolved = CardCatalog.resolveForGameSize(template, _activeGame.size);
    final effectiveDuration =
        durationMinutesOverride ?? resolved.durationMinutes;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final expiresAt =
        effectiveDuration != null && effectiveDuration > 0
            ? nowMs + effectiveDuration * 60 * 1000
            : null;
    final instance = HiderCard(
      id: _uuid.v4(),
      name: resolved.name,
      type: resolved.type,
      description: resolved.description,
      castingCost: resolved.castingCost,
      bonusMinutes: resolved.bonusMinutes,
      durationMinutes: effectiveDuration != null && effectiveDuration > 0
          ? effectiveDuration
          : null,
      expiresAtEpochMs: expiresAt,
      blocksQuestions: resolved.blocksQuestions,
      isInHand: true,
      isPlayed: false,
    );
    final nextUndo = _pushCardHistorySnapshot(
      _activeGame.undoCardHistory,
      _activeGame.cards,
    );
    await _applyCardListChange(
      [..._activeGame.cards, instance],
      undoHistory: nextUndo,
      redoHistory: const [],
      autoExpireIfSkipAllTimers: instance.hasTimer,
    );
  }

  Future<void> addCustomCard({
    required String name,
    required DeckCardType type,
    required String description,
    String? castingCost,
    int bonusMinutes = 0,
    int? durationMinutes,
    bool blocksQuestions = false,
  }) async {
    final cleanCost = castingCost?.trim();
    final effectiveDuration =
        durationMinutes != null && durationMinutes > 0 ? durationMinutes : null;
    final expiresAt = effectiveDuration != null
        ? DateTime.now().millisecondsSinceEpoch + effectiveDuration * 60 * 1000
        : null;
    final card = HiderCard(
      id: _uuid.v4(),
      name: name.trim(),
      type: type,
      description: description.trim(),
      castingCost: (cleanCost != null && cleanCost.isNotEmpty)
          ? cleanCost
          : null,
      bonusMinutes: bonusMinutes,
      durationMinutes: effectiveDuration,
      expiresAtEpochMs: expiresAt,
      blocksQuestions: blocksQuestions,
      isInHand: true,
      isPlayed: false,
    );
    final nextUndo = _pushCardHistorySnapshot(
      _activeGame.undoCardHistory,
      _activeGame.cards,
    );
    await _applyCardListChange(
      [..._activeGame.cards, card],
      undoHistory: nextUndo,
      redoHistory: const [],
      autoExpireIfSkipAllTimers: card.hasTimer,
    );
  }

  /// Hider-only removal of a curse (active or cleared), pushing a snapshot
  /// onto the curse undo stack identically to question deletion.
  Future<void> removeCurse(String curseId) async {
    if (_activeGame.role != PlayerRole.hider) return;
    if (!_activeGame.cards.any(
      (c) => c.id == curseId && c.type == DeckCardType.curse,
    )) {
      return;
    }
    final nextUndo = _pushCardHistorySnapshot(
      _activeGame.undoCardHistory,
      _activeGame.cards,
    );
    final updated = _activeGame.cards.where((c) => c.id != curseId).toList();
    await _applyCardListChange(
      updated,
      undoHistory: nextUndo,
      redoHistory: const [],
    );
  }

  /// Hider-only undo for curse changes (add/delete), matching question undo.
  Future<void> undoLastCurse() async {
    if (_activeGame.role != PlayerRole.hider) return;
    final undo = _activeGame.undoCardHistory;
    if (undo.isNotEmpty) {
      final restored = undo.last;
      final nextUndo = undo.sublist(0, undo.length - 1);
      final nextRedo = _pushCardHistorySnapshot(
        _activeGame.redoCardHistory,
        _activeGame.cards,
      );
      await _applyCardListChange(
        restored,
        undoHistory: nextUndo,
        redoHistory: nextRedo,
      );
      return;
    }
    final lastCurseIdx = _activeGame.cards
        .lastIndexWhere((c) => c.type == DeckCardType.curse);
    if (lastCurseIdx < 0) return;
    final nextRedo = _pushCardHistorySnapshot(
      _activeGame.redoCardHistory,
      _activeGame.cards,
    );
    final updated = List<HiderCard>.from(_activeGame.cards)
      ..removeAt(lastCurseIdx);
    await _applyCardListChange(
      updated,
      undoHistory: const [],
      redoHistory: nextRedo,
    );
  }

  /// Hider-only redo for curse changes, matching question redo.
  Future<void> redoLastCurse() async {
    if (_activeGame.role != PlayerRole.hider) return;
    final redo = _activeGame.redoCardHistory;
    if (redo.isEmpty) return;
    final restored = redo.last;
    final nextRedo = redo.sublist(0, redo.length - 1);
    final nextUndo = _pushCardHistorySnapshot(
      _activeGame.undoCardHistory,
      _activeGame.cards,
    );
    await _applyCardListChange(
      restored,
      undoHistory: nextUndo,
      redoHistory: nextRedo,
    );
  }

  /// Automatically clears any active timed curses whose countdown has elapsed
  /// (or all active timed curses when [forceAllTimed] is `true`), syncs the
  /// update to the lobby, and alerts Seekers that they are no longer afflicted
  /// by the expired curse(s).
  @override
  Future<int> expireTimedCursesNow({
    DateTime? now,
    bool forceAllTimed = false,
  }) async {
    if (_isExpiringTimedCurses || _isDisposed) return 0;
    final currentTime = now ?? DateTime.now();
    final nowMs = currentTime.millisecondsSinceEpoch;
    final expired = [
      for (final c in _activeGame.cards)
        if (c.hasTimer && (forceAllTimed || c.isExpired(currentTime))) c,
    ];
    if (expired.isEmpty) return 0;

    _isExpiringTimedCurses = true;
    try {
      final expiredIds = expired.map((c) => c.id).toSet();
      final updated = _activeGame.cards
          .map((c) => expiredIds.contains(c.id)
              ? c.copyWith(
                  isPlayed: true,
                  isInHand: false,
                  clearedByRole: 'timer',
                  clearedAtEpochMs: nowMs,
                )
              : c)
          .toList();
      await _updateActiveGame(_activeGame.copyWith(cards: updated));
      _syncTicker();

      for (final card in expired) {
        unawaited(
          _notificationService.cancel(
            GameController.curseReceivedNotificationId(card.id),
          ),
        );
      }

      var seenChanged = false;
      final isHider = _activeGame.role == PlayerRole.hider;
      for (final card in expired) {
        final resolved =
            CardCatalog.resolveForGameSize(card, _activeGame.size);
        final dedupeKey = 'expired:${resolved.id}';
        if (_acknowledgedClearedCurseIds.contains(dedupeKey)) continue;
        _acknowledgedClearedCurseIds.add(dedupeKey);
        seenChanged = true;
        if (!_pendingExpiredCurseAlerts.any((a) => a.id == resolved.id)) {
          _pendingExpiredCurseAlerts.add(resolved);
        }
        unawaited(
          _notificationService.showPush(
            id: GameController.curseReceivedNotificationId(dedupeKey),
            title: 'Curse Expired',
            body: isHider
                ? '${resolved.name} has expired. Seekers are no longer afflicted by this curse.'
                : '${resolved.name} has expired. You are no longer afflicted by this curse.',
            ongoing: false,
            autoCancel: true,
            includeDismissAction: true,
            payload: dedupeKey,
          ),
        );
      }
      if (seenChanged) {
        _persistSeenCurseIds();
      }
      _hasPendingCardsPublish = true;
      notifyListeners();
      await _publishCardsToLobby();
      return expired.length;
    } finally {
      _isExpiringTimedCurses = false;
    }
  }

  /// Debug helper that immediately expires all active timed curses.
  @override
  Future<int> skipAllCurseTimers() => expireTimedCursesNow(forceAllTimed: true);

  /// Marks a curse cleared so it disappears from active curses and notifies Hiders.
  /// Only Seekers are allowed to clear curses; timed curses auto-clear and can
  /// only be cleared manually while Debug Mode is enabled.
  Future<void> clearCurse(String curseId) async {
    if (_activeGame.role != PlayerRole.seeker) return;
    final target = _activeGame.cards.where((c) => c.id == curseId).firstOrNull;
    if (target == null) return;
    if (target.hasTimer && !isDebugModeEnabled) return;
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
    unawaited(
      _notificationService.cancel(
        GameController.curseReceivedNotificationId(curseId),
      ),
    );
    _syncTicker();
    _hasPendingCardsPublish = true;
    notifyListeners();
    await _publishCardsToLobby();
  }

  @override
  void dismissClearedCurseAlert(String curseId) {
    _acknowledgedClearedCurseIds.add(curseId);
    _pendingClearedCurseAlerts.removeWhere((c) => c.id == curseId);
    _persistSeenCurseIds();
    notifyListeners();
  }

  @override
  void dismissExpiredCurseAlert(String curseId) {
    _acknowledgedClearedCurseIds.add('expired:$curseId');
    _pendingExpiredCurseAlerts.removeWhere((c) => c.id == curseId);
    _persistSeenCurseIds();
    notifyListeners();
  }

  void dismissSeekerCurseAlert(String curseId) {
    _notifiedSeekerCurseIds.add(curseId);
    _pendingSeekerCurseAlerts.removeWhere((c) => c.id == curseId);
    _persistSeenCurseIds();
  }

}
