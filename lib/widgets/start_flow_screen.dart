import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../models/lobby_invite.dart';
import '../services/background_lobby_service.dart';
import '../state/game_controller.dart';
import 'cached_data_screen.dart';
import 'credits_screen.dart';
import 'debug_menu_sheet.dart';
import 'game_rules_guide_screen.dart';
import 'game_setup_screen.dart';
import 'lobby_sheet.dart';
import 'ui_kit.dart';
import 'settings_tab.dart';
import 'map_tracker_tab.dart';

enum StartFlowStep {
  lobbyRoleChoice,
  gameSetup,
  lobbyJoin,
  lobbyRoom,
}

/// Ordered pre-game onboarding flow:
/// 1) Host or Join Lobby
/// 2) Host -> Game Setup (configured once & locked) -> Lobby Waiting Room
/// 3) Join -> Enter Room Code & Pull Setup -> Lobby Waiting Room
/// 4) Lobby Waiting Room -> Choose Name, Role & GPS -> Host Starts Game
class StartFlowScreen extends StatefulWidget {
  const StartFlowScreen({
    super.key,
    required this.controller,
    this.mapBuilder,
    this.initialStep = StartFlowStep.lobbyRoleChoice,
    this.onResumeActiveGame,
    this.onExitHome,
    this.onReturnToMainMenu,
  });

  final GameController controller;
  final MapCanvasBuilder? mapBuilder;
  final StartFlowStep initialStep;
  final VoidCallback? onResumeActiveGame;
  final VoidCallback? onExitHome;
  final VoidCallback? onReturnToMainMenu;

  @override
  State<StartFlowScreen> createState() => _StartFlowScreenState();
}

class _StartFlowScreenState extends State<StartFlowScreen> {
  late StartFlowStep _step;
  late final TextEditingController _joinCodeController;
  late final TextEditingController _joinNameController;
  late PlayerRole _joinRole;

