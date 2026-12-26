part of 'game_controller.dart';

mixin _GameControllerRegions on _GameControllerBase {
  // ---------------------------------------------------------------------------
  // Map Placement Tools
  // ---------------------------------------------------------------------------

  void setActiveTool(MapPlacementTool tool) {
    if (isSetupLocked && tool == MapPlacementTool.drawGameArea) {
      return;
    }
    if (tool == MapPlacementTool.drawGameArea &&
        _activeTool != MapPlacementTool.drawGameArea) {
      _draftAreaPoints = List<GeoPoint>.from(_activeGame.gameAreaPoints);
    }
    _activeTool = tool;
    notifyListeners();
  }

  void cancelPlacement() {
    switch (_activeTool) {
      case MapPlacementTool.radarCenter:
      case MapPlacementTool.radarEdge:
        _draftRadarCenter = null;
        _draftRadarEdge = null;
        _draftRadarRadiusMeters = null;
        _draftRadarIsCustom = false;
      case MapPlacementTool.thermometerStart:
      case MapPlacementTool.thermometerEnd:
        _draftThermoStart = null;
        _draftThermoEnd = null;
        _draftThermoStartLockedByGps = false;
        _draftThermoTargetMeters = null;
      case MapPlacementTool.measuringSeeker:
      case MapPlacementTool.measuringLandmark:
        _draftMeasuringSeeker = null;
        _draftMeasuringLandmarks.clear();
        _draftMeasuringLandmarkNames.clear();
        _previewLandmarkCategory = null;
        _draftMatchingMode = null;
        _draftMatchingLandmarkCategory = null;
        _draftPreviewDistrict = null;
        _draftPreviewCity = null;
        _draftPreviewTentacleCategory = null;
        _pendingSeekerReturnSheet = null;
      default:
        break;
    }
    _activeTool = MapPlacementTool.none;
    _draftAreaPoints = [];
    notifyListeners();
  }

  void handleMapTap(GeoPoint point) {
    switch (_activeTool) {
      case MapPlacementTool.none:
        if (_activeQuestionPreview == QuestionMapPreviewType.radar &&
            _draftRadarIsCustom) {
          setDraftRadarEdge(point);
        }
        return;
      case MapPlacementTool.drawGameArea:
        _draftAreaPoints = [..._draftAreaPoints, point];
        notifyListeners();
      case MapPlacementTool.radarCenter:
        setDraftRadarCenter(point);
      case MapPlacementTool.radarEdge:
        // Stay on the map previewing the custom radar size until returning.
        setDraftRadarEdge(point);
      case MapPlacementTool.thermometerStart:
        _draftThermoStart = point;
        _draftThermoStartLockedByGps = false;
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
        final returnToOtherSheet = _pendingSeekerReturnSheet != null &&
            _pendingSeekerReturnSheet != QuestionMapPreviewType.measuring;
        if (returnToOtherSheet) {
          if (_pendingSeekerReturnSheet == QuestionMapPreviewType.matching) {
            if (_draftMatchingMode == MatchingPreviewMode.district) {
              _draftPreviewDistrict = findDistrictForPoint(point);
            } else if (_draftMatchingMode == MatchingPreviewMode.city) {
              _draftPreviewCity = findCityForPoint(point);
            }
          }
          _activeTool = MapPlacementTool.none;
        } else {
          _activeTool = (_draftMeasuringLandmarks.isEmpty &&
                  _previewLandmarkCategory != MeasuringCategory.border &&
                  _previewLandmarkCategory !=
                      MeasuringCategory.coastlineOrWater &&
                  _previewLandmarkCategory != MeasuringCategory.seaLevel)
              ? MapPlacementTool.measuringLandmark
              : MapPlacementTool.none;
        }
        notifyListeners();
      case MapPlacementTool.measuringLandmark:
        _draftMeasuringLandmarks.add(point);
        _draftMeasuringLandmarkNames
            .add('Pin ${_draftMeasuringLandmarks.length}');
        notifyListeners();
      case MapPlacementTool.hidingStation:
        setHidingStation(point);
        _activeTool = MapPlacementTool.none;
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

  void _resetRegionLoadTracking() {
    _stationsNeedsReload = false;
    _railTrackFetchError = null;
    _loadedEmptyRegionAspects.clear();
    _regionDataLoadErrors = const [];
  }

  Future<void> saveDraftGameArea() async {
    if (isSetupLocked || _draftAreaPoints.length < 3) return;
    _resetRegionLoadTracking();
    await _updateActiveGame(
      _activeGame.copyWith(
        gameAreaPoints: _draftAreaPoints,
        selectedRegions: const [],
        cachedLandmarks: const {},
        waterFeatures: const [],
        railTracks: const [],
        clearElevationGrid: true,
      ),
      recompute: true,
    );
    _draftAreaPoints = [];
    _activeTool = MapPlacementTool.none;
    notifyListeners();
  }

  Future<void> setPresetCircleGameArea(GeoPoint center, double radiusMeters) async {
    if (isSetupLocked) return;
    _resetRegionLoadTracking();
    final ring = GeoMath.circleRing(center, radiusMeters, segments: 32);
    await _updateActiveGame(
      _activeGame.copyWith(
        gameAreaPoints: ring,
        selectedRegions: const [],
        cachedLandmarks: const {},
        waterFeatures: const [],
        railTracks: const [],
        clearElevationGrid: true,
      ),
      recompute: true,
    );
    _draftAreaPoints = [];
    _activeTool = MapPlacementTool.none;
    notifyListeners();
  }

  Future<void> setGameAreaPoints(List<GeoPoint> points) async {
    if (isSetupLocked || points.length < 3) return;
    _resetRegionLoadTracking();
    await _updateActiveGame(
      _activeGame.copyWith(
        gameAreaPoints: List<GeoPoint>.from(points),
        selectedRegions: const [],
        cachedLandmarks: const {},
        waterFeatures: const [],
        railTracks: const [],
        clearElevationGrid: true,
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
      final cleanQuery = query.trim();
      if (cleanQuery.isNotEmpty && result.places.isNotEmpty) {
        final firstName = result.places.first.name.trim();
        final tag = firstName.toLowerCase() == cleanQuery.toLowerCase()
            ? firstName
            : cleanQuery;
        _recentRegionSearches = [
          tag,
          ..._recentRegionSearches
              .where((c) => c.toLowerCase() != tag.toLowerCase()),
        ].take(7).toList();
        await _storage.saveRecentRegionSearches(_recentRegionSearches);
      }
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
    if (isSetupLocked) return;
    final points = bufferMeters.abs() >= 1.0
        ? MapGeometryEngine.bufferPolygon(place.boundaryPolygon, bufferMeters)
        : place.boundaryPolygon;
    if (points.length < 3) return;

    final region = SelectedRegion(
      id: place.id,
      name: place.name,
      placeType: place.placeType,
      points: points,
    );

    final updatedRegions = replaceExisting
        ? [region]
        : [
            ..._activeGame.selectedRegions.where((r) => r.id != region.id),
            region,
          ];

    _resetRegionLoadTracking();
    await _updateActiveGame(
      _activeGame.copyWith(
        selectedRegions: updatedRegions,
        gameAreaPoints: updatedRegions.first.points,
        districts: const [],
        cities: const [],
        apiStations: const [],
        cachedLandmarks: const {},
        waterFeatures: const [],
        railTracks: const [],
        clearElevationGrid: true,
        clearStationsFetchedAt: true,
      ),
      recompute: true,
    );
    _draftAreaPoints = [];
    _activeTool = MapPlacementTool.none;
    notifyListeners();
  }

  Future<List<DistrictBoundary>> fetchDistrictsInRegion({
    void Function(String status)? onProgress,
  }) async {
    if (isSetupLocked || _isFetchingDistricts) return _activeGame.districts;
    final selectedPolys = _activeGame.selectedRegions
        .where((r) => r.points.length >= 3)
        .map((r) => r.points)
        .toList();
    final polys = selectedPolys.isNotEmpty
        ? selectedPolys
        : _activeGame.effectiveRegionPolygons;
    if (polys.isEmpty) return const [];

    _isFetchingDistricts = true;
    notifyListeners();
    try {
      final fetched = await _regionSearchService.fetchDistrictsAndCitiesInRegions(
        polys,
        onProgress: onProgress,
      );
      if (_isDisposed) return const [];
      if (_activeGame.effectiveRegionPolygons.isNotEmpty) {
        await _updateActiveGame(
          _activeGame.copyWith(
            districts: fetched.districts,
            cities: fetched.cities,
          ),
          recompute:
              fetched.cities.isNotEmpty || _activeGame.cities.isNotEmpty,
        );
        await _syncActiveRegionsToCache();
      }
      return fetched.districts;
    } finally {
      _isFetchingDistricts = false;
      if (!_isDisposed) {
        notifyListeners();
      }
    }
  }

  @visibleForTesting
  Future<void> setStationsAndDistrictsForTest({
    List<TrainStation>? stations,
    List<DistrictBoundary>? districts,
    List<DistrictBoundary>? cities,
    Map<String, List<LandmarkPin>>? cachedLandmarks,
    List<WaterFeature>? waterFeatures,
    List<RailTrack>? railTracks,
  }) async {
    await _updateActiveGame(
      _activeGame.copyWith(
        apiStations: stations,
        districts: districts,
        cities: cities,
        cachedLandmarks: cachedLandmarks,
        waterFeatures: waterFeatures,
        railTracks: railTracks,
      ),
      recompute: cities != null,
    );
    await _syncActiveRegionsToCache();
    notifyListeners();
  }

  Future<void> removeSelectedRegion(String regionId) async {
    if (isSetupLocked) return;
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
    final filteredCities = remainingPolys.isEmpty
        ? const <DistrictBoundary>[]
        : _activeGame.cities
            .where(
              (c) =>
                  c.points.length >= 3 &&
                  remainingPolys.any(
                    (poly) => MapGeometryEngine.isPointInRing(
                      RegionSearchService.ringCentroid(c.points),
                      poly,
                    ),
                  ),
            )
            .toList();

    final filteredRailTracks = remainingPolys.isEmpty
        ? const <RailTrack>[]
        : _activeGame.railTracks
            .where(
              (t) =>
                  t.points.isNotEmpty &&
                  t.points.any(
                    (pt) => remainingPolys.any(
                      (poly) => MapGeometryEngine.isPointInRing(pt, poly),
                    ),
                  ),
            )
            .toList();

    _resetRegionLoadTracking();
    await _updateActiveGame(
      _activeGame.copyWith(
        selectedRegions: updatedRegions,
        gameAreaPoints:
            updatedRegions.isEmpty ? const [] : updatedRegions.first.points,
        districts: filteredDistricts,
        cities: filteredCities,
        apiStations: filteredStations,
        cachedLandmarks: updatedRegions.isEmpty
            ? const {}
            : _activeGame.cachedLandmarks,
        waterFeatures: updatedRegions.isEmpty
            ? const []
            : _activeGame.waterFeatures,
        railTracks: filteredRailTracks,
        clearElevationGrid: updatedRegions.isEmpty,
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
    if (isSetupLocked) return;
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
    if (isSetupLocked) return;
    _resetRegionLoadTracking();
    await _updateActiveGame(
      _activeGame.copyWith(
        gameAreaPoints: const [],
        selectedRegions: const [],
        districts: const [],
        cities: const [],
        apiStations: const [],
        cachedLandmarks: const {},
        waterFeatures: const [],
        railTracks: const [],
        clearElevationGrid: true,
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
    if (_includeSubwayAndLightRail == value) return;
    _includeSubwayAndLightRail = value;
    if (_activeGame.apiStations.isNotEmpty) {
      _stationsNeedsReload = true;
    }
    notifyListeners();
  }

  Future<StationFetchResult> fetchStationsInRegion({
    bool? includeSubwayAndLightRail,
    StationCategoryFilter? filter,
  }) async {
    if (isSetupLocked) {
      return const StationFetchResult.failure(
        'Game Setup is locked for this game. Start a new game to change stations.',
      );
    }
    if (includeSubwayAndLightRail != null) {
      _includeSubwayAndLightRail = includeSubwayAndLightRail;
    }
    final effectiveFilter = filter ??
        (_includeSubwayAndLightRail
            ? StationCategoryFilter.all
            : StationCategoryFilter.railOnly);
    _isFetchingStations = true;
    _stationFetchError = null;
    notifyListeners();

    final result = await _stationService.fetchStationsInRegions(
      _activeGame.effectiveRegionPolygons,
      includeSubwayAndLightRail:
          effectiveFilter != StationCategoryFilter.railOnly,
      filter: effectiveFilter,
    );

    _isFetchingStations = false;
    if (result.isSuccess) {
      _stationsNeedsReload = false;
      final List<TrainStation> mergedStations;
      switch (effectiveFilter) {
        case StationCategoryFilter.railOnly:
          mergedStations = [
            ...result.stations,
            ..._activeGame.apiStations.where((s) => s.isSubwayOrLightRail),
          ];
          if (result.stations.isEmpty) {
            _loadedEmptyRegionAspects.add('Train Stations');
          } else {
            _loadedEmptyRegionAspects.remove('Train Stations');
          }
        case StationCategoryFilter.subwayAndLightRailOnly:
          final existingRail = _activeGame.apiStations
              .where((s) => !s.isSubwayOrLightRail)
              .toList();
          final existingIds = existingRail.map((s) => s.id).toSet();
          mergedStations = [
            ...existingRail,
            ...result.stations.where((s) => !existingIds.contains(s.id)),
          ];
          if (result.stations.isEmpty) {
            _loadedEmptyRegionAspects.add('Subway & Light Rail');
          } else {
            _loadedEmptyRegionAspects.remove('Subway & Light Rail');
          }
        case StationCategoryFilter.all:
          mergedStations = result.stations;
          if (result.stations.any((s) => !s.isSubwayOrLightRail)) {
            _loadedEmptyRegionAspects.remove('Train Stations');
          }
          if (result.stations.any((s) => s.isSubwayOrLightRail)) {
            _loadedEmptyRegionAspects.remove('Subway & Light Rail');
          }
      }
      await _updateActiveGame(
        _activeGame.copyWith(
          apiStations: mergedStations,
          stationsFetchedAt: DateTime.now(),
          showStationsOnMap: true,
        ),
      );
      await _syncActiveRegionsToCache();
    } else {
      _stationFetchError = result.errorMessage;
    }
    notifyListeners();
    return result;
  }

  Future<StationFetchResult> fetchSubwayAndLightRailInRegion() =>
      fetchStationsInRegion(
        filter: StationCategoryFilter.subwayAndLightRailOnly,
      );

  Future<void> setStationSourceMode(StationSourceMode mode) async {
    if (isSetupLocked) return;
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

  static List<RailTrack> _mergeRailTracks(
    List<RailTrack> existing,
    List<RailTrack> incoming, {
    required bool replaceHeavy,
    required bool replaceLight,
  }) {
    final keptHeavy = replaceHeavy
        ? incoming.where((t) => t.category == RailTrackCategory.heavyRail)
        : existing.where((t) => t.category == RailTrackCategory.heavyRail);
    final keptLight = replaceLight
        ? incoming.where((t) => t.category == RailTrackCategory.lightRail)
        : existing.where((t) => t.category == RailTrackCategory.lightRail);
    return [...keptHeavy, ...keptLight];
  }

  Future<RailTrackFetchResult> fetchRailTracksInRegion({
    StationCategoryFilter? filter,
    bool allowWhenSetupLocked = false,
  }) async {
    if (isSetupLocked && !allowWhenSetupLocked) {
      return const RailTrackFetchResult.failure(
        'Game Setup is locked for this game.',
      );
    }
    if (!_activeGame.hasGameArea) {
      return const RailTrackFetchResult.failure(
        'Define a play region before loading rail lines.',
      );
    }
    final hasLightStations =
        _activeGame.apiStations.any((s) => s.isSubwayOrLightRail);
    final hasHeavyStations =
        _activeGame.apiStations.any((s) => !s.isSubwayOrLightRail);
    final effectiveFilter = filter ??
        (hasLightStations
            ? (hasHeavyStations || _activeGame.apiStations.isEmpty
                ? StationCategoryFilter.all
                : StationCategoryFilter.subwayAndLightRailOnly)
            : StationCategoryFilter.railOnly);

    _isFetchingRailTracks = true;
    _railTrackFetchError = null;
    notifyListeners();

    final result = await _stationService.fetchRailTracksInRegions(
      _activeGame.effectiveRegionPolygons,
      filter: effectiveFilter,
    );

    _isFetchingRailTracks = false;
    if (_isDisposed) return result;
    if (result.isSuccess) {
      final replaceHeavy =
          effectiveFilter != StationCategoryFilter.subwayAndLightRailOnly;
      final replaceLight = effectiveFilter != StationCategoryFilter.railOnly;
      if (replaceHeavy) {
        final hasHeavy = result.tracks
            .any((t) => t.category == RailTrackCategory.heavyRail);
        if (hasHeavy) {
          _loadedEmptyRegionAspects.remove('Rail Lines (Heavy)');
        } else {
          _loadedEmptyRegionAspects.add('Rail Lines (Heavy)');
        }
      }
      if (replaceLight) {
        final hasLight = result.tracks
            .any((t) => t.category == RailTrackCategory.lightRail);
        if (hasLight) {
          _loadedEmptyRegionAspects.remove('Rail Lines (Light)');
        } else {
          _loadedEmptyRegionAspects.add('Rail Lines (Light)');
        }
      }
      final merged = _mergeRailTracks(
        _activeGame.railTracks,
        result.tracks,
        replaceHeavy: replaceHeavy,
        replaceLight: replaceLight,
      );
      await _updateActiveGame(
        _activeGame.copyWith(railTracks: merged),
        recompute: false,
      );
      await _syncActiveRegionsToCache();
    } else {
      _railTrackFetchError = result.errorMessage;
    }
    notifyListeners();
    return result;
  }

  /// Toggles rendering of public-transit rail lines on the map.
  ///
  /// When enabled on a game that hasn't loaded rail tracks yet (e.g. an older
  /// game or a joined lobby), automatically restores from local region cache or
  /// fetches missing tracks from Overpass, including trams/light rail ONLY when
  /// subway/light-rail stations are included in the game.
  Future<void> setShowRailsOnMap(bool show) async {
    _railTrackFetchError = null;
    await _updateActiveGame(
      _activeGame.copyWith(showRailsOnMap: show),
      recompute: false,
    );
    notifyListeners();
    if (!show || !_activeGame.hasGameArea || _isFetchingRailTracks) return;

    final hasLightStations =
        _activeGame.apiStations.any((s) => s.isSubwayOrLightRail);
    final hasHeavyStations =
        _activeGame.apiStations.any((s) => !s.isSubwayOrLightRail);
    final wantLight = hasLightStations;
    final wantHeavy = hasHeavyStations || !hasLightStations;

    var needHeavy = wantHeavy && !isHeavyRailTracksLoadedForRegion;
    var needLight = wantLight && !isLightRailTracksLoadedForRegion;
    if (!needHeavy && !needLight) return;

    final allCached = _cachedEntriesForSelectedRegions();
    if (allCached != null) {
      final restored = <RailTrack>[];
      var restoredHeavy = false;
      var restoredLight = false;
      if (needHeavy &&
          allCached.every(
            (c) => c.railTracks
                .any((t) => t.category == RailTrackCategory.heavyRail),
          )) {
        for (final c in allCached) {
          restored.addAll(
            c.railTracks
                .where((t) => t.category == RailTrackCategory.heavyRail),
          );
        }
        restoredHeavy = true;
        needHeavy = false;
      }
      if (needLight &&
          allCached.every(
            (c) => c.railTracks
                .any((t) => t.category == RailTrackCategory.lightRail),
          )) {
        for (final c in allCached) {
          restored.addAll(
            c.railTracks
                .where((t) => t.category == RailTrackCategory.lightRail),
          );
        }
        restoredLight = true;
        needLight = false;
      }
      if (restored.isNotEmpty) {
        final merged = _mergeRailTracks(
          _activeGame.railTracks,
          restored,
          replaceHeavy: restoredHeavy,
          replaceLight: restoredLight,
        );
        await _updateActiveGame(
          _activeGame.copyWith(railTracks: merged),
          recompute: false,
        );
        notifyListeners();
      }
    }

    if (!needHeavy && !needLight) return;
    final filter = (needHeavy && needLight)
        ? StationCategoryFilter.all
        : (needLight
            ? StationCategoryFilter.subwayAndLightRailOnly
            : StationCategoryFilter.railOnly);
    await fetchRailTracksInRegion(
      filter: filter,
      allowWhenSetupLocked: true,
    );
  }

  Future<void> addCustomStation({
    required String name,
    required GeoPoint location,
  }) async {
    if (isSetupLocked) return;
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
    if (isSetupLocked) return;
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
    if (isSetupLocked) {
      return const StationParseResult(
        stations: [],
        errors: ['Game Setup is locked for this game.'],
      );
    }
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
    if (isSetupLocked) return;
    final updated =
        _activeGame.customStations.where((s) => s.id != stationId).toList();
    await _updateActiveGame(
      _activeGame.copyWith(customStations: updated),
    );
    notifyListeners();
  }

  Future<void> clearCustomStations() async {
    if (isSetupLocked || _activeGame.customStations.isEmpty) return;
    await _updateActiveGame(
      _activeGame.copyWith(customStations: const []),
    );
    notifyListeners();
  }

  Future<void> clearApiStations() async {
    if (isSetupLocked || _activeGame.apiStations.isEmpty) return;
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
    if (_draftRadarEdge != null) {
      final dist = GeoMath.haversineMeters(point, _draftRadarEdge!);
      _draftRadarRadiusMeters = dist < 1.0 ? 1.0 : dist;
      _draftRadarIsCustom = true;
    }
    notifyListeners();
  }

  void setDraftRadarEdge(GeoPoint point, {GeoPoint? centerFallback}) {
    final origin = _draftRadarCenter ??
        centerFallback ??
        effectiveSeekerGroupLocation ??
        currentLocation;
    if (origin == null) return;
    _draftRadarCenter ??= origin;
    _draftRadarEdge = point;
    final dist = GeoMath.haversineMeters(origin, point);
    _draftRadarRadiusMeters = dist < 1.0 ? 1.0 : dist;
    _draftRadarIsCustom = true;
    notifyListeners();
  }

  void setDraftRadarRadius(
    double? meters, {
    bool? isCustom,
    bool clearEdge = false,
  }) {
    final nextCustom = isCustom ?? _draftRadarIsCustom;
    final clearingEdge = clearEdge && _draftRadarEdge != null;
    if (_draftRadarRadiusMeters == meters &&
        _draftRadarIsCustom == nextCustom &&
        !clearingEdge) {
      return;
    }
    _draftRadarRadiusMeters = meters;
    _draftRadarIsCustom = nextCustom;
    if (clearEdge) {
      _draftRadarEdge = null;
    }
    notifyListeners();
  }

  /// Starts Seeker endgame at [stationLocation], de-eliminating all area
  /// inside that station's hiding zone circle while keeping subsequent
  /// endgame questions able to narrow the circle down.
  Future<void> startEndgameAtStation(GeoPoint stationLocation) async {
    if (_activeGame.role != PlayerRole.seeker) return;
    await _updateActiveGame(
      _activeGame.copyWith(
        endgameStation: stationLocation,
        endgameBeforeQuestionIds: {
          for (final q in _activeGame.questions) q.id,
        },
      ),
      recompute: true,
    );
    notifyListeners();
  }

  /// Exits active endgame mode and re-applies full question history.
  Future<void> clearEndgame() async {
    if (_activeGame.endgameStation == null &&
        _activeGame.endgameBeforeQuestionIds.isEmpty) {
      return;
    }
    await _updateActiveGame(
      _activeGame.copyWith(
        clearEndgame: true,
        endgameBeforeQuestionIds: const {},
      ),
      recompute: true,
    );
    notifyListeners();
  }

  /// Clears any unsubmitted Radar center/radius preview from the map.
  void clearDraftRadar() {
    final clearedPreview = _activeQuestionPreview == QuestionMapPreviewType.radar;
    final clearedTool = _activeTool == MapPlacementTool.radarCenter ||
        _activeTool == MapPlacementTool.radarEdge;
    if (_draftRadarCenter == null &&
        _draftRadarEdge == null &&
        _draftRadarRadiusMeters == null &&
        !_draftRadarIsCustom &&
        !clearedPreview &&
        !clearedTool) {
      return;
    }
    _draftRadarCenter = null;
    _draftRadarEdge = null;
    _draftRadarRadiusMeters = null;
    _draftRadarIsCustom = false;
    if (clearedPreview) _activeQuestionPreview = null;
    if (clearedTool) _activeTool = MapPlacementTool.none;
    notifyListeners();
  }

  /// Clears any unsubmitted Thermometer draft markers/lines/circle from the map.
  void clearDraftThermo() {
    final clearedPreview =
        _activeQuestionPreview == QuestionMapPreviewType.thermometer;
    final clearedTool = _activeTool == MapPlacementTool.thermometerStart ||
        _activeTool == MapPlacementTool.thermometerEnd;
    if (_draftThermoStart == null &&
        _draftThermoEnd == null &&
        !_draftThermoStartLockedByGps &&
        _draftThermoTargetMeters == null &&
        !clearedPreview &&
        !clearedTool) {
      return;
    }
    _draftThermoStart = null;
    _draftThermoEnd = null;
    _draftThermoStartLockedByGps = false;
    _draftThermoTargetMeters = null;
    if (clearedPreview) _activeQuestionPreview = null;
    if (clearedTool) _activeTool = MapPlacementTool.none;
    notifyListeners();
  }

  /// Clears any unsubmitted Measuring seeker/landmarks/category draft.
  void clearDraftMeasuring() {
    final clearedPreview =
        _activeQuestionPreview == QuestionMapPreviewType.measuring;
    if (_draftMeasuringSeeker == null &&
        _draftMeasuringLandmarks.isEmpty &&
        _draftMeasuringLandmarkNames.isEmpty &&
        _previewLandmarkCategory == null &&
        !clearedPreview) {
      return;
    }
    _draftMeasuringSeeker = null;
    _draftMeasuringLandmarks.clear();
    _draftMeasuringLandmarkNames.clear();
    _previewLandmarkCategory = null;
    _pendingSeekerReturnSheet = null;
    if (clearedPreview) _activeQuestionPreview = null;
    notifyListeners();
  }

  /// Updates the active Matching draft preview context (e.g. current district
  /// outline or landmark/airport category) without notifying unnecessarily.
  void setDraftMatchingContext({
    MatchingPreviewMode? mode,
    MeasuringCategory? landmarkCategory,
    DistrictBoundary? district,
    DistrictBoundary? city,
  }) {
    final changed = _draftMatchingMode != mode ||
        _draftMatchingLandmarkCategory != landmarkCategory ||
        _draftPreviewDistrict?.id != district?.id ||
        _draftPreviewCity?.id != city?.id;
    if (!changed) return;
    _draftMatchingMode = mode;
    _draftMatchingLandmarkCategory = landmarkCategory;
    _draftPreviewDistrict = district;
    _draftPreviewCity = city;
    notifyListeners();
  }

  /// Clears any unsubmitted Matching preview/draft state from the map.
  void clearDraftMatching() {
    final clearedPreview =
        _activeQuestionPreview == QuestionMapPreviewType.matching;
    if (_draftMeasuringSeeker == null &&
        _draftMatchingMode == null &&
        _draftMatchingLandmarkCategory == null &&
        _draftPreviewDistrict == null &&
        _draftPreviewCity == null &&
        !clearedPreview) {
      return;
    }
    _draftMeasuringSeeker = null;
    _draftMatchingMode = null;
    _draftMatchingLandmarkCategory = null;
    _draftPreviewDistrict = null;
    _draftPreviewCity = null;
    _pendingSeekerReturnSheet = null;
    if (clearedPreview) _activeQuestionPreview = null;
    notifyListeners();
  }

  void setDraftTentacleCategory(TentacleCategory? category) {
    if (_draftPreviewTentacleCategory == category) return;
    _draftPreviewTentacleCategory = category;
    notifyListeners();
  }

  /// Clears any unsubmitted Tentacles preview/draft state from the map.
  void clearDraftTentacles() {
    final clearedPreview =
        _activeQuestionPreview == QuestionMapPreviewType.tentacles;
    if (_draftMeasuringSeeker == null &&
        _draftPreviewTentacleCategory == null &&
        !clearedPreview) {
      return;
    }
    _draftMeasuringSeeker = null;
    _draftPreviewTentacleCategory = null;
    _pendingSeekerReturnSheet = null;
    if (clearedPreview) _activeQuestionPreview = null;
    notifyListeners();
  }

  void setPendingSeekerReturnSheet(QuestionMapPreviewType? sheet) {
    _pendingSeekerReturnSheet = sheet;
  }

  /// Enters map preview mode for [type], hiding the bottom questions panel and
  /// terrain layer switcher while showing a "Go Back" banner.
  void startQuestionPreview(QuestionMapPreviewType type) {
    _activeQuestionPreview = type;
    notifyListeners();
  }

  /// Exits the map preview banner so the user can return to the question sheet
  /// while keeping the draft inputs intact.
  void pauseQuestionPreviewForReopen() {
    if (_activeQuestionPreview == null) return;
    _activeQuestionPreview = null;
    notifyListeners();
  }

  void setDraftThermoStart(GeoPoint point, {bool lockFromGps = false}) {
    _draftThermoStart = point;
    _draftThermoStartLockedByGps = lockFromGps;
    notifyListeners();
  }

  void unlockDraftThermoStart() {
    if (!_draftThermoStartLockedByGps) return;
    _draftThermoStartLockedByGps = false;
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

  void clearDraftMeasuringLandmarks() {
    _draftMeasuringLandmarks.clear();
    _draftMeasuringLandmarkNames.clear();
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
      notifyListeners();
      return true;
    }
    if (category == MeasuringCategory.railStation &&
        _activeGame.activeStations.isNotEmpty) {
      useLoadedStationsAsMeasuringLandmarks();
      return true;
    }
    if (isLandmarkCategoryLoadedForRegion(category)) {
      _draftMeasuringLandmarks.clear();
      _draftMeasuringLandmarkNames.clear();
      notifyListeners();
      return true;
    }
    notifyListeners();
    return false;
  }

  Future<LandmarkFetchResult> fetchMeasuringLandmarks({
    required MeasuringCategory category,
    GeoPoint? seekerPosition,
    String customLabel = '',
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh &&
        category != MeasuringCategory.custom &&
        _activeGame.hasGameArea &&
        isLandmarkCategoryLoadedForRegion(category)) {
      final cached = _activeGame.landmarksForCategory(category);
      _draftMeasuringLandmarks
        ..clear()
        ..addAll(cached.map((l) => l.location));
      _draftMeasuringLandmarkNames
        ..clear()
        ..addAll(cached.map((l) => l.name));
      notifyListeners();
      return LandmarkFetchResult.success(cached);
    }

    _isFetchingLandmarks = true;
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
        await _syncActiveRegionsToCache();
      }
    }
    notifyListeners();
    return result;
  }

  Future<Map<MeasuringCategory, LandmarkFetchResult>>
      preloadLandmarkCategories(
    List<MeasuringCategory> categories, {
    bool onlyMissing = true,
  }) async {
    final results = <MeasuringCategory, LandmarkFetchResult>{};
    if (isSetupLocked || !_activeGame.hasGameArea || categories.isEmpty) {
      return results;
    }

    final toFetch = onlyMissing
        ? categories
            .where((c) => !isLandmarkCategoryLoadedForRegion(c))
            .toList()
        : List<MeasuringCategory>.from(categories);
    for (final c in categories) {
      if (onlyMissing && isLandmarkCategoryLoadedForRegion(c)) {
        results[c] = LandmarkFetchResult.success(
          _activeGame.landmarksForCategory(c),
        );
      }
    }
    if (toFetch.isEmpty) {
      return results;
    }

    _isFetchingLandmarks = true;
    final nextCache = Map<String, List<LandmarkPin>>.from(
      _activeGame.cachedLandmarks,
    );
    var nextWaterFeatures = _activeGame.waterFeatures;
    var nextElevationGrid = _activeGame.elevationGrid;

    for (var i = 0; i < toFetch.length; i++) {
      final category = toFetch[i];
      _landmarkFetchStatus =
          'Loading ${category.label} (${i + 1}/${toFetch.length})...';
      notifyListeners();

      if (i > 0) {
        await Future<void>.delayed(const Duration(milliseconds: 1050));
      }

      if (category == MeasuringCategory.seaLevel) {
        final elevRes = await _elevationService.fetchElevationGrid(
          regionPolygons: _activeGame.effectiveRegionPolygons,
        );
        if (elevRes.isSuccess && elevRes.grid != null) {
          nextElevationGrid = elevRes.grid;
          results[category] = LandmarkFetchResult.success([
            LandmarkPin(
              name: 'Sea Level Elevation',
              location: GeoPoint(
                (elevRes.grid!.minLat + elevRes.grid!.maxLat) / 2,
                (elevRes.grid!.minLng + elevRes.grid!.maxLng) / 2,
              ),
            ),
          ]);
        } else {
          results[category] = LandmarkFetchResult.failure(
            elevRes.errorMessage ?? 'Could not load elevation grid.',
          );
        }
        continue;
      }

      if (category == MeasuringCategory.coastlineOrWater) {
        final waterRes = await _landmarkService.fetchWaterFeatures(
          regionPolygons: _activeGame.effectiveRegionPolygons,
        );
        if (waterRes.isSuccess) {
          nextWaterFeatures = waterRes.features;
          final repPins = [
            for (final wf in waterRes.features)
              if (wf.polylines.isNotEmpty && wf.polylines.first.isNotEmpty)
                LandmarkPin(name: wf.name, location: wf.polylines.first.first),
          ];
          results[category] = LandmarkFetchResult.success(repPins);
        } else {
          results[category] = LandmarkFetchResult.failure(
            waterRes.errorMessage ?? 'Could not load bodies of water.',
          );
        }
        continue;
      }

      final res = await _landmarkService.fetchLandmarks(
        category: category,
        regionPolygons: _activeGame.effectiveRegionPolygons,
      );
      results[category] = res;
      if (res.isSuccess) {
        nextCache[category.name] = res.landmarks;
      }
    }

    await _updateActiveGame(
      _activeGame.copyWith(
        cachedLandmarks: nextCache,
        waterFeatures: nextWaterFeatures,
        elevationGrid: nextElevationGrid,
      ),
    );
    await _syncActiveRegionsToCache();
    _isFetchingLandmarks = false;
    _landmarkFetchStatus = null;
    notifyListeners();
    return results;
  }

  /// Loads all selected region API aspects (Train Stations, Districts,
  /// Landmarks, Bodies of Water, Sea Level) sequentially from a single trigger,
  /// updating [regionDataCurrentAspect], [regionDataLoadStatus], and progress
  /// counters as each aspect runs.
  @override
  Future<RegionDataLoadResult> loadSelectedRegionData({
    bool includeStations = false,
    bool includeSubwayAndLightRail = false,
    bool includeRailLines = false,
    bool includeDistricts = false,
    List<MeasuringCategory> landmarkCategories = const [],
    bool onlyMissing = true,
  }) async {
    final needStations =
        includeStations && (!onlyMissing || !isTrainStationsLoadedForRegion);
    final needSubwayLightRail = includeSubwayAndLightRail &&
        (!onlyMissing || !isSubwayLightRailLoadedForRegion);
    final wantLightRailTracks = includeSubwayAndLightRail ||
        isSubwayLightRailLoadedForRegion;
    final wantHeavyRailTracks = includeStations ||
        isTrainStationsLoadedForRegion ||
        !wantLightRailTracks;
    var needHeavyRailTracks = includeRailLines &&
        wantHeavyRailTracks &&
        (!onlyMissing || !isHeavyRailTracksLoadedForRegion);
    var needLightRailTracks = includeRailLines &&
        wantLightRailTracks &&
        (!onlyMissing || !isLightRailTracksLoadedForRegion);
    final needRailLines = needHeavyRailTracks || needLightRailTracks;
    final needDistricts =
        includeDistricts && (!onlyMissing || !isDistrictsLoadedForRegion);
    final neededLandmarks = onlyMissing
        ? landmarkCategories
            .where((c) => !isLandmarkCategoryLoadedForRegion(c))
            .toList()
        : List<MeasuringCategory>.from(landmarkCategories);

    final total = (needStations ? 1 : 0) +
        (needSubwayLightRail ? 1 : 0) +
        (needRailLines ? 1 : 0) +
        (needDistricts ? 1 : 0) +
        neededLandmarks.length;
    if (isSetupLocked || !_activeGame.hasGameArea || total == 0) {
      return const RegionDataLoadResult();
    }

    _isLoadingRegionData = true;
    _regionDataLoadErrors = const [];
    _stationFetchError = null;
    _railTrackFetchError = null;
    notifyListeners();

    int? stationsFetched;
    int? subwayLightRailFetched;
    int? railTracksFetched;
    int? districtsFetched;
    final landmarkResults = <MeasuringCategory, LandmarkFetchResult>{};
    final errors = <String>[];
    var stepIndex = 0;
    var lastWasOsmCall = false;

    final allCached = _cachedEntriesForSelectedRegions();

    try {
      if (needStations) {
        stepIndex++;
        _regionDataCurrentAspect = 'Train Stations';
        _regionDataLoadStatus = 'Loading Train Stations ($stepIndex/$total)...';
        notifyListeners();

        final cachedRail = (allCached != null &&
                allCached.every(
                  (c) => c.stations.any((s) => !s.isSubwayOrLightRail),
                ))
            ? _dedupStations([
                for (final c in allCached)
                  for (final s in c.stations)
                    if (!s.isSubwayOrLightRail) s,
              ])
            : null;
        if (cachedRail != null) {
          final existingSubway = _activeGame.apiStations
              .where((s) => s.isSubwayOrLightRail)
              .toList();
          await _updateActiveGame(
            _activeGame.copyWith(
              apiStations: [...cachedRail, ...existingSubway],
              stationsFetchedAt: DateTime.now(),
            ),
            recompute: false,
          );
          _loadedEmptyRegionAspects.remove('Train Stations');
          stationsFetched = cachedRail.length;
        } else {
          final res = await fetchStationsInRegion(
            filter: StationCategoryFilter.railOnly,
          );
          if (res.isSuccess) {
            stationsFetched = res.stations.length;
          } else if (res.errorMessage != null) {
            errors.add('Train Stations: ${res.errorMessage}');
          }
          lastWasOsmCall = true;
        }
        notifyListeners();
      }

      if (needSubwayLightRail) {
        stepIndex++;
        _regionDataCurrentAspect = 'Subway & Light Rail';
        _regionDataLoadStatus =
            'Loading Subway & Light Rail ($stepIndex/$total)...';
        notifyListeners();

        final cachedSubway = (allCached != null &&
                allCached.every(
                  (c) => c.stations.any((s) => s.isSubwayOrLightRail),
                ))
            ? _dedupStations([
                for (final c in allCached)
                  for (final s in c.stations)
                    if (s.isSubwayOrLightRail) s,
              ])
            : null;
        if (cachedSubway != null) {
          final existingRail = _activeGame.apiStations
              .where((s) => !s.isSubwayOrLightRail)
              .toList();
          await _updateActiveGame(
            _activeGame.copyWith(
              apiStations: [...existingRail, ...cachedSubway],
              stationsFetchedAt: DateTime.now(),
            ),
            recompute: false,
          );
          _loadedEmptyRegionAspects.remove('Subway & Light Rail');
          subwayLightRailFetched = cachedSubway.length;
        } else {
          if (lastWasOsmCall) {
            await Future<void>.delayed(const Duration(milliseconds: 600));
          }
          final res = await fetchSubwayAndLightRailInRegion();
          if (res.isSuccess) {
            subwayLightRailFetched = res.stations.length;
          } else if (res.errorMessage != null) {
            errors.add('Subway & Light Rail: ${res.errorMessage}');
          }
          lastWasOsmCall = true;
        }
        notifyListeners();
      }

      if (needRailLines) {
        stepIndex++;
        _regionDataCurrentAspect = 'Rail Lines';
        _regionDataLoadStatus = 'Loading Rail Lines ($stepIndex/$total)...';
        notifyListeners();

        var loadedTrackCount = 0;
        if (allCached != null) {
          final restored = <RailTrack>[];
          var restoredHeavy = false;
          var restoredLight = false;
          if (needHeavyRailTracks &&
              allCached.every(
                (c) => c.railTracks
                    .any((t) => t.category == RailTrackCategory.heavyRail),
              )) {
            for (final c in allCached) {
              restored.addAll(
                c.railTracks
                    .where((t) => t.category == RailTrackCategory.heavyRail),
              );
            }
            restoredHeavy = true;
            needHeavyRailTracks = false;
          }
          if (needLightRailTracks &&
              allCached.every(
                (c) => c.railTracks
                    .any((t) => t.category == RailTrackCategory.lightRail),
              )) {
            for (final c in allCached) {
              restored.addAll(
                c.railTracks
                    .where((t) => t.category == RailTrackCategory.lightRail),
              );
            }
            restoredLight = true;
            needLightRailTracks = false;
          }
          if (restored.isNotEmpty) {
            final merged = _mergeRailTracks(
              _activeGame.railTracks,
              restored,
              replaceHeavy: restoredHeavy,
              replaceLight: restoredLight,
            );
            await _updateActiveGame(
              _activeGame.copyWith(
                railTracks: merged,
                showRailsOnMap: true,
              ),
              recompute: false,
            );
            if (restoredHeavy) {
              _loadedEmptyRegionAspects.remove('Rail Lines (Heavy)');
            }
            if (restoredLight) {
              _loadedEmptyRegionAspects.remove('Rail Lines (Light)');
            }
            loadedTrackCount += restored.length;
          }
        }

        if (needHeavyRailTracks || needLightRailTracks) {
          if (lastWasOsmCall) {
            await Future<void>.delayed(const Duration(milliseconds: 600));
          }
          final filter = (needHeavyRailTracks && needLightRailTracks)
              ? StationCategoryFilter.all
              : (needLightRailTracks
                  ? StationCategoryFilter.subwayAndLightRailOnly
                  : StationCategoryFilter.railOnly);
          final res = await fetchRailTracksInRegion(filter: filter);
          if (res.isSuccess) {
            loadedTrackCount += res.tracks.length;
            if (!_activeGame.showRailsOnMap) {
              await _updateActiveGame(
                _activeGame.copyWith(showRailsOnMap: true),
                recompute: false,
              );
            }
          } else if (res.errorMessage != null) {
            errors.add('Rail Lines: ${res.errorMessage}');
          }
          lastWasOsmCall = true;
        }

        if (loadedTrackCount > 0 || errors.isEmpty) {
          railTracksFetched = loadedTrackCount;
        }
        notifyListeners();
      }

      if (needDistricts) {
        stepIndex++;
        _regionDataCurrentAspect = 'Districts';
        _regionDataLoadStatus = 'Loading Districts ($stepIndex/$total)...';
        notifyListeners();

        final canUseCachedDistricts = allCached != null &&
            allCached.every(
              (c) => c.districts.isNotEmpty || c.cities.isNotEmpty,
            );
        if (canUseCachedDistricts) {
          final districtById = <String, DistrictBoundary>{};
          final cityById = <String, DistrictBoundary>{};
          for (final c in allCached) {
            for (final d in c.districts) {
              districtById[d.id] = d;
            }
            for (final city in c.cities) {
              cityById[city.id] = city;
            }
          }
          final restoredDistricts = districtById.values.toList();
          final restoredCities = cityById.values.toList();
          await _updateActiveGame(
            _activeGame.copyWith(
              districts: restoredDistricts,
              cities: restoredCities,
            ),
            recompute:
                restoredCities.isNotEmpty || _activeGame.cities.isNotEmpty,
          );
          districtsFetched = restoredDistricts.length;
          if (restoredDistricts.isEmpty) {
            _loadedEmptyRegionAspects.add('Districts');
          } else {
            _loadedEmptyRegionAspects.remove('Districts');
          }
        } else {
          if (lastWasOsmCall) {
            await Future<void>.delayed(const Duration(milliseconds: 600));
          }
          final fetched = await fetchDistrictsInRegion();
          districtsFetched = fetched.length;
          if (fetched.isEmpty) {
            _loadedEmptyRegionAspects.add('Districts');
          } else {
            _loadedEmptyRegionAspects.remove('Districts');
          }
          lastWasOsmCall = true;
        }
        notifyListeners();
      }

      if (neededLandmarks.isNotEmpty) {
        _isFetchingLandmarks = true;
        final nextCache = Map<String, List<LandmarkPin>>.from(
          _activeGame.cachedLandmarks,
        );
        var nextWaterFeatures = _activeGame.waterFeatures;
        var nextElevationGrid = _activeGame.elevationGrid;

        for (final category in neededLandmarks) {
          final isAwsOnly = category == MeasuringCategory.seaLevel;
          stepIndex++;
          _regionDataCurrentAspect = category.label;
          _regionDataLoadStatus =
              'Loading ${category.label} ($stepIndex/$total)...';
          _landmarkFetchStatus = _regionDataLoadStatus;
          notifyListeners();

          if (category == MeasuringCategory.seaLevel) {
            final cachedGrid = (allCached != null &&
                    allCached.length == 1 &&
                    allCached.first.elevationGrid != null &&
                    allCached.first.elevationGrid!.isValid)
                ? allCached.first.elevationGrid
                : null;
            if (cachedGrid != null) {
              nextElevationGrid = cachedGrid;
              landmarkResults[category] = LandmarkFetchResult.success([
                LandmarkPin(
                  name: 'Sea Level Elevation',
                  location: GeoPoint(
                    (cachedGrid.minLat + cachedGrid.maxLat) / 2,
                    (cachedGrid.minLng + cachedGrid.maxLng) / 2,
                  ),
                ),
              ]);
            } else {
              final elevRes = await _elevationService.fetchElevationGrid(
                regionPolygons: _activeGame.effectiveRegionPolygons,
              );
              if (elevRes.isSuccess && elevRes.grid != null) {
                nextElevationGrid = elevRes.grid;
                landmarkResults[category] = LandmarkFetchResult.success([
                  LandmarkPin(
                    name: 'Sea Level Elevation',
                    location: GeoPoint(
                      (elevRes.grid!.minLat + elevRes.grid!.maxLat) / 2,
                      (elevRes.grid!.minLng + elevRes.grid!.maxLng) / 2,
                    ),
                  ),
                ]);
              } else {
                final err = elevRes.errorMessage ?? 'Could not load elevation.';
                landmarkResults[category] = LandmarkFetchResult.failure(err);
                errors.add('${category.label}: $err');
              }
            }
            lastWasOsmCall = false;
          } else if (category == MeasuringCategory.coastlineOrWater) {
            final canUseCachedWater = allCached != null &&
                allCached.every((c) => c.waterFeatures.isNotEmpty);
            if (canUseCachedWater) {
              final waterById = <String, WaterFeature>{};
              for (final c in allCached) {
                for (final wf in c.waterFeatures) {
                  waterById[wf.id] = wf;
                }
              }
              nextWaterFeatures = waterById.values.toList();
              _loadedEmptyRegionAspects.remove(category.name);
              final repPins = [
                for (final wf in nextWaterFeatures)
                  if (wf.polylines.isNotEmpty && wf.polylines.first.isNotEmpty)
                    LandmarkPin(
                      name: wf.name,
                      location: wf.polylines.first.first,
                    ),
              ];
              landmarkResults[category] = LandmarkFetchResult.success(repPins);
            } else {
              if (lastWasOsmCall && !isAwsOnly) {
                await Future<void>.delayed(const Duration(milliseconds: 1050));
              }
              final waterRes = await _landmarkService.fetchWaterFeatures(
                regionPolygons: _activeGame.effectiveRegionPolygons,
              );
              if (waterRes.isSuccess) {
                nextWaterFeatures = waterRes.features;
                if (waterRes.features.isEmpty) {
                  _loadedEmptyRegionAspects.add(category.name);
                } else {
                  _loadedEmptyRegionAspects.remove(category.name);
                }
                final repPins = [
                  for (final wf in waterRes.features)
                    if (wf.polylines.isNotEmpty &&
                        wf.polylines.first.isNotEmpty)
                      LandmarkPin(
                        name: wf.name,
                        location: wf.polylines.first.first,
                      ),
                ];
                landmarkResults[category] =
                    LandmarkFetchResult.success(repPins);
              } else {
                final err =
                    waterRes.errorMessage ?? 'Could not load bodies of water.';
                landmarkResults[category] = LandmarkFetchResult.failure(err);
                errors.add('${category.label}: $err');
              }
              lastWasOsmCall = true;
            }
          } else {
            final canUseCachedPins = allCached != null &&
                allCached.every(
                  (c) => (c.landmarks[category.name]?.isNotEmpty ?? false),
                );
            if (canUseCachedPins) {
              final seen = <LandmarkPin>{};
              final mergedPins = <LandmarkPin>[];
              for (final c in allCached) {
                for (final p in c.landmarks[category.name] ?? const <LandmarkPin>[]) {
                  if (seen.add(p)) mergedPins.add(p);
                }
              }
              nextCache[category.name] = mergedPins;
              landmarkResults[category] =
                  LandmarkFetchResult.success(mergedPins);
            } else {
              if (lastWasOsmCall && !isAwsOnly) {
                await Future<void>.delayed(const Duration(milliseconds: 1050));
              }
              final res = await _landmarkService.fetchLandmarks(
                category: category,
                regionPolygons: _activeGame.effectiveRegionPolygons,
              );
              landmarkResults[category] = res;
              if (res.isSuccess) {
                nextCache[category.name] = res.landmarks;
              } else if (res.errorMessage != null) {
                errors.add('${category.label}: ${res.errorMessage}');
              }
              lastWasOsmCall = true;
            }
          }

          await _updateActiveGame(
            _activeGame.copyWith(
              cachedLandmarks: nextCache,
              waterFeatures: nextWaterFeatures,
              elevationGrid: nextElevationGrid,
            ),
            persist: false,
          );
          notifyListeners();
        }
        await _persist();
        await _syncActiveRegionsToCache();
        _isFetchingLandmarks = false;
        _landmarkFetchStatus = null;
      }
    } finally {
      _isLoadingRegionData = false;
      _isFetchingLandmarks = false;
      _regionDataCurrentAspect = null;
      _regionDataLoadStatus = null;
      _landmarkFetchStatus = null;
      _regionDataLoadErrors = errors;
      if (!_isDisposed) {
        notifyListeners();
      }
    }

    return RegionDataLoadResult(
      stationsFetched: stationsFetched,
      subwayLightRailFetched: subwayLightRailFetched,
      railTracksFetched: railTracksFetched,
      districtsFetched: districtsFetched,
      landmarkResults: landmarkResults,
      errors: errors,
    );
  }

  /// Clears all API-loaded region data (API stations, districts, landmarks,
  /// bodies of water, rail lines, and elevation grid) while keeping any custom
  /// station list.
  Future<void> clearAllLoadedRegionData() async {
    if (isSetupLocked) return;
    _stationsNeedsReload = false;
    _railTrackFetchError = null;
    _loadedEmptyRegionAspects.clear();
    final hadCities = _activeGame.cities.isNotEmpty;
    await _updateActiveGame(
      _activeGame.copyWith(
        apiStations: const [],
        districts: const [],
        cities: const [],
        cachedLandmarks: const {},
        waterFeatures: const [],
        railTracks: const [],
        clearElevationGrid: true,
        clearStationsFetchedAt: true,
      ),
      recompute: hadCities,
    );
    _regionDataLoadErrors = const [];
    notifyListeners();
  }

  /// Ensures the compact 20×20 elevation grid is loaded (lazily fetching it if
  /// not preloaded during Game Setup) so Sea Level questions can clip the map.
  @override
  Future<ElevationGrid?> ensureElevationGridLoaded() async {
    if (_activeGame.hasElevationGrid) return _activeGame.elevationGrid;
    if (!_activeGame.hasGameArea) return null;
    final res = await _elevationService.fetchElevationGrid(
      regionPolygons: _activeGame.effectiveRegionPolygons,
    );
    if (!res.isSuccess || res.grid == null) return null;
    await _updateActiveGame(_activeGame.copyWith(elevationGrid: res.grid));
    await _syncActiveRegionsToCache();
    return res.grid;
  }

  /// Terrain layers that currently have data loaded. [MapTerrainLayer.standard]
  /// is always available; [MapTerrainLayer.seaLevel] only when the game has an
  /// elevation grid.
  List<MapTerrainLayer> get availableTerrainLayers => [
        MapTerrainLayer.standard,
        if (_activeGame.hasElevationGrid) MapTerrainLayer.seaLevel,
      ];

  /// The selected layer, falling back to Standard if its data is not loaded
  /// (visual only, not persisted).
  MapTerrainLayer get terrainLayer =>
      availableTerrainLayers.contains(_terrainLayer)
          ? _terrainLayer
          : MapTerrainLayer.standard;

  /// Switches the map terrain layer; ignored if that layer has no data loaded.
  void setTerrainLayer(MapTerrainLayer layer) {
    if (!availableTerrainLayers.contains(layer)) return;
    _terrainLayer = layer;
    notifyListeners();
  }

  /// Fetches exact elevation in meters for [point], falling back to the cached
  /// game elevation grid if offline.
  Future<double?> fetchElevationMeters(GeoPoint point) async {
    final live = await _elevationService.fetchSingleElevation(point);
    if (live != null) return live;
    return _activeGame.elevationGrid?.sampleMeters(point);
  }

  @override
  void clearQuestionDrafts() {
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
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Offline Cached Region / City Data Management
  // ---------------------------------------------------------------------------

  @override
  Future<void> _seedCachedRegionsFromGames() async {
    var added = false;
    for (final game in _games) {
      if (_mergeGameRegionsIntoCache(game)) {
        added = true;
      }
    }
    if (added) {
      await _storage.saveCachedRegions(_cachedRegions);
    }
  }

  Future<void> _syncActiveRegionsToCache() async {
    if (_mergeGameRegionsIntoCache(_activeGame)) {
      await _storage.saveCachedRegions(_cachedRegions);
    }
  }

  bool _mergeGameRegionsIntoCache(JetLagGame game) {
    if (game.selectedRegions.isEmpty) return false;
    final hasAnyData = game.apiStations.isNotEmpty ||
        game.districts.isNotEmpty ||
        game.cities.isNotEmpty ||
        game.cachedLandmarks.isNotEmpty ||
        game.waterFeatures.isNotEmpty ||
        game.railTracks.isNotEmpty ||
        game.elevationGrid != null;
    if (!hasAnyData) return false;

    final singleRegion = game.selectedRegions.length == 1;
    var changed = false;
    for (final r in game.selectedRegions) {
      bool pointInRegion(GeoPoint pt) =>
          singleRegion ||
          (r.points.length >= 3 && MapGeometryEngine.isPointInRing(pt, r.points));

      final stations = [
        for (final s in game.apiStations)
          if (pointInRegion(s.location)) s,
      ];
      final districts = [
        for (final d in game.districts)
          if (singleRegion ||
              (d.points.length >= 3 &&
                  pointInRegion(RegionSearchService.ringCentroid(d.points))))
            d,
      ];
      final cities = [
        for (final c in game.cities)
          if (singleRegion ||
              (c.points.length >= 3 &&
                  pointInRegion(RegionSearchService.ringCentroid(c.points))))
            c,
      ];
      final landmarks = <String, List<LandmarkPin>>{};
      game.cachedLandmarks.forEach((catKey, pins) {
        final filtered = [
          for (final p in pins)
            if (pointInRegion(p.location)) p,
        ];
        if (filtered.isNotEmpty) {
          landmarks[catKey] = filtered;
        }
      });
      final water = [
        for (final wf in game.waterFeatures)
          if (singleRegion ||
              (wf.polylines.isNotEmpty &&
                  wf.polylines.first.isNotEmpty &&
                  pointInRegion(wf.polylines.first.first)))
            wf,
      ];
      final rails = [
        for (final rt in game.railTracks)
          if (singleRegion ||
              (rt.points.isNotEmpty &&
                  rt.points.any(pointInRegion)))
            rt,
      ];

      final idx = _cachedRegions.indexWhere((c) => c.id == r.id);
      final existing = idx >= 0 ? _cachedRegions[idx] : null;
      final newRail = stations.where((s) => !s.isSubwayOrLightRail).toList();
      final newSubway = stations.where((s) => s.isSubwayOrLightRail).toList();
      final mergedStations = [
        ...(newRail.isNotEmpty
            ? newRail
            : (existing?.stations
                    .where((s) => !s.isSubwayOrLightRail)
                    .toList() ??
                const <TrainStation>[])),
        ...(newSubway.isNotEmpty
            ? newSubway
            : (existing?.stations
                    .where((s) => s.isSubwayOrLightRail)
                    .toList() ??
                const <TrainStation>[])),
      ];
      final newHeavyTracks = rails
          .where((t) => t.category == RailTrackCategory.heavyRail)
          .toList();
      final newLightTracks = rails
          .where((t) => t.category == RailTrackCategory.lightRail)
          .toList();
      final mergedRailTracks = [
        ...(newHeavyTracks.isNotEmpty
            ? newHeavyTracks
            : (existing?.railTracks
                    .where((t) => t.category == RailTrackCategory.heavyRail)
                    .toList() ??
                const <RailTrack>[])),
        ...(newLightTracks.isNotEmpty
            ? newLightTracks
            : (existing?.railTracks
                    .where((t) => t.category == RailTrackCategory.lightRail)
                    .toList() ??
                const <RailTrack>[])),
      ];
      final mergedLandmarks = <String, List<LandmarkPin>>{
        if (existing != null) ...existing.landmarks,
        ...landmarks,
      };
      final entry = CachedRegionData(
        id: r.id,
        name: existing?.name ?? r.name,
        placeType: r.placeType,
        points: List<GeoPoint>.from(r.points),
        updatedAt: DateTime.now(),
        stations: mergedStations,
        districts: districts.isNotEmpty
            ? districts
            : (existing?.districts ?? const []),
        cities: cities.isNotEmpty ? cities : (existing?.cities ?? const []),
        landmarks: mergedLandmarks,
        waterFeatures: water.isNotEmpty
            ? water
            : (existing?.waterFeatures ?? const []),
        railTracks: mergedRailTracks,
        elevationGrid: game.elevationGrid ?? existing?.elevationGrid,
      );
      if (!entry.hasLoadedData) continue;

      if (idx >= 0) {
        _cachedRegions[idx] = entry;
      } else {
        _cachedRegions.insert(0, entry);
      }
      changed = true;
    }
    if (changed) {
      _cachedRegions.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    }
    return changed;
  }

  /// Returns the cached entry for every currently selected region if all of
  /// them exist in [_cachedRegions]; otherwise returns `null`.
  List<CachedRegionData>? _cachedEntriesForSelectedRegions() {
    final regions = _activeGame.selectedRegions;
    if (regions.isEmpty) return null;
    final found = <CachedRegionData>[];
    for (final r in regions) {
      final cached = _cachedRegions.where((c) => c.id == r.id).firstOrNull;
      if (cached == null) return null;
      found.add(cached);
    }
    return found;
  }

  static List<TrainStation> _dedupStations(List<TrainStation> items) {
    final byId = <String, TrainStation>{};
    for (final s in items) {
      byId[s.id] = s;
    }
    return byId.values.toList();
  }

  ({
    List<TrainStation> stations,
    List<DistrictBoundary> districts,
    List<DistrictBoundary> cities,
    Map<String, List<LandmarkPin>> landmarks,
    List<WaterFeature> waterFeatures,
    List<RailTrack> railTracks,
    ElevationGrid? elevationGrid,
  }) _restoreDataFromCachedRegions(List<SelectedRegion> regions) {
    final stationById = <String, TrainStation>{};
    final districtById = <String, DistrictBoundary>{};
    final cityById = <String, DistrictBoundary>{};
    final landmarks = <String, List<LandmarkPin>>{};
    final landmarkSeen = <String, Set<LandmarkPin>>{};
    final waterById = <String, WaterFeature>{};
    final railTracks = <RailTrack>[];
    ElevationGrid? elev;

    for (final r in regions) {
      final cached = _cachedRegions.where((c) => c.id == r.id).firstOrNull;
      if (cached == null) continue;
      for (final s in cached.stations) {
        stationById[s.id] = s;
      }
      for (final d in cached.districts) {
        districtById[d.id] = d;
      }
      for (final c in cached.cities) {
        cityById[c.id] = c;
      }
      cached.landmarks.forEach((cat, pins) {
        final target = landmarks.putIfAbsent(cat, () => <LandmarkPin>[]);
        final seen = landmarkSeen.putIfAbsent(cat, () => <LandmarkPin>{});
        for (final p in pins) {
          if (seen.add(p)) target.add(p);
        }
      });
      for (final wf in cached.waterFeatures) {
        waterById[wf.id] = wf;
      }
      railTracks.addAll(cached.railTracks);
      elev ??= cached.elevationGrid;
    }

    return (
      stations: stationById.values.toList(),
      districts: districtById.values.toList(),
      cities: cityById.values.toList(),
      landmarks: landmarks,
      waterFeatures: waterById.values.toList(),
      railTracks: railTracks,
      elevationGrid: elev,
    );
  }

  Future<void> _updateCachedRegion(
    String regionId,
    CachedRegionData Function(CachedRegionData current) transform, {
    bool invalidateHttpCache = true,
  }) async {
    final idx = _cachedRegions.indexWhere((r) => r.id == regionId);
    if (idx < 0) return;
    final updated = transform(_cachedRegions[idx]).copyWith(
      updatedAt: DateTime.now(),
    );
    _cachedRegions[idx] = updated;
    await _storage.saveCachedRegions(_cachedRegions);
    if (invalidateHttpCache) {
      unawaited(_apiCache.clearAll());
    }
    await _syncActiveGameWithCachedRegions(updatedRegion: updated);
    notifyListeners();
  }

  Future<void> _syncActiveGameWithCachedRegions({
    CachedRegionData? updatedRegion,
  }) async {
    if (isSetupLocked) return;
    final regions = _activeGame.selectedRegions;
    if (regions.isEmpty) return;

    var updatedRegions = regions;
    if (updatedRegion != null) {
      updatedRegions = [
        for (final r in regions)
          if (r.id == updatedRegion.id)
            r.copyWith(name: updatedRegion.name)
          else
            r,
      ];
    }
    final touchesActive = updatedRegion == null ||
        regions.any((r) => r.id == updatedRegion.id);
    if (!touchesActive) return;

    final restored = _restoreDataFromCachedRegions(updatedRegions);
    final hadRail = _activeGame.apiStations.any((s) => !s.isSubwayOrLightRail);
    final hadSubway = _activeGame.apiStations.any((s) => s.isSubwayOrLightRail);
    final nextStations = [
      if (hadRail) ...restored.stations.where((s) => !s.isSubwayOrLightRail),
      if (hadSubway) ...restored.stations.where((s) => s.isSubwayOrLightRail),
    ];
    final nextDistricts =
        _activeGame.districts.isNotEmpty ? restored.districts : const <DistrictBoundary>[];
    final nextCities =
        _activeGame.cities.isNotEmpty ? restored.cities : const <DistrictBoundary>[];
    final nextLandmarks = <String, List<LandmarkPin>>{
      for (final catKey in _activeGame.cachedLandmarks.keys)
        if (restored.landmarks.containsKey(catKey))
          catKey: restored.landmarks[catKey]!,
    };
    final nextWater = _activeGame.waterFeatures.isNotEmpty
        ? restored.waterFeatures
        : const <WaterFeature>[];
    final hadHeavyRails = _activeGame.hasHeavyRailTracks;
    final hadLightRails = _activeGame.hasLightRailTracks;
    final nextRailTracks = [
      if (hadHeavyRails)
        ...restored.railTracks
            .where((t) => t.category == RailTrackCategory.heavyRail),
      if (hadLightRails)
        ...restored.railTracks
            .where((t) => t.category == RailTrackCategory.lightRail),
    ];
    final nextElev =
        _activeGame.elevationGrid != null ? restored.elevationGrid : null;

    final citiesChanged = nextCities.length != _activeGame.cities.length ||
        !nextCities.every(
          (c) => _activeGame.cities.any((prev) => prev.id == c.id),
        );
    await _updateActiveGame(
      _activeGame.copyWith(
        selectedRegions: updatedRegions,
        apiStations: nextStations,
        districts: nextDistricts,
        cities: nextCities,
        cachedLandmarks: nextLandmarks,
        waterFeatures: nextWater,
        railTracks: nextRailTracks,
        elevationGrid: nextElev,
        clearElevationGrid: nextElev == null,
      ),
      recompute: citiesChanged,
    );
  }

  Future<void> renameCachedRegion(String regionId, String newName) async {
    final clean = newName.trim();
    if (clean.isEmpty) return;
    final oldName = _cachedRegions
        .where((r) => r.id == regionId)
        .firstOrNull
        ?.name;
    await _updateCachedRegion(
      regionId,
      (c) => c.copyWith(name: clean),
      invalidateHttpCache: false,
    );
    if (oldName != null && oldName != clean) {
      final updatedRecent = _recentRegionSearches
          .map((q) => q == oldName ? clean : q)
          .toList();
      _recentRegionSearches = updatedRecent;
      await _storage.saveRecentRegionSearches(updatedRecent);
      notifyListeners();
    }
  }

  Future<void> deleteCachedRegion(String regionId) async {
    final existed = _cachedRegions.any((r) => r.id == regionId);
    if (!existed) return;
    _cachedRegions.removeWhere((r) => r.id == regionId);
    notifyListeners();
    await _storage.saveCachedRegions(_cachedRegions);
    await _apiCache.clearAll();
    if (!isSetupLocked &&
        _activeGame.selectedRegions.any((r) => r.id == regionId)) {
      await _syncActiveGameWithCachedRegions();
    }
    notifyListeners();
  }

  Future<void> clearAllCachedData() async {
    _cachedRegions.clear();
    _loadedEmptyRegionAspects.clear();
    notifyListeners();
    await _storage.saveCachedRegions(const []);
    await _apiCache.clearAll();
    if (!isSetupLocked && _activeGame.hasGameArea) {
      final hadCities = _activeGame.cities.isNotEmpty;
      await _updateActiveGame(
        _activeGame.copyWith(
          apiStations: const [],
          districts: const [],
          cities: const [],
          cachedLandmarks: const {},
          waterFeatures: const [],
          railTracks: const [],
          clearElevationGrid: true,
          clearStationsFetchedAt: true,
        ),
        recompute: hadCities,
      );
      notifyListeners();
    }
  }

  Future<void> renameCachedStation(
    String regionId,
    String stationId,
    String newName, {
    GeoPoint? location,
  }) async {
    final clean = newName.trim();
    if (clean.isEmpty) return;
    await _updateCachedRegion(
      regionId,
      (c) => c.copyWith(
        stations: [
          for (final s in c.stations)
            if (s.id == stationId)
              s.copyWith(name: clean, location: location ?? s.location)
            else
              s,
        ],
      ),
    );
  }

  Future<void> deleteCachedStation(String regionId, String stationId) =>
      _updateCachedRegion(
        regionId,
        (c) => c.copyWith(
          stations: c.stations.where((s) => s.id != stationId).toList(),
        ),
      );

  Future<void> clearCachedRegionStations(String regionId) =>
      _updateCachedRegion(
        regionId,
        (c) => c.copyWith(stations: const []),
      );

  Future<void> renameCachedDistrict(
    String regionId,
    String districtId,
    String newName,
  ) async {
    final clean = newName.trim();
    if (clean.isEmpty) return;
    await _updateCachedRegion(
      regionId,
      (c) => c.copyWith(
        districts: [
          for (final d in c.districts)
            if (d.id == districtId)
              DistrictBoundary(id: d.id, name: clean, points: d.points)
            else
              d,
        ],
      ),
    );
  }

  Future<void> deleteCachedDistrict(String regionId, String districtId) =>
      _updateCachedRegion(
        regionId,
        (c) => c.copyWith(
          districts: c.districts.where((d) => d.id != districtId).toList(),
        ),
      );

  Future<void> clearCachedRegionDistricts(String regionId) =>
      _updateCachedRegion(
        regionId,
        (c) => c.copyWith(districts: const []),
      );

  Future<void> renameCachedCity(
    String regionId,
    String cityId,
    String newName,
  ) async {
    final clean = newName.trim();
    if (clean.isEmpty) return;
    await _updateCachedRegion(
      regionId,
      (c) => c.copyWith(
        cities: [
          for (final ct in c.cities)
            if (ct.id == cityId)
              DistrictBoundary(id: ct.id, name: clean, points: ct.points)
            else
              ct,
        ],
      ),
    );
  }

  Future<void> deleteCachedCity(String regionId, String cityId) =>
      _updateCachedRegion(
        regionId,
        (c) => c.copyWith(
          cities: c.cities.where((ct) => ct.id != cityId).toList(),
        ),
      );

  Future<void> clearCachedRegionCities(String regionId) =>
      _updateCachedRegion(
        regionId,
        (c) => c.copyWith(cities: const []),
      );

  Future<void> renameCachedLandmark(
    String regionId,
    String categoryKey,
    int index,
    String newName, {
    GeoPoint? location,
  }) async {
    final clean = newName.trim();
    if (clean.isEmpty) return;
    await _updateCachedRegion(regionId, (c) {
      final list = List<LandmarkPin>.from(c.landmarks[categoryKey] ?? const []);
      if (index < 0 || index >= list.length) return c;
      list[index] = LandmarkPin(
        name: clean,
        location: location ?? list[index].location,
      );
      final next = Map<String, List<LandmarkPin>>.from(c.landmarks)
        ..[categoryKey] = list;
      return c.copyWith(landmarks: next);
    });
  }

  Future<void> deleteCachedLandmark(
    String regionId,
    String categoryKey,
    int index,
  ) =>
      _updateCachedRegion(regionId, (c) {
        final list = List<LandmarkPin>.from(c.landmarks[categoryKey] ?? const []);
        if (index < 0 || index >= list.length) return c;
        list.removeAt(index);
        final next = Map<String, List<LandmarkPin>>.from(c.landmarks);
        if (list.isEmpty) {
          next.remove(categoryKey);
        } else {
          next[categoryKey] = list;
        }
        return c.copyWith(landmarks: next);
      });

  Future<void> clearCachedRegionLandmarkCategory(
    String regionId,
    String categoryKey,
  ) =>
      _updateCachedRegion(regionId, (c) {
        final next = Map<String, List<LandmarkPin>>.from(c.landmarks)
          ..remove(categoryKey);
        return c.copyWith(landmarks: next);
      });

  Future<void> renameCachedWaterFeature(
    String regionId,
    int index,
    String newName,
  ) async {
    final clean = newName.trim();
    if (clean.isEmpty) return;
    await _updateCachedRegion(regionId, (c) {
      final list = List<WaterFeature>.from(c.waterFeatures);
      if (index < 0 || index >= list.length) return c;
      final old = list[index];
      list[index] = WaterFeature(
        id: old.id,
        name: clean,
        polylines: old.polylines,
      );
      return c.copyWith(waterFeatures: list);
    });
  }

  Future<void> deleteCachedWaterFeature(String regionId, int index) =>
      _updateCachedRegion(regionId, (c) {
        final list = List<WaterFeature>.from(c.waterFeatures);
        if (index < 0 || index >= list.length) return c;
        list.removeAt(index);
        return c.copyWith(waterFeatures: list);
      });

  Future<void> clearCachedRegionWaterFeatures(String regionId) =>
      _updateCachedRegion(
        regionId,
        (c) => c.copyWith(waterFeatures: const []),
      );

  Future<void> clearCachedRegionElevation(String regionId) =>
      _updateCachedRegion(
        regionId,
        (c) => c.copyWith(clearElevationGrid: true),
      );

  Future<void> clearCachedRegionRailTracks(String regionId) =>
      _updateCachedRegion(
        regionId,
        (c) => c.copyWith(railTracks: const []),
      );
}
