part of 'game_controller.dart';

/// Offline cached region/city dataset management and synchronization with the
/// active game setup.
mixin _GameControllerCache on _GameControllerBase {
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

  @override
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
          (r.points.length >= 3 &&
              MapGeometryEngine.isPointInRing(pt, r.points));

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
              (rt.points.isNotEmpty && rt.points.any(pointInRegion)))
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
        country: r.country.trim().isNotEmpty
            ? r.country.trim()
            : (existing?.country ?? ''),
        state: r.state.trim().isNotEmpty
            ? r.state.trim()
            : (existing?.state ?? ''),
        points: List<GeoPoint>.from(r.points),
        updatedAt: DateTime.now(),
        stations: mergedStations,
        districts: districts.isNotEmpty
            ? districts
            : (existing?.districts ?? const []),
        cities: const [],
        landmarks: mergedLandmarks,
        waterFeatures: water.isNotEmpty
            ? water
            : (existing?.waterFeatures ?? const []),
        railTracks: mergedRailTracks,
        elevationGrid: singleRegion
            ? (game.elevationGrid ?? existing?.elevationGrid)
            : (existing?.elevationGrid ?? game.elevationGrid),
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
  @override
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
    final touchesActive =
        updatedRegion == null || regions.any((r) => r.id == updatedRegion.id);
    if (!touchesActive) return;

    final restored = _restoreDataFromCachedRegions(updatedRegions);
    final hadRail = _activeGame.apiStations.any((s) => !s.isSubwayOrLightRail);
    final hadSubway = _activeGame.apiStations.any((s) => s.isSubwayOrLightRail);
    final nextStations = [
      if (hadRail) ...restored.stations.where((s) => !s.isSubwayOrLightRail),
      if (hadSubway) ...restored.stations.where((s) => s.isSubwayOrLightRail),
    ];
    final nextDistricts = _activeGame.districts.isNotEmpty
        ? restored.districts
        : const <DistrictBoundary>[];
    final nextCities = _activeGame.cities.isNotEmpty
        ? restored.cities
        : const <DistrictBoundary>[];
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
    final oldName =
        _cachedRegions.where((r) => r.id == regionId).firstOrNull?.name;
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

  Future<void> deleteCachedRegion(String regionId) =>
      deleteCachedRegions([regionId]);

  /// Deletes all cached cities whose IDs are in [regionIds] in one storage write.
  Future<void> deleteCachedRegions(Iterable<String> regionIds) async {
    final ids = regionIds.toSet();
    if (ids.isEmpty) return;
    final before = _cachedRegions.length;
    _cachedRegions.removeWhere((r) => ids.contains(r.id));
    if (_cachedRegions.length == before) return;
    notifyListeners();
    await _storage.saveCachedRegions(_cachedRegions);
    await _apiCache.clearAll();
    if (!isSetupLocked &&
        _activeGame.selectedRegions.any((r) => ids.contains(r.id))) {
      await _syncActiveGameWithCachedRegions();
    }
    notifyListeners();
  }

  /// Lazily backfills missing `country` / `state` metadata for previously
  /// cached cities via Nominatim reverse geocoding so they appear inside the
  /// Country → State → City hierarchy in Cached Data.
  Future<void> backfillCachedRegionLocations() async {
    final candidates = [
      for (final r in _cachedRegions)
        if (r.country.trim().isEmpty && r.points.length >= 3) r,
    ];
    if (candidates.isEmpty) return;
    var changed = false;
    for (final item in candidates) {
      if (_isDisposed) return;
      final centroid = GeoMath.ringCentroid(item.points);
      final meta = await _regionSearchService.reverseGeocodeCountryState(
        centroid,
      );
      if (_isDisposed || meta == null) continue;
      if (meta.country.isEmpty && meta.state.isEmpty) continue;
      final idx = _cachedRegions.indexWhere((r) => r.id == item.id);
      if (idx < 0) continue;
      final current = _cachedRegions[idx];
      if (current.country.trim().isNotEmpty) continue;
      _cachedRegions[idx] = current.copyWith(
        country: meta.country,
        state: meta.state,
      );
      changed = true;
    }
    if (changed && !_isDisposed) {
      await _storage.saveCachedRegions(_cachedRegions);
      notifyListeners();
    }
  }

  Future<int> offlineDiskCacheBytes() => totalOfflineCacheBytes(
        apiCache: _apiCache,
      );

  Future<void> clearOfflineHttpAndTileCaches() async {
    await _apiCache.clearAll();
    await AppMapCachingProvider.shared.clearAll();
  }

  Future<void> clearAllCachedData() async {
    _cachedRegions.clear();
    _loadedEmptyRegionAspects.clear();
    notifyListeners();
    await _storage.saveCachedRegions(const []);
    await _apiCache.clearAll();
    await AppMapCachingProvider.shared.clearAll();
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

  Future<void> clearCachedRegionCities(String regionId) => _updateCachedRegion(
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
        final list =
            List<LandmarkPin>.from(c.landmarks[categoryKey] ?? const []);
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
