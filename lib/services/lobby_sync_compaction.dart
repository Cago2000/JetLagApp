import '../geometry/map_geometry_engine.dart';
import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../models/question_models.dart';

/// Compacts static region/landmark geometry out of synced questions when the
/// exact same geometry already exists in `/setup`, and hydrates it back on the
/// receiver from the local [JetLagGame].
abstract final class LobbySyncCompaction {
  static bool _samePointList(List<GeoPoint> a, List<GeoPoint> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _sameStringList(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _samePolyList(List<List<GeoPoint>> a, List<List<GeoPoint>> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_samePointList(a[i], b[i])) return false;
    }
    return true;
  }

  static List<GeoPoint>? _findUniqueBoundaryPoints(
    JetLagGame game, {
    required bool isCity,
    required String name,
    required GeoPoint seekerPosition,
  }) {
    final target = name.trim().toLowerCase();
    if (target.isEmpty) return null;
    final candidates = <List<GeoPoint>>[];
    if (isCity) {
      for (final c in game.cities) {
        if (c.name.trim().toLowerCase() == target && c.points.length >= 3) {
          candidates.add(c.points);
        }
      }
      if (candidates.isEmpty) {
        for (final r in game.effectiveCityRegions) {
          if (r.name.trim().toLowerCase() == target && r.points.length >= 3) {
            candidates.add(r.points);
          }
        }
      }
    } else {
      for (final d in game.districts) {
        if (d.name.trim().toLowerCase() == target && d.points.length >= 3) {
          candidates.add(d.points);
        }
      }
    }
    if (candidates.isEmpty) return null;
    if (candidates.length == 1) return candidates.first;
    final containing = candidates
        .where((ring) => MapGeometryEngine.isPointInRing(seekerPosition, ring))
        .toList();
    return containing.length == 1 ? containing.first : null;
  }

  /// Strips static region/landmark geometry from [questions] when the exact
  /// same geometry already exists in [game] (synced once via `/setup`), saving
  /// hundreds of KB per Measuring/Matching question on Firebase sync.
  static List<TrackedQuestion> compactQuestionsForSync(
    List<TrackedQuestion> questions,
    JetLagGame game,
  ) =>
      [for (final q in questions) compactQuestionForSync(q, game)];

