import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/question_models.dart';
import '../state/game_controller.dart';
import 'hider_question_dialog.dart';

/// Displays all Radar, Thermometer, and Measuring questions with toggle & undo.
class QuestionHistoryTab extends StatelessWidget {
  const QuestionHistoryTab({super.key, required this.controller});

  final GameController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final questions = controller.activeGame.questions;
        final analysis = controller.analysis;
        final activeCount =
            questions.where((q) => q.isActive && q.isAnswerRevealed).length;
        final isHider = controller.activeGame.role == PlayerRole.hider;
        final hidePendingAnswer =
            controller.activeGame.role == PlayerRole.seeker &&
                !controller.debugRevealHiderToSeeker;
        final waitSecs = controller.questionWaitRemainingSeconds;
        final waitMins = (waitSecs ~/ 60).toString().padLeft(2, '0');
        final waitRemSecs = (waitSecs % 60).toString().padLeft(2, '0');

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '$activeCount / ${questions.length} Active Questions',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              analysis.totalAreaSqKm > 0
                                  ? 'Remaining: ${analysis.remainingAreaSqKm.toStringAsFixed(1)} km² (${analysis.remainingPercent.toStringAsFixed(1)}%)'
                                  : 'Set a Game Area on the Map tab to compute areas',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      if (questions.isNotEmpty || controller.canRedoQuestion) ...[
                        IconButton(
                          tooltip: 'Undo last question',
                          onPressed: questions.isNotEmpty
                              ? controller.undoLastQuestion
                              : null,
                          icon: const Icon(Icons.undo),
                        ),
                        IconButton(
                          tooltip: 'Redo question',
                          onPressed: controller.canRedoQuestion
                              ? controller.redoLastQuestion
                              : null,
                          icon: const Icon(Icons.redo),
                        ),
                        if (questions.isNotEmpty)
                          IconButton(
                            tooltip: 'Clear all questions',
                            onPressed: () => _confirmClearAll(context),
                            icon: const Icon(Icons.delete_sweep_outlined),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            if (controller.isQuestionWaitActive)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Card(
                  color: Colors.amber.shade100,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.hourglass_top,
                          color: Colors.amber.shade900,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Waiting for answer ($waitMins:$waitRemSecs)',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: Colors.amber.shade900,
                            ),
                          ),
                        ),
                        if (isHider && controller.hasPendingQuestionAnswer)
                          FilledButton.tonal(
                            onPressed: () {
                              final pending = questions
                                  .where((q) => q.isWaitingForAnswer)
                                  .firstOrNull;
                              if (pending != null) {
                                showHiderQuestionPopup(
                                  context,
                                  controller,
                                  pending,
                                );
                              } else {
                                controller.revealPendingQuestionAnswersNow();
                              }
                            },
                            child: const Text('Send Answer Now'),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            Expanded(
              child: questions.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.quiz_outlined,
                              size: 56,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              'No questions tracked yet',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Use Radar, Thermo, or Measure on the Map tab to start narrowing down the hiding zone.',
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                      itemCount: questions.length,
                      itemBuilder: (context, revIndex) {
                        final index = questions.length - 1 - revIndex;
                        final q = questions[index];
                        return _QuestionCard(
                          number: index + 1,
                          question: q,
                          hidePendingAnswer: hidePendingAnswer,
                          canHiderAnswerEarly: isHider && q.isWaitingForAnswer,
                          onSendAutoAnswerEarly: () =>
                              controller.answerQuestionEarly(q.id),
                          onToggle: () => controller.toggleQuestionActive(q.id),
                          onDelete: () => controller.removeQuestion(q.id),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _confirmClearAll(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear all questions?'),
        content: const Text(
          'This removes every Radar, Thermometer, and Measuring filter from the current game.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Clear All'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.clearAllQuestions();
    }
  }
}

class _QuestionCard extends StatelessWidget {
  const _QuestionCard({
    required this.number,
    required this.question,
    required this.hidePendingAnswer,
    required this.canHiderAnswerEarly,
    required this.onSendAutoAnswerEarly,
    required this.onToggle,
    required this.onDelete,
  });

  final int number;
  final TrackedQuestion question;
  final bool hidePendingAnswer;
  final bool canHiderAnswerEarly;
  final VoidCallback onSendAutoAnswerEarly;
  final VoidCallback onToggle;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final isHiddenWait = hidePendingAnswer && question.isWaitingForAnswer;
    final (icon, color) = isHiddenWait
        ? (Icons.hourglass_top, Colors.amber.shade800)
        : switch (question) {
            RadarQuestion r => (
                Icons.radar,
                r.isHit ? Colors.teal : Colors.redAccent,
              ),
            ThermometerQuestion t => (
                Icons.thermostat,
                t.isHotter ? Colors.deepOrange : Colors.blue,
              ),
            MeasuringQuestion m => (
                Icons.straighten,
                m.isCloser ? Colors.teal : Colors.deepPurple,
              ),
            MatchingQuestion m => (
                Icons.compare_arrows,
                m.isSame ? Colors.teal : Colors.deepPurple,
              ),
          };

    final timeStr =
        '${question.createdAt.hour.toString().padLeft(2, '0')}:${question.createdAt.minute.toString().padLeft(2, '0')}';
    final waitSecs = question.answerWaitRemainingSeconds;
    final waitLabel =
        '${(waitSecs ~/ 60).toString().padLeft(2, '0')}:${(waitSecs % 60).toString().padLeft(2, '0')}';
    final subtitleText = question.isWaitingForAnswer
        ? (isHiddenWait
            ? 'Waiting ($waitLabel)  •  $timeStr'
            : '${question.answerLabel}  •  Sends in $waitLabel')
        : '${question.answerLabel}  •  $timeStr  •  ${question.type.cardDrawRule}';

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Opacity(
        opacity: question.isActive ? 1.0 : 0.52,
        child: ListTile(
          leading: CircleAvatar(
            backgroundColor: color.withValues(alpha: 0.16),
            foregroundColor: color,
            child: Icon(icon),
          ),
          title: Text('#$number • ${question.title}'),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 2),
              Text(subtitleText),
              if (question.notes.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    question.notes.trim(),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              if (canHiderAnswerEarly) ...[
                const SizedBox(height: 6),
                FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    minimumSize: const Size(0, 32),
                  ),
                  onPressed: onSendAutoAnswerEarly,
                  icon: const Icon(Icons.send, size: 15),
                  label: Text('Send Answer (${question.answerLabel})'),
                ),
              ],
            ],
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Switch(
                value: question.isActive,
                onChanged: (_) => onToggle(),
              ),
              IconButton(
                tooltip: 'Delete question',
                onPressed: onDelete,
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
