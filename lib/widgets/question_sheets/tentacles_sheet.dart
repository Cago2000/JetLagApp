import 'package:material_ui/material_ui.dart';

import '../../models/geo_models.dart';
import '../../models/lobby_models.dart';
import '../../models/question_models.dart';
import '../../state/game_controller.dart';
import 'question_sheet_common.dart';

/// Shows the Tentacles question builder bottom sheet.
Future<void> showTentaclesSheet(
  BuildContext context,
  GameController controller,
) async {
  final reason = await showQuestionBottomSheet<SheetCloseReason>(
    context: context,
    builder: (ctx) => _TentaclesSheet(controller: controller),
  );
  if (reason == null) {
    controller.clearDraftTentacles();
  }
}

class _TentaclesSheet extends StatefulWidget {
  const _TentaclesSheet({required this.controller});

  final GameController controller;

  @override
  State<_TentaclesSheet> createState() => _TentaclesSheetState();
}

class _TentaclesSheetState extends State<_TentaclesSheet> {
  TentacleCategory _category = TentacleCategory.museums;
  late final TextEditingController _notesController;

  void _syncNotesDraft() {
    widget.controller.setDraftQuestionNotes(
      QuestionType.tentacles,
      _notesController.text,
    );
  }

  @override
  void initState() {
    super.initState();
    _notesController = TextEditingController(
      text: widget.controller.draftQuestionNotes(QuestionType.tentacles),
    )..addListener(_syncNotesDraft);
    final enabled =
        widget.controller.activeGame.enabledTentacleCategories;
    final available =
        widget.controller.activeGame.availableTentacleCategories;
    final savedCat = widget.controller.draftPreviewTentacleCategory;
    if (savedCat != null && enabled.contains(savedCat)) {
      _category = savedCat;
    } else if (available.isNotEmpty && !available.contains(_category)) {
      _category = available.first;
    } else if (enabled.isNotEmpty && !enabled.contains(_category)) {
      _category = enabled.first;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.controller.setDraftTentacleCategory(_category);
      }
    });
  }

  @override
  void dispose() {
    _notesController.removeListener(_syncNotesDraft);
    _notesController.dispose();
    super.dispose();
  }

  void _openPreview(BuildContext context) {
    widget.controller.setDraftTentacleCategory(_category);
    widget.controller.startQuestionPreview(QuestionMapPreviewType.tentacles);
    Navigator.of(context).pop(SheetCloseReason.previewOnMap);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final game = widget.controller.activeGame;
        final enabledCategories = game.enabledTentacleCategories;
        if (enabledCategories.isNotEmpty &&
            !enabledCategories.contains(_category)) {
          _category = enabledCategories.first;
        }
        final seeker = widget.controller.draftMeasuringSeeker ??
            widget.controller.effectiveSeekerGroupLocation ??
            widget.controller.currentLocation;
        bool isCategoryValid(TentacleCategory c) {
          final loaded = game.landmarksForCategory(c.landmarkCategory);
          if (loaded.isEmpty) return false;
          if (seeker == null) return true;
          return widget.controller
              .tentacleCandidatesInRange(
                seekerPosition: seeker,
                category: c,
              )
              .isNotEmpty;
        }
        final validCategories = [
          for (final c in enabledCategories)
            if (isCategoryValid(c)) c,
        ];
        if (validCategories.isNotEmpty && !validCategories.contains(_category)) {
          _category = validCategories.first;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              widget.controller.setDraftTentacleCategory(_category);
            }
          });
        }
        final visibleHider = widget.controller.shouldShowHiderGroupPinOnMap
            ? widget.controller.effectiveHiderGroupLocation
            : null;
        final allPreloaded =
            game.landmarksForCategory(_category.landmarkCategory);
        final inRange = seeker == null
            ? const <LandmarkPin>[]
            : widget.controller.tentacleCandidatesInRange(
                seekerPosition: seeker,
                category: _category,
              );
        final eval = (seeker != null && visibleHider != null)
            ? AutoAnswerEngine.evaluateTentacles(
                seekerPosition: seeker,
                hiderPosition: visibleHider,
                radiusMeters: _category.radiusMeters,
                candidateLocations: inRange.map((p) => p.location).toList(),
                candidateNames: inRange.map((p) => p.name).toList(),
              )
            : null;
        final canSubmit = enabledCategories.isNotEmpty &&
            seeker != null &&
            inRange.isNotEmpty;

        final mult = widget.controller.nextQuestionCostMultiplier(
          TrackedQuestion.tentacleCostKey(_category),
        );

        return QuestionSheetShell(
          children: [
            QuestionSheetHeader(
              icon: Icons.hub,
              title: 'Tentacles Question',
              subtitle:
                  'Of all ${_category.label.toLowerCase()} within ${GeoMath.formatMeters(_category.radiusMeters)}, which are you closest to?',
              costType: QuestionType.tentacles,
              costMultiplier: mult,
              baseDrawCount: widget.controller
                  .effectiveBaseDrawCount(QuestionType.tentacles),
              baseKeepCount: widget.controller
                  .effectiveBaseKeepCount(QuestionType.tentacles),
            ),
            const SizedBox(height: 12),
            if (enabledCategories.isNotEmpty)
              DropdownButtonFormField<TentacleCategory>(
                key: ValueKey('tentacles_cat_${_category.name}'),
                isExpanded: true,
                initialValue: _category,
                decoration: const InputDecoration(
                  labelText: 'Tentacle Category',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: [
                  for (final c in enabledCategories)
                    () {
                      final isValid = isCategoryValid(c);
                      final m = widget.controller.nextQuestionCostMultiplier(
                        TrackedQuestion.tentacleCostKey(c),
                      );
                      final base =
                          '${c.label} (${GeoMath.formatMeters(c.radiusMeters)})';
                      final label = m > 1 ? '$base (${m}x)' : base;
                      final disabledColor = Theme.of(context).disabledColor;
                      return DropdownMenuItem<TentacleCategory>(
                        value: c,
                        enabled: isValid,
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: isValid
                              ? null
                              : TextStyle(color: disabledColor),
                        ),
                      );
                    }(),
                ],
                onChanged: (val) {
                  if (val != null && isCategoryValid(val)) {
                    setState(() => _category = val);
                    widget.controller.setDraftTentacleCategory(val);
                  }
                },
              )
            else
              Text(
                'No tentacle categories have loaded data for this game.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            const SizedBox(height: 12),
            QuestionPointSelectorRow(
              label: 'Seeker Position',
              point: seeker,
              locationLabel: formatPointLocationLabel(widget.controller, seeker),
              isDraftSet: seeker != null,
              isLocating: widget.controller.isLocating,
              onUseGps: () async {
                final gps = await widget.controller.fetchCurrentLocation();
                if (gps != null) {
                  widget.controller.setDraftMeasuringSeeker(gps);
                }
              },
              onPickOnMap: () {
                widget.controller.setDraftTentacleCategory(_category);
                widget.controller.setPendingSeekerReturnSheet(
                  QuestionMapPreviewType.tentacles,
                );
                widget.controller
                    .setActiveTool(MapPlacementTool.measuringSeeker);
                Navigator.of(context).pop(SheetCloseReason.pickOnMap);
              },
            ),
            const SizedBox(height: 12),
            if (allPreloaded.isEmpty) ...[
              Text(
                widget.controller.isLandmarkCategoryLoadedForRegion(
                        _category.landmarkCategory)
                    ? 'No ${_category.label.toLowerCase()} available in this region.'
                    : 'No ${_category.label.toLowerCase()} were loaded during Game Setup.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (seeker != null) ...[
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerRight,
                  child: QuestionMapPreviewButton(
                    onPressed: () => _openPreview(context),
                  ),
                ),
              ],
            ] else if (seeker == null)
              Text(
                'Set Seeker Position to check ${_category.label.toLowerCase()} within ${GeoMath.formatMeters(_category.radiusMeters)}.',
                style: Theme.of(context).textTheme.bodySmall,
              )
            else if (inRange.isEmpty) ...[
              Text(
                'No ${_category.label.toLowerCase()} within ${GeoMath.formatMeters(_category.radiusMeters)} of Seeker position (${allPreloaded.length} loaded in region).',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: QuestionMapPreviewButton(
                  onPressed: () => _openPreview(context),
                ),
              ),
            ] else
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.teal.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${inRange.length} ${_category.label.toLowerCase()} within ${GeoMath.formatMeters(_category.radiusMeters)}',
                      style: Theme.of(context)
                          .textTheme
                          .bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    QuestionDistanceChipList(
                      items: [
                        for (final p in inRange)
                          (
                            name: p.name,
                            distanceMeters:
                                GeoMath.haversineMeters(seeker, p.location),
                          ),
                      ],
                    ),
                    if (eval != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        eval.isInRange
                            ? 'Hider: ${eval.matchedName} (${GeoMath.formatMeters(eval.hiderToMatchedMeters ?? 0)})'
                            : 'Hider: Not in range (${GeoMath.formatMeters(eval.seekerToHiderMeters)} away)',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerRight,
                      child: QuestionMapPreviewButton(
                        onPressed: () => _openPreview(context),
                      ),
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
            if (widget.controller.lobby.enabled)
              SendLobbyQuestionButton(
                hasHiderGps:
                    widget.controller.effectiveHiderGroupLocation != null,
                canRun: canSubmit && !widget.controller.isQuestionSendingLocked,
                onSendQuestion: () async {
                  final res = await widget.controller.autoAnswerTentacles(
                    seekerPosition: seeker!,
                    category: _category,
                    inRangeCandidates: inRange,
                    notes: _notesController.text,
                  );
                  if (!context.mounted) return;
                  final msg = res != null
                      ? (widget.controller.debugDisableQuestionWait
                          ? 'Tentacles: ${res.isInRange ? res.matchedName : 'Not in range'}'
                          : 'Tentacles question sent.')
                      : 'Tentacles question sent (waiting for Hider GPS).';
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(msg)),
                  );
                  Navigator.of(context).pop(SheetCloseReason.submitted);
                },
              )
            else
              Text(
                'Enable a Lobby to send & auto-evaluate Tentacles questions.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
        );
      },
    );
  }
}
