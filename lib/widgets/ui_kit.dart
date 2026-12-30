import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/question_models.dart';
import '../services/background_lobby_service.dart';

/// Shared palette tokens for the "Signal // Transit Deck" JetLag design system.
abstract final class JetLagPalette {
  /// Deep midnight obsidian-slate canvas behind floating deck cards.
  static const Color canvas = Color(0xFF0E1722);
  static const Color navy = Color(0xFF162231);
  static const Color navyDeep = Color(0xFF101A26);
  static const Color navyElevated = Color(0xFF1D2D40);
  static const Color navyHigh = Color(0xFF25384F);
  static const Color navyHighest = Color(0xFF2E4560);
  static const Color lightBlueTag = Color(0xFF1F3248);

  static const Color borderSubtle = Color(0xFF2B415B);
  static const Color borderStrong = Color(0xFF3E5B7D);
  static const Color borderMuted = Color(0xFF567598);
  static const Color borderSoft = Color(0xFF7B98B8);

  static const Color textMuted = Color(0xFFC5D2E0);
  static const Color activeOrange = Color(0xFFFF6B35);
  static const Color gold = Color(0xFFFFBE3B);
  static const Color liveEmerald = Color(0xFF2EE6A6);
  static const Color railCyan = Color(0xFF38BDF8);
  static const Color seekerBlue = Color(0xFF4BA3FF);
  static const Color curseViolet = Color(0xFF8B5CF6);
}

/// Consistent team role color across the entire app (Seeker = Blue, Hider = Green).
Color teamRoleColor(PlayerRole role, {required bool isDark}) => switch (role) {
      PlayerRole.seeker => isDark ? JetLagPalette.seekerBlue : Colors.blue.shade800,
      PlayerRole.hider => isDark ? JetLagPalette.liveEmerald : Colors.green.shade800,
    };

/// Consistent question-type accent color shared by the Map question deck and Questions tab.
Color questionTypeAccentColor(QuestionType type, {required bool isDark}) =>
    switch (type) {
      QuestionType.radar =>
        isDark ? JetLagPalette.activeOrange : Colors.deepOrange.shade600,
      QuestionType.thermometer =>
        isDark ? const Color(0xFFFB7185) : Colors.red.shade600,
      QuestionType.measuring =>
        isDark ? JetLagPalette.liveEmerald : Colors.teal.shade800,
      QuestionType.matching =>
        isDark ? JetLagPalette.railCyan : Colors.blue.shade700,
      QuestionType.tentacles =>
        isDark ? const Color(0xFFA78BFA) : Colors.deepPurple.shade600,
      QuestionType.photo =>
        isDark ? JetLagPalette.gold : Colors.amber.shade800,
    };

const Color jetLagNavyColor = JetLagPalette.navy;
const Color jetLagLightBlueTagColor = JetLagPalette.lightBlueTag;

/// Subtle topographic / radar-ring dispatch backdrop painted behind key screens.
class TransitGridBackdrop extends StatelessWidget {
  const TransitGridBackdrop({
    super.key,
    required this.child,
    this.showRadarRings = true,
    this.accentColor,
  });

  final Widget child;
  final bool showRadarRings;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isJetLag = isJetLagHudTheme(theme) ||
        theme.scaffoldBackgroundColor == JetLagPalette.canvas;
    final isDark = theme.brightness == Brightness.dark || isJetLag;
    final accent = accentColor ??
        (isJetLag ? JetLagPalette.activeOrange : theme.colorScheme.primary);

    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _TransitGridPainter(
                isDark: isDark,
                isJetLag: isJetLag,
                accent: accent,
                showRadarRings: showRadarRings,
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

class _TransitGridPainter extends CustomPainter {
  const _TransitGridPainter({
    required this.isDark,
    required this.isJetLag,
    required this.accent,
    required this.showRadarRings,
  });

  final bool isDark;
  final bool isJetLag;
  final Color accent;
  final bool showRadarRings;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    // Soft top radial glow
    final glowCenter = Offset(size.width * 0.5, size.height * 0.08);
    final glowRadius = math.max(size.width, size.height) * 0.72;
    final glowPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          accent.withValues(alpha: isJetLag ? 0.14 : (isDark ? 0.10 : 0.07)),
          Colors.transparent,
        ],
      ).createShader(Rect.fromCircle(center: glowCenter, radius: glowRadius));
    canvas.drawRect(Offset.zero & size, glowPaint);

