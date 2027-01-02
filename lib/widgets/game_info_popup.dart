import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../models/question_models.dart';
import '../state/game_controller.dart';
import 'game_rules_guide_screen.dart';
import 'gps_info_popup.dart';
import 'ui_kit.dart';

/// Shows a slide-up info sheet summarizing the active game's setup, rules,
/// loaded map data, and enabled questions (including photo requirements).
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

  static IconData _iconForType(QuestionType type) => switch (type) {
        QuestionType.radar => Icons.radar,
        QuestionType.thermometer => Icons.thermostat,
        QuestionType.measuring => Icons.straighten,
        QuestionType.matching => Icons.compare_arrows,
        QuestionType.tentacles => Icons.hub,
        QuestionType.photo => Icons.photo_camera,
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isJetLag = isJetLagHudTheme(theme);
    final isDark = theme.brightness == Brightness.dark;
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
        final enabledByType = <({
          QuestionType type,
          List<QuestionCatalogItem> items,
        })>[
          for (final type in QuestionType.values)
            if (game
                .availableCatalogItemsForType(type)
                .any((item) => game.isQuestionKeyEnabled(item.key)))
              (
                type: type,
                items: game
                    .availableCatalogItemsForType(type)
                    .where((item) => game.isQuestionKeyEnabled(item.key))
                    .toList(),
              ),
        ];

        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: mq.size.height * 0.84),
          child: Padding(
            key: const Key('game_info_popup_sheet'),
            padding: EdgeInsets.fromLTRB(
              16,
              10,
              12,
              mq.viewInsets.bottom + systemBottom + 20,
            ),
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
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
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
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      key: const Key('game_info_open_rules_btn'),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        minimumSize: const Size(0, 32),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () {
                        appHapticSelection();
                        openGameRulesGuideScreen(
                          context,
                          controller: controller,
                        );
                      },
                      icon: const Icon(Icons.menu_book_outlined, size: 16),
                      label: const Text('Rules & Strategy Guide'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(
                        Icons.quiz_outlined,
                        size: 16,
                        color: isJetLag
                            ? JetLagPalette.textMuted
                            : theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Enabled Questions',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: isJetLag ? Colors.white : null,
                          ),
                        ),
                      ),
                      Text(
                        '${game.enabledQuestionCount}/${game.availableCatalogItems.length} enabled',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: isJetLag
                              ? JetLagPalette.textMuted
                              : theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (enabledByType.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Text(
                        'No questions enabled.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: isJetLag
                              ? JetLagPalette.textMuted
                              : theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  else
                    for (var i = 0; i < enabledByType.length; i++) ...[
                      if (i > 0) const SizedBox(height: 6),
                      _EnabledQuestionTypeCard(
                        type: enabledByType[i].type,
                        items: enabledByType[i].items,
                        costRule:
                            game.effectiveCardDrawRule(enabledByType[i].type),
                        icon: _iconForType(enabledByType[i].type),
                        isJetLag: isJetLag,
                        isDark: isDark,
                        accent: accent,
                      ),
                    ],
                      ],
                    ),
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

class _EnabledQuestionTypeCard extends StatelessWidget {
  const _EnabledQuestionTypeCard({
    required this.type,
    required this.items,
    required this.costRule,
    required this.icon,
    required this.isJetLag,
    required this.isDark,
    required this.accent,
  });

  final QuestionType type;
  final List<QuestionCatalogItem> items;
  final String costRule;
  final IconData icon;
  final bool isJetLag;
  final bool isDark;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mutedColor = isJetLag
        ? JetLagPalette.textMuted
        : theme.colorScheme.onSurfaceVariant;
    final cardBg = isJetLag
        ? JetLagPalette.navy
        : (isDark
            ? theme.colorScheme.surfaceContainerHigh
            : theme.colorScheme.surfaceContainerLowest);
    final borderColor = isJetLag
        ? Colors.white.withValues(alpha: 0.14)
        : theme.colorScheme.outlineVariant;

    return Material(
      color: cardBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: borderColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: theme.copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          key: Key('game_info_questions_${type.name}'),
          tilePadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
          dense: true,
          visualDensity: VisualDensity.compact,
          leading: Icon(icon, size: 18, color: accent),
          title: Text(
            '${type.label} (${items.length})',
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: isJetLag ? Colors.white : null,
            ),
          ),
          subtitle: Text(
            costRule,
            style: theme.textTheme.bodySmall?.copyWith(
              color: mutedColor,
              fontSize: 11.5,
            ),
          ),
          iconColor: mutedColor,
          collapsedIconColor: mutedColor,
          children: [
            if (type == QuestionType.photo)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < items.length; i++) ...[
                    if (i > 0)
                      Divider(
                        height: 12,
                        color: borderColor.withValues(alpha: 0.6),
                      ),
                    Text(
                      items[i].label,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: isJetLag ? Colors.white : null,
                      ),
                    ),
                    if (items[i].photoCategory != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        items[i].photoCategory!.specification,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: isJetLag
                              ? const Color(0xFFD1D5DB)
                              : theme.colorScheme.onSurfaceVariant,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ],
                ],
              )
            else
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final item in items)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: isJetLag
                              ? jetLagLightBlueTagColor.withValues(alpha: 0.55)
                              : theme.colorScheme.surfaceContainerHighest
                                  .withValues(alpha: 0.7),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          item.label,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: isJetLag ? Colors.white : null,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
