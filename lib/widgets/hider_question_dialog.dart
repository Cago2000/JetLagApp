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
                  current.isWaitingForAnswer
                      ? 'Answer: ${current.answerLabel}  •  Sends in $mins:$rem'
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
                'Send the answer now or wait out the 5:00 timer.',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Wait 5:00'),
            ),
            FilledButton.icon(
              onPressed: () async {
                Navigator.of(ctx).pop();
                await controller.answerQuestionEarly(current.id);
              },
              icon: const Icon(Icons.send, size: 16),
              label: const Text('Send Answer'),
            ),
          ],
        );
      },
    ),
  );
}
