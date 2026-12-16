import 'dart:async';
import 'dart:math' as math;

import 'package:app_links/app_links.dart';
import 'package:material_ui/material_ui.dart';

import 'models/game_models.dart';
import 'models/lobby_invite.dart';
import 'services/lobby_sync_service.dart';
import 'services/local_notification_service.dart';
import 'services/notification_action_bridge.dart';
import 'state/game_controller.dart';
import 'widgets/debug_menu_sheet.dart';
import 'widgets/hider_question_dialog.dart';
import 'widgets/hiding_timer_screen.dart';
import 'widgets/hiding_zone_select_screen.dart';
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
    this.startOnMainMenu,
    this.inviteUriStream,
  });

  final GameController? controller;
  final MapCanvasBuilder? mapBuilder;

  /// Whether the app opens on the Main Menu (showing a Resume card when a game
  /// is already running). Defaults to `true` for normal app launches.
  final bool? startOnMainMenu;

  /// Optional override stream of incoming invite deep links (used in tests).
  final Stream<Uri>? inviteUriStream;

  @override
  State<JetLagApp> createState() => _JetLagAppState();
}

class _JetLagAppState extends State<JetLagApp> with WidgetsBindingObserver {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  final GlobalKey<ScaffoldMessengerState> _scaffoldMessengerKey =
      GlobalKey<ScaffoldMessengerState>();
  final Set<String> _promptedPendingQuestionIds = <String>{};
  bool _showingAlertPopup = false;
  StreamSubscription<Uri>? _inviteLinkSub;
  LobbyInvite? _pendingInvite;
  bool _isHandlingInvite = false;
  String? _lastHandledInviteKey;
  DateTime? _lastHandledInviteAt;

