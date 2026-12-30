import 'package:material_ui/material_ui.dart';

import '../models/geo_models.dart';
import '../models/question_models.dart';
import '../state/game_controller.dart';
import 'gps_info_popup.dart';
import 'ui_kit.dart';

/// Shows a slide-up info sheet with all key details for a question map pin
/// (question ID, type-specific distance/category/target, answer, card cost,
/// time asked, and optional notes), matching the Questions tab.
Future<void> showQuestionPinInfoPopup(
  BuildContext context,
  GameController controller, {
  required TrackedQuestion question,
  required int questionNumber,
  String? pinPointLabel,
}) =>
    showThemedBottomSheet<void>(
      context: context,
      cardColor: JetLagPalette.navyElevated,
      builder: (_) => _QuestionPinInfoSheet(
        controller: controller,
        initialQuestion: question,
        initialQuestionNumber: questionNumber,
        pinPointLabel: pinPointLabel,
      ),
    );

class _QuestionPinInfoSheet extends StatelessWidget {
  const _QuestionPinInfoSheet({
    required this.controller,
    required this.initialQuestion,
    required this.initialQuestionNumber,
    this.pinPointLabel,
  });

  final GameController controller;
  final TrackedQuestion initialQuestion;
  final int initialQuestionNumber;
  final String? pinPointLabel;

  IconData _iconFor(TrackedQuestion q) => switch (q) {
        RadarQuestion _ => Icons.radar,
        ThermometerQuestion _ => Icons.thermostat,
        MeasuringQuestion _ => Icons.straighten,
        MatchingQuestion _ => Icons.compare_arrows,
        TentacleQuestion _ => Icons.hub,
        PhotoQuestion _ => Icons.photo_camera,
      };

