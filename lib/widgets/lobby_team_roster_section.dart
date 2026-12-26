import 'package:material_ui/material_ui.dart';

import '../models/lobby_models.dart';
import '../state/game_controller.dart';
import 'ui_kit.dart';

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

    return LayoutBuilder(
      builder: (context, constraints) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final hiderBox = _TeamRosterBox(
          title: 'Hider Team',
          color: teamRoleColor(PlayerRole.hider, isDark: isDark),
          players: hiders,
          localPlayerId: myId,
          isMyTeam: myRole == PlayerRole.hider,
          highlightLeadHider: true,
          onJoinTeam: allowRoleSwitch
              ? () => controller.setRole(PlayerRole.hider)
              : null,
          joinLabel: 'Join Hiders',
        );
        final seekerBox = _TeamRosterBox(
          title: 'Seeker Team',
          color: teamRoleColor(PlayerRole.seeker, isDark: isDark),
          players: seekers,
          localPlayerId: myId,
          isMyTeam: myRole == PlayerRole.seeker,
          highlightLeadHider: false,
          onJoinTeam: allowRoleSwitch
              ? () => controller.setRole(PlayerRole.seeker)
              : null,
          joinLabel: 'Join Seekers',
        );
        if (constraints.maxWidth >= 300) {
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: hiderBox),
                const SizedBox(width: 8),
                Expanded(child: seekerBox),
              ],
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            hiderBox,
            const SizedBox(height: 8),
            seekerBox,
          ],
        );
      },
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isDark
            ? Color.alphaBlend(
                color.withValues(alpha: isMyTeam ? 0.14 : 0.05),
                JetLagPalette.navyDeep,
              )
            : color.withValues(alpha: isMyTeam ? 0.10 : 0.04),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: color.withValues(alpha: isMyTeam ? 0.7 : 0.28),
          width: isMyTeam ? 1.5 : 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: color,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '$title (${players.length})',
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 12.5,
                      color: color,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          if (isMyTeam)
            SizedBox(
              height: 30,
              child: Container(
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: isDark ? 0.18 : 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: color.withValues(alpha: 0.55)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.check, size: 13, color: color),
                    const SizedBox(width: 4),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'Your Team',
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: color,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            )
          else if (onJoinTeam != null)
            SizedBox(
              height: 30,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: color,
                  side: BorderSide(color: color.withValues(alpha: 0.55)),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  minimumSize: const Size(0, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: onJoinTeam,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    joinLabel,
                    maxLines: 1,
                    softWrap: false,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
          const DashedTicketDivider(height: 14),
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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Icon(
                          players[i].hasGps
                              ? Icons.gps_fixed
                              : Icons.gps_not_fixed,
                          size: 13,
                          color: players[i].hasGps
                              ? color
                              : Theme.of(context).colorScheme.outline,
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            players[i].id == localPlayerId
                                ? '${players[i].displayName} (You)'
                                : players[i].displayName,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: players[i].id == localPlayerId
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    if (players[i].isHost || (highlightLeadHider && i == 0)) ...[
                      const SizedBox(height: 3),
                      Padding(
                        padding: const EdgeInsets.only(left: 18),
                        child: Wrap(
                          spacing: 4,
                          runSpacing: 3,
                          children: [
                            if (players[i].isHost)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.teal.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: const Text(
                                  'Host',
                                  maxLines: 1,
                                  softWrap: false,
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            if (highlightLeadHider && i == 0)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.amber.withValues(alpha: 0.22),
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: const Text(
                                  'Zone Picker',
                                  maxLines: 1,
                                  softWrap: false,
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                          ],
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
