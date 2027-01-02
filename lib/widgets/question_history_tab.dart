import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../models/question_models.dart';
import '../state/game_controller.dart';
import 'hider_question_dialog.dart';
import 'ui_kit.dart';

enum _QuestionFilter { all, active, radar, thermometer, measuring, matching, tentacles, photo }

/// Displays all Radar, Thermometer, and Measuring questions with toggle & undo.
class QuestionHistoryTab extends StatefulWidget {
  const QuestionHistoryTab({
    super.key,
    required this.controller,
    this.onLocateOnMap,
  });

  final GameController controller;
  final void Function(GeoPoint point)? onLocateOnMap;

  @override
  State<QuestionHistoryTab> createState() => _QuestionHistoryTabState();
}

class _QuestionHistoryTabState extends State<QuestionHistoryTab> {
  _QuestionFilter _filter = _QuestionFilter.all;

  static _QuestionFilter _filterForType(QuestionType type) => switch (type) {
        QuestionType.radar => _QuestionFilter.radar,
        QuestionType.thermometer => _QuestionFilter.thermometer,
        QuestionType.measuring => _QuestionFilter.measuring,
        QuestionType.matching => _QuestionFilter.matching,
        QuestionType.tentacles => _QuestionFilter.tentacles,
        QuestionType.photo => _QuestionFilter.photo,
      };

  static String _filterLabel(_QuestionFilter f) => switch (f) {
        _QuestionFilter.all => 'All',
        _QuestionFilter.active => 'Visible',
        _QuestionFilter.radar => 'Radar',
        _QuestionFilter.thermometer => 'Thermo',
        _QuestionFilter.measuring => 'Measure',
        _QuestionFilter.matching => 'Match',
        _QuestionFilter.tentacles => 'Tentacles',
        _QuestionFilter.photo => 'Photo',
      };

  bool _matchesFilter(TrackedQuestion q) => switch (_filter) {
        _QuestionFilter.all => true,
        _QuestionFilter.active => q.isActive,
        _QuestionFilter.radar => q.type == QuestionType.radar,
        _QuestionFilter.thermometer => q.type == QuestionType.thermometer,
        _QuestionFilter.measuring => q.type == QuestionType.measuring,
        _QuestionFilter.matching => q.type == QuestionType.matching,
        _QuestionFilter.tentacles => q.type == QuestionType.tentacles,
        _QuestionFilter.photo => q.type == QuestionType.photo,
      };

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final onLocateOnMap = widget.onLocateOnMap;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final questions = controller.activeGame.questions;
        final isHider = controller.activeGame.role == PlayerRole.hider;
        final hidePendingAnswer =
            controller.activeGame.role == PlayerRole.seeker &&
                !controller.debugRevealHiderToSeeker;
        final isJetLag = controller.themeMode == AppThemeMode.jetLag;
        final canEditQuestions = !isHider;

