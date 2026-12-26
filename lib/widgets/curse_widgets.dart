import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../state/game_controller.dart';
import 'ui_kit.dart';

/// Tinted container displaying a Curse card's informational Casting Cost,
/// matching the Photo question Requirement box style.
class CurseCastingCostBox extends StatelessWidget {
  const CurseCastingCostBox({
    super.key,
    required this.castingCost,
  });

  final String castingCost;

  @override
  Widget build(BuildContext context) {
    final clean = castingCost.trim();
    if (clean.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final isDark =
        theme.brightness == Brightness.dark || isJetLagHudTheme(theme);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.deepPurple.withValues(alpha: isDark ? 0.22 : 0.10),
        borderRadius: BorderRadius.circular(8),
        border: isDark
            ? Border.all(
                color: Colors.deepPurple.shade300.withValues(alpha: 0.35),
              )
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Casting Cost',
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: isDark
                  ? Colors.deepPurple.shade200
                  : Colors.deepPurple.shade800,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            clean,
            style: theme.textTheme.bodySmall?.copyWith(
              color: isDark ? Colors.white : null,
            ),
          ),
        ],
      ),
    );
  }
}

/// Crossed-"A" indicator badge shown on Curses and popups that forbid asking
/// questions while active.
class NoQuestionsBlockedIcon extends StatelessWidget {
  const NoQuestionsBlockedIcon({super.key});

  @override
  Widget build(BuildContext context) {
    final textColor = Theme.of(context).colorScheme.onSurface;
    return Tooltip(
      message: 'Cannot ask questions while active',
      child: SizedBox.square(
        key: const Key('curse_blocks_questions_icon'),
        dimension: 26,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Text(
              'A',
              style: TextStyle(
                fontSize: 13,
                height: 1.0,
                fontWeight: FontWeight.w800,
                color: textColor,
              ),
            ),
            const Icon(
              Icons.block,
              size: 26,
              color: Color(0xFFFF4D4F),
            ),
          ],
        ),
      ),
    );
  }
}

/// Live countdown badge for an active timed curse.
class ActiveCurseTimerBadge extends StatelessWidget {
  const ActiveCurseTimerBadge({
    super.key,
    required this.controller,
    required this.curse,
  });

  final GameController controller;
  final HiderCard curse;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return ValueListenableBuilder<int>(
      valueListenable: controller.clockTickListenable,
      builder: (_, _, _) {
        final remSeconds = curse.remainingSeconds();
        final isUrgent = remSeconds <= 60;
        final accent = isUrgent
            ? (isDark ? Colors.amber.shade300 : Colors.orange.shade800)
            : (isDark ? Colors.deepPurple.shade200 : Colors.deepPurple.shade700);
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: isDark ? 0.20 : 0.10),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: accent.withValues(alpha: isDark ? 0.55 : 0.35),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.timer_outlined, size: 16, color: accent),
              const SizedBox(width: 6),
              Text(
                CardCatalog.formatCountdownSeconds(remSeconds),
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: accent,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Compact pill displaying a timed curse's preset duration (e.g. `40m`, `1h`).
class CurseDurationTag extends StatelessWidget {
  const CurseDurationTag({
    super.key,
    required this.label,
    required this.isJetLag,
  });

  final String label;
  final bool isJetLag;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark || isJetLag;
    final fg = isDark ? Colors.deepPurple.shade200 : Colors.deepPurple.shade700;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: fg.withValues(alpha: isDark ? 0.22 : 0.10),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: fg.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.timer_outlined, size: 12, color: fg),
          const SizedBox(width: 3),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: fg,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// Side-by-side tactile powerup tile for Hider Veto & Randomize tokens.
class PowerupTokenTile extends StatelessWidget {
  const PowerupTokenTile({
    super.key,
    required this.tokenKeyPrefix,
    required this.label,
    required this.icon,
    required this.accentColor,
    required this.count,
    required this.onDecrement,
    required this.onIncrement,
  });

  final String tokenKeyPrefix;
  final String label;
  final IconData icon;
  final Color accentColor;
  final int count;
  final VoidCallback onDecrement;
  final VoidCallback onIncrement;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: accentColor.withValues(alpha: isDark ? 0.42 : 0.32),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, size: 16, color: accentColor),
                const SizedBox(width: 6),
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      label,
                      maxLines: 1,
                      softWrap: false,
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  key: Key('${tokenKeyPrefix}_token_minus'),
                  tooltip: 'Decrease $label',
                  visualDensity: VisualDensity.compact,
                  constraints:
                      const BoxConstraints.tightFor(width: 30, height: 30),
                  padding: EdgeInsets.zero,
                  onPressed: count > 0 ? onDecrement : null,
                  icon: const Icon(Icons.remove_circle_outline, size: 20),
                ),
                Text(
                  '$count',
                  key: Key('${tokenKeyPrefix}_token_count'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w900,
                    color: accentColor,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                IconButton(
                  key: Key('${tokenKeyPrefix}_token_plus'),
                  tooltip: 'Increase $label',
                  visualDensity: VisualDensity.compact,
                  constraints:
                      const BoxConstraints.tightFor(width: 30, height: 30),
                  padding: EdgeInsets.zero,
                  onPressed: onIncrement,
                  icon: const Icon(Icons.add_circle_outline, size: 20),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
