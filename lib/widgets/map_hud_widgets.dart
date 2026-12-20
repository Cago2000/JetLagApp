import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../models/map_layer_models.dart';
import '../models/question_models.dart';
import '../state/game_controller.dart';
import 'hider_question_dialog.dart';

const Color _jetLagHudNavy = Color(0xFF202F40);
const Color _jetLagHudActive = Color(0xFFF57A3C);
const Color jetLagNavyColor = _jetLagHudNavy;
const Color jetLagLightBlueTagColor = Color(0xFF334B66);

/// Returns true when the enclosing theme uses the JetLag dark-navy chrome.
bool isJetLagHudTheme(ThemeData theme) =>
    theme.appBarTheme.backgroundColor == _jetLagHudNavy;

bool _isJetLagHudTheme(ThemeData theme) => isJetLagHudTheme(theme);

final Expando<Map<int, ThemeData>> _jetLagDarkBlueThemeCache =
    Expando<Map<int, ThemeData>>();

/// Localized dark-blue theme used by JetLag panels, sheets, and lighter-blue tags.
ThemeData jetLagDarkBlueTheme(
  BuildContext context, {
  Color cardColor = _jetLagHudNavy,
}) {
  final base = Theme.of(context);
  final byColor = _jetLagDarkBlueThemeCache[base] ??= <int, ThemeData>{};
  final colorKey = cardColor.toARGB32();
  final existing = byColor[colorKey];
  if (existing != null) return existing;

  final cs = base.colorScheme.copyWith(
    brightness: Brightness.dark,
    surface: _jetLagHudNavy,
    surfaceContainerLowest: const Color(0xFF192634),
    surfaceContainerLow: cardColor,
    surfaceContainer: const Color(0xFF283A4E),
    surfaceContainerHigh: const Color(0xFF30445B),
    surfaceContainerHighest: const Color(0xFF39506B),
    onSurface: Colors.white,
    onSurfaceVariant: const Color(0xFFD1D5DB),
    outline: const Color(0xFF6B84A0),
    outlineVariant: const Color(0xFF38506B),
  );
  return byColor[colorKey] = base.copyWith(
    brightness: Brightness.dark,
    colorScheme: cs,
    disabledColor: const Color(0x99FFFFFF),
    canvasColor: const Color(0xFF283A4E),
    scaffoldBackgroundColor: jetLagLightBlueTagColor,
    bottomSheetTheme: base.bottomSheetTheme.copyWith(
      backgroundColor: _jetLagHudNavy,
      modalBackgroundColor: _jetLagHudNavy,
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
        color: Color(0xFFD1D5DB),
        fontSize: 12,
      ),
    ),
    iconTheme: const IconThemeData(color: Colors.white),
    cardTheme: base.cardTheme.copyWith(
      color: cardColor,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFF38506B)),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: jetLagLightBlueTagColor,
      selectedColor: cs.primary,
      secondarySelectedColor: cs.primary,
      checkmarkColor: Colors.white,
      side: const BorderSide(color: Color(0xFF4E6D92)),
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
        backgroundColor: jetLagLightBlueTagColor,
        foregroundColor: Colors.white,
        selectedBackgroundColor: cs.primary,
        selectedForegroundColor: Colors.white,
        side: const BorderSide(color: Color(0xFF4E6D92)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: _jetLagHudNavy,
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
        side: const BorderSide(color: Color(0xFF38506B)),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: _jetLagHudNavy,
      surfaceTintColor: Colors.transparent,
      iconColor: Colors.white,
      textStyle: const TextStyle(color: Colors.white, fontSize: 14),
      labelTextStyle: const WidgetStatePropertyAll(
        TextStyle(color: Colors.white, fontSize: 14),
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFF38506B)),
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
        side: const BorderSide(color: Color(0xFF4E6D92)),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return Colors.white;
        return const Color(0xFFD1D5DB);
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return cs.primary;
        return jetLagLightBlueTagColor;
      }),
      trackOutlineColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return cs.primary;
        return const Color(0xFF6B84A0);
      }),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return cs.primary;
        return Colors.transparent;
      }),
      checkColor: const WidgetStatePropertyAll(Colors.white),
      side: const BorderSide(color: Color(0xFF8EA4BE), width: 1.5),
    ),
    inputDecorationTheme: base.inputDecorationTheme.copyWith(
      labelStyle: const TextStyle(color: Color(0xFFD1D5DB)),
      floatingLabelStyle: const TextStyle(color: Colors.white),
      hintStyle: const TextStyle(color: Color(0xFF9CA3AF)),
      suffixStyle: const TextStyle(color: Color(0xFFD1D5DB)),
      prefixStyle: const TextStyle(color: Color(0xFFD1D5DB)),
      prefixIconColor: const Color(0xFFD1D5DB),
      enabledBorder: const OutlineInputBorder(
        borderSide: BorderSide(color: Color(0xFF4E6D92)),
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
    this.cardColor = _jetLagHudNavy,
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
  bool barrierDismissible = true,
}) {
  final isJetLag = isJetLagHudTheme(Theme.of(context));
  return showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    builder: (ctx) => isJetLag
        ? JetLagDarkBlueScope(
            cardColor: const Color(0xFF283A4E),
            child: Builder(builder: builder),
          )
        : Builder(builder: builder),
  );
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

