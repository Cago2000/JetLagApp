import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/question_models.dart';
import '../state/game_controller.dart';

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
        final mapQuestions = controller.effectiveQuestionsForMap;
        final analysis = controller.analysis;
        final activeCount =
            mapQuestions.where((q) => q.isActive && q.isAnswerRevealed).length;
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
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              analysis.totalAreaSqKm > 0
                                  ? 'Remaining: ${analysis.remainingAreaSqKm.toStringAsFixed(1)} km² (${analysis.remainingPercent.toStringAsFixed(1)}%)'
                                  : 'Set a Game Area on the Map tab to compute areas',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      if (!isHider) ...[
                        IconButton(
                          tooltip: 'Undo last question',
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints.tightFor(
                            width: 36,
                            height: 36,
                          ),
                          padding: EdgeInsets.zero,
                          onPressed: questions.isNotEmpty
                              ? controller.undoLastQuestion
                              : null,
                          icon: const Icon(Icons.undo),
                        ),
                        IconButton(
                          tooltip: 'Redo question',
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints.tightFor(
                            width: 36,
                            height: 36,
                          ),
                          padding: EdgeInsets.zero,
                          onPressed: controller.canRedoQuestion
                              ? controller.redoLastQuestion
                              : null,
                          icon: const Icon(Icons.redo),
                        ),
                        if (questions.isNotEmpty)
                          IconButton(
                            tooltip: 'Clear all questions',
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints.tightFor(
                              width: 36,
                              height: 36,
                            ),
                            padding: EdgeInsets.zero,
                            onPressed: () => _confirmClearAll(context),
                            icon: const Icon(Icons.delete_sweep_outlined),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            if (controller.isQuestionWaitActive &&
                !controller.hasPendingQuestionAnswer)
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
                              isHider
                                  ? 'No questions asked yet'
                                  : 'No questions tracked yet',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              isHider
                                  ? 'All questions asked by the Seekers show up in this tab.'
                                  : 'Use Radar, Thermo, Measure, or Matching on the Map tab to start narrowing down the hiding zone.',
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
                        final costMultiplier =
                            controller.questionCostMultiplierAt(index);
                        final costLabel = controller.formatQuestionCost(
                          q.type,
                          costMultiplier,
                        );
                        final isPreviewOn = q.isWaitingForAnswer &&
                            q is! PhotoQuestion &&
                            controller.isPendingQuestionPreviewEnabled(q.id);
                        return _QuestionCard(
                          number: index + 1,
                          question: q,
                          costLabel: costLabel,
                          isHider: isHider,
                          isPreviewingPending: isPreviewOn,
                          hasHiderGps:
                              controller.effectiveHiderGroupLocation != null,
                          hidePendingAnswer: hidePendingAnswer,
                          canHiderAnswerEarly:
                              isHider && q.isWaitingForAnswer,
                          liveHiderAnswerLabel: isHider
                              ? controller.livePendingAnswerLabel(q)
                              : null,
                          onSendAutoAnswerEarly: () async {
                            final ok =
                                await controller.answerQuestionEarly(q.id);
                            if (!ok && context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Hider GPS is still unavailable — enable GPS to send the answer.',
                                  ),
                                ),
                              );
                            }
                          },
                          onToggle: () {
                            if (q.isWaitingForAnswer &&
                                isHider &&
                                !isPreviewOn &&
                                controller.effectiveHiderGroupLocation ==
                                    null) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Enable Hider GPS to preview this pending question on the map.',
                                  ),
                                ),
                              );
                              return;
                            }
                            controller.toggleQuestionActive(q.id);
                          },
                          onDelete: isHider
                              ? null
                              : () => controller.removeQuestion(q.id),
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
          'This will clear all pending and answered questions.',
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
    required this.costLabel,
    required this.isHider,
    required this.isPreviewingPending,
    required this.hasHiderGps,
    required this.hidePendingAnswer,
    required this.canHiderAnswerEarly,
    required this.liveHiderAnswerLabel,
    required this.onSendAutoAnswerEarly,
    required this.onToggle,
    required this.onDelete,
  });

  final int number;
  final TrackedQuestion question;
  final String costLabel;
  final bool isHider;
  final bool isPreviewingPending;
  final bool hasHiderGps;
  final bool hidePendingAnswer;
  final bool canHiderAnswerEarly;
  final String? liveHiderAnswerLabel;
  final VoidCallback onSendAutoAnswerEarly;
  final VoidCallback onToggle;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final isPhoto = question is PhotoQuestion;
    final isMissingGps =
        !isPhoto && question.isAwaitingHiderGps && liveHiderAnswerLabel == null;
    final isHiddenWait =
        !isPhoto &&
        ((hidePendingAnswer && question.isWaitingForAnswer) || isMissingGps);
    final (icon, color) = question.isHeldForMissingGps
        ? (Icons.gps_off, Colors.amber.shade800)
        : isHiddenWait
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
                TentacleQuestion t => (
                    Icons.hub,
                    t.isInRange ? Colors.teal : Colors.redAccent,
                  ),
                PhotoQuestion p => (
                    Icons.photo_camera,
                    p.isAnswered
                        ? Colors.teal
                        : Colors.amber.shade800,
                  ),
              };

    final timeStr =
        '${question.createdAt.hour.toString().padLeft(2, '0')}:${question.createdAt.minute.toString().padLeft(2, '0')}';
    final waitSecs = question.answerWaitRemainingSeconds;
    final waitLabel =
        '${(waitSecs ~/ 60).toString().padLeft(2, '0')}:${(waitSecs % 60).toString().padLeft(2, '0')}';
    final hiderPreview = liveHiderAnswerLabel;
    final subtitleText = isPhoto
        ? (question.isWaitingForAnswer
            ? 'Time left: $waitLabel  •  Send via chat  •  $costLabel  •  $timeStr'
            : '${question.answerLabel}  •  $timeStr  •  $costLabel')
        : question.isHeldForMissingGps
            ? 'Held — waiting for Hider GPS  •  $costLabel  •  $timeStr'
            : isMissingGps
                ? 'Waiting ($waitLabel)  •  Awaiting Hider GPS  •  $costLabel'
                : question.isWaitingForAnswer
                    ? (hidePendingAnswer
                        ? 'Waiting ($waitLabel)  •  $costLabel  •  $timeStr'
                        : '${hiderPreview ?? question.answerLabel}  •  Sends in $waitLabel  •  $costLabel${isPreviewingPending ? '  •  Previewing on map' : ''}')
                    : '${question.answerLabel}  •  $timeStr  •  $costLabel';

    final switchValue =
        question.isWaitingForAnswer ? isPreviewingPending : question.isActive;
    final canToggleSwitch =
        !question.isWaitingForAnswer || (isHider && (hasHiderGps || isPreviewingPending));

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Opacity(
        opacity: (question.isWaitingForAnswer || question.isActive) ? 1.0 : 0.52,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 18,
                    backgroundColor: color.withValues(alpha: 0.16),
                    foregroundColor: color,
                    child: Icon(icon, size: 20),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '#$number • ${question.title}',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                  ),
                  if (!isPhoto)
                    Switch(
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      value: switchValue,
                      onChanged: canToggleSwitch ? (_) => onToggle() : null,
                    ),
                  if (onDelete != null)
                    IconButton(
                      tooltip: 'Delete question',
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints.tightFor(
                        width: 36,
                        height: 36,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: onDelete,
                      icon: const Icon(Icons.delete_outline, size: 20),
                    ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(left: 46, right: 4, top: 2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      subtitleText,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                    ),
                    if (question is PhotoQuestion)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          (question as PhotoQuestion).category.specification,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    if (question.notes.trim().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          question.notes.trim(),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    if (canHiderAnswerEarly) ...[
                      const SizedBox(height: 8),
                      FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          minimumSize: const Size(0, 34),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: onSendAutoAnswerEarly,
                        icon: Icon(
                          isPhoto
                              ? Icons.check_circle_outline
                              : (isMissingGps ? Icons.my_location : Icons.send),
                          size: 15,
                        ),
                        label: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            isPhoto
                                ? 'Mark Photo Answered'
                                : (isMissingGps
                                    ? 'Enable GPS & Send Answer'
                                    : 'Send Answer (${hiderPreview ?? question.answerLabel})'),
                            maxLines: 1,
                            softWrap: false,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