  GeoPoint? _nearestTargetForMeasuring(MeasuringQuestion m) {
    if (m.borderPolygons.isNotEmpty) {
      return GeoMath.nearestPointOnPolygonsBoundary(
        m.seekerPosition,
        m.borderPolygons,
      )?.point;
    }
    if (m.waterPolylines.isNotEmpty) {
      return GeoMath.nearestPointOnPolylines(
        m.seekerPosition,
        m.waterPolylines,
        closed: false,
      )?.point;
    }
    if (m.landmarks.isEmpty) return null;
    var best = m.landmarks.first;
    var bestDist = GeoMath.haversineMeters(m.seekerPosition, best);
    for (var i = 1; i < m.landmarks.length; i++) {
      final d = GeoMath.haversineMeters(m.seekerPosition, m.landmarks[i]);
      if (d < bestDist) {
        bestDist = d;
        best = m.landmarks[i];
      }
    }
    return best;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isJetLag = isJetLagHudTheme(theme);
    final isDark = theme.brightness == Brightness.dark;
    final mq = MediaQuery.of(context);
    final systemBottom = mq.viewInsets.bottom > 0 ? 0.0 : mq.viewPadding.bottom;

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final mapQuestions = controller.effectiveQuestionsForMap;
        final rawQuestions = controller.activeGame.questions;
        final idx = mapQuestions.indexWhere((q) => q.id == initialQuestion.id);
        final question = idx >= 0 ? mapQuestions[idx] : initialQuestion;
        final rawQuestion =
            (idx >= 0 && idx < rawQuestions.length) ? rawQuestions[idx] : null;
        final number = idx >= 0 ? idx + 1 : initialQuestionNumber;

        final repeatNumber = idx >= 0
            ? controller.questionCostMultiplierAt(idx)
            : controller.questionCostMultiplierById(question.id);
        final effectiveCostMultiplier = idx >= 0
            ? controller.effectiveQuestionCostMultiplierAt(idx)
            : controller.effectiveQuestionCostMultiplierById(question.id);
        final costLabel = controller.formatQuestionCost(
          question.type,
          effectiveCostMultiplier,
        );

        final baseTitle = question.popupTitle;
        final displayTitle = repeatNumber > 1
            ? (baseTitle.endsWith(')')
                ? '$baseTitle($repeatNumber)'
                : '$baseTitle ($repeatNumber)')
            : baseTitle;

        final accent = questionTypeAccentColor(
          question.type,
          isDark: isJetLag || isDark,
        );
        final isPendingPreview = rawQuestion?.isWaitingForAnswer ?? false;
        final timeStr =
            '${question.createdAt.hour.toString().padLeft(2, '0')}:${question.createdAt.minute.toString().padLeft(2, '0')}';

        final detailRows = <Widget>[
          if (pinPointLabel != null && pinPointLabel!.isNotEmpty)
            PinInfoRow(
              icon: Icons.place_outlined,
              label: 'Pin',
              value: pinPointLabel!,
            ),
          if (isPendingPreview)
            ListenableBuilder(
              listenable: controller.clockTickListenable,
              builder: (_, _) {
                final remaining =
                    formatMmSs(rawQuestion!.answerWaitRemainingSeconds);
                final value = question is PhotoQuestion
                    ? '${question.answerLabel} (Time Left: $remaining)'
                    : '${question.answerLabel} (Preview • sends in $remaining)';
                return PinInfoRow(
                  icon: Icons.check_circle_outline,
                  label: 'Answer',
                  value: value,
                  emphasize: true,
                  valueColor: JetLagPalette.activeOrange,
                );
              },
            )
          else
            PinInfoRow(
              icon: Icons.check_circle_outline,
              label: 'Answer',
              value: question.answerLabel,
              emphasize: true,
              valueColor: JetLagPalette.activeOrange,
            ),
        ];

        switch (question) {
          case RadarQuestion _:
            break;
          case ThermometerQuestion t:
            if (t.targetDistanceMeters != null) {
              detailRows.add(
                PinInfoRow(
                  icon: Icons.route,
                  label: 'Traveled distance',
                  value: GeoMath.formatMeters(t.actualDistanceMeters),
                ),
              );
            }
          case MeasuringQuestion m:
            if (m.isSeaLevelMeasuring) {
              detailRows.add(
                PinInfoRow(
                  icon: Icons.terrain,
                  label: 'Seeker elevation',
                  value: '${m.seekerElevationMeters!.round()} m',
                ),
              );
            } else {
              final nearest = _nearestTargetForMeasuring(m);
              if (nearest != null) {
                final resolvedName = controller
                    .resolveLandmarkName(
                      m.category,
                      nearest,
                      fallback: '',
                    )
                    .trim();
                if (resolvedName.isNotEmpty &&
                    resolvedName.toLowerCase() !=
                        m.categoryDisplay.toLowerCase()) {
                  detailRows.add(
                    PinInfoRow(
                      icon: Icons.place_outlined,
                      label: 'Nearest target',
                      value: resolvedName,
                    ),
                  );
                }
              }
              final dist = m.seekerNearestDistanceMeters;
              if (dist > 0) {
                detailRows.add(
                  PinInfoRow(
                    icon: Icons.straighten,
                    label: 'Seeker distance',
                    value: GeoMath.formatMeters(dist),
                  ),
                );
              }
            }
          case MatchingQuestion m:
            if (m.isStationNameLength) {
              final name = m.seekerNearestLandmarkName?.trim() ?? '';
              final len = m.targetStationNameLength;
              if (name.isNotEmpty) {
                detailRows.add(
                  PinInfoRow(
                    icon: Icons.train,
                    label: 'Nearest station',
                    value: len != null ? '$name ($len chars)' : name,
                  ),
                );
              }
            } else if (!m.isAdministrativeBoundaryMatch) {
              final nearest = m.seekerNearestLandmark;
              if (nearest != null) {
                detailRows.add(
                  PinInfoRow(
                    icon: Icons.straighten,
                    label: 'Seeker distance',
                    value: GeoMath.formatMeters(
                      GeoMath.haversineMeters(m.seekerPosition, nearest),
                    ),
                  ),
                );
              }
            }
          case TentacleQuestion t:
            final count = t.candidateLocations.length;
            detailRows.add(
              PinInfoRow(
                icon: Icons.place_outlined,
                label: 'In range',
                value: '$count ${count == 1 ? 'place' : 'places'}',
              ),
            );
          case PhotoQuestion p:
            detailRows.add(
              PinInfoRow(
                icon: Icons.photo_camera_outlined,
                label: 'Requirement',
                value: p.effectiveSpecification,
              ),
            );
        }

        detailRows.add(
          PinInfoRow(
            icon: Icons.style_outlined,
            label: 'Cost',
            value: costLabel,
          ),
        );
        detailRows.add(
          PinInfoRow(
            icon: Icons.schedule,
            label: 'Asked',
            value: timeStr,
          ),
        );
        if (question.notes.trim().isNotEmpty) {
          detailRows.add(
            PinInfoRow(
              icon: Icons.notes,
              label: 'Notes',
              value: question.notes.trim(),
            ),
          );
        }

        return Padding(
          key: Key('question_pin_info_sheet_${question.id}'),
          padding: EdgeInsets.fromLTRB(
            16,
            10,
            12,
            mq.viewInsets.bottom + systemBottom + 20,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SheetDragHandle(),
                SheetHeaderRow(
                  icon: _iconFor(question),
                  iconColor: accent,
                  title: '$number# $displayTitle',
                  compactClose: true,
                ),
                const SizedBox(height: 6),
                ...detailRows,
                if (question.isAnswerRevealed && question is! PhotoQuestion) ...[
                  const Divider(height: 18),
                  SwitchListTile.adaptive(
                    key: Key('pin_info_visibility_switch_${question.id}'),
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text(
                      'Show on map',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    value: question.isActive,
                    onChanged: (_) {
                      appHapticSelection();
                      controller.toggleQuestionActive(question.id);
                    },
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
