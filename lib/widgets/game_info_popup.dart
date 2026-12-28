import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../models/question_models.dart';
import '../state/game_controller.dart';
import 'gps_info_popup.dart';
import 'ui_kit.dart';

/// Shows a slide-up info sheet summarizing the active game's setup, rules,
/// loaded map data, and enabled question categories.
Future<void> showGameInfoPopup(
  BuildContext context,
  GameController controller,
) =>
    showThemedBottomSheet<void>(
      context: context,
      cardColor: JetLagPalette.navyElevated,
      builder: (_) => _GameInfoSheet(controller: controller),
    );

class _GameInfoSheet extends StatelessWidget {
  const _GameInfoSheet({required this.controller});

  final GameController controller;

  String _formatRegionLabel(JetLagGame game) {
    final names = [
      for (final r in game.selectedRegions)
        if (r.name.trim().isNotEmpty) r.name.trim(),
    ];
    if (names.isNotEmpty) return names.join(', ');
    if (game.hasGameArea) return 'Custom Area';
    return 'Not set';
  }

  String _formatLoadedData(JetLagGame game) {
    final parts = <String>[
      '${game.activeStations.length} ${game.activeStations.length == 1 ? 'station' : 'stations'}',
      if (game.districts.isNotEmpty)
        '${game.districts.length} ${game.districts.length == 1 ? 'district' : 'districts'}',
      if (game.railTracks.isNotEmpty) 'Rail tracks',
      if (game.hasElevationGrid) 'Sea level',
    ];
    return parts.join(' • ');
  }

  String _formatEnabledQuestions(JetLagGame game) {
    final parts = <String>[];
    for (final type in QuestionType.values) {
      final count = game
          .availableCatalogItemsForType(type)
          .where((item) => game.isQuestionKeyEnabled(item.key))
          .length;
      if (count > 0) {
        parts.add('${type.label} ($count)');
      }
    }
    return parts.isEmpty ? 'None' : parts.join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isJetLag = isJetLagHudTheme(theme);
    final mq = MediaQuery.of(context);
    final systemBottom = mq.viewInsets.bottom > 0 ? 0.0 : mq.viewPadding.bottom;

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final game = controller.activeGame;
        final accent =
            isJetLag ? JetLagPalette.activeOrange : theme.colorScheme.primary;
        final hidingMins = game.effectiveHidingPeriodMinutes;
        final hidingTimeLabel = hidingMins >= 60 && hidingMins % 60 == 0
            ? '${hidingMins ~/ 60} ${hidingMins ~/ 60 == 1 ? 'hour' : 'hours'} ($hidingMins min)'
            : '$hidingMins min';

        return Padding(
          key: const Key('game_info_popup_sheet'),
          padding: EdgeInsets.fromLTRB(
            16,
            10,
            12,
            mq.viewInsets.bottom + systemBottom + 20,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SheetDragHandle(),
                SheetHeaderRow(
                  icon: Icons.info_outline,
                  iconColor: accent,
                  title: 'Game Information',
                  compactClose: true,
                ),
                const SizedBox(height: 6),
                PinInfoRow(
                  icon: Icons.sports_esports_outlined,
                  label: 'Game',
                  value: game.name,
                  emphasize: true,
                ),
                PinInfoRow(
                  icon: Icons.map_outlined,
                  label: 'Region',
                  value: _formatRegionLabel(game),
                ),
                PinInfoRow(
                  icon: Icons.straighten,
                  label: 'Game Size',
                  value: game.size.label,
                ),
                PinInfoRow(
                  icon: Icons.flag_outlined,
                  label: 'Status',
                  value: 'Round ${game.roundNumber} • ${game.phase.label}',
                ),
                PinInfoRow(
                  icon: Icons.timer_outlined,
                  label: 'Hiding Time',
                  value: hidingTimeLabel,
                ),
                PinInfoRow(
                  icon: Icons.radar,
                  label: 'Hiding Zone Radius',
                  value: GeoMath.formatMeters(
                    game.effectiveHidingZoneRadiusMeters,
                  ),
                ),
                PinInfoRow(
                  icon: Icons.bolt_outlined,
                  label: 'Expert Mode',
                  value: game.expertModeEnabled
                      ? 'On (2x cost on negative Radar/Thermo/Matching)'
                      : 'Off',
                ),
                PinInfoRow(
                  icon: Icons.layers_outlined,
                  label: 'Loaded Data',
                  value: _formatLoadedData(game),
                ),
                PinInfoRow(
                  icon: Icons.quiz_outlined,
                  label: 'Enabled Questions',
                  value: _formatEnabledQuestions(game),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