    // Subtle transit coordinate grid
    final gridColor = (isDark ? Colors.white : Colors.blueGrey)
        .withValues(alpha: isJetLag ? 0.035 : (isDark ? 0.03 : 0.045));
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    const step = 36.0;
    for (double x = 0; x <= size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (double y = 0; y <= size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    if (!showRadarRings) return;

    // Concentric dashed radar rings emanating near the upper crest
    final ringCenter = Offset(size.width * 0.5, math.min(140.0, size.height * 0.22));
    final ringPaint = Paint()
      ..color = (isDark ? JetLagPalette.railCyan : accent)
          .withValues(alpha: isJetLag ? 0.09 : 0.06)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1;
    for (final r in const [90.0, 155.0, 225.0, 305.0]) {
      const dashCount = 48;
      final sweep = (2 * math.pi) / dashCount;
      for (var i = 0; i < dashCount; i += 2) {
        canvas.drawArc(
          Rect.fromCircle(center: ringCenter, radius: r),
          i * sweep,
          sweep * 0.55,
          false,
          ringPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TransitGridPainter oldDelegate) =>
      oldDelegate.isDark != isDark ||
      oldDelegate.isJetLag != isJetLag ||
      oldDelegate.accent != accent ||
      oldDelegate.showRadarRings != showRadarRings;
}

/// Perforated ticket-style dashed horizontal divider used on boarding-pass cards.
class DashedTicketDivider extends StatelessWidget {
  const DashedTicketDivider({
    super.key,
    this.height = 16,
    this.color,
  });

  final double height;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lineColor = color ??
        theme.colorScheme.outlineVariant.withValues(
          alpha: theme.brightness == Brightness.dark ? 0.7 : 0.85,
        );
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _DashedLinePainter(color: lineColor),
      ),
    );
  }
}

class _DashedLinePainter extends CustomPainter {
  const _DashedLinePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round;
    const dashW = 5.0;
    const gapW = 4.0;
    final y = size.height / 2;
    double x = 0;
    while (x < size.width) {
      canvas.drawLine(
        Offset(x, y),
        Offset(math.min(x + dashW, size.width), y),
        paint,
      );
      x += dashW + gapW;
    }
  }

  @override
  bool shouldRepaint(covariant _DashedLinePainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Uppercase dispatch-board micro-eyebrow label.
class DispatchLabel extends StatelessWidget {
  const DispatchLabel(
    this.text, {
    super.key,
    this.color,
  });

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark =
        theme.brightness == Brightness.dark || isJetLagHudTheme(theme);
    return Text(
      text.toUpperCase(),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 10,
        fontWeight: FontWeight.w800,
        letterSpacing: 1.1,
        color: color ??
            (isDark
                ? JetLagPalette.textMuted.withValues(alpha: 0.85)
                : theme.colorScheme.onSurfaceVariant),
      ),
    );
  }
}

/// Compact departure-board stat cell (micro label over crisp tabular value).
class TransitStatCell extends StatelessWidget {
  const TransitStatCell({
    super.key,
    required this.label,
    required this.value,
    this.valueColor,
    this.align = CrossAxisAlignment.start,
  });

