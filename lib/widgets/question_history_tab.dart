import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/question_models.dart';
import '../state/game_controller.dart';
import 'map_hud_widgets.dart';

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
        final activeCount =
            mapQuestions.where((q) => q.isActive && q.isAnswerRevealed).length;
        final isHider = controller.activeGame.role == PlayerRole.hider;
        final hidePendingAnswer =
            controller.activeGame.role == PlayerRole.seeker &&
                !controller.debugRevealHiderToSeeker;
        final waitSecs = controller.questionWaitRemainingSeconds;
        final waitMins = (waitSecs ~/ 60).toString().padLeft(2, '0');
        final waitRemSecs = (waitSecs % 60).toString().padLeft(2, '0');
        final isJetLag = controller.themeMode == AppThemeMode.jetLag;

        Widget buildContent(BuildContext tabCtx) {
          final theme = Theme.of(tabCtx);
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
                          child: Text(
                            '$activeCount / ${questions.length} Active Questions',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium,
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
                            onPressed: controller.canUndoQuestion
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
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              if (controller.isQuestionWaitActive &&
                  !controller.hasPendingQuestionAnswer) ...[
                Builder(
                  builder: (context) {
                    final theme = Theme.of(context);
                    final isJetLag = isJetLagHudTheme(theme);
                    final isDark = theme.brightness == Brightness.dark;
                    final bannerBg = (isJetLag || isDark)
                        ? jetLagLightBlueTagColor
                        : Colors.lightBlue.shade100;
                    final bannerFg = (isJetLag || isDark)
                        ? Colors.white
                        : Colors.lightBlue.shade900;
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Card(
                        color: bannerBg,
                        shape: (isJetLag || isDark)
                            ? RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                                side: BorderSide(
                                  color: Colors.white.withValues(alpha: 0.16),
                                ),
                              )
                            : null,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.hourglass_top,
                                color: bannerFg,
                                size: 19,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Waiting for answer ($waitMins:$waitRemSecs)',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                    color: bannerFg,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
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
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                isHider
                                    ? 'No questions asked yet'
                                    : 'No questions tracked yet',
                                style: theme.textTheme.titleMedium,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                isHider
                                    ? 'All questions asked by the Seekers show up in this tab.'
                                    : 'Use questions from the panel to start narrowing down the hiding zone',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodySmall,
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
                            repeatNumber: costMultiplier,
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
        }

        return isJetLag
            ? Theme(
                data: jetLagDarkBlueTheme(context),
                child: Builder(builder: buildContent),
              )
            : buildContent(context);
      },
    );
  }
}

