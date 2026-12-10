import 'package:material_ui/material_ui.dart';

import '../models/geo_models.dart';
import '../models/lobby_models.dart';
import '../models/question_models.dart';
import '../services/landmark_search_service.dart';
import '../state/game_controller.dart';

/// Shows the Radar question builder bottom sheet.
Future<void> showRadarSheet(
  BuildContext context,
  GameController controller, {
  required GeoPoint fallbackCenter,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => _RadarSheet(
      controller: controller,
      fallbackCenter: fallbackCenter,
    ),
  );
}

/// Shows the Thermometer question builder bottom sheet.
Future<void> showThermometerSheet(
  BuildContext context,
  GameController controller,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => _ThermometerSheet(controller: controller),
  );
}

/// Shows the Measuring question builder bottom sheet.
Future<void> showMeasuringSheet(
  BuildContext context,
  GameController controller,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => _MeasuringSheet(controller: controller),
  );
}

enum MatchingCategoryGroup {
  transit(
    'Transit',
    Icons.train,
    'Compare commercial airports, transit lines, station name lengths, or streets.',
  ),
  district(
    'District',
    Icons.account_balance,
    'Is your district the same as mine?',
  ),
  landmarks(
    'Landmarks',
    Icons.place,
    'Compare nearest parks, hospitals, museums, libraries, zoos, and more.',
  );

  const MatchingCategoryGroup(this.label, this.icon, this.description);
  final String label;
  final IconData icon;
  final String description;
}

/// Shows the Matching question category selector bottom sheet.
Future<void> showMatchingSheet(
  BuildContext context,
  GameController controller,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => _MatchingSheet(controller: controller),
  );
}

class _RadarSheet extends StatefulWidget {
  const _RadarSheet({
    required this.controller,
    required this.fallbackCenter,
  });

  final GameController controller;
  final GeoPoint fallbackCenter;

  @override
  State<_RadarSheet> createState() => _RadarSheetState();
}

class _RadarSheetState extends State<_RadarSheet> {
  late double _radiusMeters;
  bool _useCustom = false;
  bool _customInKm = true;
  final TextEditingController _customController =
      TextEditingController(text: '2.5');
  final TextEditingController _notesController = TextEditingController();