  static TrackedQuestion compactQuestionForSync(
    TrackedQuestion q,
    JetLagGame game,
  ) {
    if (q is MeasuringQuestion) {
      var borderPolys = q.borderPolygons;
      var waterLines = q.waterPolylines;
      var landmarks = q.landmarks;
      var changed = false;

      if (q.category == MeasuringCategory.border &&
          borderPolys.isNotEmpty &&
          _samePolyList(borderPolys, game.effectiveRegionPolygons)) {
        borderPolys = const [];
        changed = true;
      } else if (q.category == MeasuringCategory.coastlineOrWater &&
          waterLines.isNotEmpty) {
        final gameWater = [
          for (final wf in game.waterFeatures) ...wf.polylines,
        ];
        if (gameWater.isNotEmpty && _samePolyList(waterLines, gameWater)) {
          waterLines = const [];
          changed = true;
        }
      } else if (landmarks.isNotEmpty &&
          q.category != MeasuringCategory.custom &&
          q.category != MeasuringCategory.seaLevel &&
          q.category != MeasuringCategory.border &&
          q.category != MeasuringCategory.coastlineOrWater) {
        final gamePts = q.category == MeasuringCategory.railStation
            ? [for (final s in game.activeStations) s.location]
            : [for (final l in game.landmarksForCategory(q.category)) l.location];
        if (gamePts.isNotEmpty && _samePointList(landmarks, gamePts)) {
          landmarks = const [];
          changed = true;
        }
      }
      if (!changed) return q;
      return MeasuringQuestion(
        id: q.id,
        createdAt: q.createdAt,
        isActive: q.isActive,
        seekerPosition: q.seekerPosition,
        landmarks: landmarks,
        borderPolygons: borderPolys,
        waterPolylines: waterLines,
        seekerElevationMeters: q.seekerElevationMeters,
        elevationGrid: q.elevationGrid,
        seaLevelPolygons: q.seaLevelPolygons,
        category: q.category,
        isCloser: q.isCloser,
        customLabel: q.customLabel,
        notes: q.notes,
        answerAvailableAtEpochMs: q.answerAvailableAtEpochMs,
        isAwaitingHiderGps: q.isAwaitingHiderGps,
        isVetoed: q.isVetoed,
        isRandomizedReplaced: q.isRandomizedReplaced,
        isRandomizedReplacement: q.isRandomizedReplacement,
      );
    }

    if (q is MatchingQuestion) {
      var districtPoly = q.districtPolygon;
      var landmarks = q.landmarks;
      var landmarkNames = q.landmarkNames;
      var changed = false;

      if (q.isAdministrativeBoundaryMatch && districtPoly.isNotEmpty) {
        final localPts = _findUniqueBoundaryPoints(
          game,
          isCity: q.isCityBoundaryMatch,
          name: q.districtName,
          seekerPosition: q.seekerPosition,
        );
        if (localPts != null && _samePointList(districtPoly, localPts)) {
          districtPoly = const [];
          changed = true;
        }
      } else if (!q.isAdministrativeBoundaryMatch &&
          landmarks.isNotEmpty &&
          q.category != MeasuringCategory.custom) {
        final useStations =
            q.isStationNameLength || q.category == MeasuringCategory.railStation;
        final gamePts = useStations
            ? [for (final s in game.activeStations) s.location]
            : [for (final l in game.landmarksForCategory(q.category)) l.location];
        final gameNames = useStations
            ? [for (final s in game.activeStations) s.name]
            : [for (final l in game.landmarksForCategory(q.category)) l.name];
        final namesMatch =
            landmarkNames.isEmpty || _sameStringList(landmarkNames, gameNames);
        if (gamePts.isNotEmpty &&
            _samePointList(landmarks, gamePts) &&
            namesMatch) {
          landmarks = const [];
          landmarkNames = const [];
          changed = true;
        }
      }
      if (!changed) return q;
      return MatchingQuestion(
        id: q.id,
        createdAt: q.createdAt,
        isActive: q.isActive,
        seekerPosition: q.seekerPosition,
        landmarks: landmarks,
        category: q.category,
        isSame: q.isSame,
        customLabel: q.customLabel,
        districtName: q.districtName,
        districtPolygon: districtPoly,
        landmarkNames: landmarkNames,
        isStationNameLength: q.isStationNameLength,
        isCityMatch: q.isCityMatch,
        notes: q.notes,
        answerAvailableAtEpochMs: q.answerAvailableAtEpochMs,
        isAwaitingHiderGps: q.isAwaitingHiderGps,
        questionKey: q.questionKey,
        isVetoed: q.isVetoed,
        isRandomizedReplaced: q.isRandomizedReplaced,
        isRandomizedReplacement: q.isRandomizedReplacement,
      );
    }
    return q;
  }

  /// Restores stripped static region/landmark geometry on received [questions]
  /// using the receiver's local [game] setup data.
  static List<TrackedQuestion> hydrateQuestionsFromGame(
    List<TrackedQuestion> questions,
    JetLagGame game,
  ) =>
      [for (final q in questions) hydrateQuestionFromGame(q, game)];

