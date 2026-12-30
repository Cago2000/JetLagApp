import 'package:material_ui/material_ui.dart';

import '../../models/geo_models.dart';
import '../../models/lobby_models.dart';
import '../../models/question_models.dart';
import '../../state/game_controller.dart';
import 'question_sheet_common.dart';

/// Shows the Thermometer question builder bottom sheet.
///
/// Clears unsubmitted draft A/B pins, lines, and target ring when dismissed.
Future<void> showThermometerSheet(
  BuildContext context,
  GameController controller,
) async {
  final reason = await showQuestionBottomSheet<SheetCloseReason>(
    context: context,
    builder: (ctx) => _ThermometerSheet(controller: controller),
  );
  if (reason == null) {
    controller.clearDraftThermo();
  }
}

class _ThermometerSheet extends StatefulWidget {
  const _ThermometerSheet({required this.controller});

  final GameController controller;

  @override
  State<_ThermometerSheet> createState() => _ThermometerSheetState();
}

class _ThermometerSheetState extends State<_ThermometerSheet> {
  double? _targetDistanceMeters;
  late final TextEditingController _notesController;

  void _syncNotesDraft() {
    widget.controller.setDraftQuestionNotes(
      QuestionType.thermometer,
      _notesController.text,
    );
  }

  @override
  void initState() {
    super.initState();
    _notesController = TextEditingController(
      text: widget.controller.draftQuestionNotes(QuestionType.thermometer),
    )..addListener(_syncNotesDraft);
    final game = widget.controller.activeGame;
    final presets = game.enabledThermometerPresetsMeters;
    final draft = widget.controller.draftThermoTargetMeters;
    if (draft != null) {
      _targetDistanceMeters = draft;
    } else if (presets.isNotEmpty) {
      _targetDistanceMeters = presets.first;
    } else {
      _targetDistanceMeters = null;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.controller.setDraftThermoTargetMeters(_targetDistanceMeters);
      }
    });
  }

  @override
  void dispose() {
    _notesController.removeListener(_syncNotesDraft);
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final game = widget.controller.activeGame;
        final start = widget.controller.draftThermoStart;
        final end = widget.controller.draftThermoEnd;
        final presets = game.enabledThermometerPresetsMeters;
        if (_targetDistanceMeters == null && presets.isNotEmpty) {
          _targetDistanceMeters = presets.first;
        }
        final actualDist = (start != null && end != null)
            ? GeoMath.haversineMeters(start, end)
            : null;
        final meetsTargetRange = _targetDistanceMeters == null
            ? (actualDist ?? 0) >= 5.0
            : (actualDist ?? 0) >= _targetDistanceMeters!;
        final canSubmit = presets.isNotEmpty &&
            start != null &&
            end != null &&
            meetsTargetRange;

        return QuestionSheetShell(
          children: [
            QuestionSheetHeader(
              icon: Icons.thermostat,
              title: 'Thermometer Question',
              subtitle: 'Move from A to B and mark Hotter or Colder',
              costType: QuestionType.thermometer,
              costMultiplier: widget.controller.nextQuestionCostMultiplier(
                TrackedQuestion.thermometerCostKey(_targetDistanceMeters),
              ),
              baseDrawCount: widget.controller
                  .effectiveBaseDrawCount(QuestionType.thermometer),
              baseKeepCount: widget.controller
                  .effectiveBaseKeepCount(QuestionType.thermometer),
            ),
            const SizedBox(height: 12),
            Text(
              'Target Travel Distance',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final d in presets)
                  ChoiceChip(
                    label: () {
                      final mult =
                          widget.controller.nextQuestionCostMultiplier(
                        TrackedQuestion.thermometerCostKey(d),
                      );
                      final base = GeoMath.formatMeters(d);
                      return Text(mult > 1 ? '$base (${mult}x)' : base);
                    }(),
                    selected: _targetDistanceMeters == d,
                    onSelected: (_) {
                      setState(() => _targetDistanceMeters = d);
                      widget.controller.setDraftThermoTargetMeters(d);
                    },
                  ),
              ],
            ),
            const SizedBox(height: 12),
            QuestionPointSelectorRow(
              label: 'Start Point (A)',
              point: start,
              locationLabel: formatPointLocationLabel(widget.controller, start),
              isDraftSet: start != null,
              isLocked: widget.controller.isDraftThermoStartLocked,
              onUnlock: widget.controller.unlockDraftThermoStart,
              emptyHint: end != null && _targetDistanceMeters != null
                  ? 'Not set (Min ${GeoMath.formatMeters(_targetDistanceMeters!)} from B)'
                  : 'Not set',
              isLocating: widget.controller.isLocating,
              onUseGps: () async {
                final gps = await widget.controller.fetchCurrentLocation();
                if (gps != null) {
                  widget.controller.setDraftThermoStart(gps, lockFromGps: true);
                }
              },
              onPickOnMap: () {
                widget.controller.setDraftThermoTargetMeters(
                  _targetDistanceMeters,
                );
                widget.controller
                    .setActiveTool(MapPlacementTool.thermometerStart);
                Navigator.of(context).pop(SheetCloseReason.pickOnMap);
              },
            ),
            const SizedBox(height: 8),
            QuestionPointSelectorRow(
              label: 'End Point (B)',
              point: end,
              locationLabel: formatPointLocationLabel(widget.controller, end),
              isDraftSet: end != null,
              emptyHint: start != null && _targetDistanceMeters != null
                  ? 'Not set (Min ${GeoMath.formatMeters(_targetDistanceMeters!)} from A)'
                  : 'Not set',
              isLocating: widget.controller.isLocating,
              onUseGps: () async {
                final gps = await widget.controller.fetchCurrentLocation();
                if (gps != null) {
                  widget.controller.setDraftThermoEnd(gps);
                }
              },
              onPickOnMap: () {
                widget.controller.setDraftThermoTargetMeters(
                  _targetDistanceMeters,
                );
                widget.controller
                    .setActiveTool(MapPlacementTool.thermometerEnd);
                Navigator.of(context).pop(SheetCloseReason.pickOnMap);
              },
            ),
            if (((start != null) != (end != null)) &&
                _targetDistanceMeters != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.blue.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Thermometer Preview (${GeoMath.formatMeters(_targetDistanceMeters!)})',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                    ),
                    QuestionMapPreviewButton(
                      label: 'Map',
                      onPressed: () {
                        widget.controller.setDraftThermoTargetMeters(
                          _targetDistanceMeters,
                        );
                        widget.controller.startQuestionPreview(
                          QuestionMapPreviewType.thermometer,
                        );
                        Navigator.of(context)
                            .pop(SheetCloseReason.previewOnMap);
                      },
                    ),
                  ],
                ),
              ),
            ],
            if (actualDist != null) ...[
              const SizedBox(height: 10),
              Builder(
                builder: (context) {
                  final visibleHider =
                      widget.controller.shouldShowHiderGroupPinOnMap
                          ? widget.controller.effectiveHiderGroupLocation
                          : null;
                  final eval = visibleHider == null
                      ? null
                      : AutoAnswerEngine.evaluateThermometer(
                          start: start!,
                          end: end!,
                          hiderPosition: visibleHider,
                        );
                  return Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: (_targetDistanceMeters == null ||
                              actualDist >= _targetDistanceMeters!)
                          ? Colors.teal.withValues(alpha: 0.12)
                          : Colors.amber.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _targetDistanceMeters == null
                                    ? 'Distance A to B: ${GeoMath.formatMeters(actualDist)}'
                                    : () {
                                        final remaining =
                                            _targetDistanceMeters! - actualDist;
                                        final suffix = remaining > 0
                                            ? ' (Need ${GeoMath.formatMeters(remaining < 1.0 ? 1.0 : remaining)} more)'
                                            : '';
                                        return 'Distance A to B: ${GeoMath.formatMeters(actualDist)} / ${GeoMath.formatMeters(_targetDistanceMeters!)}$suffix';
                                      }(),
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                              if (eval != null)
                                Text(
                                  'Hider: ${GeoMath.formatMeters(eval.startDistanceMeters)} from A vs ${GeoMath.formatMeters(eval.endDistanceMeters)} from B → ${eval.isHotter ? 'HOTTER' : 'COLDER'}',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                            ],
                          ),
                        ),
                        QuestionMapPreviewButton(
                          label: 'Map',
                          onPressed: () {
                            widget.controller.startQuestionPreview(
                              QuestionMapPreviewType.thermometer,
                            );
                            Navigator.of(context)
                                .pop(SheetCloseReason.previewOnMap);
                          },
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _notesController,
              decoration: const InputDecoration(
                labelText: 'Optional note',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 16),
            QuestionSendLockBanners(controller: widget.controller),
            if (widget.controller.lobby.enabled) ...[
              SendLobbyQuestionButton(
                hasHiderGps:
                    widget.controller.effectiveHiderGroupLocation != null,
                canRun: canSubmit && !widget.controller.isQuestionSendingLocked,
                onSendQuestion: () async {
                  final res = await widget.controller.autoAnswerThermometer(
                    start: start!,
                    end: end!,
                    targetDistanceMeters: _targetDistanceMeters,
                    notes: _notesController.text,
                  );
                  if (!context.mounted) return;
                  final msg = res != null
                      ? (widget.controller.debugDisableQuestionWait
                          ? 'Thermometer: ${res.isHotter ? 'HOTTER (Near B)' : 'COLDER (Near A)'}'
                          : 'Thermometer question sent.')
                      : 'Thermometer question sent (waiting for Hider GPS).';
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(msg)),
                  );
                  Navigator.of(context).pop(SheetCloseReason.submitted);
                },
              ),
            ] else
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.deepOrange.shade700,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 12,
                        ),
                      ),
                      onPressed:
                          !canSubmit || widget.controller.isQuestionSendingLocked
                              ? null
                              : () async {
                                  await widget.controller.addThermometerQuestion(
                                    start: start,
                                    end: end,
                                    isHotter: true,
                                    targetDistanceMeters: _targetDistanceMeters,
                                    notes: _notesController.text,
                                  );
                                  if (context.mounted) {
                                    Navigator.of(context)
                                        .pop(SheetCloseReason.submitted);
                                  }
                                },
                      icon: const Icon(Icons.local_fire_department, size: 18),
                      label: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'HOTTER (Near B)',
                          maxLines: 1,
                          softWrap: false,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.blue.shade700,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 12,
                        ),
                      ),
                      onPressed:
                          !canSubmit || widget.controller.isQuestionSendingLocked
                              ? null
                              : () async {
                                  await widget.controller.addThermometerQuestion(
                                    start: start,
                                    end: end,
                                    isHotter: false,
                                    targetDistanceMeters: _targetDistanceMeters,
                                    notes: _notesController.text,
                                  );
                                  if (context.mounted) {
                                    Navigator.of(context)
                                        .pop(SheetCloseReason.submitted);
                                  }
                                },
                      icon: const Icon(Icons.ac_unit, size: 18),
                      label: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'COLDER (Near A)',
                          maxLines: 1,
                          softWrap: false,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
          ],
        );
      },
    );
  }
}
