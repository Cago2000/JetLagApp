import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/lobby_invite.dart';
import '../services/background_lobby_service.dart';
import '../state/game_controller.dart';
import 'cached_data_screen.dart';
import 'debug_menu_sheet.dart';
import 'game_setup_screen.dart';
import 'lobby_sheet.dart';
import 'map_hud_widgets.dart';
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
      text: widget.controller.lobby.playerName,
    );
    _joinRole = widget.controller.activeGame.role;
  }

  @override
  void didUpdateWidget(covariant StartFlowScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialStep != oldWidget.initialStep) {
      _step = widget.initialStep;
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
    _joinNameController.text = lobby.playerName;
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
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        foregroundColor: isJetLag ? Colors.white : theme.colorScheme.onSurface,
        actions: _utilityActions(context),
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              children: [
              Center(
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isJetLag
                            ? JetLagPalette.navy
                            : theme.colorScheme.primaryContainer
                                .withValues(alpha: 0.4),
                        border: Border.all(
                          color: isJetLag
                              ? JetLagPalette.activeOrange
                                  .withValues(alpha: 0.55)
                              : theme.colorScheme.primary
                                  .withValues(alpha: 0.35),
                          width: 2,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: (isJetLag
                                    ? JetLagPalette.activeOrange
                                    : theme.colorScheme.primary)
                                .withValues(alpha: 0.20),
                            blurRadius: 18,
                            spreadRadius: 1,
                          ),
                        ],
                      ),
                      child: SizedBox.square(
                        dimension: 56,
                        child: Image.asset(
                          'assets/images/jetlag_emblem.png',
                          fit: BoxFit.contain,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Jet Lag: Hide & Seek',
                      style: theme.textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.5,
                        color: isJetLag ? Colors.white : null,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 6),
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
              const SizedBox(height: 14),
              if (widget.onResumeActiveGame != null && resumable != null) ...[
                _ModeChoiceCard(
                  icon: Icons.play_arrow_rounded,
                  title: 'Resume: ${resumable.name}',
                  subtitle:
                      'Round ${resumable.roundNumber} • ${resumable.phase.label} • ${resumable.size.label}${resumable.lobby.enabled && resumable.lobby.roomCode.trim().isNotEmpty ? ' • ${resumable.lobby.roomCode}' : ''}',
                  color: JetLagPalette.liveEmerald,
                  badgeLabel: 'ACTIVE',
                  highlighted: true,
                  onTap: widget.onResumeActiveGame!,
                ),
                const SizedBox(height: 10),
              ],
              _ModeChoiceCard(
                icon: Icons.dns_outlined,
                title: 'Host Lobby',
                subtitle:
                    'Configure Game Setup once, then publish a room code for players to join.',
                color: JetLagPalette.activeOrange,
                onTap: _chooseHost,
              ),
              const SizedBox(height: 10),
              _ModeChoiceCard(
                icon: Icons.login,
                title: 'Join Lobby',
                subtitle:
                    'Enter a host room code to pull their region, stations, and landmarks.',
                color: Colors.lightBlue.shade300,
                onTap: _chooseJoin,
              ),
              const SizedBox(height: 10),
              _ModeChoiceCard(
                icon: Icons.storage_outlined,
                title: 'Cached Data & Lobbies',
                subtitle: _buildCachedDataSummary(),
                color: JetLagPalette.gold,
                onTap: () => openCachedDataPage(context, widget.controller),
              ),
              const SizedBox(height: 14),
              Center(
                child: Material(
                  color: isJetLag
                      ? JetLagPalette.navy.withValues(alpha: 0.72)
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
                                ? const Color(0xFFBFD2E6)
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
                                      ? const Color(0xFFBFD2E6)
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
            body: SafeArea(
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
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Center(
                                child: CircleAvatar(
                                  radius: 24,
                                  backgroundColor: isJetLag
                                      ? Colors.white.withValues(alpha: 0.14)
                                      : theme.colorScheme.primary
                                          .withValues(alpha: 0.12),
                                  child: Icon(
                                    Icons.login,
                                    size: 24,
                                    color: isJetLag
                                        ? Colors.white
                                        : theme.colorScheme.primary,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                'Enter Host Room Code',
                                style: theme.textTheme.headlineSmall?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  color: isJetLag ? Colors.white : null,
                                ),
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Ask the host for the room code to join the lobby or an active round.',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: isJetLag
                                      ? const Color(0xFFD1D5DB)
                                      : theme.colorScheme.onSurfaceVariant,
                                ),
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 14),
                              TextField(
                                controller: _joinCodeController,
                                keyboardType: TextInputType.visiblePassword,
                                textCapitalization:
                                    TextCapitalization.characters,
                                autocorrect: false,
                                enableSuggestions: false,
                                maxLength: 500,
                                style: isJetLag
                                    ? const TextStyle(color: Colors.white)
                                    : null,
                                decoration: InputDecoration(
                                  labelText: 'Room Code',
                                  hintText: 'e.g. K7M2QX9TPA or invite link',
                                  counterText: '',
                                  prefixIcon: const Icon(Icons.vpn_key_outlined),
                                  filled: isJetLag,
                                  fillColor: isJetLag
                                      ? const Color(0xFF283A4E)
                                      : null,
                                  border: const OutlineInputBorder(),
                                  isDense: true,
                                ),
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
                                  prefixIcon: const Icon(Icons.person_outline),
                                  filled: isJetLag,
                                  fillColor: isJetLag
                                      ? const Color(0xFF283A4E)
                                      : null,
                                  border: const OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                              const SizedBox(height: 10),
                              SegmentedButton<PlayerRole>(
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
                              const SizedBox(height: 12),
                              FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 12),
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
            body: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: [
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      children: [
                        IconFrameBadge(
                          icon: Icons.map_outlined,
                          accentColor: isJetLag
                              ? JetLagPalette.activeOrange
                              : theme.colorScheme.primary,
                          size: 40,
                          iconSize: 20,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                game.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${game.size.label} • ${analysis.totalAreaSqKm.toStringAsFixed(1)} km² • ${stations.length} stations',
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                LobbyPanel(
                  controller: widget.controller,
                  onLeftLobby: () =>
                      setState(() => _step = StartFlowStep.lobbyRoleChoice),
                ),
              ],
            ),
            bottomNavigationBar: BottomBarSurface(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (isHost)
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.red.shade700,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: widget.controller.canHostStartGame
                          ? _startGame
                          : null,
                      icon: const Icon(Icons.play_arrow),
                      label: Text(
                        game.roundNumber > 1
                            ? 'Start Round ${game.roundNumber}'
                            : 'Start Game',
                      ),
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

class _ModeChoiceCard extends StatelessWidget {
  const _ModeChoiceCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
    required this.onTap,
    this.badgeLabel,
    this.highlighted = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;
  final VoidCallback onTap;
  final String? badgeLabel;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final isJetLag = isJetLagHudTheme(Theme.of(context));
    final accent = isJetLag
        ? color
        : (highlighted ? color : Theme.of(context).colorScheme.primary);
    return Card(
      color: isJetLag ? JetLagPalette.navy : null,
      elevation: highlighted ? 4 : 2,
      shape: isJetLag
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(
                color: highlighted
                    ? accent.withValues(alpha: 0.6)
                    : JetLagPalette.borderSubtle,
                width: highlighted ? 1.4 : 1,
              ),
            )
          : (highlighted
              ? RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(
                    color: accent.withValues(alpha: 0.55),
                    width: 1.4,
                  ),
                )
              : null),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 11, 14, 11),
          child: Row(
            children: [
              Container(
                width: 4,
                height: 38,
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              const SizedBox(width: 12),
              IconFrameBadge(
                icon: icon,
                accentColor: accent,
                iconColor: isJetLag ? Colors.white : accent,
                size: 42,
                iconSize: 22,
                borderRadius: 12,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.2,
                                  color: isJetLag ? Colors.white : null,
                                ),
                          ),
                        ),
                        if (badgeLabel != null) ...[
                          const SizedBox(width: 8),
                          StatusPillBadge(label: badgeLabel!, color: accent),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            height: 1.35,
                            color: isJetLag ? JetLagPalette.textMuted : null,
                          ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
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