/// Compact floating button that opens the terrain layer menu.
class TerrainLayerButton extends StatelessWidget {
  const TerrainLayerButton({
    super.key,
    required this.selected,
    required this.layers,
    required this.onSelected,
  });

  final MapTerrainLayer selected;
  final List<MapTerrainLayer> layers;
  final ValueChanged<MapTerrainLayer> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isJetLag = _isJetLagHudTheme(theme);
    return Material(
      elevation: 4,
      shape: const CircleBorder(),
      color: isJetLag ? _jetLagHudNavy : theme.colorScheme.surface,
      child: PopupMenuButton<MapTerrainLayer>(
        tooltip: 'Terrain layers',
        initialValue: selected,
        onSelected: onSelected,
        color: isJetLag ? _jetLagHudNavy : null,
        surfaceTintColor: isJetLag ? Colors.transparent : null,
        shape: isJetLag
            ? RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: const BorderSide(color: Color(0xFF38506B)),
              )
            : null,
        icon: Icon(
          Icons.layers,
          color: selected == MapTerrainLayer.standard
              ? (isJetLag ? Colors.white : null)
              : (isJetLag ? _jetLagHudActive : theme.colorScheme.primary),
        ),
        itemBuilder: (context) => [
          for (final layer in layers)
            if (isJetLag)
              PopupMenuItem<MapTerrainLayer>(
                value: layer,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      layer == selected ? Icons.check : Icons.layers_outlined,
                      size: 18,
                      color: layer == selected
                          ? _jetLagHudActive
                          : Colors.white70,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      layer.label,
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: layer == selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              )
            else
              CheckedPopupMenuItem<MapTerrainLayer>(
                value: layer,
                checked: layer == selected,
                child: Text(layer.label),
              ),
        ],
      ),
    );
  }
}

/// Top HUD card showing remaining area, station stats, compass, and GPS controls.
class AreaStatusCard extends StatelessWidget {
  const AreaStatusCard({
    super.key,
    required this.gameAreaDefined,
    required this.analysis,
    required this.totalStationCount,
    required this.validStationCount,
    required this.isFetchingStations,
    required this.mapRotationDegrees,
    required this.onResetNorth,
    required this.onCenterGps,
    required this.useMockGps,
    required this.isLocating,
    required this.mockGpsLocation,
    required this.mockGpsExpanded,
    required this.onToggleMockGpsExpanded,
    required this.onTapMapToMoveMock,
    this.showSyncButton = false,
    this.isSyncingLobby = false,
    this.onSyncLobby,
    this.roundElapsedSeconds,
    this.roundElapsedSecondsProvider,
    this.clockTickListenable,
    this.showRoundTime = false,
  });

