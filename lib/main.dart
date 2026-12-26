import 'dart:async';
import 'dart:math' as math;

import 'package:app_links/app_links.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'models/game_models.dart';
import 'models/lobby_invite.dart';
import 'services/background_lobby_service.dart';
import 'services/lobby_sync_service.dart';
import 'services/local_notification_service.dart';
import 'services/notification_action_bridge.dart';
import 'state/game_controller.dart';
export 'services/notification_background_handler.dart'
    show jetLagBackgroundSyncMain, jetLagNotificationTapBackground;
import 'widgets/debug_menu_sheet.dart';
import 'widgets/game_podium_screen.dart';
import 'widgets/hider_question_dialog.dart';
import 'widgets/hiding_timer_screen.dart';
import 'widgets/hiding_zone_select_screen.dart';
import 'widgets/lobby_sheet.dart';
import 'widgets/ui_kit.dart';
import 'widgets/map_tracker_tab.dart';
import 'widgets/question_history_tab.dart';
import 'widgets/round_time_bonus_screen.dart';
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
  final ValueNotifier<int> _tabIndexNotifier = ValueNotifier<int>(0);
  final List<int> _tabHistory = <int>[];
  late List<Widget> _tabChildren;

  void _selectTab(int idx, {bool recordHistory = true}) {
    final prev = _tabIndexNotifier.value;
    if (prev == idx) return;
    if (recordHistory) {
      _tabHistory.add(prev);
      if (_tabHistory.length > 20) {
        _tabHistory.removeAt(0);
      }
    }
    _tabIndexNotifier.value = idx;
  }

  void _resetTabsToMap() {
    _tabHistory.clear();
    if (_tabIndexNotifier.value != 0) {
      _tabIndexNotifier.value = 0;
    }
  }
  final Map<AppThemeMode, ThemeData> _cachedThemes = {};
  AppThemeMode? _lastOverlayMode;
  late bool _showingHome;
  int _lastRoundNumber = 1;
  GamePhase? _lastPhase;

  List<Widget> _buildTabChildren() => [
        RepaintBoundary(
          child: MapTrackerTab(
            controller: _controller,
            mapBuilder: widget.mapBuilder,
          ),
        ),
        RepaintBoundary(child: QuestionHistoryTab(controller: _controller)),
        RepaintBoundary(child: TimersAndCardsTab(controller: _controller)),
        RepaintBoundary(
          child: SettingsTab(
            controller: _controller,
            onReturnToHome: () {
              _resetTabsToMap();
              setState(() {
                _showingHome = true;
              });
            },
          ),
        ),
      ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ownsController = widget.controller == null;
    _showingHome = widget.startOnMainMenu ?? (widget.controller == null);
    _controller = widget.controller ?? GameController();
    _tabChildren = _buildTabChildren();
    _controller.addListener(_maybeShowAlertPopup);
    _controller.setOnNotificationResponse(_handleNotificationResponse);
    registerMainNotificationActionHandler(
      (payload, actionId) => _controller.handleNotificationAction(
        payload: payload,
        actionId: actionId,
      ),
    );
    _controller.initialize().then((_) async {
      if (!mounted) return;
      _flushPendingInvite();
      final fromLobbyNotif =
          await BackgroundLobbyService.consumeLaunchedFromLobbyNotification();
      if (!mounted) return;
      if (fromLobbyNotif &&
          _controller.activeGame.phase != GamePhase.setup &&
          _showingHome) {
        setState(() => _showingHome = false);
      }
      final launch =
          await _controller.notificationService.getLaunchNotificationResponse();
      if (!mounted || launch == null) return;
      if (_controller.activeGame.phase != GamePhase.setup && _showingHome) {
        setState(() => _showingHome = false);
      }
      final payload = launch.payload;
      if (payload != null && payload.isNotEmpty) {
        await _handleNotificationResponse(payload, launch.actionId);
      }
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
        final confirmed = await showConfirmDialog(
          context: navCtx,
          title: 'Join new lobby?',
          message:
              'Joining lobby $normalizedTarget will abort your currently running game "$runningName". Are you sure?',
          confirmLabel: 'Join Lobby',
          isDestructive: true,
        );
        if (!confirmed || !mounted) return;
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
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _controller.onAppPaused();
    } else if (state == AppLifecycleState.resumed) {
      _controller.onAppResumed();
      unawaited(() async {
        final fromLobbyNotif =
            await BackgroundLobbyService.consumeLaunchedFromLobbyNotification();
        if (!mounted || !fromLobbyNotif) return;
        if (_controller.activeGame.phase != GamePhase.setup && _showingHome) {
          setState(() => _showingHome = false);
        }
      }());
    }
  }

  @override
  void didUpdateWidget(covariant JetLagApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.mapBuilder != oldWidget.mapBuilder) {
      _tabChildren = _buildTabChildren();
    }
  }

  @override
  void dispose() {
    _inviteLinkSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _controller.removeListener(_maybeShowAlertPopup);
    _controller.setOnNotificationResponse(null);
    unregisterMainNotificationActionHandler();
    _tabIndexNotifier.dispose();
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  Future<void> _handleNotificationResponse(
    String? payload,
    String? actionId,
  ) async {
    if (!mounted || !_controller.isInitialized) return;
    if (payload == null || payload.isEmpty) {
      if (_controller.activeGame.phase != GamePhase.setup && _showingHome) {
        setState(() => _showingHome = false);
      }
      return;
    }
    if (payload.startsWith('phase:')) {
      if (_controller.activeGame.phase != GamePhase.setup && _showingHome) {
        setState(() => _showingHome = false);
      }
      return;
    }
    if (_controller.activeGame.phase != GamePhase.playing) {
      if (_controller.activeGame.phase != GamePhase.setup && _showingHome) {
        setState(() => _showingHome = false);
      }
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
    if ((actionId == LocalNotificationService.vetoQuestionActionId ||
            actionId == LocalNotificationService.confirmVetoQuestionActionId ||
            actionId == LocalNotificationService.randomizeQuestionActionId ||
            actionId ==
                LocalNotificationService.confirmRandomizeQuestionActionId ||
            actionId == LocalNotificationService.cancelPowerupActionId) &&
        payload.startsWith('pending:')) {
      final executed = await _controller.handleNotificationAction(
        payload: payload,
        actionId: actionId,
      );
      if (!mounted) return;
      if (executed &&
          (actionId == LocalNotificationService.confirmVetoQuestionActionId ||
              actionId ==
                  LocalNotificationService.confirmRandomizeQuestionActionId)) {
        _scaffoldMessengerKey.currentState?.showSnackBar(
          SnackBar(
            content: Text(
              actionId == LocalNotificationService.confirmVetoQuestionActionId
                  ? 'Question vetoed'
                  : 'Question randomized',
            ),
          ),
        );
      }
      return;
    }
    if (payload.startsWith('pending:')) {
      final qId = payload.substring('pending:'.length);
      if (_controller.activeGame.role == PlayerRole.seeker &&
          !_showingAlertPopup) {
        final randomizedAlert = _controller.pendingSeekerRandomizedAlerts
            .where((a) => a.replacement.id == qId)
            .firstOrNull;
        if (randomizedAlert != null) {
          if (_showingHome) {
            setState(() => _showingHome = false);
          }
          _controller.dismissSeekerRandomizedAlert(qId);
          _showingAlertPopup = true;
          WidgetsBinding.instance.addPostFrameCallback((_) async {
            final navCtx = _navigatorKey.currentContext;
            if (navCtx == null || !mounted) {
              _showingAlertPopup = false;
              return;
            }
            try {
              await showQuestionRandomizedPopup(
                navCtx,
                _controller,
                randomizedAlert,
              );
            } finally {
              _showingAlertPopup = false;
              _maybeShowAlertPopup();
            }
          });
          return;
        }
      }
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
      _selectTab(1);
      if (_showingHome) {
        setState(() => _showingHome = false);
      }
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
        _controller.dismissSeekerRandomizedAlert(answered.id);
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
      _selectTab(1);
      if (_showingHome) {
        setState(() => _showingHome = false);
      }
      return;
    }
    if (actionId == LocalNotificationService.dismissVetoActionId &&
        (payload.startsWith('vetoed:') || payload.startsWith('cleared:'))) {
      await _controller.handleNotificationAction(
        payload: payload,
        actionId: actionId,
      );
      return;
    }
    if (payload.startsWith('cleared:')) {
      final curseId = payload.substring('cleared:'.length);
      final curse = _controller.activeGame.cards
          .where((c) => c.id == curseId && c.type == DeckCardType.curse)
          .firstOrNull;
      if (curse != null && !_showingAlertPopup) {
        if (_showingHome) {
          setState(() => _showingHome = false);
        }
        _controller.dismissClearedCurseAlert(curse.id);
        _showingAlertPopup = true;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          final navCtx = _navigatorKey.currentContext;
          if (navCtx == null || !mounted) {
            _showingAlertPopup = false;
            return;
          }
          try {
            await showCurseClearedPopup(navCtx, curse);
          } finally {
            _showingAlertPopup = false;
            _maybeShowAlertPopup();
          }
        });
        return;
      }
      _selectTab(2);
      if (_showingHome) {
        setState(() => _showingHome = false);
      }
      return;
    }
    if (payload.startsWith('expired:')) {
      final curseId = payload.substring('expired:'.length);
      final curse = _controller.activeGame.cards
          .where((c) => c.id == curseId && c.type == DeckCardType.curse)
          .firstOrNull;
      if (curse != null && !_showingAlertPopup) {
        if (_showingHome) {
          setState(() => _showingHome = false);
        }
        _controller.dismissExpiredCurseAlert(curse.id);
        _showingAlertPopup = true;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          final navCtx = _navigatorKey.currentContext;
          if (navCtx == null || !mounted) {
            _showingAlertPopup = false;
            return;
          }
          try {
            await showCurseExpiredPopup(
              navCtx,
              curse,
              isHider: _controller.activeGame.role == PlayerRole.hider,
            );
          } finally {
            _showingAlertPopup = false;
            _maybeShowAlertPopup();
          }
        });
        return;
      }
      _selectTab(2);
      if (_showingHome) {
        setState(() => _showingHome = false);
      }
      return;
    }
    if (payload.startsWith('vetoed:')) {
      final qId = payload.substring('vetoed:'.length);
      final vetoed = _controller.activeGame.questions
          .where((q) => q.id == qId && q.isVetoed)
          .firstOrNull;
      if (vetoed != null && !_showingAlertPopup) {
        if (_showingHome) {
          setState(() => _showingHome = false);
        }
        _controller.dismissSeekerVetoAlert(vetoed.id);
        _showingAlertPopup = true;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          final navCtx = _navigatorKey.currentContext;
          if (navCtx == null || !mounted) {
            _showingAlertPopup = false;
            return;
          }
          try {
            await showQuestionVetoedPopup(navCtx, _controller, vetoed);
          } finally {
            _showingAlertPopup = false;
            _maybeShowAlertPopup();
          }
        });
        return;
      }
      _selectTab(1);
      if (_showingHome) {
        setState(() => _showingHome = false);
      }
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
        final isClearedCurse =
            curse.isPlayed && _controller.activeGame.role == PlayerRole.hider;
        if (isClearedCurse) {
          _controller.dismissClearedCurseAlert(curse.id);
        } else {
          _controller.dismissSeekerCurseAlert(curse.id);
        }
        _showingAlertPopup = true;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          final navCtx = _navigatorKey.currentContext;
          if (navCtx == null || !mounted) {
            _showingAlertPopup = false;
            return;
          }
          try {
            if (isClearedCurse) {
              await showCurseClearedPopup(navCtx, curse);
            } else {
              await showCurseReceivedPopup(
                navCtx,
                curse,
                controller: _controller,
                gameSize: _controller.activeGame.size,
              );
            }
          } finally {
            _showingAlertPopup = false;
            _maybeShowAlertPopup();
          }
        });
        return;
      }
      _selectTab(2);
      if (_showingHome) {
        setState(() => _showingHome = false);
      }
    }
  }

  void _scheduleAlertPopup(
    Future<void> Function(BuildContext navCtx) showPopup, {
    bool Function()? cancelIf,
  }) {
    _showingAlertPopup = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final navCtx = _navigatorKey.currentContext;
      if (navCtx == null || !mounted || (cancelIf?.call() ?? false)) {
        _showingAlertPopup = false;
        return;
      }
      try {
        await showPopup(navCtx);
      } finally {
        _showingAlertPopup = false;
        _maybeShowAlertPopup();
      }
    });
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
      final vetoed = _controller.pendingSeekerVetoAlerts.firstOrNull;
      if (vetoed != null) {
        _controller.dismissSeekerVetoAlert(vetoed.id);
        _scheduleAlertPopup(
          (ctx) => showQuestionVetoedPopup(ctx, _controller, vetoed),
        );
        return;
      }
      final randomized = _controller.pendingSeekerRandomizedAlerts.firstOrNull;
      if (randomized != null) {
        _controller.dismissSeekerRandomizedAlert(randomized.replacement.id);
        _scheduleAlertPopup(
          (ctx) => showQuestionRandomizedPopup(ctx, _controller, randomized),
        );
        return;
      }
      final arrived = _controller.pendingSeekerAnswerAlerts.firstOrNull;
      if (arrived != null) {
        _controller.dismissSeekerAnswerAlert(arrived.id);
        _scheduleAlertPopup(
          (ctx) => showAnsweredQuestionPopup(
            ctx,
            _controller,
            arrived,
            isHider: false,
          ),
        );
        return;
      }
      final receivedCurse = _controller.pendingSeekerCurseAlerts.firstOrNull;
      if (receivedCurse != null) {
        _controller.dismissSeekerCurseAlert(receivedCurse.id);
        _scheduleAlertPopup(
          (ctx) => showCurseReceivedPopup(
            ctx,
            receivedCurse,
            controller: _controller,
            gameSize: _controller.activeGame.size,
          ),
        );
        return;
      }
      final clearedCurse = _controller.pendingClearedCurseAlerts.firstOrNull;
      if (clearedCurse != null) {
        _controller.dismissClearedCurseAlert(clearedCurse.id);
        _scheduleAlertPopup(
          (ctx) => showCurseClearedPopup(ctx, clearedCurse),
        );
        return;
      }
      final expiredCurse = _controller.pendingExpiredCurseAlerts.firstOrNull;
      if (expiredCurse != null) {
        _controller.dismissExpiredCurseAlert(expiredCurse.id);
        _scheduleAlertPopup(
          (ctx) => showCurseExpiredPopup(ctx, expiredCurse, isHider: false),
        );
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
      if (_tabIndexNotifier.value == 1) {
        return;
      }
      _scheduleAlertPopup(
        (ctx) => showHiderQuestionPopup(ctx, _controller, pending),
        cancelIf: () => _tabIndexNotifier.value == 1,
      );
      return;
    }

    final hiderAnswered = _controller.pendingHiderAnswerAlerts.firstOrNull;
    if (hiderAnswered != null) {
      _controller.dismissHiderAnswerAlert(hiderAnswered.id);
      _scheduleAlertPopup(
        (ctx) => showAnsweredQuestionPopup(
          ctx,
          _controller,
          hiderAnswered,
          isHider: true,
        ),
      );
      return;
    }

    final clearedCurse = _controller.pendingClearedCurseAlerts.firstOrNull;
    if (clearedCurse != null) {
      _controller.dismissClearedCurseAlert(clearedCurse.id);
      _scheduleAlertPopup(
        (ctx) => showCurseClearedPopup(ctx, clearedCurse),
      );
      return;
    }

    final expiredCurse = _controller.pendingExpiredCurseAlerts.firstOrNull;
    if (expiredCurse != null) {
      _controller.dismissExpiredCurseAlert(expiredCurse.id);
      _scheduleAlertPopup(
        (ctx) => showCurseExpiredPopup(ctx, expiredCurse, isHider: true),
      );
    }
  }

  Future<void> _confirmReturnToMainMenu(BuildContext context) async {
    final confirmed = await showConfirmDialog(
      context: context,
      title: 'Return to Main Menu?',
      message: 'Your current game and lobby settings will remain saved.',
      confirmLabel: 'Main Menu',
    );
    if (confirmed && mounted) {
      _resetTabsToMap();
      setState(() {
        _showingHome = true;
      });
    }
  }

  NavigationBarThemeData _buildNavigationBarTheme({
    required Color backgroundColor,
    required Color indicatorColor,
    required Color selectedIconColor,
    required Color unselectedIconColor,
    required Color selectedLabelColor,
    required Color unselectedLabelColor,
  }) =>
      NavigationBarThemeData(
        height: 68,
        backgroundColor: backgroundColor,
        indicatorColor: indicatorColor,
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? selectedIconColor : unselectedIconColor,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            letterSpacing: 0.1,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? selectedLabelColor : unselectedLabelColor,
          );
        }),
      );

  SystemUiOverlayStyle _systemOverlayStyleForMode(AppThemeMode mode) =>
      switch (mode) {
        AppThemeMode.light => const SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: Brightness.dark,
            statusBarBrightness: Brightness.light,
            systemNavigationBarColor: Color(0xFFF3F6FA),
            systemNavigationBarIconBrightness: Brightness.dark,
            systemNavigationBarContrastEnforced: false,
          ),
        AppThemeMode.dark => const SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: Brightness.light,
            statusBarBrightness: Brightness.dark,
            systemNavigationBarColor: Color(0xFF1B272C),
            systemNavigationBarIconBrightness: Brightness.light,
            systemNavigationBarContrastEnforced: false,
          ),
        AppThemeMode.jetLag => const SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: Brightness.light,
            statusBarBrightness: Brightness.dark,
            systemNavigationBarColor: JetLagPalette.navy,
            systemNavigationBarDividerColor: JetLagPalette.navy,
            systemNavigationBarIconBrightness: Brightness.light,
            systemNavigationBarContrastEnforced: false,
          ),
      };

  ThemeData _buildThemeForMode(AppThemeMode mode) {
    // Signature Jet Lag / lifack.ch palette via JetLagPalette + golden yellow #FFBF40.
    const jetLagNavy = JetLagPalette.navy;
    const jetLagOrange = JetLagPalette.activeOrange;
    const jetLagGold = Color(0xFFFFBF40);

    final sharedFilledButtonTheme = FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    );
    final sharedOutlinedButtonTheme = OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    );
    final sharedInputTheme = InputDecorationTheme(
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    );
    const sharedBottomSheetTheme = BottomSheetThemeData(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    );

    switch (mode) {
      case AppThemeMode.light:
        final lightCs = ColorScheme.fromSeed(
          seedColor: const Color(0xFF0D5C54),
          brightness: Brightness.light,
        ).copyWith(
          primary: const Color(0xFF0B5D56),
          onPrimary: Colors.white,
          primaryContainer: const Color(0xFFCDE6E2),
          onPrimaryContainer: const Color(0xFF073632),
          secondary: const Color(0xFF3A5F5A),
          secondaryContainer: const Color(0xFFD7E8E5),
          onSecondaryContainer: const Color(0xFF10312D),
        );
        return ThemeData(
          colorScheme: lightCs,
          cardTheme: CardThemeData(
            elevation: 1,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: lightCs.outlineVariant.withValues(alpha: 0.6)),
            ),
          ),
          filledButtonTheme: sharedFilledButtonTheme,
          outlinedButtonTheme: sharedOutlinedButtonTheme,
          inputDecorationTheme: sharedInputTheme,
          bottomSheetTheme: sharedBottomSheetTheme,
          dialogTheme: DialogThemeData(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
            ),
          ),
          appBarTheme: AppBarTheme(
            systemOverlayStyle: _systemOverlayStyleForMode(AppThemeMode.light),
          ),
          useMaterial3: true,
        );
      case AppThemeMode.dark:
        final cs = ColorScheme.fromSeed(
          seedColor: const Color(0xFF2DD4BF),
          brightness: Brightness.dark,
        ).copyWith(
          primary: const Color(0xFF2DD4BF),
          onPrimary: const Color(0xFF042F2E),
          primaryContainer: const Color(0xFF115E59),
          onPrimaryContainer: const Color(0xFFCCFBF1),
          surface: const Color(0xFF101619),
          surfaceContainerLowest: const Color(0xFF0B1012),
          surfaceContainerLow: const Color(0xFF162024),
          surfaceContainer: const Color(0xFF1B272C),
          surfaceContainerHigh: const Color(0xFF223037),
          onSurface: const Color(0xFFF1F5F9),
          onSurfaceVariant: const Color(0xFFCBD5E1),
        );
        return ThemeData(
          colorScheme: cs,
          scaffoldBackgroundColor: cs.surface,
          cardTheme: CardThemeData(
            color: cs.surfaceContainerLow,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.35)),
            ),
          ),
          filledButtonTheme: sharedFilledButtonTheme,
          outlinedButtonTheme: sharedOutlinedButtonTheme,
          inputDecorationTheme: sharedInputTheme,
          bottomSheetTheme: sharedBottomSheetTheme,
          dialogTheme: DialogThemeData(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
            ),
          ),
          appBarTheme: AppBarTheme(
            backgroundColor: cs.surfaceContainer,
            foregroundColor: cs.onSurface,
            systemOverlayStyle: _systemOverlayStyleForMode(AppThemeMode.dark),
          ),
          navigationBarTheme: _buildNavigationBarTheme(
            backgroundColor: cs.surfaceContainer,
            indicatorColor: cs.primaryContainer,
            selectedIconColor: cs.onPrimaryContainer,
            unselectedIconColor: cs.onSurfaceVariant,
            selectedLabelColor: cs.onSurface,
            unselectedLabelColor: cs.onSurfaceVariant,
          ),
          useMaterial3: true,
        );
      case AppThemeMode.jetLag:
        final cs = ColorScheme.fromSeed(
          seedColor: jetLagOrange,
          brightness: Brightness.light,
        ).copyWith(
          primary: jetLagOrange,
          onPrimary: Colors.white,
          secondary: jetLagNavy,
          onSecondary: Colors.white,
          tertiary: jetLagGold,
          onTertiary: const Color(0xFF1A2634),
          primaryContainer: const Color(0xFFFFE082),
          onPrimaryContainer: const Color(0xFF1A2634),
          secondaryContainer: const Color(0xFFFED7AA),
          onSecondaryContainer: const Color(0xFF431407),
          surface: const Color(0xFFF3F6FA),
          surfaceContainerLowest: Colors.white,
          surfaceContainerLow: Colors.white,
          surfaceContainer: const Color(0xFFE7EEF6),
          surfaceContainerHigh: const Color(0xFFDCE6F2),
          onSurface: const Color(0xFF141E2B),
          onSurfaceVariant: const Color(0xFF334155),
        );
        return ThemeData(
          colorScheme: cs,
          scaffoldBackgroundColor: JetLagPalette.canvas,
          cardTheme: CardThemeData(
            color: Colors.white,
            surfaceTintColor: Colors.transparent,
            elevation: 2,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: const BorderSide(color: Color(0xFFCBD5E1)),
            ),
          ),
          filledButtonTheme: sharedFilledButtonTheme,
          outlinedButtonTheme: sharedOutlinedButtonTheme,
          inputDecorationTheme: sharedInputTheme,
          bottomSheetTheme: sharedBottomSheetTheme,
          appBarTheme: AppBarTheme(
            backgroundColor: jetLagNavy,
            foregroundColor: Colors.white,
            elevation: 0,
            scrolledUnderElevation: 0,
            shape: const Border(
              bottom: BorderSide(color: JetLagPalette.borderSubtle, width: 1),
            ),
            systemOverlayStyle: _systemOverlayStyleForMode(AppThemeMode.jetLag),
          ),
          dialogTheme: DialogThemeData(
            backgroundColor: jetLagNavy,
            surfaceTintColor: Colors.transparent,
            titleTextStyle: const TextStyle(
              color: Colors.white,
              fontSize: 20,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.2,
            ),
            contentTextStyle: const TextStyle(
              color: Color(0xFFE5E7EB),
              fontSize: 14,
              height: 1.4,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
              side: const BorderSide(color: JetLagPalette.borderStrong),
            ),
          ),
          popupMenuTheme: PopupMenuThemeData(
            color: jetLagNavy,
            surfaceTintColor: Colors.transparent,
            iconColor: Colors.white,
            textStyle: const TextStyle(color: Colors.white, fontSize: 14),
            labelTextStyle: const WidgetStatePropertyAll(
              TextStyle(color: Colors.white, fontSize: 14),
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: JetLagPalette.borderSubtle),
            ),
          ),
          snackBarTheme: SnackBarThemeData(
            backgroundColor: jetLagNavy,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: JetLagPalette.borderSubtle),
            ),
            contentTextStyle: const TextStyle(color: Colors.white),
            actionTextColor: jetLagOrange,
          ),
          navigationBarTheme: _buildNavigationBarTheme(
            backgroundColor: jetLagNavy,
            indicatorColor: jetLagOrange,
            selectedIconColor: Colors.white,
            unselectedIconColor: const Color(0xFFDCE4EE),
            selectedLabelColor: jetLagOrange,
            unselectedLabelColor: const Color(0xFFDCE4EE),
          ),
          useMaterial3: true,
        );
    }
  }

  ThemeData _cachedThemeForMode(AppThemeMode mode) =>
      _cachedThemes.putIfAbsent(mode, () => _buildThemeForMode(mode));

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppThemeMode>(
      valueListenable: _controller.themeModeListenable,
      builder: (context, themeMode, _) {
        final overlayStyle = _systemOverlayStyleForMode(themeMode);
        if (_lastOverlayMode != themeMode) {
          _lastOverlayMode = themeMode;
          SystemChrome.setSystemUIOverlayStyle(overlayStyle);
        }
        return MaterialApp(
        navigatorKey: _navigatorKey,
        scaffoldMessengerKey: _scaffoldMessengerKey,
        title: 'Jet Lag: Hide & Seek',
        debugShowCheckedModeBanner: false,
        theme: _cachedThemeForMode(themeMode),
        themeAnimationDuration: Duration.zero,
        builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
          value: overlayStyle,
          child: child ?? const SizedBox.shrink(),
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
            _resetTabsToMap();
          }
          if (game.phase == GamePhase.gameOver &&
              _lastPhase != GamePhase.gameOver) {
            _showingHome = false;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                _navigatorKey.currentState?.popUntil((route) => route.isFirst);
              }
            });
          }
          _lastPhase = game.phase;
          final resumable = _controller.resumableGame;
          final resumeCallback = resumable != null
              ? () {
                  unawaited(() async {
                    await _controller.activateResumableGame();
                    if (!mounted) return;
                    setState(() => _showingHome = false);
                    final resumed = _controller.activeGame;
                    if (resumed.lobby.enabled &&
                        resumed.lobby.liveSyncEnabled &&
                        resumed.lobby.roomCode.trim().isNotEmpty) {
                      unawaited(
                        _controller.syncLobbyNow(
                          fetchLocationFirst: false,
                          forcePoll: true,
                        ),
                      );
                    }
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) _maybeShowAlertPopup();
                    });
                  }());
                }
              : null;
          if (_showingHome) {
            return StartFlowScreen(
              controller: _controller,
              mapBuilder: widget.mapBuilder,
              initialStep: StartFlowStep.lobbyRoleChoice,
              onResumeActiveGame: resumeCallback,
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
              onResumeActiveGame:
                  game.phase == GamePhase.setup ? resumeCallback : null,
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
          if (game.phase == GamePhase.endingRound) {
            if (game.role == PlayerRole.hider) {
              return RoundTimeBonusScreen(
                controller: _controller,
                baseElapsedSeconds: game.runElapsedSeconds,
                onReturnToMainMenu: () => _confirmReturnToMainMenu(context),
              );
            }
            return RoundBonusWaitingScreen(
              controller: _controller,
              onReturnToMainMenu: () => _confirmReturnToMainMenu(context),
            );
          }
          if (game.phase == GamePhase.gameOver) {
            return GamePodiumScreen(
              controller: _controller,
              onReturnToMainMenu: () async {
                await _controller.finishEndedGameAndReturnToMenu();
                if (mounted) {
                  setState(() => _showingHome = true);
                }
              },
            );
          }

          final activeQuestions =
              game.questions.where((q) => q.isActive).length;
          final activeCurses = game.activeCurses.length;
          final isJetLagMode = themeMode == AppThemeMode.jetLag;
          final isDarkChrome =
              isJetLagMode || themeMode == AppThemeMode.dark;
          final roleBadgeColor = teamRoleColor(
            game.role,
            isDark: isDarkChrome,
          );

          final playingScaffold = Scaffold(
            resizeToAvoidBottomInset: false,
            appBar: AppBar(
              leading: IconButton(
                tooltip: 'Main Menu',
                onPressed: () => _confirmReturnToMainMenu(context),
                icon: const Icon(Icons.home_outlined),
              ),
              titleSpacing: 4,
              title: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: isJetLagMode
                          ? JetLagPalette.navyElevated
                          : Theme.of(context)
                              .colorScheme
                              .primary
                              .withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: roleBadgeColor.withValues(alpha: 0.55),
                      ),
                    ),
                    child: Image.asset(
                      'assets/images/jetlag_emblem.png',
                      width: 22,
                      height: 22,
                      fit: BoxFit.contain,
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ScaledSingleLineText(
                          game.name,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: roleBadgeColor.withValues(alpha: 0.2),
                                borderRadius: BorderRadius.circular(5),
                                border: Border.all(
                                  color: roleBadgeColor.withValues(alpha: 0.55),
                                ),
                              ),
                              child: Text(
                                game.role.label.toUpperCase(),
                                style: TextStyle(
                                  fontSize: 9,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 0.6,
                                  color: roleBadgeColor,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: ScaledSingleLineText(
                                'Round ${game.roundNumber} • ${game.size.label}',
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(
                                      fontSize: 11,
                                      color: Theme.of(context)
                                          .appBarTheme
                                          .foregroundColor
                                          ?.withValues(alpha: 0.78),
                                    ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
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
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: IconButton(
                    tooltip: 'Lobby & Group GPS',
                    onPressed: () => showLobbySheet(context, _controller),
                    style: IconButton.styleFrom(
                      backgroundColor: isJetLagMode
                          ? JetLagPalette.navyElevated
                          : Theme.of(context)
                              .colorScheme
                              .surfaceContainerHighest
                              .withValues(alpha: 0.6),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(11),
                        side: BorderSide(
                          color: isJetLagMode
                              ? JetLagPalette.borderStrong
                              : Theme.of(context).colorScheme.outlineVariant,
                        ),
                      ),
                    ),
                    icon: Badge(
                      isLabelVisible: _controller.lobby.enabled,
                      backgroundColor: _controller.lobby.hiderGroupGps != null &&
                              _controller.lobby.seekerGroupGps != null
                          ? JetLagPalette.liveEmerald
                          : JetLagPalette.gold,
                      child: const Icon(Icons.groups, size: 20),
                    ),
                  ),
                ),
              ],
            ),
            body: ValueListenableBuilder<int>(
              valueListenable: _tabIndexNotifier,
              builder: (context, tabIndex, _) => IndexedStack(
                index: tabIndex,
                children: _tabChildren,
              ),
            ),
            bottomNavigationBar: ValueListenableBuilder<int>(
              valueListenable: _tabIndexNotifier,
              builder: (context, tabIndex, _) => TransitCommandNavBar(
                selectedIndex: tabIndex,
                onSelected: _selectTab,
                activeQuestions: activeQuestions,
                activeCurses: activeCurses,
                isJetLag: isJetLagMode,
              ),
            ),
          );
          return ValueListenableBuilder<int>(
            valueListenable: _tabIndexNotifier,
            child: playingScaffold,
            builder: (context, tabIndex, child) => PopScope(
              canPop: _tabHistory.isEmpty && tabIndex == 0,
              onPopInvokedWithResult: (didPop, _) {
                if (didPop) return;
                if (_tabHistory.isNotEmpty) {
                  _tabIndexNotifier.value = _tabHistory.removeLast();
                } else if (_tabIndexNotifier.value != 0) {
                  _tabIndexNotifier.value = 0;
                }
              },
              child: child!,
            ),
          );
        },
      ),
    );
      },
    );
  }
}

