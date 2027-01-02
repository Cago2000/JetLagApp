import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/question_models.dart';
import '../state/game_controller.dart';
import 'ui_kit.dart';

enum _GuideCategory {
  all('All'),
  phases('Phases'),
  questions('Questions'),
  deck('Hider Deck'),
  endgame('Endgame'),
  tools('Map Tools');

  const _GuideCategory(this.label);
  final String label;
}

class _GuideItem {
  const _GuideItem({
    required this.category,
    required this.icon,
    required this.accent,
    required this.title,
    required this.summary,
    required this.bullets,
    this.badge,
  });

  final _GuideCategory category;
  final IconData icon;
  final Color accent;
  final String title;
  final String summary;
  final List<String> bullets;
  final String? badge;

  bool matchesQuery(String q) {
    if (q.isEmpty) return true;
    final lower = q.toLowerCase();
    if (title.toLowerCase().contains(lower)) return true;
    if (summary.toLowerCase().contains(lower)) return true;
    if (badge != null && badge!.toLowerCase().contains(lower)) return true;
    return bullets.any((b) => b.toLowerCase().contains(lower));
  }
}

/// Opens the searchable interactive Rules & Strategy Guide screen.
Future<void> openGameRulesGuideScreen(
  BuildContext context, {
  GameController? controller,
}) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => GameRulesGuideScreen(controller: controller),
    ),
  );
}

/// Searchable in-app quick reference covering Jet Lag: Hide & Seek rules,
/// question mechanics, Hider Deck cards, Endgame, and map tools.
class GameRulesGuideScreen extends StatefulWidget {
  const GameRulesGuideScreen({
    super.key,
    this.controller,
  });

  final GameController? controller;

  @override
  State<GameRulesGuideScreen> createState() => _GameRulesGuideScreenState();
}

class _GameRulesGuideScreenState extends State<GameRulesGuideScreen> {
  final TextEditingController _searchController = TextEditingController();
  _GuideCategory _selectedCategory = _GuideCategory.all;
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String _costBadge(QuestionType type) {
    final c = widget.controller;
    final draw = c != null ? c.effectiveBaseDrawCount(type) : type.baseDrawCount;
    final keep = c != null ? c.effectiveBaseKeepCount(type) : type.baseKeepCount;
    return 'Draw $draw, Keep $keep';
  }