class _QuestionCard extends StatelessWidget {
  const _QuestionCard({
    required this.number,
    required this.repeatNumber,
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
  final int repeatNumber;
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pendingAmber =
        isDark ? Colors.amber.shade300 : Colors.amber.shade800;
    final tealAccent = isDark ? Colors.teal.shade300 : Colors.teal;
    final redAccent = isDark ? Colors.redAccent.shade100 : Colors.redAccent;
    final blueAccent = isDark ? Colors.lightBlue.shade300 : Colors.blue;
    final orangeAccent = isDark ? Colors.orange.shade300 : Colors.deepOrange;
    final purpleAccent =
        isDark ? Colors.deepPurple.shade200 : Colors.deepPurple;
    final (icon, color) = question.isHeldForMissingGps
        ? (Icons.gps_off, pendingAmber)
        : isHiddenWait
            ? (Icons.hourglass_top, pendingAmber)
            : switch (question) {
                RadarQuestion r => (
                    Icons.radar,
                    r.isHit ? tealAccent : redAccent,
                  ),
                ThermometerQuestion t => (
                    Icons.thermostat,
                    t.isHotter ? orangeAccent : blueAccent,
                  ),
                MeasuringQuestion m => (
                    Icons.straighten,
                    m.isCloser ? tealAccent : purpleAccent,
                  ),
                MatchingQuestion m => (
                    Icons.compare_arrows,
                    m.isSame ? tealAccent : purpleAccent,
                  ),
                TentacleQuestion t => (
                    Icons.hub,
                    t.isInRange ? tealAccent : redAccent,
                  ),
                PhotoQuestion p => (
                    Icons.photo_camera,
                    p.isAnswered ? tealAccent : pendingAmber,
                  ),
              };

    final timeStr =
        '${question.createdAt.hour.toString().padLeft(2, '0')}:${question.createdAt.minute.toString().padLeft(2, '0')}';
    final waitSecs = question.answerWaitRemainingSeconds;
    final waitLabel =
        '${(waitSecs ~/ 60).toString().padLeft(2, '0')}:${(waitSecs % 60).toString().padLeft(2, '0')}';
    final hiderPreview = liveHiderAnswerLabel;
    final (String? answerText, String statusText) = isPhoto
        ? (question.isWaitingForAnswer
            ? (null, 'Time left: $waitLabel  •  Send via chat  •  $timeStr')
            : (question.answerLabel, timeStr))
        : question.isHeldForMissingGps
            ? (null, 'Held — waiting for Hider GPS  •  $timeStr')
            : isMissingGps
                ? (null, 'Waiting ($waitLabel)  •  Awaiting Hider GPS')
                : question.isWaitingForAnswer
                    ? (hidePendingAnswer
                        ? (null, 'Waiting ($waitLabel)  •  $timeStr')
                        : (
                            hiderPreview ?? question.answerLabel,
                            'Sends in $waitLabel',
                          ))
                    : (question.answerLabel, timeStr);
    final mutedStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        );

    final switchValue =
        question.isWaitingForAnswer ? isPreviewingPending : question.isActive;
    final canToggleSwitch =
        !question.isWaitingForAnswer || (isHider && (hasHiderGps || isPreviewingPending));

    final baseTitle = question.popupTitle;
    final displayTitle = repeatNumber > 1
        ? (baseTitle.endsWith(')')
            ? '$baseTitle($repeatNumber)'
            : '$baseTitle ($repeatNumber)')
        : baseTitle;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Opacity(
        opacity: (question.isWaitingForAnswer || question.isActive) ? 1.0 : 0.52,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 0),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 38,
                  child: Column(
                    children: [
                      CircleAvatar(
                        radius: 18,
                        backgroundColor: color.withValues(alpha: 0.16),
                        foregroundColor: color,
                        child: Icon(icon, size: 20),
                      ),
                      Expanded(
                        child: Center(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '#$number',
                              maxLines: 1,
                              softWrap: false,
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 15,
                                  ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                displayTitle,
                                style: Theme.of(context)
                                    .textTheme
                                    .titleSmall
                                    ?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                              ),
                            ),
                            if (!isPhoto)
                              Switch(
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                                value: switchValue,
                                onChanged: canToggleSwitch
                                    ? (_) => onToggle()
                                    : null,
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
                                icon: const Icon(
                                  Icons.delete_outline,
                                  size: 20,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text.rich(
                          TextSpan(
                            style: mutedStyle,
                            children: [
                              if (answerText != null)
                                TextSpan(
                                  text: answerText,
                                  style: mutedStyle?.copyWith(
                                    color: const Color(0xFFF57A3C),
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              if (answerText != null && statusText.isNotEmpty)
                                const TextSpan(text: '  •  '),
                              if (statusText.isNotEmpty)
                                TextSpan(text: statusText),
                            ],
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          costLabel,
                          style: mutedStyle,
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
                              backgroundColor:
                                  isDark ? jetLagLightBlueTagColor : null,
                              foregroundColor: isDark ? Colors.white : null,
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
                                  : (isMissingGps
                                      ? Icons.my_location
                                      : Icons.send),
                              size: 15,
                            ),
                            label: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                isPhoto
                                    ? 'Mark Photo Answered'
                                    : (isMissingGps
                                        ? 'Enable GPS & Send Answer'
                                        : 'Send Answer'),
                                maxLines: 1,
                                softWrap: false,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
