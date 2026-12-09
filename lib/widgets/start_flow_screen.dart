import 'package:material_ui/material_ui.dart';

import '../state/game_controller.dart';
import 'debug_menu_sheet.dart';
import 'game_manager_sheet.dart';
import 'game_setup_screen.dart';
import 'game_transfer_dialogs.dart';
import 'lobby_sheet.dart';
import 'map_tracker_tab.dart';

enum StartFlowStep {
  modeSelect,
  lobbyRoleChoice,
  lobbyHostSetup,
  lobbyJoinSetup,
  gameSetup,
}

/// Ordered pre-map onboarding flow:
/// 1) Solo vs Lobby
/// 2) Host vs Join (when Lobby is chosen)
/// 3) Lobby Setup (Host) or Join Lobby (Guest)
/// 4) Game Setup (accessible from Solo or Host Lobby Setup)
class StartFlowScreen extends StatefulWidget {
  const StartFlowScreen({
    super.key,
    required this.controller,
    this.mapBuilder,
    this.initialStep = StartFlowStep.modeSelect,
  });

  final GameController controller;
  final MapCanvasBuilder? mapBuilder;
  final StartFlowStep initialStep;

  @override
  State<StartFlowScreen> createState() => _StartFlowScreenState();
}

class _StartFlowScreenState extends State<StartFlowScreen> {
  late StartFlowStep _step;
  StartFlowStep _gameSetupReturnStep = StartFlowStep.modeSelect;

  @override
  void initState() {
    super.initState();
    _step = widget.initialStep;
  }

  @override
  void didUpdateWidget(covariant StartFlowScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialStep != oldWidget.initialStep) {
      _step = widget.initialStep;
    }
  }

  Future<void> _chooseSolo() async {
    await widget.controller.updateLobbyConfig(enabled: false);
    if (!mounted) return;
    setState(() {
      _gameSetupReturnStep = StartFlowStep.modeSelect;
      _step = StartFlowStep.gameSetup;
    });
  }

  void _chooseLobby() {
    setState(() => _step = StartFlowStep.lobbyRoleChoice);
  }

  Future<void> _chooseHost() async {
    await widget.controller.updateLobbyConfig(enabled: true, isHost: true);
    if (!mounted) return;
    setState(() => _step = StartFlowStep.lobbyHostSetup);
  }

  Future<void> _chooseJoin() async {
    await widget.controller.updateLobbyConfig(enabled: true, isHost: false);
    if (!mounted) return;
    setState(() => _step = StartFlowStep.lobbyJoinSetup);
  }

  void _enterGameSetup({required StartFlowStep returnTo}) {
    setState(() {
      _gameSetupReturnStep = returnTo;
      _step = StartFlowStep.gameSetup;
    });
  }

  List<Widget> _utilityActions(BuildContext context) => [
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
          tooltip: 'Import Game (.json)',
          onPressed: () => showImportGameDialog(context, widget.controller),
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
      case StartFlowStep.modeSelect:
        return _buildModeSelect(context);
      case StartFlowStep.lobbyRoleChoice:
        return _buildLobbyRoleChoice(context);
      case StartFlowStep.lobbyHostSetup:
        return _buildLobbySetupPage(context, isHost: true);
      case StartFlowStep.lobbyJoinSetup:
        return _buildLobbySetupPage(context, isHost: false);
      case StartFlowStep.gameSetup:
        return GameSetupScreen(
          controller: widget.controller,
          mapBuilder: widget.mapBuilder,
          onBack: widget.initialStep == StartFlowStep.gameSetup
              ? () => widget.controller.completeSetup()
              : () => setState(() => _step = _gameSetupReturnStep),
        );
    }
  }

  Widget _buildModeSelect(BuildContext context) {
    final theme = Theme.of(context);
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
              Icon(
                Icons.explore,
                size: 52,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(height: 12),
              Text(
                'Choose Play Mode',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                'Play solo on one device or connect multiple devices in a lobby.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              _ModeChoiceCard(
                icon: Icons.person,
                title: 'Solo',
                subtitle:
                    'Play locally on this device and configure your game setup.',
                color: theme.colorScheme.primary,
                onTap: _chooseSolo,
              ),
              const SizedBox(height: 12),
              _ModeChoiceCard(
                icon: Icons.groups,
                title: 'Lobby',
                subtitle:
                    'Host a room or join a host to share setup & team GPS.',
                color: const Color(0xFF0F766E),
                onTap: _chooseLobby,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLobbyRoleChoice(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          onPressed: () => setState(() => _step = StartFlowStep.modeSelect),
          icon: const Icon(Icons.arrow_back),
        ),
        title: const Text('Multiplayer Lobby'),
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
                Icons.groups,
                size: 52,
                color: const Color(0xFF0F766E),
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
                'One device hosts and configures the game; other devices join with the room code.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              _ModeChoiceCard(
                icon: Icons.dns_outlined,
                title: 'Host Lobby',
                subtitle:
                    'Open Lobby Setup, publish a room code, and configure Game Setup.',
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
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLobbySetupPage(BuildContext context, {required bool isHost}) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final game = widget.controller.activeGame;
        final analysis = widget.controller.analysis;
        final hasArea = game.hasGameArea;
        final stations = game.activeStations;

        return Scaffold(
          appBar: AppBar(
            leading: IconButton(
              tooltip: 'Back',
              onPressed: () =>
                  setState(() => _step = StartFlowStep.lobbyRoleChoice),
              icon: const Icon(Icons.arrow_back),
            ),
            title: Text(isHost ? 'Lobby Setup' : 'Join Lobby'),
            actions: _utilityActions(context),
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              LobbyPanel(
                controller: widget.controller,
                showEnableSwitch: false,
                showHostJoinToggle: false,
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
                    hasArea
                        ? 'Game Setup ready: ${analysis.totalAreaSqKm.toStringAsFixed(1)} km² • ${stations.length} stations'
                        : isHost
                            ? 'Next: enter Game Setup to pick region & stations.'
                            : 'Enter the host room code above to pull Game Setup.',
                    style: Theme.of(context).textTheme.bodySmall,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  if (isHost) ...[
                    FilledButton.icon(
                      onPressed: () => _enterGameSetup(
                        returnTo: StartFlowStep.lobbyHostSetup,
                      ),
                      icon: const Icon(Icons.tune),
                      label: const Text('Enter Game Setup'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: widget.controller.completeSetup,
                      icon: const Icon(Icons.map),
                      label: const Text('Go To Map'),
                    ),
                  ] else ...[
                    FilledButton.icon(
                      onPressed: widget.controller.completeSetup,
                      icon: const Icon(Icons.map),
                      label: const Text('Go To Map'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () => _enterGameSetup(
                        returnTo: StartFlowStep.lobbyJoinSetup,
                      ),
                      icon: const Icon(Icons.tune),
                      label: const Text('View / Edit Game Setup'),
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
