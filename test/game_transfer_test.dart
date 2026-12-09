import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_app/models/game_models.dart';
import 'package:jetlag_app/models/geo_models.dart';
import 'package:jetlag_app/models/question_models.dart';
import 'package:jetlag_app/models/station_models.dart';
import 'package:jetlag_app/services/game_transfer_service.dart';
import 'package:jetlag_app/services/location_service.dart';
import 'package:jetlag_app/services/region_search_service.dart';
import 'package:jetlag_app/state/game_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeLocationService extends LocationService {
  @override
  Future<LocationResult> getCurrentLocation() async =>
      const LocationResult.success(GeoPoint(51.4344, 6.7623));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('GameTransferService', () {
    test('exports and imports full game including regions, stations, and questions',
        () async {
      final controller = GameController(locationService: _FakeLocationService());
      await controller.initialize();

      await controller.renameActiveGame('Ruhr Run');
      await controller.setGameSize(GameSize.large);
      await controller.setRole(PlayerRole.hider);

      await controller.applyRegionPlace(
        const RegionPlace(
          id: 'relation_62456',
          name: 'Duisburg',
          displayName: 'Duisburg, NRW',
          placeType: 'city',
          center: GeoPoint(51.4344, 6.7623),
          hasExactPolygon: true,
          boundaryPolygon: [
            GeoPoint(51.35, 6.65),
            GeoPoint(51.35, 6.82),
            GeoPoint(51.54, 6.82),
            GeoPoint(51.54, 6.65),
          ],
        ),
      );
      await controller.importCustomStationsFromText(
        'Duisburg Hbf, 51.4297, 6.7759',
      );
      await controller.setStationSourceMode(StationSourceMode.both);
      await controller.addRadarQuestion(
        center: const GeoPoint(51.43, 6.77),
        radiusMeters: 3000,
        isHit: true,
      );
      await controller.completeSetup();

      final tempDir = await Directory.systemTemp.createTemp('jetlag_export_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final exportRes = await controller.exportGameToFile(
        customDirectoryOrPath: tempDir.path,
      );
      expect(exportRes.isSuccess, isTrue);
      expect(exportRes.filePath, isNotNull);
      expect(File(exportRes.filePath!).existsSync(), isTrue);

      final decodedJson =
          jsonDecode(exportRes.jsonText) as Map<String, dynamic>;
      expect(decodedJson['format'], GameTransferService.formatId);

      // Import into a fresh controller
      SharedPreferences.setMockInitialValues({});
      final targetController =
          GameController(locationService: _FakeLocationService());
      await targetController.initialize();
      final originalId = targetController.activeGame.id;

      final importRes = await targetController.importGamesFromFile(
        exportRes.filePath!,
      );
      expect(importRes.isSuccess, isTrue);
      expect(targetController.activeGame.id, isNot(originalId));
      expect(targetController.activeGame.name, 'Ruhr Run');
      expect(targetController.activeGame.size, GameSize.large);
      expect(targetController.activeGame.role, PlayerRole.hider);
      expect(targetController.activeGame.selectedRegions.length, 1);
      expect(targetController.activeGame.selectedRegions.single.name, 'Duisburg');
      expect(targetController.activeGame.customStations.length, 1);
      expect(targetController.activeGame.stationSourceMode, StationSourceMode.both);
      expect(targetController.activeGame.questions.length, 1);
      expect(targetController.activeGame.isSetupComplete, isTrue);

      controller.dispose();
      targetController.dispose();
    });

    test('settingsAndStationsOnly resets questions/timers while keeping regions & stations',
        () async {
      final controller = GameController(locationService: _FakeLocationService());
      await controller.initialize();

      await controller.renameActiveGame('Shared Template');
      await controller.setPresetCircleGameArea(
        const GeoPoint(47.3769, 8.5417),
        10000,
      );
      await controller.importCustomStationsFromText(
        'Zurich HB, 47.3779, 8.5402',
      );
      await controller.setStationSourceMode(StationSourceMode.custom);
      await controller.addRadarQuestion(
        center: const GeoPoint(47.3769, 8.5417),
        radiusMeters: 2000,
        isHit: false,
      );
      await controller.completeSetup();

      final jsonText = controller.exportGameJson(settingsAndStationsOnly: true);
      final importRes = await controller.importGamesFromJson(jsonText);

      expect(importRes.isSuccess, isTrue);
      final imported = controller.activeGame;
      expect(imported.name, 'Shared Template');
      expect(imported.questions, isEmpty);
      expect(imported.isSetupComplete, isFalse);
      expect(imported.gameAreaPoints.length, greaterThanOrEqualTo(3));
      expect(imported.customStations.length, 1);
      expect(imported.stationSourceMode, StationSourceMode.custom);

      controller.dispose();
    });

    test('rejects invalid JSON and missing files cleanly', () async {
      final svc = GameTransferService();
      final badJson = svc.decodeGames('{not json', idGenerator: () => 'id1');
      expect(badJson.isSuccess, isFalse);

      final missingField =
          svc.decodeGames('{"foo": "bar"}', idGenerator: () => 'id2');
      expect(missingField.isSuccess, isFalse);

      final missingFile = await svc.importGamesFromFile(
        '/tmp/does_not_exist_jetlag_12345.json',
        idGenerator: () => 'id3',
      );
      expect(missingFile.isSuccess, isFalse);
    });
  });
}
