import 'package:material_ui/material_ui.dart';

import '../../models/geo_models.dart';
import '../../models/lobby_models.dart';
import '../../models/question_models.dart';
import '../../state/game_controller.dart';
import 'question_sheet_common.dart';

/// Shows the Radar question builder bottom sheet.
///
/// Clears the draft radius preview when dismissed without sending, unless the
/// user explicitly asked to pick a point on or preview the ring on the map.
Future<void> showRadarSheet(
  BuildContext context,
  GameController controller, {
  required GeoPoint fallbackCenter,
}) async {
  final reason = await showQuestionBottomSheet<SheetCloseReason>(
    context: context,
    builder: (ctx) => _RadarSheet(
      controller: controller,
      fallbackCenter: fallbackCenter,
    ),
  );
  if (reason == null) {
    controller.clearDraftRadar();
  }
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
  late final TextEditingController _notesController;

  void _syncNotesDraft() {
    widget.controller.setDraftQuestionNotes(
      QuestionType.radar,
      _notesController.text,
    );
  }

  @override
  void initState() {
    super.initState();
    _notesController = TextEditingController(
      text: widget.controller.draftQuestionNotes(QuestionType.radar),
    )..addListener(_syncNotesDraft);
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
    _notesController.removeListener(_syncNotesDraft);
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

        return QuestionSheetShell(
          children: [
            QuestionSheetHeader(
              icon: Icons.radar,
              title: 'Radar Question',
              subtitle:
                  'Are you within ${GeoMath.formatMeters(effectiveRadius)} of me?',
              costType: QuestionType.radar,
              costMultiplier: (_useCustom || effectiveRadius > 0)
                  ? widget.controller.nextQuestionCostMultiplier(
                      TrackedQuestion.radarCostKey(
                        effectiveRadius,
                        isCustom: _useCustom,
                      ),
                    )
                  : 1,
              baseDrawCount:
                  widget.controller.effectiveBaseDrawCount(QuestionType.radar),
              baseKeepCount:
                  widget.controller.effectiveBaseKeepCount(QuestionType.radar),
            ),
            const SizedBox(height: 12),
            QuestionPointSelectorRow(
              label: 'Center Point',
              point: center,
              locationLabel: formatPointLocationLabel(widget.controller, center),
              isDraftSet: hasExplicitCenter,
              isLocating: widget.controller.isLocating,
              onUseGps: () async {
                final gps = await widget.controller.fetchCurrentLocation();
                if (gps != null) {
                  widget.controller.setDraftRadarCenter(gps);
                }
              },
              onPickOnMap: () {
                widget.controller.setDraftRadarRadius(
                  _effectiveRadiusMeters,
                  isCustom: _useCustom,
                );
                widget.controller.setActiveTool(MapPlacementTool.radarCenter);
                Navigator.of(context).pop(SheetCloseReason.pickOnMap);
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
                      final mult =
                          widget.controller.nextQuestionCostMultiplier(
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
                        clearEdge: true,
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
                      return Text(mult > 1 ? 'Custom (${mult}x)' : 'Custom');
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
                          clearEdge: true,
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
                        clearEdge: true,
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: Theme.of(context)
                      .colorScheme
                      .surfaceContainerHighest
                      .withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.straighten,
                      size: 18,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Size by 2nd Point',
                            style: Theme.of(context).textTheme.labelMedium,
                          ),
                          Text(
                            widget.controller.draftRadarEdge != null
                                ? '${widget.controller.draftRadarEdge!.latitude.toStringAsFixed(4)}, ${widget.controller.draftRadarEdge!.longitude.toStringAsFixed(4)}'
                                : 'Tap map to set radius',
                            style: Theme.of(context).textTheme.bodySmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    TextButton.icon(
                      key: const Key('radar_custom_edge_tap_btn'),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(0, 34),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () {
                        widget.controller.setDraftRadarCenter(center);
                        widget.controller.setDraftRadarRadius(
                          _effectiveRadiusMeters,
                          isCustom: true,
                        );
                        widget.controller
                            .setActiveTool(MapPlacementTool.radarEdge);
                        Navigator.of(context).pop(SheetCloseReason.pickOnMap);
                      },
                      icon: const Icon(Icons.touch_app, size: 17),
                      label: const Text('Tap Map', maxLines: 1, softWrap: false),
                    ),
                  ],
                ),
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
            QuestionSendLockBanners(controller: widget.controller),
            if (widget.controller.lobby.enabled) ...[
              SendLobbyQuestionButton(
                hasHiderGps:
                    widget.controller.effectiveHiderGroupLocation != null,
                canRun: effectiveRadius > 0 &&
                    !widget.controller.isQuestionSendingLocked,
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
                          ? 'Radar: ${res.isHit ? 'INSIDE' : 'OUTSIDE'}'
                          : 'Radar question sent.')
                      : 'Radar question sent (waiting for Hider GPS).';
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
                        backgroundColor: Colors.teal.shade700,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 12,
                        ),
                      ),
                      onPressed: effectiveRadius <= 0 ||
                              widget.controller.isQuestionSendingLocked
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
                                    .pop(SheetCloseReason.submitted);
                              }
                            },
                      icon: const Icon(Icons.check_circle_outline, size: 18),
                      label: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'INSIDE',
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
                              widget.controller.isQuestionSendingLocked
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
                                    .pop(SheetCloseReason.submitted);
                              }
                            },
                      icon: const Icon(Icons.cancel_outlined, size: 18),
                      label: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'OUTSIDE',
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
          QuestionMapPreviewButton(
            label: 'Map',
            onPressed: () {
              widget.controller.setDraftRadarCenter(center);
              widget.controller.setDraftRadarRadius(
                radiusMeters,
                isCustom: _useCustom,
              );
              widget.controller
                  .startQuestionPreview(QuestionMapPreviewType.radar);
              Navigator.of(context).pop(SheetCloseReason.previewOnMap);
            },
          ),
        ],
      ),
    );
  }
}
