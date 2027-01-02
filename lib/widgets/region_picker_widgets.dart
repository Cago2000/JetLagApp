import 'package:material_ui/material_ui.dart';

import '../models/cached_region_models.dart';
import '../services/region_search_service.dart';
import '../state/game_controller.dart';
import 'ui_kit.dart';

/// Reusable multi-city/region search & quick-pick panel backed by OpenStreetMap Nominatim.
class CityRegionSearchPanel extends StatefulWidget {
  const CityRegionSearchPanel({
    super.key,
    required this.controller,
    this.onRegionChanged,
  });

  final GameController controller;
  final VoidCallback? onRegionChanged;

  @override
  State<CityRegionSearchPanel> createState() => _CityRegionSearchPanelState();
}

class _CityRegionSearchPanelState extends State<CityRegionSearchPanel> {
  final TextEditingController _searchController = TextEditingController();
  bool _hasSearched = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _runSearch([String? overrideQuery]) async {
    final q = (overrideQuery ?? _searchController.text).trim();
    if (overrideQuery != null) {
      _searchController.text = overrideQuery;
    }
    if (q.isEmpty) return;
    await widget.controller.searchRegions(q);
    if (mounted) {
      setState(() => _hasSearched = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final isSearching = widget.controller.isSearchingRegions;
        final error = widget.controller.regionSearchError;
        final results = widget.controller.regionSearchResults;
        final selectedRegions = widget.controller.activeGame.selectedRegions;
        final selectedIds = {for (final r in selectedRegions) r.id};
        final cachedCities = widget.controller.cachedRegions
            .where((c) => c.points.length >= 3)
            .toList();
        final isDark = Theme.of(context).brightness == Brightness.dark;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (selectedRegions.isNotEmpty) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Added Cities (${selectedRegions.length})',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
                  TextButton(
                    onPressed: () async {
                      await widget.controller.clearGameArea();
                      widget.onRegionChanged?.call();
                    },
                    child: Text(
                      'Clear All',
                      style: TextStyle(
                        color: isDark ? Colors.red.shade300 : Colors.red,
                      ),
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final region in selectedRegions)
                    InputChip(
                      avatar: const Icon(Icons.location_city, size: 16),
                      label: Text(region.name),
                      onDeleted: () async {
                        await widget.controller.removeSelectedRegion(region.id);
                        widget.onRegionChanged?.call();
                      },
                    ),
                ],
              ),
              const SizedBox(height: 10),
            ],
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    textInputAction: TextInputAction.search,
                    style: isDark ? const TextStyle(color: Colors.white) : null,
                    decoration: InputDecoration(
                      hintText: 'Search city or town...',
                      prefixIcon: const Icon(Icons.search),
                      filled: isDark,
                      fillColor: isDark ? JetLagPalette.navyElevated : null,
                      suffixIcon: _searchController.text.isEmpty
                          ? null
                          : IconButton(
                              onPressed: () {
                                _searchController.clear();
                                widget.controller.clearRegionSearchResults();
                                setState(() => _hasSearched = false);
                              },
                              icon: const Icon(Icons.clear),
                            ),
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) => _runSearch(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                  ),
                  onPressed: isSearching ? null : () => _runSearch(),
                  child: isSearching
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text('Find', maxLines: 1, softWrap: false),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final city in widget.controller.recentRegionSearches)
                  ActionChip(
                    label: Text(city),
                    onPressed: isSearching ? null : () => _runSearch(city),
                  ),
              ],
            ),
            if (cachedCities.isNotEmpty) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Icon(
                    Icons.offline_pin_outlined,
                    size: 16,
                    color: isDark
                        ? JetLagPalette.liveEmerald
                        : Colors.teal.shade700,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Cached Offline (${cachedCities.length})',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                  ),
                  if (cachedCities.length > 6)
                    TextButton(
                      key: const Key('browse_all_cached_cities_btn'),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(0, 28),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () => _openCachedCityPicker(
                        context,
                        cachedCities,
                      ),
                      child: Text('Browse all (${cachedCities.length})'),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final cached in cachedCities.take(6))
                    FilterChip(
                      key: Key('cached_quick_pick_${cached.id}'),
                      visualDensity: VisualDensity.compact,
                      avatar: Icon(
                        selectedIds.contains(cached.id)
                            ? Icons.check
                            : Icons.location_city,
                        size: 15,
                      ),
                      showCheckmark: false,
                      label: Text(cached.name),
                      selected: selectedIds.contains(cached.id),
                      onSelected: (_) async {
                        appHapticSelection();
                        await widget.controller.toggleCachedRegion(cached);
                        widget.onRegionChanged?.call();
                      },
                    ),
                ],
              ),
            ],
            if (error != null) ...[
              const SizedBox(height: 8),
              Text(
                error,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.error,
                  fontSize: 12,
                ),
              ),
            ],
            if (!isSearching &&
                error == null &&
                results.isEmpty &&
                _hasSearched) ...[
              const SizedBox(height: 8),
              Text(
                'No matching cities found. Search by city or town name.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
            ],
            if (results.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                'Tap to add or remove (${results.length} found)',
                style: Theme.of(context).textTheme.labelMedium,
              ),
              const SizedBox(height: 4),
              for (final place in results)
                _RegionSearchResultTile(
                  place: place,
                  isAdded: widget.controller.isRegionPlaceSelected(place),
                  onToggle: () async {
                    await widget.controller.toggleRegionPlace(place);
                    widget.onRegionChanged?.call();
                  },
                ),
            ],
          ],
        );
      },
    );
  }

  Future<void> _openCachedCityPicker(
    BuildContext context,
    List<CachedRegionData> cachedCities,
  ) {
    return showThemedBottomSheet<void>(
      context: context,
      cardColor: JetLagPalette.navyElevated,
      builder: (ctx) => _CachedCitiesPickerSheet(
        controller: widget.controller,
        cachedCities: cachedCities,
        onToggle: (cached) async {
          await widget.controller.toggleCachedRegion(cached);
          widget.onRegionChanged?.call();
        },
      ),
    );
  }
}