  final String label;
  final String value;
  final Color? valueColor;
  final CrossAxisAlignment align;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark =
        theme.brightness == Brightness.dark || isJetLagHudTheme(theme);
    return Column(
      crossAxisAlignment: align,
      mainAxisSize: MainAxisSize.min,
      children: [
        DispatchLabel(label),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: align == CrossAxisAlignment.end
              ? Alignment.centerRight
              : align == CrossAxisAlignment.center
                  ? Alignment.center
                  : Alignment.centerLeft,
          child: Text(
            value,
            maxLines: 1,
            softWrap: false,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
              color: valueColor ?? (isDark ? Colors.white : null),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

/// Lightweight tactile haptics for outdoor one-handed gameplay.
void appHapticSelection() {
  unawaited(HapticFeedback.selectionClick());
}

void appHapticLight() {
  unawaited(HapticFeedback.lightImpact());
}

void appHapticConfirm() {
  unawaited(HapticFeedback.mediumImpact());
}

/// Returns true when the enclosing theme uses the JetLag dark-navy chrome.
bool isJetLagHudTheme(ThemeData theme) =>
    theme.appBarTheme.backgroundColor == JetLagPalette.navy;

final Expando<Map<int, ThemeData>> _jetLagDarkBlueThemeCache =
    Expando<Map<int, ThemeData>>();

/// Localized dark-blue theme used by JetLag panels, sheets, and lighter-blue tags.
ThemeData jetLagDarkBlueTheme(
  BuildContext context, {
  Color cardColor = JetLagPalette.navy,
}) {
  final base = Theme.of(context);
  final byColor = _jetLagDarkBlueThemeCache[base] ??= <int, ThemeData>{};
  final colorKey = cardColor.toARGB32();
  final existing = byColor[colorKey];
  if (existing != null) return existing;

  final cs = base.colorScheme.copyWith(
    brightness: Brightness.dark,
    surface: JetLagPalette.navy,
    surfaceContainerLowest: JetLagPalette.navyDeep,
    surfaceContainerLow: cardColor,
    surfaceContainer: JetLagPalette.navyElevated,
    surfaceContainerHigh: JetLagPalette.navyHigh,
    surfaceContainerHighest: JetLagPalette.navyHighest,
    onSurface: Colors.white,
    onSurfaceVariant: JetLagPalette.textMuted,
    outline: JetLagPalette.borderMuted,
    outlineVariant: JetLagPalette.borderSubtle,
    error: const Color(0xFFFF8A80),
    onError: const Color(0xFF410002),
    errorContainer: const Color(0xFF7F1D1D),
    onErrorContainer: const Color(0xFFFFDAD6),
  );
  return byColor[colorKey] = base.copyWith(
    brightness: Brightness.dark,
    colorScheme: cs,
    disabledColor: const Color(0x99FFFFFF),
    canvasColor: JetLagPalette.navyElevated,
    scaffoldBackgroundColor: JetLagPalette.canvas,
    bottomSheetTheme: base.bottomSheetTheme.copyWith(
      backgroundColor: JetLagPalette.navy,
      modalBackgroundColor: JetLagPalette.navy,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
    ),
    textTheme: base.textTheme.apply(
      bodyColor: Colors.white,
      displayColor: Colors.white,
    ),
    listTileTheme: base.listTileTheme.copyWith(
      textColor: Colors.white,
      iconColor: Colors.white,
      titleTextStyle: const TextStyle(
        color: Colors.white,
        fontSize: 15,
        fontWeight: FontWeight.w500,
      ),
      subtitleTextStyle: const TextStyle(
        color: JetLagPalette.textMuted,
        fontSize: 12,
      ),
    ),
    iconTheme: const IconThemeData(color: Colors.white),
    cardTheme: base.cardTheme.copyWith(
      color: cardColor,
      surfaceTintColor: Colors.transparent,
      elevation: 3,
      shadowColor: Colors.black.withValues(alpha: 0.45),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: JetLagPalette.borderSubtle),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: JetLagPalette.lightBlueTag,
      selectedColor: cs.primary,
      secondarySelectedColor: cs.primary,
      checkmarkColor: Colors.white,
      side: const BorderSide(color: JetLagPalette.borderStrong),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
      ),
      labelStyle: const TextStyle(color: Colors.white),
      secondaryLabelStyle: const TextStyle(
        color: Colors.white,
        fontWeight: FontWeight.w600,
      ),
      iconTheme: const IconThemeData(color: Colors.white),
      deleteIconColor: Colors.white70,
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        backgroundColor: JetLagPalette.lightBlueTag,
        foregroundColor: Colors.white,
        selectedBackgroundColor: cs.primary,
        selectedForegroundColor: Colors.white,
        side: const BorderSide(color: JetLagPalette.borderStrong),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(11),
        ),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: JetLagPalette.navy,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: const TextStyle(
        color: Colors.white,
        fontSize: 20,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.2,
      ),
      contentTextStyle: const TextStyle(
        color: Color(0xFFE5E7EB),
        fontSize: 14,
        height: 1.4,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: JetLagPalette.borderStrong),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: JetLagPalette.navy,
      surfaceTintColor: Colors.transparent,
      iconColor: Colors.white,
      textStyle: const TextStyle(color: Colors.white, fontSize: 14),
      labelTextStyle: const WidgetStatePropertyAll(
        TextStyle(color: Colors.white, fontSize: 14),
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: JetLagPalette.borderSubtle),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: cs.primary,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: Colors.white,
        side: const BorderSide(color: JetLagPalette.borderStrong),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return Colors.white;
        return JetLagPalette.textMuted;
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return cs.primary;
        return JetLagPalette.lightBlueTag;
      }),
      trackOutlineColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return cs.primary;
        return JetLagPalette.borderMuted;
      }),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return cs.primary;
        return Colors.transparent;
      }),
      checkColor: const WidgetStatePropertyAll(Colors.white),
      side: const BorderSide(color: JetLagPalette.borderSoft, width: 1.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
    ),
    inputDecorationTheme: base.inputDecorationTheme.copyWith(
      labelStyle: const TextStyle(color: JetLagPalette.textMuted),
      floatingLabelStyle: const TextStyle(color: Colors.white),
      hintStyle: const TextStyle(color: Color(0xFF9CA3AF)),
      suffixStyle: const TextStyle(color: JetLagPalette.textMuted),
      prefixStyle: const TextStyle(color: JetLagPalette.textMuted),
      prefixIconColor: JetLagPalette.textMuted,
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: JetLagPalette.borderStrong),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Colors.white, width: 1.5),
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
      ),
    ),
  );
}