  List<_GuideItem> _buildItems() {
    final photoMins =
        widget.controller?.activeGame.effectivePhotoTimeLimitMinutes ?? 10;
    return [
      const _GuideItem(
        category: _GuideCategory.phases,
        icon: Icons.timeline_rounded,
        accent: JetLagPalette.railCyan,
        title: 'Round Flow & Phases',
        summary: 'How each round progresses from setup to the podium.',
        bullets: [
          '1. Setup & Lobby: Host picks cities, scale/hiding time, and loads transit stations & landmarks.',
          '2. Hiding Period: Hiders ride public transit to reach their hiding area while the countdown runs. Seekers can inspect the map and preview questions, but cannot send yet.',
          '3. Hiding Zone Selection: Lead Hider locks in a train station as their Hiding Zone before Seeking begins.',
          '4. Active Seeking: Seekers ask questions to eliminate territory and stations until they find the Hiders.',
          '5. End Round & Rotation: Add Hider Time Bonus minutes, swap teams automatically, and compare final times on the Podium.',
        ],
      ),
      _GuideItem(
        category: _GuideCategory.questions,
        icon: Icons.radar,
        accent: JetLagPalette.activeOrange,
        title: 'Radar Questions',
        badge: _costBadge(QuestionType.radar),
        summary: 'Check whether the Hider is inside or outside a circle around you.',
        bullets: [
          'Pick a metric preset radius (400 m up to 160 km) or define a Custom radius by typing a value or tapping a 2nd map point.',
          'INSIDE eliminates everything outside the circle; OUTSIDE eliminates the area inside.',
          'Great for broad early cuts or confirming a dense city cluster.',
        ],
      ),
      _GuideItem(
        category: _GuideCategory.questions,
        icon: Icons.thermostat,
        accent: Colors.deepOrange,
        title: 'Thermometer Questions',
        badge: _costBadge(QuestionType.thermometer),
        summary: 'Travel a minimum distance from Point A to Point B to split the map in half.',
        bullets: [
          'Lock Point A via GPS and close the sheet to follow your live distance-traveled HUD banner while riding a train or walking.',
          'HOTTER means the Hider is closer to Point B; COLDER means closer to Point A (dividing the map along the perpendicular bisector).',
          'Tap Finish on the live progress banner once you cross the target distance to auto-fill Point B.',
        ],
      ),
      _GuideItem(
        category: _GuideCategory.questions,
        icon: Icons.straighten,
        accent: Colors.teal,
        title: 'Measuring Questions',
        badge: _costBadge(QuestionType.measuring),
        summary: 'Compare your distance to a landmark type (or sea level) against the Hider.',
        bullets: [
          'Categories include Parks, Libraries, Hospitals, Museums, Cinemas, Train Stations, Water, Borders, and Sea Level elevation.',
          'CLOSER means the Hider is nearer to their closest matching landmark than you are to yours; FURTHER means the opposite.',
          'Use the Map Preview button before sending to see exactly which regions would be eliminated.',
        ],
      ),
      _GuideItem(
        category: _GuideCategory.questions,
        icon: Icons.compare_arrows,
        accent: Colors.indigo,
        title: 'Matching Questions',
        badge: _costBadge(QuestionType.matching),
        summary: 'Ask if you and the Hider share the same nearest landmark, city, district, or station name length.',
        bullets: [
          'SAME keeps only the matching zone (or Voronoi cell of your nearest landmark); DIFFERENT eliminates it.',
          'Station Name Length matches on the exact character length of the nearest station name.',
          'Check the Question Deck checklist to see which Matching categories are still fresh.',
        ],
      ),
      _GuideItem(
        category: _GuideCategory.questions,
        icon: Icons.hub,
        accent: Colors.purple,
        title: 'Tentacles Questions',
        badge: _costBadge(QuestionType.tentacles),
        summary: 'Identify which landmark within a radius is closest to the Hider.',
        bullets: [
          'Only landmarks inside the Tentacles radius around you are considered.',
          'If the Hider is inside the circle, the answer reveals which specific landmark is closest to them; otherwise it answers Out of Range.',
        ],
      ),
      _GuideItem(
        category: _GuideCategory.questions,
        icon: Icons.photo_camera,
        accent: Colors.pink,
        title: 'Photo Questions',
        badge: '${_costBadge(QuestionType.photo)} • ${photoMins}m limit',
        summary: 'Request a specific real-world photo from the Hider within the photo timer.',
        bullets: [
          'Each Photo category has strict framing rules (viewable in Game Info and the Question Deck).',
          'Standard response limit is 10 minutes (Small/Medium) or 20 minutes (Large).',
          'If the Hider physically cannot take a valid photo in their zone, they can mark "Cannot Send".',
        ],
      ),
      const _GuideItem(
        category: _GuideCategory.questions,
        icon: Icons.repeat_rounded,
        accent: JetLagPalette.gold,
        title: 'Repeat Costs & Expert Mode',
        summary: 'How card draw costs scale when repeating questions.',
        bullets: [
          'Asking the exact same question key a 2nd time doubles its card cost (2×), a 3rd time triples it (3×), and so on.',
          'Open the Deck button in the Questions tab to see Fresh vs Asked questions and their next-ask cost.',
          'Expert Mode (optional in Setup) doubles the card cost whenever a Radar, Thermometer, or Matching question returns a negative answer.',
        ],
      ),
      const _GuideItem(
        category: _GuideCategory.deck,
        icon: Icons.style_rounded,
        accent: JetLagPalette.liveEmerald,
        title: 'Time Bonus Hand, Curses & Powerups',
        summary: 'How Hiders manage their hand during a round.',
        bullets: [
          'Time Bonus Hand (Hider-only): Record your drawn Time Bonus cards locally in the Curses & Deck tab — they are never shared with Seekers and auto-fill the End Round bonus screen.',
          'Curses: Play Curses against Seekers to impose movement rules, timers, or temporary Question Blockers.',
          'Veto Token: Cancels a pending question so Seekers receive no answer (they still pay the card cost).',
          'Randomize Token: Replaces a pending question with a random enabled question of the same type.',
        ],
      ),
      const _GuideItem(
        category: _GuideCategory.endgame,
        icon: Icons.flag_rounded,
        accent: Colors.deepOrange,
        title: 'Hiding Zone & Endgame Rules',
        summary: 'Staying legal inside your zone and closing out the hunt.',
        bullets: [
          'Once Seeking begins, Hiders must remain inside their chosen station\'s hiding zone radius. Watch the Hider Zone Guard banner for live distance & return bearing.',
          'When Seekers arrive at the station they believe hides the Hiders, Seekers trigger Endgame on that station.',
          'Triggering Endgame notifies the Hiders and clips the map to that station\'s zone. If Seekers guessed wrong, they can toggle the Endgame overlay off from the top of the Questions tab without aborting.',
        ],
      ),
      const _GuideItem(
        category: _GuideCategory.tools,
        icon: Icons.explore_outlined,
        accent: JetLagPalette.railCyan,
        title: 'Map & Offline Strategy Tools',
        summary: 'Built-in tools to speed up deductions on transit.',
        bullets: [
          'Remaining Stations Explorer: Tap the station count in the top HUD to search, filter, and jump to uneliminated stations.',
          'Split Advisor (Seekers): Tap the lightbulb icon on the map to rank enabled questions by expected area cut from your GPS or map center.',
          'Distance & Bearing Ruler: Tap the ruler icon to measure multi-point routes with bearing and walking time.',
          'Private Map Notes & Local GPS Trail: Long-press the map to drop private color-coded pins; enable your local GPS Breadcrumb Trail in Settings.',
          'Round Replay & Share Log: Scrub step-by-step map eliminations or export a chronological Q&A summary from the Questions tab.',
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final isJetLag = widget.controller?.themeMode == AppThemeMode.jetLag ||
        isJetLagHudTheme(Theme.of(context));

    Widget buildBody(BuildContext pageCtx) {
      final theme = Theme.of(pageCtx);
      final cs = theme.colorScheme;
      final isDark = theme.brightness == Brightness.dark || isJetLag;
      final items = _buildItems().where((item) {
        if (_selectedCategory != _GuideCategory.all &&
            item.category != _selectedCategory) {
          return false;
        }
        return item.matchesQuery(_query.trim());
      }).toList();

      return Scaffold(
        appBar: AppBar(
          title: const Text('Rules & Strategy Guide'),
        ),
        body: TransitGridBackdrop(
          showRadarRings: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                child: TextField(
                  key: const Key('rules_guide_search_field'),
                  controller: _searchController,
                  onChanged: (v) => setState(() => _query = v),
                  decoration: InputDecoration(
                    hintText: 'Search rules, questions, curses, endgame...',
                    prefixIcon: const Icon(Icons.search, size: 20),
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                            tooltip: 'Clear search',
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _query = '');
                            },
                            icon: const Icon(Icons.clear, size: 18),
                          )
                        : null,
                    isDense: true,
                    filled: true,
                    fillColor: isJetLag
                        ? JetLagPalette.navyElevated
                        : (isDark
                            ? cs.surfaceContainerHigh
                            : cs.surfaceContainerLowest),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
              SizedBox(
                height: 38,
                child: SingleChildScrollView(
                  key: const Key('rules_filter_bar'),
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      for (var i = 0; i < _GuideCategory.values.length; i++) ...[
                        if (i > 0) const SizedBox(width: 6),
                        ChoiceChip(
                          key: Key(
                            'rules_filter_${_GuideCategory.values[i].name}',
                          ),
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          label: Text(_GuideCategory.values[i].label),
                          selected:
                              _selectedCategory == _GuideCategory.values[i],
                          onSelected: (_) {
                            appHapticSelection();
                            setState(
                              () =>
                                  _selectedCategory = _GuideCategory.values[i],
                            );
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Expanded(
                child: items.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            'No rules match "$_query".',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: isDark
                                  ? Colors.white70
                                  : cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: EdgeInsets.fromLTRB(
                          16,
                          4,
                          16,
                          24 + MediaQuery.paddingOf(pageCtx).bottom,
                        ),
                        itemCount: items.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (_, i) => _GuideCard(
                          item: items[i],
                          isJetLag: isJetLag,
                        ),
                      ),
              ),
            ],
          ),
        ),
      );
    }

    return isJetLag
        ? JetLagDarkBlueScope(child: Builder(builder: buildBody))
        : buildBody(context);
  }
}

class _GuideCard extends StatelessWidget {
  const _GuideCard({
    required this.item,
    required this.isJetLag,
  });

  final _GuideItem item;
  final bool isJetLag;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark || isJetLag;

    return Card(
      margin: EdgeInsets.zero,
      color: isJetLag ? JetLagPalette.navy : null,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: isDark
              ? Colors.white.withValues(alpha: 0.14)
              : cs.outlineVariant.withValues(alpha: 0.7),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: item.accent.withValues(alpha: isDark ? 0.22 : 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: item.accent.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Icon(item.icon, size: 19, color: item.accent),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: isDark ? Colors.white : null,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        item.summary,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: isDark ? Colors.white70 : cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (item.badge != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: item.accent.withValues(alpha: isDark ? 0.24 : 0.12),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: item.accent.withValues(alpha: 0.5),
                  ),
                ),
                child: Text(
                  item.badge!,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: isDark ? Colors.white : item.accent,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 8),
            for (final bullet in item.bullets) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Container(
                        width: 5,
                        height: 5,
                        decoration: BoxDecoration(
                          color: item.accent,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        bullet,
                        style: theme.textTheme.bodySmall?.copyWith(
                          height: 1.35,
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.90)
                              : cs.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
