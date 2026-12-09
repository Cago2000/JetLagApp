import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_app/models/game_models.dart';
import 'package:jetlag_app/models/geo_models.dart';
import 'package:jetlag_app/models/question_models.dart';
import 'package:jetlag_app/services/game_storage_service.dart';
import 'package:jetlag_app/services/location_service.dart';
import 'package:jetlag_app/state/game_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeLocationService extends LocationService {
  @override
  Future<LocationResult> getCurrentLocation() async =>
      const LocationResult.success(GeoPoint(47.3769, 8.5417));
}

class _ThrowingStorageService extends GameStorageService {
  @override
  Future<({List<JetLagGame> games, String? activeGameId})> loadAll() async {
    throw StateError('Simulated storage failure');
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('GameController persists game area, questions, and undo across reload',
      () async {
    final controller = GameController(locationService: _FakeLocationService());
    await controller.initialize();

    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      10000,
    );
    expect(controller.analysis.totalAreaSqKm, greaterThan(250));

    await controller.addRadarQuestion(
      center: const GeoPoint(47.3769, 8.5417),
      radiusMeters: 3000,
      isHit: true,
    );
    expect(controller.activeGame.questions.length, 1);
    expect(controller.analysis.remainingAreaSqKm, closeTo(28.27, 1.5));

    // Reload from SharedPreferences
    final reloaded = GameController(locationService: _FakeLocationService());
    await reloaded.initialize();
    expect(reloaded.activeGame.questions.length, 1);
    expect(reloaded.analysis.remainingAreaSqKm, closeTo(28.27, 1.5));

    await reloaded.undoLastQuestion();
    expect(reloaded.activeGame.questions, isEmpty);

    controller.dispose();
    reloaded.dispose();
  });

  test('GameController updates timers and hiding zone when game size changes',
      () async {
    final controller = GameController(locationService: _FakeLocationService());
    await controller.initialize();

    await controller.setGameSize(GameSize.large);
    expect(controller.activeGame.size, GameSize.large);
    expect(controller.activeGame.hidingTimer.totalSeconds, 180 * 60);
    expect(controller.activeGame.size.hidingZoneRadiusMeters, 1000);

    await controller.addCardFromCatalog(CardCatalog.templates.first);
    expect(controller.activeGame.totalBonusMinutes, 2);

    controller.dispose();
  });

  test('GameController Mock GPS simulates location and metric movement',
      () async {
    final controller = GameController(locationService: _FakeLocationService());
    await controller.initialize();

    const start = GeoPoint(47.3769, 8.5417);
    controller.setMockGpsEnabled(true, initialLocation: start);
    expect(controller.useMockGps, isTrue);
    expect(await controller.fetchCurrentLocation(), start);

    controller.moveMockGps(meters: 1000, bearingRadians: 0);
    final moved = await controller.fetchCurrentLocation();
    expect(moved, isNotNull);
    expect(GeoMath.haversineMeters(start, moved!), closeTo(1000, 2.0));

    controller.setMockGpsEnabled(false);
    expect(controller.useMockGps, isFalse);

    controller.dispose();
  });

  test('GameController starts in setup mode and persists completion', () async {
    final controller = GameController(locationService: _FakeLocationService());
    await controller.initialize();
    expect(controller.activeGame.isSetupComplete, isFalse);

    await controller.setPresetCircleGameArea(
      const GeoPoint(47.3769, 8.5417),
      15000,
    );
    await controller.completeSetup();
    expect(controller.activeGame.isSetupComplete, isTrue);

    final reloaded = GameController(locationService: _FakeLocationService());
    await reloaded.initialize();
    expect(reloaded.activeGame.isSetupComplete, isTrue);

    await reloaded.reopenSetup();
    expect(reloaded.activeGame.isSetupComplete, isFalse);

    controller.dispose();
    reloaded.dispose();
  });

  test('GameController initialize recovers cleanly if storage throws',
      () async {
    final controller = GameController(
      storage: _ThrowingStorageService(),
      locationService: _FakeLocationService(),
    );
    await controller.initialize();
    expect(controller.isInitialized, isTrue);
    expect(controller.games, isNotEmpty);
    controller.dispose();
  });
}
