import 'package:material_ui/material_ui.dart';

import '../models/geo_models.dart';
import '../models/lobby_models.dart';
import '../models/question_models.dart';
import '../services/landmark_search_service.dart';
import '../state/game_controller.dart';

double _sheetBottomPadding(BuildContext context, {double extra = 16}) {
  final mq = MediaQuery.of(context);
  final systemBottom = mq.viewInsets.bottom > 0 ? 0.0 : mq.viewPadding.bottom;
  return mq.viewInsets.bottom + systemBottom + extra;
}

enum _SheetCloseReason {
  pickOnMap,
  previewOnMap,
  submitted,
}

class _MapPreviewButton extends StatelessWidget {
  const _MapPreviewButton({
    required this.onPressed,
    this.label = 'Preview on Map',
  });

  final VoidCallback onPressed;
  final String label;

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        minimumSize: const Size(0, 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: onPressed,
      icon: const Icon(Icons.map, size: 16),
      label: Text(label, maxLines: 1, softWrap: false),
    );
  }
}

/// Chip that shows a place name alongside its distance from the seeker,
/// truncating only the name when narrow so the distance always stays visible.
class _DistanceChip extends StatelessWidget {
  const _DistanceChip({required this.name, this.distanceMeters});

  final String name;
  final double? distanceMeters;

  @override
  Widget build(BuildContext context) {
    return Chip(
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      label: distanceMeters == null
          ? Text(name, maxLines: 1, overflow: TextOverflow.ellipsis)
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  ' (${GeoMath.formatMeters(distanceMeters!)})',
                  maxLines: 1,
                  softWrap: false,
                ),
              ],
            ),
    );
  }
}

/// Shows the Radar question builder bottom sheet.
///
/// Clears the draft radius preview when dismissed without sending, unless the
/// user explicitly asked to pick a point on or preview the ring on the map.
Future<void> showRadarSheet(
  BuildContext context,
  GameController controller, {
  required GeoPoint fallbackCenter,
}) async {
  final reason = await showModalBottomSheet<_SheetCloseReason>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => _RadarSheet(
      controller: controller,
      fallbackCenter: fallbackCenter,
    ),
  );
  if (reason == null) {
    controller.clearDraftRadar();
  }
}

/// Shows the Thermometer question builder bottom sheet.
///
/// Clears unsubmitted draft A/B pins, lines, and target ring when dismissed.
Future<void> showThermometerSheet(
  BuildContext context,
  GameController controller,
) async {
  final reason = await showModalBottomSheet<_SheetCloseReason>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => _ThermometerSheet(controller: controller),
  );
  if (reason == null) {
    controller.clearDraftThermo();
  }
}

/// Shows the Measuring question builder bottom sheet.
Future<void> showMeasuringSheet(
  BuildContext context,
  GameController controller,
) async {
  final reason = await showModalBottomSheet<_SheetCloseReason>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => _MeasuringSheet(controller: controller),
  );
  if (reason == null) {
    controller.clearDraftMeasuring();
  }
}