/// Applies [jetLagDarkBlueTheme] together with a white [DefaultTextStyle] so
/// modal bottom sheets do not inherit dark light-mode ink from `BottomSheet`.
class JetLagDarkBlueScope extends StatelessWidget {
  const JetLagDarkBlueScope({
    super.key,
    required this.child,
    this.cardColor = JetLagPalette.navy,
  });

  final Widget child;
  final Color cardColor;

  @override
  Widget build(BuildContext context) {
    final darkTheme = jetLagDarkBlueTheme(context, cardColor: cardColor);
    return Theme(
      data: darkTheme,
      child: DefaultTextStyle.merge(
        style: TextStyle(color: darkTheme.colorScheme.onSurface),
        child: child,
      ),
    );
  }
}

/// Shows an `AlertDialog` styled with [JetLagDarkBlueScope] when JetLag theme
/// is active so popup surfaces stay dark blue with white text and themed buttons.
Future<T?> showAppDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  final isJetLag = isJetLagHudTheme(Theme.of(context));
  return showDialog<T>(
    context: context,
    builder: (ctx) => isJetLag
        ? JetLagDarkBlueScope(
            cardColor: JetLagPalette.navyElevated,
            child: Builder(builder: builder),
          )
        : Builder(builder: builder),
  );
}

