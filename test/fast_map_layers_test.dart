import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_app/geometry/map_geometry_engine.dart';
import 'package:jetlag_app/models/game_models.dart';
import 'package:jetlag_app/models/geo_models.dart';
import 'package:jetlag_app/models/map_layer_models.dart';
import 'package:jetlag_app/models/question_models.dart';
import 'package:jetlag_app/models/station_models.dart';
import 'package:jetlag_app/services/location_service.dart';
import 'package:jetlag_app/state/game_controller.dart';
import 'package:jetlag_app/widgets/app_osm_tile_layer.dart';
import 'package:jetlag_app/widgets/fast_map_layers.dart';
import 'package:jetlag_app/widgets/map_hud_widgets.dart';
import 'package:jetlag_app/widgets/map_overlays_builder.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SteppingLocationService extends LocationService {
  int _step = 0;

  @override
  Future<bool> hasLocationPermission() async => true;

  @override
  Future<LocationResult> getCurrentLocation() async => getBackgroundLocation();

  @override
  Future<LocationResult> getBackgroundLocation() async {
    _step++;
    return LocationResult.success(
      GeoPoint(51.4556 + _step * 0.0004, 7.0116 + _step * 0.0004),
    );
  }
}

void main() {
  group('FastRegionScene & FastStationsLayer', () {
    List<SelectedRegion> buildGridCities(int rows, int cols) {
      final list = <SelectedRegion>[];
      const baseLat = 51.38;
      const baseLng = 6.70;
      const dLat = 0.04;
      const dLng = 0.06;
      for (var r = 0; r < rows; r++) {
        for (var c = 0; c < cols; c++) {
          final lat0 = baseLat + r * dLat;
          final lng0 = baseLng + c * dLng;
          list.add(
            SelectedRegion(
              id: 'c_${r}_$c',
              name: 'City_${r}_$c',
              placeType: 'city',
              points: [
                GeoPoint(lat0, lng0),
                GeoPoint(lat0, lng0 + dLng),
                GeoPoint(lat0 + dLat, lng0 + dLng),
                GeoPoint(lat0 + dLat, lng0),
              ],
            ),
          );
        }
      }
      return list;
    }

    test(
        'FastRegionScene pre-triangulates 24-city grid, outside mask, and eliminated holes into compact GPU batches',
        () {
      final cities = buildGridCities(3, 8);
      final cityPolys = [for (final c in cities) c.points];
      final radar = RadarQuestion(
        id: 'r1',
        createdAt: DateTime(2026, 12, 24),
        isActive: true,
        center: const GeoPoint(51.44, 6.94),
        radiusMeters: 4000,
        isHit: false,
      );
      final analysis = MapGeometryEngine.analyze(
        gameAreaOuter: cityPolys.first,
        gameAreaPolygons: cityPolys,
        questions: [radar],
      );

      final scene = FastRegionScene.build(
        crs: const Epsg3857(),
        cityRegions: cities,
        fallbackPolygons: cityPolys,
        analysis: analysis,
        isJetLagTheme: true,
        multiCityFillAlpha: 0.08,
        singleCityFillAlpha: 0.06,
        singleCityBorderWidth: 3.0,
      );
      addTearDown(scene.dispose);

      expect(scene.isEmpty, isFalse);
      expect(scene.totalTriangles, greaterThan(40));
      // 24 cities grouped by <= 8 palette colors + 1 outside mask + 1 eliminated fill <= 10 batches
      expect(scene.fillBatchCount, lessThanOrEqualTo(10));
      // <= 8 city border color paths + 1 red eliminated border path <= 9 paths
      expect(scene.borderBatchCount, lessThanOrEqualTo(9));
    });

    test('hitTestFastStation picks closest pin and respects priority', () {
      final camera = MapCamera(
        crs: const Epsg3857(),
        center: const LatLng(51.45, 7.01),
        zoom: 13.0,
        rotation: 0.0,
        nonRotatedSize: const Size(400, 700),
      );

      const stNormal = TrainStation(
        id: 'st1',
        name: 'Essen Hbf',
        location: GeoPoint(51.4510, 7.0140),
        source: StationSource.api,
      );
      const stHighlight = TrainStation(
        id: 'st2',
        name: 'Essen West',
        location: GeoPoint(51.4512, 7.0142),
        source: StationSource.api,
      );
      const stFar = TrainStation(
        id: 'st3',
        name: 'Dortmund Hbf',
        location: GeoPoint(51.5179, 7.4593),
        source: StationSource.api,
      );

      final pins = [
        FastStationPin(
          station: stNormal,
          fillColor: Colors.teal,
          borderColor: Colors.white,
          borderWidth: 1.8,
          radiusPx: 14,
          iconSizePx: 15,
          priority: 1,
        ),
        FastStationPin(
          station: stHighlight,
          fillColor: Colors.teal,
          borderColor: Colors.blue,
          borderWidth: 3.2,
          radiusPx: 16,
          iconSizePx: 15,
          priority: 2,
        ),
        FastStationPin(
          station: stFar,
          fillColor: Colors.orange,
          borderColor: Colors.white,
          borderWidth: 1.8,
          radiusPx: 14,
          iconSizePx: 15,
          priority: 1,
        ),
      ];

      // Overlapping tap right on stNormal prefers higher-priority stHighlight.
      final hitOverlap = hitTestFastStation(
        camera: camera,
        tapLatLng: const LatLng(51.4510, 7.0140),
        pins: pins,
      );
      expect(hitOverlap?.id, 'st2');

      // Tap far away returns null.
      final miss = hitTestFastStation(
        camera: camera,
        tapLatLng: const LatLng(51.30, 6.80),
        pins: pins,
      );
      expect(miss, isNull);

      // Tap right on stFar returns stFar.
      final hitFar = hitTestFastStation(
        camera: camera,
        tapLatLng: const LatLng(51.5179, 7.4593),
        pins: pins,
      );
      expect(hitFar?.id, 'st3');
    });

    testWidgets(
        'FastRegionOverlayLayer and FastStationsLayer render inside FlutterMap with rotation and taps',
        (tester) async {
      final cities = buildGridCities(2, 5);
      final cityPolys = [for (final c in cities) c.points];
      final analysis = MapGeometryEngine.analyze(
        gameAreaOuter: cityPolys.first,
        gameAreaPolygons: cityPolys,
        questions: const [],
      );
      final stations = [
        for (var i = 0; i < 60; i++)
          TrainStation(
            id: 's_$i',
            name: 'Station $i',
            location: GeoPoint(
              51.39 + (i % 6) * 0.01,
              6.72 + (i ~/ 6) * 0.02,
            ),
            source: StationSource.api,
          ),
      ];
      final pins = [
        for (final s in stations)
          FastStationPin(
            station: s,
            fillColor: Colors.teal,
            borderColor: Colors.white,
            borderWidth: 1.8,
            radiusPx: 14,
            iconSizePx: 15,
            showHidingZone: true,
            hidingZoneFillColor: Colors.teal.withValues(alpha: 0.07),
            hidingZoneBorderColor: Colors.teal.withValues(alpha: 0.45),
            hidingZoneRadiusMeters: 500,
            drawShadow: true,
            priority: 1,
          ),
      ];

      final mapController = MapController();
      TrainStation? tapped;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 600,
              child: FlutterMap(
                mapController: mapController,
                options: MapOptions(
                  initialCenter: const LatLng(51.42, 6.82),
                  initialZoom: 11.5,
                  initialRotation: 25.0,
                  onTap: (_, latLng) {
                    tapped = hitTestFastStation(
                      camera: mapController.camera,
                      tapLatLng: latLng,
                      pins: pins,
                    );
                  },
                ),
                children: [
                  FastRegionOverlayLayer(
                    cityRegions: cities,
                    fallbackPolygons: cityPolys,
                    analysis: analysis,
                    isJetLagTheme: true,
                  ),
                  FastStationsLayer(pins: pins),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(FastRegionOverlayLayer), findsOneWidget);
      expect(find.byType(FastStationsLayer), findsOneWidget);
      // Zero Marker widgets mounted for all 60 stations!
      expect(find.byType(MarkerLayer), findsNothing);

      // Pan & rotate map repeatedly to verify zero painter errors.
      mapController.move(const LatLng(51.43, 6.85), 12.5);
      await tester.pump();
      mapController.rotate(45.0);
      await tester.pump();

      // Tap directly on a visible station's screen offset (even while rotated 45 deg!).
      final targetStation = stations.firstWhere(
        (s) =>
            (s.location.latitude - 51.43).abs() < 0.015 &&
            (s.location.longitude - 6.84).abs() < 0.015,
      );
      final screenPt = mapController.camera.latLngToScreenOffset(
        LatLng(
          targetStation.location.latitude,
          targetStation.location.longitude,
        ),
      );
      final mapTopLeft = tester.getTopLeft(find.byType(FlutterMap));
      await tester.tapAt(mapTopLeft + screenPt);
      await tester.pump(const Duration(milliseconds: 400));
      expect(tapped?.id, targetStation.id);

      mapController.dispose();
    });

    testWidgets(
        'FastRailTracksScene and FastRailTracksLayer batch heavy and light rail tracks cleanly under rotation',
        (tester) async {
      final tracks = [
        const RailTrack(
          category: RailTrackCategory.heavyRail,
          points: [
            GeoPoint(51.44, 6.96),
            GeoPoint(51.45, 7.01),
            GeoPoint(51.46, 7.06),
          ],
        ),
        const RailTrack(
          category: RailTrackCategory.lightRail,
          points: [
            GeoPoint(51.445, 7.00),
            GeoPoint(51.455, 7.015),
          ],
        ),
      ];

      final scene = FastRailTracksScene.build(
        crs: const Epsg3857(),
        tracks: tracks,
      );
      expect(scene.isEmpty, isFalse);
      expect(scene.heavyRailSegmentCount, 1);
      expect(scene.lightRailSegmentCount, 1);

      final mapController = MapController();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 600,
              child: FlutterMap(
                mapController: mapController,
                options: const MapOptions(
                  initialCenter: LatLng(51.45, 7.01),
                  initialZoom: 12.0,
                  initialRotation: 30.0,
                ),
                children: [
                  FastRailTracksLayer(tracks: tracks),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(FastRailTracksLayer), findsOneWidget);

      mapController.move(const LatLng(51.46, 7.03), 13.5);
      await tester.pump();
      mapController.rotate(60.0);
      await tester.pump();

      mapController.dispose();
    });

    test(
        'FastRegionScene strips 180-degree hairpin spikes before Earcut triangulation',
        () {
      // Square with a 180-degree backtracking spike sticking inward along its top edge
      const ringWithSpike = <GeoPoint>[
        GeoPoint(51.40, 7.00),
        GeoPoint(51.40, 7.10),
        GeoPoint(51.50, 7.10),
        GeoPoint(51.50, 7.05),
        GeoPoint(51.50, 7.08), // 180° hairpin backtracking back along top edge!
        GeoPoint(51.50, 7.00),
      ];
      final analysis = RegionAnalysis(
        validPolygons: const [GeoPolygon(outer: ringWithSpike)],
        eliminatedPolygons: const [],
        outsideMaskPolygons: const [],
        totalAreaSqKm: 1,
        remainingAreaSqKm: 1,
        eliminatedAreaSqKm: 0,
      );
      final scene = FastRegionScene.build(
        crs: const Epsg3857(),
        cityRegions: const [],
        fallbackPolygons: const [ringWithSpike],
        analysis: analysis,
        isJetLagTheme: true,
        multiCityFillAlpha: 0.08,
        singleCityFillAlpha: 0.06,
        singleCityBorderWidth: 3.0,
      );
      addTearDown(scene.dispose);

      // Clean 4-corner square after collapsing spike -> exactly 2 triangles (or 3 if midpoint kept)
      expect(scene.totalTriangles, lessThanOrEqualTo(3));
      expect(scene.isEmpty, isFalse);
    });

    test('hitTestFastLandmark prefers labeled pins and builds tap message', () {
      final camera = MapCamera(
        crs: const Epsg3857(),
        center: const LatLng(51.45, 7.01),
        zoom: 13.0,
        rotation: 0.0,
        nonRotatedSize: const Size(400, 700),
      );
      final compactPin = FastLandmarkPin(
        location: const GeoPoint(51.4510, 7.0140),
        name: 'Small Park',
        category: MeasuringCategory.park,
        icon: Icons.park,
        fillColor: Colors.deepPurple.shade700,
        showLabel: false,
      );
      final labeledPin = FastLandmarkPin(
        location: const GeoPoint(51.4512, 7.0142),
        name: 'Gruga Park',
        category: MeasuringCategory.park,
        icon: Icons.park,
        fillColor: Colors.deepPurple.shade700,
        showLabel: true,
        seekerLoc: const GeoPoint(51.4500, 7.0100),
      );

      final hit = hitTestFastLandmark(
        camera: camera,
        tapLatLng: const LatLng(51.4510, 7.0140),
        pins: [compactPin, labeledPin],
      );
      expect(hit?.name, 'Gruga Park');
      expect(hit!.buildTapMessage(), contains('Park: Gruga Park'));
      expect(hit.buildTapMessage(), contains('Seeker'));
    });

    testWidgets(
        'FastLandmarksLayer renders 250 landmarks in single CustomPaint with rotation and taps',
        (tester) async {
      final pins = [
        for (var i = 0; i < 250; i++)
          FastLandmarkPin(
            location: GeoPoint(
              51.39 + (i % 15) * 0.005,
              6.72 + (i ~/ 15) * 0.008,
            ),
            name: 'Landmark $i',
            category: i.isEven
                ? MeasuringCategory.park
                : MeasuringCategory.museum,
            icon: i.isEven ? Icons.park : Icons.museum,
            fillColor: Colors.deepPurple.shade700,
            showLabel: i < 5,
          ),
      ];
      final mapController = MapController();
      FastLandmarkPin? tapped;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 600,
              child: FlutterMap(
                mapController: mapController,
                options: MapOptions(
                  initialCenter: const LatLng(51.42, 6.78),
                  initialZoom: 12.0,
                  initialRotation: 20.0,
                  onTap: (_, latLng) {
                    tapped = hitTestFastLandmark(
                      camera: mapController.camera,
                      tapLatLng: latLng,
                      pins: pins,
                    );
                  },
                ),
                children: [
                  FastLandmarksLayer(pins: pins),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(FastLandmarksLayer), findsOneWidget);
      expect(find.byType(MarkerLayer), findsNothing);

      final target = pins.firstWhere(
        (p) =>
            (p.location.latitude - 51.42).abs() < 0.01 &&
            (p.location.longitude - 6.78).abs() < 0.01,
      );
      final screenPt = mapController.camera.latLngToScreenOffset(
        LatLng(target.location.latitude, target.location.longitude),
      );
      final mapTopLeft = tester.getTopLeft(find.byType(FlutterMap));
      await tester.tapAt(mapTopLeft + screenPt);
      await tester.pump(const Duration(milliseconds: 400));
      expect(tapped?.name, target.name);

      mapController.dispose();
    });

    test(
        'Silent GPS-only updates bump gpsPinRevision without invalidating mapOverlayRevision',
        () async {
      SharedPreferences.setMockInitialValues({});
      final controller = GameController(
        locationService: _SteppingLocationService(),
      );
      await controller.initialize();
      await controller.setPresetCircleGameArea(
        const GeoPoint(51.4556, 7.0116),
        4000,
      );
      controller.setShowLandmarkPreviewsOnMap(false);
      await controller.setGpsTrackingMode(GpsTrackingMode.whileUsingApp);

      final revBefore = controller.mapOverlayRevision;
      final gpsRevBefore = controller.gpsPinRevision;

      await controller.fetchCurrentLocation(silent: true);

      expect(controller.gpsPinRevision, greaterThan(gpsRevBefore));
      expect(controller.mapOverlayRevision, revBefore);

      controller.dispose();
    });

    testWidgets(
        'Simple terrain layer renders FastDistrictBordersLayer and is selectable in TerrainLayerButton',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = GameController(
        locationService: _SteppingLocationService(),
      );
      await controller.initialize();
      expect(
        controller.availableTerrainLayers,
        containsAll([
          MapTerrainLayer.standard,
          MapTerrainLayer.satellite,
          MapTerrainLayer.simple,
        ]),
      );
      expect(controller.terrainLayer, MapTerrainLayer.standard);

      const districts = [
        DistrictBoundary(
          id: 'd1',
          name: 'Kreis 1',
          points: [
            GeoPoint(51.44, 6.99),
            GeoPoint(51.44, 7.02),
            GeoPoint(51.46, 7.02),
            GeoPoint(51.46, 6.99),
          ],
        ),
        DistrictBoundary(
          id: 'd2',
          name: 'Kreis 2',
          points: [
            GeoPoint(51.46, 6.99),
            GeoPoint(51.46, 7.02),
            GeoPoint(51.48, 7.02),
            GeoPoint(51.48, 6.99),
          ],
        ),
      ];

      const cities = [
        DistrictBoundary(
          id: 'c1',
          name: 'Essen',
          points: [
            GeoPoint(51.43, 6.98),
            GeoPoint(51.43, 7.03),
            GeoPoint(51.49, 7.03),
            GeoPoint(51.49, 6.98),
          ],
        ),
      ];

      final scene = FastDistrictBordersScene.build(
        crs: const Epsg3857(),
        districts: districts,
        cities: cities,
      );
      expect(scene.isEmpty, isFalse);
      expect(scene.districtCount, 2);
      expect(scene.cityCount, 1);

      final mapController = MapController();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                SizedBox(
                  width: 400,
                  height: 600,
                  child: FlutterMap(
                    mapController: mapController,
                    options: const MapOptions(
                      initialCenter: LatLng(51.46, 7.005),
                      initialZoom: 12.0,
                      initialRotation: 15.0,
                      backgroundColor: Color(0xFFF2F4F7),
                    ),
                    children: const [
                      FastDistrictBordersLayer(
                        districts: districts,
                        cities: cities,
                      ),
                    ],
                  ),
                ),
                Align(
                  alignment: Alignment.bottomRight,
                  child: ListenableBuilder(
                    listenable: controller,
                    builder: (_, _) => TerrainLayerButton(
                      selected: controller.terrainLayer,
                      layers: controller.availableTerrainLayers,
                      onSelected: controller.setTerrainLayer,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(FastDistrictBordersLayer), findsOneWidget);

      mapController.move(const LatLng(51.45, 7.01), 13.0);
      mapController.rotate(45.0);
      await tester.pump();

      await tester.tap(find.byTooltip('Terrain layers'));
      await tester.pumpAndSettle();
      expect(find.text('Standard'), findsOneWidget);
      expect(find.text('Satellite'), findsOneWidget);
      expect(find.text('Simple'), findsOneWidget);
      await tester.tap(find.text('Satellite'));
      await tester.pumpAndSettle();
      expect(controller.terrainLayer, MapTerrainLayer.satellite);

      await tester.tap(find.byTooltip('Terrain layers'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Simple'));
      await tester.pumpAndSettle();
      expect(controller.terrainLayer, MapTerrainLayer.simple);

      mapController.dispose();
      controller.dispose();
    });

    testWidgets(
        'Satellite layer leaves hiding zone radius fills transparent and Sea Level layer uses polygon outlines without region fills',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = GameController(
        locationService: _SteppingLocationService(),
      );
      await controller.initialize();

      const cityA = SelectedRegion(
        id: 'c_a',
        name: 'City A',
        placeType: 'city',
        points: [
          GeoPoint(51.40, 6.95),
          GeoPoint(51.40, 7.05),
          GeoPoint(51.48, 7.05),
          GeoPoint(51.48, 6.95),
        ],
      );
      const cityB = SelectedRegion(
        id: 'c_b',
        name: 'City B',
        placeType: 'city',
        points: [
          GeoPoint(51.40, 7.05),
          GeoPoint(51.40, 7.15),
          GeoPoint(51.48, 7.15),
          GeoPoint(51.48, 7.05),
        ],
      );

      // FastRegionScene skips fill batches when fill alpha is 0 (Sea Level)
      // while preserving polygon outline borders for both single and multi-city.
      final multiFilled = FastRegionScene.build(
        crs: const Epsg3857(),
        cityRegions: const [cityA, cityB],
        fallbackPolygons: const [],
        analysis: null,
        isJetLagTheme: false,
        multiCityFillAlpha: 0.08,
        singleCityFillAlpha: 0.06,
        singleCityBorderWidth: 3.0,
      );
      final multiOutlineOnly = FastRegionScene.build(
        crs: const Epsg3857(),
        cityRegions: const [cityA, cityB],
        fallbackPolygons: const [],
        analysis: null,
        isJetLagTheme: false,
        multiCityFillAlpha: 0.0,
        singleCityFillAlpha: 0.0,
        singleCityBorderWidth: 3.0,
      );
      expect(multiFilled.fillBatchCount, greaterThan(0));
      expect(multiOutlineOnly.fillBatchCount, 0);
      expect(multiOutlineOnly.borderBatchCount, multiFilled.borderBatchCount);
      multiFilled.dispose();
      multiOutlineOnly.dispose();

      final singleFilled = FastRegionScene.build(
        crs: const Epsg3857(),
        cityRegions: const [cityA],
        fallbackPolygons: [cityA.points],
        analysis: null,
        isJetLagTheme: false,
        multiCityFillAlpha: 0.08,
        singleCityFillAlpha: 0.06,
        singleCityBorderWidth: 3.0,
      );
      final singleOutlineOnly = FastRegionScene.build(
        crs: const Epsg3857(),
        cityRegions: const [cityA],
        fallbackPolygons: [cityA.points],
        analysis: null,
        isJetLagTheme: false,
        multiCityFillAlpha: 0.0,
        singleCityFillAlpha: 0.0,
        singleCityBorderWidth: 3.0,
      );
      expect(singleFilled.fillBatchCount, 1);
      expect(singleOutlineOnly.fillBatchCount, 0);
      expect(singleOutlineOnly.borderBatchCount, 1);
      singleFilled.dispose();
      singleOutlineOnly.dispose();

      // Eliminated / marked-off polygons also drop fill color on Sea Level while keeping outlines.
      const elimAnalysis = RegionAnalysis(
        validPolygons: [GeoPolygon(outer: [
          GeoPoint(51.40, 6.95),
          GeoPoint(51.40, 7.00),
          GeoPoint(51.48, 7.00),
          GeoPoint(51.48, 6.95),
        ])],
        eliminatedPolygons: [GeoPolygon(outer: [
          GeoPoint(51.40, 7.00),
          GeoPoint(51.40, 7.05),
          GeoPoint(51.48, 7.05),
          GeoPoint(51.48, 7.00),
        ])],
        outsideMaskPolygons: [],
        totalAreaSqKm: 10,
        remainingAreaSqKm: 5,
        eliminatedAreaSqKm: 5,
      );
      final elimFilled = FastRegionScene.build(
        crs: const Epsg3857(),
        cityRegions: const [cityA],
        fallbackPolygons: [cityA.points],
        analysis: elimAnalysis,
        isJetLagTheme: false,
        multiCityFillAlpha: 0.08,
        singleCityFillAlpha: 0.06,
        singleCityBorderWidth: 3.0,
        fillEliminatedPolygons: true,
      );
      final elimOutlineOnly = FastRegionScene.build(
        crs: const Epsg3857(),
        cityRegions: const [cityA],
        fallbackPolygons: [cityA.points],
        analysis: elimAnalysis,
        isJetLagTheme: false,
        multiCityFillAlpha: 0.0,
        singleCityFillAlpha: 0.0,
        singleCityBorderWidth: 3.0,
        fillEliminatedPolygons: false,
      );
      expect(elimFilled.fillBatchCount, 2); // single-city + eliminated red fill
      expect(elimOutlineOnly.fillBatchCount, 0);
      expect(elimOutlineOnly.borderBatchCount, elimFilled.borderBatchCount);
      elimFilled.dispose();
      elimOutlineOnly.dispose();

      // Station hiding zones have tinted fill on Standard, transparent fill (outline only) on Satellite.
      await controller.setGameAreaPoints(cityA.points);
      await controller.setStationsAndDistrictsForTest(
        stations: const [
          TrainStation(
            id: 'st_1',
            name: 'Central Station',
            location: GeoPoint(51.44, 7.00),
            source: StationSource.api,
          ),
        ],
      );
      await controller.setShowStationHidingZones(true);

      controller.setTerrainLayer(MapTerrainLayer.standard);
      final stdPins = buildMainMapStationPins(controller);
      expect(stdPins, hasLength(1));
      expect(stdPins.single.showHidingZone, isTrue);
      expect(stdPins.single.hidingZoneFillColor, isNotNull);
      expect(stdPins.single.hidingZoneBorderColor, isNotNull);

      controller.setTerrainLayer(MapTerrainLayer.satellite);
      final satPins = buildMainMapStationPins(controller);
      expect(satPins, hasLength(1));
      expect(satPins.single.showHidingZone, isTrue);
      expect(satPins.single.hidingZoneFillColor, isNull);
      expect(satPins.single.hidingZoneBorderColor, isNotNull);

      controller.dispose();
    });

    testWidgets(
        'Map zoom-out clamps to single-world minZoom and FastMapLayers survive extreme zoom',
        (tester) async {
      final mapController = MapController();
      const city = SelectedRegion(
        id: 'c_zoom',
        name: 'Essen',
        placeType: 'city',
        points: [
          GeoPoint(51.40, 6.95),
          GeoPoint(51.40, 7.05),
          GeoPoint(51.48, 7.05),
          GeoPoint(51.48, 6.95),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 800,
              child: FlutterMap(
                mapController: mapController,
                options: MapOptions(
                  initialCenter: const LatLng(51.45, 7.01),
                  initialZoom: 12.0,
                  minZoom: kAppMapMinZoom,
                  maxZoom: kAppMapMaxZoom,
                  cameraConstraint: kAppMapCameraConstraint,
                ),
                children: const [
                  FastRegionOverlayLayer(
                    cityRegions: [city],
                    isJetLagTheme: false,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // Zooming out to 0 or negative must clamp to kAppMapMinZoom (>= 3.0)
      // so the map never duplicates into multiple worlds or hangs painters.
      mapController.move(const LatLng(51.45, 7.01), 0.0);
      await tester.pump();
      expect(mapController.camera.zoom, greaterThanOrEqualTo(kAppMapMinZoom));

      mapController.move(const LatLng(51.45, 7.01), -5.0);
      await tester.pump();
      expect(mapController.camera.zoom, greaterThanOrEqualTo(kAppMapMinZoom));

      // Panning toward extreme poles / antimeridian stays contained inside single world.
      mapController.move(const LatLng(89.0, 179.0), kAppMapMinZoom);
      await tester.pump();
      expect(mapController.camera.center.latitude, lessThan(85.0));
      expect(mapController.camera.center.longitude, lessThan(180.0));

      mapController.dispose();
    });
  });
}
