import 'package:material_ui/material_ui.dart';

import '../state/game_controller.dart';
import 'map_hud_widgets.dart';
import 'ui_kit.dart';

/// Minimal full-screen hiding period countdown displayed after Start Game.
/// Advances automatically to Hiding Zone selection when the countdown ends or is aborted.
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
        final remaining =
            controller.activeGame.hidingTimer.effectiveRemainingSeconds();
        final theme = Theme.of(context);
        final isJetLag = isJetLagHudTheme(theme);
        final fgColor = isJetLag ? Colors.white : theme.colorScheme.onSurface;
        return Scaffold(
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            foregroundColor: fgColor,
            elevation: 0,
            leading: onReturnToMainMenu != null
                ? IconButton(
                    tooltip: 'Main Menu',
                    onPressed: onReturnToMainMenu,
                    icon: const Icon(Icons.home_outlined),
                  )
                : null,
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
                      StatusPillBadge(
                        label: 'HIDING PERIOD',
                        color: isJetLag
                            ? JetLagPalette.activeOrange
                            : theme.colorScheme.primary,
                        icon: Icons.directions_run_rounded,
                      ),
                      const SizedBox(height: 12),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'Hiding Timer',
                          maxLines: 1,
                          style: theme.textTheme.headlineMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                            color: fgColor,
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 26,
                        ),
                        decoration: BoxDecoration(
                          color: isJetLag
                              ? JetLagPalette.navy
                              : theme.colorScheme.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                            color: isJetLag
                                ? JetLagPalette.activeOrange
                                    .withValues(alpha: 0.45)
                                : theme.colorScheme.outlineVariant,
                            width: 1.5,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: (isJetLag
                                      ? Colors.black
                                      : theme.colorScheme.shadow)
                                  .withValues(alpha: isJetLag ? 0.28 : 0.08),
                              blurRadius: 20,
                              offset: const Offset(0, 8),
                            ),
                          ],
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            formatDuration(remaining),
                            maxLines: 1,
                            style: theme.textTheme.displayLarge?.copyWith(
                              fontWeight: FontWeight.w900,
                              letterSpacing: -1,
                              color: fgColor,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 28),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 12,
                          ),
                          foregroundColor: isJetLag
                              ? Colors.red.shade200
                              : Colors.red.shade700,
                          side: BorderSide(
                            color: Colors.red.shade300.withValues(alpha: 0.75),
                          ),
                        ),
                        onPressed: () => _confirmAbortTimer(context),
                        icon: const Icon(Icons.skip_next_rounded),
                        label: const Text('Skip?'),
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
