import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../models/game_models.dart';
import '../state/game_controller.dart';
import 'ui_kit.dart';

/// Full-screen post-game podium ("Siegertreppchen") displaying the top 3 hiding
/// runs once the Host ends the game.
class GamePodiumScreen extends StatefulWidget {
  const GamePodiumScreen({
    super.key,
    required this.controller,
    required this.onReturnToMainMenu,
  });

  final GameController controller;
  final Future<void> Function() onReturnToMainMenu;

  @override
  State<GamePodiumScreen> createState() => _GamePodiumScreenState();
}

class _GamePodiumScreenState extends State<GamePodiumScreen> {
  bool _isExiting = false;

  Future<void> _handleExit() async {
    if (_isExiting) return;
    setState(() => _isExiting = true);
    await widget.onReturnToMainMenu();
    if (mounted) {
      setState(() => _isExiting = false);
    }
  }

  String _formatStandingsText(JetLagGame game, List<RoundRecord> sorted) {
    final buf = StringBuffer()
      ..writeln('Jet Lag: Hide & Seek — ${game.name}')
      ..writeln('Final Standings:');
    for (var i = 0; i < sorted.length; i++) {
      final r = sorted[i];
      final team =
          r.hiderTeamNames.isEmpty ? 'Hiders' : r.hiderTeamNames.join(', ');
      final dur = JetLagGame.formatRoundDuration(
        r.durationSeconds,
        alwaysIncludeHours: true,
      );
      buf.writeln('#${i + 1} Round ${r.roundNumber} ($team): $dur');
    }
    return buf.toString().trim();
  }

  Future<void> _shareStandings(JetLagGame game, List<RoundRecord> sorted) async {
    final text = _formatStandingsText(game, sorted);
    appHapticSelection();
    try {
      await SharePlus.instance.share(
        ShareParams(
          text: text,
          subject: '${game.name} — Final Standings',
        ),
      );
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: text));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Final standings copied to clipboard.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final game = widget.controller.activeGame;
        final isJetLag = widget.controller.themeMode == AppThemeMode.jetLag;

