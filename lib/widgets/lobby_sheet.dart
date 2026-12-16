import 'package:material_ui/material_ui.dart';

import '../models/lobby_invite.dart';
import '../models/lobby_models.dart';
import '../state/game_controller.dart';
import 'lobby_invite_sheet.dart';

Future<void> showLobbySheet(BuildContext context, GameController controller) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) {
      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.88,
        minChildSize: 0.5,
        maxChildSize: 0.96,
        builder: (_, scrollController) {
          return ListenableBuilder(
            listenable: controller,
            builder: (context, _) {
              final mq = MediaQuery.of(context);
              final systemBottom =
                  mq.viewInsets.bottom > 0 ? 0.0 : mq.viewPadding.bottom;
              return ListView(
                controller: scrollController,
                padding: EdgeInsets.fromLTRB(
                  16,
                  12,
                  16,
                  mq.viewInsets.bottom + systemBottom + 24,
                ),
                children: [
                  Row(
                    children: [
                      const Icon(Icons.groups, color: Color(0xFF0F766E)),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Lobby',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  LobbyPanel(
                    controller: controller,
                    showPickOnMap: true,
                    onPickedMapTool: () => Navigator.of(ctx).pop(),
                  ),
                ],
              );
            },
          );
        },
      );
    },
  );
}

class LobbyPanel extends StatefulWidget {
  const LobbyPanel({
    super.key,
    required this.controller,
    this.showPickOnMap = false,
    this.onPickedMapTool,
    this.showRoomCodeSection = true,
  });

  final GameController controller;
  final bool showPickOnMap;
  final VoidCallback? onPickedMapTool;
  final bool showRoomCodeSection;

  @override
  State<LobbyPanel> createState() => _LobbyPanelState();
}

class _LobbyPanelState extends State<LobbyPanel> {
  late final TextEditingController _roomController;
  late final TextEditingController _nameController;

  @override
  void initState() {
    super.initState();
    final lobby = widget.controller.lobby;
    _roomController = TextEditingController(text: lobby.roomCode);
    _nameController = TextEditingController(text: lobby.playerName);
  }

  @override
  void didUpdateWidget(covariant LobbyPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final lobby = widget.controller.lobby;
    if (_roomController.text != lobby.roomCode &&
        !FocusScope.of(context).hasPrimaryFocus) {
      _roomController.text = lobby.roomCode;
    }
    if (_nameController.text != lobby.playerName &&
        !FocusScope.of(context).hasPrimaryFocus) {
      _nameController.text = lobby.playerName;
    }
  }

