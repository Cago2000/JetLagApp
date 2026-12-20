import 'package:material_ui/material_ui.dart';

import '../state/game_controller.dart';
import 'map_hud_widgets.dart';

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
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(
          Icons.warning_amber_rounded,
          color: Theme.of(ctx).brightness == Brightness.dark
              ? Colors.red.shade300
              : Colors.red.shade700,
          size: 32,
        ),
        title: const Text('Skip Hiding Timer?'),
        content: const Text(
          'Are you sure you want to skip the rest of the hiding timer and move directly to Hiding Zone selection?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.red.shade700,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Skip Timer'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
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
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'Hiding Timer',
                        maxLines: 1,
                        style: theme.textTheme.headlineMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: fgColor,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        formatDuration(remaining),
                        maxLines: 1,
                        style: theme.textTheme.displayLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: fgColor,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    const SizedBox(height: 32),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: isJetLag
                            ? Colors.red.shade200
                            : Colors.red.shade700,
                        side: BorderSide(
                          color: isJetLag
                              ? Colors.red.shade300
                              : Colors.red.shade300,
                        ),
                      ),
                      onPressed: () => _confirmAbortTimer(context),
                      icon: const Icon(Icons.skip_next),
                      label: const Text('Skip?'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
