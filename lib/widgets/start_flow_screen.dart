import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../state/game_controller.dart';
import 'debug_menu_sheet.dart';
import 'game_manager_sheet.dart';
import 'game_setup_screen.dart';
import 'game_transfer_dialogs.dart';
import 'lobby_sheet.dart';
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

  @override
  void initState() {
    super.initState();
    _step = widget.initialStep;
    _joinCodeController = TextEditingController(
      text: widget.controller.lobby.roomCode,
    );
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
    super.dispose();
  }

  Future<void> _chooseHost() async {
    if (widget.controller.isSetupLocked) {
      await widget.controller.createGame(
        name: 'New Hide & Seek Game',
        size: widget.controller.activeGame.size,
      );
    }
    await widget.controller.updateLobbyConfig(enabled: true, isHost: true);
    widget.onExitHome?.call();
    if (!mounted) return;
    setState(() => _step = StartFlowStep.gameSetup);
  }

  Future<void> _chooseJoin() async {
    if (widget.controller.isSetupLocked) {
      await widget.controller.createGame(
        name: 'Joined Hide & Seek Game',
        size: widget.controller.activeGame.size,
      );
    }
    await widget.controller.updateLobbyConfig(enabled: true, isHost: false);
    widget.onExitHome?.call();
    if (!mounted) return;
    _joinCodeController.text = widget.controller.lobby.roomCode;
    setState(() => _step = StartFlowStep.lobbyJoin);
  }

  Future<void> _finishHostSetup() async {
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
    final res = await widget.controller
        .joinLobbyAndPullSetup(_joinCodeController.text);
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

  Future<void> _importSetupFromHome() async {
    final ok = await showImportGameDialog(
      context,
      widget.controller,
      preferSetupTemplate: true,
      preserveHostLobbyMode: true,
    );
    if (!ok || !mounted) return;
    if (widget.controller.phase == GamePhase.setup) {
      widget.onExitHome?.call();
      setState(() => _step = StartFlowStep.gameSetup);
    } else {
      widget.onExitHome?.call();
    }
  }

  List<Widget> _utilityActions(BuildContext context) => [
        if (widget.controller.isDebugModeEnabled)
          IconButton(
            tooltip: 'Debug Menu',
            onPressed: () => showDebugMenuSheet(context, widget.controller),
            icon: Badge(
              isLabelVisible: widget.controller.debugRevealHiderToSeeker ||
                  widget.controller.debugDisableQuestionWait ||
                  widget.controller.debugSkipHidingTimer ||
                  widget.controller.useMockGps,
              backgroundColor: Colors.amber.shade800,
              child: const Icon(Icons.bug_report),
            ),
          ),
        IconButton(
          tooltip: 'Import Game (.json)',
          onPressed: _importSetupFromHome,
          icon: const Icon(Icons.file_upload),
        ),
        IconButton(
          tooltip: 'Saved Games',
          onPressed: () => showGameManagerSheet(context, widget.controller),
          icon: const Icon(Icons.folder_open),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    switch (_step) {
      case StartFlowStep.lobbyRoleChoice:
        return _buildLobbyRoleChoice(context);
      case StartFlowStep.gameSetup:
        return GameSetupScreen(
          controller: widget.controller,
          mapBuilder: widget.mapBuilder,
          onBack: () => setState(() => _step = StartFlowStep.lobbyRoleChoice),
          onSetupFinished: _finishHostSetup,
        );
      case StartFlowStep.lobbyJoin:
        return _buildJoinLobbyPage(context);
      case StartFlowStep.lobbyRoom:
        return _buildLobbyRoomPage(context);
    }
  }

  Widget _buildLobbyRoleChoice(BuildContext context) {
    final theme = Theme.of(context);
    final activeGame = widget.controller.activeGame;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Jet Lag: Hide & Seek'),
        actions: _utilityActions(context),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(20),
            children: [
              const Icon(
                Icons.groups,
                size: 52,
                color: Color(0xFF0F766E),
              ),
              const SizedBox(height: 12),
              Text(
                'Host or Join a Lobby?',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                'Host sets up the game once and opens a room; other players join with the room code.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              if (widget.onResumeActiveGame != null) ...[
                _ModeChoiceCard(
                  icon: Icons.play_arrow,
                  title: 'Resume: ${activeGame.name}',
                  subtitle:
                      'Round ${activeGame.roundNumber} • ${activeGame.phase.label} • ${activeGame.size.label}',
                  color: theme.colorScheme.primary,
                  onTap: widget.onResumeActiveGame!,
                ),
                const SizedBox(height: 12),
              ],
              _ModeChoiceCard(
                icon: Icons.dns_outlined,
                title: 'Host Lobby',
                subtitle:
                    'Configure Game Setup once, then publish a room code for players to join.',
                color: const Color(0xFF0F766E),
                onTap: _chooseHost,
              ),
              const SizedBox(height: 12),
              _ModeChoiceCard(
                icon: Icons.login,
                title: 'Join Lobby',
                subtitle:
                    'Enter a host room code to pull their region, stations, and landmarks.',
                color: theme.colorScheme.secondary,
                onTap: _chooseJoin,
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: _importSetupFromHome,
                icon: const Icon(Icons.file_upload_outlined),
                label: const Text('Import Saved Setup (.json)'),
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
        final theme = Theme.of(context);
        final controller = widget.controller;
        return Scaffold(
          appBar: AppBar(
            leading: IconButton(
              tooltip: 'Back',
              onPressed: () =>
                  setState(() => _step = StartFlowStep.lobbyRoleChoice),
              icon: const Icon(Icons.arrow_back),
            ),
            title: const Text('Join Lobby'),
            actions: _utilityActions(context),
          ),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.all(20),
                children: [
                  Icon(
                    Icons.login,
                    size: 48,
                    color: theme.colorScheme.secondary,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Enter Host Room Code',
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Ask the host for the room code displayed in their lobby to pull the locked game setup.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 20),
                  TextField(
                    controller: _joinCodeController,
                    keyboardType: TextInputType.number,
                    maxLength: 4,
                    decoration: const InputDecoration(
                      labelText: '4-Digit Room Code',
                      hintText: 'e.g. 4821',
                      counterText: '',
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => _joinAndEnterLobby(),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed:
                        controller.isSyncingLobby ? null : _joinAndEnterLobby,
                    icon: controller.isSyncingLobby
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.download),
                    label: const Text('Join & Pull Setup'),
                  ),
                  if (controller.lobbySyncError != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      controller.lobbySyncError!,
                      style: TextStyle(
                        color: theme.colorScheme.error,
                        fontSize: 12,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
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
                Text(
                  isHost ? 'Lobby (Host)' : 'Lobby',
                  style: const TextStyle(fontSize: 18),
                ),
                Text(
                  'Round ${game.roundNumber} • ${game.name}',
                  style: Theme.of(context).textTheme.bodySmall,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
            actions: _utilityActions(context),
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.lock_outline,
                            size: 18,
                            color: Color(0xFF0F766E),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Locked Game Setup',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          if (lobby.roomCode.trim().isNotEmpty)
                            ActionChip(
                              avatar: const Icon(Icons.copy, size: 15),
                              label: Text(
                                lobby.roomCode,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              onPressed: () {
                                Clipboard.setData(
                                  ClipboardData(text: lobby.roomCode.trim()),
                                );
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      'Copied room code ${lobby.roomCode}.',
                                    ),
                                  ),
                                );
                              },
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${game.size.label} • ${analysis.totalAreaSqKm.toStringAsFixed(1)} km² • ${stations.length} stations • ${game.districts.length} districts',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              LobbyPanel(
                controller: widget.controller,
                showRoomCodeSection: isHost,
              ),
            ],
          ),
          bottomNavigationBar: SafeArea(
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                border: Border(
                  top: BorderSide(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    isHost
                        ? (widget.controller.canHostStartGame
                            ? 'Ready — ${game.effectiveHidingPeriodMinutes} min hiding timer starts first, then ${widget.controller.leadHider!.displayName} selects the Hiding Zone.'
                            : 'Assign at least 1 Hider above before starting the game.')
                        : 'Choose your name, team & GPS above — waiting for Host to start.',
                    style: Theme.of(context).textTheme.bodySmall,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  if (isHost)
                    FilledButton.icon(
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
                      label: const Text('Waiting for host to start game'),
                    ),
                ],
              ),
            ),
          ),
        );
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
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: color.withValues(alpha: 0.14),
                child: Icon(icon, color: color, size: 26),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
  }
}
