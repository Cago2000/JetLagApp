import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/question_models.dart';
import '../state/game_controller.dart';
import 'ui_kit.dart';

/// Dedicated screen for enabling/disabling individual questions in Custom games.
class CustomQuestionsScreen extends StatefulWidget {
  const CustomQuestionsScreen({
    super.key,
    required this.controller,
  });

  final GameController controller;

  @override
  State<CustomQuestionsScreen> createState() => _CustomQuestionsScreenState();
}

class _CustomQuestionsScreenState extends State<CustomQuestionsScreen> {
  String? _selectedPresetId;

  @override
  void initState() {
    super.initState();
    _selectedPresetId = _inferPresetId(
      widget.controller.activeGame.disabledQuestionKeys,
    );
  }

  static String? _inferPresetId(Set<String> disabledKeys) {
    if (disabledKeys.isEmpty) return 'all';
    for (final preset in const [
      GameSize.small,
      GameSize.medium,
      GameSize.large,
    ]) {
      if (setEquals(disabledKeys, QuestionCatalog.disabledKeysForPreset(preset))) {
        return preset.name;
      }
    }
    return null;
  }

  Set<String>? _expectedKeysFor(String? presetId) => switch (presetId) {
        'all' => const <String>{},
        'small' => QuestionCatalog.disabledKeysForPreset(GameSize.small),
        'medium' => QuestionCatalog.disabledKeysForPreset(GameSize.medium),
        'large' => QuestionCatalog.disabledKeysForPreset(GameSize.large),
        _ => null,
      };

  static IconData _iconForType(QuestionType type) => switch (type) {
        QuestionType.radar => Icons.radar,
        QuestionType.thermometer => Icons.thermostat,
        QuestionType.measuring => Icons.straighten,
        QuestionType.matching => Icons.compare_arrows,
        QuestionType.tentacles => Icons.hub,
        QuestionType.photo => Icons.photo_camera,
      };

