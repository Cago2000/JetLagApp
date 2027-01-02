import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/geo_models.dart';
import 'ui_kit.dart';

/// Top HUD card showing remaining area, station stats, compass, and GPS controls.
class AreaStatusCard extends StatelessWidget {
  const AreaStatusCard({
    super.key,
    required this.gameAreaDefined,
    required this.analysis,
    required this.totalStationCount,
    required this.validStationCount,
    required this.isFetchingStations,
    this.mapRotationDegrees = 0.0,
    this.mapRotationListenable,
    required this.onResetNorth,
    this.onFitGameArea,
    this.onCenterGps,
    this.onCenterSeekerGps,
    this.onCenterHiderGps,
    this.showHiderGpsButton = false,
    required this.useMockGps,
    required this.isLocating,
    this.isLocatingSeeker = false,
    this.isLocatingHider = false,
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
  final ValueListenable<double>? mapRotationListenable;
  final VoidCallback onResetNorth;
  final VoidCallback? onFitGameArea;
  final VoidCallback? onCenterGps;
  final VoidCallback? onCenterSeekerGps;
  final VoidCallback? onCenterHiderGps;
  final bool showHiderGpsButton;
  final bool useMockGps;
  final bool isLocating;
  final bool isLocatingSeeker;
  final bool isLocatingHider;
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
    final isJetLag = isJetLagHudTheme(theme);
    final isDarkTextContext = theme.brightness == Brightness.dark || isJetLag;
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

    final remainingFraction = gameAreaDefined
        ? (analysis.remainingPercent / 100.0).clamp(0.0, 1.0)
        : 0.0;
    final gaugeColor = remainingFraction > 0.5
        ? (isJetLag ? JetLagPalette.liveEmerald : Colors.teal)
        : (remainingFraction > 0.2
            ? JetLagPalette.gold
            : JetLagPalette.activeOrange);

    return Card(
      elevation: 6,
      color: isJetLag ? JetLagPalette.navy : null,
      shape: isJetLag
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: const BorderSide(color: JetLagPalette.borderStrong),
            )
          : RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: BorderSide(
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6),
              ),
            ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: gameAreaDefined ? onFitGameArea : null,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                      ScaledSingleLineText(
                        gameAreaDefined
                            ? '${analysis.remainingAreaSqKm.toStringAsFixed(1)} km² area left (${analysis.remainingPercent.toStringAsFixed(1)}%)'
                            : 'No Game Area Set',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w900,
                          letterSpacing: -0.25,
                          color: primaryFg,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      if (gameAreaDefined) ...[
                        const SizedBox(height: 5),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: Container(
                            height: 4,
                            color: (isJetLag
                                    ? Colors.white
                                    : theme.colorScheme.onSurface)
                                .withValues(alpha: 0.12),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: FractionallySizedBox(
                                widthFactor: remainingFraction,
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: gaugeColor,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                      if (subtitle != null || hasRoundTime) ...[
                        const SizedBox(height: 5),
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
                                      fontWeight: FontWeight.w600,
                                      color: secondaryFg,
                                    ),
                                  ),
                                if (subtitle != null && hasRoundTime)
                                  const SizedBox(width: 8),
                                if (hasRoundTime)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: isJetLag
                                          ? JetLagPalette.navyDeep
                                          : theme.colorScheme.primary
                                              .withValues(alpha: 0.11),
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: (isJetLag
                                                ? JetLagPalette.activeOrange
                                                : theme.colorScheme.primary)
                                            .withValues(alpha: 0.55),
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.timer_outlined,
                                          size: 12,
                                          color: isJetLag
                                              ? JetLagPalette.activeOrange
                                              : theme.colorScheme.primary,
                                        ),
                                        const SizedBox(width: 4),
                                        if (clockTickListenable != null &&
                                            roundElapsedSecondsProvider != null)
                                          ListenableBuilder(
                                            listenable: clockTickListenable!,
                                            builder: (_, _) =>
                                                buildRoundTimeText(
                                              roundElapsedSecondsProvider!(),
                                            ),
                                          )
                                        else
                                          buildRoundTimeText(effectiveElapsed),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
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
                  icon: mapRotationListenable != null
                      ? ValueListenableBuilder<double>(
                          valueListenable: mapRotationListenable!,
                          builder: (_, deg, _) => Transform.rotate(
                            angle: deg * math.pi / 180.0,
                            child: _NorthCompassIcon(
                              ringColor: deg.abs() > 0.5
                                  ? (isJetLag
                                      ? JetLagPalette.gold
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
                        )
                      : Transform.rotate(
                          angle: mapRotationDegrees * math.pi / 180.0,
                          child: _NorthCompassIcon(
                            ringColor: mapRotationDegrees.abs() > 0.5
                                ? (isJetLag
                                    ? JetLagPalette.gold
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
                if (showHiderGpsButton && onCenterHiderGps != null)
                  IconButton(
                    key: const Key('map_center_hider_gps_btn'),
                    tooltip: 'Center on Hider GPS',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints.tightFor(
                      width: 34,
                      height: 34,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: isLocatingHider ? null : onCenterHiderGps,
                    icon: isLocatingHider
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: primaryFg,
                            ),
                          )
                        : _TeamGpsCenterIcon(
                            letter: 'H',
                            iconColor: isDarkTextContext
                                ? Colors.green.shade400
                                : Colors.green.shade700,
                            badgeColor: Colors.green.shade700,
                            cutoutColor: isJetLag
                                ? JetLagPalette.navy
                                : theme.colorScheme.surfaceContainerLow,
                          ),
                  ),
                if (onCenterSeekerGps != null || onCenterGps != null)
                  IconButton(
                    key: const Key('map_center_seeker_gps_btn'),
                    tooltip: 'Center on Seeker GPS',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints.tightFor(
                      width: 34,
                      height: 34,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: (isLocatingSeeker ||
                            (onCenterSeekerGps == null && isLocating))
                        ? null
                        : (onCenterSeekerGps ?? onCenterGps),
                    icon: (isLocatingSeeker ||
                            (onCenterSeekerGps == null && isLocating))
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: primaryFg,
                            ),
                          )
                        : _TeamGpsCenterIcon(
                            letter: 'S',
                            iconColor: isDarkTextContext
                                ? Colors.lightBlue.shade300
                                : Colors.blue.shade700,
                            badgeColor: Colors.blue.shade700,
                            cutoutColor: isJetLag
                                ? JetLagPalette.navy
                                : theme.colorScheme.surfaceContainerLow,
                          ),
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
                          : (isJetLag ? Colors.white : Colors.amber.shade700),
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
                            onPressed: onCenterGps ??
                                (showHiderGpsButton
                                    ? onCenterHiderGps
                                    : onCenterSeekerGps) ??
                                () {},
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

class _TeamGpsCenterIcon extends StatelessWidget {
  const _TeamGpsCenterIcon({
    required this.letter,
    required this.iconColor,
    required this.badgeColor,
    required this.cutoutColor,
  });

  final String letter;
  final Color iconColor;
  final Color badgeColor;
  final Color cutoutColor;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 28,
      height: 28,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 1,
            top: 1,
            child: Icon(
              Icons.my_location,
              size: 22,
              color: iconColor,
            ),
          ),
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: 13,
              height: 13,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: badgeColor,
                shape: BoxShape.circle,
                border: Border.all(color: cutoutColor, width: 1.3),
              ),
              child: Text(
                letter,
                textScaler: TextScaler.noScaling,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 8.5,
                  fontWeight: FontWeight.w900,
                  height: 1.0,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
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
