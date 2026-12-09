import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../state/game_controller.dart';

/// Timers (Hiding, Question Response, Run Stopwatch), Card Hand & Rules.
class TimersAndCardsTab extends StatelessWidget {
  const TimersAndCardsTab({super.key, required this.controller});

  final GameController controller;

  String _formatDuration(int totalSeconds) {
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:'
          '${minutes.toString().padLeft(2, '0')}:'
          '${seconds.toString().padLeft(2, '0')}';
    }
    return '${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final game = controller.activeGame;
        final hidingRemaining = game.hidingTimer.effectiveRemainingSeconds();
        final questionRemaining = game.questionTimer.effectiveRemainingSeconds();
        final runElapsed = game.effectiveRunElapsedSeconds();
        final bonusSeconds = game.totalBonusMinutes * 60;

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
            // Role & Scale Overview
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Role & Game Scale',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        SegmentedButton<PlayerRole>(
                          segments: const [
                            ButtonSegment(
                              value: PlayerRole.seeker,
                              label: Text('Seeker'),
                              icon: Icon(Icons.search, size: 16),
                            ),
                            ButtonSegment(
                              value: PlayerRole.hider,
                              label: Text('Hider'),
                              icon: Icon(Icons.visibility_off, size: 16),
                            ),
                          ],
                          selected: {game.role},
                          onSelectionChanged: (val) =>
                              controller.setRole(val.first),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        Chip(label: Text('${game.size.label} Game')),
                        Chip(
                          label: Text(
                            'Hiding Period: ${game.size.hidingPeriodMinutes} min',
                          ),
                        ),
                        Chip(
                          label: Text(
                            'Zone Radius: ${GeoMath.formatMeters(game.size.hidingZoneRadiusMeters)}',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${game.size.scopeDescription} • Typical duration: ${game.size.estimatedDuration}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),

            // Run Stopwatch
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Total Run Stopwatch',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _formatDuration(runElapsed),
                                style: Theme.of(context)
                                    .textTheme
                                    .displaySmall
                                    ?.copyWith(fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ]),
                              ),
                              if (bonusSeconds > 0)
                                Text(
                                  'With +${game.totalBonusMinutes} min bonuses: ${_formatDuration(runElapsed + bonusSeconds)}',
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(color: Colors.teal.shade700),
                                ),
                            ],
                          ),
                        ),
                        FilledButton.icon(
                          onPressed: controller.toggleRunStopwatch,
                          icon: Icon(
                            game.runTimerRunning
                                ? Icons.pause
                                : Icons.play_arrow,
                          ),
                          label: Text(game.runTimerRunning ? 'Pause' : 'Start'),
                        ),
                        const SizedBox(width: 6),
                        IconButton(
                          tooltip: 'Reset stopwatch',
                          onPressed: controller.resetRunStopwatch,
                          icon: const Icon(Icons.refresh),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),

            // Hiding Period Countdown
            _CountdownCard(
              title: 'Hiding Period Timer (${game.size.hidingPeriodMinutes} min)',
              subtitle: 'Time for the hider to reach a station and set their zone',
              formattedTime: _formatDuration(hidingRemaining),
              isRunning: game.hidingTimer.isRunning,
              onToggle: controller.toggleHidingTimer,
              onReset: controller.resetHidingTimer,
            ),
            const SizedBox(height: 10),

            // Question Response Countdown
            _CountdownCard(
              title: 'Question Response Timer',
              subtitle: 'Standard questions: 5 min • Photo questions: 10–20 min',
              formattedTime: _formatDuration(questionRemaining),
              isRunning: game.questionTimer.isRunning,
              onToggle: controller.toggleQuestionTimer,
              onReset: controller.resetQuestionTimer,
              footer: Wrap(
                spacing: 8,
                children: [
                  for (final mins in [5, 10, 15, 20])
                    ActionChip(
                      label: Text('$mins min'),
                      onPressed: () =>
                          controller.setQuestionTimerDuration(mins),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Hider Card Deck & Curses Tracker
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Hider Hand & Curses',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: () => _showAddCardSheet(context),
                  icon: const Icon(Icons.add),
                  label: const Text('Draw / Add Card'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (game.cards.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    'No cards tracked yet. Add Time Bonuses, Powerups (Veto, Randomize, Move), or Curses as you draw them.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              )
            else
              for (final card in game.cards)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Opacity(
                    opacity: card.isPlayed ? 0.55 : 1.0,
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: _cardColor(card.type)
                            .withValues(alpha: 0.16),
                        foregroundColor: _cardColor(card.type),
                        child: Icon(_cardIcon(card.type)),
                      ),
                      title: Text(card.name),
                      subtitle: Text(
                        '${card.type.label}${card.isPlayed ? ' (Played)' : ' (In Hand)'} • ${card.description}',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: card.isPlayed
                                ? 'Return to hand'
                                : 'Mark played',
                            onPressed: () =>
                                controller.toggleCardPlayed(card.id),
                            icon: Icon(
                              card.isPlayed
                                  ? Icons.undo
                                  : Icons.check_circle_outline,
                            ),
                          ),
                          IconButton(
                            tooltip: 'Remove card',
                            onPressed: () => controller.removeCard(card.id),
                            icon: const Icon(Icons.delete_outline),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
          ],
        );
      },
    );
  }

  Color _cardColor(DeckCardType type) => switch (type) {
        DeckCardType.timeBonus => Colors.teal,
        DeckCardType.powerup => Colors.indigo,
        DeckCardType.curse => Colors.deepPurple,
      };

  IconData _cardIcon(DeckCardType type) => switch (type) {
        DeckCardType.timeBonus => Icons.more_time,
        DeckCardType.powerup => Icons.bolt,
        DeckCardType.curse => Icons.auto_fix_high,
      };

  Future<void> _showAddCardSheet(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        minChildSize: 0.45,
        maxChildSize: 0.92,
        builder: (ctx, scrollController) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Add Card to Hand',
                      style: Theme.of(ctx).textTheme.titleLarge,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      _showCustomCardDialog(context);
                    },
                    icon: const Icon(Icons.edit),
                    label: const Text('Custom'),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView.builder(
                controller: scrollController,
                itemCount: CardCatalog.templates.length,
                itemBuilder: (ctx, i) {
                  final tpl = CardCatalog.templates[i];
                  return ListTile(
                    leading: Icon(
                      _cardIcon(tpl.type),
                      color: _cardColor(tpl.type),
                    ),
                    title: Text(tpl.name),
                    subtitle: Text('${tpl.type.label} • ${tpl.description}'),
                    onTap: () async {
                      await controller.addCardFromCatalog(tpl);
                      if (ctx.mounted) Navigator.of(ctx).pop();
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showCustomCardDialog(BuildContext context) async {
    final nameCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final bonusCtrl = TextEditingController(text: '0');
    var selectedType = DeckCardType.curse;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('Add Custom Card'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<DeckCardType>(
                  initialValue: selectedType,
                  decoration: const InputDecoration(labelText: 'Card Type'),
                  items: [
                    for (final t in DeckCardType.values)
                      DropdownMenuItem(value: t, child: Text(t.label)),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => selectedType = v);
                  },
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Card Name'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: descCtrl,
                  decoration: const InputDecoration(labelText: 'Effect / Rule'),
                ),
                if (selectedType == DeckCardType.timeBonus) ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: bonusCtrl,
                    keyboardType: TextInputType.number,
                    decoration:
                        const InputDecoration(labelText: 'Bonus Minutes'),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty) return;
                await controller.addCustomCard(
                  name: nameCtrl.text,
                  type: selectedType,
                  description: descCtrl.text,
                  bonusMinutes: int.tryParse(bonusCtrl.text) ?? 0,
                );
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
              child: const Text('Add'),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();
    descCtrl.dispose();
    bonusCtrl.dispose();
  }
}

class _CountdownCard extends StatelessWidget {
  const _CountdownCard({
    required this.title,
    required this.subtitle,
    required this.formattedTime,
    required this.isRunning,
    required this.onToggle,
    required this.onReset,
    this.footer,
  });

  final String title;
  final String subtitle;
  final String formattedTime;
  final bool isRunning;
  final VoidCallback onToggle;
  final VoidCallback onReset;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 2),
            Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    formattedTime,
                    style: Theme.of(context).textTheme.displaySmall?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                FilledButton.icon(
                  onPressed: onToggle,
                  icon: Icon(isRunning ? Icons.pause : Icons.play_arrow),
                  label: Text(isRunning ? 'Pause' : 'Start'),
                ),
                const SizedBox(width: 6),
                IconButton(
                  tooltip: 'Reset timer',
                  onPressed: onReset,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            if (footer != null) ...[
              const SizedBox(height: 8),
              footer!,
            ],
          ],
        ),
      ),
    );
  }
}