  final bool gameAreaDefined;
  final RegionAnalysis analysis;
  final int totalStationCount;
  final int validStationCount;
  final bool isFetchingStations;
  final double mapRotationDegrees;
  final VoidCallback onResetNorth;
  final VoidCallback onCenterGps;
  final bool useMockGps;
  final bool isLocating;
  final GeoPoint mockGpsLocation;
  final bool mockGpsExpanded;
  final VoidCallback onToggleMockGpsExpanded;
  final VoidCallback onTapMapToMoveMock;
  final bool showSyncButton;
  final bool isSyncingLobby;
  final VoidCallback? onSyncLobby;
  final int? roundElapsedSeconds;
  final int Function()? roundElapsedSecondsProvider;
  final Listenable? clockTickListenable;
  final bool showRoundTime;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isJetLag = _isJetLagHudTheme(theme);
    final isDarkTextContext =
        theme.brightness == Brightness.dark || isJetLag;
    final primaryFg = isJetLag ? Colors.white : null;
    final secondaryFg = isJetLag ? const Color(0xFFDCE4EE) : null;
    final stationText = isFetchingStations
        ? 'Loading stations...'
        : totalStationCount > 0
            ? (gameAreaDefined
                ? '$validStationCount/$totalStationCount stations'
                : '$totalStationCount stations')
            : null;
    final subtitle = gameAreaDefined
        ? stationText
        : stationText == null
            ? 'Configure region in Game Setup'
            : 'Configure region in Game Setup • $stationText';
    final effectiveElapsed =
        roundElapsedSecondsProvider?.call() ?? roundElapsedSeconds;
    final hasRoundTime = showRoundTime && effectiveElapsed != null;
    Widget buildRoundTimeText(int secs) => Text(
          JetLagGame.formatRoundDuration(secs),
          maxLines: 1,
          softWrap: false,
          style: theme.textTheme.bodySmall?.copyWith(
            color: primaryFg,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        );

    return Card(
      elevation: 4,
      color: isJetLag ? _jetLagHudNavy : null,
      shape: isJetLag
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
            )
          : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ScaledSingleLineText(
                          gameAreaDefined
                              ? '${analysis.remainingAreaSqKm.toStringAsFixed(1)} km² area left (${analysis.remainingPercent.toStringAsFixed(1)}%)'
                              : 'No Game Area Set',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: primaryFg,
                          ),
                        ),
                        if (subtitle != null || hasRoundTime) ...[
                          const SizedBox(height: 2),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (subtitle != null)
                                    Text(
                                      subtitle,
                                      maxLines: 1,
                                      softWrap: false,
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        color: secondaryFg,
                                      ),
                                    ),
                                  if (subtitle != null && hasRoundTime)
                                    Text(
                                      ' • ',
                                      maxLines: 1,
                                      softWrap: false,
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        color: secondaryFg,
                                      ),
                                    ),
                                  if (hasRoundTime) ...[
                                    Icon(
                                      Icons.timer_outlined,
                                      size: 13,
                                      color: isJetLag
                                          ? _jetLagHudActive
                                          : theme.colorScheme.primary,
                                    ),
                                    const SizedBox(width: 3),
                                    if (clockTickListenable != null &&
                                        roundElapsedSecondsProvider != null)
                                      ListenableBuilder(
                                        listenable: clockTickListenable!,
                                        builder: (_, _) => buildRoundTimeText(
                                          roundElapsedSecondsProvider!(),
                                        ),
                                      )
                                    else
                                      buildRoundTimeText(effectiveElapsed),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                ),
                const SizedBox(width: 4),
                if (showSyncButton)
                  IconButton(
                    tooltip: 'Sync Lobby',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints.tightFor(
                      width: 36,
                      height: 36,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: isSyncingLobby ? null : onSyncLobby,
                    icon: isSyncingLobby
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: primaryFg,
                            ),
                          )
                        : Icon(Icons.sync, color: primaryFg),
                  ),
                IconButton(
                  tooltip: 'Point North',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(
                    width: 36,
                    height: 36,
                  ),
                  padding: EdgeInsets.zero,
                  onPressed: onResetNorth,
                  icon: Transform.rotate(
                    angle: mapRotationDegrees * math.pi / 180.0,
                    child: _NorthCompassIcon(
                      ringColor: mapRotationDegrees.abs() > 0.5
                          ? (isJetLag
                              ? const Color(0xFFFFBF40)
                              : theme.colorScheme.primary)
                          : (isJetLag
                              ? Colors.white
                              : theme.colorScheme.onSurfaceVariant),
                      southColor: (isJetLag
                              ? Colors.white
                              : theme.colorScheme.onSurfaceVariant)
                          .withValues(alpha: 0.45),
                    ),
                  ),
                ),
                if (!useMockGps)
                  IconButton(
                    tooltip: 'Center on GPS',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints.tightFor(
                      width: 36,
                      height: 36,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: isLocating ? null : onCenterGps,
                    icon: isLocating
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: primaryFg,
                            ),
                          )
                        : Icon(Icons.my_location, color: primaryFg),
                  ),
                if (useMockGps)
                  IconButton(
                    tooltip: 'Mock GPS Controls',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints.tightFor(
                      width: 36,
                      height: 36,
                    ),
                    padding: EdgeInsets.zero,
                      onPressed: onToggleMockGpsExpanded,
                      icon: Icon(
                        Icons.bug_report,
                        color: mockGpsExpanded
                            ? (isDarkTextContext
                                ? Colors.amber.shade300
                                : Colors.amber.shade900)
                            : (isJetLag
                                ? Colors.white
                                : Colors.amber.shade700),
                      ),
                      style: mockGpsExpanded
                          ? IconButton.styleFrom(
                              backgroundColor:
                                  Colors.amber.withValues(alpha: 0.22),
                            )
                          : null,
                    ),
                ],
              ),
              if (useMockGps && mockGpsExpanded) ...[
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.amber.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.bug_report,
                            size: 16,
                            color: isDarkTextContext
                                ? Colors.amber.shade300
                                : Colors.amber.shade900,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Mock GPS: ${mockGpsLocation.latitude.toStringAsFixed(4)}, ${mockGpsLocation.longitude.toStringAsFixed(4)}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: isDarkTextContext
                                    ? Colors.amber.shade300
                                    : Colors.amber.shade900,
                              ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _HudPillButton(
                            icon: Icons.my_location,
                            label: 'Center Map',
                            foregroundColor: primaryFg,
                            onPressed: onCenterGps,
                          ),
                          const SizedBox(width: 6),
                          _HudPillButton(
                            icon: Icons.touch_app,
                            label: 'Tap Map',
                            foregroundColor: primaryFg,
                            onPressed: onTapMapToMoveMock,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _NorthCompassIcon extends StatelessWidget {
  const _NorthCompassIcon({
    required this.ringColor,
    required this.southColor,
  });

  final Color ringColor;
  final Color southColor;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size.square(22),
      painter: _NorthCompassPainter(
        ringColor: ringColor,
        southColor: southColor,
      ),
    );
  }
}

