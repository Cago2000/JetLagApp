import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/lobby_models.dart';
import '../models/question_models.dart';
import '../state/game_controller.dart';
import 'map_hud_widgets.dart';

/// Prompts the Hider with an incoming question and lets them choose to send
/// the automatic GPS-evaluated response early or wait out the 5-minute timer.
Future<void> showHiderQuestionPopup(
  BuildContext context,
  GameController controller,
  TrackedQuestion question,
) {
  var closed = false;
  return showAppDialog<void>(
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
        final isPhoto = current is PhotoQuestion;
        final liveLabel = controller.livePendingAnswerLabel(current);
        final isMissingGps =
            !isPhoto && current.isAwaitingHiderGps && liveLabel == null;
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

        final dialogTheme = Theme.of(ctx);
        final isJetLag = isJetLagHudTheme(dialogTheme);
        final isDark = dialogTheme.brightness == Brightness.dark;
        final bannerBg = (isJetLag || isDark)
            ? jetLagLightBlueTagColor
            : Colors.lightBlue.shade100;
        final bannerFg =
            (isJetLag || isDark) ? Colors.white : Colors.lightBlue.shade900;

        return AlertDialog(
          title: Row(
            children: [
              Icon(
                isPhoto ? Icons.photo_camera : Icons.quiz,
                color: (isJetLag || isDark)
                    ? Colors.white
                    : dialogTheme.colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isPhoto ? 'Incoming Photo Question' : 'Incoming Question',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: (isJetLag || isDark) ? Colors.white : null,
                  ),
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
              Text(
                current.popupTitle,
                style: dialogTheme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: (isJetLag || isDark) ? Colors.white : null,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                costLabel,
                style: dialogTheme.textTheme.bodyMedium?.copyWith(
                  color: (isJetLag || isDark) ? Colors.white : null,
                ),
              ),
              const SizedBox(height: 8),
              if (current is PhotoQuestion) ...[
                Text(
                  current.category.specification,
                  style: dialogTheme.textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
              ],
              if (current.notes.trim().isNotEmpty) ...[
                Text(
                  current.notes.trim(),
                  style: dialogTheme.textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
              ],
              if (hiderStationLengthDetail != null) ...[
                Text(
                  'Your nearest station: ${hiderStationLengthDetail.hiderStationName} (${hiderStationLengthDetail.hiderLength} ${hiderStationLengthDetail.hiderLength == 1 ? 'letter' : 'letters'})',
                  style: dialogTheme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                ),
                const SizedBox(height: 8),
              ],
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: bannerBg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  isPhoto
                      ? (current.isWaitingForAnswer
                          ? 'Time left: $mins:$rem  •  Send photo via chat'
                          : 'Time ran out')
                      : current.isHeldForMissingGps
                          ? 'Held — waiting for Hider GPS'
                          : isMissingGps
                              ? 'Awaiting Hider GPS  •  Sends in $mins:$rem'
                              : current.isWaitingForAnswer
                                  ? 'Answer: ${liveLabel ?? current.answerLabel}  •  Sends in $mins:$rem'
                                  : 'Answer: ${current.answerLabel}',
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
          actions: isPhoto
              ? [
                  TextButton(
                    onPressed: closeOnce,
                    child: const Text('Wait', maxLines: 1, softWrap: false),
                  ),
                  FilledButton.icon(
                    onPressed: () async {
                      final ok = await controller.answerQuestionEarly(
                        current.id,
                      );
                      if (ok && ctx.mounted) {
                        closeOnce();
                      }
                    },
                    icon: const Icon(Icons.check_circle_outline, size: 16),
                    label: const Text(
                      'Mark Answered',
                      maxLines: 1,
                      softWrap: false,
                    ),
                  ),
                ]
              : [
                  TextButton(
                    onPressed: closeOnce,
                    child: Text(
                      current.isHeldForMissingGps ? 'Later' : 'Wait',
                      maxLines: 1,
                      softWrap: false,
                    ),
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
                      maxLines: 1,
                      softWrap: false,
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
  final photo = question is PhotoQuestion ? question : null;
  final isPhotoExpired = photo != null && !photo.isAnswered;
  return showAppDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Row(
        children: [
          Icon(
            isPhotoExpired
                ? Icons.timer_off
                : (isHider || photo != null
                    ? Icons.check_circle
                    : Icons.mark_chat_read),
            color: isPhotoExpired
                ? (Theme.of(ctx).brightness == Brightness.dark
                    ? Colors.amber.shade300
                    : Colors.amber.shade800)
                : Theme.of(ctx).colorScheme.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              photo != null
                  ? (photo.isAnswered ? 'Photo Answered' : 'Photo Time Ran Out')
                  : (isHider ? 'Question Answered' : 'Answer Arrived'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            question.popupTitle,
            style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: Theme.of(ctx).brightness == Brightness.dark
                      ? Colors.white
                      : null,
                ),
          ),
          const SizedBox(height: 2),
          Text(
            costLabel,
            style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(ctx).brightness == Brightness.dark
                      ? Colors.white
                      : null,
                ),
          ),
          const SizedBox(height: 6),
          if (photo != null) ...[
            Text(
              photo.category.specification,
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
          ],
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
              color: isPhotoExpired
                  ? (Theme.of(ctx).brightness == Brightness.dark
                      ? const Color(0xFF3B2B08)
                      : Colors.amber.shade100)
                  : Theme.of(ctx).colorScheme.primary.withValues(
                        alpha: Theme.of(ctx).brightness == Brightness.dark
                            ? 0.20
                            : 0.12,
                      ),
              borderRadius: BorderRadius.circular(8),
              border: Theme.of(ctx).brightness == Brightness.dark &&
                      !isPhotoExpired
                  ? Border.all(
                      color: Theme.of(ctx)
                          .colorScheme
                          .primary
                          .withValues(alpha: 0.55),
                    )
                  : null,
            ),
            child: Text(
              photo != null
                  ? (photo.isAnswered
                      ? 'Photo sent (cleared early)'
                      : 'Time ran out (${photo.timeLimitMinutes} min limit)')
                  : 'Answer: ${question.answerLabel}',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: isPhotoExpired
                    ? (Theme.of(ctx).brightness == Brightness.dark
                        ? Colors.amber.shade200
                        : Colors.amber.shade900)
                    : (Theme.of(ctx).brightness == Brightness.dark
                        ? Colors.white
                        : Theme.of(ctx).colorScheme.primary),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            photo != null
                ? (photo.isAnswered
                    ? (isHider
                        ? 'Marked as answered and synced to Seekers.'
                        : 'The Hider marked this photo question as answered in chat.')
                    : 'Time ran out before this photo question was marked answered.')
                : (isHider
                    ? 'This answer has been sent to the Seekers.'
                    : 'The map has been updated with this answer.'),
            style: Theme.of(ctx).textTheme.bodySmall,
          ),
        ],
      ),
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
  return showAppDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Row(
        children: [
          Icon(
            Icons.auto_fix_high,
            color: Theme.of(ctx).brightness == Brightness.dark
                ? Colors.deepPurple.shade200
                : Colors.deepPurple.shade400,
          ),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'Curse Played',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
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
                color: Colors.deepPurple.withValues(
                  alpha: Theme.of(ctx).brightness == Brightness.dark ? 0.28 : 0.10,
                ),
                borderRadius: BorderRadius.circular(8),
                border: Theme.of(ctx).brightness == Brightness.dark
                    ? Border.all(
                        color: Colors.deepPurple.shade300.withValues(alpha: 0.45),
                      )
                    : null,
              ),
              child: Text(
                curse.description.trim(),
                style: Theme.of(ctx).textTheme.bodyMedium,
              ),
            ),
          ],
        ],
      ),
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
