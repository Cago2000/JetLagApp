import 'package:material_ui/material_ui.dart';

import 'models/game_models.dart';
import 'state/game_controller.dart';
import 'widgets/debug_menu_sheet.dart';
import 'widgets/game_manager_sheet.dart';
import 'widgets/hider_question_dialog.dart';
import 'widgets/lobby_sheet.dart';
import 'widgets/map_tracker_tab.dart';
import 'widgets/question_history_tab.dart';
import 'widgets/settings_tab.dart';
import 'widgets/start_flow_screen.dart';
import 'widgets/timers_and_cards_tab.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const JetLagApp());
}

class JetLagApp extends StatefulWidget {
  const JetLagApp({
    super.key,
    this.controller,
    this.mapBuilder,
  });

  final GameController? controller;
  final MapCanvasBuilder? mapBuilder;

  @override
  State<JetLagApp> createState() => _JetLagAppState();
}

class _JetLagAppState extends State<JetLagApp> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  final GlobalKey<ScaffoldMessengerState> _scaffoldMessengerKey =
      GlobalKey<ScaffoldMessengerState>();
  final Set<String> _promptedPendingQuestionIds = <String>{};
  bool _showingHiderPopup = false;

  late final GameController _controller;
  late final bool _ownsController;
  int _tabIndex = 0;
  bool _reopenedSetupFromMap = false;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? GameController();
    _controller.addListener(_maybeShowIncomingHiderPopup);
    _controller.initialize();
  }

  @override
  void dispose() {
    _controller.removeListener(_maybeShowIncomingHiderPopup);
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  void _maybeShowIncomingHiderPopup() {
    if (!mounted ||
        !_controller.isInitialized ||
        !_controller.activeGame.isSetupComplete) {
      return;
    }
    if (_controller.activeGame.role == PlayerRole.seeker) {
      final arrived = _controller.pendingSeekerAnswerAlerts.firstOrNull;
      if (arrived != null) {
        _controller.dismissSeekerAnswerAlert(arrived.id);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _scaffoldMessengerKey.currentState?.showSnackBar(
            SnackBar(
              content: Text(
                'Answer arrived: ${arrived.title} — ${arrived.answerLabel}',
              ),
            ),
          );
          _maybeShowIncomingHiderPopup();
        });
      }
      return;
    }
    if (_controller.activeGame.role != PlayerRole.hider ||
        _showingHiderPopup) {
      return;
    }
    final pending = _controller.activeGame.questions
        .where((q) =>
            q.isWaitingForAnswer &&
            !_promptedPendingQuestionIds.contains(q.id))
        .firstOrNull;
    if (pending != null) {
      _promptedPendingQuestionIds.add(pending.id);
      _showingHiderPopup = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final navCtx = _navigatorKey.currentContext;
        if (navCtx == null || !mounted) {
          _showingHiderPopup = false;
          return;
        }
        try {
          await showHiderQuestionPopup(navCtx, _controller, pending);
        } finally {
          _showingHiderPopup = false;
          _maybeShowIncomingHiderPopup();
        }
      });
      return;
    }

    final clearedCurse = _controller.pendingClearedCurseAlerts.firstOrNull;
    if (clearedCurse != null) {
      _showingHiderPopup = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final navCtx = _navigatorKey.currentContext;
        if (navCtx == null || !mounted) {
          _showingHiderPopup = false;
          return;
        }
        try {
          await showDialog<void>(
            context: navCtx,
            builder: (ctx) => AlertDialog(
              icon: const Icon(Icons.check_circle, color: Colors.deepPurple),
              title: const Text('Curse Cleared'),
              content: Text('Seekers cleared "${clearedCurse.name}".'),
              actions: [
                FilledButton(
                  onPressed: () {
                    _controller.dismissClearedCurseAlert(clearedCurse.id);
                    Navigator.of(ctx).pop();
                  },
                  child: const Text('OK'),
                ),
              ],
            ),
          );
          _controller.dismissClearedCurseAlert(clearedCurse.id);
        } finally {
          _showingHiderPopup = false;
          _maybeShowIncomingHiderPopup();
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navigatorKey,
      scaffoldMessengerKey: _scaffoldMessengerKey,
      title: 'Jet Lag: Hide & Seek',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.teal,
          brightness: Brightness.light,
        ),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.teal,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          if (!_controller.isInitialized) {
            return const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            );
          }

          final game = _controller.activeGame;
          if (!game.isSetupComplete) {
            return StartFlowScreen(
              controller: _controller,
              mapBuilder: widget.mapBuilder,
              initialStep: _reopenedSetupFromMap
                  ? StartFlowStep.gameSetup
                  : StartFlowStep.modeSelect,
            );
          }
          _reopenedSetupFromMap = false;

          final activeQuestions =
              game.questions.where((q) => q.isActive).length;
          final activeCurses = game.activeCurses.length;

          return Scaffold(
            appBar: AppBar(
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    game.name,
                    style: const TextStyle(fontSize: 17),
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    '${game.size.label} • ${game.role.label}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
              actions: [
                IconButton(
                  tooltip: 'Debug Menu',
                  onPressed: () => showDebugMenuSheet(context, _controller),
                  icon: Badge(
                    isLabelVisible: _controller.debugRevealHiderToSeeker ||
                        _controller.debugDisableQuestionWait ||
                        _controller.useMockGps,
                    backgroundColor: Colors.amber.shade800,
                    child: const Icon(Icons.bug_report),
                  ),
                ),
                IconButton(
                  tooltip: 'Lobby & Group GPS',
                  onPressed: () => showLobbySheet(context, _controller),
                  icon: Badge(
                    isLabelVisible: _controller.lobby.enabled,
                    backgroundColor: _controller.lobby.hiderGroupGps != null &&
                            _controller.lobby.seekerGroupGps != null
                        ? Colors.green
                        : Colors.amber.shade700,
                    child: const Icon(Icons.groups),
                  ),
                ),
                IconButton(
                  tooltip: 'Game Setup (Region & Stations)',
                  onPressed: () {
                    setState(() => _reopenedSetupFromMap = true);
                    _controller.reopenSetup();
                  },
                  icon: const Icon(Icons.tune),
                ),
                IconButton(
                  tooltip: 'Saved Games & Scale',
                  onPressed: () =>
                      showGameManagerSheet(context, _controller),
                  icon: const Icon(Icons.folder_open),
                ),
              ],
            ),
            body: IndexedStack(
              index: _tabIndex,
              children: [
                MapTrackerTab(
                  controller: _controller,
                  mapBuilder: widget.mapBuilder,
                ),
                QuestionHistoryTab(controller: _controller),
                TimersAndCardsTab(controller: _controller),
                SettingsTab(
                  controller: _controller,
                  onReturnToHome: () {
                    setState(() {
                      _reopenedSetupFromMap = false;
                      _tabIndex = 0;
                    });
                    _controller.reopenSetup();
                  },
                ),
              ],
            ),
            bottomNavigationBar: NavigationBar(
              selectedIndex: _tabIndex,
              onDestinationSelected: (idx) => setState(() => _tabIndex = idx),
              destinations: [
                const NavigationDestination(
                  icon: Icon(Icons.map_outlined),
                  selectedIcon: Icon(Icons.map),
                  label: 'Map',
                ),
                NavigationDestination(
                  icon: Badge(
                    isLabelVisible: activeQuestions > 0,
                    label: Text('$activeQuestions'),
                    child: const Icon(Icons.quiz_outlined),
                  ),
                  selectedIcon: Badge(
                    isLabelVisible: activeQuestions > 0,
                    label: Text('$activeQuestions'),
                    child: const Icon(Icons.quiz),
                  ),
                  label: 'Questions',
                ),
                NavigationDestination(
                  icon: Badge(
                    isLabelVisible: activeCurses > 0,
                    label: Text('$activeCurses'),
                    child: const Icon(Icons.auto_fix_high_outlined),
                  ),
                  selectedIcon: Badge(
                    isLabelVisible: activeCurses > 0,
                    label: Text('$activeCurses'),
                    child: const Icon(Icons.auto_fix_high),
                  ),
                  label: 'Curses',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.settings_outlined),
                  selectedIcon: Icon(Icons.settings),
                  label: 'Settings',
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
