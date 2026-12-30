import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/lobby_models.dart';
import '../models/question_models.dart';
import '../state/game_controller.dart';
import 'curse_widgets.dart';
import 'ui_kit.dart';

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
        listenable:
            Listenable.merge([controller, controller.clockTickListenable]),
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
          final showVeto = current.canBeVetoedOrRandomized &&
              controller.vetoTokens > 0;
          final showRandomize = current.canBeVetoedOrRandomized &&
              controller.randomizeTokens > 0 &&
              controller.canRandomizeQuestion(current);
        final formattedWait = formatMmSs(current.answerWaitRemainingSeconds);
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
                hiderStationLocationOverride:
                    controller.activeGame.hidingStation,
              )
            : null;

        final dialogTheme = Theme.of(ctx);
        final isJetLag = isJetLagHudTheme(dialogTheme);
        final isDark = dialogTheme.brightness == Brightness.dark;
        final bannerColors = infoBannerColors(dialogTheme);
        final bannerBg = bannerColors.background;
        final bannerFg = bannerColors.foreground;
        final answerBtnBg = (isJetLag || isDark)
            ? jetLagLightBlueTagColor
            : Colors.lightBlue.shade600;
        final waitBtnBorder = (isJetLag || isDark)
            ? const Color(0xFF6B84A0)
            : jetLagNavyColor;

        return AlertDialog(
          title: Row(
            children: [
              Icon(
                current.isRandomizedReplacement
                    ? Icons.shuffle
                    : (isPhoto ? Icons.photo_camera : Icons.quiz),
                color: current.isRandomizedReplacement
                    ? jetLagPowerupRandomizeOrange
                    : (isJetLag || isDark)
                        ? Colors.white
                        : dialogTheme.colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  current.isRandomizedReplacement
                      ? 'Randomized Question'
                      : (isPhoto ? 'Incoming Photo Question' : 'Incoming Question'),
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
                          ? 'Time left: $formattedWait  •  Send photo via chat'
                          : 'Time ran out')
                      : current.isHeldForMissingGps
                          ? 'Held — waiting for Hider GPS'
                          : isMissingGps
                              ? 'Awaiting Hider GPS  •  Sends in $formattedWait'
                              : current.isWaitingForAnswer
                                  ? 'Answer: ${liveLabel ?? current.answerLabel}  •  Sends in $formattedWait'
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
          actions: [
            SizedBox(
              width: double.maxFinite,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      if (isPhoto) ...[
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: answerBtnBg,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () async {
                            final ok = await controller.answerQuestionEarly(
                              current.id,
                              outcome: true,
                            );
                            if (ok && ctx.mounted) {
                              closeOnce();
                            }
                          },
                          icon: const Icon(Icons.check_circle_outline, size: 16),
                          label: const Text(
                            'Photo sent',
                            maxLines: 1,
                            softWrap: false,
                          ),
                        ),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.deepOrange.shade700,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () async {
                            final ok = await controller.answerQuestionEarly(
                              current.id,
                              cannotSendPhoto: true,
                            );
                            if (ok && ctx.mounted) {
                              closeOnce();
                            }
                          },
                          icon: const Icon(
                            Icons.no_photography_outlined,
                            size: 16,
                          ),
                          label: const Text(
                            'Cannot send photo',
                            maxLines: 1,
                            softWrap: false,
                          ),
                        ),
                      ] else
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: answerBtnBg,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () async {
                            final ok =
                                await controller.answerQuestionEarly(current.id);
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
                          label: const Text(
                            'Answer',
                            maxLines: 1,
                            softWrap: false,
                          ),
                        ),
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          backgroundColor: jetLagNavyColor,
                          foregroundColor: Colors.white,
                          side: BorderSide(color: waitBtnBorder, width: 1.5),
                        ),
                        onPressed: closeOnce,
                        child: Text(
                          isPhoto
                              ? 'Wait'
                              : (current.isHeldForMissingGps ? 'Later' : 'Wait'),
                          maxLines: 1,
                          softWrap: false,
                        ),
                      ),
                    ],
                  ),
                  if (showVeto || showRandomize) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (showVeto)
                          buildPowerupFilledButton(
                            buttonKey: Key('popup_veto_${current.id}'),
                            label: 'Veto',
                            icon: Icons.block,
                            backgroundColor: jetLagPowerupVetoRed,
                            onPressed: () async {
                              final confirmed = await showConfirmPowerupDialog(
                                ctx,
                                isVeto: true,
                                question: current,
                                tokenCount: controller.vetoTokens,
                              );
                              if (!confirmed || !ctx.mounted) return;
                              final ok =
                                  await controller.vetoQuestion(current.id);
                              if (ok && ctx.mounted) {
                                closeOnce();
                              }
                            },
                          ),
                        if (showRandomize)
                          buildPowerupFilledButton(
                            buttonKey: Key('popup_randomize_${current.id}'),
                            label: 'Randomize',
                            icon: Icons.shuffle,
                            backgroundColor: jetLagPowerupRandomizeOrange,
                            onPressed: () async {
                              final confirmed = await showConfirmPowerupDialog(
                                ctx,
                                isVeto: false,
                                question: current,
                                tokenCount: controller.randomizeTokens,
                              );
                              if (!confirmed || !ctx.mounted) return;
                              final replacement = await controller
                                  .randomizeQuestion(current.id);
                              if (replacement != null && ctx.mounted) {
                                closeOnce();
                              }
                            },
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
        },
      );
    },
  );
}

