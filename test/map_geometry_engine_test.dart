import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_app/geometry/map_geometry_engine.dart';
import 'package:jetlag_app/models/geo_models.dart';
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
  });
}
