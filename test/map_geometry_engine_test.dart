import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dart_earcut/dart_earcut.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_app/geometry/map_geometry_engine.dart';
import 'package:jetlag_app/models/geo_models.dart';
import 'package:jetlag_app/models/lobby_models.dart';
import 'package:jetlag_app/models/question_models.dart';

void main() {
  // ~10 km x 10 km square centered near Zurich (47.3769, 8.5417)
  const center = GeoPoint(47.3769, 8.5417);
  final squareArea = [
    const GeoPoint(47.3319, 8.4754),
    const GeoPoint(47.3319, 8.6080),
    const GeoPoint(47.4219, 8.6080),
    const GeoPoint(47.4219, 8.4754),
  ];

  group('GeoMath', () {
    test('formats metric distances cleanly', () {
      expect(GeoMath.formatMeters(400), '400 m');
      expect(GeoMath.formatMeters(1600), '1.60 km');
      expect(GeoMath.formatMeters(15000), '15.0 km');
      expect(GeoMath.formatMeters(160000), '160 km');
    });

    test('destinationPoint matches haversineMeters round-trip', () {
      final dest = GeoMath.destinationPoint(center, 5000, 0.75);
      final dist = GeoMath.haversineMeters(center, dest);
      expect(dist, closeTo(5000, 2.0));
    });
  });

  group('MapGeometryEngine', () {
    test('computes full game area when no questions are active', () {
      final res = MapGeometryEngine.analyze(
        gameAreaOuter: squareArea,
        questions: const [],
      );
      expect(res.validPolygons.length, 1);
      expect(res.eliminatedPolygons, isEmpty);
      expect(res.totalAreaSqKm, closeTo(100.0, 2.0));
      expect(res.remainingAreaSqKm, closeTo(res.totalAreaSqKm, 0.01));
      expect(res.remainingPercent, closeTo(100.0, 0.01));
    });

    test('Radar Miss creates a hole inside the Game Area', () {
      final q = RadarQuestion(
        id: 'r1',
        createdAt: DateTime(2026),
        isActive: true,
        center: center,
        radiusMeters: 2000,
        isHit: false,
      );
      final res = MapGeometryEngine.analyze(
        gameAreaOuter: squareArea,
        questions: [q],
      );

      // pi * 2^2 ≈ 12.57 km^2 eliminated from ~100 km^2
      expect(res.validPolygons.length, 1);
      expect(res.validPolygons.first.holes.length, 1);
      expect(res.eliminatedPolygons.length, 1);
      expect(res.eliminatedAreaSqKm, closeTo(12.57, 0.5));
      expect(res.remainingAreaSqKm + res.eliminatedAreaSqKm,
          closeTo(res.totalAreaSqKm, 0.1));
    });

    test('Radar Hit restricts valid area to circle intersection', () {
      final q = RadarQuestion(
        id: 'r2',
        createdAt: DateTime(2026),
        isActive: true,
        center: center,
        radiusMeters: 2000,
        isHit: true,
      );
      final res = MapGeometryEngine.analyze(
        gameAreaOuter: squareArea,
        questions: [q],
      );

      expect(res.validPolygons.length, 1);
      expect(res.remainingAreaSqKm, closeTo(12.57, 0.5));
      expect(res.eliminatedPolygons, isNotEmpty);
    });

    test('Thermometer Hotter slices game area along perpendicular bisector', () {
      final south = GeoMath.destinationPoint(center, 1500, 3.1415926535);
      final north = GeoMath.destinationPoint(center, 1500, 0);
      final q = ThermometerQuestion(
        id: 't1',
        createdAt: DateTime(2026),
        isActive: true,
        start: south,
        end: north,
        isHotter: true,
      );
      final res = MapGeometryEngine.analyze(
        gameAreaOuter: squareArea,
        questions: [q],
      );

      expect(res.validPolygons.length, 1);
      expect(res.remainingPercent, closeTo(50.0, 2.0));
    });

    test(
        'thermometerBisectorLine is equidistant from A and B and free of WebMercator chord skew in large regions',
        () {
      // Large ~110 km x 70 km Ruhrgebiet-scale bounding polygon
      final ruhrRegion = [
        const GeoPoint(51.20, 6.30),
        const GeoPoint(51.20, 7.95),
        const GeoPoint(51.85, 7.95),
        const GeoPoint(51.85, 6.30),
      ];

      final cases = <(GeoPoint, GeoPoint)>[
        // Diagonal & south of centroid (worst-case for flat origin + Mercator bow)
        (const GeoPoint(51.32, 6.95), const GeoPoint(51.30, 6.98)),
        // East-West at northern edge
        (const GeoPoint(51.72, 7.10), const GeoPoint(51.72, 7.15)),
        // North-South steep tilt
        (const GeoPoint(51.40, 7.30), const GeoPoint(51.45, 7.31)),
      ];

      double mercY(double latDeg) =>
          math.log(math.tan(math.pi / 4 + GeoMath.toRadians(latDeg) / 2));
      double mercToLat(double y) =>
          GeoMath.toDegrees(2 * math.atan(math.exp(y)) - math.pi / 2);

      for (final (a, b) in cases) {
        final line = MapGeometryEngine.thermometerBisectorLine(
          start: a,
          end: b,
          gameAreaOuter: ruhrRegion,
        );
        expect(line.length, greaterThanOrEqualTo(3));

        // Every vertex on the bisector must be equidistant from A and B
        for (final pt in line) {
          final dA = GeoMath.haversineMeters(pt, a);
          final dB = GeoMath.haversineMeters(pt, b);
          expect((dA - dB).abs(), lessThan(0.5));
        }

        // WebMercator midpoints of segments must stay unbiased (not shifted toward A or B)
        for (var i = 0; i < line.length - 1; i++) {
          final p = line[i];
          final q = line[i + 1];
          final mercMid = GeoPoint(
            mercToLat((mercY(p.latitude) + mercY(q.latitude)) / 2),
            (p.longitude + q.longitude) / 2,
          );
          final dA = GeoMath.haversineMeters(mercMid, a);
          final dB = GeoMath.haversineMeters(mercMid, b);
          expect((dA - dB).abs(), lessThan(2.5));
        }

        // Verify Hotter/Colder elimination region agrees on both sides near the cut
        final hotter = MapGeometryEngine.analyze(
          gameAreaOuter: ruhrRegion,
          questions: [
            ThermometerQuestion(
              id: 'th_${a.latitude}',
              createdAt: DateTime(2026),
              isActive: true,
              start: a,
              end: b,
              isHotter: true,
            ),
          ],
        );
        expect(MapGeometryEngine.isPointInValidRegion(b, hotter), isTrue);
        expect(MapGeometryEngine.isPointInValidRegion(a, hotter), isFalse);
      }
    });

    test('Measuring Closer keeps region within seeker-to-landmark distance', () {
      final landmark = center;
      final seeker = GeoMath.destinationPoint(center, 2500, 1.57);
      final q = MeasuringQuestion(
        id: 'm1',
        createdAt: DateTime(2026),
        isActive: true,
        seekerPosition: seeker,
        landmarks: [landmark],
        category: MeasuringCategory.railStation,
        isCloser: true,
      );
      final res = MapGeometryEngine.analyze(
        gameAreaOuter: squareArea,
        questions: [q],
      );

      // pi * 2.5^2 ≈ 19.63 km^2
      expect(res.remainingAreaSqKm, closeTo(19.63, 0.8));
    });

    test('Inactive questions are ignored in region clipping', () {
      final q = RadarQuestion(
        id: 'r_off',
        createdAt: DateTime(2026),
        isActive: false,
        center: center,
        radiusMeters: 1000,
        isHit: true,
      );
      final res = MapGeometryEngine.analyze(
        gameAreaOuter: squareArea,
        questions: [q],
      );
      expect(res.remainingPercent, closeTo(100.0, 0.01));
    });

    test('Matching Same keeps Voronoi cell of seeker nearest landmark and Different excludes it',
        () {
      final north = GeoMath.destinationPoint(center, 2000, 0);
      final south = GeoMath.destinationPoint(center, 2000, 3.14159265);
      final seeker = GeoMath.destinationPoint(center, 1500, 0);

      final sameQ = MatchingQuestion(
        id: 'match_same',
        createdAt: DateTime(2026),
        isActive: true,
        seekerPosition: seeker,
        landmarks: [north, south],
        category: MeasuringCategory.hospital,
        isSame: true,
      );
      final sameRes = MapGeometryEngine.analyze(
        gameAreaOuter: squareArea,
        questions: [sameQ],
      );
      expect(sameRes.remainingPercent, closeTo(50.0, 2.0));
      expect(
        MapGeometryEngine.isPointInValidRegion(north, sameRes),
        isTrue,
      );
      expect(
        MapGeometryEngine.isPointInValidRegion(south, sameRes),
        isFalse,
      );

      final diffQ = sameQ.copyWith(positiveOutcome: false);
      final diffRes = MapGeometryEngine.analyze(
        gameAreaOuter: squareArea,
        questions: [diffQ],
      );
      expect(diffRes.remainingPercent, closeTo(50.0, 2.0));
      expect(
        MapGeometryEngine.isPointInValidRegion(north, diffRes),
        isFalse,
      );
      expect(
        MapGeometryEngine.isPointInValidRegion(south, diffRes),
        isTrue,
      );
    });

    test('Matching District Same keeps only district and Different excludes it',
        () {
      final districtPoly = [
        GeoMath.destinationPoint(center, 1500, 0),
        GeoMath.destinationPoint(center, 1500, 1.57),
        GeoMath.destinationPoint(center, 1500, 3.14),
        GeoMath.destinationPoint(center, 1500, 4.71),
      ];
      final outsidePt = GeoMath.destinationPoint(center, 4000, 0);

      final sameQ = MatchingQuestion(
        id: 'match_dist_same',
        createdAt: DateTime(2026),
        isActive: true,
        seekerPosition: center,
        landmarks: const [],
        category: MeasuringCategory.custom,
        isSame: true,
        districtName: 'Zentrum',
        districtPolygon: districtPoly,
      );
      final sameRes = MapGeometryEngine.analyze(
        gameAreaOuter: squareArea,
        questions: [sameQ],
      );
      expect(MapGeometryEngine.isPointInValidRegion(center, sameRes), isTrue);
      expect(
        MapGeometryEngine.isPointInValidRegion(outsidePt, sameRes),
        isFalse,
      );

      final diffQ = sameQ.copyWith(positiveOutcome: false);
      final diffRes = MapGeometryEngine.analyze(
        gameAreaOuter: squareArea,
        questions: [diffQ],
      );
      expect(MapGeometryEngine.isPointInValidRegion(center, diffRes), isFalse);
      expect(
        MapGeometryEngine.isPointInValidRegion(outsidePt, diffRes),
        isTrue,
      );
    });

    test(
        'Matching Station Name Length keeps only matching station hiding zones when Same and eliminates matching hiding zones when Different',
        () {
      // Three stations: two with length 8 ("Oerlikon", "Stettbac") and one with length 9 ("Zurich HB")
      final north = GeoMath.destinationPoint(center, 2500, 0);
      final south = GeoMath.destinationPoint(center, 2500, 3.14159265);
      final east = GeoMath.destinationPoint(center, 2500, 1.5707963);
      final outsideNorthZone = GeoMath.destinationPoint(north, 900, 3.14159265);
      final seeker = GeoMath.destinationPoint(north, 200, 0); // nearest: north ("Oerlikon", len 8)

      final sameQ = MatchingQuestion(
        id: 'match_station_len_same',
        createdAt: DateTime(2026),
        isActive: true,
        seekerPosition: seeker,
        landmarks: [north, south, east],
        landmarkNames: const ['Oerlikon', 'Zurich HB', 'Stettbac'],
        category: MeasuringCategory.railStation,
        isStationNameLength: true,
        isSame: true,
      );
      expect(sameQ.targetStationNameLength, 8);
      expect(sameQ.costKey, 'matching:stationNameLength');

      final sameRes = MapGeometryEngine.analyze(
        gameAreaOuter: squareArea,
        questions: [sameQ],
        hidingZoneRadiusMeters: 500,
      );
      // Same -> only hiding zones around matching (8-letter) stations remain valid
      expect(MapGeometryEngine.isPointInValidRegion(north, sameRes), isTrue);
      expect(MapGeometryEngine.isPointInValidRegion(east, sameRes), isTrue);
      expect(MapGeometryEngine.isPointInValidRegion(south, sameRes), isFalse);
      expect(
        MapGeometryEngine.isCircleIntersectingValidRegion(south, 500, sameRes),
        isFalse,
      );
      expect(
        MapGeometryEngine.isPointInValidRegion(outsideNorthZone, sameRes),
        isFalse,
      );
      expect(MapGeometryEngine.isPointInValidRegion(center, sameRes), isFalse);

      final diffQ = sameQ.copyWith(positiveOutcome: false);
      final diffRes = MapGeometryEngine.analyze(
        gameAreaOuter: squareArea,
        questions: [diffQ],
        hidingZoneRadiusMeters: 500,
      );
      // Different -> only hiding zones around matching (8-letter) stations are eliminated
      expect(MapGeometryEngine.isPointInValidRegion(north, diffRes), isFalse);
      expect(MapGeometryEngine.isPointInValidRegion(east, diffRes), isFalse);
      expect(
        MapGeometryEngine.isCircleIntersectingValidRegion(north, 500, diffRes),
        isFalse,
      );
      expect(
        MapGeometryEngine.isCircleIntersectingValidRegion(east, 500, diffRes),
        isFalse,
      );
      expect(MapGeometryEngine.isPointInValidRegion(south, diffRes), isTrue);
      expect(
        MapGeometryEngine.isPointInValidRegion(outsideNorthZone, diffRes),
        isTrue,
      );
      expect(MapGeometryEngine.isPointInValidRegion(center, diffRes), isTrue);
    });

    test(
        'Tentacles Hit keeps intersection of range circle and matched Voronoi cell; Not in range eliminates circle',
        () {
      // Two museums within 1.6 km of seeker (center): one north (~700 m), one south (~700 m)
      final museumNorth = GeoMath.destinationPoint(center, 700, 0);
      final museumSouth = GeoMath.destinationPoint(center, 700, 3.14159265);
      final farNorth = GeoMath.destinationPoint(center, 3000, 0);

      final hitQ = TentacleQuestion(
        id: 'tent_hit',
        createdAt: DateTime(2026),
        isActive: true,
        seekerPosition: center,
        radiusMeters: 1600,
        category: TentacleCategory.museums,
        candidateLocations: [museumNorth, museumSouth],
        candidateNames: const ['Kunsthaus', 'Landesmuseum'],
        matchedCandidateIndex: 0, // Kunsthaus (north)
      );
      expect(hitQ.answerLabel, 'Kunsthaus');
      expect(hitQ.isInRange, isTrue);

      final hitRes = MapGeometryEngine.analyze(
        gameAreaOuter: squareArea,
        questions: [hitQ],
      );
      expect(MapGeometryEngine.isPointInValidRegion(museumNorth, hitRes), isTrue);
      expect(MapGeometryEngine.isPointInValidRegion(museumSouth, hitRes), isFalse);
      expect(MapGeometryEngine.isPointInValidRegion(farNorth, hitRes), isFalse);

      final missQ = hitQ.copyWith(clearMatchedCandidate: true);
      expect(missQ.answerLabel, 'Not in range');
      expect(missQ.isInRange, isFalse);

      final missRes = MapGeometryEngine.analyze(
        gameAreaOuter: squareArea,
        questions: [missQ],
      );
      expect(MapGeometryEngine.isPointInValidRegion(center, missRes), isFalse);
      expect(MapGeometryEngine.isPointInValidRegion(museumNorth, missRes), isFalse);
      expect(MapGeometryEngine.isPointInValidRegion(farNorth, missRes), isTrue);
    });

    test(
        'Measuring City Border clips exact border band for CLOSER and interior for FURTHER',
        () {
      // ~5 km radius circular city border around center
      final cityBorder = GeoMath.circleRing(center, 5000, segments: 48);
      // Seeker is 3 km from center -> 2 km from the city border
      final seeker = GeoMath.destinationPoint(center, 3000, 0);
      // Point near edge (4.5 km from center -> 500 m from border -> CLOSER)
      final nearEdge = GeoMath.destinationPoint(center, 4500, math.pi / 2);
      // Point at center (5 km from border -> FURTHER)
      const deepCenter = center;

      final closerQ = MeasuringQuestion(
        id: 'border_closer',
        createdAt: DateTime(2026),
        isActive: true,
        seekerPosition: seeker,
        landmarks: const [],
        borderPolygons: [cityBorder],
        category: MeasuringCategory.border,
        isCloser: true,
      );
      expect(closerQ.title, 'Measuring: City Border');
      expect(closerQ.seekerNearestDistanceMeters, closeTo(2000, 80));

      final closerRes = MapGeometryEngine.analyze(
        gameAreaOuter: cityBorder,
        questions: [closerQ],
      );
      expect(MapGeometryEngine.isPointInValidRegion(nearEdge, closerRes), isTrue);
      expect(
        MapGeometryEngine.isPointInValidRegion(deepCenter, closerRes),
        isFalse,
      );

      final furtherQ = closerQ.copyWith(positiveOutcome: false);
      final furtherRes = MapGeometryEngine.analyze(
        gameAreaOuter: cityBorder,
        questions: [furtherQ],
      );
      expect(
        MapGeometryEngine.isPointInValidRegion(nearEdge, furtherRes),
        isFalse,
      );
      expect(
        MapGeometryEngine.isPointInValidRegion(deepCenter, furtherRes),
        isTrue,
      );
    });

    test(
        'Measuring Coastline / Major Body of Water clips exact open-polyline corridor without false closing chord',
        () {
      // Open L-shaped river along the north and west edges (not a closed polygon):
      // goes from NW (3.5 km N, 3.5 km W) -> NE (3.5 km N, 3.5 km E) -> SE (3.5 km S, 3.5 km E)
      final nw = GeoMath.destinationPoint(
        GeoMath.destinationPoint(center, 3500, 0),
        3500,
        3 * math.pi / 2,
      );
      final ne = GeoMath.destinationPoint(
        GeoMath.destinationPoint(center, 3500, 0),
        3500,
        math.pi / 2,
      );
      final se = GeoMath.destinationPoint(
        GeoMath.destinationPoint(center, 3500, math.pi),
        3500,
        math.pi / 2,
      );
      final river = [nw, ne, se];

      // Seeker 1.5 km south of north river branch (2 km N of center -> ~1.5 km from river)
      final seeker = GeoMath.destinationPoint(center, 2000, 0);
      // Point very close to east branch (~500 m west of east branch -> CLOSER)
      final nearEastBranch = GeoMath.destinationPoint(center, 3000, math.pi / 2);
      // Center is right on the hypothetical NW->SE closing diagonal, ~3.5 km from actual river -> MUST be FURTHER
      const onClosingChord = center;

      final closerQ = MeasuringQuestion(
        id: 'water_closer',
        createdAt: DateTime(2026),
        isActive: true,
        seekerPosition: seeker,
        landmarks: const [],
        waterPolylines: [river],
        category: MeasuringCategory.coastlineOrWater,
        isCloser: true,
      );
      expect(closerQ.isWaterMeasuring, isTrue);
      expect(closerQ.seekerNearestDistanceMeters, closeTo(1500, 80));

      final closerRes = MapGeometryEngine.analyze(
        gameAreaOuter: squareArea,
        questions: [closerQ],
      );
      expect(
        MapGeometryEngine.isPointInValidRegion(nearEastBranch, closerRes),
        isTrue,
      );
      expect(
        MapGeometryEngine.isPointInValidRegion(onClosingChord, closerRes),
        isFalse,
      );

      final furtherQ = closerQ.copyWith(positiveOutcome: false);
      final furtherRes = MapGeometryEngine.analyze(
        gameAreaOuter: squareArea,
        questions: [furtherQ],
      );
      expect(
        MapGeometryEngine.isPointInValidRegion(nearEastBranch, furtherRes),
        isFalse,
      );
      expect(
        MapGeometryEngine.isPointInValidRegion(onClosingChord, furtherRes),
        isTrue,
      );
    });

    test(
        'Measuring Sea Level clips smooth elevation contour via Marching Squares with LOWER/HIGHER labels and hilltop holes',
        () {
      final bbox = MapGeometryEngine.boundingBox(squareArea)!;
      const rows = 20;
      const cols = 20;
      // Sloped terrain: 300 m along southern edge linearly rising to 700 m along northern edge
      final elevs = <int>[];
      for (var r = 0; r < rows; r++) {
        final elev = (300 + (400 * r / (rows - 1))).round();
        for (var c = 0; c < cols; c++) {
          elevs.add(elev);
        }
      }
      final grid = ElevationGrid(
        minLat: bbox.minLat - 0.005,
        maxLat: bbox.maxLat + 0.005,
        minLng: bbox.minLng - 0.005,
        maxLng: bbox.maxLng + 0.005,
        rows: rows,
        cols: cols,
        elevationsMeters: elevs,
      );
      expect(grid.isValid, isTrue);

      // South valley point (~350 m -> LOWER than 500 m)
      final southValley = GeoMath.destinationPoint(center, 2500, math.pi);
      // North hill point (~650 m -> HIGHER than 500 m)
      final northHill = GeoMath.destinationPoint(center, 2500, 0);

      final contours = MapGeometryEngine.buildElevationContourPolygons(
        grid: grid,
        thresholdMeters: 500.0,
        clipPolygons: [squareArea],
      );
      expect(contours, isNotEmpty);

      final lowerQ = MeasuringQuestion(
        id: 'sea_lower',
        createdAt: DateTime(2026),
        isActive: true,
        seekerPosition: center,
        landmarks: const [],
        seekerElevationMeters: 500.0,
        seaLevelPolygons: contours,
        category: MeasuringCategory.seaLevel,
        isCloser: true,
      );
      expect(lowerQ.isSeaLevelMeasuring, isTrue);
      expect(lowerQ.title, 'Measuring: Sea Level');
      expect(lowerQ.answerLabel, 'LOWER than 500 m');
      expect(lowerQ.positiveAnswerLabel, 'LOWER than 500 m');
      expect(lowerQ.negativeAnswerLabel, 'HIGHER than 500 m');
      expect(lowerQ.summary, contains('LOWER than 500 m'));

      final lowerRes = MapGeometryEngine.analyze(
        gameAreaOuter: squareArea,
        questions: [lowerQ],
      );
      expect(lowerRes.remainingPercent, closeTo(50.0, 5.0));
      expect(
        MapGeometryEngine.isPointInValidRegion(southValley, lowerRes),
        isTrue,
      );
      expect(
        MapGeometryEngine.isPointInValidRegion(northHill, lowerRes),
        isFalse,
      );

      final higherQ = lowerQ.copyWith(positiveOutcome: false);
      expect(higherQ.answerLabel, 'HIGHER than 500 m');
      final higherRes = MapGeometryEngine.analyze(
        gameAreaOuter: squareArea,
        questions: [higherQ],
      );
      expect(higherRes.remainingPercent, closeTo(50.0, 5.0));
      expect(
        MapGeometryEngine.isPointInValidRegion(southValley, higherRes),
        isFalse,
      );
      expect(
        MapGeometryEngine.isPointInValidRegion(northHill, higherRes),
        isTrue,
      );

      // Hilltop island in the middle of a low valley -> LOWER must punch a hole at center!
      final hillElevs = <int>[];
      for (var r = 0; r < rows; r++) {
        for (var c = 0; c < cols; c++) {
          final dr = (r - (rows - 1) / 2.0) / (rows / 2.0);
          final dc = (c - (cols - 1) / 2.0) / (cols / 2.0);
          final dist = math.sqrt(dr * dr + dc * dc);
          hillElevs.add(dist < 0.35 ? 650 : 350);
        }
      }
      final hillGrid = ElevationGrid(
        minLat: bbox.minLat - 0.005,
        maxLat: bbox.maxLat + 0.005,
        minLng: bbox.minLng - 0.005,
        maxLng: bbox.maxLng + 0.005,
        rows: rows,
        cols: cols,
        elevationsMeters: hillElevs,
      );
      final hillLowerQ = MeasuringQuestion(
        id: 'sea_hill_hole',
        createdAt: DateTime(2026),
        isActive: true,
        seekerPosition: southValley,
        landmarks: const [],
        seekerElevationMeters: 500.0,
        elevationGrid: hillGrid,
        category: MeasuringCategory.seaLevel,
        isCloser: true,
      );
      final hillLowerRes = MapGeometryEngine.analyze(
        gameAreaOuter: squareArea,
        questions: [hillLowerQ],
      );
      // Center hilltop (650m) must be excluded from LOWER (< 500m), outer valley (350m) kept
      expect(MapGeometryEngine.isPointInValidRegion(center, hillLowerRes), isFalse);
      expect(
        MapGeometryEngine.isPointInValidRegion(
          GeoMath.destinationPoint(center, 3500, 0),
          hillLowerRes,
        ),
        isTrue,
      );
    });

    test(
        'Large multi-city region (Ruhrgebiet scale) handles dense Measuring questions and 300 station checks rapidly',
        () {
      // Simulate 15 constituent Ruhrgebiet cities (5 × 3 grid, ~8 km each)
      final cityPolys = <List<GeoPoint>>[];
      for (var row = 0; row < 3; row++) {
        for (var col = 0; col < 5; col++) {
          final lat0 = 51.38 + row * 0.075;
          final lng0 = 6.75 + col * 0.12;
          cityPolys.add(
            GeoMath.circleRing(
              GeoPoint(lat0 + 0.0375, lng0 + 0.06),
              5200,
              segments: 48,
            ),
          );
        }
      }

      // 250 landmarks spread across the Ruhrgebiet
      final landmarks = <GeoPoint>[];
      for (var i = 0; i < 250; i++) {
        final r = i % 15;
        final c = i ~/ 15;
        landmarks.add(GeoPoint(51.39 + r * 0.014, 6.77 + c * 0.035));
      }

      // 24 dense river/canal polylines (32 points each)
      final waterLines = <List<GeoPoint>>[];
      for (var w = 0; w < 24; w++) {
        final baseLat = 51.39 + w * 0.009;
        waterLines.add([
          for (var s = 0; s < 32; s++)
            GeoPoint(baseLat + (s.isEven ? 0.002 : -0.002), 6.76 + s * 0.018),
        ]);
      }

      // 300 stations across the region
      final stations = <GeoPoint>[
        for (var i = 0; i < 300; i++)
          GeoPoint(51.385 + (i % 20) * 0.011, 6.76 + (i ~/ 20) * 0.038),
      ];

      final seekerPos = const GeoPoint(51.455, 7.01);
      final landmarkQ = MeasuringQuestion(
        id: 'ruhr-m-landmarks',
        createdAt: DateTime(2026, 12, 24),
        isActive: true,
        seekerPosition: seekerPos,
        landmarks: landmarks,
        category: MeasuringCategory.hospital,
        isCloser: false,
      );
      final waterQ = MeasuringQuestion(
        id: 'ruhr-m-water',
        createdAt: DateTime(2026, 12, 24),
        isActive: true,
        seekerPosition: seekerPos,
        landmarks: const [],
        waterPolylines: waterLines,
        category: MeasuringCategory.coastlineOrWater,
        isCloser: true,
      );
      final borderQ = MeasuringQuestion(
        id: 'ruhr-m-border',
        createdAt: DateTime(2026, 12, 24),
        isActive: true,
        seekerPosition: seekerPos,
        landmarks: const [],
        borderPolygons: cityPolys,
        category: MeasuringCategory.border,
        isCloser: true,
      );
      final followUpRadar = RadarQuestion(
        id: 'ruhr-r-followup',
        createdAt: DateTime(2026, 12, 24),
        isActive: true,
        center: const GeoPoint(51.48, 7.12),
        radiusMeters: 5000,
        isHit: false,
      );

      final sw = Stopwatch()..start();
      final resAfterMeasuring = MapGeometryEngine.analyze(
        gameAreaOuter: cityPolys.first,
        gameAreaPolygons: cityPolys,
        questions: [landmarkQ, waterQ, borderQ],
      );
      final firstPassMs = sw.elapsedMilliseconds;

      expect(resAfterMeasuring.totalAreaSqKm, greaterThan(500));
      expect(resAfterMeasuring.remainingAreaSqKm, greaterThan(0));
      expect(
        resAfterMeasuring.remainingAreaSqKm,
        lessThan(resAfterMeasuring.totalAreaSqKm),
      );

      // Incremental prefix cache: adding a follow-up question reuses the 3
      // Measuring questions without recomputing them.
      sw
        ..reset()
        ..start();
      final resIncremental = MapGeometryEngine.analyze(
        gameAreaOuter: cityPolys.first,
        gameAreaPolygons: cityPolys,
        questions: [landmarkQ, waterQ, borderQ, followUpRadar],
      );
      final incrementalMs = sw.elapsedMilliseconds;

      // Exact cache hit is instantaneous; 300 station checks use bbox pruning.
      sw
        ..reset()
        ..start();
      var validStations = 0;
      for (final st in stations) {
        if (MapGeometryEngine.isCircleIntersectingValidRegion(
          st,
          500,
          resIncremental,
        )) {
          validStations++;
        }
      }
      final stationCheckMs = sw.elapsedMilliseconds;

      expect(validStations, greaterThan(0));
      expect(validStations, lessThan(stations.length));
      // Generous upper bounds for debug Dart VM under parallel test contention
      expect(firstPassMs, lessThan(12000));
      expect(incrementalMs, lessThan(1500));
      expect(stationCheckMs, lessThan(600));
    });

    test(
        'unioning adjacent simplified cities removes tiny border slivers while preserving large intentional holes',
        () {
      // 4 adjacent squares surrounding a tiny 0.002° x 0.002° (~0.03 km²) border sliver
      final tinySliverPolys = [
        [
          const GeoPoint(51.40, 7.00),
          const GeoPoint(51.40, 7.10),
          const GeoPoint(51.45, 7.10),
          const GeoPoint(51.45, 7.00),
        ],
        [
          const GeoPoint(51.45, 7.00),
          const GeoPoint(51.45, 7.049),
          const GeoPoint(51.50, 7.049),
          const GeoPoint(51.50, 7.00),
        ],
        [
          const GeoPoint(51.45, 7.051),
          const GeoPoint(51.45, 7.10),
          const GeoPoint(51.50, 7.10),
          const GeoPoint(51.50, 7.051),
        ],
        [
          const GeoPoint(51.452, 7.00),
          const GeoPoint(51.452, 7.10),
          const GeoPoint(51.50, 7.10),
          const GeoPoint(51.50, 7.00),
        ],
      ];
      final resSliver = MapGeometryEngine.analyze(
        gameAreaOuter: tinySliverPolys.first,
        gameAreaPolygons: tinySliverPolys,
        questions: const [],
      );
      expect(resSliver.validPolygons.length, 1);
      expect(resSliver.validPolygons.first.holes, isEmpty);
      expect(resSliver.outsideMaskPolygons.length, 1);

      // 4 large blocks surrounding a ~25 km² unselected city hole -> hole is preserved
      final largeHolePolys = [
        [
          const GeoPoint(51.30, 7.00),
          const GeoPoint(51.30, 7.30),
          const GeoPoint(51.40, 7.30),
          const GeoPoint(51.40, 7.00),
        ],
        [
          const GeoPoint(51.46, 7.00),
          const GeoPoint(51.46, 7.30),
          const GeoPoint(51.56, 7.30),
          const GeoPoint(51.56, 7.00),
        ],
        [
          const GeoPoint(51.40, 7.00),
          const GeoPoint(51.40, 7.10),
          const GeoPoint(51.46, 7.10),
          const GeoPoint(51.46, 7.00),
        ],
        [
          const GeoPoint(51.40, 7.18),
          const GeoPoint(51.40, 7.30),
          const GeoPoint(51.46, 7.30),
          const GeoPoint(51.46, 7.18),
        ],
      ];
      final resLargeHole = MapGeometryEngine.analyze(
        gameAreaOuter: largeHolePolys.first,
        gameAreaPolygons: largeHolePolys,
        questions: const [],
      );
      expect(resLargeHole.validPolygons.length, 1);
      expect(resLargeHole.validPolygons.first.holes.length, 1);
      expect(
        MapGeometryEngine.isPointInValidRegion(
          const GeoPoint(51.43, 7.14),
          resLargeHole,
        ),
        isFalse,
      );
    });

    test(
        'validPolygons outline never overlaps eliminatedPolygons or outsideMaskPolygons after complex Matching questions',
        () {
      const essen = GeoPoint(51.4556, 7.0116);
      final city = <GeoPoint>[
        for (var i = 0; i < 120; i++)
          GeoMath.destinationPoint(
            essen,
            7500 +
                1400 * math.sin(3 * (2 * math.pi * i) / 120) +
                900 * math.cos(5 * (2 * math.pi * i) / 120) +
                450 * math.sin(11 * (2 * math.pi * i) / 120) +
                200 * math.cos(19 * (2 * math.pi * i) / 120),
            (2 * math.pi * i) / 120,
          ),
      ];

      // 1. Complex Measuring + Matching combo (previously triggered >180-vertex
      // independent ring simplification, putting red eliminated area inside the
      // black validPolygons outline).
      final rng = math.Random(7);
      final hospitals = [
        for (var i = 0; i < 20; i++)
          GeoMath.destinationPoint(
            essen,
            math.sqrt(rng.nextDouble()) * 7000,
            rng.nextDouble() * 2 * math.pi,
          ),
      ];
      final resCombo = MapGeometryEngine.analyze(
        gameAreaOuter: city,
        questions: [
          MeasuringQuestion(
            id: 'reg_meas_hosp',
            createdAt: DateTime(2026),
            isActive: true,
            seekerPosition: const GeoPoint(51.45, 7.00),
            landmarks: hospitals,
            category: MeasuringCategory.hospital,
            isCloser: false,
          ),
          MatchingQuestion(
            id: 'reg_match_hosp',
            createdAt: DateTime(2026),
            isActive: true,
            seekerPosition: const GeoPoint(51.46, 7.02),
            landmarks: hospitals,
            category: MeasuringCategory.hospital,
            isSame: false,
          ),
        ],
      );

      // 2. Perimeter-biting Station Name Length Matching (24 stations biting the border)
      final ringStations = <GeoPoint>[
        for (var i = 0; i < 24; i++)
          GeoMath.destinationPoint(essen, 7200, (2 * math.pi * i) / 24),
        essen,
      ];
      final ringNames = <String>[
        for (var i = 0; i < 24; i++) 'Essen Hbf',
        'DifferentStationLength',
      ];
      final resSnl = MapGeometryEngine.analyze(
        gameAreaOuter: city,
        questions: [
          MatchingQuestion(
            id: 'reg_snl_perim',
            createdAt: DateTime(2026),
            isActive: true,
            seekerPosition: ringStations.first,
            landmarks: ringStations,
            landmarkNames: ringNames,
            category: MeasuringCategory.railStation,
            isStationNameLength: true,
            isSame: false,
          ),
        ],
        hidingZoneRadiusMeters: 600,
      );

      for (final res in [resCombo, resSnl]) {
        expect(res.validPolygons, isNotEmpty);
        expect(res.eliminatedPolygons, isNotEmpty);
        var overlapValidElim = 0;
        var overlapValidOutside = 0;
        var gapInsideCity = 0;
        for (var r = 0; r < 100; r++) {
          for (var c = 0; c < 100; c++) {
            final p = GeoPoint(
              51.37 + (r / 99.0) * 0.17,
              6.88 + (c / 99.0) * 0.26,
            );
            final inCity = MapGeometryEngine.isPointInRing(p, city);
            final inValid = MapGeometryEngine.isPointInValidRegion(p, res);
            final inElim = res.eliminatedPolygons
                .any((poly) => MapGeometryEngine.isPointInPolygon(p, poly));
            final inOutside = res.outsideMaskPolygons
                .any((poly) => MapGeometryEngine.isPointInPolygon(p, poly));
            if (inValid && inElim) overlapValidElim++;
            if (inValid && inOutside) overlapValidOutside++;
            if (inCity && !inValid && !inElim) gapInsideCity++;
          }
        }
        expect(overlapValidElim, 0);
        expect(overlapValidOutside, 0);
        expect(gapInsideCity, 0);
      }

      // 3. Matching previews clipped to validPolygons stay strictly outside eliminated areas
      final clippedVoronoi = MapGeometryEngine.matchingVoronoiPreviewPolygons(
        gameAreaPolygons: [city],
        validPolygons: resCombo.validPolygons,
        landmarks: hospitals,
        targetIndex: 0,
      );
      for (var r = 0; r < 60; r++) {
        for (var c = 0; c < 60; c++) {
          final p = GeoPoint(
            51.37 + (r / 59.0) * 0.17,
            6.88 + (c / 59.0) * 0.26,
          );
          final inPreview = clippedVoronoi
              .any((poly) => MapGeometryEngine.isPointInPolygon(p, poly));
          if (!inPreview) continue;
          final inElim = resCombo.eliminatedPolygons
              .any((poly) => MapGeometryEngine.isPointInPolygon(p, poly));
          expect(inElim, isFalse);
        }
      }
    });

    test(
        'Matching Voronoi half-plane spans full city even for distant airports and nested districts pick smallest boundary',
        () {
      // Two distant airports ~250 km south-west and ~260 km north-east of Zurich
      final airportWest = GeoMath.destinationPoint(center, 250000, 3 * math.pi / 2);
      final airportEast = GeoMath.destinationPoint(center, 250000, math.pi / 2);
      final seekerWest = GeoMath.destinationPoint(center, 1500, 3 * math.pi / 2);

      final res = MapGeometryEngine.analyze(
        gameAreaOuter: squareArea,
        questions: [
          MatchingQuestion(
            id: 'far_airports_same',
            createdAt: DateTime(2026),
            isActive: true,
            seekerPosition: seekerWest,
            landmarks: [airportWest, airportEast],
            category: MeasuringCategory.commercialAirport,
            isSame: true,
          ),
        ],
      );
      expect(res.remainingPercent, closeTo(50.0, 2.0));
      expect(
        MapGeometryEngine.isPointInValidRegion(
          GeoMath.destinationPoint(center, 3000, 3 * math.pi / 2),
          res,
        ),
        isTrue,
      );
      expect(
        MapGeometryEngine.isPointInValidRegion(
          GeoMath.destinationPoint(center, 3000, math.pi / 2),
          res,
        ),
        isFalse,
      );

      // Overlapping larger + smaller districts: evaluateMatchingDistrict must pick
      // the smallest containing district for both Seeker and Hider.
      final outerDistrict = DistrictBoundary(
        id: 'outer_d',
        name: 'Outer',
        points: squareArea,
      );
      final innerDistrict = DistrictBoundary(
        id: 'inner_d',
        name: 'Inner',
        points: [
          GeoMath.destinationPoint(center, 1500, 0),
          GeoMath.destinationPoint(center, 1500, math.pi / 2),
          GeoMath.destinationPoint(center, 1500, math.pi),
          GeoMath.destinationPoint(center, 1500, 3 * math.pi / 2),
        ],
      );
      final eval = AutoAnswerEngine.evaluateMatchingDistrict(
        seekerPosition: center,
        hiderPosition: GeoMath.destinationPoint(center, 300, 0),
        districts: [outerDistrict, innerDistrict],
      );
      expect(eval, isNotNull);
      expect(eval!.seekerDistrict.id, 'inner_d');
      expect(eval.hiderDistrict?.id, 'inner_d');
      expect(eval.isSame, isTrue);
    });

    test(
        'Matching Voronoi difference strips OverlayNG 180-degree hairpin spikes so Earcut never leaks eliminated fill into valid polygon (Essen Cinemaxx repro)',
        () {
      // Exact western Schönebeck/Frohnhausen border vertices of Essen + outer Essen loop
      const essenBorder = <GeoPoint>[
        GeoPoint(51.45033, 6.91519),
        GeoPoint(51.45128, 6.93160),
        GeoPoint(51.44734, 6.94315),
        GeoPoint(51.44932, 6.95133),
        GeoPoint(51.43947, 6.95954),
        GeoPoint(51.43698, 6.95673),
        GeoPoint(51.43326, 6.95782),
        GeoPoint(51.43185, 6.95119),
        GeoPoint(51.39000, 6.96000),
        GeoPoint(51.38500, 7.04000),
        GeoPoint(51.42000, 7.11000),
        GeoPoint(51.47500, 7.12500),
        GeoPoint(51.52500, 7.06500),
        GeoPoint(51.53000, 6.98500),
        GeoPoint(51.49500, 6.91500),
        GeoPoint(51.47000, 6.90000),
      ];
      const cinemas = <GeoPoint>[
        GeoPoint(51.43417, 7.00894), // Galerie Cinema
        GeoPoint(51.44341, 7.00690), // film studio Glückauf Kino
        GeoPoint(51.44984, 7.03281), // Eulenspiegel
        GeoPoint(51.45314, 7.01446), // Astra-Kino
        GeoPoint(51.45485, 7.01301), // Lichtburg
        GeoPoint(51.45615, 7.00741), // Man Moviethek
        GeoPoint(51.45792, 7.00326), // Cinemaxx (Berliner Platz)
        GeoPoint(51.48659, 6.97167), // Autokino Essen
      ];
      const seekerAltendorf = GeoPoint(51.4570, 6.9780);

      for (final isSame in [true, false]) {
        final q = MatchingQuestion(
          id: 'essen_cinemaxx_spike_$isSame',
          createdAt: DateTime(2026),
          isActive: true,
          seekerPosition: seekerAltendorf,
          landmarks: cinemas,
          category: MeasuringCategory.movieTheater,
          isSame: isSame,
        );
        final res = MapGeometryEngine.analyze(
          gameAreaOuter: essenBorder,
          questions: [q],
        );
        expect(res.validPolygons, isNotEmpty);
        expect(res.eliminatedPolygons, isNotEmpty);

        // 1. Neither validPolygons nor eliminatedPolygons may contain 180-deg hairpin spikes.
        for (final poly in [...res.validPolygons, ...res.eliminatedPolygons]) {
          final ring = poly.outer;
          final cosLat = math.cos(GeoMath.toRadians(51.4556));
          final xy = Float64List(ring.length * 2);
          for (var i = 0; i < ring.length; i++) {
            xy[i * 2] = ring[i].longitude * cosLat * 111320.0;
            xy[i * 2 + 1] = ring[i].latitude * 111320.0;
          }
          for (var i = 0; i < ring.length; i++) {
            final p = (i - 1 + ring.length) % ring.length;
            final n = (i + 1) % ring.length;
            final ax = xy[p * 2] - xy[i * 2];
            final ay = xy[p * 2 + 1] - xy[i * 2 + 1];
            final bx = xy[n * 2] - xy[i * 2];
            final by = xy[n * 2 + 1] - xy[i * 2 + 1];
            final dot = ax * bx + ay * by;
            if (dot > 0) {
              final la = math.sqrt(ax * ax + ay * ay);
              final lb = math.sqrt(bx * bx + by * by);
              final sinTheta = (ax * by - ay * bx).abs() / (la * lb);
              expect(sinTheta, greaterThan(1e-4));
            }
          }

          // 2. Earcut triangle area must match exact polygon area (no leaked bay triangles).
          if (poly.holes.isEmpty) {
            var polyArea = 0.0;
            for (var i = 0; i < ring.length; i++) {
              final j = (i + 1) % ring.length;
              polyArea += xy[i * 2] * xy[j * 2 + 1] - xy[j * 2] * xy[i * 2 + 1];
            }
            polyArea = polyArea.abs() * 0.5;

            final tris = Earcut.triangulateRaw(xy);
            var triArea = 0.0;
            for (var t = 0; t + 2 < tris.length; t += 3) {
              final i0 = tris[t];
              final i1 = tris[t + 1];
              final i2 = tris[t + 2];
              triArea += ((xy[i1 * 2] - xy[i0 * 2]) *
                          (xy[i2 * 2 + 1] - xy[i0 * 2 + 1]) -
                      (xy[i2 * 2] - xy[i0 * 2]) *
                          (xy[i1 * 2 + 1] - xy[i0 * 2 + 1]))
                  .abs() *
                  0.5;
            }
            expect(triArea, closeTo(polyArea, 1.0));
          }
        }
      }
    });

    test(
        'matchingAllVoronoiPreviewPolygons partitions region for all sites on both spherical and fast-local paths',
        () {
      // 1. Spherical path (<= 24 sites)
      final fourSites = [
        const GeoPoint(47.35, 8.51),
        const GeoPoint(47.35, 8.57),
        const GeoPoint(47.40, 8.51),
        const GeoPoint(47.40, 8.57),
      ];
      final cells = MapGeometryEngine.matchingAllVoronoiPreviewPolygons(
        gameAreaPolygons: [squareArea],
        landmarks: fourSites,
      );
      expect(cells.length, 4);
      for (var i = 0; i < fourSites.length; i++) {
        expect(cells[i], isNotEmpty);
        expect(
          cells[i].any((p) => MapGeometryEngine.isPointInPolygon(fourSites[i], p)),
          isTrue,
        );
        for (var j = 0; j < fourSites.length; j++) {
          if (i == j) continue;
          expect(
            cells[i]
                .any((p) => MapGeometryEngine.isPointInPolygon(fourSites[j], p)),
            isFalse,
          );
        }
      }

      // 2. Fast-local convex-clipping path (> 24 sites)
      final denseSites = <GeoPoint>[
        for (var r = 0; r < 5; r++)
          for (var c = 0; c < 6; c++)
            GeoPoint(47.34 + r * 0.015, 8.49 + c * 0.02),
      ];
      final denseCells = MapGeometryEngine.matchingAllVoronoiPreviewPolygons(
        gameAreaPolygons: [squareArea],
        landmarks: denseSites,
      );
      expect(denseCells.length, 30);
      for (var i = 0; i < denseSites.length; i++) {
        expect(denseCells[i], isNotEmpty);
        expect(
          denseCells[i]
              .any((p) => MapGeometryEngine.isPointInPolygon(denseSites[i], p)),
          isTrue,
        );
      }
      // Cached identical lookup returns same list instance
      final cachedDense = MapGeometryEngine.matchingAllVoronoiPreviewPolygons(
        gameAreaPolygons: [squareArea],
        landmarks: denseSites,
      );
      expect(identical(cachedDense, denseCells), isTrue);

      // 3. Tentacles Voronoi cells clip strictly inside the Tentacles range circle
      final tentacleSites = [
        GeoMath.destinationPoint(center, 400, 0),
        GeoMath.destinationPoint(center, 600, math.pi),
      ];
      final tentacleCells = MapGeometryEngine.tentaclesVoronoiPreviewPolygons(
        gameAreaPolygons: [squareArea],
        seekerPosition: center,
        radiusMeters: 1600,
        candidates: tentacleSites,
      );
      expect(tentacleCells.length, 2);
      expect(
        tentacleCells[0].any(
          (p) => MapGeometryEngine.isPointInPolygon(tentacleSites[0], p),
        ),
        isTrue,
      );
      expect(
        tentacleCells[1].any(
          (p) => MapGeometryEngine.isPointInPolygon(tentacleSites[1], p),
        ),
        isTrue,
      );
      // Point well outside the 1600 m tentacle circle must not lie in any cell
      final outsideCircle = GeoMath.destinationPoint(center, 2500, 0);
      expect(
        tentacleCells
            .expand((c) => c)
            .any((p) => MapGeometryEngine.isPointInPolygon(outsideCircle, p)),
        isFalse,
      );
    });
  });
}
