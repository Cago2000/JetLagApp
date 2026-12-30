import 'package:material_ui/material_ui.dart';

import '../../models/geo_models.dart';
import '../../models/lobby_models.dart';
import '../../models/question_models.dart';
import '../../state/game_controller.dart';
import 'question_sheet_common.dart';

enum MatchingCategoryGroup {
  transit(
    'Transit',
    Icons.train,
    'Compare nearest commercial airport or station name length.',
  ),
  administrative(
    'District & City',
    Icons.account_balance,
    'Is your district or city the same as mine?',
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
  commercialAirport('Commercial Airport'),
  stationNameLength('Station Name Length');

  const TransitMatchingOption(this.label);
  final String label;
}

enum AdminMatchingOption {
  district('District'),
  city('City');

  const AdminMatchingOption(this.label);
  final String label;
}

/// Shows the Matching question category selector bottom sheet.
Future<void> showMatchingSheet(
  BuildContext context,
  GameController controller,
) async {
  final reason = await showQuestionBottomSheet<SheetCloseReason>(
    context: context,
    builder: (ctx) => _MatchingSheet(controller: controller),
  );
  if (reason == null) {
    controller.clearDraftMatching();
  }
}

class _MatchingSheet extends StatefulWidget {
  const _MatchingSheet({required this.controller});

  final GameController controller;

  @override
  State<_MatchingSheet> createState() => _MatchingSheetState();
}

class _MatchingSheetState extends State<_MatchingSheet> {
  bool _inTransitBuilder = false;
  bool _inLandmarksBuilder = false;
  bool _inAdminBuilder = false;
  AdminMatchingOption _adminOption = AdminMatchingOption.district;
  TransitMatchingOption _transitOption = TransitMatchingOption.commercialAirport;
  bool _confirmedOffTransitAtStation = false;
  MeasuringCategory _landmarkCategory = MeasuringCategory.hospital;
  late final TextEditingController _notesController;

  void _syncNotesDraft() {
    widget.controller.setDraftQuestionNotes(
      QuestionType.matching,
      _notesController.text,
    );
  }