  Widget _buildPresetChip(
    BuildContext context, {
    required String label,
    IconData? icon,
    required bool selected,
    required VoidCallback onSelected,
  }) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    return ChoiceChip(
      showCheckmark: false,
      avatar: icon != null
          ? Icon(
              icon,
              size: 16,
              color: selected ? cs.onPrimary : (isDark ? Colors.white : null),
            )
          : null,
      label: Text(
        label,
        style: TextStyle(
          color: selected
              ? cs.onPrimary
              : (isDark ? Colors.white : cs.onSurface),
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
      selected: selected,
      selectedColor: cs.primary,
      backgroundColor: isDark ? jetLagNavyColor : null,
      side: isDark
          ? BorderSide(
              color: selected ? cs.primary : const Color(0xFF4E6D92),
            )
          : null,
      onSelected: (_) => onSelected(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final isJetLag = widget.controller.themeMode == AppThemeMode.jetLag;
        Widget buildScreen(BuildContext pageCtx) {
          final game = widget.controller.activeGame;
          final availableItems = game.availableCatalogItems;
          final availableKeys = {for (final i in availableItems) i.key};
          final totalCount = availableItems.length;
          final enabledCount = game.enabledQuestionCount;
          final theme = Theme.of(pageCtx);
          final isDark = theme.brightness == Brightness.dark;
          final expectedKeys = _expectedKeysFor(_selectedPresetId);
          final activePresetId = (expectedKeys != null &&
                  setEquals(
                    game.disabledQuestionKeys.intersection(availableKeys),
                    expectedKeys.intersection(availableKeys),
                  ))
              ? _selectedPresetId
              : null;

          return Scaffold(
            appBar: AppBar(
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Configure Questions',
                    style: TextStyle(
                      fontSize: 18,
                      color: isDark ? Colors.white : null,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    '$enabledCount / $totalCount enabled',
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark ? Colors.white70 : null,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            body: ListView(
              padding: EdgeInsets.fromLTRB(
                16 + MediaQuery.paddingOf(pageCtx).left,
                12,
                16 + MediaQuery.paddingOf(pageCtx).right,
                24 + MediaQuery.paddingOf(pageCtx).bottom,
              ),
              children: [
                Text(
                  'Quick Presets',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: isDark ? Colors.white : null,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _buildPresetChip(
                      pageCtx,
                      label: 'Enable All',
                      icon: Icons.done_all,
                      selected: activePresetId == 'all',
                      onSelected: () {
                        setState(() => _selectedPresetId = 'all');
                        widget.controller
                            .setCustomDisabledQuestionKeys(const {});
                      },
                    ),
                    for (final preset in const [
                      GameSize.small,
                      GameSize.medium,
                      GameSize.large,
                    ])
                      _buildPresetChip(
                        pageCtx,
                        label: '${preset.label} Preset',
                        selected: activePresetId == preset.name,
                        onSelected: () {
                          setState(() => _selectedPresetId = preset.name);
                          widget.controller.setCustomDisabledQuestionKeys(
                            QuestionCatalog.disabledKeysForPreset(preset),
                          );
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                for (final type in QuestionType.values) ...[
                  _buildCategoryCard(pageCtx, type),
                  const SizedBox(height: 12),
                ],
              ],
            ),
          );
        }

        return isJetLag
            ? JetLagDarkBlueScope(child: Builder(builder: buildScreen))
            : buildScreen(context);
      },
    );
  }

  Widget _buildCategoryCard(BuildContext context, QuestionType type) {
    final game = widget.controller.activeGame;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final items = game.availableCatalogItemsForType(type);
    final enabledInType =
        items.where((i) => game.isQuestionKeyEnabled(i.key)).length;
    final allEnabled = enabledInType == items.length;
    final anyEnabled = enabledInType > 0;

    final showSubgroups =
        items.map((i) => i.groupLabel).toSet().length > 1;
    final itemWidgets = <Widget>[];
    String? lastGroup;
    for (final item in items) {
      if (showSubgroups && item.groupLabel != lastGroup) {
        lastGroup = item.groupLabel;
        itemWidgets.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
            child: Text(
              item.groupLabel,
              style: theme.textTheme.labelMedium?.copyWith(
                color: isDark
                    ? const Color(0xFFFF8A65)
                    : theme.colorScheme.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        );
      }
      final photoSpec = item.photoCategory?.specification;
      final Widget? itemSubtitle = photoSpec != null
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  photoSpec,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: isDark
                        ? const Color(0xFFE5E7EB)
                        : theme.colorScheme.onSurfaceVariant,
                    height: 1.3,
                  ),
                ),
                if (item.sizeAvailabilityLabel != 'All Games')
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      item.sizeAvailabilityLabel,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: isDark
                            ? const Color(0xFFFF8A65)
                            : theme.colorScheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            )
          : (item.sizeAvailabilityLabel != 'All Games'
              ? Text(
                  item.sizeAvailabilityLabel,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: isDark
                        ? const Color(0xFFD1D5DB)
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                )
              : null);
      itemWidgets.add(
        SwitchListTile(
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16),
          title: Text(
            item.label,
            style: TextStyle(
              color: isDark ? Colors.white : null,
            ),
          ),
          subtitle: itemSubtitle,
          value: game.isQuestionKeyEnabled(item.key),
          onChanged: (val) {
            setState(() => _selectedPresetId = null);
            widget.controller.setCustomQuestionEnabled(item.key, val);
          },
        ),
      );
    }

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 18,
                    backgroundColor: isDark
                        ? Colors.white.withValues(alpha: 0.14)
                        : theme.colorScheme.primaryContainer,
                    foregroundColor: isDark
                        ? Colors.white
                        : theme.colorScheme.onPrimaryContainer,
                    child: Icon(_iconForType(type), size: 18),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          type.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: isDark ? Colors.white : null,
                          ),
                        ),
                        Text(
                          '$enabledInType / ${items.length} enabled • ${game.effectiveCardDrawRule(type)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: isDark ? const Color(0xFFD1D5DB) : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: anyEnabled,
                    onChanged: (val) {
                      setState(() => _selectedPresetId = null);
                      widget.controller.setCustomQuestionTypeEnabled(
                        type,
                        allEnabled ? false : val,
                      );
                    },
                  ),
                ],
              ),
            ),
            const Divider(height: 8),
            _buildCostEditorRow(context, type, game),
            const Divider(height: 8),
            ...itemWidgets,
          ],
        ),
      ),
    );
  }

  Widget _buildCostEditorRow(
    BuildContext context,
    QuestionType type,
    JetLagGame game,
  ) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final cs = theme.colorScheme;
    final draw = game.effectiveBaseDrawCount(type);
    final keep = game.effectiveBaseKeepCount(type);
    final isModified = game.customQuestionCosts.containsKey(type.name);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _CostStepper(
                    label: 'Draw',
                    value: draw,
                    isDark: isDark,
                    accent: isModified ? JetLagPalette.activeOrange : cs.primary,
                    decKey: Key('cost_draw_dec_${type.name}'),
                    incKey: Key('cost_draw_inc_${type.name}'),
                    onDecrement: draw > 1
                        ? () => widget.controller.setCustomQuestionCost(
                              type,
                              drawCount: draw - 1,
                            )
                        : null,
                    onIncrement: draw < 50
                        ? () => widget.controller.setCustomQuestionCost(
                              type,
                              drawCount: draw + 1,
                            )
                        : null,
                  ),
                  const SizedBox(width: 12),
                  _CostStepper(
                    label: 'Keep',
                    value: keep,
                    isDark: isDark,
                    accent: isModified ? JetLagPalette.activeOrange : cs.primary,
                    decKey: Key('cost_keep_dec_${type.name}'),
                    incKey: Key('cost_keep_inc_${type.name}'),
                    onDecrement: keep > 0
                        ? () => widget.controller.setCustomQuestionCost(
                              type,
                              keepCount: keep - 1,
                            )
                        : null,
                    onIncrement: keep < draw
                        ? () => widget.controller.setCustomQuestionCost(
                              type,
                              keepCount: keep + 1,
                            )
                        : null,
                  ),
                ],
              ),
            ),
          ),
          if (isModified)
            IconButton(
              key: Key('cost_reset_${type.name}'),
              tooltip: 'Reset ${type.label} cost',
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints.tightFor(width: 32, height: 32),
              padding: EdgeInsets.zero,
              onPressed: () =>
                  widget.controller.resetCustomQuestionCost(type),
              icon: Icon(
                Icons.restart_alt,
                size: 18,
                color: isDark ? Colors.white70 : cs.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}

class _CostStepper extends StatelessWidget {
  const _CostStepper({
    required this.label,
    required this.value,
    required this.isDark,
    required this.accent,
    required this.decKey,
    required this.incKey,
    required this.onDecrement,
    required this.onIncrement,
  });

  final String label;
  final int value;
  final bool isDark;
  final Color accent;
  final Key decKey;
  final Key incKey;
  final VoidCallback? onDecrement;
  final VoidCallback? onIncrement;

  @override
  Widget build(BuildContext context) {
    final fg = isDark ? Colors.white : Theme.of(context).colorScheme.onSurface;
    final boxBg = isDark
        ? jetLagLightBlueTagColor.withValues(alpha: 0.55)
        : Theme.of(context).colorScheme.surfaceContainerHighest;
    final borderCol = isDark
        ? const Color(0xFF4E6D92)
        : Theme.of(context).colorScheme.outlineVariant;

    Widget stepBtn(Key key, IconData icon, VoidCallback? onPressed) {
      return IconButton(
        key: key,
        style: IconButton.styleFrom(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints.tightFor(width: 28, height: 28),
        padding: EdgeInsets.zero,
        onPressed: onPressed,
        icon: Icon(icon, size: 16),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: isDark ? const Color(0xFFD1D5DB) : fg,
          ),
        ),
        const SizedBox(width: 6),
        Container(
          decoration: BoxDecoration(
            color: boxBg,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: borderCol),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              stepBtn(decKey, Icons.remove, onDecrement),
              SizedBox(
                width: 24,
                child: Text(
                  '$value',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: accent,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              stepBtn(incKey, Icons.add, onIncrement),
            ],
          ),
        ),
      ],
    );
  }
}
