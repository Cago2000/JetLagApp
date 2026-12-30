part of 'game_controller.dart';

mixin _GameControllerQuestions on _GameControllerBase {
  // ---------------------------------------------------------------------------
  // Questions & Region Elimination
  // ---------------------------------------------------------------------------

  @override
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
    _draftRadarEdge = null;
    _draftRadarRadiusMeters = null;
    _draftRadarIsCustom = false;
    if (_activeQuestionPreview == QuestionMapPreviewType.radar) {
      _activeQuestionPreview = null;
    }
    notifyListeners();
  }

  @override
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
    _draftThermoStartLockedByGps = false;
    _draftThermoTargetMeters = null;
    if (_activeQuestionPreview == QuestionMapPreviewType.thermometer) {
      _activeQuestionPreview = null;
    }
    notifyListeners();
  }

  @override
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
      // Avoid duplicating the full elevation grid inside each question when
      // pre-traced seaLevelPolygons are already available.
      elevationGrid: seaLevelPolygons.isNotEmpty ? null : effectiveGrid,
      seaLevelPolygons: seaLevelPolygons,
      category: category,
      isCloser: isCloser,
      customLabel: customLabel,
      notes: notes,
      answerAvailableAtEpochMs: answerAvailableAtEpochMs,
      isAwaitingHiderGps: isAwaitingHiderGps,
    );
    await _appendQuestion(question);
    _resetDraftAfterQuestionSubmit(
      QuestionMapPreviewType.measuring,
      clearLandmarks: true,
      clearMeasuringCategory: true,
    );
  }

  @override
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
    _resetDraftAfterQuestionSubmit(
      QuestionMapPreviewType.matching,
      clearLandmarks: true,
      clearMatchingContext: true,
    );
  }

  /// Info about [point] built only from data already on the device (loaded
  /// regions, districts, elevation grid, stations). Instant and offline.
  GpsLocationInfo localLocationInfo(GeoPoint point) {
    String? city = findCityForPoint(point)?.name;
    if (city == null) {
      for (final r in _activeGame.selectedRegions) {
        if (r.isCityPlace &&
            r.points.length >= 3 &&
            MapGeometryEngine.isPointInRing(point, r.points)) {
          city = r.name;
          break;
        }
      }
    }

    final polygons = _activeGame.effectiveRegionPolygons;
    final GpsAreaStatus status;
    if (polygons.isEmpty) {
      status = GpsAreaStatus.noArea;
    } else if (MapGeometryEngine.isPointInValidRegion(point, analysis)) {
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
    final needGeo =
        reverseGeocode && (base.city == null || base.district == null);
    final needElev = base.elevationMeters == null;
    if (!needGeo && !needElev) return base;

    final geoFuture = needGeo
        ? _regionSearchService.reverseGeocode(base.position)
        : Future<({String? city, String? district})?>.value(null);
    final elevFuture = needElev
        ? _elevationService.fetchSingleElevation(base.position)
        : Future<double?>.value(base.elevationMeters);
    final (rev, elev) = await (geoFuture, elevFuture).wait;
    return base.copyWith(
      city: base.city ?? rev?.city,
      district: base.district ?? rev?.district,
      elevationMeters: base.elevationMeters ?? elev,
    );
  }

  @override
  DistrictBoundary? findDistrictForPoint(GeoPoint point) =>
      _findBoundaryForPoint(point, _activeGame.districts);

  @override
  DistrictBoundary? findCityForPoint(GeoPoint point) {
    final pool = _activeGame.cities.isNotEmpty
        ? _activeGame.cities
        : _activeGame.effectiveCitiesForMatching;
    return _findBoundaryForPoint(point, pool);
  }

  DistrictBoundary? _findBoundaryForPoint(
    GeoPoint point,
    List<DistrictBoundary> boundaries,
  ) {
    DistrictBoundary? best;
    var bestArea = double.infinity;
    for (final b in boundaries) {
      if (b.points.length >= 3 &&
          MapGeometryEngine.isPointInRing(point, b.points)) {
        final area = _ringApproxAreaSqDeg(b.points);
        if (best == null || area < bestArea) {
          best = b;
          bestArea = area;
        }
      }
    }
    return best;
  }

  static double _ringApproxAreaSqDeg(List<GeoPoint> ring) {
    var sum = 0.0;
    for (var i = 0; i < ring.length; i++) {
      final a = ring[i];
      final b = ring[(i + 1) % ring.length];
      sum += a.longitude * b.latitude - b.longitude * a.latitude;
    }
    return sum.abs() * 0.5;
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

  @override
  Future<void> addDistrictMatchingQuestion({
    required GeoPoint seekerPosition,
    required DistrictBoundary district,
    required bool isSame,
    String notes = '',
    int? answerAvailableAtEpochMs,
    bool isAwaitingHiderGps = false,
  }) =>
      _addAdministrativeBoundaryMatchingQuestion(
        seekerPosition: seekerPosition,
        boundary: district,
        isCityMatch: false,
        isSame: isSame,
        notes: notes,
        answerAvailableAtEpochMs: answerAvailableAtEpochMs,
        isAwaitingHiderGps: isAwaitingHiderGps,
      );

  @override
  Future<void> addCityMatchingQuestion({
    required GeoPoint seekerPosition,
    required DistrictBoundary city,
    required bool isSame,
    String notes = '',
    int? answerAvailableAtEpochMs,
    bool isAwaitingHiderGps = false,
  }) =>
      _addAdministrativeBoundaryMatchingQuestion(
        seekerPosition: seekerPosition,
        boundary: city,
        isCityMatch: true,
        isSame: isSame,
        notes: notes,
        answerAvailableAtEpochMs: answerAvailableAtEpochMs,
        isAwaitingHiderGps: isAwaitingHiderGps,
      );

  Future<void> _addAdministrativeBoundaryMatchingQuestion({
    required GeoPoint seekerPosition,
    required DistrictBoundary boundary,
    required bool isCityMatch,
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
      districtName: boundary.name,
      districtPolygon: List<GeoPoint>.from(boundary.points),
      isCityMatch: isCityMatch,
      notes: notes,
      answerAvailableAtEpochMs: answerAvailableAtEpochMs,
      isAwaitingHiderGps: isAwaitingHiderGps,
    );
    await _appendQuestion(question);
    _resetDraftAfterQuestionSubmit(
      QuestionMapPreviewType.matching,
      clearMatchingContext: true,
    );
  }

  @override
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
    _resetDraftAfterQuestionSubmit(
      QuestionMapPreviewType.matching,
      clearMatchingContext: true,
    );
  }

  @override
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
    _resetDraftAfterQuestionSubmit(
      QuestionMapPreviewType.tentacles,
      clearTentaclesCategory: true,
    );
  }

  void _resetDraftAfterQuestionSubmit(
    QuestionMapPreviewType previewType, {
    bool clearLandmarks = false,
    bool clearMeasuringCategory = false,
    bool clearMatchingContext = false,
    bool clearTentaclesCategory = false,
  }) {
    _draftMeasuringSeeker = null;
    if (clearLandmarks) {
      _draftMeasuringLandmarks.clear();
      _draftMeasuringLandmarkNames.clear();
    }
    if (clearMeasuringCategory) {
      _previewLandmarkCategory = null;
    }
    if (clearMatchingContext) {
      _draftMatchingMode = null;
      _draftMatchingLandmarkCategory = null;
      _draftPreviewDistrict = null;
      _draftPreviewCity = null;
    }
    if (clearTentaclesCategory) {
      _draftPreviewTentacleCategory = null;
    }
    _pendingSeekerReturnSheet = null;
    if (_activeQuestionPreview == previewType) {
      _activeQuestionPreview = null;
    }
    notifyListeners();
  }

  /// Sends a Photo question for tracking & countdown notifications only.
  /// Photo questions are never answered automatically in-app — photos are sent
  /// via external chat messenger. When the timer expires, both Hiders and
  /// Seekers receive a push notification and in-app popup.
  Future<PhotoQuestion> addPhotoQuestion({
    required PhotoCategory category,
    String notes = '',
    int? answerAvailableAtEpochMs,
    math.Random? random,
  }) async {
    final limitMinutes = _activeGame.effectivePhotoTimeLimitMinutes;
    final effectiveWaitMs = answerAvailableAtEpochMs ??
        (_debugDisableQuestionWait
            ? null
            : DateTime.now()
                .add(Duration(minutes: limitMinutes))
                .millisecondsSinceEpoch);
    final rolled = category == PhotoCategory.randomLocation
        ? PhotoQuestion.rollRandomLocation(
            hidingZoneRadiusMeters: _activeGame.effectiveHidingZoneRadiusMeters,
            random: random,
          )
        : null;
    final question = PhotoQuestion(
      id: _uuid.v4(),
      createdAt: DateTime.now(),
      isActive: true,
      category: category,
      timeLimitMinutes: limitMinutes,
      walkDirection: rolled?.walkDirection,
      walkDistanceMeters: rolled?.walkDistanceMeters,
      walkDistancePercent: rolled?.walkDistancePercent,
      photoDirection: rolled?.photoDirection,
      notes: notes,
      answerAvailableAtEpochMs: effectiveWaitMs,
    );
    await _appendQuestion(question);
    return question;
  }

  /// Filters preloaded landmarks of [category] to those within [category.radiusMeters]
  /// of [seekerPosition], sorted nearest-first.
  @override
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

}
