import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/lobby_models.dart';
import '../models/question_models.dart';
import '../state/game_controller.dart';

/// Prompts the Hider with an incoming question and lets them choose to send
/// the automatic GPS-evaluated response early or wait out the 5-minute timer.
Future<void> showHiderQuestionPopup(
  BuildContext context,
  GameController controller,
  TrackedQuestion question,
) {
  var closed = false;
  return showDialog<void>(
    context: context,
    builder: (ctx) {
      void closeOnce() {
        if (closed) return;
        closed = true;
        if (ctx.mounted && Navigator.of(ctx).canPop()) {
          Navigator.of(ctx).pop();
        }
      }

      return ListenableBuilder(
        listenable: controller,
        builder: (ctx, _) {
          final match = controller.activeGame.questions
              .where((q) => q.id == question.id)
              .firstOrNull;
          final shouldDismiss = match == null ||
              !match.isWaitingForAnswer ||
              controller.isQuestionWaitAcknowledged(question.id);
          if (shouldDismiss && !closed) {
            WidgetsBinding.instance.addPostFrameCallback((_) => closeOnce());
          }
          final current = match ?? question;
        final secs = current.answerWaitRemainingSeconds;
        final mins = (secs ~/ 60).toString().padLeft(2, '0');
        final rem = (secs % 60).toString().padLeft(2, '0');
        final liveLabel = controller.livePendingAnswerLabel(current);
        final isMissingGps = current.isAwaitingHiderGps && liveLabel == null;
        final costMultiplier =
            controller.questionCostMultiplierById(current.id);
        final costLabel = controller.formatQuestionCost(
          current.type,
          costMultiplier,
        );
        final hiderPos = controller.effectiveHiderGroupLocation;
        final hiderStationLengthDetail = (hiderPos != null &&
                current is MatchingQuestion &&
                current.isStationNameLength)
            ? AutoAnswerEngine.evaluateMatchingStationNameLength(
                seekerPosition: current.seekerPosition,
                hiderPosition: hiderPos,
                stationLocations: current.landmarks,
                stationNames: current.landmarkNames,
              )
            : null;

        return AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.quiz, color: Color(0xFF0F766E)),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Incoming Question',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                current.title,
                style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 2),
              Text(
                costLabel,
                style: Theme.of(ctx).textTheme.labelMedium?.copyWith(
                      color: const Color(0xFF0F766E),
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 6),
              if (current.notes.trim().isNotEmpty) ...[
                Text(
                  current.notes.trim(),
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
              ],
              if (hiderStationLengthDetail != null) ...[
                Text(
                  'Your nearest station: ${hiderStationLengthDetail.hiderStationName} (${hiderStationLengthDetail.hiderLength} ${hiderStationLengthDetail.hiderLength == 1 ? 'letter' : 'letters'})',
                  style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                ),
                const SizedBox(height: 8),
              ],
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.amber.shade100,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  current.isHeldForMissingGps
                      ? 'Held — waiting for Hider GPS'
                      : isMissingGps
                          ? 'Awaiting Hider GPS  •  Sends in $mins:$rem'
                          : current.isWaitingForAnswer
                              ? 'Answer: ${liveLabel ?? current.answerLabel}  •  Sends in $mins:$rem'
                              : 'Answer: ${current.answerLabel}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Colors.amber.shade900,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                isMissingGps
                    ? 'Enable GPS to evaluate & send this answer, or hold until GPS is available.'
                    : 'Send the answer now or move during the 5:00 timer — it evaluates from your GPS when sent.',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: closeOnce,
              child: Text(current.isHeldForMissingGps ? 'Later' : 'Wait'),
            ),
            FilledButton.icon(
              onPressed: () async {
                final ok = await controller.answerQuestionEarly(current.id);
                if (!ctx.mounted) return;
                if (ok) {
                  closeOnce();
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Hider GPS is still unavailable — enable GPS to send the answer.',
                      ),
                    ),
                  );
                }
              },
              icon: Icon(
                isMissingGps ? Icons.my_location : Icons.send,
                size: 16,
              ),
              label: Text(
                isMissingGps ? 'Enable GPS & Send' : 'Send Answer',
              ),
            ),
          ],
        );
        },
      );
    },
  );
}

/// Shows an in-app popup when a question has been answered (for Seekers when
/// an answer arrives, or for Hiders when a pending question auto-answers).
Future<void> showAnsweredQuestionPopup(
  BuildContext context,
  GameController controller,
  TrackedQuestion question, {
  required bool isHider,
}) {
  final costMultiplier = controller.questionCostMultiplierById(question.id);
  final costLabel = controller.formatQuestionCost(
    question.type,
    costMultiplier,
  );
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Row(
        children: [
          Icon(
            isHider ? Icons.check_circle : Icons.mark_chat_read,
            color: const Color(0xFF0F766E),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              isHider ? 'Question Answered' : 'Answer Arrived',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            question.title,
            style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
          ),
          const SizedBox(height: 2),
          Text(
            costLabel,
            style: Theme.of(ctx).textTheme.labelMedium?.copyWith(
                  color: const Color(0xFF0F766E),
                  fontWeight: FontWeight.w700,
                ),
          ),
          const SizedBox(height: 6),
          if (question.notes.trim().isNotEmpty) ...[
            Text(
              question.notes.trim(),
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
          ],
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFF0F766E).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              'Answer: ${question.answerLabel}',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: Color(0xFF0F766E),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            isHider
                ? 'This answer has been sent to the Seekers.'
                : 'The map has been updated with this answer.',
            style: Theme.of(ctx).textTheme.bodySmall,
          ),
        ],
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}

/// Shows an in-app popup to Seekers when the Hider plays a new curse.
Future<void> showCurseReceivedPopup(
  BuildContext context,
  HiderCard curse,
) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.auto_fix_high, color: Colors.deepPurple),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'Curse Played',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            curse.name,
            style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
          ),
          if (curse.description.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.deepPurple.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                curse.description.trim(),
                style: Theme.of(ctx).textTheme.bodyMedium,
              ),
            ),
          ],
        ],
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}
