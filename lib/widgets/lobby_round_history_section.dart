import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../state/game_controller.dart';
import 'ui_kit.dart';

/// Lists completed rounds ranked from longest hiding time to shortest, plus
/// the currently active round if running.
class LobbyRoundHistorySection extends StatelessWidget {
  const LobbyRoundHistorySection({
    super.key,
    required this.controller,
  });

  final GameController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller.clockTickListenable,
      builder: (context, _) => _buildLeaderboard(context),
    );
  }

  Widget _buildLeaderboard(BuildContext context) {
    final theme = Theme.of(context);
    final isDark =
        theme.brightness == Brightness.dark || isJetLagHudTheme(theme);
    final colorScheme = theme.colorScheme;
    final game = controller.activeGame;
    final isLiveRound = (game.phase == GamePhase.selectingZone ||
            game.phase == GamePhase.playing) &&
        controller.isRoundTimerRunning;
    final rankedEntries = <({
      int roundNumber,
      List<String> hiderTeamNames,
      int durationSeconds,
      bool isLive,
    })>[
      for (final r in controller.roundHistory)
        (
          roundNumber: r.roundNumber,
          hiderTeamNames: r.hiderTeamNames,
          durationSeconds: r.durationSeconds,
          isLive: false,
        ),
      if (isLiveRound)
        (
          roundNumber: game.roundNumber,
          hiderTeamNames:
              controller.lobby.hiderPlayers.map((p) => p.displayName).toList(),
          durationSeconds: controller.effectiveRunElapsedSeconds,
          isLive: true,
        ),
    ]..sort((a, b) {
        final byDuration = b.durationSeconds.compareTo(a.durationSeconds);
        return byDuration != 0
            ? byDuration
            : a.roundNumber.compareTo(b.roundNumber);
      });
    final totalRoundsCount = rankedEntries.length;
    final accentColor =
        isDark ? JetLagPalette.activeOrange : colorScheme.primary;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.20)
        : colorScheme.outlineVariant;
    final fillColor = isDark
        ? jetLagLightBlueTagColor.withValues(alpha: 0.45)
        : colorScheme.surfaceContainerHighest.withValues(alpha: 0.55);

    var currentRank = 1;

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: fillColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.emoji_events_outlined, size: 15, color: accentColor),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Leaderboard',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                    color: isDark ? Colors.white : colorScheme.onSurface,
                  ),
                ),
              ),
              if (totalRoundsCount > 0)
                Text(
                  '$totalRoundsCount ${totalRoundsCount == 1 ? 'round' : 'rounds'}',
                  style: TextStyle(
                    fontSize: 11,
                    color: isDark
                        ? Colors.white70
                        : colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (rankedEntries.isEmpty)
            Text(
              'No completed rounds yet.',
              style: TextStyle(
                fontSize: 12,
                color: isDark ? Colors.white70 : colorScheme.onSurfaceVariant,
              ),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: SingleChildScrollView(
                primary: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < rankedEntries.length; i++) ...[
                      _RoundHistoryRow(
                        rank: i == 0 ||
                                rankedEntries[i].durationSeconds !=
                                    rankedEntries[i - 1].durationSeconds
                            ? (currentRank = i + 1)
                            : currentRank,
                        roundNumber: rankedEntries[i].roundNumber,
                        hiderNames: rankedEntries[i].hiderTeamNames,
                        durationText: JetLagGame.formatRoundDuration(
                          rankedEntries[i].durationSeconds,
                        ),
                        isDark: isDark,
                        accentColor: accentColor,
                        isLive: rankedEntries[i].isLive,
                      ),
                      if (i < rankedEntries.length - 1)
                        const SizedBox(height: 4),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _RoundHistoryRow extends StatelessWidget {
  const _RoundHistoryRow({
    required this.rank,
    required this.roundNumber,
    required this.hiderNames,
    required this.durationText,
    required this.isDark,
    required this.accentColor,
    this.isLive = false,
  });

  final int rank;
  final int roundNumber;
  final List<String> hiderNames;
  final String durationText;
  final bool isDark;
  final Color accentColor;
  final bool isLive;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final teamText =
        hiderNames.isEmpty ? 'No players listed' : hiderNames.join(', ');
    final secondaryColor =
        isDark ? Colors.white70 : colorScheme.onSurfaceVariant;
    final primaryColor = isDark ? Colors.white : colorScheme.onSurface;
    final isFirst = rank == 1;

    final (icon: icon, color: rankColor, badge: badgeLabel) = rankMedalInfo(
      rank,
      isDark: isDark,
      fallbackColor: secondaryColor,
    );
    final timeColor = isLive
        ? accentColor
        : (isFirst ? rankColor : primaryColor);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: isFirst ? rankColor.withValues(alpha: 0.12) : null,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isFirst
              ? rankColor.withValues(alpha: 0.35)
              : Colors.transparent,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 54,
            child: Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 16, color: rankColor),
                    const SizedBox(width: 4),
                    Text(
                      badgeLabel,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 11,
                        color: rankColor,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        'Round $roundNumber',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                          color: isLive ? accentColor : primaryColor,
                        ),
                      ),
                    ),
                    if (isLive) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: accentColor.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(
                            color: accentColor.withValues(alpha: 0.55),
                          ),
                        ),
                        child: Text(
                          'LIVE',
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w800,
                            color: accentColor,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 1),
                Text(
                  teamText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: secondaryColor,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Icon(Icons.timer_outlined, size: 13, color: timeColor),
          const SizedBox(width: 4),
          Text(
            durationText,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 12,
              color: timeColor,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