/// Reusable confirmation dialog returning `true` when confirmed and `false`
/// (or `false` on dismissal) otherwise.
Future<bool> showConfirmDialog({
  required BuildContext context,
  required String title,
  required String message,
  required String confirmLabel,
  String cancelLabel = 'Cancel',
  IconData? icon,
  bool isDestructive = false,
}) async {
  final confirmed = await showAppDialog<bool>(
    context: context,
    builder: (ctx) {
      final isDark = Theme.of(ctx).brightness == Brightness.dark;
      final iconColor = isDestructive
          ? (isDark ? Colors.red.shade300 : Colors.red.shade700)
          : (isDark ? Colors.white : Theme.of(ctx).colorScheme.primary);
      return AlertDialog(
        icon: icon != null ? Icon(icon, color: iconColor, size: 30) : null,
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(cancelLabel),
          ),
          FilledButton(
            style: isDestructive
                ? FilledButton.styleFrom(
                    backgroundColor: Colors.red.shade700,
                    foregroundColor: Colors.white,
                  )
                : null,
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      );
    },
  );
  return confirmed == true;
}

/// Shows a modal bottom sheet scoped cleanly in [JetLagDarkBlueScope] when the
/// JetLag theme is active.
Future<T?> showThemedBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Color cardColor = JetLagPalette.navy,
  bool isScrollControlled = true,
  bool useSafeArea = true,
}) {
  final isJetLag = isJetLagHudTheme(Theme.of(context));
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    useSafeArea: useSafeArea,
    backgroundColor: isJetLag ? JetLagPalette.navy : null,
    clipBehavior: Clip.antiAlias,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetCtx) => isJetLag
        ? JetLagDarkBlueScope(
            cardColor: cardColor,
            child: Builder(builder: builder),
          )
        : Builder(builder: builder),
  );
}

/// Convenience helper for displaying standard or destructive SnackBars.
void showAppSnackBar(
  BuildContext context,
  String message, {
  bool isError = false,
  bool hideCurrent = false,
}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  if (hideCurrent) {
    messenger.hideCurrentSnackBar();
  }
  messenger.showSnackBar(
    SnackBar(
      content: Text(message),
      backgroundColor: isError ? Colors.red.shade700 : null,
    ),
  );
}

/// Computes banner colors appropriate for JetLag dark-blue or light themes.
({Color background, Color foreground}) infoBannerColors(ThemeData theme) {
  final isDark = theme.brightness == Brightness.dark;
  final isJetLag = isJetLagHudTheme(theme);
  return (
    background: (isJetLag || isDark)
        ? JetLagPalette.lightBlueTag
        : Colors.lightBlue.shade100,
    foreground:
        (isJetLag || isDark) ? Colors.white : Colors.lightBlue.shade900,
  );
}

/// Formats seconds as `MM:SS` (e.g. for 5-minute countdown banners).
String formatMmSs(int totalSeconds) {
  final clamped = totalSeconds < 0 ? 0 : totalSeconds;
  final mins = (clamped ~/ 60).toString().padLeft(2, '0');
  final secs = (clamped % 60).toString().padLeft(2, '0');
  return '$mins:$secs';
}

/// Formats rank medal icon, color, and badge label (`#1`, `#2`, etc.).
({IconData icon, Color color, String badge}) rankMedalInfo(
  int rank, {
  required bool isDark,
  required Color fallbackColor,
  IconData firstPlaceIcon = Icons.emoji_events,
}) =>
    switch (rank) {
      1 => (
          icon: firstPlaceIcon,
          color: isDark ? Colors.amber.shade300 : Colors.amber.shade800,
          badge: '#1',
        ),
      2 => (
          icon: Icons.military_tech,
          color: isDark ? const Color(0xFFD0D7E2) : Colors.blueGrey.shade600,
          badge: '#2',
        ),
      3 => (
          icon: Icons.military_tech,
          color: isDark ? const Color(0xFFE09F67) : Colors.brown.shade600,
          badge: '#3',
        ),
      _ => (
          icon: Icons.flag_outlined,
          color: fallbackColor,
          badge: '#$rank',
        ),
    };

