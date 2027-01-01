import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../models/map_layer_models.dart';
import '../models/question_models.dart';
import '../state/game_controller.dart';
import 'hider_question_dialog.dart';
import 'hiding_timer_screen.dart';
import 'ui_kit.dart';

export 'curse_widgets.dart' show CurseCastingCostBox, NoQuestionsBlockedIcon;
export 'map_area_status_card.dart' show AreaStatusCard;
export 'ui_kit.dart';

/// Compact floating button that opens the terrain layer menu upwards so it
/// stays clear of the bottom questions panel.
class TerrainLayerButton extends StatelessWidget {
  const TerrainLayerButton({
    super.key,
    required this.selected,
    required this.layers,
    required this.onSelected,
  });

  static const double _menuItemHeight = 48.0;
  static const double _menuVerticalPadding = 8.0;
  static const double _menuGap = 8.0;

  final MapTerrainLayer selected;
  final List<MapTerrainLayer> layers;
  final ValueChanged<MapTerrainLayer> onSelected;

  static IconData _iconForLayer(MapTerrainLayer layer) => switch (layer) {
        MapTerrainLayer.standard => Icons.map_outlined,
        MapTerrainLayer.satellite => Icons.satellite_alt,
        MapTerrainLayer.simple => Icons.grid_view_outlined,
        MapTerrainLayer.seaLevel => Icons.terrain,
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isJetLag = isJetLagHudTheme(theme);
    final menuHeight =
        layers.length * _menuItemHeight + _menuVerticalPadding * 2;
    return Material(
      elevation: 4,
      shape: const CircleBorder(),
      color: isJetLag ? JetLagPalette.navy : theme.colorScheme.surface,
      child: PopupMenuButton<MapTerrainLayer>(
        tooltip: 'Terrain layers',
        initialValue: selected,
        position: PopupMenuPosition.over,
        offset: Offset(0, -(menuHeight + _menuGap)),
        menuPadding:
            const EdgeInsets.symmetric(vertical: _menuVerticalPadding),
        onSelected: onSelected,
        color: isJetLag ? JetLagPalette.navy : null,
        surfaceTintColor: isJetLag ? Colors.transparent : null,
        shape: isJetLag
            ? RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: const BorderSide(color: JetLagPalette.borderSubtle),
              )
            : null,
        icon: Icon(
          Icons.layers,
          color: selected == MapTerrainLayer.standard
              ? (isJetLag ? Colors.white : null)
              : (isJetLag
                  ? JetLagPalette.activeOrange
                  : theme.colorScheme.primary),
        ),
        itemBuilder: (context) => [
          for (final layer in layers)
            if (isJetLag)
              PopupMenuItem<MapTerrainLayer>(
                height: _menuItemHeight,
                value: layer,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      layer == selected ? Icons.check : _iconForLayer(layer),
                      size: 18,
                      color: layer == selected
                          ? JetLagPalette.activeOrange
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
                height: _menuItemHeight,
                value: layer,
                checked: layer == selected,
                child: Text(layer.label),
              ),
        ],
      ),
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
    final isJetLag = isJetLagHudTheme(theme);
    final bannerFg = isJetLag ? Colors.white : cs.onPrimaryContainer;
    return Card(
      clipBehavior: Clip.antiAlias,
      color: isJetLag ? JetLagPalette.navy : cs.primaryContainer,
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
    required this.onGameAreaSaved,
  });

  final MapPlacementTool tool;
  final GameController controller;
  final VoidCallback onReopenRadar;
  final VoidCallback onReopenMeasuring;
  final VoidCallback onReopenSeekerTarget;
  final VoidCallback onReopenThermo;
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
      MapPlacementTool.mockGps => 'Tap map to move the Mock GPS location',
      MapPlacementTool.seekerGroupGps =>
        'Tap map to set Seeker Group GPS (Mock Debug)',
      MapPlacementTool.hiderGroupGps =>
        'Tap map to set Hider Group GPS (Mock Debug)',
      MapPlacementTool.none => '',
    };

    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isJetLag = isJetLagHudTheme(theme);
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
        tool == MapPlacementTool.measuringLandmark;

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
      color: isJetLag ? JetLagPalette.navy : cs.primaryContainer,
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