class _NorthCompassPainter extends CustomPainter {
  const _NorthCompassPainter({
    required this.ringColor,
    required this.southColor,
  });

  final Color ringColor;
  final Color southColor;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final radius = size.shortestSide / 2 - 1.2;

    final ringPaint = Paint()
      ..color = ringColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    canvas.drawCircle(Offset(cx, cy), radius, ringPaint);

    final needleHalfWidth = radius * 0.30;
    final needleTip = radius * 0.72;

    final northPath = Path()
      ..moveTo(cx, cy - needleTip)
      ..lineTo(cx + needleHalfWidth, cy)
      ..lineTo(cx - needleHalfWidth, cy)
      ..close();
    canvas.drawPath(
      northPath,
      Paint()
        ..color = Colors.red.shade600
        ..style = PaintingStyle.fill,
    );

    final southPath = Path()
      ..moveTo(cx, cy + needleTip)
      ..lineTo(cx + needleHalfWidth, cy)
      ..lineTo(cx - needleHalfWidth, cy)
      ..close();
    canvas.drawPath(
      southPath,
      Paint()
        ..color = southColor
        ..style = PaintingStyle.fill,
    );
  }

  @override
  bool shouldRepaint(covariant _NorthCompassPainter oldDelegate) =>
      oldDelegate.ringColor != ringColor ||
      oldDelegate.southColor != southColor;
}

