import 'package:material_ui/material_ui.dart';

import '../../models/geo_models.dart';
import '../../models/lobby_models.dart';
import '../../models/question_models.dart';
import '../../services/landmark_search_service.dart';
import '../../state/game_controller.dart';
import 'question_sheet_common.dart';

/// Shows the Measuring question builder bottom sheet.
Future<void> showMeasuringSheet(
  BuildContext context,
  GameController controller,
) async {
  final reason = await showQuestionBottomSheet<SheetCloseReason>(
    context: context,
    builder: (ctx) => _MeasuringSheet(controller: controller),
  );
  if (reason == null) {
    controller.clearDraftMeasuring();
  }
}

class _MeasuringSheet extends StatefulWidget {
  const _MeasuringSheet({required this.controller});

  final GameController controller;

  @override
  State<_MeasuringSheet> createState() => _MeasuringSheetState();
}

class _MeasuringSheetState extends State<_MeasuringSheet> {
  MeasuringCategory _category = MeasuringCategory.railStation;
  late final TextEditingController _notesController;
  bool _isSubmittingSeaLevel = false;

  // Cached distance calculations so typing/UI rebuilds don't re-scan hundreds
  // of water polylines, city borders, or landmarks on every frame.
  GeoPoint? _cachedSeeker;
  MeasuringCategory? _cachedCategory;
  List<WaterFeature>? _cachedWaterSrc;
  List<({WaterFeature wf, double? distanceMeters})> _cachedWaterEntries =
      const [];
  int _cachedLandmarkHash = 0;
  List<({String name, double? distanceMeters})> _cachedLandmarkEntries =
      const [];
  List<List<GeoPoint>>? _cachedBorderSrc;
  double? _cachedBorderNearestMeters;

  void _syncNotesDraft() {
    widget.controller.setDraftQuestionNotes(
      QuestionType.measuring,
      _notesController.text,
    );
  }

