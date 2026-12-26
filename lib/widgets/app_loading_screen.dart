import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'ui_kit.dart';

/// Animated radar-sweep loading screen shown while saved game state initializes.
class AppLoadingScreen extends StatefulWidget {
  const AppLoadingScreen({super.key});

  @override
  State<AppLoadingScreen> createState() => _AppLoadingScreenState();
}

class _AppLoadingScreenState extends State<AppLoadingScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat();
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isJetLag = isJetLagHudTheme(theme);
    final accent =
        isJetLag ? JetLagPalette.activeOrange : theme.colorScheme.primary;
    final fg = isJetLag ? Colors.white : theme.colorScheme.onSurface;
    return Scaffold(
      body: TransitGridBackdrop(
        accentColor: accent,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedBuilder(
                  animation: _anim,
                  builder: (context, _) {
                    final t = _anim.value;
                    final pulseScale = 0.85 + 0.55 * t;
                    final pulseOpacity = (1.0 - t).clamp(0.0, 1.0) * 0.45;
                    return SizedBox(
                      width: 124,
                      height: 124,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Transform.rotate(
                            angle: t * 2 * math.pi,
                            child: CustomPaint(
                              size: const Size.square(118),
                              painter: _RadarSweepPainter(color: accent),
                            ),
                          ),
                          Transform.scale(
                            scale: pulseScale,
                            child: Container(
                              width: 82,
                              height: 82,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: accent.withValues(alpha: pulseOpacity),
                                  width: 2.5,
                                ),
                              ),
                            ),
                          ),
                          Container(
                            width: 74,
                            height: 74,
                            decoration: BoxDecoration(
                              color: isJetLag
                                  ? JetLagPalette.navy
                                  : accent.withValues(alpha: 0.14),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: accent.withValues(alpha: 0.65),
                                width: 1.8,
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(11),
                              child: Image.asset(
                                'assets/images/jetlag_emblem.png',
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
                const SizedBox(height: 18),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    'Jet Lag: Hide & Seek',
                    maxLines: 1,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w900,
                      letterSpacing: -0.3,
                      color: fg,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Loading game...',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: isJetLag
                        ? JetLagPalette.textMuted
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RadarSweepPainter extends CustomPainter {
  const _RadarSweepPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final paint = Paint()
      ..shader = SweepGradient(
        startAngle: 0,
        endAngle: math.pi * 0.65,
        colors: [
          Colors.transparent,
          color.withValues(alpha: 0.35),
        ],
      ).createShader(rect);
    canvas.drawArc(rect, 0, math.pi * 0.65, true, paint);
  }

  @override
  bool shouldRepaint(covariant _RadarSweepPainter oldDelegate) =>
      oldDelegate.color != color;
}
