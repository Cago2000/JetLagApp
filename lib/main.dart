import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'models/game_models.dart';
import 'models/geo_models.dart';
import 'models/lobby_invite.dart';
import 'services/background_lobby_service.dart';
import 'services/lobby_sync_service.dart';
import 'services/local_notification_service.dart';
import 'services/notification_action_bridge.dart';
import 'state/game_controller.dart';
import 'theme/app_themes.dart';
import 'widgets/app_loading_screen.dart';
import 'widgets/debug_menu_sheet.dart';
import 'widgets/game_podium_screen.dart';
import 'widgets/game_rules_guide_screen.dart';
import 'widgets/hider_question_dialog.dart';
import 'widgets/hiding_zone_select_screen.dart';
import 'widgets/lobby_sheet.dart';
import 'widgets/map_tracker_tab.dart';
import 'widgets/question_history_tab.dart';
import 'widgets/round_time_bonus_screen.dart';
import 'widgets/settings_tab.dart';
import 'widgets/start_flow_screen.dart';
import 'widgets/timers_and_cards_tab.dart';
import 'widgets/transit_command_nav_bar.dart';
import 'widgets/ui_kit.dart';

export 'services/notification_background_handler.dart'
    show jetLagBackgroundSyncMain, jetLagNotificationTapBackground;
export 'widgets/transit_command_nav_bar.dart' show TransitCommandNavBar;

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
  final ValueNotifier<({GeoPoint point, int seq})?> _mapFocusNotifier =
      ValueNotifier<({GeoPoint point, int seq})?>(null);
  int _mapFocusSeq = 0;
  final List<int> _tabHistory = <int>[];
  late List<Widget> _tabChildren;

  void _focusMapOnPoint(GeoPoint point) {
    _mapFocusNotifier.value = (point: point, seq: ++_mapFocusSeq);
    _selectTab(0);
  }

  void _selectTab(int idx, {bool recordHistory = true}) {
    final prev = _tabIndexNotifier.value;
    if (prev == idx) return;
    appHapticSelection();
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
            focusRequestListenable: _mapFocusNotifier,
            onOpenCursesTab: () => _selectTab(2),
          ),
        ),
        RepaintBoundary(
          child: QuestionHistoryTab(
            controller: _controller,
            onLocateOnMap: _focusMapOnPoint,
          ),
        ),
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
      if (_showingHome) {
        unawaited(_controller.syncActiveLobbiesWithFirebase());
      }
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
    _mapFocusNotifier.dispose();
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
          _scheduleAlertPopup(
            (navCtx) => showQuestionRandomizedPopup(
              navCtx,
              _controller,
              randomizedAlert,
            ),
          );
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
        _scheduleAlertPopup(
          (navCtx) => showHiderQuestionPopup(navCtx, _controller, pending),
        );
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
        _scheduleAlertPopup(
          (navCtx) => showAnsweredQuestionPopup(
            navCtx,
            _controller,
            answered,
            isHider: isHider,
          ),
        );
        return;
      }
      _selectTab(1);
      if (_showingHome) {
        setState(() => _showingHome = false);
      }
      return;
    }
    if (actionId == LocalNotificationService.dismissVetoActionId &&
        (payload.startsWith('vetoed:') ||
            payload.startsWith('cleared:') ||
            payload.startsWith('endgame:'))) {
      await _controller.handleNotificationAction(
        payload: payload,
        actionId: actionId,
      );
      return;
    }
    if (payload.startsWith('endgame:')) {
      final parsed = GameController.parseEndgameNotificationPayload(payload);
      if (parsed != null && !_showingAlertPopup) {
        if (_showingHome) {
          setState(() => _showingHome = false);
        }
        _selectTab(0);
        _controller.dismissEndgameAlert(parsed.eventId);
        _scheduleAlertPopup(
          (navCtx) => showEndgameStatusPopup(navCtx, parsed),
        );
        return;
      }
      _selectTab(0);
      if (_showingHome) {
        setState(() => _showingHome = false);
      }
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
        _scheduleAlertPopup(
          (navCtx) => showCurseClearedPopup(navCtx, curse),
        );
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
        _scheduleAlertPopup(
          (navCtx) => showCurseExpiredPopup(
            navCtx,
            curse,
            isHider: _controller.activeGame.role == PlayerRole.hider,
          ),
        );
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
        _scheduleAlertPopup(
          (navCtx) => showQuestionVetoedPopup(navCtx, _controller, vetoed),
        );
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
        _scheduleAlertPopup((navCtx) async {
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
        _showingAlertPopup) {
      return;
    }
    final endgameAlert = _controller.pendingEndgameAlerts.firstOrNull;
    if (endgameAlert != null) {
      _controller.dismissEndgameAlert(endgameAlert.eventId);
      _scheduleAlertPopup(
        (ctx) => showEndgameStatusPopup(ctx, endgameAlert),
      );
      return;
    }
    if (_controller.activeGame.phase != GamePhase.playing) {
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
            !_controller.isPendingQuestionPopupSeen(q.id))
        .firstOrNull;
    if (pending != null) {
      _promptedPendingQuestionIds.add(pending.id);
      // Already viewing the Questions tab where the pending question is shown inline.
      if (_tabIndexNotifier.value == 1) {
        _controller.markPendingQuestionPopupSeen(pending.id);
        return;
      }
      _scheduleAlertPopup(
        (ctx) {
          _controller.markPendingQuestionPopupSeen(pending.id);
          return showHiderQuestionPopup(ctx, _controller, pending);
        },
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

  ThemeData _cachedThemeForMode(AppThemeMode mode) =>
      _cachedThemes.putIfAbsent(mode, () => AppThemes.buildThemeForMode(mode));

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppThemeMode>(
      valueListenable: _controller.themeModeListenable,
      builder: (context, themeMode, _) {
        final overlayStyle = AppThemes.systemOverlayStyleForMode(themeMode);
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
            return const AppLoadingScreen();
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
          if (game.phase == GamePhase.selectingZone &&
              (!game.lobby.enabled || game.role != PlayerRole.seeker)) {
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
                IconButton(
                  key: const Key('ingame_rules_guide_btn'),
                  tooltip: 'Rules & Guide',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => openGameRulesGuideScreen(
                    context,
                    controller: _controller,
                  ),
                  icon: const Icon(Icons.menu_book_outlined, size: 21),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: IconButton(
                    tooltip: _controller.lobbySyncError != null
                        ? 'Lobby sync issue — tap for details'
                        : 'Lobby & Group GPS',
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
                          color: _controller.lobbySyncError != null
                              ? Colors.redAccent.withValues(alpha: 0.8)
                              : (isJetLagMode
                                  ? JetLagPalette.borderStrong
                                  : Theme.of(context)
                                      .colorScheme
                                      .outlineVariant),
                        ),
                      ),
                    ),
                    icon: Badge(
                      isLabelVisible: _controller.lobby.enabled,
                      backgroundColor: _controller.lobbySyncError != null
                          ? Colors.redAccent
                          : (_controller.lobby.hiderGroupGps != null &&
                                  _controller.lobby.seekerGroupGps != null
                              ? JetLagPalette.liveEmerald
                              : JetLagPalette.gold),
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
