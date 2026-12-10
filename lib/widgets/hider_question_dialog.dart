import 'package:material_ui/material_ui.dart';

import '../models/question_models.dart';
import '../state/game_controller.dart';

/// Prompts the Hider with an incoming question and lets them choose to send
/// the automatic GPS-evaluated response early or wait out the 5-minute timer.
Future<void> showHiderQuestionPopup(
  BuildContext context,
  GameController controller,
  TrackedQuestion question,
) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => ListenableBuilder(
      listenable: controller,
      builder: (ctx, _) {
        final current = controller.activeGame.questions
                .where((q) => q.id == question.id)
                .firstOrNull ??
            question;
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
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(current.isHeldForMissingGps ? 'Later' : 'Wait 5:00'),
            ),
            FilledButton.icon(
              onPressed: () async {
                final ok = await controller.answerQuestionEarly(current.id);
                if (!ctx.mounted) return;
                if (ok) {
                  Navigator.of(ctx).pop();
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
    ),
  );
}
