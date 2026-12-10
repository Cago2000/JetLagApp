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

    test('v2 export supports districts, landmarks, lobby rules, selective options, and preview inspection',
        () async {
      final controller = GameController(locationService: _FakeLocationService());
      await controller.initialize();

      await controller.renameActiveGame('Zurich Full Setup');
      await controller.setGameSize(GameSize.custom);
      await controller.setCustomGameSizeSettings(
        hidingMinutes: 42,
        hidingZoneRadiusMeters: 650,
      );
      await controller.setPresetCircleGameArea(
        const GeoPoint(47.3769, 8.5417),
        8000,
      );
      await controller.importCustomStationsFromText(
        'Zurich HB, 47.3779, 8.5402\nZurich Oerlikon, 47.4115, 8.5441',
      );
      await controller.setStationSourceMode(StationSourceMode.custom);
      await controller.updateLobbyConfig(
        enabled: true,
        isHost: true,
        roomCode: 'JET-OLD1',
        playerName: 'OldHost',
        autoAnswerEnabled: false,
        hideHiderPinFromSeeker: false,
        debugModeEnabled: true,
      );

      // Seed districts and preloaded landmarks directly via JSON round-trip helper
      final seededMap = controller.activeGame.toJson()
        ..['districts'] = [
          const DistrictBoundary(
            id: 'd1',
            name: 'Kreis 1',
            points: [
              GeoPoint(47.365, 8.535),
              GeoPoint(47.365, 8.550),
              GeoPoint(47.380, 8.550),
              GeoPoint(47.380, 8.535),
            ],
          ).toJson(),
        ]
        ..['cachedLandmarks'] = {
          MeasuringCategory.hospital.name: [
            const LandmarkPin(
              name: 'USZ',
              location: GeoPoint(47.3765, 8.5495),
            ).toJson(),
          ],
          MeasuringCategory.museum.name: [
            const LandmarkPin(
              name: 'Kunsthaus',
              location: GeoPoint(47.3702, 8.5485),
            ).toJson(),
          ],
        };
      await controller.importGamesFromJson(jsonEncode(seededMap));
      await controller.addRadarQuestion(
        center: const GeoPoint(47.3769, 8.5417),
        radiusMeters: 2000,
        isHit: true,
      );

      // 1. Export clean Setup Template (v2) including all setup data
      final templateJson = controller.exportGameJson(
        options: const GameExportOptions.setupTemplate(),
      );
      final envelope = jsonDecode(templateJson) as Map<String, dynamic>;
      expect(envelope['version'], 2);
      expect(envelope['settingsOnly'], isTrue);
      expect((envelope['summary'] as Map<String, dynamic>)['districts'], 1);
      expect((envelope['summary'] as Map<String, dynamic>)['landmarkPins'], 2);

      // Inspect preview before importing
      final preview = controller.inspectImportJson(templateJson);
      expect(preview.isValid, isTrue);
      expect(preview.formatVersion, 2);
      expect(preview.isSetupTemplate, isTrue);
      expect(preview.games.single.districtCount, 1);
      expect(preview.games.single.landmarkPinCount, 2);
      expect(preview.games.single.customStationCount, 2);
      expect(preview.games.single.questionCount, 0);
      expect(preview.games.single.debugModeEnabled, isTrue);
      expect(preview.games.single.autoAnswerEnabled, isFalse);
      expect(preview.games.single.size, GameSize.custom);
      expect(preview.games.single.hidingPeriodMinutes, 42);
      expect(preview.games.single.hidingZoneRadiusMeters, 650);

      // Import into a host session preserving host lobby mode
      SharedPreferences.setMockInitialValues({});
      final host2 = GameController(locationService: _FakeLocationService());
      await host2.initialize();
      await host2.updateLobbyConfig(
        enabled: true,
        isHost: true,
        playerName: 'NewHost',
      );
      final impRes = await host2.importGamesFromJson(
        templateJson,
        openInSetup: true,
        stripRunProgress: true,
        preserveHostLobbyMode: true,
      );
      expect(impRes.isSuccess, isTrue);
      expect(host2.activeGame.phase, GamePhase.setup);
      expect(host2.activeGame.isSetupComplete, isFalse);
      expect(host2.activeGame.size, GameSize.custom);
      expect(host2.activeGame.effectiveHidingPeriodMinutes, 42);
      expect(host2.activeGame.effectiveHidingZoneRadiusMeters, 650);
      expect(host2.activeGame.districts.length, 1);
      expect(host2.activeGame.landmarksForCategory(MeasuringCategory.hospital).length, 1);
      expect(host2.activeGame.landmarksForCategory(MeasuringCategory.museum).length, 1);
      expect(host2.activeGame.lobby.isHost, isTrue);
      expect(host2.activeGame.lobby.enabled, isTrue);
      expect(host2.activeGame.lobby.roomCode, isEmpty);
      expect(host2.activeGame.lobby.playerName, 'NewHost');
      expect(host2.activeGame.lobby.debugModeEnabled, isTrue);
      expect(host2.activeGame.lobby.autoAnswerEnabled, isFalse);

      // 2. Selective export excluding districts, landmarks, stations & compact JSON
      final compactMinimal = controller.exportGameJson(
        options: const GameExportOptions.setupTemplate(
          includeStations: false,
          includeDistricts: false,
          includeLandmarks: false,
          includeLobbyRules: false,
          prettyPrint: false,
        ),
      );
      expect(compactMinimal.contains('\n'), isFalse);
      final minPreview = controller.inspectImportJson(compactMinimal);
      expect(minPreview.isValid, isTrue);
      expect(minPreview.games.single.totalStationCount, 0);
      expect(minPreview.games.single.districtCount, 0);
      expect(minPreview.games.single.landmarkPinCount, 0);
      expect(minPreview.games.single.debugModeEnabled, isFalse);
      expect(minPreview.games.single.autoAnswerEnabled, isTrue);

      controller.dispose();
      host2.dispose();
    });

    test('remains backwards-compatible with legacy v1 JSON exports', () {
      final svc = GameTransferService();
      final legacyV1 = jsonEncode({
        'format': GameTransferService.formatId,
        'version': 1,
        'settingsOnly': true,
        'game': {
          'id': 'legacy-1',
          'name': 'Legacy Berlin',
          'updatedAt': '2026-01-01T12:00:00.000Z',
          'size': 'small',
          'role': 'seeker',
          'gameAreaPoints': [
            {'lat': 52.50, 'lng': 13.35},
            {'lat': 52.50, 'lng': 13.45},
            {'lat': 52.55, 'lng': 13.40},
          ],
          'isSetupComplete': false,
        },
      });

      final preview = svc.inspectJson(legacyV1);
      expect(preview.isValid, isTrue);
      expect(preview.formatVersion, 1);
      expect(preview.isSetupTemplate, isTrue);
      expect(preview.games.single.name, 'Legacy Berlin');
      expect(preview.games.single.size, GameSize.small);
      expect(preview.games.single.regionCount, 1);

      final decoded = svc.decodeGames(legacyV1, idGenerator: () => 'new-id');
      expect(decoded.isSuccess, isTrue);
      expect(decoded.games.single.name, 'Legacy Berlin');
      expect(decoded.games.single.phase, GamePhase.setup);
      expect(decoded.games.single.roundNumber, 1);
    });
  });
}
