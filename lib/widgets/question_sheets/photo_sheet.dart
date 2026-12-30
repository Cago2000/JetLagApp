import 'package:material_ui/material_ui.dart';

import '../../models/geo_models.dart';
import '../../models/question_models.dart';
import '../../state/game_controller.dart';
import 'question_sheet_common.dart';

/// Shows the Photo question selector bottom sheet (tracking & timer only;
/// photos are sent externally via chat messenger).
Future<void> showPhotoSheet(
  BuildContext context,
  GameController controller,
) async {
  return showQuestionBottomSheet<void>(
    context: context,
    builder: (ctx) => _PhotoSheet(controller: controller),
  );
}

class _PhotoSheet extends StatefulWidget {
  const _PhotoSheet({required this.controller});

  final GameController controller;

  @override
  State<_PhotoSheet> createState() => _PhotoSheetState();
}

class _PhotoSheetState extends State<_PhotoSheet> {
  PhotoCategory _category = PhotoCategory.aTree;
  late final TextEditingController _notesController;

  void _syncNotesDraft() {
    widget.controller.setDraftQuestionNotes(
      QuestionType.photo,
      _notesController.text,
    );
  }

  @override
  void initState() {
    super.initState();
    _notesController = TextEditingController(
      text: widget.controller.draftQuestionNotes(QuestionType.photo),
    )..addListener(_syncNotesDraft);
    final enabled = widget.controller.activeGame.enabledPhotoCategories;
    if (enabled.isNotEmpty && !enabled.contains(_category)) {
      _category = enabled.first;
    }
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
        final enabledCategories = game.enabledPhotoCategories;
        if (enabledCategories.isNotEmpty &&
            !enabledCategories.contains(_category)) {
          _category = enabledCategories.first;
        }
        final timeLimitMinutes = game.effectivePhotoTimeLimitMinutes;
        final mult = widget.controller.nextQuestionCostMultiplier(
          TrackedQuestion.photoCostKey(_category),
        );
        final canSubmit = enabledCategories.isNotEmpty &&
            !widget.controller.isQuestionSendingLocked;

        return QuestionSheetShell(
          children: [
            QuestionSheetHeader(
              icon: Icons.photo_camera,
              title: 'Photo Question',
              subtitle:
                  'Send me a photo of ${_category.label.toLowerCase()}. ($timeLimitMinutes min)',
              costType: QuestionType.photo,
              costMultiplier: mult,
              baseDrawCount:
                  widget.controller.effectiveBaseDrawCount(QuestionType.photo),
              baseKeepCount:
                  widget.controller.effectiveBaseKeepCount(QuestionType.photo),
            ),
            const SizedBox(height: 12),
            if (enabledCategories.isNotEmpty)
              QuestionOptionPickerField<PhotoCategory>(
                key: const Key('photo_prompt_selector'),
                labelText: 'Photo Prompt',
                sheetTitle: 'Select Photo Prompt',
                sheetIcon: Icons.photo_camera,
                value: _category,
                items: enabledCategories,
                displayLabel:
                    mult > 1 ? '${_category.label} (${mult}x)' : _category.label,
                itemLabelBuilder: (cat) {
                  final m = widget.controller.nextQuestionCostMultiplier(
                    TrackedQuestion.photoCostKey(cat),
                  );
                  return m > 1 ? '${cat.label} (${m}x)' : cat.label;
                },
                onSelected: (val) => setState(() => _category = val),
              )
            else
              Text(
                'No photo questions are enabled for this game.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.teal.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Requirement',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: Theme.of(context).brightness == Brightness.dark
                              ? Colors.teal.shade200
                              : Colors.teal.shade800,
                        ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _category == PhotoCategory.randomLocation
                        ? 'Rolls 1 of 8 directions, a random distance between ${GeoMath.formatMeters(game.effectiveHidingZoneRadiusMeters * 0.10)} and ${GeoMath.formatMeters(game.effectiveHidingZoneRadiusMeters * 0.50)} (10%–50% of the ${GeoMath.formatMeters(game.effectiveHidingZoneRadiusMeters)} hiding zone radius), and 1 of 8 photo directions automatically when sent.'
                        : _category.specification,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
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
            FilledButton.icon(
              onPressed: canSubmit
                  ? () async {
                      final sent = await widget.controller.addPhotoQuestion(
                        category: _category,
                        notes: _notesController.text,
                      );
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            sent.hasRandomLocationRoll
                                ? 'Photo question sent: ${sent.effectiveSpecification} ($timeLimitMinutes min timer).'
                                : 'Photo question sent: ${_category.label} ($timeLimitMinutes min timer).',
                          ),
                        ),
                      );
                      Navigator.of(context).pop();
                    }
                  : null,
              icon: const Icon(Icons.photo_camera, size: 18),
              label: const Text(
                'Send Photo Question',
                maxLines: 1,
                softWrap: false,
              ),
            ),
          ],
        );
      },
    );
  }
}