/// Bottom padding required to clear Android 15 system navigation gestures
/// and any open software keyboard inside a modal sheet.
double questionSheetBottomPadding(BuildContext context, {double extra = 16}) {
  final insetBottom = MediaQuery.viewInsetsOf(context).bottom;
  final viewBottom = MediaQuery.viewPaddingOf(context).bottom;
  final systemBottom = insetBottom > 0 ? 0.0 : viewBottom;
  return insetBottom + systemBottom + extra;
}

/// Leaf spacer that listens to `MediaQuery.viewInsetsOf` only for itself so
/// opening the soft keyboard does not rebuild outer sheets or lists.
class KeyboardInsetSpacer extends StatelessWidget {
  const KeyboardInsetSpacer({super.key, this.extra = 16});

  final double extra;

  @override
  Widget build(BuildContext context) =>
      SizedBox(height: questionSheetBottomPadding(context, extra: extra));
}

/// Centered tactile drag handle rendered at the top of modal bottom sheets.
class SheetDragHandle extends StatelessWidget {
  const SheetDragHandle({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Center(
      child: Container(
        width: 40,
        height: 4,
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
          color: (isDark ? Colors.white : theme.colorScheme.onSurfaceVariant)
              .withValues(alpha: 0.28),
          borderRadius: BorderRadius.circular(999),
        ),
      ),
    );
  }
}

/// Framed rounded-square icon container with soft tint and crisp hairline rim.
class IconFrameBadge extends StatelessWidget {
  const IconFrameBadge({
    super.key,
    required this.icon,
    required this.accentColor,
    this.iconColor,
    this.size = 42,
    this.iconSize = 22,
    this.borderRadius = 12,
  });

  final IconData icon;
  final Color accentColor;
  final Color? iconColor;
  final double size;
  final double iconSize;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: accentColor.withValues(alpha: isDark ? 0.18 : 0.12),
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(
          color: accentColor.withValues(alpha: isDark ? 0.36 : 0.24),
        ),
      ),
      child: Icon(icon, size: iconSize, color: iconColor ?? accentColor),
    );
  }
}

/// Compact pill tag for status labels, round tags, and metadata counts.
class StatusPillBadge extends StatelessWidget {
  const StatusPillBadge({
    super.key,
    required this.label,
    required this.color,
    this.icon,
  });

  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.20 : 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: color.withValues(alpha: isDark ? 0.50 : 0.35),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                label,
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.3,
                  color: color,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Standardized modal bottom-sheet header with icon, title, optional trailing
/// widgets, and a close button.
class SheetHeaderRow extends StatelessWidget {
  const SheetHeaderRow({
    super.key,
    required this.icon,
    required this.title,
    this.iconColor,
    this.titleTrailing,
    this.trailing,
    this.onClose,
    this.compactClose = false,
  });

  final IconData icon;
  final Color? iconColor;
  final String title;
  final Widget? titleTrailing;
  final Widget? trailing;
  final VoidCallback? onClose;
  final bool compactClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final resolvedIconColor =
        iconColor ?? (isDark ? Colors.white : theme.colorScheme.primary);
    return Row(
      children: [
        IconFrameBadge(
          icon: icon,
          accentColor: resolvedIconColor,
          size: compactClose ? 32 : 36,
          iconSize: compactClose ? 18 : 20,
          borderRadius: 10,
        ),
        SizedBox(width: compactClose ? 10 : 12),
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: compactClose ? 16 : 18,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.2,
                    color: isDark ? Colors.white : null,
                  ),
                ),
              ),
              if (titleTrailing != null) ...[
                const SizedBox(width: 4),
                titleTrailing!,
              ],
            ],
          ),
        ),
        ?trailing,
        IconButton(
          tooltip: 'Close',
          visualDensity: compactClose ? VisualDensity.compact : null,
          constraints: compactClose
              ? const BoxConstraints.tightFor(width: 36, height: 36)
              : null,
          padding: compactClose ? EdgeInsets.zero : null,
          onPressed: onClose ?? () => Navigator.of(context).pop(),
          icon: Icon(Icons.close, size: compactClose ? 20 : 22),
        ),
      ],
    );
  }
}