  @override
  void initState() {
    super.initState();
    _notesController = TextEditingController(
      text: widget.controller.draftQuestionNotes(QuestionType.matching),
    )..addListener(_syncNotesDraft);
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
          _inAdminBuilder = true;
          _adminOption = AdminMatchingOption.district;
        case MatchingPreviewMode.city:
          _inAdminBuilder = true;
          _adminOption = AdminMatchingOption.city;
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
    if (_inAdminBuilder) {
      final seeker = widget.controller.draftMeasuringSeeker ??
          widget.controller.effectiveSeekerGroupLocation ??
          widget.controller.currentLocation;
      if (_adminOption == AdminMatchingOption.city) {
        final city =
            seeker == null ? null : widget.controller.findCityForPoint(seeker);
        widget.controller.setDraftMatchingContext(
          mode: MatchingPreviewMode.city,
          city: city,
        );
      } else {
        final district = seeker == null
            ? null
            : widget.controller.findDistrictForPoint(seeker);
        widget.controller.setDraftMatchingContext(
          mode: MatchingPreviewMode.district,
          district: district,
        );
      }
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
    Navigator.of(context).pop(SheetCloseReason.previewOnMap);
  }

  Widget _buildPreviewSummaryCard(List<Widget> children) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.teal.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ...children,
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: QuestionMapPreviewButton(onPressed: _openPreviewOnMap),
            ),
          ],
        ),
      );

  @override
  void dispose() {
    _notesController.removeListener(_syncNotesDraft);
    _notesController.dispose();
    super.dispose();
  }

  Widget _buildSubBuilderHeader({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onBack,
    QuestionType? costType,
    int costMultiplier = 1,
  }) {
    return Row(
      children: [
        IconButton(
          tooltip: 'Back to Categories',
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints.tightFor(width: 36, height: 36),
          padding: EdgeInsets.zero,
          onPressed: onBack,
          icon: const Icon(Icons.arrow_back),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: QuestionSheetHeader(
            icon: icon,
            title: title,
            subtitle: subtitle,
            costType: costType,
            costMultiplier: costMultiplier,
            baseDrawCount: costType != null
                ? widget.controller.effectiveBaseDrawCount(costType)
                : null,
            baseKeepCount: costType != null
                ? widget.controller.effectiveBaseKeepCount(costType)
                : null,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_inTransitBuilder) return _buildTransitBuilder(context);
    if (_inLandmarksBuilder) return _buildLandmarksBuilder(context);
    if (_inAdminBuilder) {
      return _buildAdministrativeBoundaryBuilder(context);
    }
    return _buildCategorySelector(context);
  }

  Widget _buildCategorySelector(BuildContext context) {
    final theme = Theme.of(context);
    final game = widget.controller.activeGame;
    final enabledGroups = [
      if (game.hasCommercialAirportMatchingData ||
          game.hasStationNameLengthMatchingData)
        MatchingCategoryGroup.transit,
      if (game.hasDistrictMatchingData || game.hasCityMatchingData)
        MatchingCategoryGroup.administrative,
      if (game.availableMatchingLandmarkCategories.isNotEmpty)
        MatchingCategoryGroup.landmarks,
    ];
    return QuestionSheetShell(
      children: [
        QuestionSheetHeader(
          icon: Icons.compare_arrows,
          title: 'Matching Question',
          subtitle: 'Is your nearest feature the same as mine?',
          costType: QuestionType.matching,
          baseDrawCount:
              widget.controller.effectiveBaseDrawCount(QuestionType.matching),
          baseKeepCount:
              widget.controller.effectiveBaseKeepCount(QuestionType.matching),
        ),
        const SizedBox(height: 12),
        if (enabledGroups.isEmpty)
          Text(
            'No matching categories have loaded data for this game.',
            style: theme.textTheme.bodySmall,
          )
        else ...[
          Text('Select Category', style: theme.textTheme.labelLarge),
          const SizedBox(height: 8),
        ],
        for (final group in enabledGroups)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(
                color: theme.colorScheme.outlineVariant,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () {
                if (group == MatchingCategoryGroup.landmarks) {
                  final enabledLandmarks =
                      game.availableMatchingLandmarkCategories;
                  if (enabledLandmarks.isNotEmpty &&
                      !enabledLandmarks.contains(_landmarkCategory)) {
                    _landmarkCategory = enabledLandmarks.first;
                  }
                } else if (group == MatchingCategoryGroup.transit) {
                  final enabledTransit = [
                    if (game.hasCommercialAirportMatchingData)
                      TransitMatchingOption.commercialAirport,
                    if (game.hasStationNameLengthMatchingData)
                      TransitMatchingOption.stationNameLength,
                  ];
                  if (enabledTransit.isNotEmpty &&
                      !enabledTransit.contains(_transitOption)) {
                    _transitOption = enabledTransit.first;
                  }
                  _confirmedOffTransitAtStation = false;
                } else if (group == MatchingCategoryGroup.administrative) {
                  final enabledAdmin = [
                    if (game.hasDistrictMatchingData)
                      AdminMatchingOption.district,
                    if (game.hasCityMatchingData) AdminMatchingOption.city,
                  ];
                  if (enabledAdmin.isNotEmpty &&
                      !enabledAdmin.contains(_adminOption)) {
                    _adminOption = enabledAdmin.first;
                  }
                }
                setState(() {
                  if (group == MatchingCategoryGroup.transit) {
                    _inTransitBuilder = true;
                  } else if (group == MatchingCategoryGroup.landmarks) {
                    _inLandmarksBuilder = true;
                  } else if (group == MatchingCategoryGroup.administrative) {
                    _inAdminBuilder = true;
                  }
                });
                _syncMatchingPreviewContext();
              },
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: () {
                  final (icon, label, description) =
                      group == MatchingCategoryGroup.administrative
                          ? (game.hasDistrictMatchingData &&
                                  game.hasCityMatchingData)
                              ? (
                                  Icons.account_balance,
                                  'District & City',
                                  'Is your district or city the same as mine?',
                                )
                              : game.hasCityMatchingData
                                  ? (
                                      Icons.location_city,
                                      'City',
                                      'Is your city the same as mine?',
                                    )
                                  : (
                                      Icons.account_balance,
                                      'District',
                                      'Is your district the same as mine?',
                                    )
                          : (group.icon, group.label, group.description);
                  return Row(
                    children: [
                      Icon(
                        icon,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              label,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(description, style: theme.textTheme.bodySmall),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right),
                    ],
                  );
                }(),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildTransitBuilder(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final game = widget.controller.activeGame;
        final enabledOptions = [
          if (game.hasCommercialAirportMatchingData)
            TransitMatchingOption.commercialAirport,
          if (game.hasStationNameLengthMatchingData)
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

        return QuestionSheetShell(
          children: [
            _buildSubBuilderHeader(
              icon: Icons.train,
              title: 'Matching: Transit',
              subtitle: isAirport
                  ? 'Is your nearest commercial airport the same as mine?'
                  : 'Does your nearest station have the same name length as mine?',
              costType: QuestionType.matching,
              costMultiplier: mult,
              onBack: () {
                setState(() => _inTransitBuilder = false);
                _syncMatchingPreviewContext();
              },
            ),
            const SizedBox(height: 12),
            if (enabledOptions.isNotEmpty)
              QuestionOptionPickerField<TransitMatchingOption>(
                key: ValueKey('matching_transit_${_transitOption.name}'),
                labelText: 'Transit Category',
                sheetTitle: 'Select Transit Category',
                sheetIcon: Icons.train,
                value: _transitOption,
                items: enabledOptions,
                displayLabel: () {
                  final optKey =
                      _transitOption == TransitMatchingOption.commercialAirport
                          ? TrackedQuestion.landmarkMatchingCostKey(
                              MeasuringCategory.commercialAirport,
                            )
                          : TrackedQuestion.stationNameLengthMatchingCostKey();
                  final optMult =
                      widget.controller.nextQuestionCostMultiplier(optKey);
                  return optMult > 1
                      ? '${_transitOption.label} (${optMult}x)'
                      : _transitOption.label;
                }(),
                itemLabelBuilder: (opt) {
                  final optKey =
                      opt == TransitMatchingOption.commercialAirport
                          ? TrackedQuestion.landmarkMatchingCostKey(
                              MeasuringCategory.commercialAirport,
                            )
                          : TrackedQuestion.stationNameLengthMatchingCostKey();
                  final optMult =
                      widget.controller.nextQuestionCostMultiplier(optKey);
                  return optMult > 1 ? '${opt.label} (${optMult}x)' : opt.label;
                },
                onSelected: (val) {
                  setState(() {
                    _transitOption = val;
                    _confirmedOffTransitAtStation = false;
                  });
                  _syncMatchingPreviewContext();
                },
              )
            else
              Text(
                'No transit matching categories are enabled for this game.',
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
                _syncMatchingPreviewContext();
                widget.controller.setPendingSeekerReturnSheet(
                  QuestionMapPreviewType.matching,
                );
                widget.controller
                    .setActiveTool(MapPlacementTool.measuringSeeker);
                Navigator.of(context).pop(SheetCloseReason.pickOnMap);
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
                    final nearest = findNearestPointIndex(seeker, airportPoints);
                    final nearestName = airportNames[nearest.index];
                    final eval = visibleHider == null
                        ? null
                        : AutoAnswerEngine.evaluateMatchingLandmark(
                            seekerPosition: seeker,
                            hiderPosition: visibleHider,
                            landmarks: airportPoints,
                          );
                    return _buildPreviewSummaryCard([
                      Text(
                        'Seeker nearest Commercial Airport: $nearestName (${GeoMath.formatMeters(nearest.distanceMeters)})',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      if (eval != null)
                        Text(
                          'Hider nearest: ${airportNames[eval.hiderNearestIndex]} → ${eval.isSame ? 'SAME' : 'DIFFERENT'}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                    ]);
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
                    final matchingStations = stations
                        .where(
                          (s) =>
                              MatchingQuestion.stationNameLength(s.name) == len,
                        )
                        .toList()
                      ..sort(
                        (a, b) => GeoMath.haversineMeters(seeker, a.location)
                            .compareTo(
                          GeoMath.haversineMeters(seeker, b.location),
                        ),
                      );
                    final matchingCount = matchingStations.length;
                    final eval = visibleHider == null
                        ? null
                        : AutoAnswerEngine.evaluateMatchingStationNameLength(
                            seekerPosition: seeker,
                            hiderPosition: visibleHider,
                            stationLocations:
                                stations.map((s) => s.location).toList(),
                            stationNames: stations.map((s) => s.name).toList(),
                          );
                    return _buildPreviewSummaryCard([
                      Text(
                        'Nearest Station: ${nearestStation.name} (${GeoMath.formatMeters(nearestStationDist)})',
                        style: Theme.of(context)
                            .textTheme
                            .bodyMedium
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Name length: $len',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$matchingCount/${stations.length} stations with $len ${len == 1 ? 'letter' : 'letters'}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      if (matchingStations.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        QuestionDistanceChipList(
                          items: [
                            for (final s in matchingStations)
                              (
                                name: s.name,
                                distanceMeters: GeoMath.haversineMeters(
                                  seeker,
                                  s.location,
                                ),
                              ),
                          ],
                        ),
                      ],
                      if (eval != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          'Hider nearest: ${eval.hiderStationName} (${eval.hiderLength} ${eval.hiderLength == 1 ? 'letter' : 'letters'}) → ${eval.isSame ? 'SAME' : 'DIFFERENT'}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ]);
                  },
                ),
                const SizedBox(height: 8),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text('I am at ${nearestStation.name} and off transit'),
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
            QuestionSendLockBanners(controller: widget.controller),
            if (widget.controller.lobby.enabled)
              SendLobbyQuestionButton(
                hasHiderGps:
                    widget.controller.effectiveHiderGroupLocation != null,
                canRun: canSubmit && !widget.controller.isQuestionSendingLocked,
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
                            ? 'Commercial Airport: ${res.isSame ? 'SAME' : 'DIFFERENT'}'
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
                            ? 'Station Name Length (${res.seekerLength}): ${res.isSame ? 'SAME' : 'DIFFERENT'}'
                            : 'Station Name Length question sent.')
                        : 'Station Name Length question sent (waiting for Hider GPS).';
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(msg)),
                    );
                  }
                  Navigator.of(context).pop(SheetCloseReason.submitted);
                },
              )
            else
              Text(
                'Enable a Lobby to send & auto-evaluate Transit Matching questions.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
        );
      },
    );
  }

  Widget _buildLandmarksBuilder(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final game = widget.controller.activeGame;
        final enabledCategories = game.availableMatchingLandmarkCategories;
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

        return QuestionSheetShell(
          children: [
            _buildSubBuilderHeader(
              icon: Icons.place,
              title: 'Matching: Landmarks',
              subtitle: 'Is your nearest landmark the same as mine?',
              costType: QuestionType.matching,
              costMultiplier: widget.controller.nextQuestionCostMultiplier(
                TrackedQuestion.landmarkMatchingCostKey(_landmarkCategory),
              ),
              onBack: () {
                setState(() => _inLandmarksBuilder = false);
                _syncMatchingPreviewContext();
              },
            ),
            const SizedBox(height: 12),
            if (enabledCategories.isNotEmpty)
              QuestionOptionPickerField<MeasuringCategory>(
                key: ValueKey('matching_lm_${_landmarkCategory.name}'),
                labelText: 'Landmark Category',
                sheetTitle: 'Select Landmark Category',
                sheetIcon: Icons.place,
                value: _landmarkCategory,
                items: enabledCategories,
                displayLabel: () {
                  final mult = widget.controller.nextQuestionCostMultiplier(
                    TrackedQuestion.landmarkMatchingCostKey(_landmarkCategory),
                  );
                  return mult > 1
                      ? '${_landmarkCategory.label} (${mult}x)'
                      : _landmarkCategory.label;
                }(),
                itemLabelBuilder: (c) {
                  final mult = widget.controller.nextQuestionCostMultiplier(
                    TrackedQuestion.landmarkMatchingCostKey(c),
                  );
                  return mult > 1 ? '${c.label} (${mult}x)' : c.label;
                },
                onSelected: (val) {
                  setState(() => _landmarkCategory = val);
                  _syncMatchingPreviewContext();
                },
              )
            else
              Text(
                'No landmark matching categories are enabled for this game.',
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
                _syncMatchingPreviewContext();
                widget.controller.setPendingSeekerReturnSheet(
                  QuestionMapPreviewType.matching,
                );
                widget.controller
                    .setActiveTool(MapPlacementTool.measuringSeeker);
                Navigator.of(context).pop(SheetCloseReason.pickOnMap);
              },
            ),
            const SizedBox(height: 12),
            if (landmarks.isEmpty)
              Text(
                (_landmarkCategory != MeasuringCategory.railStation &&
                        widget.controller
                            .isLandmarkCategoryLoadedForRegion(_landmarkCategory))
                    ? 'No ${_landmarkCategory.label.toLowerCase()}s available in this region.'
                    : 'No ${_landmarkCategory.label.toLowerCase()}s were loaded during Game Setup.',
                style: Theme.of(context).textTheme.bodySmall,
              )
            else if (seeker != null)
              Builder(
                builder: (context) {
                  final nearest = findNearestPointIndex(seeker, landmarks);
                  final nearestName = landmarkNames[nearest.index];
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
                  return _buildPreviewSummaryCard([
                    Text(
                      'Seeker nearest ${_landmarkCategory.label}: $nearestName (${GeoMath.formatMeters(nearest.distanceMeters)})',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    if (eval != null)
                      Text(
                        'Hider nearest: ${landmarkNames[eval.hiderNearestIndex]} → ${eval.isSame ? 'SAME' : 'DIFFERENT'}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                  ]);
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
            QuestionSendLockBanners(controller: widget.controller),
            if (widget.controller.lobby.enabled)
              SendLobbyQuestionButton(
                hasHiderGps:
                    widget.controller.effectiveHiderGroupLocation != null,
                canRun: canSubmit && !widget.controller.isQuestionSendingLocked,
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
                          ? 'Matching: ${res.isSame ? 'SAME' : 'DIFFERENT'}'
                          : 'Matching question sent.')
                      : 'Matching question sent (waiting for Hider GPS).';
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(msg)),
                  );
                  Navigator.of(context).pop(SheetCloseReason.submitted);
                },
              )
            else
              Text(
                'Enable a Lobby to send & auto-evaluate Matching questions.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
        );
      },
    );
  }

  Widget _buildAdministrativeBoundaryBuilder(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final game = widget.controller.activeGame;
        final enabledOptions = [
          if (game.hasDistrictMatchingData) AdminMatchingOption.district,
          if (game.hasCityMatchingData) AdminMatchingOption.city,
        ];
        if (enabledOptions.isNotEmpty &&
            !enabledOptions.contains(_adminOption)) {
          _adminOption = enabledOptions.first;
        }
        final isCity = _adminOption == AdminMatchingOption.city;
        final nounLower = isCity ? 'city' : 'district';
        final nounTitle = isCity ? 'City' : 'District';
        final seeker = widget.controller.draftMeasuringSeeker ??
            widget.controller.effectiveSeekerGroupLocation ??
            widget.controller.currentLocation;
        final boundaries = isCity
            ? game.effectiveCitiesForMatching
            : game.districts;
        final selectedBoundary = seeker == null
            ? null
            : (isCity
                ? widget.controller.findCityForPoint(seeker)
                : widget.controller.findDistrictForPoint(seeker));
        final visibleHider = widget.controller.shouldShowHiderGroupPinOnMap
            ? widget.controller.effectiveHiderGroupLocation
            : null;
        final eval = (seeker != null &&
                selectedBoundary != null &&
                visibleHider != null)
            ? AutoAnswerEngine.evaluateMatchingDistrict(
                seekerPosition: seeker,
                hiderPosition: visibleHider,
                districts: boundaries,
                overrideSeekerDistrict: selectedBoundary,
              )
            : null;
        final canSubmit =
            enabledOptions.isNotEmpty && seeker != null && selectedBoundary != null;

        return QuestionSheetShell(
          children: [
            _buildSubBuilderHeader(
              icon: isCity ? Icons.location_city : Icons.account_balance,
              title: 'Matching: $nounTitle',
              subtitle: 'Is your $nounLower the same as mine?',
              costType: QuestionType.matching,
              costMultiplier: widget.controller.nextQuestionCostMultiplier(
                isCity
                    ? TrackedQuestion.cityMatchingCostKey()
                    : TrackedQuestion.districtMatchingCostKey(),
              ),
              onBack: () {
                setState(() => _inAdminBuilder = false);
                _syncMatchingPreviewContext();
              },
            ),
            const SizedBox(height: 12),
            if (enabledOptions.length > 1) ...[
              QuestionOptionPickerField<AdminMatchingOption>(
                key: ValueKey('matching_admin_${_adminOption.name}'),
                labelText: 'Division Type',
                sheetTitle: 'Select Division Type',
                sheetIcon: Icons.account_balance,
                value: _adminOption,
                items: enabledOptions,
                displayLabel: () {
                  final optKey = _adminOption == AdminMatchingOption.city
                      ? TrackedQuestion.cityMatchingCostKey()
                      : TrackedQuestion.districtMatchingCostKey();
                  final optMult =
                      widget.controller.nextQuestionCostMultiplier(optKey);
                  return optMult > 1
                      ? '${_adminOption.label} (${optMult}x)'
                      : _adminOption.label;
                }(),
                itemLabelBuilder: (opt) {
                  final optKey = opt == AdminMatchingOption.city
                      ? TrackedQuestion.cityMatchingCostKey()
                      : TrackedQuestion.districtMatchingCostKey();
                  final optMult =
                      widget.controller.nextQuestionCostMultiplier(optKey);
                  return optMult > 1 ? '${opt.label} (${optMult}x)' : opt.label;
                },
                onSelected: (val) {
                  setState(() => _adminOption = val);
                  _syncMatchingPreviewContext();
                },
              ),
              const SizedBox(height: 12),
            ],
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
                Navigator.of(context).pop(SheetCloseReason.pickOnMap);
              },
            ),
            const SizedBox(height: 12),
            if (boundaries.isEmpty) ...[
              Text(
                widget.controller.isFetchingDistricts
                    ? 'Loading ${nounLower}s from Game Setup...'
                    : 'No ${nounLower}s were loaded during Game Setup.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ] else if (selectedBoundary == null && seeker != null) ...[
              Text(
                'Seeker position is not inside any loaded $nounLower.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            if (selectedBoundary != null) ...[
              const SizedBox(height: 10),
              _buildPreviewSummaryCard([
                Text(
                  'Seeker $nounLower: ${selectedBoundary.name}',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                if (eval != null)
                  Text(
                    'Hider $nounLower: ${eval.hiderDistrict?.name ?? 'Outside'} → ${eval.isSame ? 'SAME' : 'DIFFERENT'}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ]),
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
            if (widget.controller.lobby.enabled)
              SendLobbyQuestionButton(
                hasHiderGps:
                    widget.controller.effectiveHiderGroupLocation != null,
                canRun: canSubmit && !widget.controller.isQuestionSendingLocked,
                onSendQuestion: () async {
                  final res = isCity
                      ? await widget.controller.autoAnswerCityMatching(
                          seekerPosition: seeker!,
                          city: selectedBoundary,
                          notes: _notesController.text,
                        )
                      : await widget.controller.autoAnswerDistrictMatching(
                          seekerPosition: seeker!,
                          district: selectedBoundary,
                          notes: _notesController.text,
                        );
                  if (!context.mounted) return;
                  final msg = res != null
                      ? (widget.controller.debugDisableQuestionWait
                          ? '$nounTitle: ${res.isSame ? 'SAME' : 'DIFFERENT'}'
                          : '$nounTitle matching question sent.')
                      : '$nounTitle matching question sent (waiting for Hider GPS).';
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(msg)),
                  );
                  Navigator.of(context).pop(SheetCloseReason.submitted);
                },
              )
            else
              Text(
                'Enable a Lobby to send & auto-evaluate $nounTitle Matching questions.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
        );
      },
    );
  }
}
