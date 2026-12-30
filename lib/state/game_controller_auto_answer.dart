part of 'game_controller.dart';

mixin _GameControllerAutoAnswer on _GameControllerBase {
  int? _newQuestionAnswerAvailableAtMs() => _debugDisableQuestionWait
      ? null
      : DateTime.now().add(const Duration(minutes: 5)).millisecondsSinceEpoch;

  /// Evaluates [q] against [hiderPos] without mutating state (works for both
  /// awaiting-GPS questions and live re-evaluation during the 5-minute window).
  @override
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
        final isSeaLevel = m.category == MeasuringCategory.seaLevel;
        final isBorder = m.category == MeasuringCategory.border;
        final isWater = m.category == MeasuringCategory.coastlineOrWater;
        final landmarks = (!isSeaLevel && !isBorder && !isWater)
            ? (m.landmarks.isNotEmpty
                ? m.landmarks
                : (m.category == MeasuringCategory.railStation
                    ? [for (final s in _activeGame.activeStations) s.location]
                    : [
                        for (final l in _activeGame.landmarksForCategory(m.category))
                          l.location,
                      ]))
            : const <GeoPoint>[];
        final borders = isBorder
            ? (m.borderPolygons.isNotEmpty
                ? m.borderPolygons
                : _activeGame.effectiveRegionPolygons)
            : const <List<GeoPoint>>[];
        final water = isWater
            ? (m.waterPolylines.isNotEmpty
                ? m.waterPolylines
                : _activeGame.allWaterPolylines)
            : const <List<GeoPoint>>[];
        final eval = AutoAnswerEngine.evaluateMeasuring(
          seekerPosition: m.seekerPosition,
          hiderPosition: hiderPos,
          landmarks: landmarks,
          borderPolygons: borders,
          waterPolylines: water,
          seekerElevationMeters: isSeaLevel ? m.seekerElevationMeters : null,
          elevationGrid: isSeaLevel
              ? (m.elevationGrid ?? _activeGame.elevationGrid)
              : null,
        );
        if (eval == null) return q;
        return m.copyWith(
          positiveOutcome: eval.isCloser,
          isAwaitingHiderGps: false,
          clearAnswerWait: clearAnswerWait,
        );
      case MatchingQuestion m:
        if (m.isAdministrativeBoundaryMatch) {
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
            hiderStationLocationOverride: _activeGame.hidingStation,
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
  @override
  Future<void> _resolveAwaitingGpsQuestionsIfPossible({
    bool publishToLobby = true,
  }) async {
    if (_awaitingInitialLobbyQuestionPull) return;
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
    if (isCursedQuestionBlocked || isHidingPeriod || isSelectingHidingZone) {
      return null;
    }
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
    if (isCursedQuestionBlocked || isHidingPeriod || isSelectingHidingZone) {
      return null;
    }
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
    if (isCursedQuestionBlocked || isHidingPeriod || isSelectingHidingZone) {
      return null;
    }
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
    if (isCursedQuestionBlocked || isHidingPeriod || isSelectingHidingZone) {
      return null;
    }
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
  }) =>
      _autoAnswerBoundaryMatching(
        seekerPosition: seekerPosition,
        isCityMatch: false,
        boundaryOverride: district,
        notes: notes,
      );

  Future<
      ({
        bool isSame,
        DistrictBoundary seekerDistrict,
        DistrictBoundary? hiderDistrict,
      })?> autoAnswerCityMatching({
    required GeoPoint seekerPosition,
    DistrictBoundary? city,
    String notes = '',
  }) =>
      _autoAnswerBoundaryMatching(
        seekerPosition: seekerPosition,
        isCityMatch: true,
        boundaryOverride: city,
        notes: notes,
      );

  Future<
      ({
        bool isSame,
        DistrictBoundary seekerDistrict,
        DistrictBoundary? hiderDistrict,
      })?> _autoAnswerBoundaryMatching({
    required GeoPoint seekerPosition,
    required bool isCityMatch,
    DistrictBoundary? boundaryOverride,
    String notes = '',
  }) async {
    if (isCursedQuestionBlocked || isHidingPeriod || isSelectingHidingZone) {
      return null;
    }
    final seekerBoundary = boundaryOverride ??
        (isCityMatch
            ? findCityForPoint(seekerPosition)
            : findDistrictForPoint(seekerPosition));
    if (seekerBoundary == null) return null;
    final hiderPos = effectiveHiderGroupLocation;
    Future<void> submit(
      DistrictBoundary boundary, {
      required bool isSame,
      required bool awaiting,
    }) =>
        isCityMatch
            ? addCityMatchingQuestion(
                seekerPosition: seekerPosition,
                city: boundary,
                isSame: isSame,
                notes: notes,
                answerAvailableAtEpochMs: _newQuestionAnswerAvailableAtMs(),
                isAwaitingHiderGps: awaiting,
              )
            : addDistrictMatchingQuestion(
                seekerPosition: seekerPosition,
                district: boundary,
                isSame: isSame,
                notes: notes,
                answerAvailableAtEpochMs: _newQuestionAnswerAvailableAtMs(),
                isAwaitingHiderGps: awaiting,
              );

    if (hiderPos == null) {
      await submit(seekerBoundary, isSame: false, awaiting: true);
      return null;
    }
    final pool = isCityMatch
        ? _activeGame.effectiveCitiesForMatching
        : _activeGame.districts;
    final eval = AutoAnswerEngine.evaluateMatchingDistrict(
      seekerPosition: seekerPosition,
      hiderPosition: hiderPos,
      districts: pool,
      overrideSeekerDistrict: seekerBoundary,
    );
    if (eval == null) return null;
    await submit(eval.seekerDistrict, isSame: eval.isSame, awaiting: false);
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
    if (isCursedQuestionBlocked || isHidingPeriod || isSelectingHidingZone) {
      return null;
    }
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
      hiderStationLocationOverride: _activeGame.hidingStation,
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
    if (isCursedQuestionBlocked || isHidingPeriod || isSelectingHidingZone) {
      return null;
    }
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

  @override
  Future<void> _recordOwnGroupLocation(
    GeoPoint point, {
    required bool publishIfLive,
    bool persist = true,
    bool forceUpdateLocal = false,
  }) async {
    final currentPin = _activeGame.role == PlayerRole.seeker
        ? _activeGame.lobby.seekerGroupGps
        : _activeGame.lobby.hiderGroupGps;
    final suspendedInBg = (isHeadlessBackground || _isAppInBackground) &&
        _gpsTrackingMode != GpsTrackingMode.background;
    final willPublish = publishIfLive &&
        (_useMockGps ||
            (_gpsTrackingMode != GpsTrackingMode.off && !suspendedInBg)) &&
        _activeGame.lobby.liveSyncEnabled &&
        _activeGame.lobby.roomCode.trim().isNotEmpty &&
        _shouldPublishLocation(
          _activeGame.lobby.roomCode,
          _activeGame.role,
          point,
          currentPinSenderId: currentPin?.senderId,
        );
    final ownsPin = currentPin == null ||
        currentPin.senderId.isEmpty ||
        currentPin.senderId == localPlayerId;
    var nextLobby = _activeGame.lobby;
    if (ownsPin || willPublish || forceUpdateLocal || !nextLobby.liveSyncEnabled) {
      final reading = GroupGpsReading(
        location: point,
        updatedAt: DateTime.now(),
        updatedBy: _activeGame.lobby.playerName,
        senderId: localPlayerId,
      );
      final rawNext = _activeGame.role == PlayerRole.seeker
          ? nextLobby.copyWith(seekerGroupGps: reading)
          : nextLobby.copyWith(hiderGroupGps: reading);
      nextLobby = _withLocalPlayerUpserted(rawNext);
      final shouldRecomputePreview = _activeGame.role == PlayerRole.hider &&
          _hiderPreviewPendingQuestionIds.isNotEmpty;
      await _updateActiveGame(
        _activeGame.copyWith(lobby: nextLobby),
        recompute: shouldRecomputePreview,
        persist: persist,
      );
    }
    if (_activeGame.role == PlayerRole.hider) {
      await _resolveAwaitingGpsQuestionsIfPossible(
        publishToLobby: publishIfLive,
      );
    }
    if (willPublish) {
      await _publishGroupLocationWithBackoff(
        lobby: nextLobby,
        team: _activeGame.role,
        location: point,
        playerName: nextLobby.playerName,
      );
    }
  }

  /// Queued publisher shared by questions and cards so overlapping edits
  /// coalesce cleanly while respecting rate-limit backoff and error retries.
  Future<void> _runQueuedLobbyPublish({
    required bool Function() isPublishing,
    required void Function(bool) setPublishing,
    required void Function(bool) setPending,
    required bool Function() isPending,
    required bool Function() isResyncNeeded,
    required void Function(bool) setResyncNeeded,
    required Timer? Function() getRetryTimer,
    required void Function(Timer?) setRetryTimer,
    required Future<LobbyPublishResult> Function(
      GameLobbyState lobby,
      String batchId,
    ) publish,
    required void Function(String batchId, int sentAtMs) onSuccess,
    required Future<void> Function() retryFn,
  }) async {
    final l = _activeGame.lobby;
    if (!l.enabled || l.roomCode.trim().isEmpty) {
      setPending(false);
      setResyncNeeded(false);
      getRetryTimer()?.cancel();
      return;
    }
    if (isPublishing()) {
      setResyncNeeded(true);
      setPending(true);
      return;
    }
    if (_isLobbyBackedOff) {
      setPending(true);
      return;
    }
    setPublishing(true);
    try {
      while (!_isDisposed) {
        setResyncNeeded(false);
        getRetryTimer()?.cancel();
        final currentLobby = _activeGame.lobby;
        if (!currentLobby.enabled || currentLobby.roomCode.trim().isEmpty) {
          setPending(false);
          return;
        }
        final batchId = _uuid.v4();
        final sentAtMs = DateTime.now().millisecondsSinceEpoch;
        final res = await publish(currentLobby, batchId);
        if (_isDisposed) return;
        if (res.isSuccess) {
          onSuccess(batchId, sentAtMs);
          if (!isResyncNeeded()) {
            setPending(false);
            return;
          }
          continue;
        }
        setPending(true);
        if (res.isRateLimited) {
          _applyLobbyRateLimit(res.retryAfterSeconds);
        } else {
          _lobbySyncError = res.errorMessage;
          setRetryTimer(
            Timer(const Duration(seconds: 2), () {
              if (!_isDisposed && isPending() && !_isLobbyBackedOff) {
                unawaited(retryFn());
              }
            }),
          );
        }
        notifyListeners();
        return;
      }
    } finally {
      setPublishing(false);
    }
  }

  @override
  Future<void> _publishQuestionsToLobby() {
    _localQuestionsMutationEpoch++;
    return _runQueuedLobbyPublish(
      isPublishing: () => _isPublishingQuestions,
      setPublishing: (v) => _isPublishingQuestions = v,
      setPending: (v) => _hasPendingQuestionsPublish = v,
      isPending: () => _hasPendingQuestionsPublish,
      isResyncNeeded: () => _questionsPublishResyncNeeded,
      setResyncNeeded: (v) => _questionsPublishResyncNeeded = v,
      getRetryTimer: () => _questionsRetryTimer,
      setRetryTimer: (t) => _questionsRetryTimer = t,
      publish: (lobby, batchId) => _lobbySyncService.publishQuestions(
        roomCode: lobby.roomCode,
        questions: LobbySyncService.compactQuestionsForSync(
          _activeGame.questions,
          _activeGame,
        ),
        clientId: _lobbyClientId,
        batchId: batchId,
        roundNumber: _activeGame.roundNumber,
        relayBaseUrl: lobby.relayBaseUrl,
      ),
      onSuccess: (batchId, sentAtMs) {
        _appliedQuestionsBatchIds.add(batchId);
        if (sentAtMs > _lastSyncedQuestionsUpdatedAtMs) {
          _lastSyncedQuestionsUpdatedAtMs = sentAtMs;
        }
      },
      retryFn: _publishQuestionsToLobby,
    );
  }

  @override
  Future<void> _publishCardsToLobby() => _runQueuedLobbyPublish(
        isPublishing: () => _isPublishingCards,
        setPublishing: (v) => _isPublishingCards = v,
        setPending: (v) => _hasPendingCardsPublish = v,
        isPending: () => _hasPendingCardsPublish,
        isResyncNeeded: () => _cardsPublishResyncNeeded,
        setResyncNeeded: (v) => _cardsPublishResyncNeeded = v,
        getRetryTimer: () => _cardsRetryTimer,
        setRetryTimer: (t) => _cardsRetryTimer = t,
        publish: (lobby, batchId) => _lobbySyncService.publishCards(
          roomCode: lobby.roomCode,
          cards: List<HiderCard>.from(_activeGame.cards),
          clientId: _lobbyClientId,
          batchId: batchId,
          roundNumber: _activeGame.roundNumber,
          relayBaseUrl: lobby.relayBaseUrl,
        ),
        onSuccess: (batchId, sentAtMs) {
          _appliedCardsBatchIds.add(batchId);
          if (sentAtMs > _lastSyncedCardsUpdatedAtMs) {
            _lastSyncedCardsUpdatedAtMs = sentAtMs;
          }
        },
        retryFn: _publishCardsToLobby,
      );

  /// Resolves any pending 5-minute waiting questions immediately (e.g. timer
  /// elapsed, Hider sends early answer, or Debug Skip Wait enabled).
  /// Questions still missing Hider GPS are evaluated if GPS is now available;
  /// otherwise their timer ends and they remain held until Hider GPS arrives.
  @override
  Future<void> revealPendingQuestionAnswersNow({
    bool publishToLobby = true,
    bool fromAutoTick = false,
  }) async {
    if (fromAutoTick && _awaitingInitialLobbyQuestionPull) return;
    if (_isRevealingPendingQuestions) return;
    final hasAnyPendingField =
        _activeGame.questions.any((q) => q.answerAvailableAtEpochMs != null);
    if (!hasAnyPendingField && !_activeGame.questionTimer.isRunning) return;

    _isRevealingPendingQuestions = true;
    try {
      final prevQuestions = _activeGame.questions;
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final onlyDue = fromAutoTick && !_debugDisableQuestionWait;
      final hiderPos = effectiveHiderGroupLocation;
      var anyQuestionChanged = false;
      final revealed = prevQuestions.map((q) {
        if (!q.isWaitingForAnswer && q.answerAvailableAtEpochMs == null) {
          return q;
        }
        final waitUntilMs = q.answerAvailableAtEpochMs;
        if (onlyDue && (waitUntilMs == null || nowMs < waitUntilMs)) {
          return q;
        }
        if (q is PhotoQuestion) {
          // Photo questions are never auto-answered; clearing the wait marks time expired.
          anyQuestionChanged = true;
          return q.copyWith(clearAnswerWait: true);
        }
        if (hiderPos != null) {
          // Evaluate against the Hider's GPS at the moment the timer expires.
          final evaluated = _evaluateQuestionAgainstHiderPos(
            q,
            hiderPos,
            clearAnswerWait: true,
          );
          if (identical(evaluated, q)) {
            // Evaluation could not complete (e.g., missing/out-of-bounds
            // elevation grid): clear the expired timestamp and hold for GPS
            // so _syncTicker cannot spin at 1 Hz forever.
            if (q.answerAvailableAtEpochMs != null || !q.isAwaitingHiderGps) {
              anyQuestionChanged = true;
              return q.copyWith(
                clearAnswerWait: true,
                isAwaitingHiderGps: true,
              );
            }
            return q;
          }
          anyQuestionChanged = true;
          return evaluated;
        }
        if (q.isAwaitingHiderGps) {
          // Timer elapsed, but Hider GPS is still missing: hold question until GPS arrives.
          if (q.answerAvailableAtEpochMs != null) {
            anyQuestionChanged = true;
          }
          return q.copyWith(clearAnswerWait: true, isAwaitingHiderGps: true);
        }
        anyQuestionChanged = true;
        return q.copyWith(clearAnswerWait: true);
      }).toList();
      final nextTimer = _debugDisableQuestionWait
          ? const CountdownTimerState(
              totalSeconds: 300,
              remainingSeconds: 300,
              isRunning: false,
            )
          : _nextTimerForQuestions(revealed);
      final timerChanged =
          nextTimer.isRunning != _activeGame.questionTimer.isRunning ||
              nextTimer.totalSeconds != _activeGame.questionTimer.totalSeconds;
      if (!anyQuestionChanged && !timerChanged) {
        _syncTicker();
        return;
      }
      _hiderPreviewPendingQuestionIds.removeWhere(
        (id) => !revealed.any((q) => q.id == id && q.isWaitingForAnswer),
      );
      await _updateActiveGame(
        _activeGame.copyWith(
          questions: revealed,
          questionTimer: nextTimer,
        ),
        recompute: anyQuestionChanged,
      );
      _syncTicker();
      if (anyQuestionChanged) {
        _notifyQuestionChanges(previous: prevQuestions, next: revealed);
        if (publishToLobby &&
            _activeGame.lobby.enabled &&
            _activeGame.lobby.roomCode.trim().isNotEmpty) {
          _hasPendingQuestionsPublish = true;
          await _publishQuestionsToLobby();
        }
      }
      notifyListeners();
    } finally {
      _isRevealingPendingQuestions = false;
    }
  }

  String _pendingQuestionPushBody(TrackedQuestion q, {required bool isHider}) {
    final label = q.popupTitle;
    if (isHider) {
      final armed = _armedPushActionByQuestion[q.id];
      if (armed == 'veto') {
        final n = _activeGame.vetoTokens;
        return 'Confirm veto for $label ($n ${n == 1 ? 'Veto' : 'Vetoes'} left)';
      }
      if (armed == 'randomize') {
        final n = _activeGame.randomizeTokens;
        return 'Confirm randomize for $label ($n ${n == 1 ? 'Randomize' : 'Randomizes'} left)';
      }
      if (q.isHeldForMissingGps) {
        return '$label — Held, enable GPS to answer';
      }
      if (q is PhotoQuestion && q.hasRandomLocationRoll) {
        return '$label\n${q.effectiveSpecification}';
      }
      return label;
    }
    if (q is PhotoQuestion) {
      final notes = q.notes.trim();
      final spec =
          q.hasRandomLocationRoll ? '\n${q.effectiveSpecification}' : '';
      final suffix = notes.isNotEmpty ? ' · $notes' : '';
      return '$label (${q.timeLimitMinutes} min) — Waiting for photo in chat$suffix$spec';
    }
    if (q.isHeldForMissingGps) {
      return '$label — Held, waiting for Hider GPS';
    }
    final notes = q.notes.trim();
    if (notes.isNotEmpty) {
      return '$label · $notes';
    }
    if (q.isWaitingForAnswer) {
      return '$label — Waiting for Hider answer';
    }
    return label;
  }

  @override
  Future<void> _showPendingQuestionNotification(
    TrackedQuestion q, {
    required bool isHider,
    bool onlyAlertOnce = false,
  }) async {
    final id = GameController.pendingQuestionNotificationId(q.id);
    _activePendingNotificationIds[q.id] = id;
    if (q.isHeldForMissingGps) {
      _notifiedHeldGpsQuestionIds.add(q.id);
    }
    final isPhoto = q is PhotoQuestion;
    final allowPowerupActions = isHider && q.canBeVetoedOrRandomized;
    final includeVeto = allowPowerupActions && _activeGame.vetoTokens > 0;
    final includeRandomize = allowPowerupActions &&
        _activeGame.randomizeTokens > 0 &&
        canRandomizeQuestion(q);
    final armedAction = _armedPushActionByQuestion[q.id];
    final title = (isHider && armedAction == 'veto')
        ? 'Veto Question?'
        : (isHider && armedAction == 'randomize')
            ? 'Randomize Question?'
            : (isHider && q.isRandomizedReplacement)
                ? 'Randomized Question'
                : isPhoto
                    ? (isHider ? 'New Photo Question' : 'Pending Photo Question')
                    : (isHider ? 'New Question' : 'Pending Question');
    await _notificationService.showPush(
      id: id,
      title: title,
      body: _pendingQuestionPushBody(q, isHider: isHider),
      ongoing: true,
      autoCancel: false,
      onlyAlertOnce: onlyAlertOnce,
      includeAnswerAction: isHider,
      includeVetoAction: includeVeto,
      vetoArmed: armedAction == 'veto',
      includeRandomizeAction: includeRandomize,
      randomizeArmed: armedAction == 'randomize',
      countdownToEpochMs:
          q.isHeldForMissingGps ? null : q.answerAvailableAtEpochMs,
      payload: 'pending:${q.id}',
    );
  }

  @override
  void _cancelPendingQuestionNotification(String questionId) {
    _armedPushActionByQuestion.remove(questionId);
    final id = _activePendingNotificationIds.remove(questionId);
    _notifiedHeldGpsQuestionIds.remove(questionId);
    unawaited(
      _notificationService.cancel(
        id ?? GameController.pendingQuestionNotificationId(questionId),
      ),
    );
  }

  @override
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

  @override
  void _notifyQuestionChanges({
    required List<TrackedQuestion> previous,
    required List<TrackedQuestion> next,
    bool fromLobbySync = false,
  }) {
    final prevById = {for (final q in previous) q.id: q};
    final nextIds = {for (final q in next) q.id};
    for (final q in previous) {
      if (!nextIds.contains(q.id)) {
        _cancelPendingQuestionNotification(q.id);
        unawaited(
          _notificationService.cancel(
            GameController.answeredQuestionNotificationId(q.id),
          ),
        );
        _hiderPreviewPendingQuestionIds.remove(q.id);
        _notifiedHiderQuestionIds.remove(q.id);
        _notifiedSeekerPendingQuestionIds.remove(q.id);
        _notifiedHiderAnswerIds.remove(q.id);
        _notifiedSeekerAnswerIds.remove(q.id);
        _notifiedSeekerVetoIds.remove(q.id);
        _notifiedSeekerRandomizedIds.remove(q.id);
      }
    }
    _pendingHiderAnswerAlerts.removeWhere((q) => !nextIds.contains(q.id));
    _pendingSeekerAnswerAlerts.removeWhere((q) => !nextIds.contains(q.id));
    _pendingSeekerVetoAlerts.removeWhere((q) => !nextIds.contains(q.id));
    _pendingSeekerRandomizedAlerts.removeWhere(
      (a) => !nextIds.contains(a.replacement.id),
    );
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
                id: GameController.pendingQuestionNotificationId(q.id),
                title: q.isRandomizedReplacement
                    ? 'Randomized Question'
                    : (isPhoto ? 'New Photo Question' : 'New Question'),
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
                id: GameController.answeredQuestionNotificationId(q.id),
                title: _answeredPushTitle(photo, isHider: true),
                body: _answeredPushBody(q, photo),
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
        if (q.isVetoed && (prev == null || !prev.isVetoed)) {
          _cancelPendingQuestionNotification(q.id);
          if (_notifiedSeekerVetoIds.add(q.id)) {
            _pendingSeekerVetoAlerts.add(q);
            unawaited(
              _notificationService.showPush(
                id: GameController.answeredQuestionNotificationId(q.id),
                title: 'Question Vetoed',
                body: '${q.popupTitle} was vetoed — next ask costs 2x.',
                ongoing: false,
                autoCancel: false,
                includeDismissAction: true,
                payload: 'vetoed:${q.id}',
              ),
            );
          }
          continue;
        }
        if (q.isRandomizedReplacement &&
            prev == null &&
            _notifiedSeekerRandomizedIds.add(q.id)) {
          final original = next.reversed
              .where(
                (old) =>
                    old.isRandomizedReplaced &&
                    old.type == q.type &&
                    (prevById[old.id] == null ||
                        !prevById[old.id]!.isRandomizedReplaced),
              )
              .firstOrNull;
          if (original != null) {
            _cancelPendingQuestionNotification(original.id);
          }
          _pendingSeekerRandomizedAlerts.add(
            (original: original, replacement: q),
          );
          _notifiedSeekerPendingQuestionIds.add(q.id);
          if (q.isAnswerRevealed) {
            _notifiedSeekerAnswerIds.add(q.id);
          }
          unawaited(
            _notificationService.showPush(
              id: GameController.answeredQuestionNotificationId(q.id),
              title: 'Question Randomized',
              body: original != null
                  ? '${original.popupTitle} → ${q.popupTitle}'
                  : q.popupTitle,
              ongoing: false,
              autoCancel: false,
              payload:
                  q.isAnswerRevealed ? 'answered:${q.id}' : 'pending:${q.id}',
            ),
          );
          continue;
        }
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
                id: GameController.answeredQuestionNotificationId(q.id),
                title: _answeredPushTitle(photo, isHider: false),
                body: _answeredPushBody(q, photo),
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

  static String _answeredPushTitle(
    PhotoQuestion? photo, {
    required bool isHider,
  }) {
    if (photo != null) {
      if (photo.isAnswered) return 'Photo Answered';
      if (photo.cannotSend) return 'Cannot Send Photo';
      return 'Photo Time Ran Out';
    }
    return isHider ? 'Question Answered' : 'Answer Arrived';
  }

  static String _answeredPushBody(
    TrackedQuestion q,
    PhotoQuestion? photo,
  ) {
    if (photo != null) {
      if (photo.isAnswered) return 'Sent Photo of: ${photo.category.label}';
      if (photo.cannotSend) {
        return 'Cannot send photo of: ${photo.category.label}';
      }
      return 'Time ran out for ${photo.popupTitle} (${photo.timeLimitMinutes} min).';
    }
    return '${q.popupTitle}: ${q.answerLabel}';
  }

  CountdownTimerState _nextTimerForQuestions(List<TrackedQuestion> questions) {
    var maxRemaining = 0;
    var maxLimitSeconds = 300;
    for (final q in questions) {
      final rem = q.answerWaitRemainingSeconds;
      if (rem > maxRemaining) {
        maxRemaining = rem;
      }
      if (rem > 0 && q is PhotoQuestion) {
        final limitSec = q.timeLimitMinutes * 60;
        if (limitSec > maxLimitSeconds) {
          maxLimitSeconds = limitSec;
        }
      }
    }
    if (maxRemaining <= 0 || _debugDisableQuestionWait) {
      return const CountdownTimerState(
        totalSeconds: 300,
        remainingSeconds: 300,
        isRunning: false,
      );
    }
    final existing = _activeGame.questionTimer;
    final total = math.max(maxLimitSeconds, maxRemaining);
    if (existing.isRunning && existing.totalSeconds >= total) {
      return existing;
    }
    return CountdownTimerState(
      totalSeconds: total,
      remainingSeconds: maxRemaining,
      isRunning: true,
      lastStartedAtEpochMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// Lets the Hider choose or confirm the answer to a pending [questionId]
  /// early, ending its waiting timer, recomputing map area, and syncing to Seekers.
  /// If the question is still awaiting Hider GPS and no explicit [outcome] was
  /// provided, attempts to fetch Hider GPS first; returns `false` if still unavailable.
  @override
  Future<bool> answerQuestionEarly(
    String questionId, {
    bool? outcome,
    bool cannotSendPhoto = false,
  }) async {
    if (_activeGame.role != PlayerRole.hider) return false;
    final target = _activeGame.questions
        .where((q) => q.id == questionId)
        .firstOrNull;
    if (target == null) return false;

    if (target is PhotoQuestion) {
      final markCannotSend = cannotSendPhoto || outcome == false;
      final updated = _activeGame.questions.map((q) {
        if (q.id != questionId) return q;
        return (q as PhotoQuestion).copyWith(
          positiveOutcome: !markCannotSend,
          cannotSend: markCannotSend,
          isAwaitingHiderGps: false,
          clearAnswerWait: true,
        );
      }).toList();
      _hiderPreviewPendingQuestionIds.remove(questionId);
      _notifiedHiderAnswerIds.add(questionId);
      _cancelPendingQuestionNotification(questionId);
      await _updateActiveGame(
        _activeGame.copyWith(
          questions: updated,
          questionTimer: _nextTimerForQuestions(updated),
        ),
        recompute: false,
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
      hiderPos = await fetchCurrentLocation(
        silent: isHeadlessBackground || _isAppInBackground,
      );
      if (hiderPos == null) return false;
    }

    TrackedQuestion? resolvedTarget;
    if (outcome == null && hiderPos != null) {
      // Always evaluate from the Hider's current GPS at the moment they answer.
      final evaluated = _evaluateQuestionAgainstHiderPos(
        target,
        hiderPos,
        clearAnswerWait: true,
      );
      if (target.isAwaitingHiderGps &&
          (identical(evaluated, target) || evaluated.isAwaitingHiderGps)) {
        // Evaluation could not produce a valid answer (e.g. missing or
        // out-of-bounds elevation grid): never publish a placeholder false.
        return false;
      }
      resolvedTarget = evaluated;
    } else if (target.isAwaitingHiderGps && outcome == null) {
      // Safety net: never publish placeholder negative outcomes without GPS.
      return false;
    }

    final updated = _activeGame.questions.map((q) {
      if (q.id != questionId) return q;
      if (resolvedTarget != null) return resolvedTarget;
      return q.copyWith(
        positiveOutcome: outcome ?? q.currentOutcome,
        isAwaitingHiderGps: false,
        clearAnswerWait: true,
      );
    }).toList();
    _hiderPreviewPendingQuestionIds.remove(questionId);
    _notifiedHiderAnswerIds.add(questionId);
    _cancelPendingQuestionNotification(questionId);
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

  static final math.Random _randomizeRng = math.Random();

  @override
  bool canRandomizeQuestion(TrackedQuestion question) {
    final game = _activeGame;
    switch (question) {
      case RadarQuestion r:
        return game.enabledRadarPresetsMeters.any(
          (radius) =>
              (radius - r.radiusMeters).abs() > 1.0 ||
              r.costKey == TrackedQuestion.customRadarCostKey,
        );
      case ThermometerQuestion _:
        return false;
      case MeasuringQuestion m:
        return game.availableMeasuringCategories.any((cat) => cat != m.category);
      case MatchingQuestion m:
        final seeker = effectiveSeekerGroupLocation ?? m.seekerPosition;
        for (final isCity in const [false, true]) {
          final hasData = isCity
              ? game.hasCityMatchingData
              : game.hasDistrictMatchingData;
          final costKey = isCity
              ? TrackedQuestion.cityMatchingCostKey()
              : TrackedQuestion.districtMatchingCostKey();
          if (hasData && m.costKey != costKey) {
            final boundary = isCity
                ? findCityForPoint(seeker)
                : findDistrictForPoint(seeker);
            if (boundary != null) return true;
          }
        }
        if (game.hasStationNameLengthMatchingData &&
            m.costKey != TrackedQuestion.stationNameLengthMatchingCostKey()) {
          return true;
        }
        for (final cat in game.availableMatchingLandmarkCategories) {
          if (TrackedQuestion.landmarkMatchingCostKey(cat) == m.costKey) {
            continue;
          }
          if (game.landmarksForCategory(cat).isNotEmpty) return true;
        }
        return false;
      case TentacleQuestion t:
        return game.availableTentacleCategories.any((cat) => cat != t.category);
      case PhotoQuestion p:
        return game.enabledPhotoCategories.any((cat) => cat != p.category);
    }
  }

  List<TrackedQuestion Function(int? waitMs, GeoPoint? hiderPos)>
      _buildRandomizedCandidates(TrackedQuestion original) {
    final game = _activeGame;
    final createdAt = DateTime.now();
    final builders =
        <TrackedQuestion Function(int? waitMs, GeoPoint? hiderPos)>[];

    switch (original) {
      case RadarQuestion r:
        final center = effectiveSeekerGroupLocation ?? r.center;
        for (final radius in game.enabledRadarPresetsMeters) {
          if ((radius - r.radiusMeters).abs() <= 1.0 &&
              r.costKey != TrackedQuestion.customRadarCostKey) {
            continue;
          }
          builders.add((waitMs, hiderPos) {
            final isHit = hiderPos != null &&
                AutoAnswerEngine.evaluateRadar(
                  center: center,
                  radiusMeters: radius,
                  hiderPosition: hiderPos,
                ).isHit;
            return RadarQuestion(
              id: _uuid.v4(),
              createdAt: createdAt,
              isActive: true,
              center: center,
              radiusMeters: radius,
              isHit: isHit,
              answerAvailableAtEpochMs: waitMs,
              isAwaitingHiderGps: hiderPos == null,
              questionKey: TrackedQuestion.radarCostKey(radius),
              isRandomizedReplacement: true,
            );
          });
        }
      case ThermometerQuestion _:
        // Thermometer questions cannot be randomized (endpoints depend on movement).
        break;
      case MeasuringQuestion m:
        final seeker = effectiveSeekerGroupLocation ?? m.seekerPosition;
        for (final cat in game.availableMeasuringCategories) {
          if (cat == m.category) continue;
          if (cat == MeasuringCategory.seaLevel) {
            final grid = game.elevationGrid;
            if (grid == null || !grid.isValid || grid.sampleMeters(seeker) == null) {
              continue;
            }
          }
          builders.add((waitMs, hiderPos) {
            final landmarks = cat == MeasuringCategory.railStation &&
                    game.landmarksForCategory(cat).isEmpty
                ? game.activeStations.map((s) => s.location).toList()
                : game.landmarksForCategory(cat).map((p) => p.location).toList();
            final borders = cat == MeasuringCategory.border
                ? game.effectiveRegionPolygons
                : const <List<GeoPoint>>[];
            final water = cat == MeasuringCategory.coastlineOrWater
                ? game.allWaterPolylines
                : const <List<GeoPoint>>[];
            final grid =
                cat == MeasuringCategory.seaLevel ? game.elevationGrid : null;
            final sElev = cat == MeasuringCategory.seaLevel
                ? grid?.sampleMeters(seeker)
                : null;
            final seaPolys = (cat == MeasuringCategory.seaLevel &&
                    grid != null &&
                    grid.isValid &&
                    sElev != null)
                ? MapGeometryEngine.buildElevationContourPolygons(
                    grid: grid,
                    thresholdMeters: sElev,
                    clipPolygons: game.effectiveRegionPolygons,
                  )
                : const <GeoPolygon>[];
            final eval = hiderPos == null
                ? null
                : AutoAnswerEngine.evaluateMeasuring(
                    seekerPosition: seeker,
                    hiderPosition: hiderPos,
                    landmarks: landmarks,
                    borderPolygons: borders,
                    waterPolylines: water,
                    seekerElevationMeters: sElev,
                    elevationGrid: grid,
                  );
            return MeasuringQuestion(
              id: _uuid.v4(),
              createdAt: createdAt,
              isActive: true,
              seekerPosition: seeker,
              landmarks: landmarks,
              borderPolygons: borders,
              waterPolylines: water,
              seekerElevationMeters: sElev,
              elevationGrid: seaPolys.isNotEmpty ? null : grid,
              seaLevelPolygons: seaPolys,
              category: cat,
              isCloser: eval?.isCloser ?? false,
              answerAvailableAtEpochMs: waitMs,
              isAwaitingHiderGps: eval == null,
              isRandomizedReplacement: true,
            );
          });
        }
      case MatchingQuestion m:
        final seeker = effectiveSeekerGroupLocation ?? m.seekerPosition;
        for (final isCity in const [false, true]) {
          final hasData = isCity
              ? game.hasCityMatchingData
              : game.hasDistrictMatchingData;
          final costKey = isCity
              ? TrackedQuestion.cityMatchingCostKey()
              : TrackedQuestion.districtMatchingCostKey();
          if (hasData && m.costKey != costKey) {
            final boundary = isCity
                ? findCityForPoint(seeker)
                : findDistrictForPoint(seeker);
            if (boundary != null) {
              builders.add((waitMs, hiderPos) {
                final isSame = hiderPos != null &&
                    boundary.points.length >= 3 &&
                    MapGeometryEngine.isPointInRing(hiderPos, boundary.points);
                return MatchingQuestion(
                  id: _uuid.v4(),
                  createdAt: createdAt,
                  isActive: true,
                  seekerPosition: seeker,
                  landmarks: const [],
                  category: MeasuringCategory.custom,
                  isSame: isSame,
                  districtName: boundary.name,
                  districtPolygon: List<GeoPoint>.from(boundary.points),
                  isCityMatch: isCity,
                  answerAvailableAtEpochMs: waitMs,
                  isAwaitingHiderGps: hiderPos == null,
                  isRandomizedReplacement: true,
                );
              });
            }
          }
        }
        if (game.hasStationNameLengthMatchingData &&
            m.costKey != TrackedQuestion.stationNameLengthMatchingCostKey()) {
          final stations = game.activeStations;
          builders.add((waitMs, hiderPos) {
            final locs = stations.map((s) => s.location).toList();
            final names = stations.map((s) => s.name).toList();
            final eval = hiderPos == null
                ? null
                : AutoAnswerEngine.evaluateMatchingStationNameLength(
                    seekerPosition: seeker,
                    hiderPosition: hiderPos,
                    stationLocations: locs,
                    stationNames: names,
                    hiderStationLocationOverride: game.hidingStation,
                  );
            return MatchingQuestion(
              id: _uuid.v4(),
              createdAt: createdAt,
              isActive: true,
              seekerPosition: seeker,
              landmarks: locs,
              landmarkNames: names,
              category: MeasuringCategory.railStation,
              isStationNameLength: true,
              isSame: eval?.isSame ?? false,
              answerAvailableAtEpochMs: waitMs,
              isAwaitingHiderGps: eval == null,
              isRandomizedReplacement: true,
            );
          });
        }
        for (final cat in game.availableMatchingLandmarkCategories) {
          if (TrackedQuestion.landmarkMatchingCostKey(cat) == m.costKey) {
            continue;
          }
          final pins = game.landmarksForCategory(cat);
          if (pins.isEmpty) continue;
          builders.add((waitMs, hiderPos) {
            final locs = pins.map((p) => p.location).toList();
            final eval = hiderPos == null
                ? null
                : AutoAnswerEngine.evaluateMatchingLandmark(
                    seekerPosition: seeker,
                    hiderPosition: hiderPos,
                    landmarks: locs,
                  );
            return MatchingQuestion(
              id: _uuid.v4(),
              createdAt: createdAt,
              isActive: true,
              seekerPosition: seeker,
              landmarks: locs,
              category: cat,
              isSame: eval?.isSame ?? false,
              answerAvailableAtEpochMs: waitMs,
              isAwaitingHiderGps: eval == null,
              isRandomizedReplacement: true,
            );
          });
        }
      case TentacleQuestion t:
        final seeker = effectiveSeekerGroupLocation ?? t.seekerPosition;
        for (final cat in game.availableTentacleCategories) {
          if (cat == t.category) continue;
          builders.add((waitMs, hiderPos) {
            final inRange =
                tentacleCandidatesInRange(seekerPosition: seeker, category: cat);
            final locs = inRange.map((p) => p.location).toList();
            final names = inRange.map((p) => p.name).toList();
            final eval = hiderPos == null
                ? null
                : AutoAnswerEngine.evaluateTentacles(
                    seekerPosition: seeker,
                    hiderPosition: hiderPos,
                    radiusMeters: cat.radiusMeters,
                    candidateLocations: locs,
                    candidateNames: names,
                  );
            return TentacleQuestion(
              id: _uuid.v4(),
              createdAt: createdAt,
              isActive: true,
              seekerPosition: seeker,
              radiusMeters: cat.radiusMeters,
              category: cat,
              candidateLocations: locs,
              candidateNames: names,
              matchedCandidateIndex: eval?.matchedIndex,
              answerAvailableAtEpochMs: waitMs,
              isAwaitingHiderGps: eval == null,
              isRandomizedReplacement: true,
            );
          });
        }
      case PhotoQuestion p:
        for (final cat in game.enabledPhotoCategories) {
          if (cat == p.category) continue;
          builders.add((waitMs, _) {
            final limit = game.effectivePhotoTimeLimitMinutes;
            final photoWait = _debugDisableQuestionWait
                ? null
                : DateTime.now()
                    .add(Duration(minutes: limit))
                    .millisecondsSinceEpoch;
            final rolled = cat == PhotoCategory.randomLocation
                ? PhotoQuestion.rollRandomLocation(
                    hidingZoneRadiusMeters: game.effectiveHidingZoneRadiusMeters,
                  )
                : null;
            return PhotoQuestion(
              id: _uuid.v4(),
              createdAt: createdAt,
              isActive: true,
              category: cat,
              timeLimitMinutes: limit,
              walkDirection: rolled?.walkDirection,
              walkDistanceMeters: rolled?.walkDistanceMeters,
              walkDistancePercent: rolled?.walkDistancePercent,
              photoDirection: rolled?.photoDirection,
              answerAvailableAtEpochMs: photoWait,
              isRandomizedReplacement: true,
            );
          });
        }
    }
    return builders;
  }

  /// Plays one Veto token on a waiting [questionId]: cancels it without
  /// revealing an answer or eliminating map area, while keeping it in history
  /// so re-asking the same question incurs a 2x repeat cost penalty.
  @override
  Future<bool> vetoQuestion(String questionId) async {
    if (_activeGame.role != PlayerRole.hider || _activeGame.vetoTokens <= 0) {
      return false;
    }
    final target = _activeGame.questions
        .where((q) => q.id == questionId)
        .firstOrNull;
    if (target == null || !target.canBeVetoedOrRandomized) {
      return false;
    }
    final updated = _activeGame.questions.map((q) {
      if (q.id != questionId) return q;
      return q.copyWith(
        isActive: false,
        isVetoed: true,
        isAwaitingHiderGps: false,
        clearAnswerWait: true,
      );
    }).toList();
    final wasPreviewed = _hiderPreviewPendingQuestionIds.remove(questionId);
    _cancelPendingQuestionNotification(questionId);
    await _updateActiveGame(
      _activeGame.copyWith(
        questions: updated,
        vetoTokens: (_activeGame.vetoTokens - 1).clamp(0, 99),
        questionTimer: _nextTimerForQuestions(updated),
      ),
      recompute: wasPreviewed,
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

  /// Plays one Randomize token on a waiting [questionId]: discards it without
  /// penalty and immediately replaces it with a randomly chosen enabled
  /// question from the same category (marked non-vetoable/non-randomizable).
  @override
  Future<TrackedQuestion?> randomizeQuestion(String questionId) async {
    if (_activeGame.role != PlayerRole.hider ||
        _activeGame.randomizeTokens <= 0) {
      return null;
    }
    final target = _activeGame.questions
        .where((q) => q.id == questionId)
        .firstOrNull;
    if (target == null || !target.canBeVetoedOrRandomized) {
      return null;
    }
    final candidates = _buildRandomizedCandidates(target);
    if (candidates.isEmpty) {
      return null;
    }
    final chosenBuilder = candidates[_randomizeRng.nextInt(candidates.length)];
    final waitMs = _newQuestionAnswerAvailableAtMs();
    final hiderPos = effectiveHiderGroupLocation;
    final replacement = chosenBuilder(waitMs, hiderPos);

    final updated = <TrackedQuestion>[
      for (final q in _activeGame.questions)
        if (q.id == questionId)
          q.copyWith(
            isActive: false,
            isRandomizedReplaced: true,
            isAwaitingHiderGps: false,
            clearAnswerWait: true,
          )
        else
          q,
      replacement,
    ];

    final wasPreviewed = _hiderPreviewPendingQuestionIds.remove(questionId);
    _cancelPendingQuestionNotification(questionId);
    _notifiedHiderQuestionIds.add(replacement.id);

    final waitSeconds = replacement is PhotoQuestion
        ? replacement.timeLimitMinutes * 60
        : 300;
    final nextTimer = replacement.isWaitingForAnswer && !_debugDisableQuestionWait
        ? CountdownTimerState(
            totalSeconds: waitSeconds,
            remainingSeconds: waitSeconds,
            isRunning: true,
            lastStartedAtEpochMs: DateTime.now().millisecondsSinceEpoch,
          )
        : _nextTimerForQuestions(updated);

    await _updateActiveGame(
      _activeGame.copyWith(
        questions: updated,
        randomizeTokens: (_activeGame.randomizeTokens - 1).clamp(0, 99),
        questionTimer: nextTimer,
      ),
      recompute: wasPreviewed ||
          (replacement is! PhotoQuestion && !replacement.isWaitingForAnswer),
    );
    _syncTicker();
    if (replacement.isWaitingForAnswer) {
      _showPendingQuestionNotification(replacement, isHider: true);
    }
    _reconcilePendingQuestionNotifications();
    if (_activeGame.lobby.enabled &&
        _activeGame.lobby.roomCode.trim().isNotEmpty) {
      _hasPendingQuestionsPublish = true;
      await _publishQuestionsToLobby();
    }
    notifyListeners();
    return replacement;
  }

  @override
  Future<void> _appendQuestion(TrackedQuestion question) async {
    if (isCursedQuestionBlocked || isHidingPeriod || isSelectingHidingZone) {
      return;
    }
    _draftQuestionNotes.remove(question.type);
    final prevQuestions = _activeGame.questions;
    final nextUndo = _pushBoundedHistory(
      _activeGame.undoQuestionHistory,
      prevQuestions,
    );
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
        undoQuestionHistory: nextUndo,
        redoQuestionHistory: const [],
        questionTimer: nextTimer,
      ),
      recompute: question is! PhotoQuestion && !question.isWaitingForAnswer,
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

  Future<void> _applyQuestionListChange(
    List<TrackedQuestion> updated, {
    List<List<TrackedQuestion>>? undoHistory,
    List<List<TrackedQuestion>>? redoHistory,
  }) async {
    _hiderPreviewPendingQuestionIds.removeWhere(
      (id) => !updated.any((q) => q.id == id && q.isWaitingForAnswer),
    );
    await _updateActiveGame(
      _activeGame.copyWith(
        questions: updated,
        undoQuestionHistory: undoHistory,
        redoQuestionHistory: redoHistory,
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

    if (target.isWaitingForAnswer &&
        !(target is PhotoQuestion && target.hasRandomLocationRoll)) {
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
      recompute: target is! PhotoQuestion,
    );
    // Only Seekers sync question active toggles to the lobby; Hiders toggle locally.
    if (_activeGame.role != PlayerRole.hider) {
      _hasPendingQuestionsPublish = true;
      await _publishQuestionsToLobby();
    }
    notifyListeners();
  }

  /// Sets [isActive] on all revealed non-photo questions in a single undoable
  /// batch and recomputes map geometry once.
  Future<void> setAllQuestionsActive(bool active) async {
    var changed = false;
    final updated = _activeGame.questions.map((q) {
      if (!q.isAnswerRevealed || q is PhotoQuestion) return q;
      if (q.isActive == active) return q;
      changed = true;
      return q.copyWith(isActive: active);
    }).toList();
    if (!changed) return;
    final nextUndo = _activeGame.role != PlayerRole.hider
        ? _pushBoundedHistory(
            _activeGame.undoQuestionHistory,
            _activeGame.questions,
          )
        : _activeGame.undoQuestionHistory;
    await _updateActiveGame(
      _activeGame.copyWith(
        questions: updated,
        undoQuestionHistory: nextUndo,
        redoQuestionHistory: _activeGame.role != PlayerRole.hider
            ? const []
            : _activeGame.redoQuestionHistory,
      ),
      recompute: true,
    );
    if (_activeGame.role != PlayerRole.hider) {
      _hasPendingQuestionsPublish = true;
      await _publishQuestionsToLobby();
    }
    notifyListeners();
  }

  Future<void> removeQuestion(String id) async {
    if (_activeGame.role == PlayerRole.hider) return;
    if (!_activeGame.questions.any((q) => q.id == id)) return;
    final nextUndo = _pushBoundedHistory(
      _activeGame.undoQuestionHistory,
      _activeGame.questions,
    );
    _hiderPreviewPendingQuestionIds.remove(id);
    final updated = _activeGame.questions.where((q) => q.id != id).toList();
    await _applyQuestionListChange(
      updated,
      undoHistory: nextUndo,
      redoHistory: const [],
    );
  }

  Future<void> undoLastQuestion() async {
    if (_activeGame.role == PlayerRole.hider) return;
    final undo = _activeGame.undoQuestionHistory;
    if (undo.isNotEmpty) {
      final restored = LobbySyncService.hydrateQuestionsFromGame(
        undo.last,
        _activeGame,
      );
      final nextUndo = undo.sublist(0, undo.length - 1);
      final nextRedo = _pushBoundedHistory(
        _activeGame.redoQuestionHistory,
        _activeGame.questions,
      );
      await _applyQuestionListChange(
        restored,
        undoHistory: nextUndo,
        redoHistory: nextRedo,
      );
      return;
    }
    if (_activeGame.questions.isEmpty) return;
    final nextRedo = _pushBoundedHistory(
      _activeGame.redoQuestionHistory,
      _activeGame.questions,
    );
    final updated = _activeGame.questions
        .sublist(0, _activeGame.questions.length - 1);
    await _applyQuestionListChange(
      updated,
      undoHistory: const [],
      redoHistory: nextRedo,
    );
  }

  Future<void> redoLastQuestion() async {
    if (_activeGame.role == PlayerRole.hider) return;
    final redo = _activeGame.redoQuestionHistory;
    if (redo.isEmpty) return;
    final restored = LobbySyncService.hydrateQuestionsFromGame(
      redo.last,
      _activeGame,
    );
    final nextRedo = redo.sublist(0, redo.length - 1);
    final nextUndo = _pushBoundedHistory(
      _activeGame.undoQuestionHistory,
      _activeGame.questions,
    );
    await _applyQuestionListChange(
      restored,
      undoHistory: nextUndo,
      redoHistory: nextRedo,
    );
  }

  Future<void> clearAllQuestions() async {
    if (_activeGame.role == PlayerRole.hider) return;
    if (_activeGame.questions.isEmpty) return;
    final nextUndo = _pushBoundedHistory(
      _activeGame.undoQuestionHistory,
      _activeGame.questions,
    );
    _hiderPreviewPendingQuestionIds.clear();
    await _applyQuestionListChange(
      const [],
      undoHistory: nextUndo,
      redoHistory: const [],
    );
  }

}