/// Standardized bottom navigation footer surface with subtle top divider border
/// and safe-area padding.
class BottomBarSurface extends StatelessWidget {
  const BottomBarSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(16, 10, 16, 12),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isJetLag = isJetLagHudTheme(theme);
    return Container(
      decoration: BoxDecoration(
        color: isJetLag ? JetLagPalette.navy : theme.colorScheme.surface,
        border: Border(
          top: BorderSide(
            color: isJetLag
                ? JetLagPalette.borderSubtle
                : theme.colorScheme.outlineVariant,
          ),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isJetLag ? 0.22 : 0.06),
            blurRadius: 12,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: padding,
          child: child,
        ),
      ),
    );
  }
}

/// Standardized centered empty-state message card.
class EmptyStatePanel extends StatelessWidget {
  const EmptyStatePanel({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.inCard = true,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool inCard;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isJetLag = isJetLagHudTheme(theme);
    final iconAccent =
        isJetLag ? JetLagPalette.textMuted : theme.colorScheme.outline;
    final body = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconFrameBadge(
            icon: icon,
            accentColor: iconAccent,
            size: 56,
            iconSize: 28,
            borderRadius: 16,
          ),
          const SizedBox(height: 14),
          Text(
            title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            style: theme.textTheme.bodySmall?.copyWith(height: 1.4),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
    if (!inCard) return body;
    return Card(margin: EdgeInsets.zero, child: body);
  }
}

/// Single-line text that scales down cleanly instead of truncating with ellipsis.
class ScaledSingleLineText extends StatelessWidget {
  const ScaledSingleLineText(
    this.text, {
    super.key,
    this.style,
  });

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text(
        text,
        maxLines: 1,
        softWrap: false,
        style: style,
      ),
    );
  }
}

/// Actionable banner displayed on Android when Location ("Allow all the time")
/// or Battery ("Unrestricted") settings block closed-app background GPS.
/// Hidden cleanly on non-Android platforms, widget tests, or once ready.
class BackgroundReadinessBanner extends StatefulWidget {
  const BackgroundReadinessBanner({
    super.key,
    this.inCard = true,
  });

  final bool inCard;

  @override
  State<BackgroundReadinessBanner> createState() =>
      _BackgroundReadinessBannerState();
}