class _CachedCitiesPickerSheet extends StatefulWidget {
  const _CachedCitiesPickerSheet({
    required this.controller,
    required this.cachedCities,
    required this.onToggle,
  });

  final GameController controller;
  final List<CachedRegionData> cachedCities;
  final Future<void> Function(CachedRegionData cached) onToggle;

  @override
  State<_CachedCitiesPickerSheet> createState() =>
      _CachedCitiesPickerSheetState();
}

class _CachedCitiesPickerSheetState extends State<_CachedCitiesPickerSheet> {
  final TextEditingController _queryController = TextEditingController();

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isJetLag = isJetLagHudTheme(theme);
    final isDark = theme.brightness == Brightness.dark || isJetLag;
    final fg = isJetLag ? Colors.white : theme.colorScheme.onSurface;
    final subtle = isJetLag
        ? const Color(0xFFD1D5DB)
        : theme.colorScheme.onSurfaceVariant;
    final q = _queryController.text.trim().toLowerCase();

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final selectedIds = {
          for (final r in widget.controller.activeGame.selectedRegions) r.id,
        };
        final filtered = widget.cachedCities.where((c) {
          if (q.isEmpty) return true;
          return c.name.toLowerCase().contains(q) ||
              c.state.toLowerCase().contains(q) ||
              c.country.toLowerCase().contains(q);
        }).toList()
          ..sort((a, b) {
            final cCmp = a.country.toLowerCase().compareTo(
                  b.country.toLowerCase(),
                );
            if (cCmp != 0) return cCmp;
            final sCmp = a.state.toLowerCase().compareTo(b.state.toLowerCase());
            if (sCmp != 0) return sCmp;
            return a.name.toLowerCase().compareTo(b.name.toLowerCase());
          });

        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.72,
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SheetDragHandle(),
                Row(
                  children: [
                    Icon(
                      Icons.offline_pin_outlined,
                      color: isJetLag
                          ? JetLagPalette.liveEmerald
                          : Colors.teal.shade700,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Cached Offline Cities',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: fg,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Done'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _queryController,
                  style: isDark ? const TextStyle(color: Colors.white) : null,
                  decoration: InputDecoration(
                    hintText: 'Filter by city, state, or country...',
                    prefixIcon: const Icon(Icons.search, size: 19),
                    filled: isDark,
                    fillColor: isDark ? JetLagPalette.navy : null,
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: filtered.length,
                    itemBuilder: (_, i) {
                      final c = filtered[i];
                      final isSelected = selectedIds.contains(c.id);
                      final pathParts = [
                        if (c.country.trim().isNotEmpty) c.country.trim(),
                        if (c.state.trim().isNotEmpty) c.state.trim(),
                      ];
                      final statsParts = [
                        if (c.stations.isNotEmpty)
                          '${c.stations.length} stations',
                        if (c.districts.isNotEmpty)
                          '${c.districts.length} districts',
                        if (c.landmarkCount > 0) '${c.landmarkCount} landmarks',
                      ];
                      final subtitle = [
                        if (pathParts.isNotEmpty) pathParts.join(' / '),
                        if (statsParts.isNotEmpty) statsParts.join(' • '),
                      ].join(' — ');
                      return CheckboxListTile(
                        dense: true,
                        value: isSelected,
                        title: Text(
                          c.name,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: fg,
                          ),
                        ),
                        subtitle: subtitle.isEmpty
                            ? null
                            : Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: subtle, fontSize: 12),
                              ),
                        onChanged: (_) => widget.onToggle(c),
                      );
                    },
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

class _RegionSearchResultTile extends StatelessWidget {
  const _RegionSearchResultTile({
    required this.place,
    required this.isAdded,
    required this.onToggle,
  });

  final RegionPlace place;
  final bool isAdded;
  final VoidCallback onToggle;

  IconData _iconForPlace(RegionPlace place) => Icons.location_city;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Card(
      color: isAdded
          ? (isDark
              ? JetLagPalette.lightBlueTag
              : Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.45))
          : (isDark ? JetLagPalette.navyElevated : null),
      margin: const EdgeInsets.only(bottom: 6),
      child: ListTile(
        dense: true,
        leading: Icon(
          _iconForPlace(place),
          color: place.hasExactPolygon
              ? (Theme.of(context).brightness == Brightness.dark
                  ? Colors.teal.shade300
                  : Colors.teal.shade700)
              : (Theme.of(context).brightness == Brightness.dark
                  ? Colors.amber.shade300
                  : Colors.amber.shade800),
        ),
        title: Text(
          place.name,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          '${place.placeType} • ${place.hasExactPolygon ? 'Boundary' : 'Box'} • ${place.displayName}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: isAdded
            ? Chip(
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                avatar: const Icon(Icons.check, size: 15),
                label: const Text(
                  'Added',
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(fontSize: 11),
                ),
                backgroundColor:
                    Colors.teal.withValues(alpha: isDark ? 0.30 : 0.16),
              )
            : const Icon(Icons.add_circle_outline),
        onTap: onToggle,
      ),
    );
  }
}