        Widget buildContent(BuildContext tabCtx) {
          final presentTypes = <QuestionType>{
            for (final q in questions) q.type,
          };
          final availableFilters = <_QuestionFilter>[
            _QuestionFilter.all,
            _QuestionFilter.active,
            for (final t in QuestionType.values)
              if (presentTypes.contains(t)) _filterForType(t),
          ];
          final effectiveFilter = availableFilters.contains(_filter)
              ? _filter
              : _QuestionFilter.all;

          final displayEntries = <({int index, int? linkedOriginalIndex})>[];
          var cursor = questions.length - 1;
          while (cursor >= 0) {
            final cur = questions[cursor];
            if (cur.isRandomizedReplacement &&
                cursor > 0 &&
                questions[cursor - 1].isRandomizedReplaced) {
              if (effectiveFilter == _QuestionFilter.all ||
                  _matchesFilter(cur) ||
                  _matchesFilter(questions[cursor - 1])) {
                displayEntries.add((
                  index: cursor,
                  linkedOriginalIndex: cursor - 1,
                ));
              }
              cursor -= 2;
            } else {
              if (effectiveFilter == _QuestionFilter.all ||
                  _matchesFilter(cur)) {
                displayEntries.add((index: cursor, linkedOriginalIndex: null));
              }
              cursor -= 1;
            }
          }

          final toggleableQuestions = questions
              .where((q) => q.isAnswerRevealed && q is! PhotoQuestion)
              .toList();
          final anyVisibleOnMap = toggleableQuestions.any((q) => q.isActive);

          Widget buildCardAt(int index, {required double bottomMargin}) {
            final q = questions[index];
            final repeatMultiplier =
                controller.questionCostMultiplierAt(index);
            final effectiveCostMultiplier =
                controller.effectiveQuestionCostMultiplierAt(index);
            final costLabel = controller.formatQuestionCost(
              q.type,
              effectiveCostMultiplier,
            );
            final isPreviewOn = q.isWaitingForAnswer &&
                q is! PhotoQuestion &&
                controller.isPendingQuestionPreviewEnabled(q.id);
            final photoSpotTarget = (q is PhotoQuestion &&
                    (isHider || controller.debugRevealHiderToSeeker))
                ? q.randomLocationTargetPoint(
                    controller.activeGame.hidingStation,
                  )
                : null;
            final locateTarget = q.originPosition ?? photoSpotTarget;
            return _QuestionCard(
              number: index + 1,
              repeatNumber: repeatMultiplier,
              question: q,
              costLabel: costLabel,
              isHider: isHider,
              hasPhotoMapPin: photoSpotTarget != null,
              isPreviewingPending: isPreviewOn,
              hasHiderGps:
                  controller.effectiveHiderGroupLocation != null,
              hidePendingAnswer: hidePendingAnswer,
              canHiderAnswerEarly:
                  isHider && q.isWaitingForAnswer,
              canVeto: isHider &&
                  q.canBeVetoedOrRandomized &&
                  controller.vetoTokens > 0,
              canRandomize: isHider &&
                  q.canBeVetoedOrRandomized &&
                  controller.randomizeTokens > 0 &&
                  controller.canRandomizeQuestion(q),
              onVeto: () async {
                final confirmed = await showConfirmPowerupDialog(
                  tabCtx,
                  isVeto: true,
                  question: q,
                  tokenCount: controller.vetoTokens,
                );
                if (!confirmed) return;
                await controller.vetoQuestion(q.id);
              },
              onRandomize: () async {
                final confirmed = await showConfirmPowerupDialog(
                  tabCtx,
                  isVeto: false,
                  question: q,
                  tokenCount: controller.randomizeTokens,
                );
                if (!confirmed) return;
                await controller.randomizeQuestion(q.id);
              },
              bottomMargin: bottomMargin,
              liveHiderAnswerLabel: isHider
                  ? controller.livePendingAnswerLabel(q)
                  : null,
              onSendAutoAnswerEarly: () async {
                final ok =
                    await controller.answerQuestionEarly(q.id);
                if (!ok && tabCtx.mounted) {
                  ScaffoldMessenger.of(tabCtx).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Hider GPS is still unavailable — enable GPS to send the answer.',
                      ),
                    ),
                  );
                }
              },
              onCannotSendPhoto: q is PhotoQuestion
                  ? () async {
                      await controller.answerQuestionEarly(
                        q.id,
                        cannotSendPhoto: true,
                      );
                    }
                  : null,
              onToggle: () {
                if (photoSpotTarget == null &&
                    q.isWaitingForAnswer &&
                    isHider &&
                    !isPreviewOn &&
                    controller.effectiveHiderGroupLocation == null) {
                  ScaffoldMessenger.of(tabCtx).showSnackBar(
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
              onLocateOnMap: (locateTarget != null && onLocateOnMap != null)
                  ? () => onLocateOnMap(locateTarget)
                  : null,
              onDelete: canEditQuestions
                  ? () {
                      appHapticLight();
                      controller.removeQuestion(q.id);
                      ScaffoldMessenger.of(tabCtx)
                        ..hideCurrentSnackBar()
                        ..showSnackBar(
                          SnackBar(
                            content: Text('Removed ${q.title}'),
                            action: SnackBarAction(
                              label: 'Undo',
                              onPressed: controller.undoLastQuestion,
                            ),
                          ),
                        );
                    }
                  : null,
              clockTickListenable:
                  q.isWaitingForAnswer ? controller.clockTickListenable : null,
            );
          }

          return TransitGridBackdrop(
            showRadarRings: false,
            child: Column(
            children: [
              if (questions.isNotEmpty ||
                  canEditQuestions ||
                  toggleableQuestions.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      if (questions.isNotEmpty)
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Builder(
                              builder: (ctx) {
                                final economy = controller.roundCardEconomy;
                                final theme = Theme.of(ctx);
                                final isDark =
                                    theme.brightness == Brightness.dark ||
                                        isJetLag;
                                final accent = isDark
                                    ? JetLagPalette.activeOrange
                                    : theme.colorScheme.primary;
                                return Container(
                                  key: const Key(
                                    'questions_card_economy_strip',
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: (isDark
                                            ? Colors.white
                                            : theme.colorScheme
                                                .surfaceContainerHighest)
                                        .withValues(alpha: isDark ? 0.08 : 0.6),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: (isDark
                                              ? Colors.white
                                              : theme
                                                  .colorScheme.outlineVariant)
                                          .withValues(
                                        alpha: isDark ? 0.14 : 0.6,
                                      ),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.style_outlined,
                                        size: 15,
                                        color: accent,
                                      ),
                                      const SizedBox(width: 6),
                                      Flexible(
                                        child: Text(
                                          '${economy.billedQuestionCount} '
                                          '${economy.billedQuestionCount == 1 ? 'question' : 'questions'} • '
                                          'Hider drew ${economy.totalDraw}, kept ${economy.totalKeep}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                            color: isDark
                                                ? Colors.white
                                                    .withValues(alpha: 0.92)
                                                : theme.colorScheme.onSurface,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
                        )
                      else
                        const Spacer(),
                      if (questions.isNotEmpty &&
                          (toggleableQuestions.isNotEmpty || canEditQuestions))
                        const SizedBox(width: 8),
                      if (toggleableQuestions.isNotEmpty)
                        IconButton(
                          key: const Key('questions_toggle_all_visibility_btn'),
                          tooltip: anyVisibleOnMap
                              ? 'Hide all on map'
                              : 'Show all on map',
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints.tightFor(
                            width: 36,
                            height: 36,
                          ),
                          padding: EdgeInsets.zero,
                          onPressed: () {
                            appHapticSelection();
                            controller.setAllQuestionsActive(!anyVisibleOnMap);
                          },
                          icon: Icon(
                            anyVisibleOnMap
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                            size: 20,
                          ),
                        ),
                      if (canEditQuestions) ...[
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
                )
              else
                const SizedBox(height: 8),
              if (questions.length >= 3)
                SizedBox(
                  height: 38,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                    itemCount: availableFilters.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 6),
                    itemBuilder: (_, i) {
                      final f = availableFilters[i];
                      final selected = effectiveFilter == f;
                      return ChoiceChip(
                        key: Key('question_filter_${f.name}'),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        label: Text(_filterLabel(f)),
                        selected: selected,
                        onSelected: (_) {
                          appHapticSelection();
                          setState(() => _filter = f);
                        },
                      );
                    },
                  ),
                ),
              if (controller.isQuestionWaitActive &&
                  !controller.hasPendingQuestionAnswer) ...[
                Builder(
                  builder: (context) {
                    final theme = Theme.of(context);
                    final isJetLag = isJetLagHudTheme(theme);
                    final isDark = theme.brightness == Brightness.dark;
                    final bannerColors = infoBannerColors(theme);
                    final bannerBg = bannerColors.background;
                    final bannerFg = bannerColors.foreground;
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
                                child: ListenableBuilder(
                                  listenable: controller.clockTickListenable,
                                  builder: (_, _) {
                                    final waitSecs =
                                        controller.questionWaitRemainingSeconds;
                                    return Text(
                                      'Waiting for answer (${formatMmSs(waitSecs)})',
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                        color: bannerFg,
                                      ),
                                    );
                                  },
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
              if (controller.isInEndgame)
                _EndgameFixedSection(
                  stationName: controller.endgameStationDisplayName,
                  radiusLabel: GeoMath.formatMeters(
                    controller.activeGame.effectiveHidingZoneRadiusMeters,
                  ),
                  isAreaMarkingVisible: controller.showEndgameAreaMarking,
                  onToggleAreaMarking: (val) =>
                      controller.toggleEndgameAreaMarking(val),
                  onLocateOnMap: onLocateOnMap != null &&
                          controller.activeGame.endgameStation != null
                      ? () =>
                          onLocateOnMap(controller.activeGame.endgameStation!)
                      : null,
                ),
              Expanded(
                child: questions.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 420),
                            child: EmptyStatePanel(
                              inCard: false,
                              icon: Icons.quiz_outlined,
                              title: isHider
                                  ? 'No questions asked yet'
                                  : 'No questions tracked yet',
                              subtitle: isHider
                                  ? 'All questions asked by the Seekers show up in this tab.'
                                  : 'Use questions from the panel to start narrowing down the hiding zone',
                            ),
                          ),
                        ),
                      )
                    : displayEntries.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: EmptyStatePanel(
                                inCard: false,
                                icon: Icons.filter_list_off,
                                title: 'No matching questions',
                                subtitle:
                                    'No questions match the "${_filterLabel(effectiveFilter)}" filter.',
                              ),
                            ),
                          )
                        : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                        itemCount: displayEntries.length,
                        itemBuilder: (context, itemIndex) {
                          final entry = displayEntries[itemIndex];
                          if (entry.linkedOriginalIndex == null) {
                            return buildCardAt(entry.index, bottomMargin: 8);
                          }
                          final topQ = questions[entry.index];
                          return _RandomizedPairConnector(
                            topCard: buildCardAt(entry.index, bottomMargin: 0),
                            bottomCard: buildCardAt(
                              entry.linkedOriginalIndex!,
                              bottomMargin: 8,
                            ),
                            arrow: SizedBox(
                              key: Key('randomized_link_arrow_${topQ.id}'),
                              width: 50,
                              height: 38,
                              child: CustomPaint(
                                painter: _ShuffleIntertwineUpArrowsPainter(
                                  haloColor: Theme.of(context)
                                      .scaffoldBackgroundColor,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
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

class _EndgameFixedSection extends StatelessWidget {
  const _EndgameFixedSection({
    required this.stationName,
    required this.radiusLabel,
    required this.isAreaMarkingVisible,
    required this.onToggleAreaMarking,
    this.onLocateOnMap,
  });

  final String stationName;
  final String radiusLabel;
  final bool isAreaMarkingVisible;
  final ValueChanged<bool> onToggleAreaMarking;
  final VoidCallback? onLocateOnMap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent =
        isDark ? Colors.deepOrange.shade300 : Colors.deepOrange.shade700;
    final contentOpacity = isAreaMarkingVisible ? 1.0 : 0.52;
    return Padding(
      key: const Key('questions_endgame_fixed_section'),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: isAreaMarkingVisible
                ? accent.withValues(alpha: isDark ? 0.52 : 0.38)
                : theme.colorScheme.outlineVariant,
          ),
        ),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                width: 4,
                color: accent.withValues(alpha: contentOpacity),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
                  child: Row(
                    children: [
                      Opacity(
                        opacity: contentOpacity,
                        child: CircleAvatar(
                          radius: 18,
                          backgroundColor: accent.withValues(alpha: 0.16),
                          foregroundColor: accent,
                          child: const Icon(Icons.flag_circle, size: 20),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Opacity(
                          opacity: contentOpacity,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Endgame',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                '$stationName  •  $radiusLabel',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (onLocateOnMap != null)
                        IconButton(
                          key: const Key('questions_endgame_locate_btn'),
                          tooltip: 'Locate Endgame station on map',
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints.tightFor(
                            width: 34,
                            height: 34,
                          ),
                          padding: EdgeInsets.zero,
                          onPressed: onLocateOnMap,
                          icon: const Icon(Icons.my_location, size: 18),
                        ),
                      Switch(
                        key: const Key('questions_endgame_area_switch'),
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        value: isAreaMarkingVisible,
                        onChanged: onToggleAreaMarking,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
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
    this.hasPhotoMapPin = false,
    required this.isPreviewingPending,
    required this.hasHiderGps,
    required this.hidePendingAnswer,
    required this.canHiderAnswerEarly,
    required this.canVeto,
    required this.canRandomize,
    required this.onVeto,
    required this.onRandomize,
    required this.bottomMargin,
    required this.liveHiderAnswerLabel,
    required this.onSendAutoAnswerEarly,
    this.onCannotSendPhoto,
    required this.onToggle,
    this.onLocateOnMap,
    required this.onDelete,
    this.clockTickListenable,
  });

  final int number;
  final int repeatNumber;
  final TrackedQuestion question;
  final String costLabel;
  final bool isHider;
  final bool hasPhotoMapPin;
  final bool isPreviewingPending;
  final bool hasHiderGps;
  final bool hidePendingAnswer;
  final bool canHiderAnswerEarly;
  final bool canVeto;
  final bool canRandomize;
  final VoidCallback onVeto;
  final VoidCallback onRandomize;
  final double bottomMargin;
  final String? liveHiderAnswerLabel;
  final VoidCallback onSendAutoAnswerEarly;
  final VoidCallback? onCannotSendPhoto;
  final VoidCallback onToggle;
  final VoidCallback? onLocateOnMap;
  final VoidCallback? onDelete;
  final Listenable? clockTickListenable;

  @override
  Widget build(BuildContext context) {

    final isPhoto = question is PhotoQuestion;
    final isMissingGps =
        !isPhoto && question.isAwaitingHiderGps && liveHiderAnswerLabel == null;
    final isHiddenWait =
        !isPhoto &&
        ((hidePendingAnswer && question.isWaitingForAnswer) || isMissingGps);
    final isJetLag = isJetLagHudTheme(Theme.of(context));
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final answerBtnBg = (isJetLag || isDark)
        ? jetLagLightBlueTagColor
        : Colors.lightBlue.shade600;
    final color = questionTypeAccentColor(
      question.type,
      isDark: isJetLag || isDark,
    );
    final icon = question.isHeldForMissingGps
        ? Icons.gps_off
        : isHiddenWait
            ? Icons.hourglass_top
            : switch (question) {
                RadarQuestion _ => Icons.radar,
                ThermometerQuestion _ => Icons.thermostat,
                MeasuringQuestion _ => Icons.straighten,
                MatchingQuestion _ => Icons.compare_arrows,
                TentacleQuestion _ => Icons.hub,
                PhotoQuestion _ => Icons.photo_camera,
              };

    final timeStr =
        '${question.createdAt.hour.toString().padLeft(2, '0')}:${question.createdAt.minute.toString().padLeft(2, '0')}';
    final hiderPreview = liveHiderAnswerLabel;
    final mutedStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        );

    Widget buildStatusLine() {
      final waitLabel = formatMmSs(question.answerWaitRemainingSeconds);
      final (String? answerText, String statusText) = question.isVetoed
          ? ('Vetoed', 'Next ask costs 2x  •  $timeStr')
          : question.isRandomizedReplaced
              ? ('Randomized', timeStr)
              : isPhoto
                  ? (question.isWaitingForAnswer
                      ? (null,
                          'Time left: $waitLabel  •  Send via chat  •  $timeStr')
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
      return Text.rich(
        TextSpan(
          style: mutedStyle,
          children: [
            if (answerText != null)
              TextSpan(
                text: answerText,
                style: mutedStyle?.copyWith(
                  color: JetLagPalette.activeOrange,
                  fontWeight: FontWeight.w700,
                ),
              ),
            if (answerText != null && statusText.isNotEmpty)
              const TextSpan(text: '  •  '),
            if (statusText.isNotEmpty) TextSpan(text: statusText),
          ],
        ),
      );
    }

    final switchValue = !question.isVetoed &&
        !question.isRandomizedReplaced &&
        ((!hasPhotoMapPin && question.isWaitingForAnswer)
            ? isPreviewingPending
            : question.isActive);
    final canToggleSwitch = !question.isVetoed &&
        !question.isRandomizedReplaced &&
        (hasPhotoMapPin ||
            !question.isWaitingForAnswer ||
            (isHider && (hasHiderGps || isPreviewingPending)));

    final baseTitle = question.popupTitle;
    final displayTitle = repeatNumber > 1
        ? (baseTitle.endsWith(')')
            ? '$baseTitle($repeatNumber)'
            : '$baseTitle ($repeatNumber)')
        : baseTitle;

    final isCardLive = question.isWaitingForAnswer || question.isActive;
    final contentOpacity = isCardLive ? 1.0 : 0.52;
    return Card(
      margin: EdgeInsets.only(bottom: bottomMargin),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: isCardLive
              ? color.withValues(alpha: isDark ? 0.44 : 0.32)
              : Theme.of(context).colorScheme.outlineVariant,
        ),
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: 4,
              color: color.withValues(alpha: contentOpacity),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 10, 8, 0),
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Opacity(
                        opacity: contentOpacity,
                        child: SizedBox(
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
                                            fontWeight: FontWeight.w800,
                                            fontSize: 14,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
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
                                    child: Opacity(
                                      opacity: contentOpacity,
                                      child: Text(
                                        displayTitle,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleSmall
                                            ?.copyWith(
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                    ),
                                  ),
                                  if (!isPhoto || hasPhotoMapPin)
                                    Switch(
                                      materialTapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      value: switchValue,
                                      onChanged: canToggleSwitch
                                          ? (_) => onToggle()
                                          : null,
                                    ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Opacity(
                                opacity: contentOpacity,
                                child: clockTickListenable != null
                                    ? ListenableBuilder(
                                        listenable: clockTickListenable!,
                                        builder: (_, _) => buildStatusLine(),
                                      )
                                    : buildStatusLine(),
                              ),
                              const SizedBox(height: 2),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Expanded(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Opacity(
                                          opacity: contentOpacity,
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                costLabel,
                                                style: mutedStyle,
                                              ),
                                              if (question
                                                  case final PhotoQuestion
                                                      photo)
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                    top: 2,
                                                  ),
                                                  child: Text(
                                                    photo
                                                        .effectiveSpecification,
                                                    style: Theme.of(context)
                                                        .textTheme
                                                        .bodySmall,
                                                  ),
                                                ),
                                              if (question.notes
                                                  .trim()
                                                  .isNotEmpty)
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                    top: 2,
                                                  ),
                                                  child: Text(
                                                    question.notes.trim(),
                                                    style: Theme.of(context)
                                                        .textTheme
                                                        .bodySmall,
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                        if (canHiderAnswerEarly) ...[
                                          const SizedBox(height: 8),
                                          if (isPhoto)
                                            Wrap(
                                              spacing: 8,
                                              runSpacing: 6,
                                              children: [
                                                FilledButton.icon(
                                                  style: FilledButton.styleFrom(
                                                    backgroundColor:
                                                        answerBtnBg,
                                                    foregroundColor:
                                                        Colors.white,
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 12,
                                                      vertical: 6,
                                                    ),
                                                    minimumSize:
                                                        const Size(0, 34),
                                                    tapTargetSize:
                                                        MaterialTapTargetSize
                                                            .shrinkWrap,
                                                  ),
                                                  onPressed:
                                                      onSendAutoAnswerEarly,
                                                  icon: const Icon(
                                                    Icons.check_circle_outline,
                                                    size: 15,
                                                  ),
                                                  label: const Text(
                                                    'Photo sent',
                                                    maxLines: 1,
                                                    softWrap: false,
                                                  ),
                                                ),
                                                FilledButton.icon(
                                                  style: FilledButton.styleFrom(
                                                    backgroundColor: Colors
                                                        .deepOrange.shade700,
                                                    foregroundColor:
                                                        Colors.white,
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 12,
                                                      vertical: 6,
                                                    ),
                                                    minimumSize:
                                                        const Size(0, 34),
                                                    tapTargetSize:
                                                        MaterialTapTargetSize
                                                            .shrinkWrap,
                                                  ),
                                                  onPressed: onCannotSendPhoto,
                                                  icon: const Icon(
                                                    Icons
                                                        .no_photography_outlined,
                                                    size: 15,
                                                  ),
                                                  label: const Text(
                                                    'Cannot send photo',
                                                    maxLines: 1,
                                                    softWrap: false,
                                                  ),
                                                ),
                                              ],
                                            )
                                          else
                                            FilledButton.icon(
                                              style: FilledButton.styleFrom(
                                                backgroundColor: answerBtnBg,
                                                foregroundColor: Colors.white,
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 12,
                                                  vertical: 6,
                                                ),
                                                minimumSize: const Size(0, 34),
                                                tapTargetSize:
                                                    MaterialTapTargetSize
                                                        .shrinkWrap,
                                              ),
                                              onPressed: onSendAutoAnswerEarly,
                                              icon: Icon(
                                                isMissingGps
                                                    ? Icons.my_location
                                                    : Icons.send,
                                                size: 15,
                                              ),
                                              label: const FittedBox(
                                                fit: BoxFit.scaleDown,
                                                child: Text(
                                                  'Answer',
                                                  maxLines: 1,
                                                  softWrap: false,
                                                ),
                                              ),
                                            ),
                                          if (canVeto || canRandomize) ...[
                                            const SizedBox(height: 6),
                                            Wrap(
                                              spacing: 8,
                                              runSpacing: 6,
                                              children: [
                                                if (canVeto)
                                                  buildPowerupFilledButton(
                                                    buttonKey: Key(
                                                      'card_veto_${question.id}',
                                                    ),
                                                    label: 'Veto',
                                                    icon: Icons.block,
                                                    backgroundColor:
                                                        jetLagPowerupVetoRed,
                                                    compact: true,
                                                    onPressed: onVeto,
                                                  ),
                                                if (canRandomize)
                                                  buildPowerupFilledButton(
                                                    buttonKey: Key(
                                                      'card_randomize_${question.id}',
                                                    ),
                                                    label: 'Randomize',
                                                    icon: Icons.shuffle,
                                                    backgroundColor:
                                                        jetLagPowerupRandomizeOrange,
                                                    compact: true,
                                                    onPressed: onRandomize,
                                                  ),
                                              ],
                                            ),
                                          ],
                                        ],
                                      ],
                                    ),
                                  ),
                                  if (onLocateOnMap != null)
                                    IconButton(
                                      key: Key('locate_question_${question.id}'),
                                      tooltip: 'Show on map',
                                      visualDensity: VisualDensity.compact,
                                      constraints: const BoxConstraints.tightFor(
                                        width: 34,
                                        height: 34,
                                      ),
                                      padding: EdgeInsets.zero,
                                      onPressed: onLocateOnMap,
                                      icon: const Icon(
                                        Icons.my_location,
                                        size: 19,
                                      ),
                                    ),
                                  if (onDelete != null)
                                    IconButton(
                                      key: Key('delete_question_${question.id}'),
                                      tooltip: 'Delete question',
                                      visualDensity: VisualDensity.compact,
                                      constraints: const BoxConstraints.tightFor(
                                        width: 34,
                                        height: 34,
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
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Paints two intertwining upward orange arrows (like the shuffle icon
/// pointing up) centered on the seam between the initial randomized-out question
/// and the replacement directly above it.
class _ShuffleIntertwineUpArrowsPainter extends CustomPainter {
  const _ShuffleIntertwineUpArrowsPainter({required this.haloColor});

  final Color haloColor;

  @override
  void paint(Canvas canvas, Size size) {
    final leftX = 14.0;
    final rightX = size.width - 14.0;
    final bottomY = size.height - 2.0;
    const tipY = 2.0;
    const stemTopY = 11.0;

    final haloPaint = Paint()
      ..color = haloColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 8.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final strandPaint = Paint()
      ..color = jetLagPowerupRandomizeOrange
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final headHalo = Paint()
      ..color = haloColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2
      ..strokeJoin = StrokeJoin.round;

    final headFill = Paint()
      ..color = jetLagPowerupRandomizeOrange
      ..style = PaintingStyle.fill;

    Path headAt(double cx) => Path()
      ..moveTo(cx, tipY)
      ..lineTo(cx + 7.0, stemTopY + 1.0)
      ..lineTo(cx - 7.0, stemTopY + 1.0)
      ..close();

    // Strand 1 (bottom-right -> top-left) goes underneath at the crossing
    final underPath = Path()
      ..moveTo(rightX, bottomY)
      ..cubicTo(
        rightX,
        size.height * 0.62,
        leftX,
        size.height * 0.50,
        leftX,
        stemTopY,
      );
    final underHead = headAt(leftX);
    canvas.drawPath(underPath, haloPaint);
    canvas.drawPath(underHead, headHalo);
    canvas.drawPath(underPath, strandPaint);
    canvas.drawPath(underHead, headFill);

    // Strand 2 (bottom-left -> top-right) weaves cleanly over the crossing
    final overPath = Path()
      ..moveTo(leftX, bottomY)
      ..cubicTo(
        leftX,
        size.height * 0.62,
        rightX,
        size.height * 0.50,
        rightX,
        stemTopY,
      );
    final overHead = headAt(rightX);
    canvas.drawPath(overPath, haloPaint);
    canvas.drawPath(overHead, headHalo);
    canvas.drawPath(overPath, strandPaint);
    canvas.drawPath(overHead, headFill);
  }

  @override
  bool shouldRepaint(covariant _ShuffleIntertwineUpArrowsPainter oldDelegate) =>
      false;
}

class _RandomizedPairParentData extends ContainerBoxParentData<RenderBox> {}

/// Lays out a randomized replacement card above its original card and paints a
/// centered upward arrow overlapping both cards across the seam.
class _RandomizedPairConnector extends MultiChildRenderObjectWidget {
  _RandomizedPairConnector({
    required Widget topCard,
    required Widget bottomCard,
    required Widget arrow,
  }) : super(children: [topCard, bottomCard, arrow]);

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderRandomizedPairConnector();
}

class _RenderRandomizedPairConnector extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _RandomizedPairParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _RandomizedPairParentData> {
  static const double _cardGap = 6.0;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _RandomizedPairParentData) {
      child.parentData = _RandomizedPairParentData();
    }
  }

  @override
  void performLayout() {
    final top = firstChild!;
    final bottom = childAfter(top)!;
    final arrow = childAfter(bottom)!;

    final cardConstraints = constraints.loosen();
    top.layout(cardConstraints, parentUsesSize: true);
    bottom.layout(cardConstraints, parentUsesSize: true);
    arrow.layout(const BoxConstraints(), parentUsesSize: true);

    final width = constraints.hasBoundedWidth
        ? constraints.maxWidth
        : top.size.width;
    (top.parentData! as _RandomizedPairParentData).offset = Offset.zero;
    (bottom.parentData! as _RandomizedPairParentData).offset = Offset(
      0,
      top.size.height + _cardGap,
    );
    (arrow.parentData! as _RandomizedPairParentData).offset = Offset(
      (width - arrow.size.width) / 2,
      top.size.height + _cardGap / 2 - arrow.size.height / 2,
    );

    size = constraints.constrain(
      Size(width, top.size.height + _cardGap + bottom.size.height),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    defaultPaint(context, offset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