class _BackgroundReadinessBannerState extends State<BackgroundReadinessBanner>
    with WidgetsBindingObserver {
  BackgroundLocationReadiness? _readiness;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refresh());
    }
  }

  Future<void> _refresh() async {
    final res = await BackgroundLobbyService.getBackgroundReadiness();
    if (!mounted) return;
    setState(() => _readiness = res);
  }

  @override
  Widget build(BuildContext context) {
    final r = _readiness;
    if (r == null || r.isFullyReadyForClosedAppGps) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isJetLag = isJetLagHudTheme(theme);
    final accent = isDark ? Colors.amber.shade300 : Colors.amber.shade900;
    final issues = <String>[
      if (r.needsLocationService) 'System Location is turned off.',
      if (r.needsBackgroundPermission)
        'Set Location permission to "Allow all the time" for closed-app tracking.',
      if (r.needsBatteryExemption)
        'Set Battery to "Unrestricted" so Android does not pause updates when closed.',
    ];

    final content = Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isJetLag
            ? JetLagPalette.navyElevated
            : Colors.amber.withValues(alpha: isDark ? 0.14 : 0.11),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: accent.withValues(alpha: isDark ? 0.50 : 0.40),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.shield_outlined, size: 18, color: accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Closed-App Background Setup',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: isJetLag ? Colors.white : null,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Recheck',
                visualDensity: VisualDensity.compact,
                constraints:
                    const BoxConstraints.tightFor(width: 32, height: 32),
                padding: EdgeInsets.zero,
                onPressed: _refresh,
                icon: Icon(
                  Icons.refresh,
                  size: 17,
                  color: isJetLag ? Colors.white70 : accent,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (final issue in issues)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Text(
                '• $issue',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: isJetLag ? JetLagPalette.textMuted : null,
                ),
              ),
            ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (r.needsLocationService)
                OutlinedButton.icon(
                  onPressed: BackgroundLobbyService.openLocationSourceSettings,
                  icon: const Icon(Icons.location_on_outlined, size: 16),
                  label: const Text('Location Settings'),
                ),
              if (r.needsBackgroundPermission)
                OutlinedButton.icon(
                  onPressed: BackgroundLobbyService.openAppSettings,
                  icon: const Icon(Icons.admin_panel_settings_outlined, size: 16),
                  label: const Text('App Permissions'),
                ),
              if (r.needsBatteryExemption)
                OutlinedButton.icon(
                  onPressed: BackgroundLobbyService.openBatterySettings,
                  icon: const Icon(Icons.battery_charging_full, size: 16),
                  label: const Text('Battery Settings'),
                ),
            ],
          ),
        ],
      ),
    );

    if (!widget.inCard) return content;
    return Card(
      margin: EdgeInsets.zero,
      color: isJetLag ? JetLagPalette.navy : null,
      child: content,
    );
  }
}

/// Automatically converts typed or pasted room codes to uppercase while leaving
/// pasted invite URLs (`jetlag://...` or `https://...`) untouched.
class RoomCodeTextInputFormatter extends TextInputFormatter {
  const RoomCodeTextInputFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final text = newValue.text;
    if (text.contains('://') || text.contains('/') || text.contains('?')) {
      return newValue;
    }
    final upper = text.toUpperCase();
    if (upper == text) return newValue;
    return newValue.copyWith(text: upper);
  }
}

/// Vector incognito hat-and-glasses icon used for the Hider GPS pin and HUD button.
class IncognitoPinIcon extends StatelessWidget {
  const IncognitoPinIcon({
    super.key,
    this.size = 18,
    this.color = Colors.white,
  });

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _IncognitoPinPainter(color: color),
      ),
    );
  }
}

class _IncognitoPinPainter extends CustomPainter {
  const _IncognitoPinPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 24;
    final sy = size.height / 24;

    final fillPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.9 * ((sx + sy) / 2);

    // Hat crown
    final crown = Path()
      ..moveTo(6.6 * sx, 11.2 * sy)
      ..lineTo(8.7 * sx, 4.0 * sy)
      ..lineTo(12.0 * sx, 5.2 * sy)
      ..lineTo(15.3 * sx, 4.0 * sy)
      ..lineTo(17.4 * sx, 11.2 * sy)
      ..close();
    canvas.drawPath(crown, fillPaint);

    // Hat brim
    canvas.drawLine(
      Offset(3.2 * sx, 12.0 * sy),
      Offset(20.8 * sx, 12.0 * sy),
      strokePaint,
    );

    // Glasses lenses + bridge
    final lensRadius = 2.6 * ((sx + sy) / 2);
    canvas.drawCircle(Offset(7.8 * sx, 17.0 * sy), lensRadius, strokePaint);
    canvas.drawCircle(Offset(16.2 * sx, 17.0 * sy), lensRadius, strokePaint);
    final bridge = Path()
      ..moveTo(10.3 * sx, 16.5 * sy)
      ..quadraticBezierTo(12.0 * sx, 15.2 * sy, 13.7 * sx, 16.5 * sy);
    canvas.drawPath(bridge, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _IncognitoPinPainter oldDelegate) =>
      oldDelegate.color != color;
}
