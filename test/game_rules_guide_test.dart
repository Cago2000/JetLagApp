import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_app/models/question_models.dart';
import 'package:jetlag_app/services/game_storage_service.dart';
import 'package:jetlag_app/state/game_controller.dart';
import 'package:jetlag_app/widgets/game_rules_guide_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
      'GameRulesGuideScreen reflects custom question costs, filters by category and search on 360dp phone',
      (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = GameController(storage: GameStorageService());
    await controller.initialize();
    await controller.setCustomQuestionCost(
      QuestionType.radar,
      drawCount: 4,
      keepCount: 2,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: GameRulesGuideScreen(controller: controller),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Rules & Strategy Guide'), findsOneWidget);
    expect(find.text('Round Flow & Phases'), findsOneWidget);

    // Filter to Questions and verify custom draw/keep override is reflected
    await tester.tap(find.byKey(const Key('rules_filter_questions')));
    await tester.pumpAndSettle();
    expect(find.text('Radar Questions'), findsOneWidget);
    expect(find.text('Draw 4, Keep 2'), findsOneWidget);

    // Scroll chip bar and filter to Endgame
    await tester.ensureVisible(
      find.byKey(const Key('rules_filter_endgame')),
    );
    await tester.tap(find.byKey(const Key('rules_filter_endgame')));
    await tester.pumpAndSettle();
    expect(find.text('Hiding Zone & Endgame Rules'), findsOneWidget);
    expect(find.text('Radar Questions'), findsNothing);

    // Scroll back to All and search for "Split Advisor"
    await tester.ensureVisible(
      find.byKey(const Key('rules_filter_all')),
    );
    await tester.tap(find.byKey(const Key('rules_filter_all')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('rules_guide_search_field')),
      'Split Advisor',
    );
    await tester.pumpAndSettle();
    expect(find.text('Map & Offline Strategy Tools'), findsOneWidget);
    expect(find.text('Radar Questions'), findsNothing);

    controller.dispose();
  });
}
