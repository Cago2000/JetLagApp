import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_app/models/game_models.dart';
import 'package:jetlag_app/models/geo_models.dart';
import 'package:jetlag_app/services/game_storage_service.dart';
import 'package:jetlag_app/state/game_controller.dart';
import 'package:jetlag_app/widgets/map_tracker_tab.dart';
import 'package:jetlag_app/widgets/settings_tab.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('GPS trail records local movement >= 35m during play, ignores setup & jitter, and persists', () async {
    final controller = GameController(storage: GameStorageService());
    await controller.initialize();

    // During setup, mock GPS moves should NOT accumulate a round trail.
    controller.setMockGpsLocation(const GeoPoint(51.4500, 7.0100));
    expect(controller.gpsTrail, isEmpty);

    await controller.completeSetup();

    // First point in playing phase is recorded.
    const p1 = GeoPoint(51.4500, 7.0100);
    controller.setMockGpsLocation(p1);
    expect(controller.gpsTrail.length, 1);

    // Small jitter (< 35m) is ignored.
    const jitter = GeoPoint(51.4501, 7.01005); // ~12m
    controller.setMockGpsLocation(jitter);
    expect(controller.gpsTrail.length, 1);

    // Meaningful move (~556m north) is appended.
    const p2 = GeoPoint(51.4550, 7.0100);
    controller.setMockGpsLocation(p2);
    expect(controller.gpsTrail.length, 2);
    expect(
      controller.activeGame.gpsTrailDistanceMeters,
      closeTo(GeoMath.haversineMeters(p1, p2), 0.1),
    );

    // JSON round-trip preserves gpsTrail.
    final roundTripped = JetLagGame.fromJson(controller.activeGame.toJson());
    expect(roundTripped.gpsTrail.length, 2);
    expect(roundTripped.gpsTrail.last, p2);

    // Clear trail wipes points.
    await controller.clearGpsTrail();
    expect(controller.gpsTrail, isEmpty);
    controller.dispose();
  });

  testWidgets('Settings toggle controls GPS trail polyline on map and Clear Trail clears it', (tester) async {
    final controller = GameController(storage: GameStorageService());
    await controller.initialize();
    await controller.completeSetup();

    controller.setMockGpsLocation(const GeoPoint(51.4500, 7.0100));
    controller.setMockGpsLocation(const GeoPoint(51.4560, 7.0100));
    controller.setMockGpsLocation(const GeoPoint(51.4560, 7.0200));
    expect(controller.gpsTrail.length, 3);

    List<Polyline> renderedPolylines = const [];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              Expanded(
                child: MapTrackerTab(
                  controller: controller,
                  mapBuilder: (
                    context, {
                    required mapController,
                    required initialCenter,
                    required polygons,
                    required polylines,
                    required circles,
                    required markers,
                    required onCameraCenterChanged,
                    required onTap,
                  }) {
                    renderedPolylines = polylines;
                    return const SizedBox.expand();
                  },
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  child: MapVisualSettingsSection(controller: controller),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Off by default -> no cyan trail polyline.
    expect(controller.showGpsTrail, isFalse);
    expect(
      renderedPolylines.where((p) => p.color == const Color(0xFF06B6D4)),
      isEmpty,
    );

    // Toggle switch on -> trail polyline rendered with 3 vertices.
    await tester.ensureVisible(
      find.byKey(const Key('settings_gps_trail_switch')),
    );
    await tester.tap(find.byKey(const Key('settings_gps_trail_switch')));
    await tester.pumpAndSettle();

    expect(controller.showGpsTrail, isTrue);
    final cyanLines = renderedPolylines
        .where((p) => p.color == const Color(0xFF06B6D4))
        .toList();
    expect(cyanLines.length, 1);
    expect(cyanLines.first.points.length, 3);

    // Clear Trail removes points and polyline.
    await tester.ensureVisible(
      find.byKey(const Key('settings_clear_gps_trail_btn')),
    );
    await tester.tap(find.byKey(const Key('settings_clear_gps_trail_btn')));
    await tester.pumpAndSettle();

    expect(controller.gpsTrail, isEmpty);
    expect(
      renderedPolylines.where((p) => p.color == const Color(0xFF06B6D4)),
      isEmpty,
    );

    controller.dispose();
  });
}
