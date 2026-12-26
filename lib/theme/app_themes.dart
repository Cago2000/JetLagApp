import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../widgets/ui_kit.dart';

/// Builds [ThemeData] and matching [SystemUiOverlayStyle] for each
/// [AppThemeMode] supported by the app.
abstract final class AppThemes {
  static SystemUiOverlayStyle systemOverlayStyleForMode(AppThemeMode mode) =>
      switch (mode) {
        AppThemeMode.light => const SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: Brightness.dark,
            statusBarBrightness: Brightness.light,
            systemNavigationBarColor: Color(0xFFF3F6FA),
            systemNavigationBarIconBrightness: Brightness.dark,
            systemNavigationBarContrastEnforced: false,
          ),
        AppThemeMode.dark => const SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: Brightness.light,
            statusBarBrightness: Brightness.dark,
            systemNavigationBarColor: Color(0xFF1B272C),
            systemNavigationBarIconBrightness: Brightness.light,
            systemNavigationBarContrastEnforced: false,
          ),
        AppThemeMode.jetLag => const SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: Brightness.light,
            statusBarBrightness: Brightness.dark,
            systemNavigationBarColor: JetLagPalette.navy,
            systemNavigationBarDividerColor: JetLagPalette.navy,
            systemNavigationBarIconBrightness: Brightness.light,
            systemNavigationBarContrastEnforced: false,
          ),
      };

  static NavigationBarThemeData _buildNavigationBarTheme({
    required Color backgroundColor,
    required Color indicatorColor,
    required Color selectedIconColor,
    required Color unselectedIconColor,
    required Color selectedLabelColor,
    required Color unselectedLabelColor,
  }) =>
      NavigationBarThemeData(
        height: 68,
        backgroundColor: backgroundColor,
        indicatorColor: indicatorColor,
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? selectedIconColor : unselectedIconColor,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            letterSpacing: 0.1,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? selectedLabelColor : unselectedLabelColor,
          );
        }),
      );

  static ThemeData buildThemeForMode(AppThemeMode mode) {
    // Signature Jet Lag / lifack.ch palette via JetLagPalette + golden yellow #FFBF40.
    const jetLagNavy = JetLagPalette.navy;
    const jetLagOrange = JetLagPalette.activeOrange;
    const jetLagGold = Color(0xFFFFBF40);

    final sharedFilledButtonTheme = FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    );
    final sharedOutlinedButtonTheme = OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    );
    final sharedInputTheme = InputDecorationTheme(
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    );
    const sharedBottomSheetTheme = BottomSheetThemeData(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    );

    switch (mode) {
      case AppThemeMode.light:
        final lightCs = ColorScheme.fromSeed(
          seedColor: const Color(0xFF0D5C54),
          brightness: Brightness.light,
        ).copyWith(
          primary: const Color(0xFF0B5D56),
          onPrimary: Colors.white,
          primaryContainer: const Color(0xFFCDE6E2),
          onPrimaryContainer: const Color(0xFF073632),
          secondary: const Color(0xFF3A5F5A),
          secondaryContainer: const Color(0xFFD7E8E5),
          onSecondaryContainer: const Color(0xFF10312D),
        );
        return ThemeData(
          colorScheme: lightCs,
          cardTheme: CardThemeData(
            elevation: 1,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(
                color: lightCs.outlineVariant.withValues(alpha: 0.6),
              ),
            ),
          ),
          filledButtonTheme: sharedFilledButtonTheme,
          outlinedButtonTheme: sharedOutlinedButtonTheme,
          inputDecorationTheme: sharedInputTheme,
          bottomSheetTheme: sharedBottomSheetTheme,
          dialogTheme: DialogThemeData(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
            ),
          ),
          appBarTheme: AppBarTheme(
            systemOverlayStyle: systemOverlayStyleForMode(AppThemeMode.light),
          ),
          useMaterial3: true,
        );
      case AppThemeMode.dark:
        final cs = ColorScheme.fromSeed(
          seedColor: const Color(0xFF2DD4BF),
          brightness: Brightness.dark,
        ).copyWith(
          primary: const Color(0xFF2DD4BF),
          onPrimary: const Color(0xFF042F2E),
          primaryContainer: const Color(0xFF115E59),
          onPrimaryContainer: const Color(0xFFCCFBF1),
          surface: const Color(0xFF101619),
          surfaceContainerLowest: const Color(0xFF0B1012),
          surfaceContainerLow: const Color(0xFF162024),
          surfaceContainer: const Color(0xFF1B272C),
          surfaceContainerHigh: const Color(0xFF223037),
          onSurface: const Color(0xFFF1F5F9),
          onSurfaceVariant: const Color(0xFFCBD5E1),
        );
        return ThemeData(
          colorScheme: cs,
          scaffoldBackgroundColor: cs.surface,
          cardTheme: CardThemeData(
            color: cs.surfaceContainerLow,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(
                color: cs.outlineVariant.withValues(alpha: 0.35),
              ),
            ),
          ),
          filledButtonTheme: sharedFilledButtonTheme,
          outlinedButtonTheme: sharedOutlinedButtonTheme,
          inputDecorationTheme: sharedInputTheme,
          bottomSheetTheme: sharedBottomSheetTheme,
          dialogTheme: DialogThemeData(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
            ),
          ),
          appBarTheme: AppBarTheme(
            backgroundColor: cs.surfaceContainer,
            foregroundColor: cs.onSurface,
            systemOverlayStyle: systemOverlayStyleForMode(AppThemeMode.dark),
          ),
          navigationBarTheme: _buildNavigationBarTheme(
            backgroundColor: cs.surfaceContainer,
            indicatorColor: cs.primaryContainer,
            selectedIconColor: cs.onPrimaryContainer,
            unselectedIconColor: cs.onSurfaceVariant,
            selectedLabelColor: cs.onSurface,
            unselectedLabelColor: cs.onSurfaceVariant,
          ),
          useMaterial3: true,
        );
      case AppThemeMode.jetLag:
        final cs = ColorScheme.fromSeed(
          seedColor: jetLagOrange,
          brightness: Brightness.light,
        ).copyWith(
          primary: jetLagOrange,
          onPrimary: Colors.white,
          secondary: jetLagNavy,
          onSecondary: Colors.white,
          tertiary: jetLagGold,
          onTertiary: const Color(0xFF1A2634),
          primaryContainer: const Color(0xFFFFE082),
          onPrimaryContainer: const Color(0xFF1A2634),
          secondaryContainer: const Color(0xFFFED7AA),
          onSecondaryContainer: const Color(0xFF431407),
          surface: const Color(0xFFF3F6FA),
          surfaceContainerLowest: Colors.white,
          surfaceContainerLow: Colors.white,
          surfaceContainer: const Color(0xFFE7EEF6),
          surfaceContainerHigh: const Color(0xFFDCE6F2),
          onSurface: const Color(0xFF141E2B),
          onSurfaceVariant: const Color(0xFF334155),
        );
        return ThemeData(
          colorScheme: cs,
          scaffoldBackgroundColor: JetLagPalette.canvas,
          cardTheme: CardThemeData(
            color: Colors.white,
            surfaceTintColor: Colors.transparent,
            elevation: 2,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: const BorderSide(color: Color(0xFFCBD5E1)),
            ),
          ),
          filledButtonTheme: sharedFilledButtonTheme,
          outlinedButtonTheme: sharedOutlinedButtonTheme,
          inputDecorationTheme: sharedInputTheme,
          bottomSheetTheme: sharedBottomSheetTheme,
          appBarTheme: AppBarTheme(
            backgroundColor: jetLagNavy,
            foregroundColor: Colors.white,
            elevation: 0,
            scrolledUnderElevation: 0,
            shape: const Border(
              bottom: BorderSide(color: JetLagPalette.borderSubtle, width: 1),
            ),
            systemOverlayStyle: systemOverlayStyleForMode(AppThemeMode.jetLag),
          ),
          dialogTheme: DialogThemeData(
            backgroundColor: jetLagNavy,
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
            color: jetLagNavy,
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
          snackBarTheme: SnackBarThemeData(
            backgroundColor: jetLagNavy,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: JetLagPalette.borderSubtle),
            ),
            contentTextStyle: const TextStyle(color: Colors.white),
            actionTextColor: jetLagOrange,
          ),
          navigationBarTheme: _buildNavigationBarTheme(
            backgroundColor: jetLagNavy,
            indicatorColor: jetLagOrange,
            selectedIconColor: Colors.white,
            unselectedIconColor: const Color(0xFFDCE4EE),
            selectedLabelColor: jetLagOrange,
            unselectedLabelColor: const Color(0xFFDCE4EE),
          ),
          useMaterial3: true,
        );
    }
  }
}
