import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jetlag_app/geometry/map_geometry_engine.dart';
import 'package:jetlag_app/models/geo_models.dart';
import 'package:jetlag_app/models/question_models.dart';
import 'package:jetlag_app/services/elevation_service.dart';
import 'package:jetlag_app/widgets/sea_level_overlay.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

/// Builds a 256×256 constant-elevation Terrarium RGBA buffer encoding [meters].
({Uint8List rgba, int width, int height}) _encodeConstantTerrariumTile(
  double meters,
) {
  final raw = ((meters + 32768.0) * 256.0).round().clamp(0, 16777215);
  final r = (raw >> 16) & 0xFF;
  final g = (raw >> 8) & 0xFF;
  final b = raw & 0xFF;
  final rgba = Uint8List(256 * 256 * 4);
  for (var i = 0; i < 256 * 256; i++) {
    final off = i * 4;
    rgba[off] = r;
    rgba[off + 1] = g;
    rgba[off + 2] = b;
    rgba[off + 3] = 255;
  }
  return (rgba: rgba, width: 256, height: 256);
}

void main() {
  group('ElevationService Terrarium edge clamping & fallback', () {
    test(
        'fetchElevations clamps left/top 0.5px tile border points cleanly and retries transient 500s',
        () async {
      // Choose an exact tile boundary coordinate at zoom 13 where fracX is 0.0001
      // (leftmost <0.5 px of tile x=4255, y=2741) so gx = frac*256 - 0.5 < 0!
      const z = 13;
      const n = 1 << z;
      final borderLng = (4255.0001 / n) * 360.0 - 180.0;
      const borderLat = 51.4556;
      final borderPoint = GeoPoint(borderLat, borderLng);

      var tileAttempts = 0;
      final service = ElevationService(
        client: MockClient((req) async {
          tileAttempts++;
          if (tileAttempts == 1) {
            return http.Response('Temporary error', 500);
          }
          return http.Response.bytes(Uint8List.fromList([1, 2, 3, 4]), 200);
        }),
        tileDecoder: (_) async => _encodeConstantTerrariumTile(142.5),
      );

      final res = await service.fetchElevations([borderPoint]);
      expect(res.isSuccess, isTrue);
      expect(res.elevationsMeters.length, 1);
      expect(res.elevationsMeters.first, closeTo(142.5, 0.2));
      expect(tileAttempts, 2); // 1 transient 500 + 1 successful retry
    });

    test('fetchElevations falls back to Open-Meteo when Terrarium fails',
        () async {
      var openMeteoCalled = false;
      final service = ElevationService(
        client: MockClient((req) async {
          if (req.url.host.contains('amazonaws.com')) {
            return http.Response('Not found', 404);
          }
          openMeteoCalled = true;
          return http.Response(
            jsonEncode({'elevation': [88.0, 210.5]}),
            200,
          );
        }),
      );

      final res = await service.fetchElevations(const [
        GeoPoint(51.45, 7.01),
        GeoPoint(51.46, 7.02),
      ]);
      expect(openMeteoCalled, isTrue);
      expect(res.isSuccess, isTrue);
      expect(res.elevationsMeters, [88.0, 210.5]);
    });

    test(
        'MapGeometryEngine Sea Level analysis invalidates cache when elevationGrid loads later',
        () {
      final squareArea = [
        const GeoPoint(51.44, 7.00),
        const GeoPoint(51.44, 7.04),
        const GeoPoint(51.48, 7.04),
        const GeoPoint(51.48, 7.00),
      ];
      final seaQ = MeasuringQuestion(
        id: 'sea_cache_test',
        createdAt: DateTime(2026),
        isActive: true,
        seekerPosition: const GeoPoint(51.46, 7.02),
        landmarks: const [],
        category: MeasuringCategory.seaLevel,
        seekerElevationMeters: 150.0,
        isCloser: true, // LOWER than 150 m
      );

      // 1. Analyze BEFORE elevationGrid loads -> unclipped full area
      final before = MapGeometryEngine.analyze(
        gameAreaOuter: squareArea,
        questions: [seaQ],
        elevationGrid: null,
      );
      expect(before.remainingPercent, closeTo(100.0, 0.5));

      // 2. Analyze AFTER elevationGrid loads (south half 80m, north half 220m)
      final grid = ElevationGrid(
        minLat: 51.43,
        maxLat: 51.49,
        minLng: 6.99,
        maxLng: 7.05,
        rows: 6,
        cols: 6,
        elevationsMeters: [
          for (var r = 0; r < 6; r++)
            for (var c = 0; c < 6; c++) r < 3 ? 80 : 220,
        ],
      );
      final after = MapGeometryEngine.analyze(
        gameAreaOuter: squareArea,
        questions: [seaQ],
        elevationGrid: grid,
      );
      expect(after.remainingPercent, lessThan(70.0));
      expect(after.remainingPercent, greaterThan(20.0));
    });
  });

  group('SeaLevelPalette & SeaLevelOverlayLayer', () {
    test('SeaLevelPalette colors water blue and spans low-to-high ramp', () {
      expect(SeaLevelPalette.colorFor(0, 0, 500), SeaLevelPalette.water);
      expect(SeaLevelPalette.colorFor(-5, -10, 500), SeaLevelPalette.water);
      final low = SeaLevelPalette.colorFor(5, 0, 500);
      final high = SeaLevelPalette.colorFor(500, 0, 500);
      expect(low, isNot(equals(high)));
    });

    testWidgets(
        'SeaLevelOverlayLayer renders direct ui.Image CustomPaint inside FlutterMap and disposes cleanly',
        (WidgetTester tester) async {
      final grid = ElevationGrid(
        minLat: 51.44,
        maxLat: 51.48,
        minLng: 7.00,
        maxLng: 7.04,
        rows: 4,
        cols: 4,
        elevationsMeters: [
          for (var r = 0; r < 4; r++)
            for (var c = 0; c < 4; c++) 50 + r * 40 + c * 10,
        ],
      );
      final area = [
        [
          const GeoPoint(51.445, 7.005),
          const GeoPoint(51.445, 7.035),
          const GeoPoint(51.475, 7.035),
          const GeoPoint(51.475, 7.005),
        ],
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FlutterMap(
              options: const MapOptions(
                initialCenter: LatLng(51.46, 7.02),
                initialZoom: 12,
              ),
              children: [
                SeaLevelOverlayLayer(
                  grid: grid,
                  areaPolygons: area,
                  opacity: 0.7,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
      await tester.pump();

      expect(find.byType(SeaLevelOverlayLayer), findsOneWidget);
      expect(find.byType(CustomPaint), findsWidgets);
      expect(find.byType(OverlayImageLayer), findsNothing);

      // Unmount to verify ui.Image disposal does not throw
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });
}