/// Compact button inside the bottom Seeker command deck.
class MapActionButton extends StatelessWidget {
  const MapActionButton({
    super.key,
    required this.icon,
    required this.label,
    this.onPressed,
    this.foregroundColor,
    this.accentColor,
    this.isBlocked = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final Color? foregroundColor;
  final Color? accentColor;
  final bool isBlocked;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isJetLag = isJetLagHudTheme(theme);
    final isDark = isJetLag || theme.brightness == Brightness.dark;
    final tileAccent = isBlocked
        ? (isDark ? Colors.grey.shade400 : Colors.grey.shade500)
        : (accentColor ??
            (isJetLag ? JetLagPalette.activeOrange : theme.colorScheme.primary));
    final effectiveLabelColor = isBlocked
        ? (isDark ? Colors.grey.shade400 : Colors.grey.shade600)
        : foregroundColor;
    final Widget iconWidget = Container(
      width: 34,
      height: 28,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: isBlocked
            ? Colors.grey.withValues(alpha: isDark ? 0.16 : 0.12)
            : tileAccent.withValues(alpha: isJetLag ? 0.22 : 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isBlocked
              ? Colors.grey.withValues(alpha: isDark ? 0.34 : 0.30)
              : tileAccent.withValues(alpha: isJetLag ? 0.52 : 0.28),
        ),
      ),
      child: Icon(
        icon,
        size: 18,
        color: tileAccent,
      ),
    );

    final content = InkWell(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 2),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            iconWidget,
            const SizedBox(height: 3),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  fontSize: 10.5,
                  color: effectiveLabelColor,
                ),
                maxLines: 1,
                softWrap: false,
              ),
            ),
          ],
        ),
      ),
    );

    return isBlocked ? Opacity(opacity: 0.58, child: content) : content;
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
    final formattedTime = formatMmSs(secs);
    final canReveal = controller.activeGame.role == PlayerRole.hider;
    final pendingQuestion = controller.activeGame.questions
        .where((q) => q.isWaitingForAnswer)
        .firstOrNull;
    final isPhotoWait = pendingQuestion is PhotoQuestion;
    final isHeldForGpsOnly = secs <= 0 && controller.hasQuestionHeldForGps;

    final theme = Theme.of(context);
    final isJetLag = isJetLagHudTheme(theme);
    final isDark = theme.brightness == Brightness.dark;
    final bannerColors = infoBannerColors(theme);
    final bannerBg = bannerColors.background;
    final bannerFg = bannerColors.foreground;

    return Card(
      color: bannerBg,
      shape: (isJetLag || isDark)
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: Colors.white.withValues(alpha: 0.18)),
            )
          : RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: Colors.lightBlue.shade200),
            ),
      elevation: 4,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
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
                        ? 'Photo timer: $formattedTime'
                        : 'Waiting for answer: $formattedTime'),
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

/// Compact countdown banner displayed over the Map during the Hiding Period so
/// both teams can inspect the map, stations, and question previews while riding
/// transit. Shows a Skip button only when Debug Mode is enabled.
class HidingPeriodBanner extends StatelessWidget {
  const HidingPeriodBanner({
    super.key,
    required this.controller,
  });

  final GameController controller;

  Future<void> _confirmSkipHiding(BuildContext context) async {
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
        final formattedTime = HidingTimerScreen.formatDuration(remaining);
        final theme = Theme.of(context);
        final isJetLag = isJetLagHudTheme(theme);
        final isDark = theme.brightness == Brightness.dark;
        final accent =
            isJetLag ? JetLagPalette.activeOrange : Colors.deepOrange.shade700;
        final fg = (isJetLag || isDark) ? Colors.white : Colors.deepOrange.shade900;

        return Card(
          key: const Key('hiding_period_banner'),
          color: isJetLag
              ? JetLagPalette.navy
              : (isDark
                  ? Colors.deepOrange.shade900.withValues(alpha: 0.45)
                  : Colors.orange.shade50),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(
              color: accent.withValues(alpha: (isJetLag || isDark) ? 0.7 : 0.45),
              width: 1.2,
            ),
          ),
          elevation: 4,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            child: Row(
              children: [
                Icon(
                  Icons.directions_run_rounded,
                  size: 19,
                  color: accent,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ScaledSingleLineText(
                    'Hiding Timer: $formattedTime',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: fg,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                if (controller.isDebugModeEnabled)
                  TextButton(
                    key: const Key('hiding_skip_btn'),
                    style: TextButton.styleFrom(
                      foregroundColor:
                          (isJetLag || isDark) ? Colors.red.shade200 : Colors.red.shade700,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () => _confirmSkipHiding(context),
                    child: const Text(
                      'Skip?',
                      maxLines: 1,
                      softWrap: false,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Compact status banner displayed over the Map for Seekers while the Hider is
/// picking their Hiding Zone, letting Seekers stay on the Map and preview
/// questions instead of being locked on a full-screen blocker page.
class SelectingHidingZoneBanner extends StatelessWidget {
  const SelectingHidingZoneBanner({
    super.key,
    required this.controller,
  });

  final GameController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isJetLag = isJetLagHudTheme(theme);
    final isDark = theme.brightness == Brightness.dark;
    final accent =
        isJetLag ? JetLagPalette.activeOrange : Colors.deepOrange.shade700;
    final fg = (isJetLag || isDark) ? Colors.white : Colors.deepOrange.shade900;

    return Card(
      key: const Key('selecting_zone_banner'),
      color: isJetLag
          ? JetLagPalette.navy
          : (isDark
              ? Colors.deepOrange.shade900.withValues(alpha: 0.45)
              : Colors.orange.shade50),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: accent.withValues(alpha: (isJetLag || isDark) ? 0.7 : 0.45),
          width: 1.2,
        ),
      ),
      elevation: 4,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        child: Row(
          children: [
            Icon(
              Icons.train_rounded,
              size: 19,
              color: accent,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: ScaledSingleLineText(
                'Hider is selecting Hiding Zone…',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: fg,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
