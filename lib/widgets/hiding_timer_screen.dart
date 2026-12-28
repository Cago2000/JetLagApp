import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../state/game_controller.dart';
import 'ui_kit.dart';

/// Full-screen hiding period countdown displayed after Start Game, featuring a
/// live circular radial progress ring around the tabular countdown readout.
class HidingTimerScreen extends StatelessWidget {
  const HidingTimerScreen({
    super.key,
    required this.controller,
    this.onReturnToMainMenu,
  });

  final GameController controller;
  final VoidCallback? onReturnToMainMenu;

  static String formatDuration(int totalSeconds) {
    final clamped = totalSeconds < 0 ? 0 : totalSeconds;
    final hours = clamped ~/ 3600;
    final minutes = (clamped % 3600) ~/ 60;
    final seconds = clamped % 60;
    String two(int n) => n.toString().padLeft(2, '0');
    if (hours > 0) {
      return '${two(hours)}:${two(minutes)}:${two(seconds)}';
    }
    return '${two(minutes)}:${two(seconds)}';
  }

  Future<void> _confirmAbortTimer(BuildContext context) async {
    final confirmed = await showConfirmDialog(
      context: context,
      icon: Icons.warning_amber_rounded,
      title: 'Skip Hiding Timer?',
      message:
          'Are you sure you want to skip the rest of the hiding timer and move directly to Hiding Zone selection?',
      confirmLabel: 'Skip Timer',
      isDestructive: true,
    );
    if (confirmed) {
      await controller.completeHidingTimerNow(broadcastToLobby: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([controller, controller.clockTickListenable]),
      builder: (context, _) {
        final timer = controller.activeGame.hidingTimer;
        final remaining = timer.effectiveRemainingSeconds();
        final total = timer.totalSeconds > 0 ? timer.totalSeconds : 1;
        final progress = (remaining / total).clamp(0.0, 1.0);
        final theme = Theme.of(context);
        final isJetLag = isJetLagHudTheme(theme);
        final fgColor = isJetLag ? Colors.white : theme.colorScheme.onSurface;
        final accent =
            isJetLag ? JetLagPalette.activeOrange : theme.colorScheme.primary;

        return Scaffold(
          extendBodyBehindAppBar: true,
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
          ),
          body: TransitGridBackdrop(
            accentColor: accent,
            child: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        StatusPillBadge(
                          label: 'HIDING PERIOD',
                          color: accent,
                          icon: Icons.directions_run_rounded,
                        ),
                        const SizedBox(height: 10),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'Hiding Timer',
                            maxLines: 1,
                            style: theme.textTheme.headlineMedium?.copyWith(
                              fontWeight: FontWeight.w900,
                              letterSpacing: -0.4,
                              color: fgColor,
                            ),
                          ),
                        ),
                        const SizedBox(height: 24),
                        SizedBox.square(
                          dimension: 248,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              Container(
                                width: 236,
                                height: 236,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: isJetLag
                                      ? JetLagPalette.navy
                                      : theme.colorScheme.surfaceContainerLow,
                                  boxShadow: [
                                    BoxShadow(
                                      color: accent.withValues(
                                        alpha: isJetLag ? 0.22 : 0.12,
                                      ),
                                      blurRadius: 28,
                                      spreadRadius: 2,
                                    ),
                                  ],
                                ),
                              ),
                              CustomPaint(
                                size: const Size.square(248),
                                painter: _HidingCountdownRingPainter(
                                  progress: progress,
                                  accent: accent,
                                  secondaryAccent: JetLagPalette.gold,
                                  trackColor: (isJetLag
                                          ? Colors.white
                                          : theme.colorScheme.onSurface)
                                      .withValues(alpha: 0.10),
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 24,
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const DispatchLabel('TIME REMAINING'),
                                    const SizedBox(height: 6),
                                    FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        formatDuration(remaining),
                                        maxLines: 1,
                                        style: theme.textTheme.displayMedium
                                            ?.copyWith(
                                          fontWeight: FontWeight.w900,
                                          letterSpacing: -1,
                                          color: fgColor,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (controller.isDebugModeEnabled) ...[
                          const SizedBox(height: 28),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 22,
                                vertical: 12,
                              ),
                              foregroundColor: isJetLag
                                  ? Colors.red.shade200
                                  : Colors.red.shade700,
                              side: BorderSide(
                                color:
                                    Colors.red.shade300.withValues(alpha: 0.75),
                              ),
                            ),
                            onPressed: () => _confirmAbortTimer(context),
                            icon: const Icon(Icons.skip_next_rounded),
                            label: const Text('Skip?'),
                          ),
                        ],
                      ],
                    ),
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

class _HidingCountdownRingPainter extends CustomPainter {
  const _HidingCountdownRingPainter({
    required this.progress,
    required this.accent,
    required this.secondaryAccent,
    required this.trackColor,
  });

  final double progress;
  final Color accent;
  final Color secondaryAccent;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) / 2) - 10;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 9;
    canvas.drawCircle(center, radius, trackPaint);

    if (progress <= 0) return;

    final sweepAngle = 2 * math.pi * progress;
    final arcPaint = Paint()
      ..shader = SweepGradient(
        startAngle: -math.pi / 2,
        endAngle: 3 * math.pi / 2,
        colors: [accent, secondaryAccent, accent],
      ).createShader(rect)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 9
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(rect, -math.pi / 2, sweepAngle, false, arcPaint);
  }

  @override
  bool shouldRepaint(covariant _HidingCountdownRingPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.accent != accent ||
      oldDelegate.trackColor != trackColor;
}
