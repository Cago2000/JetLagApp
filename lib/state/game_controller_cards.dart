part of 'game_controller.dart';

/// Cards & Curses mutations, undo/redo stacks, timed curse auto-expiration,
/// and curse alert dismissals.
mixin _GameControllerCards on _GameControllerBase {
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

  Future<bool> addCardFromCatalog(
    HiderCard template, {
    int? durationMinutesOverride,
  }) async {
    final resolved = CardCatalog.resolveForGameSize(template, _activeGame.size);
    if (resolved.type == DeckCardType.curse &&
        resolved.effectiveBlocksQuestions &&
        _activeGame.hasQuestionBlockingCurse) {
      return false;
    }
    final effectiveDuration =
        durationMinutesOverride ?? resolved.durationMinutes;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final expiresAt = effectiveDuration != null && effectiveDuration > 0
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
    final nextUndo = _pushBoundedHistory(
      _activeGame.undoCardHistory,
      _activeGame.cards,
    );
    await _applyCardListChange(
      [..._activeGame.cards, instance],
      undoHistory: nextUndo,
      redoHistory: const [],
      autoExpireIfSkipAllTimers: instance.hasTimer,
    );
    return true;
  }

  Future<bool> addCustomCard({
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
      castingCost:
          (cleanCost != null && cleanCost.isNotEmpty) ? cleanCost : null,
      bonusMinutes: bonusMinutes,
      durationMinutes: effectiveDuration,
      expiresAtEpochMs: expiresAt,
      blocksQuestions: blocksQuestions,
      isInHand: true,
      isPlayed: false,
    );
    if (card.type == DeckCardType.curse &&
        card.effectiveBlocksQuestions &&
        _activeGame.hasQuestionBlockingCurse) {
      return false;
    }
    final nextUndo = _pushBoundedHistory(
      _activeGame.undoCardHistory,
      _activeGame.cards,
    );
    await _applyCardListChange(
      [..._activeGame.cards, card],
      undoHistory: nextUndo,
      redoHistory: const [],
      autoExpireIfSkipAllTimers: card.hasTimer,
    );
    return true;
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
    final nextUndo = _pushBoundedHistory(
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
      final nextRedo = _pushBoundedHistory(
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
    final nextRedo = _pushBoundedHistory(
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
    final nextUndo = _pushBoundedHistory(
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
  /// update to the lobby, and alerts players that the curse has expired.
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

  /// Marks a curse cleared so it moves to cleared curses and notifies Hiders.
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