const Color jetLagPowerupVetoRed = Color(0xFFE03E42);
const Color jetLagPowerupRandomizeOrange = JetLagPalette.activeOrange;

/// Full solid-colored action button shared by Veto and Randomize actions.
Widget buildPowerupFilledButton({
  Key? buttonKey,
  required String label,
  required IconData icon,
  required Color backgroundColor,
  required VoidCallback onPressed,
  bool compact = false,
}) {
  return FilledButton.icon(
    key: buttonKey,
    style: FilledButton.styleFrom(
      backgroundColor: backgroundColor,
      foregroundColor: Colors.white,
      padding: compact
          ? const EdgeInsets.symmetric(horizontal: 12, vertical: 6)
          : null,
      minimumSize: compact ? const Size(0, 34) : null,
      tapTargetSize: compact ? MaterialTapTargetSize.shrinkWrap : null,
    ),
    onPressed: onPressed,
    icon: Icon(icon, size: compact ? 15 : 16),
    label: FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        label,
        maxLines: 1,
        softWrap: false,
      ),
    ),
  );
}

/// Option 4 confirmation dialog showing how many Vetoes/Randomizes remain.
Future<bool> showConfirmPowerupDialog(
  BuildContext context, {
  required bool isVeto,
  required TrackedQuestion question,
  required int tokenCount,
}) async {
  final accent =
      isVeto ? jetLagPowerupVetoRed : jetLagPowerupRandomizeOrange;
  final countLabel = isVeto
      ? (tokenCount == 1 ? 'Veto' : 'Vetoes')
      : (tokenCount == 1 ? 'Randomize' : 'Randomizes');
  final confirmed = await showAppDialog<bool>(
    context: context,
    builder: (ctx) {
      final isDark = Theme.of(ctx).brightness == Brightness.dark;
      return AlertDialog(
        title: Row(
          children: [
            Icon(
              isVeto ? Icons.block : Icons.shuffle,
              color: accent,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                isVeto ? 'Veto Question?' : 'Randomize Question?',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              question.popupTitle,
              style: Theme.of(ctx).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: isDark ? Colors.white : null,
                  ),
            ),
            const SizedBox(height: 6),
            Text(
              isVeto
                  ? 'Cancels this question without answering. Asking it again costs 2x.'
                  : 'Replaces this question with another in the same category.',
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: isDark ? 0.22 : 0.12),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: accent.withValues(alpha: 0.6)),
              ),
              child: Text(
                'You have $tokenCount $countLabel left',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : accent,
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            key: Key(
              isVeto ? 'confirm_veto_dialog_btn' : 'confirm_randomize_dialog_btn',
            ),
            style: FilledButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            icon: Icon(isVeto ? Icons.block : Icons.shuffle, size: 16),
            label: const Text('Confirm'),
          ),
        ],
      );
    },
  );
  return confirmed ?? false;
}

