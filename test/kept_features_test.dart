import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_app/main.dart';
import 'package:jetlag_app/models/game_models.dart';
import 'package:jetlag_app/models/geo_models.dart';
import 'package:jetlag_app/models/question_models.dart';
import 'package:jetlag_app/services/api_cache.dart';
import 'package:jetlag_app/services/game_storage_service.dart';
import 'package:jetlag_app/services/location_service.dart';
import 'package:jetlag_app/state/game_controller.dart';
import 'package:jetlag_app/widgets/cached_data_screen.dart';
import 'package:jetlag_app/widgets/question_history_tab.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('Small scale defaults to 400m hiding zone radius', () {
    expect(GameSize.small.hidingZoneRadiusMeters, 400.0);
    final g = JetLagGame.createDefault(id: 'small_1', size: GameSize.small);
    expect(g.effectiveHidingZoneRadiusMeters, 400.0);
  });

  testWidgets('QuestionHistoryTab displays cumulative Hider cards drawn and kept', (tester) async {
    final controller = GameController(storage: GameStorageService());
    await controller.initialize();
    await controller.completeSetup();

    // Q1: Radar 5 km (base Draw 2, Keep 1)
    await controller.addRadarQuestion(
      center: const GeoPoint(51.45, 7.01),
      radiusMeters: 5000,
      isHit: false,
    );
    // Q2: Repeat Radar 5 km -> 2x cost (Draw 4, Keep 2)
    await controller.addRadarQuestion(
      center: const GeoPoint(51.46, 7.02),
      radiusMeters: 5000,
      isHit: true,
    );

    final economy = controller.roundCardEconomy;
    expect(economy.billedQuestionCount, 2);
    expect(economy.totalDraw, 6);
    expect(economy.totalKeep, 3);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: QuestionHistoryTab(controller: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final stripFinder = find.byKey(const Key('questions_card_economy_strip'));
    final visFinder = find.byKey(const Key('questions_toggle_all_visibility_btn'));
    expect(stripFinder, findsOneWidget);
    expect(visFinder, findsOneWidget);
    expect(find.text('2 questions • Hider drew 6, kept 3'), findsOneWidget);

    final stripRect = tester.getRect(stripFinder);
    final visRect = tester.getRect(visFinder);
    expect(stripRect.left, lessThan(visRect.left));
    expect((stripRect.center.dy - visRect.center.dy).abs(), lessThan(4.0));

    controller.dispose();
  });

  testWidgets('CachedDataScreen supports exporting and importing Game JSON backup', (tester) async {
    final controller = GameController(
      storage: GameStorageService(),
      apiCache: ApiCache(),
    );
    await controller.initialize();

    final exportedJson = controller.exportGameJson(
      game: controller.activeGame.copyWith(name: 'Restored Essen Match'),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: CachedDataScreen(controller: controller),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.byKey(const Key('cached_data_import_game_btn')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('cached_data_import_game_btn')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('import_game_json_field')),
      exportedJson,
    );
    await tester.tap(find.byKey(const Key('confirm_import_game_json_btn')));
    await tester.pumpAndSettle();

    expect(controller.activeGame.name, 'Restored Essen Match');
    controller.dispose();
  });

  testWidgets('In-game AppBar shows Rules & Strategy Guide button and opens guide', (tester) async {
    final controller = GameController(
      storage: GameStorageService(),
      locationService: _FixedLocationService(),
    );
    await controller.initialize();
    await controller.completeSetup();

    await tester.pumpWidget(
      JetLagApp(
        controller: controller,
        startOnMainMenu: false,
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
        }) =>
            const SizedBox.expand(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.byKey(const Key('ingame_rules_guide_btn')), findsOneWidget);
    await tester.tap(find.byKey(const Key('ingame_rules_guide_btn')));
    await tester.pumpAndSettle();
    expect(find.text('Rules & Strategy Guide'), findsOneWidget);

    controller.dispose();
  });
}

class _FixedLocationService extends LocationService {
  @override
  Future<LocationResult> getCurrentLocation() async =>
      const LocationResult.success(GeoPoint(51.45, 7.01));
}
