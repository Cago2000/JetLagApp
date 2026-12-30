import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../state/game_controller.dart';
import 'ui_kit.dart';

/// Full-screen Time Bonus page shown after Confirm Round Over, matching
/// the minimal style of `HidingTimerScreen`. Lets Hiders add bonus minutes
/// from Time Bonus cards, previews the live-adjusted total round time and
/// leaderboard placement, and finalizes the round.
class RoundTimeBonusScreen extends StatefulWidget {
  const RoundTimeBonusScreen({
    super.key,
    required this.controller,
    required this.baseElapsedSeconds,
    this.onReturnToMainMenu,
  });

  final GameController controller;
  final int baseElapsedSeconds;
  final VoidCallback? onReturnToMainMenu;

  @override
  State<RoundTimeBonusScreen> createState() => _RoundTimeBonusScreenState();
}

class _RoundTimeBonusScreenState extends State<RoundTimeBonusScreen> {
  late final TextEditingController _bonusCtrl;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    final trackedBonus = widget.controller.activeGame.totalBonusMinutes;
    _bonusCtrl = TextEditingController(
      text: trackedBonus > 0 ? '$trackedBonus' : '',
    );
  }

  @override
  void dispose() {
    _bonusCtrl.dispose();
    super.dispose();
  }

  int get _bonusMinutes {
    final parsed = int.tryParse(_bonusCtrl.text.trim()) ?? 0;
    return parsed < 0 ? 0 : parsed;
  }

  int get _adjustedSeconds => widget.baseElapsedSeconds + _bonusMinutes * 60;

  int _projectedPlace(int adjustedSeconds) {
    final durations = <int>[
      for (final r in widget.controller.roundHistory) r.durationSeconds,
      adjustedSeconds,
    ]..sort((a, b) => b.compareTo(a));
    return durations.indexOf(adjustedSeconds) + 1;
  }

  Future<void> _confirmAndEndRound() async {
    if (_isSubmitting) return;
    setState(() => _isSubmitting = true);
    final res = await widget.controller.endRoundAndPrepareNextRound(
      bonusMinutes: _bonusMinutes,
      baseElapsedSeconds: widget.baseElapsedSeconds,
    );
    if (!mounted) return;
    setState(() => _isSubmitting = false);
    if (!res.isSuccess && widget.controller.phase != GamePhase.lobby) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.errorMessage ?? 'Could not finish round.'),
          backgroundColor: Colors.red.shade700,
        ),
      );
      return;
    }
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isJetLag =
        widget.controller.themeMode == AppThemeMode.jetLag ||
        isJetLagHudTheme(theme);
    final isDark = isJetLag || theme.brightness == Brightness.dark;
    final fgColor = isJetLag ? Colors.white : theme.colorScheme.onSurface;
    final mutedColor =
        isJetLag ? Colors.white70 : theme.colorScheme.onSurfaceVariant;
    final totalSeconds = _adjustedSeconds;
    final place = _projectedPlace(totalSeconds);

    final (icon: rankIcon, color: rankColor, badge: _) = rankMedalInfo(
      place,
      isDark: isDark,
      fallbackColor: mutedColor,
    );

    return Scaffold(
      extendBodyBehindAppBar: true,
      backgroundColor: isJetLag ? JetLagPalette.canvas : null,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: fgColor,
        elevation: 0,
        scrolledUnderElevation: 0,
        shape: const Border(),
        leading: widget.onReturnToMainMenu != null
            ? IconButton(
                tooltip: 'Main Menu',
                onPressed: widget.onReturnToMainMenu,
                icon: const Icon(Icons.home_outlined),
              )
            : null,
      ),
      body: TransitGridBackdrop(
        accentColor: rankColor,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    StatusPillBadge(
                      label: 'ROUND COMPLETE',
                      color: isJetLag
                          ? JetLagPalette.gold
                          : theme.colorScheme.primary,
                      icon: Icons.flag_rounded,
                    ),
                    const SizedBox(height: 10),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'Add time bonus',
                        maxLines: 1,
                        style: theme.textTheme.headlineLarge?.copyWith(
                          fontWeight: FontWeight.w900,
                          letterSpacing: -0.4,
                          color: fgColor,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: 200,
                      child: TextField(
                        controller: _bonusCtrl,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: fgColor,
                          fontWeight: FontWeight.w800,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                        decoration: InputDecoration(
                          hintText: '0',
                          hintStyle: TextStyle(
                            color: fgColor.withValues(alpha: 0.45),
                          ),
                          suffixText: 'min',
                          suffixStyle: TextStyle(
                            color: mutedColor,
                            fontWeight: FontWeight.w600,
                          ),
                          filled: true,
                          fillColor: isJetLag
                              ? JetLagPalette.navy
                              : theme.colorScheme.surfaceContainerHighest
                                  .withValues(alpha: 0.5),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(
                              color: isJetLag
                                  ? JetLagPalette.borderStrong
                                  : theme.colorScheme.outlineVariant,
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(
                              color: isJetLag
                                  ? JetLagPalette.activeOrange
                                  : theme.colorScheme.primary,
                              width: 2,
                            ),
                          ),
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      alignment: WrapAlignment.center,
                      children: [
                        for (final delta in const [5, 10, 15, 30])
                          ActionChip(
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                            backgroundColor: isJetLag
                                ? JetLagPalette.navyElevated
                                : null,
                            side: BorderSide(
                              color: isJetLag
                                  ? JetLagPalette.borderStrong
                                  : theme.colorScheme.outlineVariant,
                            ),
                            label: Text(
                              '+$delta',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: fgColor,
                              ),
                            ),
                            onPressed: () {
                              appHapticSelection();
                              final next = _bonusMinutes + delta;
                              _bonusCtrl.text = '$next';
                              setState(() {});
                            },
                          ),
                        if (_bonusMinutes > 0)
                          ActionChip(
                            key: const Key('round_bonus_reset_chip'),
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                            backgroundColor: isJetLag
                                ? JetLagPalette.navyElevated
                                : null,
                            side: BorderSide(
                              color: isJetLag
                                  ? JetLagPalette.borderStrong
                                  : theme.colorScheme.outlineVariant,
                            ),
                            label: Text(
                              'Reset',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: mutedColor,
                              ),
                            ),
                            onPressed: () {
                              appHapticSelection();
                              _bonusCtrl.clear();
                              setState(() {});
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 20,
                      ),
                      decoration: BoxDecoration(
                        color: isJetLag
                            ? JetLagPalette.navy
                            : isDark
                                ? theme.colorScheme.surfaceContainerHigh
                                : Colors.lightBlue.shade100,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(
                          color: isDark
                              ? rankColor.withValues(alpha: 0.55)
                              : Colors.lightBlue.shade300,
                          width: 1.5,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.24),
                            blurRadius: 18,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const DispatchLabel('PROJECTED TOTAL'),
                          const SizedBox(height: 6),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              JetLagGame.formatRoundDuration(
                                totalSeconds,
                                alwaysIncludeHours: true,
                              ),
                              maxLines: 1,
                              style: theme.textTheme.displayLarge?.copyWith(
                                fontWeight: FontWeight.w900,
                                letterSpacing: -0.5,
                                color: isDark
                                    ? Colors.white
                                    : Colors.lightBlue.shade900,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                          const DashedTicketDivider(height: 20),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(rankIcon, size: 19, color: rankColor),
                              const SizedBox(width: 6),
                              Text(
                                '#$place',
                                style: TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 17,
                                  color: rankColor,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 26),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.red.shade700,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 24,
                            vertical: 14,
                          ),
                        ),
                        onPressed: _isSubmitting ? null : _confirmAndEndRound,
                        icon: _isSubmitting
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.flag),
                        label:
                            Text(_isSubmitting ? 'Saving...' : 'Finish Round'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Full-screen waiting view shown to Seekers after the Hider presses Round
/// Over while the Hider enters Time Bonus minutes and finalizes the round.
class RoundBonusWaitingScreen extends StatelessWidget {
  const RoundBonusWaitingScreen({
    super.key,
    required this.controller,
    this.onReturnToMainMenu,
  });

  final GameController controller;
  final VoidCallback? onReturnToMainMenu;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final theme = Theme.of(context);
        final isJetLag =
            controller.themeMode == AppThemeMode.jetLag ||
            isJetLagHudTheme(theme);
        final fgColor = isJetLag ? Colors.white : theme.colorScheme.onSurface;
        final mutedColor =
            isJetLag ? Colors.white70 : theme.colorScheme.onSurfaceVariant;
        return Scaffold(
          backgroundColor: isJetLag ? JetLagPalette.canvas : null,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            foregroundColor: fgColor,
            elevation: 0,
            scrolledUnderElevation: 0,
            shape: const Border(),
            leading: onReturnToMainMenu != null
                ? IconButton(
                    tooltip: 'Main Menu',
                    onPressed: onReturnToMainMenu,
                    icon: const Icon(Icons.home_outlined),
                  )
                : null,
            actions: [
              if (controller.lobby.enabled)
                IconButton(
                  tooltip: 'Sync Lobby',
                  onPressed: controller.isManualSyncingLobby
                      ? null
                      : () => controller.syncLobbyNow(
                            fetchLocationFirst: false,
                            forcePoll: true,
                            manual: true,
                          ),
                  icon: controller.isManualSyncingLobby
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.sync),
                ),
            ],
          ),
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconFrameBadge(
                        icon: Icons.hourglass_top_rounded,
                        accentColor: isJetLag
                            ? JetLagPalette.activeOrange
                            : fgColor,
                        size: 68,
                        iconSize: 34,
                        borderRadius: 20,
                      ),
                      const SizedBox(height: 18),
                      Text(
                        'Round ${controller.roundNumber} Over',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.headlineMedium?.copyWith(
                          fontWeight: FontWeight.w900,
                          letterSpacing: -0.3,
                          color: fgColor,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Waiting for Hiders to add time bonus...',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: mutedColor,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