        Widget buildBody(BuildContext pageCtx) {
          final theme = Theme.of(pageCtx);
          final isDark = theme.brightness == Brightness.dark ||
              isJetLagHudTheme(theme);
          final accentColor = isDark
              ? JetLagPalette.activeOrange
              : theme.colorScheme.primary;
          final fgColor = isDark ? Colors.white : theme.colorScheme.onSurface;
          final subtleColor = isDark
              ? Colors.white70
              : theme.colorScheme.onSurfaceVariant;
          final cardBg = isJetLag
              ? jetLagNavyColor
              : (isDark
                  ? theme.colorScheme.surfaceContainerLow
                  : theme.colorScheme.surface);
          final borderCol = isDark
              ? Colors.white.withValues(alpha: 0.16)
              : theme.colorScheme.outlineVariant;

          final sorted = List<RoundRecord>.from(widget.controller.roundHistory)
            ..sort((a, b) {
              final byDur = b.durationSeconds.compareTo(a.durationSeconds);
              return byDur != 0
                  ? byDur
                  : a.roundNumber.compareTo(b.roundNumber);
            });

          final ranked = <({int rank, RoundRecord record})>[];
          var currentRank = 1;
          for (var i = 0; i < sorted.length; i++) {
            if (i > 0 &&
                sorted[i].durationSeconds != sorted[i - 1].durationSeconds) {
              currentRank = i + 1;
            }
            ranked.add((rank: currentRank, record: sorted[i]));
          }

          final first = ranked.isNotEmpty ? ranked[0] : null;
          final second = ranked.length > 1 ? ranked[1] : null;
          final third = ranked.length > 2 ? ranked[2] : null;
          final rest = ranked.length > 3 ? ranked.skip(3).toList() : const [];

          return Scaffold(
            body: TransitGridBackdrop(
              accentColor: JetLagPalette.gold,
              child: SafeArea(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
                      children: [
                        Center(
                          child: Container(
                            width: 78,
                            height: 78,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: isDark
                                  ? RadialGradient(
                                      colors: [
                                        JetLagPalette.gold
                                            .withValues(alpha: 0.28),
                                        JetLagPalette.navy,
                                      ],
                                    )
                                  : null,
                              color: isDark
                                  ? null
                                  : accentColor.withValues(alpha: 0.16),
                              border: Border.all(
                                color: (isDark
                                        ? JetLagPalette.gold
                                        : Colors.amber.shade700)
                                    .withValues(alpha: 0.72),
                                width: 2,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: (isDark
                                          ? JetLagPalette.gold
                                          : Colors.amber.shade700)
                                      .withValues(alpha: 0.30),
                                  blurRadius: 26,
                                  spreadRadius: 3,
                                ),
                              ],
                            ),
                            child: Icon(
                              Icons.emoji_events_rounded,
                              size: 40,
                              color: isDark
                                  ? JetLagPalette.gold
                                  : Colors.amber.shade800,
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Center(
                          child: StatusPillBadge(
                            label: 'FINAL STANDINGS',
                            color: isDark
                                ? JetLagPalette.gold
                                : Colors.amber.shade900,
                            icon: Icons.star_rounded,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Game Over',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.headlineMedium?.copyWith(
                            fontWeight: FontWeight.w900,
                            letterSpacing: -0.4,
                            color: fgColor,
                          ),
                        ),
                      const SizedBox(height: 4),
                      Text(
                        '${game.name} • Top ${sorted.length >= 3 ? 3 : sorted.length} ${sorted.length == 1 ? 'Run' : 'Runs'}',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: subtleColor,
                        ),
                      ),
                      const SizedBox(height: 22),
                      Container(
                        padding: const EdgeInsets.fromLTRB(12, 20, 12, 16),
                        decoration: BoxDecoration(
                          color: cardBg,
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(color: borderCol, width: 1.2),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(
                                alpha: isDark ? 0.26 : 0.07,
                              ),
                              blurRadius: 18,
                              offset: const Offset(0, 8),
                            ),
                          ],
                        ),
                        child: sorted.isEmpty
                            ? Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 28,
                                  horizontal: 12,
                                ),
                                child: Column(
                                  children: [
                                    Icon(
                                      Icons.flag_outlined,
                                      size: 36,
                                      color: subtleColor,
                                    ),
                                    const SizedBox(height: 10),
                                    Text(
                                      'No completed hiding runs recorded.',
                                      textAlign: TextAlign.center,
                                      style: theme.textTheme.titleSmall
                                          ?.copyWith(
                                        fontWeight: FontWeight.w700,
                                        color: fgColor,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'Finish at least one round to rank teams on the podium.',
                                      textAlign: TextAlign.center,
                                      style:
                                          theme.textTheme.bodySmall?.copyWith(
                                        color: subtleColor,
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            : Column(
                                children: [
                                  // Classic 2nd | 1st | 3rd Siegertreppchen steps
                                  Row(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Expanded(
                                        child: _PodiumColumn(
                                          slotRank: 2,
                                          entry: second,
                                          pedestalHeight: 106,
                                          isDark: isDark,
                                          isJetLag: isJetLag,
                                          fgColor: fgColor,
                                          subtleColor: subtleColor,
                                          accentColor: accentColor,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: _PodiumColumn(
                                          slotRank: 1,
                                          entry: first,
                                          pedestalHeight: 146,
                                          isDark: isDark,
                                          isJetLag: isJetLag,
                                          fgColor: fgColor,
                                          subtleColor: subtleColor,
                                          accentColor: accentColor,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: _PodiumColumn(
                                          slotRank: 3,
                                          entry: third,
                                          pedestalHeight: 82,
                                          isDark: isDark,
                                          isJetLag: isJetLag,
                                          fgColor: fgColor,
                                          subtleColor: subtleColor,
                                          accentColor: accentColor,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                      ),
                      if (rest.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: cardBg,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: borderCol),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Other Runs',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                  color: subtleColor,
                                ),
                              ),
                              const SizedBox(height: 8),
                              for (var i = 0; i < rest.length; i++) ...[
                                _OtherRunRow(
                                  rank: rest[i].rank,
                                  record: rest[i].record,
                                  fgColor: fgColor,
                                  subtleColor: subtleColor,
                                ),
                                if (i < rest.length - 1)
                                  Divider(
                                    height: 12,
                                    color: borderCol.withValues(alpha: 0.6),
                                  ),
                              ],
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 24),
                      Row(
                        children: [
                          if (sorted.isNotEmpty) ...[
                            Expanded(
                              child: OutlinedButton.icon(
                                key: const Key('podium_share_results_btn'),
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 14,
                                    horizontal: 10,
                                  ),
                                  foregroundColor: isJetLag
                                      ? Colors.white
                                      : theme.colorScheme.primary,
                                  side: BorderSide(
                                    color: isJetLag
                                        ? JetLagPalette.borderStrong
                                        : theme.colorScheme.outline,
                                  ),
                                ),
                                onPressed: () => _shareStandings(game, sorted),
                                icon: const Icon(Icons.share, size: 18),
                                label: const FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    'Share',
                                    maxLines: 1,
                                    softWrap: false,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                          ],
                          Expanded(
                            child: FilledButton.icon(
                              style: FilledButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 14,
                                  horizontal: 10,
                                ),
                              ),
                              onPressed: _isExiting ? null : _handleExit,
                              icon: _isExiting
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.home_outlined),
                              label: const FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  'Main Menu',
                                  maxLines: 1,
                                  softWrap: false,
                                ),
                              ),
                            ),
                          ),
                        ],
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
}

class _PodiumColumn extends StatelessWidget {
  const _PodiumColumn({
    required this.slotRank,
    required this.entry,
    required this.pedestalHeight,
    required this.isDark,
    required this.isJetLag,
    required this.fgColor,
    required this.subtleColor,
    required this.accentColor,
  });

  final int slotRank;
  final ({int rank, RoundRecord record})? entry;
  final double pedestalHeight;
  final bool isDark;
  final bool isJetLag;
  final Color fgColor;
  final Color subtleColor;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    final displayRank = entry?.rank ?? slotRank;
    final colorScheme = Theme.of(context).colorScheme;

    final (icon: icon, color: medalColor, badge: _) = rankMedalInfo(
      slotRank,
      isDark: isDark,
      fallbackColor: subtleColor,
      firstPlaceIcon: Icons.emoji_events_rounded,
    );

    final stepBg = isJetLag
        ? Color.alphaBlend(
            medalColor.withValues(alpha: entry == null ? 0.08 : 0.22),
            jetLagLightBlueTagColor,
          )
        : (entry == null
            ? colorScheme.surfaceContainerHighest.withValues(alpha: 0.35)
            : medalColor.withValues(alpha: isDark ? 0.24 : 0.16));
    final stepBorder = entry == null
        ? subtleColor.withValues(alpha: 0.25)
        : medalColor.withValues(alpha: slotRank == 1 ? 0.78 : 0.50);

    final record = entry?.record;
    final teamLabel = record == null
        ? '—'
        : (record.hiderTeamNames.isEmpty
            ? 'No players'
            : record.hiderTeamNames.join(', '));
    final durationLabel = record == null
        ? '--:--'
        : JetLagGame.formatRoundDuration(
            record.durationSeconds,
            alwaysIncludeHours: true,
          );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          icon,
          size: slotRank == 1 ? 30 : 24,
          color: entry == null ? subtleColor.withValues(alpha: 0.4) : medalColor,
        ),
        const SizedBox(height: 6),
        Text(
          teamLabel,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: slotRank == 1 ? 13 : 12,
            fontWeight: FontWeight.w800,
            color: entry == null ? subtleColor : fgColor,
            height: 1.2,
          ),
        ),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            durationLabel,
            maxLines: 1,
            style: TextStyle(
              fontSize: slotRank == 1 ? 14 : 12,
              fontWeight: FontWeight.w800,
              color: entry == null
                  ? subtleColor
                  : (slotRank == 1 ? medalColor : accentColor),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Container(
          height: pedestalHeight,
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                stepBg,
                Color.alphaBlend(
                  Colors.black.withValues(alpha: isDark ? 0.22 : 0.06),
                  stepBg,
                ),
              ],
            ),
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(14),
              bottom: Radius.circular(8),
            ),
            border: Border.all(
              color: stepBorder,
              width: slotRank == 1 ? 1.8 : 1.2,
            ),
            boxShadow: slotRank == 1 && entry != null
                ? [
                    BoxShadow(
                      color: medalColor.withValues(alpha: 0.18),
                      blurRadius: 12,
                      offset: const Offset(0, 3),
                    ),
                  ]
                : null,
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '#$displayRank',
                  style: TextStyle(
                    fontSize: slotRank == 1 ? 26 : 20,
                    fontWeight: FontWeight.w900,
                    color: entry == null ? subtleColor : medalColor,
                  ),
                ),
                if (record != null) ...[
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: (isDark ? Colors.black : Colors.white)
                          .withValues(alpha: 0.22),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      'Round ${record.roundNumber}',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: fgColor,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _OtherRunRow extends StatelessWidget {
  const _OtherRunRow({
    required this.rank,
    required this.record,
    required this.fgColor,
    required this.subtleColor,
  });

  final int rank;
  final RoundRecord record;
  final Color fgColor;
  final Color subtleColor;

  @override
  Widget build(BuildContext context) {
    final teamLabel = record.hiderTeamNames.isEmpty
        ? 'No players'
        : record.hiderTeamNames.join(', ');
    return Row(
      children: [
        SizedBox(
          width: 30,
          child: Text(
            '#$rank',
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 12,
              color: subtleColor,
            ),
          ),
        ),
        Expanded(
          child: Text(
            'Round ${record.roundNumber} • $teamLabel',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: fgColor,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          JetLagGame.formatRoundDuration(
            record.durationSeconds,
            alwaysIncludeHours: true,
          ),
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: fgColor,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}
