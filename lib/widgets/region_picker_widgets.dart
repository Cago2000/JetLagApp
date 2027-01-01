import 'package:material_ui/material_ui.dart';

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