/// Shows an in-app popup when a question has been answered (for Seekers when
/// an answer arrives, or for Hiders when a pending question auto-answers).
Future<void> showAnsweredQuestionPopup(
  BuildContext context,
  GameController controller,
  TrackedQuestion question, {
  required bool isHider,
}) {
  final costMultiplier =
      controller.effectiveQuestionCostMultiplierById(question.id);
  final costLabel = controller.formatQuestionCost(
    question.type,
    costMultiplier,
  );
  final photo = question is PhotoQuestion ? question : null;
  final isPhotoExpired = photo != null && !photo.isAnswered && !photo.cannotSend;
  final isPhotoWarning = photo != null && !photo.isAnswered;
  return showAppDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Row(
        children: [
          Icon(
            photo?.cannotSend == true
                ? Icons.no_photography_outlined
                : isPhotoExpired
                    ? Icons.timer_off
                    : (isHider || photo != null
                        ? Icons.check_circle
                        : Icons.mark_chat_read),
            color: isPhotoWarning
                ? (Theme.of(ctx).brightness == Brightness.dark
                    ? Colors.amber.shade300
                    : Colors.amber.shade800)
                : Theme.of(ctx).colorScheme.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              photo != null
                  ? (photo.isAnswered
                      ? 'Photo Answered'
                      : (photo.cannotSend
                          ? 'Cannot Send Photo'
                          : 'Photo Time Ran Out'))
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
              color: isPhotoWarning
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
                      !isPhotoWarning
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
                      ? photo.positiveAnswerLabel
                      : (photo.cannotSend
                          ? 'Cannot send photo'
                          : 'Time ran out (${photo.timeLimitMinutes} min limit)'))
                  : 'Answer: ${question.answerLabel}',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: isPhotoWarning
                    ? (Theme.of(ctx).brightness == Brightness.dark
                        ? Colors.amber.shade200
                        : Colors.amber.shade900)
                    : (Theme.of(ctx).brightness == Brightness.dark
                        ? Colors.white
                        : Theme.of(ctx).colorScheme.primary),
              ),
            ),
          ),
          if (isPhotoExpired) ...[
            const SizedBox(height: 10),
            Text(
              'Time ran out before this photo question was marked answered.',
              style: Theme.of(ctx).textTheme.bodySmall,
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

/// Shows an in-app popup to Seekers when the Hider vetoes a pending question.
/// Auto-closes if dismissed externally via the push notification `OK` action.
Future<void> showQuestionVetoedPopup(
  BuildContext context,
  GameController controller,
  TrackedQuestion question,
) {
  final costLabel = controller.formatQuestionCost(
    question.type,
    controller.questionCostMultiplierById(question.id),
  );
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
          if (controller.isVetoPopupDismissed(question.id) && !closed) {
            WidgetsBinding.instance.addPostFrameCallback((_) => closeOnce());
          }
          final isDark = Theme.of(ctx).brightness == Brightness.dark;
          final accent =
              isDark ? Colors.redAccent.shade100 : Colors.red.shade700;
          return AlertDialog(
            title: Row(
              children: [
                Icon(Icons.block, color: accent),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Question Vetoed',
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
                    question.popupTitle,
                    style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: isDark ? Colors.white : null,
                        ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    costLabel,
                    style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                          color: isDark ? Colors.white : null,
                        ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.red.withValues(alpha: isDark ? 0.24 : 0.10),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: accent.withValues(alpha: 0.55),
                      ),
                    ),
                    child: Text(
                      'Vetoed by Hiders  •  Next ask costs 2x',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.white : accent,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              FilledButton(
                onPressed: closeOnce,
                child: const Text('OK'),
              ),
            ],
          );
        },
      );
    },
  );
}

