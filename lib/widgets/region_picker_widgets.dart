import 'package:material_ui/material_ui.dart';

import '../services/region_search_service.dart';
import '../state/game_controller.dart';

/// Opens a bottom sheet to search and add one or more cities/regions to the play area.
Future<void> showCityRegionPickerSheet(
  BuildContext context,
  GameController controller, {
  VoidCallback? onDone,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => ListenableBuilder(
      listenable: controller,
      builder: (ctx, _) {
        final count = controller.activeGame.selectedRegions.length;
        return Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 16,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const CircleAvatar(child: Icon(Icons.location_city)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              'Pick Cities or Regions',
                              maxLines: 1,
                              style: Theme.of(ctx).textTheme.titleLarge,
                            ),
                          ),
                          Text(
                            'Add one or multiple city boundaries to your play region',
                            style: Theme.of(ctx).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                      ),
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        onDone?.call();
                      },
                      child: Text(
                        count > 0 ? 'Done ($count)' : 'Close',
                        maxLines: 1,
                        softWrap: false,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                CityRegionSearchPanel(controller: controller),
              ],
            ),
          ),
        );
      },
    ),
  );
}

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
  static const List<String> _quickCities = [
    'Zürich',
    'Bern',
    'Basel',
    'Geneva',
    'Winterthur',
    'Berlin',
    'London',
    'Tokyo',
  ];

  final TextEditingController _searchController = TextEditingController();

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

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (selectedRegions.isNotEmpty) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Added Cities / Regions (${selectedRegions.length})',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
                  TextButton(
                    onPressed: () async {
                      await widget.controller.clearGameArea();
                      widget.onRegionChanged?.call();
                    },
                    child: const Text(
                      'Clear All',
                      style: TextStyle(color: Colors.red),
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
                    decoration: InputDecoration(
                      hintText: 'Search city, town, canton, or state...',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: _searchController.text.isEmpty
                          ? null
                          : IconButton(
                              onPressed: () {
                                _searchController.clear();
                                widget.controller.clearRegionSearchResults();
                                setState(() {});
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
                for (final city in _quickCities)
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

  @override
  Widget build(BuildContext context) {
    return Card(
      color: isAdded
          ? Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.45)
          : null,
      margin: const EdgeInsets.only(bottom: 6),
      child: ListTile(
        dense: true,
        leading: Icon(
          place.hasExactPolygon
              ? Icons.pentagon_outlined
              : Icons.crop_square,
          color: place.hasExactPolygon
              ? Colors.teal.shade700
              : Colors.amber.shade800,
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
                backgroundColor: Colors.teal.withValues(alpha: 0.16),
              )
            : const Icon(Icons.add_circle_outline),
        onTap: onToggle,
      ),
    );
  }
}
