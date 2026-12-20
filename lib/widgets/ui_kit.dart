import 'package:material_ui/material_ui.dart';

/// Shared palette tokens for the JetLag HUD / Dark Blue design system.
abstract final class JetLagPalette {
  static const Color navy = Color(0xFF202F40);
  static const Color navyDeep = Color(0xFF192634);
  static const Color navyElevated = Color(0xFF283A4E);
  static const Color navyHigh = Color(0xFF30445B);
  static const Color navyHighest = Color(0xFF39506B);
  static const Color lightBlueTag = Color(0xFF334B66);

  static const Color borderSubtle = Color(0xFF38506B);
  static const Color borderStrong = Color(0xFF4E6D92);
  static const Color borderMuted = Color(0xFF6B84A0);
  static const Color borderSoft = Color(0xFF8EA4BE);

  static const Color textMuted = Color(0xFFD1D5DB);
  static const Color activeOrange = Color(0xFFF57A3C);
}

const Color jetLagNavyColor = JetLagPalette.navy;
const Color jetLagLightBlueTagColor = JetLagPalette.lightBlueTag;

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
  );
  return byColor[colorKey] = base.copyWith(
    brightness: Brightness.dark,
    colorScheme: cs,
    disabledColor: const Color(0x99FFFFFF),
    canvasColor: JetLagPalette.navyElevated,
    scaffoldBackgroundColor: JetLagPalette.lightBlueTag,
    bottomSheetTheme: base.bottomSheetTheme.copyWith(
      backgroundColor: JetLagPalette.navy,
      modalBackgroundColor: JetLagPalette.navy,
      surfaceTintColor: Colors.transparent,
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
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: JetLagPalette.borderSubtle),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: JetLagPalette.lightBlueTag,
      selectedColor: cs.primary,
      secondarySelectedColor: cs.primary,
      checkmarkColor: Colors.white,
      side: const BorderSide(color: JetLagPalette.borderStrong),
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
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: JetLagPalette.navy,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: const TextStyle(
        color: Colors.white,
        fontSize: 20,
        fontWeight: FontWeight.w700,
      ),
      contentTextStyle: const TextStyle(
        color: Color(0xFFE5E7EB),
        fontSize: 14,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: JetLagPalette.borderSubtle),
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
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: JetLagPalette.borderSubtle),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: Colors.white),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: cs.primary,
        foregroundColor: Colors.white,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: Colors.white,
        side: const BorderSide(color: JetLagPalette.borderStrong),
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
    ),
    inputDecorationTheme: base.inputDecorationTheme.copyWith(
      labelStyle: const TextStyle(color: JetLagPalette.textMuted),
      floatingLabelStyle: const TextStyle(color: Colors.white),
      hintStyle: const TextStyle(color: Color(0xFF9CA3AF)),
      suffixStyle: const TextStyle(color: JetLagPalette.textMuted),
      prefixStyle: const TextStyle(color: JetLagPalette.textMuted),
      prefixIconColor: JetLagPalette.textMuted,
      enabledBorder: const OutlineInputBorder(
        borderSide: BorderSide(color: JetLagPalette.borderStrong),
      ),
      focusedBorder: const OutlineInputBorder(
        borderSide: BorderSide(color: Colors.white, width: 1.5),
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

/// Standardized modal bottom-sheet header with icon, title, optional trailing
/// widgets, and a close button.
class SheetHeaderRow extends StatelessWidget {
  const SheetHeaderRow({
    super.key,
    required this.icon,
    required this.title,
    this.iconColor,
    this.trailing,
    this.onClose,
    this.compactClose = false,
  });

  final IconData icon;
  final Color? iconColor;
  final String title;
  final Widget? trailing;
  final VoidCallback? onClose;
  final bool compactClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Row(
      children: [
        Icon(
          icon,
          color: iconColor ?? (isDark ? Colors.white : theme.colorScheme.primary),
          size: compactClose ? 20 : 24,
        ),
        SizedBox(width: compactClose ? 10 : 8),
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: compactClose ? 16 : 18,
              fontWeight: compactClose ? FontWeight.w700 : FontWeight.w800,
              color: isDark ? Colors.white : null,
            ),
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
          icon: Icon(Icons.close, size: compactClose ? 20 : 24),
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
          top: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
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
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isJetLag = isJetLagHudTheme(theme);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 40,
              color: isJetLag ? Colors.white54 : theme.colorScheme.outline,
            ),
            const SizedBox(height: 10),
            Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              style: theme.textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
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