  late final GameController _controller;
  late final bool _ownsController;
  int _tabIndex = 0;
  late bool _showingHome;
  int _lastRoundNumber = 1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ownsController = widget.controller == null;
    _showingHome = widget.startOnMainMenu ?? (widget.controller == null);
    _controller = widget.controller ?? GameController();
    _controller.addListener(_maybeShowAlertPopup);
    _controller.setOnNotificationResponse(_handleNotificationResponse);
    registerMainNotificationActionHandler(
      (payload, actionId) => _controller.handleNotificationAction(
        payload: payload,
        actionId: actionId,
      ),
    );
    _controller.initialize().then((_) {
      if (mounted) _flushPendingInvite();
    });
    _initDeepLinks();
  }

  void _initDeepLinks() {
    if (widget.inviteUriStream != null) {
      _inviteLinkSub = widget.inviteUriStream!.listen(
        _onIncomingUri,
        onError: (_) {},
      );
      return;
    }
    try {
      final appLinks = AppLinks();
      _inviteLinkSub = appLinks.uriLinkStream.listen(
        _onIncomingUri,
        onError: (_) {},
      );
      unawaited(
        appLinks.getInitialLink().then(
          (uri) {
            if (uri != null) _onIncomingUri(uri);
          },
          onError: (_) {},
        ),
      );
    } catch (_) {
      // Deep linking plugin may be unavailable in headless/test environments.
    }
  }

  void _onIncomingUri(Uri uri) {
    if (!mounted) return;
    final invite = LobbyInvite.tryParse(uri);
    if (invite == null) return;

    final key = '${LobbySyncService.normalizeRoomCode(invite.roomCode)}|${invite.relayBaseUrl ?? ''}';
    final now = DateTime.now();
    if (_lastHandledInviteKey == key &&
        _lastHandledInviteAt != null &&
        now.difference(_lastHandledInviteAt!) < const Duration(seconds: 2)) {
      return;
    }
    _lastHandledInviteKey = key;
    _lastHandledInviteAt = now;

    if (!_controller.isInitialized || _isHandlingInvite) {
      _pendingInvite = invite;
      return;
    }
    unawaited(_processInvite(invite));
  }

  void _flushPendingInvite() {
    final pending = _pendingInvite;
    if (pending == null || !_controller.isInitialized || _isHandlingInvite) {
      return;
    }
    _pendingInvite = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_processInvite(pending));
    });
  }

  Future<void> _processInvite(LobbyInvite invite) async {
    if (!mounted || _isHandlingInvite) return;
    _isHandlingInvite = true;
    try {
      final normalizedTarget =
          LobbySyncService.normalizeRoomCode(invite.roomCode);
      final currentCode =
          LobbySyncService.normalizeRoomCode(_controller.lobby.roomCode);
      if (_controller.lobby.enabled &&
          _controller.isSetupLocked &&
          currentCode == normalizedTarget) {
        _navigatorKey.currentState?.popUntil((route) => route.isFirst);
        if (_showingHome) {
          setState(() => _showingHome = false);
        }
        _scaffoldMessengerKey.currentState?.showSnackBar(
          SnackBar(content: Text('Already in lobby $normalizedTarget.')),
        );
        return;
      }

      if (_controller.wouldAbortGameOnJoin) {
        final navCtx = _navigatorKey.currentContext;
        if (navCtx == null || !mounted) return;
        final runningName = _controller.activeGame.name;
        final confirmed = await showDialog<bool>(
          context: navCtx,
          builder: (ctx) => AlertDialog(
            title: const Text('Join new lobby?'),
            content: Text(
              'Joining lobby $normalizedTarget will abort your currently running game "$runningName". Are you sure?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.red.shade700,
                ),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Join Lobby'),
              ),
            ],
          ),
        );
        if (confirmed != true || !mounted) return;
      }

      _scaffoldMessengerKey.currentState
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('Joining lobby $normalizedTarget…')),
        );
      final res = await _controller.joinLobbyFromInvite(invite);
      if (!mounted) return;

      _scaffoldMessengerKey.currentState
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              res.isSuccess
                  ? 'Joined ${_controller.lobby.roomCode} & loaded host setup!'
                  : (res.errorMessage ?? 'Could not join lobby.'),
            ),
            backgroundColor: res.isSuccess ? null : Colors.red.shade700,
          ),
        );
      if (res.isSuccess) {
        _navigatorKey.currentState?.popUntil((route) => route.isFirst);
        if (_showingHome) {
          setState(() => _showingHome = false);
        }
      }
    } finally {
      _isHandlingInvite = false;
      if (_pendingInvite != null && mounted) {
        _flushPendingInvite();
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _controller.onAppResumed();
    }
  }

  @override
  void dispose() {
    _inviteLinkSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _controller.removeListener(_maybeShowAlertPopup);
    _controller.setOnNotificationResponse(null);
    unregisterMainNotificationActionHandler();
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  Future<void> _handleNotificationResponse(
    String? payload,
    String? actionId,
  ) async {
    if (!mounted ||
        !_controller.isInitialized ||
        _controller.activeGame.phase != GamePhase.playing ||
        payload == null ||
        payload.isEmpty) {
      return;
    }
    if (actionId == LocalNotificationService.waitQuestionActionId &&
        payload.startsWith('pending:')) {
      await _controller.handleNotificationAction(
        payload: payload,
        actionId: actionId,
      );
      return;
    }
    if (actionId == LocalNotificationService.answerQuestionActionId &&
        payload.startsWith('pending:')) {
      final answered = await _controller.handleNotificationAction(
        payload: payload,
        actionId: actionId,
      );
      if (!mounted) return;
      _scaffoldMessengerKey.currentState?.showSnackBar(
        SnackBar(
          content: Text(
            answered
                ? 'Answer sent'
                : 'Hider GPS is unavailable — enable GPS to send the answer.',
          ),
        ),
      );
      return;
    }
    if (payload.startsWith('pending:')) {
      final qId = payload.substring('pending:'.length);
      final pending = _controller.activeGame.questions
          .where((q) => q.id == qId && q.isWaitingForAnswer)
          .firstOrNull;
      if (pending != null &&
          _controller.activeGame.role == PlayerRole.hider &&
          !_showingAlertPopup) {
        if (_showingHome) {
          setState(() => _showingHome = false);
        }
        _showingAlertPopup = true;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          final navCtx = _navigatorKey.currentContext;
          if (navCtx == null || !mounted) {
            _showingAlertPopup = false;
            return;
          }
          try {
            await showHiderQuestionPopup(navCtx, _controller, pending);
          } finally {
            _showingAlertPopup = false;
            _maybeShowAlertPopup();
          }
        });
        return;
      }
      setState(() {
        _showingHome = false;
        _tabIndex = 1;
      });
      return;
    }
    if (payload.startsWith('answered:')) {
      final qId = payload.substring('answered:'.length);
      final answered = _controller.activeGame.questions
          .where((q) => q.id == qId && q.isAnswerRevealed)
          .firstOrNull;
      if (answered != null && !_showingAlertPopup) {
        if (_showingHome) {
          setState(() => _showingHome = false);
        }
        final isHider = _controller.activeGame.role == PlayerRole.hider;
        _controller.dismissSeekerAnswerAlert(answered.id);
        _controller.dismissHiderAnswerAlert(answered.id);
        _showingAlertPopup = true;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          final navCtx = _navigatorKey.currentContext;
          if (navCtx == null || !mounted) {
            _showingAlertPopup = false;
            return;
          }
          try {
            await showAnsweredQuestionPopup(
              navCtx,
              _controller,
              answered,
              isHider: isHider,
            );
          } finally {
            _showingAlertPopup = false;
            _maybeShowAlertPopup();
          }
        });
        return;
      }
      setState(() {
        _showingHome = false;
        _tabIndex = 1;
      });
      return;
    }
    if (payload.startsWith('curse:')) {
      final curseId = payload.substring('curse:'.length);
      final curse = _controller.activeGame.cards
          .where((c) => c.id == curseId && c.type == DeckCardType.curse)
          .firstOrNull;
      if (curse != null && !_showingAlertPopup) {
        if (_showingHome) {
          setState(() => _showingHome = false);
        }
        _controller.dismissSeekerCurseAlert(curse.id);
        _showingAlertPopup = true;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          final navCtx = _navigatorKey.currentContext;
          if (navCtx == null || !mounted) {
            _showingAlertPopup = false;
            return;
          }
          try {
            await showCurseReceivedPopup(navCtx, curse);
          } finally {
            _showingAlertPopup = false;
            _maybeShowAlertPopup();
          }
        });
        return;
      }
      setState(() {
        _showingHome = false;
        _tabIndex = 2;
      });
    }
  }

  void _maybeShowAlertPopup() {
    if (!mounted ||
        !_controller.isInitialized ||
        _showingHome ||
        _controller.activeGame.phase != GamePhase.playing ||
        _showingAlertPopup) {
      return;
    }
    if (_controller.activeGame.role == PlayerRole.seeker) {
      final arrived = _controller.pendingSeekerAnswerAlerts.firstOrNull;
      if (arrived != null) {
        _controller.dismissSeekerAnswerAlert(arrived.id);
        _showingAlertPopup = true;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          final navCtx = _navigatorKey.currentContext;
          if (navCtx == null || !mounted) {
            _showingAlertPopup = false;
            return;
          }
          try {
            await showAnsweredQuestionPopup(
              navCtx,
              _controller,
              arrived,
              isHider: false,
            );
          } finally {
            _showingAlertPopup = false;
            _maybeShowAlertPopup();
          }
        });
        return;
      }
      final receivedCurse = _controller.pendingSeekerCurseAlerts.firstOrNull;
      if (receivedCurse != null) {
        _controller.dismissSeekerCurseAlert(receivedCurse.id);
        _showingAlertPopup = true;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          final navCtx = _navigatorKey.currentContext;
          if (navCtx == null || !mounted) {
            _showingAlertPopup = false;
            return;
          }
          try {
            await showCurseReceivedPopup(navCtx, receivedCurse);
          } finally {
            _showingAlertPopup = false;
            _maybeShowAlertPopup();
          }
        });
      }
      return;
    }
    if (_controller.activeGame.role != PlayerRole.hider) {
      return;
    }
    final pending = _controller.activeGame.questions
        .where((q) =>
            q.isWaitingForAnswer &&
            !_promptedPendingQuestionIds.contains(q.id) &&
            !_controller.isQuestionWaitAcknowledged(q.id))
        .firstOrNull;
    if (pending != null) {
      _promptedPendingQuestionIds.add(pending.id);
      // Already viewing the Questions tab where the pending question is shown inline.
      if (_tabIndex == 1) {
        return;
      }
      _showingAlertPopup = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final navCtx = _navigatorKey.currentContext;
        if (navCtx == null || !mounted || _tabIndex == 1) {
          _showingAlertPopup = false;
          return;
        }
        try {
          await showHiderQuestionPopup(navCtx, _controller, pending);
        } finally {
          _showingAlertPopup = false;
          _maybeShowAlertPopup();
        }
      });
      return;
    }

    final hiderAnswered = _controller.pendingHiderAnswerAlerts.firstOrNull;
    if (hiderAnswered != null) {
      _controller.dismissHiderAnswerAlert(hiderAnswered.id);
      _showingAlertPopup = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final navCtx = _navigatorKey.currentContext;
        if (navCtx == null || !mounted) {
          _showingAlertPopup = false;
          return;
        }
        try {
          await showAnsweredQuestionPopup(
            navCtx,
            _controller,
            hiderAnswered,
            isHider: true,
          );
        } finally {
          _showingAlertPopup = false;
          _maybeShowAlertPopup();
        }
      });
      return;
    }

    final clearedCurse = _controller.pendingClearedCurseAlerts.firstOrNull;
    if (clearedCurse != null) {
      _showingAlertPopup = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final navCtx = _navigatorKey.currentContext;
        if (navCtx == null || !mounted) {
          _showingAlertPopup = false;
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
          _showingAlertPopup = false;
          _maybeShowAlertPopup();
        }
      });
    }
  }

  Future<void> _confirmReturnToMainMenu(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Return to Main Menu?'),
        content: const Text(
          'Your current game and lobby settings will remain saved.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Main Menu'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      setState(() {
        _showingHome = true;
        _tabIndex = 0;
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
            return const _AppLoadingScreen();
          }

          final game = _controller.activeGame;
          if (game.roundNumber != _lastRoundNumber) {
            _lastRoundNumber = game.roundNumber;
            _tabIndex = 0;
          }
          if (_showingHome) {
            return StartFlowScreen(
              controller: _controller,
              mapBuilder: widget.mapBuilder,
              initialStep: StartFlowStep.lobbyRoleChoice,
              onResumeActiveGame: game.phase != GamePhase.setup
                  ? () {
                      setState(() => _showingHome = false);
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) _maybeShowAlertPopup();
                      });
                    }
                  : null,
              onExitHome: () {
                if (_showingHome) {
                  setState(() => _showingHome = false);
                }
              },
            );
          }
          if (game.phase == GamePhase.setup || game.phase == GamePhase.lobby) {
            return StartFlowScreen(
              controller: _controller,
              mapBuilder: widget.mapBuilder,
              initialStep: game.phase == GamePhase.lobby
                  ? StartFlowStep.lobbyRoom
                  : StartFlowStep.lobbyRoleChoice,
              onReturnToMainMenu: game.phase == GamePhase.lobby
                  ? () => setState(() => _showingHome = true)
                  : null,
            );
          }
          if (game.phase == GamePhase.hiding) {
            return HidingTimerScreen(
              controller: _controller,
              onReturnToMainMenu: () => _confirmReturnToMainMenu(context),
            );
          }
          if (game.phase == GamePhase.selectingZone) {
            return HidingZoneSelectScreen(
              controller: _controller,
              mapBuilder: widget.mapBuilder,
              onReturnToMainMenu: () => _confirmReturnToMainMenu(context),
            );
          }

          final activeQuestions =
              game.questions.where((q) => q.isActive).length;
          final activeCurses = game.activeCurses.length;

          return Scaffold(
            appBar: AppBar(
              leading: IconButton(
                tooltip: 'Main Menu',
                onPressed: () => _confirmReturnToMainMenu(context),
                icon: const Icon(Icons.home_outlined),
              ),
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    game.name,
                    style: const TextStyle(fontSize: 17),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    'Round ${game.roundNumber} • ${game.size.label} • ${game.role.label}',
                    style: Theme.of(context).textTheme.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
              actions: [
                if (_controller.isDebugModeEnabled)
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
                if (_controller.lobby.enabled)
                  IconButton(
                    tooltip: 'Sync Lobby',
                    onPressed: _controller.isSyncingLobby
                        ? null
                        : () => _controller.syncLobbyNow(forcePoll: true),
                    icon: _controller.isSyncingLobby
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(
                            Icons.sync,
                            color: Color(0xFF0F766E),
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
                      _showingHome = true;
                      _tabIndex = 0;
                    });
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

/// Animated loading screen shown while saved game state initializes.
class _AppLoadingScreen extends StatefulWidget {
  const _AppLoadingScreen();

  @override
  State<_AppLoadingScreen> createState() => _AppLoadingScreenState();
}

class _AppLoadingScreenState extends State<_AppLoadingScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat();
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const accent = Color(0xFF0F766E);
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedBuilder(
                animation: _anim,
                builder: (context, _) {
                  final t = _anim.value;
                  final pulseScale = 0.85 + 0.55 * t;
                  final pulseOpacity = (1.0 - t).clamp(0.0, 1.0) * 0.35;
                  final glideX = math.sin(t * 2 * math.pi) * 14.0;
                  final bobY = -math.sin(t * 4 * math.pi).abs() * 3.0;
                  return SizedBox(
                    width: 112,
                    height: 112,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Transform.scale(
                          scale: pulseScale,
                          child: Container(
                            width: 84,
                            height: 84,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: accent.withValues(alpha: pulseOpacity),
                                width: 3,
                              ),
                            ),
                          ),
                        ),
                        Container(
                          width: 72,
                          height: 72,
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: 0.14),
                            shape: BoxShape.circle,
                          ),
                          child: Transform.translate(
                            offset: Offset(glideX, bobY),
                            child: const Icon(
                              Icons.train,
                              size: 36,
                              color: accent,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 16),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  'Jet Lag: Hide & Seek',
                  maxLines: 1,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Loading game...',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