class _HudPillButton extends StatelessWidget {
  const _HudPillButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.foregroundColor,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final Color? foregroundColor;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        foregroundColor: foregroundColor,
        side: foregroundColor != null
            ? BorderSide(color: foregroundColor!.withValues(alpha: 0.45))
            : null,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        minimumSize: const Size(0, 30),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
      onPressed: onPressed,
      icon: Icon(icon, size: 15),
      label: Text(label, style: const TextStyle(fontSize: 12)),
    );
  }
}

/// Banner shown above the map while previewing a question overlay before sending.
class QuestionPreviewBanner extends StatelessWidget {
  const QuestionPreviewBanner({
    super.key,
    required this.previewType,
    required this.controller,
    required this.onGoBack,
    this.onRefreshGps,
  });

  final QuestionMapPreviewType previewType;
  final GameController controller;
  final VoidCallback onGoBack;
  final VoidCallback? onRefreshGps;

  String _title() {
    switch (previewType) {
      case QuestionMapPreviewType.radar:
        final r = controller.draftRadarRadiusMeters;
        if (controller.draftRadarIsCustom) {
          return r != null && r > 0
              ? 'Previewing Radar (${GeoMath.formatMeters(r)} — tap map to resize)'
              : 'Previewing Radar (tap map to set size)';
        }
        return r != null && r > 0
            ? 'Previewing Radar (${GeoMath.formatMeters(r)})'
            : 'Previewing Radar';
      case QuestionMapPreviewType.thermometer:
        final d = controller.draftThermoTargetMeters;
        return d != null && d > 0
            ? 'Previewing Thermometer (${GeoMath.formatMeters(d)})'
            : 'Previewing Thermometer';
      case QuestionMapPreviewType.measuring:
        final cat = controller.previewLandmarkCategory;
        return cat != null
            ? 'Previewing Measure: ${cat.label}'
            : 'Previewing Measure';
      case QuestionMapPreviewType.matching:
        final mode = controller.draftMatchingMode;
        if (mode == MatchingPreviewMode.district) {
          final d = controller.draftPreviewDistrict;
          return d != null
              ? 'Previewing Matching: ${d.name}'
              : 'Previewing Matching: District';
        }
        if (mode == MatchingPreviewMode.city) {
          final c = controller.draftPreviewCity;
          return c != null
              ? 'Previewing Matching: ${c.name}'
              : 'Previewing Matching: City';
        }
        if (mode == MatchingPreviewMode.transitStationNameLength) {
          return 'Previewing Matching: Station Name Length';
        }
        if (mode == MatchingPreviewMode.transitAirport) {
          return 'Previewing Matching: Commercial Airport';
        }
        final cat = controller.draftMatchingLandmarkCategory;
        return cat != null
            ? 'Previewing Matching: ${cat.label}'
            : 'Previewing Matching';
      case QuestionMapPreviewType.tentacles:
        final cat = controller.draftPreviewTentacleCategory;
        return cat != null
            ? 'Previewing Tentacles: ${cat.label}'
            : 'Previewing Tentacles';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isJetLag = _isJetLagHudTheme(theme);
    final bannerFg = isJetLag ? Colors.white : cs.onPrimaryContainer;
    return Card(
      clipBehavior: Clip.antiAlias,
      color: isJetLag ? _jetLagHudNavy : cs.primaryContainer,
      shape: isJetLag
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
            )
          : null,
      elevation: 4,
      child: InkWell(
        onTap: onGoBack,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            children: [
              Icon(
                Icons.visibility_outlined,
                size: 18,
                color: bannerFg,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ScaledSingleLineText(
                  _title(),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: bannerFg,
                  ),
                ),
              ),
              if (onRefreshGps != null) ...[
                const SizedBox(width: 4),
                IconButton.filledTonal(
                  key: const Key('preview_refresh_gps_btn'),
                  style: isJetLag
                      ? IconButton.styleFrom(
                          backgroundColor: jetLagLightBlueTagColor,
                          foregroundColor: Colors.white,
                        )
                      : null,
                  tooltip: 'Update GPS pin',
                  visualDensity: VisualDensity.compact,
                  onPressed: controller.isLocating ? null : onRefreshGps,
                  icon: controller.isLocating
                      ? SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: bannerFg,
                          ),
                        )
                      : const Icon(Icons.my_location, size: 18),
                ),
              ],
              const SizedBox(width: 4),
              IconButton.filledTonal(
                style: isJetLag
                    ? IconButton.styleFrom(
                        backgroundColor: jetLagLightBlueTagColor,
                        foregroundColor: Colors.white,
                      )
                    : null,
                tooltip: 'Return',
                visualDensity: VisualDensity.compact,
                onPressed: onGoBack,
                icon: const Icon(Icons.arrow_back, size: 18),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Crossed-"A" indicator badge shown on Curses and popups that forbid asking questions.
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

/// Banner shown above the map while placing a point or drawing a region.
class PlacementBanner extends StatelessWidget {
  const PlacementBanner({
    super.key,
    required this.tool,
    required this.controller,
    required this.onReopenRadar,
    required this.onReopenMeasuring,
    required this.onReopenSeekerTarget,
    required this.onReopenThermo,
    required this.onReopenStations,
    required this.onGameAreaSaved,
  });

  final MapPlacementTool tool;
  final GameController controller;
  final VoidCallback onReopenRadar;
  final VoidCallback onReopenMeasuring;
  final VoidCallback onReopenSeekerTarget;
  final VoidCallback onReopenThermo;
  final VoidCallback onReopenStations;
  final VoidCallback onGameAreaSaved;

  @override
  Widget build(BuildContext context) {
    String withOptionalMeters(String label, double? meters) =>
        (meters != null && meters > 0)
            ? '$label (${GeoMath.formatMeters(meters)})'
            : label;

    final prompt = switch (tool) {
      MapPlacementTool.drawGameArea =>
        'Tap map to add boundary points (${controller.draftAreaPoints.length} placed)',
      MapPlacementTool.radarCenter => withOptionalMeters(
          'Tap map to set radar',
          controller.draftRadarRadiusMeters,
        ),
      MapPlacementTool.radarEdge => withOptionalMeters(
          'Tap map to set radar size',
          controller.draftRadarRadiusMeters,
        ),
      MapPlacementTool.thermometerStart => withOptionalMeters(
          'Tap map to set point A',
          controller.draftThermoTargetMeters,
        ),
      MapPlacementTool.thermometerEnd => withOptionalMeters(
          'Tap map to set point B',
          controller.draftThermoTargetMeters,
        ),
      MapPlacementTool.measuringSeeker => 'Tap map to set seeker position',
      MapPlacementTool.measuringLandmark =>
        'Tap map to add Landmark pins (${controller.draftMeasuringLandmarks.length} added)',
      MapPlacementTool.hidingStation =>
        'Tap map to place the Hider\'s transit station',
      MapPlacementTool.customStation =>
        'Tap map to add custom stations (${controller.activeGame.customStations.length} saved)',
      MapPlacementTool.mockGps => 'Tap map to move the Mock GPS location',
      MapPlacementTool.seekerGroupGps =>
        'Tap map to set Seeker Group GPS (Mock Debug)',
      MapPlacementTool.hiderGroupGps =>
        'Tap map to set Hider Group GPS (Mock Debug)',
      MapPlacementTool.none => '',
    };

    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isJetLag = _isJetLagHudTheme(theme);
    final bannerFg = isJetLag ? Colors.white : cs.onPrimaryContainer;
    final promptStyle = theme.textTheme.bodyMedium?.copyWith(
          fontWeight: FontWeight.w600,
          color: bannerFg,
        );

    Widget returnButton(VoidCallback onReturn) => IconButton.filledTonal(
          style: isJetLag
              ? IconButton.styleFrom(
                  backgroundColor: jetLagLightBlueTagColor,
                  foregroundColor: Colors.white,
                )
              : null,
          tooltip: 'Return',
          visualDensity: VisualDensity.compact,
          onPressed: () {
            controller.setActiveTool(MapPlacementTool.none);
            onReturn();
          },
          icon: const Icon(Icons.arrow_back, size: 18),
        );

    final isMultiActionTool = tool == MapPlacementTool.drawGameArea ||
        tool == MapPlacementTool.measuringLandmark ||
        tool == MapPlacementTool.customStation;

    final Widget singleTrailingAction = switch (tool) {
      MapPlacementTool.radarCenter ||
      MapPlacementTool.radarEdge => returnButton(onReopenRadar),
      MapPlacementTool.thermometerStart ||
      MapPlacementTool.thermometerEnd => returnButton(onReopenThermo),
      MapPlacementTool.measuringSeeker => returnButton(onReopenSeekerTarget),
      _ => TextButton(
          style: TextButton.styleFrom(
            foregroundColor: isJetLag ? Colors.white : null,
            visualDensity: VisualDensity.compact,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: const EdgeInsets.symmetric(horizontal: 8),
          ),
          onPressed: controller.cancelPlacement,
          child: const Text('Cancel', maxLines: 1, softWrap: false),
        ),
    };

    final actionTextStyle =
        isJetLag ? TextButton.styleFrom(foregroundColor: Colors.white) : null;

    return Card(
      color: isJetLag ? _jetLagHudNavy : cs.primaryContainer,
      shape: isJetLag
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
            )
          : null,
      elevation: 4,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 12,
          vertical: isMultiActionTool ? 8 : 6,
        ),
        child: isMultiActionTool
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(prompt, style: promptStyle),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    alignment: WrapAlignment.end,
                    children: [
                      if (tool == MapPlacementTool.drawGameArea) ...[
                        TextButton.icon(
                          style: actionTextStyle,
                          onPressed: controller.draftAreaPoints.isEmpty
                              ? null
                              : controller.undoDraftAreaPoint,
                          icon: const Icon(Icons.undo, size: 18),
                          label: const Text('Undo Pin'),
                        ),
                        TextButton(
                          style: actionTextStyle,
                          onPressed: controller.draftAreaPoints.isEmpty
                              ? null
                              : controller.clearDraftAreaPoints,
                          child: const Text('Clear'),
                        ),
                        FilledButton.icon(
                          onPressed: controller.draftAreaPoints.length < 3
                              ? null
                              : () async {
                                  await controller.saveDraftGameArea();
                                  onGameAreaSaved();
                                },
                          icon: const Icon(Icons.check, size: 18),
                          label: const Text('Save Area'),
                        ),
                      ],
                      if (tool == MapPlacementTool.measuringLandmark)
                        FilledButton.icon(
                          onPressed: () {
                            controller.setActiveTool(MapPlacementTool.none);
                            onReopenMeasuring();
                          },
                          icon: const Icon(Icons.check, size: 18),
                          label: const Text('Done Adding'),
                        ),
                      if (tool == MapPlacementTool.customStation)
                        FilledButton.icon(
                          onPressed: () {
                            controller.setActiveTool(MapPlacementTool.none);
                            onReopenStations();
                          },
                          icon: const Icon(Icons.check, size: 18),
                          label: const Text('Done Adding'),
                        ),
                      TextButton(
                        style: actionTextStyle,
                        onPressed: controller.cancelPlacement,
                        child: const Text('Cancel'),
                      ),
                    ],
                  ),
                ],
              )
            : Row(
                children: [
                  Icon(
                    Icons.touch_app,
                    size: 18,
                    color: bannerFg,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ScaledSingleLineText(
                      prompt,
                      style: promptStyle,
                    ),
                  ),
                  const SizedBox(width: 4),
                  singleTrailingAction,
                ],
              ),
      ),
    );
  }
}