/// Redesigned tactile floating-pill command bar replacing the standard bottom bar.
class TransitCommandNavBar extends StatelessWidget {
  const TransitCommandNavBar({
    super.key,
    required this.selectedIndex,
    required this.onSelected,
    required this.activeQuestions,
    required this.activeCurses,
    required this.isJetLag,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final int activeQuestions;
  final int activeCurses;
  final bool isJetLag;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final barBg = isJetLag
        ? JetLagPalette.navy
        : (isDark
            ? theme.colorScheme.surfaceContainer
            : theme.colorScheme.surface);
    final borderColor = isJetLag
        ? JetLagPalette.borderSubtle
        : theme.colorScheme.outlineVariant;
    final activeAccent =
        isJetLag ? JetLagPalette.activeOrange : theme.colorScheme.primary;
    final inactiveColor = isJetLag
        ? JetLagPalette.textMuted
        : theme.colorScheme.onSurfaceVariant;

    final items = [
      (
        icon: Icons.map_outlined,
        selectedIcon: Icons.map_rounded,
        label: 'Map',
        count: 0,
      ),
      (
        icon: Icons.quiz_outlined,
        selectedIcon: Icons.quiz_rounded,
        label: 'Questions',
        count: activeQuestions,
      ),
      (
        icon: Icons.auto_fix_high_outlined,
        selectedIcon: Icons.auto_fix_high,
        label: 'Curses',
        count: activeCurses,
      ),
      (
        icon: Icons.settings_outlined,
        selectedIcon: Icons.settings_rounded,
        label: 'Settings',
        count: 0,
      ),
    ];

    return Container(
      decoration: BoxDecoration(
        color: barBg,
        border: Border(top: BorderSide(color: borderColor, width: 1)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isJetLag || isDark ? 0.32 : 0.08),
            blurRadius: 14,
            offset: const Offset(0, -3),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 7, 10, 8),
          child: Row(
            children: [
              for (var i = 0; i < items.length; i++)
                Expanded(
                  child: _TransitNavItem(
                    icon: items[i].icon,
                    selectedIcon: items[i].selectedIcon,
                    label: items[i].label,
                    badgeCount: items[i].count,
                    selected: selectedIndex == i,
                    activeAccent: activeAccent,
                    inactiveColor: inactiveColor,
                    isJetLag: isJetLag,
                    onTap: () => onSelected(i),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TransitNavItem extends StatelessWidget {
  const _TransitNavItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.badgeCount,
    required this.selected,
    required this.activeAccent,
    required this.inactiveColor,
    required this.isJetLag,
    required this.onTap,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final int badgeCount;
  final bool selected;
  final Color activeAccent;
  final Color inactiveColor;
  final bool isJetLag;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected
        ? (isJetLag ? Colors.white : activeAccent)
        : inactiveColor;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          decoration: BoxDecoration(
            color: selected
                ? activeAccent.withValues(alpha: isJetLag ? 0.22 : 0.14)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected
                  ? activeAccent.withValues(alpha: isJetLag ? 0.65 : 0.45)
                  : Colors.transparent,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Badge(
                isLabelVisible: badgeCount > 0,
                backgroundColor:
                    label == 'Curses' ? JetLagPalette.curseViolet : activeAccent,
                label: Text(
                  '$badgeCount',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
                child: Icon(
                  selected ? selectedIcon : icon,
                  size: 21,
                  color: selected ? activeAccent : inactiveColor,
                ),
              ),
              const SizedBox(height: 3),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    letterSpacing: selected ? 0.1 : 0,
                    color: fg,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Animated radar-sweep loading screen shown while saved game state initializes.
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
      duration: const Duration(milliseconds: 1800),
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
    final isJetLag = isJetLagHudTheme(theme);
    final accent = isJetLag ? JetLagPalette.activeOrange : theme.colorScheme.primary;
    final fg = isJetLag ? Colors.white : theme.colorScheme.onSurface;
    return Scaffold(
      body: TransitGridBackdrop(
        accentColor: accent,
        child: Center(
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
                    final pulseOpacity = (1.0 - t).clamp(0.0, 1.0) * 0.45;
                    return SizedBox(
                      width: 124,
                      height: 124,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Transform.rotate(
                            angle: t * 2 * math.pi,
                            child: CustomPaint(
                              size: const Size.square(118),
                              painter: _RadarSweepPainter(color: accent),
                            ),
                          ),
                          Transform.scale(
                            scale: pulseScale,
                            child: Container(
                              width: 82,
                              height: 82,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: accent.withValues(alpha: pulseOpacity),
                                  width: 2.5,
                                ),
                              ),
                            ),
                          ),
                          Container(
                            width: 74,
                            height: 74,
                            decoration: BoxDecoration(
                              color: isJetLag
                                  ? JetLagPalette.navy
                                  : accent.withValues(alpha: 0.14),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: accent.withValues(alpha: 0.65),
                                width: 1.8,
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(11),
                              child: Image.asset(
                                'assets/images/jetlag_emblem.png',
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
                const SizedBox(height: 18),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    'Jet Lag: Hide & Seek',
                    maxLines: 1,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w900,
                      letterSpacing: -0.3,
                      color: fg,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Loading game...',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: isJetLag
                        ? JetLagPalette.textMuted
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RadarSweepPainter extends CustomPainter {
  const _RadarSweepPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final paint = Paint()
      ..shader = SweepGradient(
        startAngle: 0,
        endAngle: math.pi * 0.65,
        colors: [
          Colors.transparent,
          color.withValues(alpha: 0.35),
        ],
      ).createShader(rect);
    canvas.drawArc(rect, 0, math.pi * 0.65, true, paint);
  }

  @override
  bool shouldRepaint(covariant _RadarSweepPainter oldDelegate) =>
      oldDelegate.color != color;
}