  @override
  void initState() {
    super.initState();
    final presets = widget.controller.activeGame.size.radarPresetsMeters;
    _radiusMeters = widget.controller.draftRadarRadiusMeters ??
        (presets.length > 2 ? presets[2] : presets.first);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.controller.setDraftRadarRadius(_effectiveRadiusMeters);
      }
    });
  }

  @override
  void dispose() {
    _customController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  double get _effectiveRadiusMeters {
    if (!_useCustom) return _radiusMeters;
    final parsed =
        double.tryParse(_customController.text.replaceAll(',', '.')) ?? 0;
    if (parsed <= 0) return 0;
    return _customInKm ? parsed * 1000.0 : parsed;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final center = widget.controller.draftRadarCenter ??
            widget.controller.effectiveSeekerGroupLocation ??
            widget.controller.currentLocation ??
            widget.fallbackCenter;
        final hasExplicitCenter = widget.controller.draftRadarCenter != null;
        final presets = widget.controller.activeGame.size.radarPresetsMeters;
        final effectiveRadius = _effectiveRadiusMeters;

        return Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 16,
            bottom: MediaQuery.of(context).viewInsets.bottom + 16,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SheetHeader(
                  icon: Icons.radar,
                  title: 'Radar Question',
                  subtitle: () {
                    final mult = (_useCustom || effectiveRadius > 0)
                        ? widget.controller.nextQuestionCostMultiplier(
                            TrackedQuestion.radarCostKey(
                              effectiveRadius,
                              isCustom: _useCustom,
                            ),
                          )
                        : 1;
                    final costText = widget.controller.formatQuestionCost(
                      QuestionType.radar,
                      mult,
                    );
                    return 'Are you within ${GeoMath.formatMeters(effectiveRadius)} of me? ($costText)';
                  }(),
                ),
                const SizedBox(height: 12),
                _PointSelectorRow(
                  label: 'Center Point',
                  point: center,
                  isDraftSet: hasExplicitCenter,
                  isLocating: widget.controller.isLocating,
                  onUseGps: () async {
                    final gps = await widget.controller.fetchCurrentLocation();
                    if (gps != null) {
                      widget.controller.setDraftRadarCenter(gps);
                    }
                  },
                  onPickOnMap: () {
                    widget.controller
                        .setActiveTool(MapPlacementTool.radarCenter);
                    Navigator.of(context).pop();
                  },
                ),
                const SizedBox(height: 12),
                Text(
                  'Radius (Metric)',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final r in presets)
                      ChoiceChip(
                        label: () {
                          final mult = widget.controller
                              .nextQuestionCostMultiplier(
                            TrackedQuestion.radarCostKey(r),
                          );
                          final base = GeoMath.formatMeters(r);
                          return Text(mult > 1 ? '$base (${mult}x)' : base);
                        }(),
                        selected: !_useCustom && _radiusMeters == r,
                        onSelected: (_) {
                          setState(() {
                            _useCustom = false;
                            _radiusMeters = r;
                          });
                          widget.controller.setDraftRadarRadius(r);
                        },
                      ),
                    ChoiceChip(
                      label: () {
                        final mult =
                            widget.controller.nextQuestionCostMultiplier(
                          TrackedQuestion.customRadarCostKey,
                        );
                        return Text(mult > 1 ? 'Custom (${mult}x)' : 'Custom');
                      }(),
                      selected: _useCustom,
                      onSelected: (_) {
                        setState(() => _useCustom = true);
                        widget.controller
                            .setDraftRadarRadius(_effectiveRadiusMeters);
                      },
                    ),
                  ],
                ),
                if (_useCustom) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _customController,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Custom radius',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          onChanged: (_) {
                            setState(() {});
                            widget.controller
                                .setDraftRadarRadius(_effectiveRadiusMeters);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment(value: false, label: Text('m')),
                          ButtonSegment(value: true, label: Text('km')),
                        ],
                        selected: {_customInKm},
                        onSelectionChanged: (val) {
                          setState(() => _customInKm = val.first);
                          widget.controller
                              .setDraftRadarRadius(_effectiveRadiusMeters);
                        },
                      ),
                    ],
                  ),
                ],
                if (effectiveRadius > 0) ...[
                  const SizedBox(height: 10),
                  _buildRadarPreviewBox(context, center, effectiveRadius),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: _notesController,
                  decoration: const InputDecoration(
                    labelText: 'Optional note (e.g. station name)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 16),
                if (widget.controller.isQuestionWaitActive) ...[
                  _QuestionWaitLockBanner(
                    remainingSeconds:
                        widget.controller.questionWaitRemainingSeconds,
                  ),
                  const SizedBox(height: 10),
                ],
                if (widget.controller.lobby.enabled) ...[
                  _SendLobbyQuestionButton(
                    hasHiderGps:
                        widget.controller.effectiveHiderGroupLocation != null,
                    canRun: effectiveRadius > 0 &&
                        !widget.controller.isQuestionWaitActive,
                    onSendQuestion: () async {
                      final res = await widget.controller.autoAnswerRadar(
                        center: center,
                        radiusMeters: effectiveRadius,
                        notes: _notesController.text,
                        isCustomRadius: _useCustom,
                      );
                      if (!context.mounted) return;
                      final msg = res != null
                          ? (widget.controller.debugDisableQuestionWait
                              ? 'Radar: ${res.isHit ? 'YES (Inside)' : 'NO (Outside)'}'
                              : 'Radar question sent.')
                          : 'Radar question sent (waiting for Hider GPS).';
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(msg)),
                      );
                      Navigator.of(context).pop();
                    },
                  ),
                ] else
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.teal.shade700,
                          ),
                          onPressed: effectiveRadius <= 0 ||
                                  widget.controller.isQuestionWaitActive
                              ? null
                              : () async {
                                  await widget.controller.addRadarQuestion(
                                    center: center,
                                    radiusMeters: effectiveRadius,
                                    isHit: true,
                                    notes: _notesController.text,
                                    isCustomRadius: _useCustom,
                                  );
                                  if (context.mounted) {
                                    Navigator.of(context).pop();
                                  }
                                },
                          icon: const Icon(Icons.check_circle_outline),
                          label: const Text('YES (Inside)'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.red.shade700,
                          ),
                          onPressed: effectiveRadius <= 0 ||
                                  widget.controller.isQuestionWaitActive
                              ? null
                              : () async {
                                  await widget.controller.addRadarQuestion(
                                    center: center,
                                    radiusMeters: effectiveRadius,
                                    isHit: false,
                                    notes: _notesController.text,
                                    isCustomRadius: _useCustom,
                                  );
                                  if (context.mounted) {
                                    Navigator.of(context).pop();
                                  }
                                },
                          icon: const Icon(Icons.cancel_outlined),
                          label: const Text('NO (Outside)'),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
  Widget _buildRadarPreviewBox(
    BuildContext context,
    GeoPoint center,
    double radiusMeters,
  ) {
    final visibleHider = widget.controller.shouldShowHiderGroupPinOnMap
        ? widget.controller.effectiveHiderGroupLocation
        : null;
    final eval = visibleHider == null
        ? null
        : AutoAnswerEngine.evaluateRadar(
            center: center,
            radiusMeters: radiusMeters,
            hiderPosition: visibleHider,
          );
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.teal.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Radius Preview: ${GeoMath.formatMeters(radiusMeters)}',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                if (eval != null)
                  Text(
                    'Hider is ${GeoMath.formatMeters(eval.distanceMeters)} away → ${eval.isHit ? 'INSIDE (YES)' : 'OUTSIDE (NO)'}',
                    style: Theme.of(context).textTheme.bodySmall,
                  )
                else
                  Text(
                    'Tap Preview to see the ${GeoMath.formatMeters(radiusMeters)} ring on the map.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
            ),
          ),
          TextButton.icon(
            onPressed: () {
              widget.controller.setDraftRadarCenter(center);
              widget.controller.setDraftRadarRadius(radiusMeters);
              Navigator.of(context).pop();
            },
            icon: const Icon(Icons.map, size: 16),
            label: const Text('Map'),
          ),
        ],
      ),
    );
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
  final TextEditingController _notesController = TextEditingController();

  @override
  void initState() {
    super.initState();
    final presets = widget.controller.activeGame.size.thermometerPresetsMeters;
    _targetDistanceMeters = widget.controller.draftThermoTargetMeters ??
        (presets.isNotEmpty ? presets.first : null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.controller.setDraftThermoTargetMeters(_targetDistanceMeters);
      }
    });
  }

  @override
  void dispose() {
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final start = widget.controller.draftThermoStart;
        final end = widget.controller.draftThermoEnd;
        final presets =
            widget.controller.activeGame.size.thermometerPresetsMeters;
        final actualDist = (start != null && end != null)
            ? GeoMath.haversineMeters(start, end)
            : null;
        final canSubmit =
            start != null && end != null && (actualDist ?? 0) >= 5.0;

        return Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 16,
            bottom: MediaQuery.of(context).viewInsets.bottom + 16,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SheetHeader(
                  icon: Icons.thermostat,
                  title: 'Thermometer Question',
                  subtitle: () {
                    final mult = widget.controller.nextQuestionCostMultiplier(
                      TrackedQuestion.thermometerCostKey(_targetDistanceMeters),
                    );
                    final costText = widget.controller.formatQuestionCost(
                      QuestionType.thermometer,
                      mult,
                    );
                    return 'Move from A to B and mark Hotter or Colder ($costText)';
                  }(),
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
                          final mult = widget.controller
                              .nextQuestionCostMultiplier(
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
                    ChoiceChip(
                      label: () {
                        final mult =
                            widget.controller.nextQuestionCostMultiplier(
                          TrackedQuestion.customThermometerCostKey,
                        );
                        return Text(mult > 1 ? 'Free (${mult}x)' : 'Free');
                      }(),
                      selected: _targetDistanceMeters == null,
                      onSelected: (_) {
                        setState(() => _targetDistanceMeters = null);
                        widget.controller.setDraftThermoTargetMeters(null);
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _PointSelectorRow(
                  label: 'Start Point (A)',
                  point: start,
                  isDraftSet: start != null,
                  emptyHint: end != null && _targetDistanceMeters != null
                      ? 'Not set (Min ${GeoMath.formatMeters(_targetDistanceMeters!)} from B)'
                      : 'Not set',
                  isLocating: widget.controller.isLocating,
                  onUseGps: () async {
                    final gps = await widget.controller.fetchCurrentLocation();
                    if (gps != null) {
                      widget.controller.setDraftThermoStart(gps);
                    }
                  },
                  onPickOnMap: () {
                    widget.controller.setDraftThermoTargetMeters(
                      _targetDistanceMeters,
                    );
                    widget.controller
                        .setActiveTool(MapPlacementTool.thermometerStart);
                    Navigator.of(context).pop();
                  },
                ),
                const SizedBox(height: 8),
                _PointSelectorRow(
                  label: 'End Point (B)',
                  point: end,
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
                    Navigator.of(context).pop();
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
                            'Minimum travel ring (${GeoMath.formatMeters(_targetDistanceMeters!)}) around ${start != null ? 'Start (A)' : 'End (B)'} is previewed on the map.',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () {
                            widget.controller.setDraftThermoTargetMeters(
                              _targetDistanceMeters,
                            );
                            Navigator.of(context).pop();
                          },
                          icon: const Icon(Icons.map, size: 16),
                          label: const Text('Map'),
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
                                        ? 'Distance A → B: ${GeoMath.formatMeters(actualDist)}'
                                        : 'Distance A → B: ${GeoMath.formatMeters(actualDist)} / ${GeoMath.formatMeters(_targetDistanceMeters!)}'
                                            '${actualDist < _targetDistanceMeters! ? ' (Need ${GeoMath.formatMeters(_targetDistanceMeters! - actualDist)} more)' : ' ✓ Ready'}',
                                    style:
                                        Theme.of(context).textTheme.bodyMedium,
                                  ),
                                  Text(
                                    eval != null
                                        ? 'Hider: ${GeoMath.formatMeters(eval.startDistanceMeters)} from A vs ${GeoMath.formatMeters(eval.endDistanceMeters)} from B → ${eval.isHotter ? 'HOTTER' : 'COLDER'}'
                                        : 'Perpendicular bisector preview is drawn on the map.',
                                    style:
                                        Theme.of(context).textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                            TextButton.icon(
                              onPressed: () => Navigator.of(context).pop(),
                              icon: const Icon(Icons.map, size: 16),
                              label: const Text('Map'),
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
                if (widget.controller.isQuestionWaitActive) ...[
                  _QuestionWaitLockBanner(
                    remainingSeconds:
                        widget.controller.questionWaitRemainingSeconds,
                  ),
                  const SizedBox(height: 10),
                ],
                if (widget.controller.lobby.enabled) ...[
                  _SendLobbyQuestionButton(
                    hasHiderGps:
                        widget.controller.effectiveHiderGroupLocation != null,
                    canRun:
                        canSubmit && !widget.controller.isQuestionWaitActive,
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
                      Navigator.of(context).pop();
                    },
                  ),
                ] else
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.deepOrange.shade700,
                          ),
                          onPressed: !canSubmit ||
                                  widget.controller.isQuestionWaitActive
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
                                    Navigator.of(context).pop();
                                  }
                                },
                          icon: const Icon(Icons.local_fire_department),
                          label: const Text('HOTTER (Near B)'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.blue.shade700,
                          ),
                          onPressed: !canSubmit ||
                                  widget.controller.isQuestionWaitActive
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
                                    Navigator.of(context).pop();
                                  }
                                },
                          icon: const Icon(Icons.ac_unit),
                          label: const Text('COLDER (Near A)'),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        );
      },
    );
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
  final TextEditingController _customLabelController = TextEditingController();
  final TextEditingController _notesController = TextEditingController();

  @override
  void initState() {
    super.initState();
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
    _customLabelController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final seeker = widget.controller.draftMeasuringSeeker ??
            widget.controller.effectiveSeekerGroupLocation;
        final landmarks = widget.controller.draftMeasuringLandmarks;
        final landmarkNames = widget.controller.draftMeasuringLandmarkNames;
        final supportsApi = LandmarkSearchService.supportsApiLookup(_category);
        final loadedStations = widget.controller.activeStations;
        final preloadedForCategory =
            widget.controller.activeGame.landmarksForCategory(_category);

        double? nearestMeters;
        if (seeker != null && landmarks.isNotEmpty) {
          nearestMeters = landmarks
              .map((l) => GeoMath.haversineMeters(seeker, l))
              .reduce((a, b) => a < b ? a : b);
        }
        final canSubmit =
            seeker != null && landmarks.isNotEmpty && (nearestMeters ?? 0) > 1;

        return Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 16,
            bottom: MediaQuery.of(context).viewInsets.bottom + 16,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SheetHeader(
                  icon: Icons.straighten,
                  title: 'Measuring Question',
                  subtitle: () {
                    final mult = widget.controller.nextQuestionCostMultiplier(
                      TrackedQuestion.measuringCostKey(_category),
                    );
                    final costText = widget.controller.formatQuestionCost(
                      QuestionType.measuring,
                      mult,
                    );
                    return 'Compared to me, are you closer to or further from a landmark? ($costText)';
                  }(),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<MeasuringCategory>(
                  initialValue: _category,
                  decoration: const InputDecoration(
                    labelText: 'Landmark Category',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: [
                    for (final c in MeasuringCategory.values)
                      DropdownMenuItem(value: c, child: Text(c.label)),
                  ],
                  onChanged: (val) {
                    if (val != null) {
                      setState(() => _category = val);
                      widget.controller.clearDraftMeasuringLandmarks();
                      widget.controller
                          .applyCachedLandmarksToMeasuringDraft(val);
                    }
                  },
                ),
                if (_category == MeasuringCategory.custom) ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: _customLabelController,
                    decoration: const InputDecoration(
                      labelText: 'Custom landmark name',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                _PointSelectorRow(
                  label: 'Seeker Position',
                  point: seeker,
                  isDraftSet: seeker != null,
                  isLocating: widget.controller.isLocating,
                  onUseGps: () async {
                    final gps = await widget.controller.fetchCurrentLocation();
                    if (gps != null) {
                      widget.controller.setDraftMeasuringSeeker(gps);
                    }
                  },
                  onPickOnMap: () {
                    widget.controller
                        .setActiveTool(MapPlacementTool.measuringSeeker);
                    Navigator.of(context).pop();
                  },
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Nearest Landmarks (${landmarks.length})',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                    ),
                    if (landmarks.isNotEmpty)
                      TextButton(
                        onPressed:
                            widget.controller.clearDraftMeasuringLandmarks,
                        child: const Text('Clear'),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (preloadedForCategory.isNotEmpty)
                      FilledButton.tonalIcon(
                        onPressed: () => widget.controller
                            .applyCachedLandmarksToMeasuringDraft(_category),
                        icon: const Icon(Icons.offline_pin, size: 18),
                        label: Text(
                          'Use Preloaded (${preloadedForCategory.length})',
                        ),
                      ),
                    if (_category == MeasuringCategory.railStation &&
                        loadedStations.isNotEmpty)
                      OutlinedButton.icon(
                        onPressed: widget
                            .controller.useLoadedStationsAsMeasuringLandmarks,
                        icon: const Icon(Icons.train, size: 18),
                        label: Text(
                          'Use Loaded Stations (${loadedStations.length})',
                        ),
                      ),
                    OutlinedButton.icon(
                      onPressed: () {
                        widget.controller
                            .setActiveTool(MapPlacementTool.measuringLandmark);
                        Navigator.of(context).pop();
                      },
                      icon: const Icon(Icons.add_location_alt, size: 18),
                      label: const Text('Tap Map to Add'),
                    ),
                    if (landmarks.isNotEmpty)
                      OutlinedButton.icon(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.map, size: 18),
                        label: Text('Preview on Map (${landmarks.length})'),
                      ),
                  ],
                ),
                if (!supportsApi) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Tip: Tap Map to mark the closest point(s) along the ${_category.label.toLowerCase()}.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                if (supportsApi &&
                    preloadedForCategory.isEmpty &&
                    landmarks.isEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    'No ${_category.label.toLowerCase()}s were preloaded during Game Setup. Tap Map to add pins manually.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                if (landmarks.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 150),
                    child: SingleChildScrollView(
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (var i = 0; i < landmarks.length; i++)
                            InputChip(
                              label: Text(
                                '${i < landmarkNames.length ? landmarkNames[i] : 'Pin ${i + 1}'}'
                                '${seeker == null ? '' : ' (${GeoMath.formatMeters(GeoMath.haversineMeters(seeker, landmarks[i]))})'}',
                              ),
                              onDeleted: () => widget.controller
                                  .removeDraftMeasuringLandmark(i),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
                if (nearestMeters != null) ...[
                  const SizedBox(height: 8),
                  Builder(
                    builder: (context) {
                      var nearestIdx = 0;
                      var best = GeoMath.haversineMeters(seeker!, landmarks.first);
                      for (var i = 1; i < landmarks.length; i++) {
                        final d = GeoMath.haversineMeters(seeker, landmarks[i]);
                        if (d < best) {
                          best = d;
                          nearestIdx = i;
                        }
                      }
                      final nearestName = nearestIdx < landmarkNames.length
                          ? landmarkNames[nearestIdx]
                          : 'Pin ${nearestIdx + 1}';
                      final visibleHider =
                          widget.controller.shouldShowHiderGroupPinOnMap
                              ? widget.controller.effectiveHiderGroupLocation
                              : null;
                      final eval = visibleHider == null
                          ? null
                          : AutoAnswerEngine.evaluateMeasuring(
                              seekerPosition: seeker,
                              hiderPosition: visibleHider,
                              landmarks: landmarks,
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
                              'Seeker nearest ${_category.label}: $nearestName (${GeoMath.formatMeters(nearestMeters!)})',
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                            if (eval != null)
                              Text(
                                'Hider nearest: ${GeoMath.formatMeters(eval.hiderMinMeters)} → ${eval.isCloser ? 'CLOSER' : 'FURTHER'}',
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
                if (widget.controller.isQuestionWaitActive) ...[
                  _QuestionWaitLockBanner(
                    remainingSeconds:
                        widget.controller.questionWaitRemainingSeconds,
                  ),
                  const SizedBox(height: 10),
                ],
                if (widget.controller.lobby.enabled) ...[
                  _SendLobbyQuestionButton(
                    hasHiderGps:
                        widget.controller.effectiveHiderGroupLocation != null,
                    canRun:
                        canSubmit && !widget.controller.isQuestionWaitActive,
                    onSendQuestion: () async {
                      final res = await widget.controller.autoAnswerMeasuring(
                        seekerPosition: seeker!,
                        landmarks: landmarks,
                        category: _category,
                        customLabel: _customLabelController.text,
                        notes: _notesController.text,
                      );
                      if (!context.mounted) return;
                      final msg = res != null
                          ? (widget.controller.debugDisableQuestionWait
                              ? 'Measuring: ${res.isCloser ? 'CLOSER' : 'FURTHER'}'
                              : 'Measuring question sent.')
                          : 'Measuring question sent (waiting for Hider GPS).';
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(msg)),
                      );
                      Navigator.of(context).pop();
                    },
                  ),
                ] else
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.teal.shade700,
                          ),
                          onPressed: !canSubmit ||
                                  widget.controller.isQuestionWaitActive
                              ? null
                              : () async {
                                  await widget.controller.addMeasuringQuestion(
                                    seekerPosition: seeker,
                                    landmarks: landmarks,
                                    category: _category,
                                    isCloser: true,
                                    customLabel: _customLabelController.text,
                                    notes: _notesController.text,
                                  );
                                  if (context.mounted) {
                                    Navigator.of(context).pop();
                                  }
                                },
                          icon: const Icon(Icons.my_location),
                          label: const Text('CLOSER'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.deepPurple.shade700,
                          ),
                          onPressed: !canSubmit ||
                                  widget.controller.isQuestionWaitActive
                              ? null
                              : () async {
                                  await widget.controller.addMeasuringQuestion(
                                    seekerPosition: seeker,
                                    landmarks: landmarks,
                                    category: _category,
                                    isCloser: false,
                                    customLabel: _customLabelController.text,
                                    notes: _notesController.text,
                                  );
                                  if (context.mounted) {
                                    Navigator.of(context).pop();
                                  }
                                },
                          icon: const Icon(Icons.public),
                          label: const Text('FURTHER'),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _QuestionWaitLockBanner extends StatelessWidget {
  const _QuestionWaitLockBanner({required this.remainingSeconds});

  final int remainingSeconds;

  @override
  Widget build(BuildContext context) {
    final mins = (remainingSeconds ~/ 60).toString().padLeft(2, '0');
    final rem = (remainingSeconds % 60).toString().padLeft(2, '0');
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.amber.shade100,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        'Wait $mins:$rem for the current answer (or skip in Debug Menu).',
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: Colors.amber.shade900,
        ),
      ),
    );
  }
}

class _SendLobbyQuestionButton extends StatelessWidget {
  const _SendLobbyQuestionButton({
    required this.hasHiderGps,
    required this.canRun,
    required this.onSendQuestion,
  });

  final bool hasHiderGps;
  final bool canRun;
  final VoidCallback onSendQuestion;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!hasHiderGps) ...[
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.amber.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Text(
              'Hider GPS not available yet — question will still be sent and held until Hider GPS arrives.',
              style: TextStyle(fontSize: 12),
            ),
          ),
          const SizedBox(height: 8),
        ],
        FilledButton.icon(
          onPressed: canRun ? onSendQuestion : null,
          icon: const Icon(Icons.send),
          label: const Text('Send Question'),
        ),
      ],
    );
  }
}