enum MatchingCategoryGroup {
  transit(
    'Transit',
    Icons.train,
    'Compare nearest commercial airport or station name length.',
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

enum TransitMatchingOption {
  commercialAirport('Commercial Airport', Icons.flight),
  stationNameLength('Station Name Length', Icons.text_fields);

  const TransitMatchingOption(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// Shows the Matching question category selector bottom sheet.
Future<void> showMatchingSheet(
  BuildContext context,
  GameController controller,
) async {
  final reason = await showModalBottomSheet<_SheetCloseReason>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => _MatchingSheet(controller: controller),
  );
  if (reason == null) {
    controller.clearDraftMatching();
  }
}

/// Shows the Tentacles question builder bottom sheet.
Future<void> showTentaclesSheet(
  BuildContext context,
  GameController controller,
) async {
  final reason = await showModalBottomSheet<_SheetCloseReason>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => _TentaclesSheet(controller: controller),
  );
  if (reason == null) {
    controller.clearDraftTentacles();
  }
}

/// Shows the Photo question selector bottom sheet (tracking & timer only;
/// photos are sent externally via chat messenger).
Future<void> showPhotoSheet(
  BuildContext context,
  GameController controller,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => _PhotoSheet(controller: controller),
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
    final game = widget.controller.activeGame;
    final presets = game.enabledRadarPresetsMeters;
    final customEnabled = game.isCustomRadarEnabled;
    final draft = widget.controller.draftRadarRadiusMeters;
    if (widget.controller.draftRadarIsCustom &&
        customEnabled &&
        draft != null &&
        draft > 0) {
      _useCustom = true;
      _customInKm = draft >= 1000;
      final value = _customInKm ? draft / 1000.0 : draft;
      _customController.text = value == value.roundToDouble()
          ? value.toStringAsFixed(0)
          : value.toStringAsFixed(2);
      _radiusMeters = presets.isNotEmpty ? presets.first : 0;
    } else if (presets.isEmpty && customEnabled) {
      _useCustom = true;
      _radiusMeters = 0;
    } else if (presets.isNotEmpty) {
      _radiusMeters = (draft != null && presets.contains(draft))
          ? draft
          : (presets.length > 2 ? presets[2] : presets.first);
    } else {
      _radiusMeters = 0;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.controller.setDraftRadarRadius(
          _effectiveRadiusMeters,
          isCustom: _useCustom,
        );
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
        final game = widget.controller.activeGame;
        final center = widget.controller.draftRadarCenter ??
            widget.controller.effectiveSeekerGroupLocation ??
            widget.controller.currentLocation ??
            widget.fallbackCenter;
        final hasExplicitCenter = widget.controller.draftRadarCenter != null;
        final presets = game.enabledRadarPresetsMeters;
        final customEnabled = game.isCustomRadarEnabled;
        if (_useCustom && !customEnabled && presets.isNotEmpty) {
          _useCustom = false;
          _radiusMeters = presets.first;
        } else if (!_useCustom &&
            presets.isNotEmpty &&
            !presets.contains(_radiusMeters)) {
          _radiusMeters = presets.first;
        }
        final effectiveRadius = _effectiveRadiusMeters;

        return Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 16,
            bottom: _sheetBottomPadding(context),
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
                    Navigator.of(context).pop(_SheetCloseReason.pickOnMap);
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
                          widget.controller.setDraftRadarRadius(
                            r,
                            isCustom: false,
                          );
                        },
                      ),
                    if (customEnabled)
                      ChoiceChip(
                        label: () {
                          final mult =
                              widget.controller.nextQuestionCostMultiplier(
                            TrackedQuestion.customRadarCostKey,
                          );
                          return Text(
                            mult > 1 ? 'Custom (${mult}x)' : 'Custom',
                          );
                        }(),
                        selected: _useCustom,
                        onSelected: (_) {
                          setState(() => _useCustom = true);
                          widget.controller.setDraftRadarRadius(
                            _effectiveRadiusMeters,
                            isCustom: true,
                          );
                        },
                      ),
                  ],
                ),
                if (_useCustom && customEnabled) ...[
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
                            widget.controller.setDraftRadarRadius(
                              _effectiveRadiusMeters,
                              isCustom: true,
                            );
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      SegmentedButton<bool>(
                        showSelectedIcon: false,
                        style: SegmentedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          visualDensity: VisualDensity.compact,
                        ),
                        segments: const [
                          ButtonSegment(
                            value: false,
                            label: Text('m', maxLines: 1, softWrap: false),
                          ),
                          ButtonSegment(
                            value: true,
                            label: Text('km', maxLines: 1, softWrap: false),
                          ),
                        ],
                        selected: {_customInKm},
                        onSelectionChanged: (val) {
                          setState(() => _customInKm = val.first);
                          widget.controller.setDraftRadarRadius(
                            _effectiveRadiusMeters,
                            isCustom: true,
                          );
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
                      Navigator.of(context).pop(_SheetCloseReason.submitted);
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
                                    Navigator.of(context)
                                        .pop(_SheetCloseReason.submitted);
                                  }
                                },
                          icon: const Icon(Icons.check_circle_outline, size: 18),
                          label: const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'YES (Inside)',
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
                            backgroundColor: Colors.red.shade700,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 12,
                            ),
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
                                    Navigator.of(context)
                                        .pop(_SheetCloseReason.submitted);
                                  }
                                },
                          icon: const Icon(Icons.cancel_outlined, size: 18),
                          label: const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'NO (Outside)',
                              maxLines: 1,
                              softWrap: false,
                            ),
                          ),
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
                  ),
              ],
            ),
          ),
          _MapPreviewButton(
            label: 'Map',
            onPressed: () {
              widget.controller.setDraftRadarCenter(center);
              widget.controller.setDraftRadarRadius(
                radiusMeters,
                isCustom: _useCustom,
              );
              widget.controller
                  .startQuestionPreview(QuestionMapPreviewType.radar);
              Navigator.of(context).pop(_SheetCloseReason.previewOnMap);
            },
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
        final canSubmit = presets.isNotEmpty &&
            start != null &&
            end != null &&
            (actualDist ?? 0) >= 5.0;

        return Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 16,
            bottom: _sheetBottomPadding(context),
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
                    Navigator.of(context).pop(_SheetCloseReason.pickOnMap);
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
                    Navigator.of(context).pop(_SheetCloseReason.pickOnMap);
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
                            'Thermo Preview (${GeoMath.formatMeters(_targetDistanceMeters!)})',
                            style: Theme.of(context).textTheme.labelLarge,
                          ),
                        ),
                        _MapPreviewButton(
                          label: 'Map',
                          onPressed: () {
                            widget.controller.setDraftThermoTargetMeters(
                              _targetDistanceMeters,
                            );
                            widget.controller.startQuestionPreview(
                              QuestionMapPreviewType.thermometer,
                            );
                            Navigator.of(context)
                                .pop(_SheetCloseReason.previewOnMap);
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
                                        ? 'Distance A → B: ${GeoMath.formatMeters(actualDist)}'
                                        : 'Distance A → B: ${GeoMath.formatMeters(actualDist)} / ${GeoMath.formatMeters(_targetDistanceMeters!)}'
                                            '${actualDist < _targetDistanceMeters! ? ' (Need ${GeoMath.formatMeters(_targetDistanceMeters! - actualDist)} more)' : ' ✓ Ready'}',
                                    style:
                                        Theme.of(context).textTheme.bodyMedium,
                                  ),
                                  if (eval != null)
                                    Text(
                                      'Hider: ${GeoMath.formatMeters(eval.startDistanceMeters)} from A vs ${GeoMath.formatMeters(eval.endDistanceMeters)} from B → ${eval.isHotter ? 'HOTTER' : 'COLDER'}',
                                      style:
                                          Theme.of(context).textTheme.bodySmall,
                                    ),
                                ],
                              ),
                            ),
                            _MapPreviewButton(
                              label: 'Map',
                              onPressed: () {
                                widget.controller.startQuestionPreview(
                                  QuestionMapPreviewType.thermometer,
                                );
                                Navigator.of(context)
                                    .pop(_SheetCloseReason.previewOnMap);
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
                      Navigator.of(context).pop(_SheetCloseReason.submitted);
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
                                    Navigator.of(context)
                                        .pop(_SheetCloseReason.submitted);
                                  }
                                },
                          icon: const Icon(
                            Icons.local_fire_department,
                            size: 18,
                          ),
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
                                    Navigator.of(context)
                                        .pop(_SheetCloseReason.submitted);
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
  final TextEditingController _notesController = TextEditingController();
  bool _isSubmittingSeaLevel = false;

  @override
  void initState() {
    super.initState();
    final enabled = widget.controller.activeGame.enabledMeasuringCategories;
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
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final enabledCategories =
            widget.controller.activeGame.enabledMeasuringCategories;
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
        if (seeker != null && isSeaLevel) {
          seekerElevationMeters = elevationGrid?.sampleMeters(seeker);
          if (seekerElevationMeters != null) {
            nearestMeters = seekerElevationMeters.abs();
          }
        } else if (seeker != null && isBorder && borderPolygons.isNotEmpty) {
          nearestMeters = GeoMath.nearestPointOnPolygonsBoundary(
            seeker,
            borderPolygons,
          )?.distanceMeters;
        } else if (seeker != null && isWater && waterFeatures.isNotEmpty) {
          var bestDist = double.infinity;
          for (final wf in waterFeatures) {
            final res = GeoMath.nearestPointOnPolylines(
              seeker,
              wf.polylines,
              closed: false,
            );
            if (res != null && res.distanceMeters < bestDist) {
              bestDist = res.distanceMeters;
              nearestWaterName = wf.name;
            }
          }
          if (bestDist.isFinite) {
            nearestMeters = bestDist;
          }
        } else if (seeker != null && landmarks.isNotEmpty) {
          nearestMeters = landmarks
              .map((l) => GeoMath.haversineMeters(seeker, l))
              .reduce((a, b) => a < b ? a : b);
        }
        final hasTargets = isBorder
            ? borderPolygons.isNotEmpty
            : (isWater
                ? waterPolylines.isNotEmpty
                : (isSeaLevel
                    ? widget.controller.activeGame.hasGameArea
                    : landmarks.isNotEmpty));
        final canSubmit = enabledCategories.isNotEmpty &&
            seeker != null &&
            hasTargets &&
            !_isSubmittingSeaLevel &&
            (isSeaLevel || (nearestMeters ?? 0) > 1);

        return Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 16,
            bottom: _sheetBottomPadding(context),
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
                    return isSeaLevel
                        ? 'Compared to me, are you lower or higher in elevation? ($costText)'
                        : 'Compared to me, are you closer to or further from a landmark? ($costText)';
                  }(),
                ),
                const SizedBox(height: 12),
                if (enabledCategories.isNotEmpty)
                  DropdownButtonFormField<MeasuringCategory>(
                    key: ValueKey('measuring_cat_${_category.name}'),
                    isExpanded: true,
                    initialValue: _category,
                    decoration: const InputDecoration(
                      labelText: 'Landmark Category',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: [
                      for (final c in enabledCategories)
                        DropdownMenuItem(
                          value: c,
                          child: Text(
                            c.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (val) {
                      if (val != null) {
                        setState(() => _category = val);
                        widget.controller.clearDraftMeasuringLandmarks();
                        widget.controller
                            .applyCachedLandmarksToMeasuringDraft(val);
                      }
                    },
                  )
                else
                  Text(
                    'No measuring categories are enabled for this game.',
                    style: Theme.of(context).textTheme.bodySmall,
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
                    widget.controller.setPendingSeekerReturnSheet(
                      QuestionMapPreviewType.measuring,
                    );
                    widget.controller
                        .setActiveTool(MapPlacementTool.measuringSeeker);
                    Navigator.of(context).pop(_SheetCloseReason.pickOnMap);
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
                                      .controller.activeGame.selectedRegions;
                                  if (regions.isNotEmpty) {
                                    final names =
                                        regions.map((r) => r.name).join(', ');
                                    return 'Loaded City Border (${regions.length}): $names';
                                  }
                                  return 'Loaded City Border (${borderPolygons.length})';
                                }(),
                          style: borderPolygons.isEmpty
                              ? Theme.of(context).textTheme.bodySmall
                              : Theme.of(context).textTheme.labelLarge,
                        ),
                      ),
                      if (borderPolygons.isNotEmpty)
                        _MapPreviewButton(
                          onPressed: () {
                            widget.controller.setPreviewLandmarkCategory(
                              _category,
                            );
                            widget.controller.startQuestionPreview(
                              QuestionMapPreviewType.measuring,
                            );
                            Navigator.of(context)
                                .pop(_SheetCloseReason.previewOnMap);
                          },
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
                        _MapPreviewButton(
                          onPressed: () {
                            widget.controller.setPreviewLandmarkCategory(
                              _category,
                            );
                            widget.controller.startQuestionPreview(
                              QuestionMapPreviewType.measuring,
                            );
                            Navigator.of(context)
                                .pop(_SheetCloseReason.previewOnMap);
                          },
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
                        _MapPreviewButton(
                          onPressed: () {
                            widget.controller.setPreviewLandmarkCategory(
                              _category,
                            );
                            widget.controller.startQuestionPreview(
                              QuestionMapPreviewType.measuring,
                            );
                            Navigator.of(context)
                                .pop(_SheetCloseReason.previewOnMap);
                          },
                        ),
                    ],
                  ),
                  if (waterFeatures.isEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      'No bodies of water were preloaded during Game Setup.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ] else ...[
                    const SizedBox(height: 8),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 150),
                      child: SingleChildScrollView(
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final wf in waterFeatures)
                              _DistanceChip(
                                name: wf.name,
                                distanceMeters: seeker == null
                                    ? null
                                    : GeoMath.nearestPointOnPolylines(
                                        seeker,
                                        wf.polylines,
                                        closed: false,
                                      )?.distanceMeters,
                              ),
                          ],
                        ),
                      ),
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
                        _MapPreviewButton(
                          onPressed: () {
                            widget.controller.setPreviewLandmarkCategory(
                              _category,
                            );
                            widget.controller.startQuestionPreview(
                              QuestionMapPreviewType.measuring,
                            );
                            Navigator.of(context)
                                .pop(_SheetCloseReason.previewOnMap);
                          },
                        ),
                    ],
                  ),
                  if (supportsApi &&
                      preloadedForCategory.isEmpty &&
                      landmarks.isEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      'No ${_category.label.toLowerCase()}s were preloaded during Game Setup.',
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
                              _DistanceChip(
                                name: i < landmarkNames.length
                                    ? landmarkNames[i]
                                    : 'Pin ${i + 1}',
                                distanceMeters: seeker == null
                                    ? null
                                    : GeoMath.haversineMeters(
                                        seeker,
                                        landmarks[i],
                                      ),
                              ),
                          ],
                        ),
                      ),
                    ),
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
                        var nearestIdx = 0;
                        var best =
                            GeoMath.haversineMeters(seeker!, landmarks.first);
                        for (var i = 1; i < landmarks.length; i++) {
                          final d =
                              GeoMath.haversineMeters(seeker, landmarks[i]);
                          if (d < best) {
                            best = d;
                            nearestIdx = i;
                          }
                        }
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
                                    ? 'Hider elevation: ~${eval.hiderMinMeters.round()} m → ${eval.isCloser ? 'LOWER' : 'HIGHER'}'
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
                                ? 'Measuring: ${isSeaLevel ? (res.isCloser ? 'LOWER' : 'HIGHER') : (res.isCloser ? 'CLOSER' : 'FURTHER')}'
                                : 'Measuring question sent.')
                            : 'Measuring question sent (waiting for Hider GPS).';
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(msg)),
                        );
                        Navigator.of(context).pop(_SheetCloseReason.submitted);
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
                          onPressed: !canSubmit ||
                                  widget.controller.isQuestionWaitActive
                              ? null
                              : () async {
                                  double? sElev;
                                  ElevationGrid? grid;
                                  if (isSeaLevel) {
                                    setState(() => _isSubmittingSeaLevel = true);
                                    try {
                                      grid = await widget.controller
                                          .ensureElevationGridLoaded();
                                      sElev = await widget.controller
                                          .fetchElevationMeters(seeker);
                                    } finally {
                                      if (mounted) {
                                        setState(
                                            () => _isSubmittingSeaLevel = false);
                                      }
                                    }
                                    if (sElev == null || grid == null) {
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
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
                                    isCloser: true,
                                    notes: _notesController.text,
                                  );
                                  if (context.mounted) {
                                    Navigator.of(context)
                                        .pop(_SheetCloseReason.submitted);
                                  }
                                },
                          icon: Icon(
                            isSeaLevel
                                ? Icons.arrow_downward
                                : Icons.my_location,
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
                          onPressed: !canSubmit ||
                                  widget.controller.isQuestionWaitActive
                              ? null
                              : () async {
                                  double? sElev;
                                  ElevationGrid? grid;
                                  if (isSeaLevel) {
                                    setState(() => _isSubmittingSeaLevel = true);
                                    try {
                                      grid = await widget.controller
                                          .ensureElevationGridLoaded();
                                      sElev = await widget.controller
                                          .fetchElevationMeters(seeker);
                                    } finally {
                                      if (mounted) {
                                        setState(
                                            () => _isSubmittingSeaLevel = false);
                                      }
                                    }
                                    if (sElev == null || grid == null) {
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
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
                                    isCloser: false,
                                    notes: _notesController.text,
                                  );
                                  if (context.mounted) {
                                    Navigator.of(context)
                                        .pop(_SheetCloseReason.submitted);
                                  }
                                },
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
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  title,
                  maxLines: 1,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Close',
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints.tightFor(width: 36, height: 36),
          padding: EdgeInsets.zero,
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close, size: 20),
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
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium,
                ),
                const SizedBox(height: 2),
                Text(
                  point == null
                      ? emptyHint
                      : '${point!.latitude.toStringAsFixed(5)}, ${point!.longitude.toStringAsFixed(5)}'
                          '${isDraftSet ? '' : ' (default)'}',
                  maxLines: point == null ? 2 : 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Use current GPS',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 36, height: 36),
            padding: EdgeInsets.zero,
            onPressed: isLocating ? null : onUseGps,
            icon: isLocating
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.gps_fixed, size: 20),
          ),
          TextButton.icon(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 34),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: onPickOnMap,
            icon: const Icon(Icons.touch_app, size: 17),
            label: const Text('Tap Map', maxLines: 1, softWrap: false),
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
  bool _inTransitBuilder = false;
  bool _inLandmarksBuilder = false;
  bool _inDistrictBuilder = false;
  TransitMatchingOption _transitOption = TransitMatchingOption.commercialAirport;
  bool _confirmedOffTransitAtStation = false;
  MeasuringCategory _landmarkCategory = MeasuringCategory.hospital;
  final TextEditingController _notesController = TextEditingController();

  @override
  void initState() {
    super.initState();
    final mode = widget.controller.draftMatchingMode;
    if (mode != null) {
      switch (mode) {
        case MatchingPreviewMode.transitAirport:
          _inTransitBuilder = true;
          _transitOption = TransitMatchingOption.commercialAirport;
        case MatchingPreviewMode.transitStationNameLength:
          _inTransitBuilder = true;
          _transitOption = TransitMatchingOption.stationNameLength;
        case MatchingPreviewMode.district:
          _inDistrictBuilder = true;
        case MatchingPreviewMode.landmarks:
          _inLandmarksBuilder = true;
          final cat = widget.controller.draftMatchingLandmarkCategory;
          if (cat != null) _landmarkCategory = cat;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncMatchingPreviewContext();
      });
    }
  }

  void _syncMatchingPreviewContext() {
    if (_inDistrictBuilder) {
      final seeker = widget.controller.draftMeasuringSeeker ??
          widget.controller.effectiveSeekerGroupLocation ??
          widget.controller.currentLocation;
      final district = seeker == null
          ? null
          : widget.controller.findDistrictForPoint(seeker);
      widget.controller.setDraftMatchingContext(
        mode: MatchingPreviewMode.district,
        district: district,
      );
    } else if (_inTransitBuilder) {
      final isAirport =
          _transitOption == TransitMatchingOption.commercialAirport;
      widget.controller.setDraftMatchingContext(
        mode: isAirport
            ? MatchingPreviewMode.transitAirport
            : MatchingPreviewMode.transitStationNameLength,
        landmarkCategory:
            isAirport ? MeasuringCategory.commercialAirport : null,
      );
    } else if (_inLandmarksBuilder) {
      widget.controller.setDraftMatchingContext(
        mode: MatchingPreviewMode.landmarks,
        landmarkCategory: _landmarkCategory,
      );
    } else {
      widget.controller.setDraftMatchingContext();
    }
  }

  void _openPreviewOnMap() {
    _syncMatchingPreviewContext();
    widget.controller.startQuestionPreview(QuestionMapPreviewType.matching);
    Navigator.of(context).pop(_SheetCloseReason.previewOnMap);
  }

  @override
  void dispose() {
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_inTransitBuilder) {
      return _buildTransitBuilder(context);
    }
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
    final game = widget.controller.activeGame;
    final enabledGroups = [
      if (game.isCommercialAirportMatchingEnabled ||
          game.isStationNameLengthMatchingEnabled)
        MatchingCategoryGroup.transit,
      if (game.isDistrictMatchingEnabled) MatchingCategoryGroup.district,
      if (game.enabledMatchingLandmarkCategories.isNotEmpty)
        MatchingCategoryGroup.landmarks,
    ];
    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 16,
        bottom: _sheetBottomPadding(context),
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
            for (final group in enabledGroups) ...[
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
                      final enabledLandmarks =
                          game.enabledMatchingLandmarkCategories;
                      if (enabledLandmarks.isNotEmpty &&
                          !enabledLandmarks.contains(_landmarkCategory)) {
                        _landmarkCategory = enabledLandmarks.first;
                      }
                    } else if (group == MatchingCategoryGroup.transit) {
                      final enabledTransit = [
                        if (game.isCommercialAirportMatchingEnabled)
                          TransitMatchingOption.commercialAirport,
                        if (game.isStationNameLengthMatchingEnabled)
                          TransitMatchingOption.stationNameLength,
                      ];
                      if (enabledTransit.isNotEmpty &&
                          !enabledTransit.contains(_transitOption)) {
                        _transitOption = enabledTransit.first;
                      }
                      _confirmedOffTransitAtStation = false;
                    }
                    setState(() {
                      _selectedCategory = group;
                      if (group == MatchingCategoryGroup.transit) {
                        _inTransitBuilder = true;
                      } else if (group == MatchingCategoryGroup.landmarks) {
                        _inLandmarksBuilder = true;
                      } else if (group == MatchingCategoryGroup.district) {
                        _inDistrictBuilder = true;
                      }
                    });
                    _syncMatchingPreviewContext();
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

  Widget _buildTransitBuilder(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final game = widget.controller.activeGame;
        final enabledOptions = [
          if (game.isCommercialAirportMatchingEnabled)
            TransitMatchingOption.commercialAirport,
          if (game.isStationNameLengthMatchingEnabled)
            TransitMatchingOption.stationNameLength,
        ];
        if (enabledOptions.isNotEmpty &&
            !enabledOptions.contains(_transitOption)) {
          _transitOption = enabledOptions.first;
        }
        final seeker = widget.controller.draftMeasuringSeeker ??
            widget.controller.effectiveSeekerGroupLocation ??
            widget.controller.currentLocation;
        final visibleHider = widget.controller.shouldShowHiderGroupPinOnMap
            ? widget.controller.effectiveHiderGroupLocation
            : null;
        final isAirport =
            _transitOption == TransitMatchingOption.commercialAirport;

        final preloadedAirports =
            game.landmarksForCategory(MeasuringCategory.commercialAirport);
        final airportPoints =
            preloadedAirports.map((p) => p.location).toList();
        final airportNames = preloadedAirports.map((p) => p.name).toList();

        final stations = widget.controller.activeStations;
        final nearestStation = seeker == null
            ? null
            : widget.controller.findNearestStation(seeker, stations);
        final nearestStationDist = (seeker != null && nearestStation != null)
            ? GeoMath.haversineMeters(seeker, nearestStation.location)
            : null;

        final canSubmit = enabledOptions.isNotEmpty &&
            (isAirport
                ? (seeker != null && preloadedAirports.isNotEmpty)
                : (seeker != null &&
                    nearestStation != null &&
                    _confirmedOffTransitAtStation));

        final costKey = isAirport
            ? TrackedQuestion.landmarkMatchingCostKey(
                MeasuringCategory.commercialAirport,
              )
            : TrackedQuestion.stationNameLengthMatchingCostKey();
        final mult = widget.controller.nextQuestionCostMultiplier(costKey);
        final costText = widget.controller.formatQuestionCost(
          QuestionType.matching,
          mult,
        );

        return Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 16,
            bottom: _sheetBottomPadding(context),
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
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints.tightFor(
                        width: 36,
                        height: 36,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: () {
                        setState(() => _inTransitBuilder = false);
                        _syncMatchingPreviewContext();
                      },
                      icon: const Icon(Icons.arrow_back),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: _SheetHeader(
                        icon: Icons.train,
                        title: 'Matching: Transit',
                        subtitle: isAirport
                            ? 'Is your nearest commercial airport the same as mine? ($costText)'
                            : 'Does your nearest station have the same name length as mine? ($costText)',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (enabledOptions.isNotEmpty)
                  DropdownButtonFormField<TransitMatchingOption>(
                    key: ValueKey('matching_transit_${_transitOption.name}'),
                    isExpanded: true,
                    initialValue: _transitOption,
                    decoration: const InputDecoration(
                      labelText: 'Transit Category',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: [
                      for (final opt in enabledOptions)
                        DropdownMenuItem(
                          value: opt,
                          child: Text(
                            () {
                              final optKey =
                                  opt == TransitMatchingOption.commercialAirport
                                      ? TrackedQuestion.landmarkMatchingCostKey(
                                          MeasuringCategory.commercialAirport,
                                        )
                                      : TrackedQuestion
                                          .stationNameLengthMatchingCostKey();
                              final optMult = widget.controller
                                  .nextQuestionCostMultiplier(optKey);
                              return optMult > 1
                                  ? '${opt.label} (${optMult}x)'
                                  : opt.label;
                            }(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (val) {
                      if (val != null) {
                        setState(() {
                          _transitOption = val;
                          _confirmedOffTransitAtStation = false;
                        });
                        _syncMatchingPreviewContext();
                      }
                    },
                  )
                else
                  Text(
                    'No transit matching categories are enabled for this game.',
                    style: Theme.of(context).textTheme.bodySmall,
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
                    _syncMatchingPreviewContext();
                    widget.controller.setPendingSeekerReturnSheet(
                      QuestionMapPreviewType.matching,
                    );
                    widget.controller
                        .setActiveTool(MapPlacementTool.measuringSeeker);
                    Navigator.of(context).pop(_SheetCloseReason.pickOnMap);
                  },
                ),
                const SizedBox(height: 12),
                if (isAirport) ...[
                  if (preloadedAirports.isEmpty)
                    Text(
                      'No commercial airports were loaded during Game Setup.',
                      style: Theme.of(context).textTheme.bodySmall,
                    )
                  else if (seeker != null)
                    Builder(
                      builder: (context) {
                        var nearestIdx = 0;
                        var best = GeoMath.haversineMeters(
                          seeker,
                          airportPoints.first,
                        );
                        for (var i = 1; i < airportPoints.length; i++) {
                          final d = GeoMath.haversineMeters(
                            seeker,
                            airportPoints[i],
                          );
                          if (d < best) {
                            best = d;
                            nearestIdx = i;
                          }
                        }
                        final nearestName = airportNames[nearestIdx];
                        final eval = visibleHider == null
                            ? null
                            : AutoAnswerEngine.evaluateMatchingLandmark(
                                seekerPosition: seeker,
                                hiderPosition: visibleHider,
                                landmarks: airportPoints,
                              );
                        return Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.teal.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Seeker nearest Commercial Airport: $nearestName (${GeoMath.formatMeters(best)})',
                                      style:
                                          Theme.of(context).textTheme.bodyMedium,
                                    ),
                                    if (eval != null)
                                      Text(
                                        'Hider nearest: ${airportNames[eval.hiderNearestIndex]} → ${eval.isSame ? 'YES (Same)' : 'NO (Different)'}',
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall,
                                      ),
                                  ],
                                ),
                              ),
                              _MapPreviewButton(onPressed: _openPreviewOnMap),
                            ],
                          ),
                        );
                      },
                    ),
                ] else ...[
                  if (stations.isEmpty)
                    Text(
                      'No train stations were loaded during Game Setup.',
                      style: Theme.of(context).textTheme.bodySmall,
                    )
                  else if (seeker == null)
                    Text(
                      'Set Seeker Position to see your nearest station and its name length.',
                      style: Theme.of(context).textTheme.bodySmall,
                    )
                  else if (nearestStation != null &&
                      nearestStationDist != null) ...[
                    Builder(
                      builder: (context) {
                        final len = MatchingQuestion.stationNameLength(
                          nearestStation.name,
                        );
                        final matchingCount = stations
                            .where(
                              (s) =>
                                  MatchingQuestion.stationNameLength(s.name) ==
                                  len,
                            )
                            .length;
                        final eval = visibleHider == null
                            ? null
                            : AutoAnswerEngine.evaluateMatchingStationNameLength(
                                seekerPosition: seeker,
                                hiderPosition: visibleHider,
                                stationLocations:
                                    stations.map((s) => s.location).toList(),
                                stationNames:
                                    stations.map((s) => s.name).toList(),
                              );
                        return Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.teal.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Your nearest station: ${nearestStation.name} (${GeoMath.formatMeters(nearestStationDist)})',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium
                                          ?.copyWith(
                                              fontWeight: FontWeight.w600),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'Name length: $len ${len == 1 ? 'letter' : 'letters'} (spaces & hyphens count)',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium,
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '$matchingCount of ${stations.length} stations have $len ${len == 1 ? 'letter' : 'letters'}',
                                      style:
                                          Theme.of(context).textTheme.bodySmall,
                                    ),
                                    if (eval != null) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        'Hider nearest: ${eval.hiderStationName} (${eval.hiderLength} ${eval.hiderLength == 1 ? 'letter' : 'letters'}) → ${eval.isSame ? 'YES (Same)' : 'NO (Different)'}',
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              _MapPreviewButton(onPressed: _openPreviewOnMap),
                            ],
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 8),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(
                        'I am at ${nearestStation.name} and off transit',
                      ),
                      subtitle: const Text(
                        'Only ask while at the station and off transit.',
                      ),
                      value: _confirmedOffTransitAtStation,
                      onChanged: (val) => setState(
                        () => _confirmedOffTransitAtStation = val ?? false,
                      ),
                    ),
                  ],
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
                      if (isAirport) {
                        final res = await widget.controller.autoAnswerMatching(
                          seekerPosition: seeker!,
                          landmarks: airportPoints,
                          category: MeasuringCategory.commercialAirport,
                          notes: _notesController.text,
                        );
                        if (!context.mounted) return;
                        final msg = res != null
                            ? (widget.controller.debugDisableQuestionWait
                                ? 'Commercial Airport: ${res.isSame ? 'YES (Same)' : 'NO (Different)'}'
                                : 'Commercial Airport matching question sent.')
                            : 'Commercial Airport matching question sent (waiting for Hider GPS).';
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(msg)),
                        );
                      } else {
                        final res = await widget.controller
                            .autoAnswerStationNameLengthMatching(
                          seekerPosition: seeker!,
                          stations: stations,
                          notes: _notesController.text,
                        );
                        if (!context.mounted) return;
                        final msg = res != null
                            ? (widget.controller.debugDisableQuestionWait
                                ? 'Station Name Length (${res.seekerLength}): ${res.isSame ? 'YES (Same)' : 'NO (Different)'}'
                                : 'Station Name Length question sent.')
                            : 'Station Name Length question sent (waiting for Hider GPS).';
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(msg)),
                        );
                      }
                      Navigator.of(context).pop(_SheetCloseReason.submitted);
                    },
                  )
                else
                  Text(
                    'Enable a Lobby to send & auto-evaluate Transit Matching questions.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildLandmarksBuilder(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final game = widget.controller.activeGame;
        final enabledCategories = game.enabledMatchingLandmarkCategories;
        if (enabledCategories.isNotEmpty &&
            !enabledCategories.contains(_landmarkCategory)) {
          _landmarkCategory = enabledCategories.first;
        }
        final seeker = widget.controller.draftMeasuringSeeker ??
            widget.controller.effectiveSeekerGroupLocation ??
            widget.controller.currentLocation;
        final candidatePins = _landmarkCategory == MeasuringCategory.railStation
            ? [
                for (final s in widget.controller.activeStations)
                  LandmarkPin(name: s.name, location: s.location),
              ]
            : game.landmarksForCategory(_landmarkCategory);
        final landmarks = candidatePins.map((p) => p.location).toList();
        final landmarkNames = candidatePins.map((p) => p.name).toList();
        final canSubmit = enabledCategories.isNotEmpty &&
            seeker != null &&
            landmarks.isNotEmpty;

        return Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 16,
            bottom: _sheetBottomPadding(context),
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
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints.tightFor(
                        width: 36,
                        height: 36,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: () {
                        setState(() => _inLandmarksBuilder = false);
                        _syncMatchingPreviewContext();
                      },
                      icon: const Icon(Icons.arrow_back),
                    ),
                    const SizedBox(width: 4),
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
                if (enabledCategories.isNotEmpty)
                  DropdownButtonFormField<MeasuringCategory>(
                    key: ValueKey('matching_lm_${_landmarkCategory.name}'),
                    isExpanded: true,
                    initialValue: _landmarkCategory,
                    decoration: const InputDecoration(
                      labelText: 'Landmark Category',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: [
                      for (final c in enabledCategories)
                        DropdownMenuItem(
                          value: c,
                          child: Text(
                            () {
                              final mult = widget.controller
                                  .nextQuestionCostMultiplier(
                                TrackedQuestion.landmarkMatchingCostKey(c),
                              );
                              return mult > 1 ? '${c.label} (${mult}x)' : c.label;
                            }(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (val) {
                      if (val != null) {
                        setState(() => _landmarkCategory = val);
                        _syncMatchingPreviewContext();
                      }
                    },
                  )
                else
                  Text(
                    'No landmark matching categories are enabled for this game.',
                    style: Theme.of(context).textTheme.bodySmall,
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
                    _syncMatchingPreviewContext();
                    widget.controller.setPendingSeekerReturnSheet(
                      QuestionMapPreviewType.matching,
                    );
                    widget.controller
                        .setActiveTool(MapPlacementTool.measuringSeeker);
                    Navigator.of(context).pop(_SheetCloseReason.pickOnMap);
                  },
                ),
                const SizedBox(height: 12),
                if (landmarks.isEmpty)
                  Text(
                    'No ${_landmarkCategory.label.toLowerCase()}s were loaded during Game Setup.',
                    style: Theme.of(context).textTheme.bodySmall,
                  )
                else if (seeker != null)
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
                      final nearestName = landmarkNames[nearestIdx];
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
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Seeker nearest ${_landmarkCategory.label}: $nearestName (${GeoMath.formatMeters(best)})',
                                    style:
                                        Theme.of(context).textTheme.bodyMedium,
                                  ),
                                  if (eval != null)
                                    Text(
                                      'Hider nearest: ${landmarkNames[eval.hiderNearestIndex]} → ${eval.isSame ? 'YES (Same)' : 'NO (Different)'}',
                                      style:
                                          Theme.of(context).textTheme.bodySmall,
                                    ),
                                ],
                              ),
                            ),
                            _MapPreviewButton(onPressed: _openPreviewOnMap),
                          ],
                        ),
                      );
                    },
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
                      Navigator.of(context).pop(_SheetCloseReason.submitted);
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
            bottom: _sheetBottomPadding(context),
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
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints.tightFor(
                        width: 36,
                        height: 36,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: () {
                        setState(() => _inDistrictBuilder = false);
                        _syncMatchingPreviewContext();
                      },
                      icon: const Icon(Icons.arrow_back),
                    ),
                    const SizedBox(width: 4),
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
                      _syncMatchingPreviewContext();
                    }
                  },
                  onPickOnMap: () {
                    _syncMatchingPreviewContext();
                    widget.controller.setPendingSeekerReturnSheet(
                      QuestionMapPreviewType.matching,
                    );
                    widget.controller
                        .setActiveTool(MapPlacementTool.measuringSeeker);
                    Navigator.of(context).pop(_SheetCloseReason.pickOnMap);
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
                    child: Row(
                      children: [
                        Expanded(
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
                        _MapPreviewButton(onPressed: _openPreviewOnMap),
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
                      Navigator.of(context).pop(_SheetCloseReason.submitted);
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

class _TentaclesSheet extends StatefulWidget {
  const _TentaclesSheet({required this.controller});

  final GameController controller;

  @override
  State<_TentaclesSheet> createState() => _TentaclesSheetState();
}

class _TentaclesSheetState extends State<_TentaclesSheet> {
  TentacleCategory _category = TentacleCategory.museums;
  final TextEditingController _notesController = TextEditingController();

  @override
  void initState() {
    super.initState();
    final enabled = widget.controller.activeGame.enabledTentacleCategories;
    final savedCat = widget.controller.draftPreviewTentacleCategory;
    if (savedCat != null && enabled.contains(savedCat)) {
      _category = savedCat;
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
    _notesController.dispose();
    super.dispose();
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
        final costText = widget.controller.formatQuestionCost(
          QuestionType.tentacles,
          mult,
        );

        return Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 16,
            bottom: _sheetBottomPadding(context),
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SheetHeader(
                  icon: Icons.hub,
                  title: 'Tentacles Question',
                  subtitle:
                      'Of all ${_category.label.toLowerCase()} within ${GeoMath.formatMeters(_category.radiusMeters)}, which are you closest to? ($costText)',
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
                        DropdownMenuItem(
                          value: c,
                          child: Text(
                            () {
                              final m = widget.controller
                                  .nextQuestionCostMultiplier(
                                TrackedQuestion.tentacleCostKey(c),
                              );
                              final base =
                                  '${c.label} (${GeoMath.formatMeters(c.radiusMeters)})';
                              return m > 1 ? '$base (${m}x)' : base;
                            }(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (val) {
                      if (val != null) {
                        setState(() => _category = val);
                        widget.controller.setDraftTentacleCategory(val);
                      }
                    },
                  )
                else
                  Text(
                    'No tentacle categories are enabled for this game.',
                    style: Theme.of(context).textTheme.bodySmall,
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
                    widget.controller.setDraftTentacleCategory(_category);
                    widget.controller.setPendingSeekerReturnSheet(
                      QuestionMapPreviewType.tentacles,
                    );
                    widget.controller
                        .setActiveTool(MapPlacementTool.measuringSeeker);
                    Navigator.of(context).pop(_SheetCloseReason.pickOnMap);
                  },
                ),
                const SizedBox(height: 12),
                if (allPreloaded.isEmpty)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'No ${_category.label.toLowerCase()} were loaded during Game Setup.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                      if (seeker != null)
                        _MapPreviewButton(
                          onPressed: () {
                            widget.controller
                                .setDraftTentacleCategory(_category);
                            widget.controller.startQuestionPreview(
                              QuestionMapPreviewType.tentacles,
                            );
                            Navigator.of(context)
                                .pop(_SheetCloseReason.previewOnMap);
                          },
                        ),
                    ],
                  )
                else if (seeker == null)
                  Text(
                    'Set Seeker Position to check ${_category.label.toLowerCase()} within ${GeoMath.formatMeters(_category.radiusMeters)}.',
                    style: Theme.of(context).textTheme.bodySmall,
                  )
                else if (inRange.isEmpty) ...[
                  Text(
                    'No ${_category.label.toLowerCase()} within ${GeoMath.formatMeters(_category.radiusMeters)} of Seeker position (${allPreloaded.length} loaded in region).',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: _MapPreviewButton(
                      onPressed: () {
                        widget.controller.setDraftTentacleCategory(_category);
                        widget.controller.startQuestionPreview(
                          QuestionMapPreviewType.tentacles,
                        );
                        Navigator.of(context)
                            .pop(_SheetCloseReason.previewOnMap);
                      },
                    ),
                  ),
                ] else
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.teal.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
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
                              const SizedBox(height: 2),
                              Text(
                                inRange.take(5).map((p) => p.name).join(', ') +
                                    (inRange.length > 5
                                        ? ' +${inRange.length - 5} more'
                                        : ''),
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              if (eval != null) ...[
                                const SizedBox(height: 4),
                                Text(
                                  eval.isInRange
                                      ? 'Hider: ${eval.matchedName} (${GeoMath.formatMeters(eval.hiderToMatchedMeters ?? 0)})'
                                      : 'Hider: Not in range (${GeoMath.formatMeters(eval.seekerToHiderMeters)} away)',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ],
                          ),
                        ),
                        _MapPreviewButton(
                          onPressed: () {
                            widget.controller
                                .setDraftTentacleCategory(_category);
                            widget.controller.startQuestionPreview(
                              QuestionMapPreviewType.tentacles,
                            );
                            Navigator.of(context)
                                .pop(_SheetCloseReason.previewOnMap);
                          },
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
                      Navigator.of(context).pop(_SheetCloseReason.submitted);
                    },
                  )
                else
                  Text(
                    'Enable a Lobby to send & auto-evaluate Tentacles questions.',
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

class _PhotoSheet extends StatefulWidget {
  const _PhotoSheet({required this.controller});

  final GameController controller;

  @override
  State<_PhotoSheet> createState() => _PhotoSheetState();
}

class _PhotoSheetState extends State<_PhotoSheet> {
  PhotoCategory _category = PhotoCategory.aTree;
  final TextEditingController _notesController = TextEditingController();

  @override
  void initState() {
    super.initState();
    final enabled = widget.controller.activeGame.enabledPhotoCategories;
    if (enabled.isNotEmpty && !enabled.contains(_category)) {
      _category = enabled.first;
    }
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
        final costText = widget.controller.formatQuestionCost(
          QuestionType.photo,
          mult,
        );
        final canSubmit = enabledCategories.isNotEmpty &&
            !widget.controller.isQuestionWaitActive;

        return Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 16,
            bottom: _sheetBottomPadding(context),
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SheetHeader(
                  icon: Icons.photo_camera,
                  title: 'Photo Question',
                  subtitle:
                      'Send me a photo of ${_category.label.toLowerCase()}. ($timeLimitMinutes min • $costText)',
                ),
                const SizedBox(height: 12),
                if (enabledCategories.isNotEmpty)
                  DropdownButtonFormField<PhotoCategory>(
                    key: ValueKey('photo_cat_${_category.name}'),
                    isExpanded: true,
                    initialValue: _category,
                    decoration: const InputDecoration(
                      labelText: 'Photo Prompt',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: [
                      for (final c in enabledCategories)
                        DropdownMenuItem(
                          value: c,
                          child: Text(
                            () {
                              final m = widget.controller
                                  .nextQuestionCostMultiplier(
                                TrackedQuestion.photoCostKey(c),
                              );
                              return m > 1 ? '${c.label} (${m}x)' : c.label;
                            }(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (val) {
                      if (val != null) {
                        setState(() => _category = val);
                      }
                    },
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
                              color: Colors.teal.shade800,
                            ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _category.specification,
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
                if (widget.controller.isQuestionWaitActive) ...[
                  _QuestionWaitLockBanner(
                    remainingSeconds:
                        widget.controller.questionWaitRemainingSeconds,
                  ),
                  const SizedBox(height: 10),
                ],
                FilledButton.icon(
                  onPressed: canSubmit
                      ? () async {
                          await widget.controller.addPhotoQuestion(
                            category: _category,
                            notes: _notesController.text,
                          );
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Photo question sent: ${_category.label} ($timeLimitMinutes min timer).',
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
            ),
          ),
        );
      },
    );
  }
}