  @override
  void dispose() {
    _roomController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Colors.red.shade700 : null,
      ),
    );
  }

  Future<void> _joinFromInput(String raw) async {
    final controller = widget.controller;
    final parsed = LobbyInvite.tryParseString(raw);
    if (parsed != null && parsed.relayBaseUrl != null) {
      await controller.updateLobbyConfig(relayBaseUrl: parsed.relayBaseUrl);
    }
    final res = await controller.joinLobbyAndPullSetup(parsed?.roomCode ?? raw);
    if (res.isSuccess) {
      _roomController.text = controller.lobby.roomCode;
    }
    _showSnack(
      res.isSuccess
          ? 'Joined room ${controller.lobby.roomCode}!'
          : (res.errorMessage ?? 'Join failed'),
      isError: !res.isSuccess,
    );
  }

  Future<void> _toggleMyGps(bool enabled, PlayerRole team) async {
    final controller = widget.controller;
    await controller.setGpsSharingEnabled(enabled);
    if (!enabled) {
      _showSnack('GPS sharing turned off.');
      return;
    }
    if (controller.currentLocation == null) {
      final reason = controller.locationError ??
          'No device GPS fix available — enable location permissions or use Debug Mock GPS.';
      await controller.setGpsSharingEnabled(false);
      _showSnack(reason, isError: true);
      return;
    }
    _showSnack('GPS enabled for ${team.label} team.');
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final lobby = controller.lobby;
    final role = controller.activeGame.role;
    final myTeamGps = role == PlayerRole.seeker
        ? lobby.seekerGroupGps
        : lobby.hiderGroupGps;
    final isHostMode = lobby.isHost;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.showRoomCodeSection) ...[
              if (isHostMode) ...[
                Text(
                  'Game setup is published automatically. Share this room code (or the QR code) or change it anytime.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _roomController,
                        keyboardType: TextInputType.visiblePassword,
                        textCapitalization: TextCapitalization.characters,
                        autocorrect: false,
                        enableSuggestions: false,
                        maxLength: 14,
                        decoration: const InputDecoration(
                          labelText: 'Room Code',
                          hintText: 'e.g. K7M2QX9TPA',
                          counterText: '',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        onSubmitted: (val) async {
                          final res =
                              await controller.changeHostRoomCode(val);
                          _roomController.text = controller.lobby.roomCode;
                          _showSnack(
                            res.isSuccess
                                ? 'Room code updated to ${controller.lobby.roomCode}.'
                                : (res.errorMessage ??
                                    'Could not update room code'),
                            isError: !res.isSuccess,
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: 'Show Invite QR Code',
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints.tightFor(
                        width: 36,
                        height: 36,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: lobby.roomCode.trim().isEmpty
                          ? null
                          : () => showLobbyInviteSheet(context, controller),
                      icon: const Icon(Icons.qr_code_2, size: 22),
                    ),
                    IconButton(
                      tooltip: 'Generate New Room Code',
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints.tightFor(
                        width: 36,
                        height: 36,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: controller.isSyncingLobby
                          ? null
                          : () async {
                              final res =
                                  await controller.changeHostRoomCode('');
                              _roomController.text = controller.lobby.roomCode;
                              _showSnack(
                                res.isSuccess
                                    ? 'New room code: ${controller.lobby.roomCode}.'
                                    : (res.errorMessage ??
                                        'Could not update room code'),
                                isError: !res.isSuccess,
                              );
                            },
                      icon: const Icon(Icons.refresh, size: 20),
                    ),
                  ],
                ),
              ] else ...[
                Text(
                  'Connected room code. Enter another code to switch rooms.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _roomController,
                        keyboardType: TextInputType.visiblePassword,
                        textCapitalization: TextCapitalization.characters,
                        autocorrect: false,
                        enableSuggestions: false,
                        maxLength: 160,
                        decoration: const InputDecoration(
                          labelText: 'Room Code',
                          hintText: 'e.g. K7M2QX9TPA',
                          counterText: '',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        onSubmitted: _joinFromInput,
                      ),
                    ),
                    const SizedBox(width: 6),
                    FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                      ),
                      onPressed: controller.isSyncingLobby
                          ? null
                          : () => _joinFromInput(_roomController.text),
                      icon: const Icon(Icons.login, size: 16),
                      label: const Text('Join', maxLines: 1, softWrap: false),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: 'Show Invite QR Code',
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints.tightFor(
                        width: 36,
                        height: 36,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: lobby.roomCode.trim().isEmpty
                          ? null
                          : () => showLobbyInviteSheet(context, controller),
                      icon: const Icon(Icons.qr_code_2, size: 22),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
            ],
            TextField(
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: 'Your Player Name',
                  hintText: 'e.g. Alex',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (val) =>
                    controller.updateLobbyConfig(playerName: val),
                onSubmitted: (val) async {
                  await controller.updateLobbyConfig(playerName: val.trim());
                  await controller.publishLobbyPresence();
                },
              ),
              const SizedBox(height: 12),
              LobbyTeamRosterSection(
                controller: controller,
                allowRoleSwitch: !controller.isTeamsLocked,
              ),
              if (isHostMode) ...[
                const SizedBox(height: 6),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('Debug Mode'),
                  subtitle: const Text(
                    'Host only — enables Debug Menu options for all players in this lobby.',
                  ),
                  value: lobby.debugModeEnabled,
                  onChanged: (val) => controller.setLobbyDebugMode(val),
                ),
              ],
              if (controller.lobbySyncError != null) ...[
                const SizedBox(height: 8),
                Text(
                  controller.lobbySyncError!,
                  style: TextStyle(color: Colors.red.shade700, fontSize: 12),
                ),
              ],
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Theme.of(context)
                      .colorScheme
                      .surfaceContainerHighest
                      .withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      myTeamGps != null
                          ? Icons.gps_fixed
                          : Icons.gps_not_fixed,
                      color: myTeamGps != null
                          ? Colors.teal.shade700
                          : Theme.of(context).colorScheme.outline,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            controller.gpsSharingEnabled
                                ? 'GPS On'
                                : (myTeamGps != null ? 'GPS Paused' : 'GPS Off'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                          Text(
                            myTeamGps != null
                                ? '${myTeamGps.location.latitude.toStringAsFixed(5)}, ${myTeamGps.location.longitude.toStringAsFixed(5)}'
                                : 'Share your location with the ${role.label} team.',
                            maxLines: myTeamGps != null ? 1 : 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (controller.isLocating)
                      const Padding(
                        padding: EdgeInsets.only(right: 8),
                        child: SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    Switch(
                      value: controller.gpsSharingEnabled,
                      onChanged: controller.isLocating
                          ? null
                          : (v) => _toggleMyGps(v, role),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Lists all lobby players grouped into Hiders and Seekers teams.
class LobbyTeamRosterSection extends StatelessWidget {
  const LobbyTeamRosterSection({
    super.key,
    required this.controller,
    this.allowRoleSwitch = true,
  });

  final GameController controller;
  final bool allowRoleSwitch;

  @override
  Widget build(BuildContext context) {
    final hiders = controller.hiderPlayers;
    final seekers = controller.seekerPlayers;
    final myRole = controller.activeGame.role;
    final myId = controller.localPlayerId;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Teams (${hiders.length + seekers.length} players)',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
            ),
            if (!allowRoleSwitch)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.lock_outline,
                    size: 14,
                    color: Theme.of(context).colorScheme.outline,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    'Teams locked',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
          ],
        ),
        const SizedBox(height: 8),
        _TeamRosterBox(
          title: 'Hider Team',
          color: Colors.green.shade700,
          players: hiders,
          localPlayerId: myId,
          isMyTeam: myRole == PlayerRole.hider,
          highlightLeadHider: true,
          onJoinTeam: allowRoleSwitch
              ? () => controller.setRole(PlayerRole.hider)
              : null,
          joinLabel: 'Join Hiders',
        ),
        const SizedBox(height: 8),
        _TeamRosterBox(
          title: 'Seeker Team',
          color: Colors.blue.shade800,
          players: seekers,
          localPlayerId: myId,
          isMyTeam: myRole == PlayerRole.seeker,
          highlightLeadHider: false,
          onJoinTeam: allowRoleSwitch
              ? () => controller.setRole(PlayerRole.seeker)
              : null,
          joinLabel: 'Join Seekers',
        ),
      ],
    );
  }
}

class _TeamRosterBox extends StatelessWidget {
  const _TeamRosterBox({
    required this.title,
    required this.color,
    required this.players,
    required this.localPlayerId,
    required this.isMyTeam,
    required this.highlightLeadHider,
    required this.joinLabel,
    this.onJoinTeam,
  });

  final String title;
  final Color color;
  final List<LobbyPlayer> players;
  final String localPlayerId;
  final bool isMyTeam;
  final bool highlightLeadHider;
  final String joinLabel;
  final VoidCallback? onJoinTeam;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isMyTeam ? 0.10 : 0.04),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: color.withValues(alpha: isMyTeam ? 0.6 : 0.25),
          width: isMyTeam ? 1.6 : 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '$title (${players.length})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    color: color,
                  ),
                ),
              ),
              if (isMyTeam)
                Chip(
                  avatar: Icon(Icons.check, size: 14, color: color),
                  label: Text(
                    'Your Team',
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: color,
                    ),
                  ),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  backgroundColor: color.withValues(alpha: 0.12),
                  side: BorderSide(color: color.withValues(alpha: 0.35)),
                )
              else if (onJoinTeam != null)
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    minimumSize: const Size(0, 30),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: onJoinTeam,
                  child: Text(
                    joinLabel,
                    maxLines: 1,
                    softWrap: false,
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          if (players.isEmpty)
            Text(
              'No players yet',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontStyle: FontStyle.italic,
                  ),
            )
          else
            for (var i = 0; i < players.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Icon(
                      players[i].hasGps
                          ? Icons.gps_fixed
                          : Icons.gps_not_fixed,
                      size: 14,
                      color: players[i].hasGps
                          ? color
                          : Theme.of(context).colorScheme.outline,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        players[i].id == localPlayerId
                            ? '${players[i].displayName} (You)'
                            : players[i].displayName,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: players[i].id == localPlayerId
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (players[i].isHost) ...[
                      const SizedBox(width: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.teal.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          'Host',
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                    if (highlightLeadHider && i == 0) ...[
                      const SizedBox(width: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.amber.withValues(alpha: 0.22),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          'Zone Picker',
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

/// Displays a team's shared group GPS status, role selector, and update actions.
class LobbyGroupGpsTile extends StatelessWidget {
  const LobbyGroupGpsTile({
    super.key,
    required this.title,
    required this.color,
    required this.reading,
    required this.hideCoordinates,
    required this.isMyRole,
    required this.showUseMock,
    required this.showPickOnMap,
    required this.onSelectRole,
    required this.onUseMyGps,
    required this.onUseMockGps,
    required this.onPickOnMap,
  });

  final String title;
  final Color color;
  final GroupGpsReading? reading;
  final bool hideCoordinates;
  final bool isMyRole;
  final bool showUseMock;
  final bool showPickOnMap;
  final VoidCallback? onSelectRole;
  final VoidCallback onUseMyGps;
  final VoidCallback onUseMockGps;
  final VoidCallback onPickOnMap;

  @override
  Widget build(BuildContext context) {
    final loc = reading?.location;
    final subtitle = loc == null
        ? 'No GPS fix yet'
        : hideCoordinates
        ? 'Hidden from Seekers'
        : '${loc.latitude.toStringAsFixed(5)}, ${loc.longitude.toStringAsFixed(5)}'
            '${reading!.updatedBy.isNotEmpty ? ' · ${reading!.updatedBy}' : ''}';

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isMyRole ? 0.11 : 0.05),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: color.withValues(alpha: isMyRole ? 0.65 : 0.25),
          width: isMyRole ? 1.8 : 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                loc != null ? Icons.gps_fixed : Icons.gps_not_fixed,
                color: color,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                        color: color,
                      ),
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11),
                    ),
                  ],
                ),
              ),
              if (isMyRole)
                Chip(
                  avatar: Icon(Icons.check, size: 14, color: color),
                  label: Text(
                    'Your Role',
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: color,
                    ),
                  ),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  backgroundColor: color.withValues(alpha: 0.12),
                  side: BorderSide(color: color.withValues(alpha: 0.35)),
                )
              else if (onSelectRole != null)
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    minimumSize: const Size(0, 30),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: onSelectRole,
                  child: const Text(
                    'Select Role',
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(fontSize: 11),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 4,
            children: [
              if (showUseMock)
                TextButton.icon(
                  onPressed: onUseMockGps,
                  icon: const Icon(Icons.bug_report, size: 14),
                  label: const Text('Use Mock'),
                ),
              if (showPickOnMap)
                TextButton.icon(
                  onPressed: onPickOnMap,
                  icon: const Icon(Icons.place, size: 14),
                  label: const Text('Pick Map'),
                ),
              TextButton(
                onPressed: onUseMyGps,
                child: const Text('GPS'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