  static TrackedQuestion hydrateQuestionFromGame(
    TrackedQuestion q,
    JetLagGame game,
  ) {
    if (q is MeasuringQuestion) {
      var borderPolys = q.borderPolygons;
      var waterLines = q.waterPolylines;
      var landmarks = q.landmarks;
      var changed = false;

      if (q.category == MeasuringCategory.border &&
          borderPolys.isEmpty &&
          game.effectiveRegionPolygons.isNotEmpty) {
        borderPolys = game.effectiveRegionPolygons;
        changed = true;
      } else if (q.category == MeasuringCategory.coastlineOrWater &&
          waterLines.isEmpty &&
          game.waterFeatures.isNotEmpty) {
        waterLines = [for (final wf in game.waterFeatures) ...wf.polylines];
        if (waterLines.isNotEmpty) changed = true;
      } else if (landmarks.isEmpty &&
          q.category != MeasuringCategory.custom &&
          q.category != MeasuringCategory.seaLevel &&
          q.category != MeasuringCategory.border &&
          q.category != MeasuringCategory.coastlineOrWater) {
        final gamePts = q.category == MeasuringCategory.railStation
            ? [for (final s in game.activeStations) s.location]
            : [for (final l in game.landmarksForCategory(q.category)) l.location];
        if (gamePts.isNotEmpty) {
          landmarks = gamePts;
          changed = true;
        }
      }
      if (!changed) return q;
      return MeasuringQuestion(
        id: q.id,
        createdAt: q.createdAt,
        isActive: q.isActive,
        seekerPosition: q.seekerPosition,
        landmarks: landmarks,
        borderPolygons: borderPolys,
        waterPolylines: waterLines,
        seekerElevationMeters: q.seekerElevationMeters,
        elevationGrid: q.elevationGrid,
        seaLevelPolygons: q.seaLevelPolygons,
        category: q.category,
        isCloser: q.isCloser,
        customLabel: q.customLabel,
        notes: q.notes,
        answerAvailableAtEpochMs: q.answerAvailableAtEpochMs,
        isAwaitingHiderGps: q.isAwaitingHiderGps,
        isVetoed: q.isVetoed,
        isRandomizedReplaced: q.isRandomizedReplaced,
        isRandomizedReplacement: q.isRandomizedReplacement,
      );
    }

    if (q is MatchingQuestion) {
      var districtPoly = q.districtPolygon;
      var landmarks = q.landmarks;
      var landmarkNames = q.landmarkNames;
      var changed = false;

      if (q.isAdministrativeBoundaryMatch && districtPoly.isEmpty) {
        final localPts = _findUniqueBoundaryPoints(
          game,
          isCity: q.isCityBoundaryMatch,
          name: q.districtName,
          seekerPosition: q.seekerPosition,
        );
        if (localPts != null) {
          districtPoly = localPts;
          changed = true;
        }
      } else if (!q.isAdministrativeBoundaryMatch &&
          landmarks.isEmpty &&
          q.category != MeasuringCategory.custom) {
        final useStations =
            q.isStationNameLength || q.category == MeasuringCategory.railStation;
        final gamePts = useStations
            ? [for (final s in game.activeStations) s.location]
            : [for (final l in game.landmarksForCategory(q.category)) l.location];
        final gameNames = useStations
            ? [for (final s in game.activeStations) s.name]
            : [for (final l in game.landmarksForCategory(q.category)) l.name];
        if (gamePts.isNotEmpty) {
          landmarks = gamePts;
          landmarkNames = gameNames;
          changed = true;
        }
      }
      if (!changed) return q;
      return MatchingQuestion(
        id: q.id,
        createdAt: q.createdAt,
        isActive: q.isActive,
        seekerPosition: q.seekerPosition,
        landmarks: landmarks,
        category: q.category,
        isSame: q.isSame,
        customLabel: q.customLabel,
        districtName: q.districtName,
        districtPolygon: districtPoly,
        landmarkNames: landmarkNames,
        isStationNameLength: q.isStationNameLength,
        isCityMatch: q.isCityMatch,
        notes: q.notes,
        answerAvailableAtEpochMs: q.answerAvailableAtEpochMs,
        isAwaitingHiderGps: q.isAwaitingHiderGps,
        questionKey: q.questionKey,
        isVetoed: q.isVetoed,
        isRandomizedReplaced: q.isRandomizedReplaced,
        isRandomizedReplacement: q.isRandomizedReplacement,
      );
    }
    return q;
  }
}