class _SheetHeader extends StatelessWidget {
  const _SheetHeader({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CircleAvatar(
          child: Icon(icon),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PointSelectorRow extends StatelessWidget {
  const _PointSelectorRow({
    required this.label,
    required this.point,
    required this.isDraftSet,
    required this.isLocating,
    required this.onUseGps,
    required this.onPickOnMap,
    this.emptyHint = 'Not set',
  });

  final String label;
  final GeoPoint? point;
  final bool isDraftSet;
  final bool isLocating;
  final VoidCallback onUseGps;
  final VoidCallback onPickOnMap;
  final String emptyHint;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        border: Border.all(
          color: Theme.of(context).colorScheme.outlineVariant,
        ),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: Theme.of(context).textTheme.labelMedium),
                const SizedBox(height: 2),
                Text(
                  point == null
                      ? emptyHint
                      : '${point!.latitude.toStringAsFixed(5)}, ${point!.longitude.toStringAsFixed(5)}'
                          '${isDraftSet ? '' : ' (default)'}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Use current GPS',
            onPressed: isLocating ? null : onUseGps,
            icon: isLocating
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.gps_fixed),
          ),
          TextButton.icon(
            onPressed: onPickOnMap,
            icon: const Icon(Icons.touch_app, size: 18),
            label: const Text('Tap Map'),
          ),
        ],
      ),
    );
  }
}