/// Compact button inside the bottom Seeker action bar.
class MapActionButton extends StatelessWidget {
  const MapActionButton({
    super.key,
    required this.icon,
    required this.label,
    this.onPressed,
    this.foregroundColor,
    this.isBlocked = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final Color? foregroundColor;
  final bool isBlocked;

  @override
  Widget build(BuildContext context) {
    final Widget iconWidget = isBlocked
        ? SizedBox.square(
            dimension: 24,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Icon(icon, size: 18, color: foregroundColor),
                const Icon(
                  Icons.block,
                  size: 24,
                  color: Color(0xFFFF4D4F),
                ),
              ],
            ),
          )
        : Icon(icon, size: 22, color: foregroundColor);

    return InkWell(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            iconWidget,
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: foregroundColor,
                    ),
                maxLines: 1,
                softWrap: false,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Top countdown / held-GPS banner displayed above the map while a question awaits reveal.
class QuestionWaitBanner extends StatelessWidget {
  const QuestionWaitBanner({
    super.key,
    required this.controller,
  });

  final GameController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([controller, controller.clockTickListenable]),
      builder: (context, _) => _buildBanner(context),
    );
  }

  Widget _buildBanner(BuildContext context) {
    final secs = controller.questionWaitRemainingSeconds;
    final mins = (secs ~/ 60).toString().padLeft(2, '0');
    final rem = (secs % 60).toString().padLeft(2, '0');
    final canReveal = controller.activeGame.role == PlayerRole.hider;
    final pendingQuestion = controller.activeGame.questions
        .where((q) => q.isWaitingForAnswer)
        .firstOrNull;
    final isPhotoWait = pendingQuestion is PhotoQuestion;
    final isHeldForGpsOnly = secs <= 0 && controller.hasQuestionHeldForGps;

    final theme = Theme.of(context);
    final isJetLag = _isJetLagHudTheme(theme);
    final isDark = theme.brightness == Brightness.dark;
    final bannerBg = (isJetLag || isDark)
        ? jetLagLightBlueTagColor
        : Colors.lightBlue.shade100;
    final bannerFg =
        (isJetLag || isDark) ? Colors.white : Colors.lightBlue.shade900;

    return Card(
      color: bannerBg,
      shape: (isJetLag || isDark)
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
            )
          : null,
      elevation: 3,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          children: [
            Icon(
              isHeldForGpsOnly
                  ? Icons.gps_off
                  : (isPhotoWait ? Icons.photo_camera : Icons.hourglass_top),
              size: 19,
              color: bannerFg,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: ScaledSingleLineText(
                isHeldForGpsOnly
                    ? 'Question held — waiting for Hider GPS'
                    : (isPhotoWait
                        ? 'Photo timer: $mins:$rem'
                        : 'Waiting for answer: $mins:$rem'),
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: bannerFg,
                ),
              ),
            ),
            if (canReveal && controller.hasPendingQuestionAnswer)
              TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: bannerFg,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () {
                  if (pendingQuestion != null) {
                    showHiderQuestionPopup(
                      context,
                      controller,
                      pendingQuestion,
                    );
                  } else {
                    controller.revealPendingQuestionAnswersNow();
                  }
                },
                child: const Text(
                  'Answer',
                  maxLines: 1,
                  softWrap: false,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