  @override
  void initState() {
    super.initState();
    _notesController = TextEditingController(
      text: widget.controller.draftQuestionNotes(QuestionType.measuring),
    )..addListener(_syncNotesDraft);
    final enabled =
        widget.controller.activeGame.availableMeasuringCategories;
    final savedCat = widget.controller.previewLandmarkCategory;
    if (savedCat != null && enabled.contains(savedCat)) {
      _category = savedCat;
    } else if (enabled.isNotEmpty && !enabled.contains(_category)) {
      _category = enabled.first;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.controller.setPreviewLandmarkCategory(_category);
      if (widget.controller.draftMeasuringLandmarks.isEmpty) {
        widget.controller.applyCachedLandmarksToMeasuringDraft(_category);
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
    widget.controller.setPreviewLandmarkCategory(_category);
    widget.controller.startQuestionPreview(QuestionMapPreviewType.measuring);
    Navigator.of(context).pop(SheetCloseReason.previewOnMap);
  }

  Future<void> _submitOffline(
    BuildContext context, {
    required bool isCloser,
    required bool isSeaLevel,
    required GeoPoint seeker,
    required List<GeoPoint> landmarks,
    required List<List<GeoPoint>> borderPolygons,
    required List<List<GeoPoint>> waterPolylines,
  }) async {
    double? sElev;
    ElevationGrid? grid;
    if (isSeaLevel) {
      setState(() => _isSubmittingSeaLevel = true);
      try {
        grid = await widget.controller.ensureElevationGridLoaded();
        sElev = await widget.controller.fetchElevationMeters(seeker);
      } finally {
        if (mounted) {
          setState(() => _isSubmittingSeaLevel = false);
        }
      }
      if (sElev == null || grid == null) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Could not load elevation data. Check your internet connection.',
              ),
            ),
          );
        }
        return;
      }
    }
    await widget.controller.addMeasuringQuestion(
      seekerPosition: seeker,
      landmarks: landmarks,
      borderPolygons: borderPolygons,
      waterPolylines: waterPolylines,
      seekerElevationMeters: sElev,
      elevationGrid: grid,
      category: _category,
      isCloser: isCloser,
      notes: _notesController.text,
    );
    if (context.mounted) {
      Navigator.of(context).pop(SheetCloseReason.submitted);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final enabledCategories =
            widget.controller.activeGame.availableMeasuringCategories;
        if (enabledCategories.isNotEmpty &&
            !enabledCategories.contains(_category)) {
          _category = enabledCategories.first;
        }
        final seeker = widget.controller.draftMeasuringSeeker ??
            widget.controller.effectiveSeekerGroupLocation;
        final isBorder = _category == MeasuringCategory.border;
        final isWater = _category == MeasuringCategory.coastlineOrWater;
        final isSeaLevel = _category == MeasuringCategory.seaLevel;
        final borderPolygons = isBorder
            ? widget.controller.activeGame.effectiveRegionPolygons
            : const <List<GeoPoint>>[];
        final waterFeatures = isWater
            ? widget.controller.activeGame.waterFeatures
            : const <WaterFeature>[];
        final waterPolylines = isWater
            ? widget.controller.activeGame.allWaterPolylines
            : const <List<GeoPoint>>[];
        final elevationGrid =
            isSeaLevel ? widget.controller.activeGame.elevationGrid : null;
        final landmarks = (isBorder || isWater || isSeaLevel)
            ? const <GeoPoint>[]
            : widget.controller.draftMeasuringLandmarks;
        final landmarkNames = widget.controller.draftMeasuringLandmarkNames;
        final supportsApi = LandmarkSearchService.supportsApiLookup(_category);
        final preloadedForCategory =
            widget.controller.activeGame.landmarksForCategory(_category);

        double? nearestMeters;
        String? nearestWaterName;
        double? seekerElevationMeters;

        if (_cachedSeeker != seeker ||
            _cachedCategory != _category ||
            !identical(_cachedWaterSrc, waterFeatures)) {
          final entries = [
            for (final wf in waterFeatures)
              (
                wf: wf,
                distanceMeters: seeker == null
                    ? null
                    : GeoMath.nearestPointOnPolylines(
                        seeker,
                        wf.polylines,
                        closed: false,
                      )?.distanceMeters,
              ),
          ];
          if (seeker != null && entries.isNotEmpty) {
            entries.sort((a, b) => (a.distanceMeters ?? double.infinity)
                .compareTo(b.distanceMeters ?? double.infinity));
          }
          _cachedWaterEntries = entries;
          _cachedWaterSrc = waterFeatures;
        }
        final waterEntries = _cachedWaterEntries;

        final landmarkHash = Object.hash(
          seeker,
          _category,
          landmarks.length,
          landmarks.isEmpty ? null : landmarks.first,
          landmarks.isEmpty ? null : landmarks.last,
          landmarkNames.length,
        );
        if (_cachedSeeker != seeker ||
            _cachedCategory != _category ||
            _cachedLandmarkHash != landmarkHash) {
          final entries = [
            for (var i = 0; i < landmarks.length; i++)
              (
                name: i < landmarkNames.length
                    ? landmarkNames[i]
                    : 'Pin ${i + 1}',
                distanceMeters: seeker == null
                    ? null
                    : GeoMath.haversineMeters(seeker, landmarks[i]),
              ),
          ];
          if (seeker != null && entries.isNotEmpty) {
            entries.sort((a, b) => (a.distanceMeters ?? double.infinity)
                .compareTo(b.distanceMeters ?? double.infinity));
          }
          _cachedLandmarkEntries = entries;
          _cachedLandmarkHash = landmarkHash;
        }
        final landmarkEntries = _cachedLandmarkEntries;

        if (isBorder &&
            (_cachedSeeker != seeker ||
                _cachedCategory != _category ||
                !identical(_cachedBorderSrc, borderPolygons))) {
          _cachedBorderNearestMeters =
              (seeker != null && borderPolygons.isNotEmpty)
                  ? GeoMath.nearestPointOnPolygonsBoundary(
                      seeker,
                      borderPolygons,
                    )?.distanceMeters
                  : null;
          _cachedBorderSrc = borderPolygons;
        }
        _cachedSeeker = seeker;
        _cachedCategory = _category;

        if (seeker != null && isSeaLevel) {
          seekerElevationMeters = elevationGrid?.sampleMeters(seeker);
          if (seekerElevationMeters != null) {
            nearestMeters = seekerElevationMeters.abs();
          }
        } else if (seeker != null && isBorder && borderPolygons.isNotEmpty) {
          nearestMeters = _cachedBorderNearestMeters;
        } else if (seeker != null && isWater && waterEntries.isNotEmpty) {
          final nearestWater = waterEntries.first;
          if (nearestWater.distanceMeters != null) {
            nearestMeters = nearestWater.distanceMeters;
            nearestWaterName = nearestWater.wf.name;
          }
        } else if (seeker != null && landmarkEntries.isNotEmpty) {
          nearestMeters = landmarkEntries.first.distanceMeters;
        }
        final hasTargets = isBorder
            ? borderPolygons.isNotEmpty
            : (isWater
                ? waterPolylines.isNotEmpty
                : (isSeaLevel
                    ? widget.controller.activeGame.hasElevationGrid
                    : landmarks.isNotEmpty));
        final canSubmit = enabledCategories.isNotEmpty &&
            seeker != null &&
            hasTargets &&
            !_isSubmittingSeaLevel &&
            (isSeaLevel || (nearestMeters ?? 0) > 1);

        return QuestionSheetShell(
          children: [
            QuestionSheetHeader(
              icon: Icons.straighten,
              title: 'Measuring Question',
              subtitle: isSeaLevel
                  ? 'Compared to me, are you lower or higher in elevation?'
                  : 'Compared to me, are you closer to or further from a landmark?',
              costType: QuestionType.measuring,
              costMultiplier: widget.controller.nextQuestionCostMultiplier(
                TrackedQuestion.measuringCostKey(_category),
              ),
              baseDrawCount: widget.controller
                  .effectiveBaseDrawCount(QuestionType.measuring),
              baseKeepCount: widget.controller
                  .effectiveBaseKeepCount(QuestionType.measuring),
            ),
            const SizedBox(height: 12),
            if (enabledCategories.isNotEmpty)
              QuestionOptionPickerField<MeasuringCategory>(
                key: const Key('measuring_category_selector'),
                labelText: 'Landmark Category',
                sheetTitle: 'Select Landmark Category',
                sheetIcon: Icons.straighten,
                value: _category,
                items: enabledCategories,
                displayLabel: () {
                  final mult = widget.controller.nextQuestionCostMultiplier(
                    TrackedQuestion.measuringCostKey(_category),
                  );
                  return mult > 1
                      ? '${_category.label} (${mult}x)'
                      : _category.label;
                }(),
                itemLabelBuilder: (c) {
                  final mult = widget.controller.nextQuestionCostMultiplier(
                    TrackedQuestion.measuringCostKey(c),
                  );
                  return mult > 1 ? '${c.label} (${mult}x)' : c.label;
                },
                onSelected: (val) {
                  setState(() => _category = val);
                  widget.controller.clearDraftMeasuringLandmarks();
                  widget.controller.applyCachedLandmarksToMeasuringDraft(val);
                },
              )
            else
              Text(
                'No measuring categories have loaded data for this game.',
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
                widget.controller.setPendingSeekerReturnSheet(
                  QuestionMapPreviewType.measuring,
                );
                widget.controller
                    .setActiveTool(MapPlacementTool.measuringSeeker);
                Navigator.of(context).pop(SheetCloseReason.pickOnMap);
              },
            ),
            const SizedBox(height: 10),
            if (isBorder) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      borderPolygons.isEmpty
                          ? 'No city or play region border loaded during Game Setup.'
                          : () {
                              final regions = widget
                                  .controller.activeGame.effectiveCityRegions;
                              if (regions.isNotEmpty) {
                                final shown = regions
                                    .take(4)
                                    .map((r) => r.name)
                                    .join(', ');
                                final extra = regions.length > 4
                                    ? ' +${regions.length - 4} more'
                                    : '';
                                return 'Loaded City Borders (${regions.length}): $shown$extra';
                              }
                              return 'Loaded City Borders (${borderPolygons.length})';
                            }(),
                      style: borderPolygons.isEmpty
                          ? Theme.of(context).textTheme.bodySmall
                          : Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
                  if (borderPolygons.isNotEmpty)
                    QuestionMapPreviewButton(
                      onPressed: () => _openPreview(context),
                    ),
                ],
              ),
            ] else if (isSeaLevel) ...[
              Row(
                children: [
                  Expanded(
                    child: (elevationGrid == null || !elevationGrid.isValid)
                        ? Text(
                            'Elevation data will load automatically when you send this question.',
                            style: Theme.of(context).textTheme.bodySmall,
                          )
                        : Text(
                            'Elevation data loaded for region',
                            style: Theme.of(context).textTheme.labelLarge,
                          ),
                  ),
                  if (elevationGrid != null && elevationGrid.isValid)
                    QuestionMapPreviewButton(
                      onPressed: () => _openPreview(context),
                    ),
                ],
              ),
            ] else if (isWater) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Loaded ${_category.label} (${waterFeatures.length})',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
                  if (waterFeatures.isNotEmpty)
                    QuestionMapPreviewButton(
                      onPressed: () => _openPreview(context),
                    ),
                ],
              ),
              if (waterFeatures.isEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  widget.controller.isLandmarkCategoryLoadedForRegion(
                          MeasuringCategory.coastlineOrWater)
                      ? 'No bodies of water available in this region.'
                      : 'No bodies of water were preloaded during Game Setup.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ] else ...[
                const SizedBox(height: 8),
                QuestionDistanceChipList(
                  items: [
                    for (final entry in waterEntries)
                      (name: entry.wf.name, distanceMeters: entry.distanceMeters),
                  ],
                ),
              ],
            ] else ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Loaded ${_category.label} (${landmarks.length})',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
                  if (landmarks.isNotEmpty)
                    QuestionMapPreviewButton(
                      onPressed: () => _openPreview(context),
                    ),
                ],
              ),
              if (supportsApi &&
                  preloadedForCategory.isEmpty &&
                  landmarks.isEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  widget.controller
                          .isLandmarkCategoryLoadedForRegion(_category)
                      ? 'No ${_category.label.toLowerCase()}s available in this region.'
                      : 'No ${_category.label.toLowerCase()}s were preloaded during Game Setup.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              if (landmarkEntries.isNotEmpty) ...[
                const SizedBox(height: 8),
                QuestionDistanceChipList(items: landmarkEntries),
              ],
            ],
            if (nearestMeters != null) ...[
              const SizedBox(height: 8),
              Builder(
                builder: (context) {
                  String nearestText;
                  if (isSeaLevel) {
                    nearestText =
                        'Seeker elevation: ~${seekerElevationMeters!.round()} m';
                  } else if (isBorder) {
                    nearestText =
                        'Seeker distance to City Border: ${GeoMath.formatMeters(nearestMeters!)}';
                  } else if (isWater) {
                    nearestText =
                        'Seeker nearest water: ${nearestWaterName ?? 'Body of Water'} (${GeoMath.formatMeters(nearestMeters!)})';
                  } else {
                    final nearestIdx =
                        findNearestPointIndex(seeker!, landmarks).index;
                    final nearestName = nearestIdx < landmarkNames.length
                        ? landmarkNames[nearestIdx]
                        : 'Pin ${nearestIdx + 1}';
                    nearestText =
                        'Seeker nearest ${_category.label}: $nearestName (${GeoMath.formatMeters(nearestMeters!)})';
                  }
                  final visibleHider =
                      widget.controller.shouldShowHiderGroupPinOnMap
                          ? widget.controller.effectiveHiderGroupLocation
                          : null;
                  final eval = visibleHider == null
                      ? null
                      : AutoAnswerEngine.evaluateMeasuring(
                          seekerPosition: seeker!,
                          hiderPosition: visibleHider,
                          landmarks: landmarks,
                          borderPolygons: borderPolygons,
                          waterPolylines: waterPolylines,
                          seekerElevationMeters: seekerElevationMeters,
                          elevationGrid: elevationGrid,
                        );
                  return Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.indigo.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          nearestText,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                        if (eval != null)
                          Text(
                            isSeaLevel
                                ? 'Hider elevation: ~${eval.hiderMinMeters.round()} m → ${eval.isCloser ? 'LOWER' : 'HIGHER'} than ${seekerElevationMeters!.round()} m'
                                : 'Hider nearest: ${GeoMath.formatMeters(eval.hiderMinMeters)} → ${eval.isCloser ? 'CLOSER' : 'FURTHER'}',
                            style: Theme.of(context).textTheme.bodySmall,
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
                  if (isSeaLevel) {
                    setState(() => _isSubmittingSeaLevel = true);
                  }
                  try {
                    final beforeCount =
                        widget.controller.activeGame.questions.length;
                    final res = await widget.controller.autoAnswerMeasuring(
                      seekerPosition: seeker!,
                      landmarks: landmarks,
                      borderPolygons: borderPolygons,
                      waterPolylines: waterPolylines,
                      category: _category,
                      notes: _notesController.text,
                    );
                    if (!context.mounted) return;
                    final added =
                        widget.controller.activeGame.questions.length >
                            beforeCount;
                    if (!added && res == null) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Could not load elevation data. Check your internet connection.',
                          ),
                        ),
                      );
                      return;
                    }
                    final msg = res != null
                        ? (widget.controller.debugDisableQuestionWait
                            ? 'Measuring: ${isSeaLevel ? '${res.isCloser ? 'LOWER' : 'HIGHER'} than ${res.seekerMinMeters.round()} m' : (res.isCloser ? 'CLOSER' : 'FURTHER')}'
                            : 'Measuring question sent.')
                        : 'Measuring question sent (waiting for Hider GPS).';
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(msg)),
                    );
                    Navigator.of(context).pop(SheetCloseReason.submitted);
                  } finally {
                    if (mounted && _isSubmittingSeaLevel) {
                      setState(() => _isSubmittingSeaLevel = false);
                    }
                  }
                },
              ),
            ] else
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.teal.shade700,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 12,
                        ),
                      ),
                      onPressed:
                          !canSubmit || widget.controller.isQuestionSendingLocked
                              ? null
                              : () => _submitOffline(
                                    context,
                                    isCloser: true,
                                    isSeaLevel: isSeaLevel,
                                    seeker: seeker,
                                    landmarks: landmarks,
                                    borderPolygons: borderPolygons,
                                    waterPolylines: waterPolylines,
                                  ),
                      icon: Icon(
                        isSeaLevel ? Icons.arrow_downward : Icons.my_location,
                        size: 18,
                      ),
                      label: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          isSeaLevel ? 'LOWER' : 'CLOSER',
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
                        backgroundColor: Colors.deepPurple.shade700,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 12,
                        ),
                      ),
                      onPressed:
                          !canSubmit || widget.controller.isQuestionSendingLocked
                              ? null
                              : () => _submitOffline(
                                    context,
                                    isCloser: false,
                                    isSeaLevel: isSeaLevel,
                                    seeker: seeker,
                                    landmarks: landmarks,
                                    borderPolygons: borderPolygons,
                                    waterPolylines: waterPolylines,
                                  ),
                      icon: Icon(
                        isSeaLevel ? Icons.arrow_upward : Icons.public,
                        size: 18,
                      ),
                      label: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          isSeaLevel ? 'HIGHER' : 'FURTHER',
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