/// Shows an in-app popup to Seekers when the Hider randomizes a question.
Future<void> showQuestionRandomizedPopup(
  BuildContext context,
  GameController controller,
  RandomizedQuestionAlert alert,
) {
  final original = alert.original;
  final replacement = alert.replacement;
  final costLabel = controller.formatQuestionCost(
    replacement.type,
    controller.effectiveQuestionCostMultiplierById(replacement.id),
  );
  return showAppDialog<void>(
    context: context,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      final isDark = theme.brightness == Brightness.dark;
      final bannerColors = infoBannerColors(theme);
      final bannerBg = bannerColors.background;
      final bannerFg = bannerColors.foreground;
      return AlertDialog(
        title: Row(
          children: [
            Icon(
              Icons.shuffle,
              color: isDark ? Colors.orange.shade300 : Colors.deepOrange,
            ),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'Question Randomized',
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
              if (original != null) ...[
                Text(
                  'Replaced: ${original.popupTitle}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
              ],
              Text(
                replacement.popupTitle,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : null,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                costLabel,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: isDark ? Colors.white : null,
                ),
              ),
              if (replacement is PhotoQuestion) ...[
                const SizedBox(height: 6),
                Text(
                  replacement.category.specification,
                  style: theme.textTheme.bodySmall,
                ),
              ],
              const SizedBox(height: 10),
              ListenableBuilder(
                listenable: Listenable.merge([
                  controller,
                  controller.clockTickListenable,
                ]),
                builder: (_, _) {
                  final live = controller.activeGame.questions
                          .where((q) => q.id == replacement.id)
                          .firstOrNull ??
                      replacement;
                  final waitLabel = formatMmSs(live.answerWaitRemainingSeconds);
                  final statusLine = live.isAnswerRevealed
                      ? 'Answer: ${live.answerLabel}'
                      : live is PhotoQuestion
                          ? 'Photo question  •  Send via chat ($waitLabel)'
                          : 'Waiting ($waitLabel)';
                  return Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: bannerBg,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      statusLine,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: bannerFg,
                      ),
                    ),
                  );
                },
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
      );
    },
  );
}

/// Shows an in-app popup to Seekers when the Hider plays a new curse.
Future<void> showCurseReceivedPopup(
  BuildContext context,
  HiderCard curse, {
  GameController? controller,
  GameSize? gameSize,
}) {
  final resolved =
      gameSize != null ? CardCatalog.resolveForGameSize(curse, gameSize) : curse;
  return _showCursePopup(
    context,
    controller: controller,
    curseId: resolved.id,
    icon: Icons.auto_fix_high,
    title: 'Curse Played',
    curseName: resolved.name,
    detailText: resolved.description.trim(),
    castingCost: (resolved.castingCost ?? '').trim(),
    blocksQuestions: resolved.effectiveBlocksQuestions,
    expiresAtEpochMs: resolved.hasTimer ? resolved.expiresAtEpochMs : null,
  );
}

/// Shows an in-app popup to Hiders when Seekers clear an active curse.
Future<void> showCurseClearedPopup(
  BuildContext context,
  HiderCard curse,
) =>
    _showCursePopup(
      context,
      icon: Icons.check_circle,
      title: 'Curse Cleared',
      curseName: curse.name,
      detailText: 'Seekers cleared "${curse.name}".',
    );

/// Shows an in-app popup when a timed curse automatically expires.
Future<void> showCurseExpiredPopup(
  BuildContext context,
  HiderCard curse, {
  bool isHider = false,
}) =>
    _showCursePopup(
      context,
      icon: Icons.timer_off_outlined,
      title: 'Curse Expired',
      curseName: curse.name,
      detailText: isHider
          ? 'The timer for "${curse.name}" has expired. Seekers are no longer afflicted by this curse.'
          : 'The timer for "${curse.name}" has expired. You are no longer afflicted by this curse.',
    );

/// Shows an in-app popup to Hiders when Seekers start or end the Endgame.
Future<void> showEndgameStatusPopup(
  BuildContext context,
  EndgameAlert alert,
) {
  return _showCursePopup(
    context,
    icon: alert.isStarted ? Icons.flag_circle : Icons.flag_outlined,
    iconColorBuilder: (dialogCtx) =>
        Theme.of(dialogCtx).brightness == Brightness.dark
            ? Colors.deepOrange.shade300
            : Colors.deepOrange.shade700,
    title: alert.isStarted ? 'Endgame Started' : 'Endgame Ended',
    curseName: '',
    detailText: alert.isStarted
        ? 'Endgame was started at: ${alert.stationName}'
        : 'Endgame was aborted at: ${alert.stationName}',
  );
}