class _MatchingSheet extends StatefulWidget {
  const _MatchingSheet({required this.controller});

  final GameController controller;

  @override
  State<_MatchingSheet> createState() => _MatchingSheetState();
}

class _MatchingSheetState extends State<_MatchingSheet> {
  MatchingCategoryGroup? _selectedCategory;
  bool _inLandmarksBuilder = false;
  bool _inDistrictBuilder = false;
  MeasuringCategory _landmarkCategory = MeasuringCategory.hospital;
  final TextEditingController _customLabelController = TextEditingController();
  final TextEditingController _notesController = TextEditingController();

  @override
  void dispose() {
    _customLabelController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_inLandmarksBuilder) {
      return _buildLandmarksBuilder(context);
    }
    if (_inDistrictBuilder) {
      return _buildDistrictBuilder(context);
    }
    return _buildCategorySelector(context);
  }

  Widget _buildCategorySelector(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _SheetHeader(
              icon: Icons.compare_arrows,
              title: 'Matching Question',
              subtitle:
                  'Is your nearest feature the same as mine? (Draw 3, Keep 1)',
            ),
            const SizedBox(height: 12),
            Text(
              'Select Category',
              style: theme.textTheme.labelLarge,
            ),
            const SizedBox(height: 8),
            for (final group in MatchingCategoryGroup.values) ...[
              Card(
                margin: const EdgeInsets.only(bottom: 8),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(
                    color: _selectedCategory == group
                        ? theme.colorScheme.primary
                        : theme.colorScheme.outlineVariant,
                    width: _selectedCategory == group ? 2 : 1,
                  ),
                ),
                color: _selectedCategory == group
                    ? theme.colorScheme.primary.withValues(alpha: 0.08)
                    : null,
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () {
                    if (group == MatchingCategoryGroup.landmarks) {
                      widget.controller
                          .applyCachedLandmarksToMeasuringDraft(_landmarkCategory);
                    }
                    setState(() {
                      _selectedCategory = group;
                      if (group == MatchingCategoryGroup.landmarks) {
                        _inLandmarksBuilder = true;
                      } else if (group == MatchingCategoryGroup.district) {
                        _inDistrictBuilder = true;
                      }
                    });
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        Icon(
                          group.icon,
                          color: _selectedCategory == group
                              ? theme.colorScheme.primary
                              : theme.colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                group.label,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                group.description,
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        const Icon(Icons.chevron_right),
                      ],
                    ),
                  ),
                ),
              ),
            ],
            if (_selectedCategory != null &&
                _selectedCategory == MatchingCategoryGroup.transit)
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 4),
                child: Text(
                  '${_selectedCategory!.label} matching coming next — select District or Landmarks.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Close'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLandmarksBuilder(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final seeker = widget.controller.draftMeasuringSeeker ??
            widget.controller.effectiveSeekerGroupLocation ??
            widget.controller.currentLocation;
        final landmarks = widget.controller.draftMeasuringLandmarks;
        final landmarkNames = widget.controller.draftMeasuringLandmarkNames;
        final preloaded =
            widget.controller.activeGame.landmarksForCategory(_landmarkCategory);
        final loadedStations = widget.controller.activeStations;
        final canSubmit = seeker != null && landmarks.isNotEmpty;

        return Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 16,
            bottom: MediaQuery.of(context).viewInsets.bottom + 16,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    IconButton(
                      tooltip: 'Back to Categories',
                      onPressed: () =>
                          setState(() => _inLandmarksBuilder = false),
                      icon: const Icon(Icons.arrow_back),
                    ),
                    Expanded(
                      child: _SheetHeader(
                        icon: Icons.place,
                        title: 'Matching: Landmarks',
                        subtitle: () {
                          final mult =
                              widget.controller.nextQuestionCostMultiplier(
                            TrackedQuestion.landmarkMatchingCostKey(
                              _landmarkCategory,
                            ),
                          );
                          final costText = widget.controller.formatQuestionCost(
                            QuestionType.matching,
                            mult,
                          );
                          return 'Is your nearest landmark the same as mine? ($costText)';
                        }(),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<MeasuringCategory>(
                  initialValue: _landmarkCategory,
                  decoration: const InputDecoration(
                    labelText: 'Landmark Category',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: [
                    for (final c in MeasuringCategory.values)
                      DropdownMenuItem(value: c, child: Text(c.label)),
                  ],
                  onChanged: (val) {
                    if (val != null) {
                      setState(() => _landmarkCategory = val);
                      widget.controller.clearDraftMeasuringLandmarks();
                      widget.controller
                          .applyCachedLandmarksToMeasuringDraft(val);
                    }
                  },
                ),
                if (_landmarkCategory == MeasuringCategory.custom) ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: _customLabelController,
                    decoration: const InputDecoration(
                      labelText: 'Custom landmark name',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                _PointSelectorRow(
                  label: 'Seeker Position',
                  point: seeker,
                  isDraftSet: seeker != null,
                  isLocating: widget.controller.isLocating,
                  onUseGps: () async {
                    final gps = await widget.controller.fetchCurrentLocation();
                    if (gps != null) {
                      widget.controller.setDraftMeasuringSeeker(gps);
                    }
                  },
                  onPickOnMap: () {
                    widget.controller
                        .setActiveTool(MapPlacementTool.measuringSeeker);
                    Navigator.of(context).pop();
                  },
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Candidate Landmarks (${landmarks.length})',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                    ),
                    if (landmarks.isNotEmpty)
                      TextButton(
                        onPressed:
                            widget.controller.clearDraftMeasuringLandmarks,
                        child: const Text('Clear'),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (preloaded.isNotEmpty)
                      FilledButton.tonalIcon(
                        onPressed: () => widget.controller
                            .applyCachedLandmarksToMeasuringDraft(
                          _landmarkCategory,
                        ),
                        icon: const Icon(Icons.offline_pin, size: 18),
                        label: Text('Use Preloaded (${preloaded.length})'),
                      ),
                    if (_landmarkCategory == MeasuringCategory.railStation &&
                        loadedStations.isNotEmpty)
                      OutlinedButton.icon(
                        onPressed: widget
                            .controller.useLoadedStationsAsMeasuringLandmarks,
                        icon: const Icon(Icons.train, size: 18),
                        label: Text(
                          'Use Loaded Stations (${loadedStations.length})',
                        ),
                      ),
                    OutlinedButton.icon(
                      onPressed: () {
                        widget.controller
                            .setActiveTool(MapPlacementTool.measuringLandmark);
                        Navigator.of(context).pop();
                      },
                      icon: const Icon(Icons.add_location_alt, size: 18),
                      label: const Text('Tap Map to Add'),
                    ),
                  ],
                ),
                if (landmarks.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 140),
                    child: SingleChildScrollView(
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (var i = 0; i < landmarks.length; i++)
                            InputChip(
                              label: Text(
                                '${i < landmarkNames.length ? landmarkNames[i] : 'Pin ${i + 1}'}'
                                '${seeker == null ? '' : ' (${GeoMath.formatMeters(GeoMath.haversineMeters(seeker, landmarks[i]))})'}',
                              ),
                              onDeleted: () => widget.controller
                                  .removeDraftMeasuringLandmark(i),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
                if (seeker != null && landmarks.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Builder(
                    builder: (context) {
                      var nearestIdx = 0;
                      var best =
                          GeoMath.haversineMeters(seeker, landmarks.first);
                      for (var i = 1; i < landmarks.length; i++) {
                        final d = GeoMath.haversineMeters(seeker, landmarks[i]);
                        if (d < best) {
                          best = d;
                          nearestIdx = i;
                        }
                      }
                      final nearestName = nearestIdx < landmarkNames.length
                          ? landmarkNames[nearestIdx]
                          : 'Pin ${nearestIdx + 1}';
                      final visibleHider =
                          widget.controller.shouldShowHiderGroupPinOnMap
                              ? widget.controller.effectiveHiderGroupLocation
                              : null;
                      final eval = visibleHider == null
                          ? null
                          : AutoAnswerEngine.evaluateMatchingLandmark(
                              seekerPosition: seeker,
                              hiderPosition: visibleHider,
                              landmarks: landmarks,
                            );
                      return Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.teal.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Seeker nearest ${_landmarkCategory.label}: $nearestName (${GeoMath.formatMeters(best)})',
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                            if (eval != null)
                              Text(
                                'Hider nearest: ${eval.hiderNearestIndex < landmarkNames.length ? landmarkNames[eval.hiderNearestIndex] : 'Pin ${eval.hiderNearestIndex + 1}'} → ${eval.isSame ? 'YES (Same)' : 'NO (Different)'}',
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
                if (widget.controller.isQuestionWaitActive) ...[
                  _QuestionWaitLockBanner(
                    remainingSeconds:
                        widget.controller.questionWaitRemainingSeconds,
                  ),
                  const SizedBox(height: 10),
                ],
                if (widget.controller.lobby.enabled)
                  _SendLobbyQuestionButton(
                    hasHiderGps:
                        widget.controller.effectiveHiderGroupLocation != null,
                    canRun:
                        canSubmit && !widget.controller.isQuestionWaitActive,
                    onSendQuestion: () async {
                      final res = await widget.controller.autoAnswerMatching(
                        seekerPosition: seeker!,
                        landmarks: landmarks,
                        category: _landmarkCategory,
                        customLabel: _customLabelController.text,
                        notes: _notesController.text,
                      );
                      if (!context.mounted) return;
                      final msg = res != null
                          ? (widget.controller.debugDisableQuestionWait
                              ? 'Matching: ${res.isSame ? 'YES (Same)' : 'NO (Different)'}'
                              : 'Matching question sent.')
                          : 'Matching question sent (waiting for Hider GPS).';
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(msg)),
                      );
                      Navigator.of(context).pop();
                    },
                  )
                else
                  Text(
                    'Enable a Lobby to send & auto-evaluate Matching questions.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildDistrictBuilder(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final seeker = widget.controller.draftMeasuringSeeker ??
            widget.controller.effectiveSeekerGroupLocation ??
            widget.controller.currentLocation;
        final districts = widget.controller.activeGame.districts;
        final selectedDistrict = seeker == null
            ? null
            : widget.controller.findDistrictForPoint(seeker);
        final visibleHider = widget.controller.shouldShowHiderGroupPinOnMap
            ? widget.controller.effectiveHiderGroupLocation
            : null;
        final eval = (seeker != null &&
                selectedDistrict != null &&
                visibleHider != null)
            ? AutoAnswerEngine.evaluateMatchingDistrict(
                seekerPosition: seeker,
                hiderPosition: visibleHider,
                districts: districts,
                overrideSeekerDistrict: selectedDistrict,
              )
            : null;
        final canSubmit = seeker != null && selectedDistrict != null;

        return Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 16,
            bottom: MediaQuery.of(context).viewInsets.bottom + 16,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    IconButton(
                      tooltip: 'Back to Categories',
                      onPressed: () =>
                          setState(() => _inDistrictBuilder = false),
                      icon: const Icon(Icons.arrow_back),
                    ),
                    Expanded(
                      child: _SheetHeader(
                        icon: Icons.account_balance,
                        title: 'Matching: District',
                        subtitle: () {
                          final mult =
                              widget.controller.nextQuestionCostMultiplier(
                            TrackedQuestion.districtMatchingCostKey(),
                          );
                          final costText = widget.controller.formatQuestionCost(
                            QuestionType.matching,
                            mult,
                          );
                          return 'Is your district the same as mine? ($costText)';
                        }(),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _PointSelectorRow(
                  label: 'Seeker Position',
                  point: seeker,
                  isDraftSet: seeker != null,
                  isLocating: widget.controller.isLocating,
                  onUseGps: () async {
                    final gps = await widget.controller.fetchCurrentLocation();
                    if (gps != null) {
                      widget.controller.setDraftMeasuringSeeker(gps);
                    }
                  },
                  onPickOnMap: () {
                    widget.controller
                        .setActiveTool(MapPlacementTool.measuringSeeker);
                    Navigator.of(context).pop();
                  },
                ),
                const SizedBox(height: 12),
                if (districts.isEmpty) ...[
                  Text(
                    widget.controller.isFetchingDistricts
                        ? 'Loading districts from Game Setup...'
                        : 'No districts were loaded during Game Setup.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ] else if (selectedDistrict == null && seeker != null) ...[
                  Text(
                    'Seeker position is not inside any loaded district.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                if (selectedDistrict != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.teal.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Seeker district: ${selectedDistrict.name}',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                        if (eval != null)
                          Text(
                            'Hider district: ${eval.hiderDistrict?.name ?? 'Outside'} → ${eval.isSame ? 'YES (Same)' : 'NO (Different)'}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                      ],
                    ),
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
                if (widget.controller.isQuestionWaitActive) ...[
                  _QuestionWaitLockBanner(
                    remainingSeconds:
                        widget.controller.questionWaitRemainingSeconds,
                  ),
                  const SizedBox(height: 10),
                ],
                if (widget.controller.lobby.enabled)
                  _SendLobbyQuestionButton(
                    hasHiderGps:
                        widget.controller.effectiveHiderGroupLocation != null,
                    canRun:
                        canSubmit && !widget.controller.isQuestionWaitActive,
                    onSendQuestion: () async {
                      final res =
                          await widget.controller.autoAnswerDistrictMatching(
                        seekerPosition: seeker!,
                        district: selectedDistrict,
                        notes: _notesController.text,
                      );
                      if (!context.mounted) return;
                      final msg = res != null
                          ? (widget.controller.debugDisableQuestionWait
                              ? 'District: ${res.isSame ? 'YES (Same)' : 'NO (Different)'}'
                              : 'District matching question sent.')
                          : 'District matching question sent (waiting for Hider GPS).';
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(msg)),
                      );
                      Navigator.of(context).pop();
                    },
                  )
                else
                  Text(
                    'Enable a Lobby to send & auto-evaluate District Matching questions.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
