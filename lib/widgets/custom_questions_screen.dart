import 'package:material_ui/material_ui.dart';

import '../models/question_models.dart';
import '../state/game_controller.dart';

/// Dedicated screen for enabling/disabling individual questions in Custom games.
class CustomQuestionsScreen extends StatelessWidget {
  const CustomQuestionsScreen({
    super.key,
    required this.controller,
  });

  final GameController controller;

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
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final game = controller.activeGame;
        final totalCount = QuestionCatalog.items.length;
        final enabledCount = game.enabledQuestionCount;
        final theme = Theme.of(context);

        return Scaffold(
          appBar: AppBar(
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Configure Questions',
                  style: TextStyle(fontSize: 18),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  '$enabledCount / $totalCount enabled',
                  style: const TextStyle(fontSize: 12),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              Text(
                'Quick Presets',
                style: theme.textTheme.labelLarge,
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  ActionChip(
                    avatar: const Icon(Icons.done_all, size: 16),
                    label: const Text('Enable All'),
                    onPressed: () =>
                        controller.setCustomDisabledQuestionKeys(const {}),
                  ),
                  for (final preset in const [
                    GameSize.small,
                    GameSize.medium,
                    GameSize.large,
                  ])
                    ActionChip(
                      label: Text('${preset.label} Preset'),
                      onPressed: () => controller.setCustomDisabledQuestionKeys(
                        QuestionCatalog.disabledKeysForPreset(preset),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              for (final type in QuestionType.values) ...[
                _buildCategoryCard(context, type),
                const SizedBox(height: 12),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildCategoryCard(BuildContext context, QuestionType type) {
    final game = controller.activeGame;
    final theme = Theme.of(context);
    final items = QuestionCatalog.itemsForType(type);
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
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        );
      }
      itemWidgets.add(
        SwitchListTile(
          dense: true,
          title: Text(item.label),
          subtitle: item.sizeAvailabilityLabel != 'All Games'
              ? Text(
                  item.sizeAvailabilityLabel,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                )
              : null,
          value: game.isQuestionKeyEnabled(item.key),
          onChanged: (val) =>
              controller.setCustomQuestionEnabled(item.key, val),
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
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 18,
                    backgroundColor: theme.colorScheme.primaryContainer,
                    foregroundColor: theme.colorScheme.onPrimaryContainer,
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
                          ),
                        ),
                        Text(
                          '$enabledInType / ${items.length} enabled • ${type.cardDrawRule}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: anyEnabled,
                    onChanged: (val) =>
                        controller.setCustomQuestionTypeEnabled(
                      type,
                      allEnabled ? false : val,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 8),
            ...itemWidgets,
          ],
        ),
      ),
    );
  }
}