Future<void> _showCursePopup(
  BuildContext context, {
  GameController? controller,
  String? curseId,
  required IconData icon,
  Color? iconColor,
  Color Function(BuildContext dialogCtx)? iconColorBuilder,
  required String title,
  required String curseName,
  required String detailText,
  String castingCost = '',
  bool blocksQuestions = false,
  int? expiresAtEpochMs,
}) {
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

      Widget buildDialog(BuildContext dialogCtx) {
        if (controller != null &&
            curseId != null &&
            expiresAtEpochMs != null &&
            !closed) {
          final match = controller.activeGame.cards
              .where((c) => c.id == curseId)
              .firstOrNull;
          if (match != null && match.isPlayed) {
            WidgetsBinding.instance.addPostFrameCallback((_) => closeOnce());
          }
        }
        return AlertDialog(
          title: Row(
            children: [
              Icon(
                icon,
                color: iconColorBuilder?.call(dialogCtx) ??
                    iconColor ??
                    (Theme.of(dialogCtx).brightness == Brightness.dark
                        ? Colors.deepPurple.shade200
                        : Colors.deepPurple.shade400),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (blocksQuestions) ...[
                const SizedBox(width: 8),
                const NoQuestionsBlockedIcon(),
              ],
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (curseName.isNotEmpty)
                  Text(
                    curseName,
                    style: Theme.of(dialogCtx).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                if (detailText.isNotEmpty) ...[
                  if (curseName.isNotEmpty) const SizedBox(height: 8),
                  Text(
                    detailText,
                    key: const Key('curse_popup_description'),
                    style: Theme.of(dialogCtx).textTheme.bodyMedium?.copyWith(
                          height: 1.35,
                        ),
                  ),
                ],
                if (expiresAtEpochMs != null) ...[
                  const SizedBox(height: 10),
                  _CursePopupTimerBanner(
                    key: const Key('curse_popup_timer'),
                    expiresAtEpochMs: expiresAtEpochMs,
                    clockTickListenable: controller?.clockTickListenable,
                  ),
                ],
                if (castingCost.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  CurseCastingCostBox(castingCost: castingCost),
                ],
              ],
            ),
          ),
          actions: [
            FilledButton(
              onPressed: closeOnce,
              child: const Text('OK'),
            ),
          ],
        );
      }

      if (controller != null && expiresAtEpochMs != null) {
        return ListenableBuilder(
          listenable:
              Listenable.merge([controller, controller.clockTickListenable]),
          builder: (dialogCtx, _) => buildDialog(dialogCtx),
        );
      }
      return buildDialog(ctx);
    },
  );
}

class _CursePopupTimerBanner extends StatefulWidget {
  const _CursePopupTimerBanner({
    super.key,
    required this.expiresAtEpochMs,
    this.clockTickListenable,
  });

  final int expiresAtEpochMs;
  final Listenable? clockTickListenable;

  @override
  State<_CursePopupTimerBanner> createState() => _CursePopupTimerBannerState();
}

class _CursePopupTimerBannerState extends State<_CursePopupTimerBanner> {
  Timer? _fallbackTimer;

  @override
  void initState() {
    super.initState();
    if (widget.clockTickListenable == null) {
      _fallbackTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _fallbackTimer?.cancel();
    super.dispose();
  }

  Widget _buildBanner(BuildContext context) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final diffMs = widget.expiresAtEpochMs - nowMs;
    final remSeconds = diffMs <= 0 ? 0 : (diffMs / 1000).ceil();
    final dialogTheme = Theme.of(context);
    final bannerColors = infoBannerColors(dialogTheme);
    final formatted = CardCatalog.formatCountdownSeconds(remSeconds);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: bannerColors.background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(
            Icons.timer_outlined,
            size: 18,
            color: bannerColors.foreground,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              remSeconds > 0 ? 'Time left: $formatted' : 'Expired',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: bannerColors.foreground,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final listenable = widget.clockTickListenable;
    if (listenable != null) {
      return ListenableBuilder(
        listenable: listenable,
        builder: (ctx, _) => _buildBanner(ctx),
      );
    }
    return _buildBanner(context);
  }
}