  @override
  void initState() {
    super.initState();
    _step = widget.initialStep;
    _joinCodeController = TextEditingController(
      text: widget.controller.lobby.roomCode,
    );
    _joinNameController = TextEditingController(
      text: widget.controller.defaultPlayerName.trim().isNotEmpty
          ? widget.controller.defaultPlayerName
          : widget.controller.lobby.playerName,
    );
    _joinRole = widget.controller.activeGame.role;
    if (_step == StartFlowStep.lobbyRoleChoice) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(widget.controller.syncActiveLobbiesWithFirebase());
      });
    }
  }

  @override
  void didUpdateWidget(covariant StartFlowScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialStep != oldWidget.initialStep) {
      _step = widget.initialStep;
      if (_step == StartFlowStep.lobbyRoleChoice) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          unawaited(widget.controller.syncActiveLobbiesWithFirebase());
        });
      }
    }
  }

  @override
  void dispose() {
    _joinCodeController.dispose();
    _joinNameController.dispose();
    super.dispose();
  }

  Future<void> _chooseHost() async {
    await widget.controller.beginHostSetupDraft();
    if (!mounted) return;
    setState(() => _step = StartFlowStep.gameSetup);
  }

  Future<void> _cancelHostSetup() async {
    await widget.controller.cancelHostSetupDraft();
    if (!mounted) return;
    setState(() => _step = StartFlowStep.lobbyRoleChoice);
  }

  void _chooseJoin() {
    final lobby = widget.controller.lobby;
    _joinCodeController.text =
        !lobby.isHost || !widget.controller.isSetupLocked ? lobby.roomCode : '';
    _joinNameController.text =
        widget.controller.defaultPlayerName.trim().isNotEmpty
            ? widget.controller.defaultPlayerName
            : lobby.playerName;
    _joinRole = widget.controller.activeGame.role;
    setState(() => _step = StartFlowStep.lobbyJoin);
  }

  Future<bool> _confirmAbortRunningGame({
    required String runningName,
    required String actionLabel,
    required String description,
  }) =>
      showConfirmDialog(
        context: context,
        title: 'Abort current game?',
        message: '$description "$runningName". Are you sure?',
        confirmLabel: actionLabel,
        isDestructive: true,
      );

  Future<void> _finishHostSetup() async {
    if (widget.controller.hasStashedRunningGame &&
        widget.controller.activeGame.activeStations.isNotEmpty) {
      final runningName =
          widget.controller.stashedRunningGameName ?? 'your current game';
      final confirmed = await _confirmAbortRunningGame(
        runningName: runningName,
        actionLabel: 'Open Lobby',
        description: 'Opening a new lobby will abort your currently running game',
      );
      if (!confirmed || !mounted) return;
    }
    final res = await widget.controller.finishHostSetupAndOpenLobby();
    if (!mounted) return;
    if (!res.isSuccess) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            res.errorMessage ??
                'Add or load at least 1 train station before opening the lobby.',
          ),
          backgroundColor: Colors.red.shade700,
        ),
      );
      return;
    }
    widget.onExitHome?.call();
    setState(() => _step = StartFlowStep.lobbyRoom);
  }

  Future<void> _joinAndEnterLobby() async {
    final parsedInvite = LobbyInvite.tryParseString(_joinCodeController.text);
    final roomCode = parsedInvite?.roomCode ?? _joinCodeController.text;
    final isSameRoom = widget.controller.isSameJoinedLobbyRoom(roomCode);
    final hadRunningGame = widget.controller.wouldAbortGameOnJoin;
    if (hadRunningGame && !isSameRoom && roomCode.trim().isNotEmpty) {
      final confirmed = await _confirmAbortRunningGame(
        runningName: widget.controller.activeGame.name,
        actionLabel: 'Join Lobby',
        description: 'Joining a new lobby will abort your currently running game',
      );
      if (!confirmed || !mounted) return;
    }
    final enteredName = _joinNameController.text.trim();
    final res = await widget.controller.joinLobbyFromCode(
      roomCode,
      relayBaseUrl: parsedInvite?.relayBaseUrl,
      playerName: enteredName.isEmpty ? null : enteredName,
      role: _joinRole,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          res.isSuccess
              ? 'Joined ${widget.controller.lobby.roomCode} & loaded host setup!'
              : (res.errorMessage ?? 'Join failed'),
        ),
        backgroundColor: res.isSuccess ? null : Colors.red.shade700,
      ),
    );
    if (res.isSuccess) {
      widget.onExitHome?.call();
      setState(() => _step = StartFlowStep.lobbyRoom);
    }
  }

  Future<void> _startGame() async {
    final roundNum = widget.controller.activeGame.roundNumber;
    final isNextRound = roundNum > 1;
    final missingGpsNames = [
      for (final p in widget.controller.lobby.players)
        if (!p.hasGps) p.displayName,
    ];
    final warnings = <String>[
      if (missingGpsNames.isNotEmpty)
        'GPS is currently off for: ${missingGpsNames.join(', ')}.',
      if (widget.controller.seekerPlayers.isEmpty)
        'Seeker Team has no players assigned yet.',
    ];
    final baseMsg = isNextRound
        ? 'Start Round $roundNum now? Teams will lock once the hiding period begins.'
        : 'Start Round 1 now? Teams and lobby setup will lock once the hiding period begins.';
    final fullMsg = warnings.isEmpty
        ? baseMsg
        : '$baseMsg\n\nHeads up:\n• ${warnings.join('\n• ')}';
    final confirmed = await showConfirmDialog(
      context: context,
      icon: Icons.play_arrow_rounded,
      title: isNextRound ? 'Start Round $roundNum?' : 'Start Game?',
      message: fullMsg,
      confirmLabel: isNextRound ? 'Start Round $roundNum' : 'Start Game',
      isDestructive: true,
    );
    if (!confirmed || !mounted) return;
    final res = await widget.controller.startGameFromLobby();
    if (!mounted) return;
    if (!res.isSuccess && widget.controller.phase == GamePhase.lobby) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.errorMessage ?? 'Could not start game.'),
          backgroundColor: Colors.red.shade700,
        ),
      );
      return;
    }
    widget.onExitHome?.call();
  }

  Future<void> _confirmEndGame(BuildContext dialogContext) async {
    final rounds = widget.controller.roundHistory.length;
    final detail = rounds == 0
        ? 'No completed rounds have been recorded yet. Ending the game will close the lobby.'
        : 'All players will see the Top ${rounds >= 3 ? 3 : rounds} podium and the lobby will be closed.';
    final confirmed = await showConfirmDialog(
      context: dialogContext,
      icon: Icons.warning_amber_rounded,
      title: 'End Game?',
      message: detail,
      confirmLabel: 'End Game',
      isDestructive: true,
    );
    if (!confirmed || !mounted) return;
    await widget.controller.endGameAndDeleteFromRelay();
  }

  List<Widget> _utilityActions(
    BuildContext context, {
    bool includeDebugMenu = false,
  }) =>
      [
        if (includeDebugMenu && widget.controller.isDebugModeEnabled)
          IconButton(
            tooltip: 'Debug Menu',
            onPressed: () => showDebugMenuSheet(context, widget.controller),
            icon: Badge(
              isLabelVisible: widget.controller.debugRevealHiderToSeeker ||
                  widget.controller.debugDisableQuestionWait ||
                  widget.controller.useMockGps,
              backgroundColor: Colors.amber.shade800,
              child: const Icon(Icons.bug_report),
            ),
          ),
        IconButton(
          key: const Key('open_rules_guide_btn'),
          tooltip: 'Rules & Guide',
          onPressed: () => openGameRulesGuideScreen(
            context,
            controller: widget.controller,
          ),
          icon: const Icon(Icons.menu_book_outlined),
        ),
        IconButton(
          tooltip: 'Settings',
          onPressed: () => openDesignSettingsPage(
            context,
            widget.controller,
            showDebugModeSetting: includeDebugMenu,
          ),
          icon: const Icon(Icons.settings_outlined),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    switch (_step) {
      case StartFlowStep.lobbyRoleChoice:
        return _buildLobbyRoleChoice(context);
      case StartFlowStep.gameSetup:
        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _cancelHostSetup();
          },
          child: GameSetupScreen(
            controller: widget.controller,
            mapBuilder: widget.mapBuilder,
            onBack: _cancelHostSetup,
            onSetupFinished: _finishHostSetup,
          ),
        );
      case StartFlowStep.lobbyJoin:
        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) {
              setState(() => _step = StartFlowStep.lobbyRoleChoice);
            }
          },
          child: _buildJoinLobbyPage(context),
        );
      case StartFlowStep.lobbyRoom:
        return _buildLobbyRoomPage(context);
    }
  }

  static const String _githubUrl = 'https://github.com/Cago2000/JetLagApp';
  static const String appVersionLabel = String.fromEnvironment(
    'APP_VERSION',
    defaultValue: 'v0.0',
  );

  String _buildCachedDataSummary() {
    final regionCount = widget.controller.cachedRegions.length;
    final lobbyCount = widget.controller.activeLobbyGames.length;
    if (regionCount == 0 && lobbyCount == 0) {
      return 'Inspect cached regions or view and leave active lobbies.';
    }
    final parts = <String>[
      if (regionCount > 0)
        '$regionCount cached ${regionCount == 1 ? 'region' : 'regions'}',
      if (lobbyCount > 0)
        '$lobbyCount active ${lobbyCount == 1 ? 'lobby' : 'lobbies'}',
    ];
    return parts.join(' • ');
  }

  Future<void> _openGithubRepo() async {
    final launched = await BackgroundLobbyService.openExternalUrl(_githubUrl);
    if (!launched) {
      await Clipboard.setData(const ClipboardData(text: _githubUrl));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('GitHub link copied: $_githubUrl'),
        ),
      );
    }
  }

  Widget _buildLobbyRoleChoice(BuildContext context) {
    final theme = Theme.of(context);
    final isJetLag = isJetLagHudTheme(theme);
    final resumable = widget.controller.resumableGame;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        shape: const Border(),
        automaticallyImplyLeading: false,
        centerTitle: false,
        titleSpacing: 14,
        title: Text(
          'unofficial',
          key: const Key('main_menu_unofficial_label'),
          style: theme.textTheme.labelSmall?.copyWith(
            fontWeight: FontWeight.w700,
            letterSpacing: 0.4,
            color: (isJetLag
                    ? Colors.white
                    : theme.colorScheme.onSurfaceVariant)
                .withValues(alpha: 0.62),
          ),
        ),
        foregroundColor: isJetLag ? Colors.white : theme.colorScheme.onSurface,
        actions: _utilityActions(context),
      ),
      body: TransitGridBackdrop(
        child: SafeArea(
          child: Stack(
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(18, 4, 18, 30),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                  // Hero emblem crest
                  Center(
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: isJetLag
                                ? const RadialGradient(
                                    colors: [
                                      JetLagPalette.navyElevated,
                                      JetLagPalette.navy,
                                    ],
                                  )
                                : null,
                            color: isJetLag
                                ? null
                                : theme.colorScheme.primaryContainer
                                    .withValues(alpha: 0.4),
                            border: Border.all(
                              color: (isJetLag
                                      ? JetLagPalette.activeOrange
                                      : theme.colorScheme.primary)
                                  .withValues(alpha: 0.7),
                              width: 2,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: (isJetLag
                                        ? JetLagPalette.activeOrange
                                        : theme.colorScheme.primary)
                                    .withValues(alpha: 0.28),
                                blurRadius: 24,
                                spreadRadius: 2,
                              ),
                            ],
                          ),
                          child: SizedBox.square(
                            dimension: 44,
                            child: Image.asset(
                              'assets/images/jetlag_emblem.png',
                              fit: BoxFit.contain,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Jet Lag: Hide & Seek',
                          style: theme.textTheme.headlineMedium?.copyWith(
                            fontWeight: FontWeight.w900,
                            letterSpacing: -0.6,
                            color: isJetLag ? Colors.white : null,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 4),
                        StatusPillBadge(
                          label: 'TRANSIT HIDE & SEEK',
                          color: isJetLag
                              ? JetLagPalette.gold
                              : theme.colorScheme.primary,
                          icon: Icons.radar,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // 2x2 Grid: Active Game | Host Lobby / Join Lobby | Credits
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: (widget.onResumeActiveGame != null &&
                                  resumable != null)
                              ? _HeroActionTile(
                                  key: const Key('main_menu_active_game_tile'),
                                  eyebrow: 'ACTIVE',
                                  icon: Icons.play_arrow_rounded,
                                  trailingIcon: Icons.arrow_forward_rounded,
                                  title: 'Resume: ${resumable.name}',
                                  subtitle: () {
                                    final room = resumable.lobby.enabled
                                        ? resumable.lobby.roomCode.trim()
                                        : '';
                                    return 'Round ${resumable.roundNumber} • ${resumable.phase.label}${room.isNotEmpty ? ' • $room' : ''}';
                                  }(),
                                  color: JetLagPalette.liveEmerald,
                                  onTap: widget.onResumeActiveGame,
                                )
                              : const _HeroActionTile(
                                  key: Key(
                                    'main_menu_active_game_placeholder',
                                  ),
                                  eyebrow: 'INACTIVE',
                                  icon: Icons.play_arrow_rounded,
                                  title: 'Active Game',
                                  subtitle: 'Currently no active game.',
                                  color: Colors.grey,
                                  isMutedPlaceholder: true,
                                  onTap: null,
                                ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _HeroActionTile(
                            eyebrow: 'CREATE',
                            icon: Icons.dns_outlined,
                            title: 'Host Lobby',
                            subtitle: 'Set region, scale & open a room.',
                            color: JetLagPalette.activeOrange,
                            onTap: _chooseHost,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: _HeroActionTile(
                            eyebrow: 'CONNECT',
                            icon: Icons.login,
                            title: 'Join Lobby',
                            subtitle: 'Enter room code or invite link.',
                            color: JetLagPalette.railCyan,
                            onTap: _chooseJoin,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _HeroActionTile(
                            key: const Key('main_menu_credits_button'),
                            eyebrow: 'ABOUT',
                            icon: Icons.info_outline,
                            title: 'Credits',
                            subtitle: 'Creators, testers & license.',
                            color: JetLagPalette.gold,
                            onTap: () => openCreditsPage(
                              context,
                              widget.controller,
                              versionLabel: appVersionLabel,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),

                  // Full-width compact utility strip for Cached Data & Lobbies
                  _CompactUtilityBar(
                    icon: Icons.storage_outlined,
                    title: 'Cached Data & Lobbies',
                    subtitle: _buildCachedDataSummary(),
                    color: JetLagPalette.gold,
                    onTap: () => openCachedDataPage(context, widget.controller),
                  ),
                  const SizedBox(height: 10),

                  // GitHub pill link
                  Center(
                    child: Material(
                      color: isJetLag
                          ? JetLagPalette.navy.withValues(alpha: 0.85)
                          : theme.colorScheme.surfaceContainerHighest
                              .withValues(alpha: 0.5),
                      shape: StadiumBorder(
                        side: BorderSide(
                          color: isJetLag
                              ? JetLagPalette.borderSubtle
                              : theme.colorScheme.outlineVariant,
                        ),
                      ),
                      child: InkWell(
                        key: const Key('main_menu_github_link'),
                        borderRadius: BorderRadius.circular(20),
                        onTap: _openGithubRepo,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 7,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.code,
                                size: 14,
                                color: isJetLag
                                    ? JetLagPalette.railCyan
                                    : theme.colorScheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    'github.com/Cago2000/JetLagApp',
                                    maxLines: 1,
                                    softWrap: false,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: isJetLag
                                          ? JetLagPalette.textMuted
                                          : theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
              Positioned(
                left: 14,
                bottom: 8,
                child: IgnorePointer(
                  child: Text(
                    appVersionLabel,
                    key: const Key('main_menu_version_label'),
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.4,
                      color: (isJetLag
                              ? Colors.white
                              : theme.colorScheme.onSurfaceVariant)
                          .withValues(alpha: 0.62),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildJoinLobbyPage(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final isJetLag = widget.controller.themeMode == AppThemeMode.jetLag;
        final controller = widget.controller;
        Widget buildBody(BuildContext pageCtx) {
          final theme = Theme.of(pageCtx);
          return Scaffold(
            appBar: AppBar(
              leading: IconButton(
                tooltip: 'Back',
                onPressed: () =>
                    setState(() => _step = StartFlowStep.lobbyRoleChoice),
                icon: const Icon(Icons.arrow_back),
              ),
              title: const Text('Join Lobby'),
              actions: _utilityActions(pageCtx),
            ),
            body: TransitGridBackdrop(
              accentColor: JetLagPalette.railCyan,
              child: SafeArea(
                top: false,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.all(16),
                      children: [
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(18),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    IconFrameBadge(
                                      icon: Icons.login,
                                      accentColor: isJetLag
                                          ? JetLagPalette.railCyan
                                          : theme.colorScheme.primary,
                                      iconColor: isJetLag
                                          ? Colors.white
                                          : theme.colorScheme.primary,
                                      size: 44,
                                      iconSize: 22,
                                      borderRadius: 13,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          const DispatchLabel(
                                            'BOARDING GATE // CONNECT',
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            'Enter Host Room Code',
                                            style: theme.textTheme.titleLarge
                                                ?.copyWith(
                                              fontWeight: FontWeight.w900,
                                              letterSpacing: -0.3,
                                              color: isJetLag
                                                  ? Colors.white
                                                  : null,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'Ask the host for the room code to join the lobby or an active round.',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    height: 1.35,
                                    color: isJetLag
                                        ? JetLagPalette.textMuted
                                        : theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                                const DashedTicketDivider(height: 22),
                                TextField(
                                  controller: _joinCodeController,
                                  keyboardType: TextInputType.text,
                                  textCapitalization:
                                      TextCapitalization.characters,
                                  inputFormatters: const [
                                    RoomCodeTextInputFormatter(),
                                  ],
                                  autocorrect: false,
                                  enableSuggestions: false,
                                  maxLength: 500,
                                  style: (isJetLag
                                          ? const TextStyle(color: Colors.white)
                                          : const TextStyle())
                                      .copyWith(
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 1.2,
                                  ),
                                  decoration: InputDecoration(
                                    labelText: 'Room Code',
                                    hintText: 'e.g. K7M2QX9TPA or invite link',
                                    counterText: '',
                                    prefixIcon:
                                        const Icon(Icons.vpn_key_outlined),
                                    suffixIcon: _joinCodeController.text
                                            .trim()
                                            .isNotEmpty
                                        ? IconButton(
                                            tooltip: 'Clear room code',
                                            icon: const Icon(
                                              Icons.close,
                                              size: 18,
                                            ),
                                            onPressed: () {
                                              _joinCodeController.clear();
                                              setState(() {});
                                            },
                                          )
                                        : IconButton(
                                            key: const Key(
                                              'join_paste_code_btn',
                                            ),
                                            tooltip: 'Paste code or invite link',
                                            icon: const Icon(
                                              Icons.content_paste,
                                              size: 18,
                                            ),
                                            onPressed: () async {
                                              final data =
                                                  await Clipboard.getData(
                                                Clipboard.kTextPlain,
                                              );
                                              final pasted =
                                                  data?.text?.trim() ?? '';
                                              if (pasted.isEmpty || !mounted) {
                                                return;
                                              }
                                              appHapticSelection();
                                              _joinCodeController.text = pasted;
                                              _joinCodeController.selection =
                                                  TextSelection.collapsed(
                                                offset: pasted.length,
                                              );
                                              setState(() {});
                                            },
                                          ),
                                    filled: isJetLag,
                                    fillColor: isJetLag
                                        ? JetLagPalette.navyElevated
                                        : null,
                                    border: const OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                  onChanged: (_) => setState(() {}),
                                  onSubmitted: (_) => _joinAndEnterLobby(),
                                ),
                                const SizedBox(height: 10),
                                TextField(
                                  controller: _joinNameController,
                                  maxLength: 32,
                                  style: isJetLag
                                      ? const TextStyle(color: Colors.white)
                                      : null,
                                  decoration: InputDecoration(
                                    labelText: 'Your Player Name',
                                    hintText: 'e.g. Alex',
                                    counterText: '',
                                    prefixIcon:
                                        const Icon(Icons.person_outline),
                                    filled: isJetLag,
                                    fillColor: isJetLag
                                        ? JetLagPalette.navyElevated
                                        : null,
                                    border: const OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                SegmentedButton<PlayerRole>(
                                  style: SegmentedButton.styleFrom(
                                    selectedBackgroundColor: teamRoleColor(
                                      _joinRole,
                                      isDark: false,
                                    ),
                                    selectedForegroundColor: Colors.white,
                                  ),
                                  segments: const [
                                    ButtonSegment<PlayerRole>(
                                      value: PlayerRole.seeker,
                                      label: Text('Seeker Team'),
                                      icon: Icon(Icons.search, size: 16),
                                    ),
                                    ButtonSegment<PlayerRole>(
                                      value: PlayerRole.hider,
                                      label: Text('Hider Team'),
                                      icon: Icon(
                                        Icons.visibility_off_outlined,
                                        size: 16,
                                      ),
                                    ),
                                  ],
                                  selected: <PlayerRole>{_joinRole},
                                  onSelectionChanged: (next) {
                                    if (next.isEmpty) return;
                                    setState(() => _joinRole = next.first);
                                  },
                                ),
                                const SizedBox(height: 14),
                                FilledButton.icon(
                                  style: FilledButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 13,
                                    ),
                                  ),
                                  onPressed: controller.isManualSyncingLobby
                                      ? null
                                      : _joinAndEnterLobby,
                                  icon: controller.isManualSyncingLobby
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(Icons.download),
                                  label: const Text('Join & Pull Setup'),
                                ),
                                if (controller.lobbySyncError != null) ...[
                                  const SizedBox(height: 10),
                                  Text(
                                    controller.lobbySyncError!,
                                    style: TextStyle(
                                      color: isJetLag
                                          ? Colors.red.shade300
                                          : theme.colorScheme.error,
                                      fontSize: 12,
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        return isJetLag
            ? Theme(
                data: jetLagDarkBlueTheme(context),
                child: Builder(builder: buildBody),
              )
            : buildBody(context);
      },
    );
  }

  Widget _buildLobbyRoomPage(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final game = widget.controller.activeGame;
        final lobby = game.lobby;
        final isHost = lobby.isHost;
        final analysis = widget.controller.analysis;
        final stations = game.activeStations;
        final isJetLag = widget.controller.themeMode == AppThemeMode.jetLag;

        Widget buildLobbyScaffold(BuildContext pageCtx) {
          final theme = Theme.of(pageCtx);
          return Scaffold(
            appBar: AppBar(
              leading: IconButton(
                tooltip: 'Main Menu',
                onPressed: () {
                  if (widget.onReturnToMainMenu != null) {
                    widget.onReturnToMainMenu!();
                  } else {
                    setState(() => _step = StartFlowStep.lobbyRoleChoice);
                  }
                },
                icon: const Icon(Icons.home_outlined),
              ),
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Lobby',
                    style: TextStyle(fontSize: 18),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    'Round ${game.roundNumber} • ${game.name}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.appBarTheme.foregroundColor
                          ?.withValues(alpha: 0.82),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
              actions: _utilityActions(pageCtx, includeDebugMenu: true),
            ),
            body: TransitGridBackdrop(
              showRadarRings: false,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                children: [
                  // Mission Briefing Ticket
                  Card(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              IconFrameBadge(
                                icon: Icons.map_outlined,
                                accentColor: isJetLag
                                    ? JetLagPalette.activeOrange
                                    : theme.colorScheme.primary,
                                size: 38,
                                iconSize: 19,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  game.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.2,
                                  ),
                                ),
                              ),
                              StatusPillBadge(
                                label: 'Round ${game.roundNumber}',
                                color: isJetLag
                                    ? JetLagPalette.gold
                                    : theme.colorScheme.primary,
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          LobbyGameInfoButton(controller: widget.controller),
                          const DashedTicketDivider(height: 14),
                          Row(
                            children: [
                              Expanded(
                                child: TransitStatCell(
                                  label: 'SCALE',
                                  value: game.size.label,
                                ),
                              ),
                              Expanded(
                                child: TransitStatCell(
                                  label: 'AREA',
                                  value:
                                      '${analysis.totalAreaSqKm.toStringAsFixed(1)} km²',
                                  align: CrossAxisAlignment.center,
                                ),
                              ),
                              Expanded(
                                child: TransitStatCell(
                                  label: 'STATIONS',
                                  value: '${stations.length}',
                                  valueColor: isJetLag
                                      ? JetLagPalette.liveEmerald
                                      : theme.colorScheme.primary,
                                  align: CrossAxisAlignment.end,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: TransitStatCell(
                                  label: 'HIDING TIME',
                                  value:
                                      '${game.effectiveHidingPeriodMinutes} min',
                                ),
                              ),
                              Expanded(
                                child: TransitStatCell(
                                  label: 'ZONE RADIUS',
                                  value: GeoMath.formatMeters(
                                    game.effectiveHidingZoneRadiusMeters,
                                  ),
                                  align: CrossAxisAlignment.center,
                                ),
                              ),
                              Expanded(
                                child: TransitStatCell(
                                  label: 'EXPERT',
                                  value: game.expertModeEnabled ? 'On' : 'Off',
                                  valueColor: game.expertModeEnabled
                                      ? (isJetLag
                                          ? JetLagPalette.activeOrange
                                          : theme.colorScheme.primary)
                                      : null,
                                  align: CrossAxisAlignment.end,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  LobbyPanel(
                    controller: widget.controller,
                    showGameInfoButton: false,
                    includeGamePanel: false,
                    onLeftLobby: () =>
                        setState(() => _step = StartFlowStep.lobbyRoleChoice),
                  ),
                  const SizedBox(height: 12),
                  LobbyTeamsAndLeaderboardCard(controller: widget.controller),
                  if (widget.controller.lobby.players.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Builder(
                      builder: (ctx) {
                        final players = widget.controller.lobby.players;
                        final missingGps = [
                          for (final p in players)
                            if (!p.hasGps) p.displayName,
                        ];
                        final hidersCount =
                            widget.controller.hiderPlayers.length;
                        final seekersCount =
                            widget.controller.seekerPlayers.length;
                        final allReady = missingGps.isEmpty &&
                            hidersCount > 0 &&
                            seekersCount > 0;
                        final isDark =
                            isJetLag || theme.brightness == Brightness.dark;
                        final accent = allReady
                            ? (isDark
                                ? JetLagPalette.liveEmerald
                                : Colors.teal.shade700)
                            : (isDark
                                ? JetLagPalette.gold
                                : Colors.amber.shade900);
                        final text = allReady
                            ? 'All ${players.length} players GPS ready • '
                                '$hidersCount ${hidersCount == 1 ? 'Hider' : 'Hiders'} vs '
                                '$seekersCount ${seekersCount == 1 ? 'Seeker' : 'Seekers'}'
                            : (missingGps.isNotEmpty
                                ? 'GPS off for: ${missingGps.join(', ')}'
                                : (hidersCount == 0
                                    ? 'Need at least 1 Hider before starting'
                                    : 'Seeker Team has no players yet'));
                        return Container(
                          key: const Key('lobby_readiness_banner'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: isDark ? 0.14 : 0.10),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: accent.withValues(alpha: 0.45),
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                allReady
                                    ? Icons.verified_outlined
                                    : Icons.gps_off,
                                size: 16,
                                color: accent,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  text,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: isDark ? Colors.white : accent,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
            bottomNavigationBar: BottomBarSurface(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (isHost && !widget.controller.canHostStartGame) ...[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.info_outline,
                            size: 14,
                            color: isJetLag ||
                                    theme.brightness == Brightness.dark
                                ? Colors.amber.shade200
                                : Colors.amber.shade900,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'Assign at least 1 player to the Hider Team to start.',
                              key: const Key('lobby_need_hider_hint'),
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: isJetLag ||
                                        theme.brightness == Brightness.dark
                                    ? Colors.amber.shade200
                                    : Colors.amber.shade900,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (isHost &&
                      (game.roundHistory.isNotEmpty || game.roundNumber > 1))
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            key: const Key('lobby_end_game_btn'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: isJetLag ||
                                      theme.brightness == Brightness.dark
                                  ? Colors.red.shade300
                                  : Colors.red.shade700,
                              side: BorderSide(
                                color: (isJetLag ||
                                        theme.brightness == Brightness.dark
                                    ? Colors.red.shade300
                                    : Colors.red.shade700)
                                    .withValues(alpha: 0.7),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 12,
                              ),
                            ),
                            onPressed: () => _confirmEndGame(pageCtx),
                            icon: const Icon(
                              Icons.stop_circle_outlined,
                              size: 18,
                            ),
                            label: const FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                'End Game',
                                maxLines: 1,
                                softWrap: false,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton.icon(
                            key: const Key('lobby_start_round_btn'),
                            style: FilledButton.styleFrom(
                              backgroundColor: Colors.red.shade700,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 12,
                              ),
                            ),
                            onPressed: widget.controller.canHostStartGame
                                ? _startGame
                                : null,
                            icon: const Icon(Icons.play_arrow, size: 18),
                            label: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                'Start Round ${game.roundNumber}',
                                maxLines: 1,
                                softWrap: false,
                              ),
                            ),
                          ),
                        ),
                      ],
                    )
                  else if (isHost)
                    FilledButton.icon(
                      key: const Key('lobby_start_round_btn'),
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.red.shade700,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: widget.controller.canHostStartGame
                          ? _startGame
                          : null,
                      icon: const Icon(Icons.play_arrow),
                      label: const Text('Start Game'),
                    )
                  else
                    FilledButton.icon(
                      onPressed: null,
                      icon: const Icon(Icons.hourglass_top),
                      label: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'Waiting for host to start game',
                          maxLines: 1,
                          softWrap: false,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        }

        return isJetLag
            ? Theme(
                data: jetLagDarkBlueTheme(context),
                child: Builder(builder: buildLobbyScaffold),
              )
            : buildLobbyScaffold(context);
      },
    );
  }
}

/// Square-proportioned primary action tile for the Main Menu 2x2 grid
/// (Active Game / Host Lobby / Join Lobby / Credits).
class _HeroActionTile extends StatelessWidget {
  const _HeroActionTile({
    super.key,
    required this.eyebrow,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
    required this.onTap,
    this.trailingIcon = Icons.north_east_rounded,
    this.isMutedPlaceholder = false,
  });

  final String eyebrow;
  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;
  final VoidCallback? onTap;
  final IconData trailingIcon;
  final bool isMutedPlaceholder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isJetLag = isJetLagHudTheme(theme);
    final isDark = theme.brightness == Brightness.dark;
    if (isMutedPlaceholder) {
      final greySurface = isJetLag
          ? Colors.grey.shade800.withValues(alpha: 0.38)
          : (isDark
              ? Colors.grey.shade800.withValues(alpha: 0.45)
              : Colors.grey.shade200);
      final greyBorder = Colors.grey.withValues(
        alpha: (isJetLag || isDark) ? 0.35 : 0.45,
      );
      final greyText =
          (isJetLag || isDark) ? Colors.grey.shade400 : Colors.grey.shade600;
      return Card(
        margin: EdgeInsets.zero,
        color: greySurface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: greyBorder),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(11),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconFrameBadge(
                    icon: icon,
                    accentColor: Colors.grey,
                    iconColor: greyText,
                    size: 34,
                    iconSize: 19,
                    borderRadius: 10,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              DispatchLabel(eyebrow, color: greyText),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  title,
                  maxLines: 1,
                  softWrap: false,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.25,
                    color: greyText,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  height: 1.3,
                  color: greyText.withValues(alpha: 0.85),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final accent = isJetLag ? color : theme.colorScheme.primary;
    return Card(
      margin: EdgeInsets.zero,
      color: isJetLag ? JetLagPalette.navy : null,
      elevation: 3,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: isJetLag
              ? accent.withValues(alpha: 0.42)
              : theme.colorScheme.outlineVariant,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          decoration: isJetLag
              ? BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      accent.withValues(alpha: 0.16),
                      JetLagPalette.navy,
                    ],
                  ),
                )
              : null,
          padding: const EdgeInsets.all(11),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconFrameBadge(
                    icon: icon,
                    accentColor: accent,
                    iconColor: isJetLag ? Colors.white : accent,
                    size: 34,
                    iconSize: 19,
                    borderRadius: 10,
                  ),
                  Icon(
                    trailingIcon,
                    size: 17,
                    color: accent.withValues(alpha: 0.9),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              DispatchLabel(eyebrow, color: accent),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  title,
                  maxLines: 1,
                  softWrap: false,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.25,
                    color: isJetLag ? Colors.white : null,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  height: 1.3,
                  color: isJetLag ? JetLagPalette.textMuted : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Slim full-width utility bar for Cached Data & Lobbies.
class _CompactUtilityBar extends StatelessWidget {
  const _CompactUtilityBar({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isJetLag = isJetLagHudTheme(theme);
    final accent = isJetLag ? color : theme.colorScheme.primary;
    return Card(
      margin: EdgeInsets.zero,
      color: isJetLag ? JetLagPalette.navy : null,
      elevation: 2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: isJetLag
              ? JetLagPalette.borderSubtle
              : theme.colorScheme.outlineVariant,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
          child: Row(
            children: [
              IconFrameBadge(
                icon: icon,
                accentColor: accent,
                iconColor: isJetLag ? Colors.white : accent,
                size: 38,
                iconSize: 20,
                borderRadius: 11,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: isJetLag ? Colors.white : null,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: isJetLag ? JetLagPalette.textMuted : null,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                Icons.chevron_right_rounded,
                color: isJetLag ? JetLagPalette.textMuted : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
