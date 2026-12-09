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
  });
}
