import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/question_models.dart';
import '../state/game_controller.dart';
import 'map_hud_widgets.dart';

/// Active Curses tracker.
class TimersAndCardsTab extends StatefulWidget {
  const TimersAndCardsTab({super.key, required this.controller});

  final GameController controller;

  @override
  State<TimersAndCardsTab> createState() => _TimersAndCardsTabState();
}

class _TimersAndCardsTabState extends State<TimersAndCardsTab> {
  bool _clearedSectionExpanded = true;
  final Set<String> _expandedClearedCurseIds = <String>{};

  GameController get controller => widget.controller;

  void _toggleClearedCurseExpanded(String curseId) {
    setState(() {
      if (!_expandedClearedCurseIds.add(curseId)) {
        _expandedClearedCurseIds.remove(curseId);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final game = controller.activeGame;
        final activeCurses = [
          for (final c in game.activeCurses)
            CardCatalog.resolveForGameSize(c, game.size),
        ];
        final clearedCurses = [
          for (final c in game.clearedCurses)
            CardCatalog.resolveForGameSize(c, game.size),
        ];
        final isHider = game.role == PlayerRole.hider;
        final isJetLag = controller.themeMode == AppThemeMode.jetLag;
        final cursePurple = Colors.deepPurple.shade600;
        final clearPurple = Colors.deepPurple.shade500;

        Widget buildContent(BuildContext tabCtx) {
          final theme = Theme.of(tabCtx);
          return TransitGridBackdrop(
            showRadarRings: false,
            accentColor: JetLagPalette.curseViolet,
            child: Column(
              children: [
                if (isHider)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: _PowerupTokenTile(
                            tokenKeyPrefix: 'veto',
                            label: 'Veto',
                            icon: Icons.block,
                            accentColor: Colors.redAccent.shade100,
                            count: game.vetoTokens,
                            onDecrement: () =>
                                controller.adjustVetoTokens(-1),
                            onIncrement: () =>
                                controller.adjustVetoTokens(1),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _PowerupTokenTile(
                            tokenKeyPrefix: 'randomize',
                            label: 'Randomize',
                            icon: Icons.shuffle,
                            accentColor: JetLagPalette.gold,
                            count: game.randomizeTokens,
                            onDecrement: () =>
                                controller.adjustRandomizeTokens(-1),
                            onIncrement: () =>
                                controller.adjustRandomizeTokens(1),
                          ),
                        ),
                      ],
                    ),
                  ),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    isHider ? 0 : 12,
                    16,
                    isHider ? 2 : 8,
                  ),
                  child: Card(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          IconFrameBadge(
                            icon: Icons.auto_fix_high,
                            accentColor: isJetLag
                                ? Colors.deepPurple.shade200
                                : cursePurple,
                            size: 36,
                            iconSize: 19,
                            borderRadius: 10,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Active Curses',
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                if (!isHider)
                                  Text(
                                    'Only Hiders can play curses.',
                                    style: theme.textTheme.bodySmall,
                                  ),
                              ],
                            ),
                          ),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: cursePurple,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                            ),
                            onPressed: isHider
                                ? () => _showAddCurseSheet(tabCtx)
                                : null,
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text(
                              'Add Curse',
                              maxLines: 1,
                              softWrap: false,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (isHider)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 2),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        IconButton(
                          key: const Key('undo_curse_btn'),
                          tooltip: 'Undo last curse',
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints.tightFor(
                            width: 36,
                            height: 36,
                          ),
                          padding: EdgeInsets.zero,
                          onPressed: controller.canUndoCurse
                              ? controller.undoLastCurse
                              : null,
                          icon: const Icon(Icons.undo),
                        ),
                        IconButton(
                          key: const Key('redo_curse_btn'),
                          tooltip: 'Redo curse',
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints.tightFor(
                            width: 36,
                            height: 36,
                          ),
                          padding: EdgeInsets.zero,
                          onPressed: controller.canRedoCurse
                              ? controller.redoLastCurse
                              : null,
                          icon: const Icon(Icons.redo),
                        ),
                      ],
                    ),
                  ),
                Expanded(
                  child: activeCurses.isEmpty && clearedCurses.isEmpty
                      ? LayoutBuilder(
                          builder: (_, constraints) => SingleChildScrollView(
                            padding: const EdgeInsets.all(20),
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                minHeight: (constraints.maxHeight - 40)
                                    .clamp(0.0, double.infinity),
                              ),
                              child: Center(
                                child: ConstrainedBox(
                                  constraints:
                                      const BoxConstraints(maxWidth: 420),
                                  child: EmptyStatePanel(
                                    inCard: false,
                                    icon: Icons.auto_fix_high,
                                    title: 'No active curses right now',
                                    subtitle: isHider
                                        ? 'Add a curse to track it until cleared.'
                                        : 'Enjoy it.',
                                  ),
                                ),
                              ),
                            ),
                          ),
                        )
                      : ListView(
                          padding: const EdgeInsets.fromLTRB(16, 6, 16, 32),
                          children: [
                            for (final curse in activeCurses)
                              _buildActiveCurseCard(
                                theme: theme,
                                curse: curse,
                                isJetLag: isJetLag,
                                isHider: isHider,
                                clearPurple: clearPurple,
                              ),
                            if (clearedCurses.isNotEmpty) ...[
                              if (activeCurses.isNotEmpty)
                                const SizedBox(height: 6),
                              _buildClearedSectionHeader(
                                theme: theme,
                                isJetLag: isJetLag,
                                count: clearedCurses.length,
                              ),
                              if (_clearedSectionExpanded) ...[
                                const SizedBox(height: 8),
                                for (final curse in clearedCurses)
                                  _buildClearedCurseCard(
                                    theme: theme,
                                    curse: curse,
                                    isJetLag: isJetLag,
                                    isHider: isHider,
                                    expanded: _expandedClearedCurseIds
                                        .contains(curse.id),
                                  ),
                              ],
                            ],
                          ],
                        ),
                ),
              ],
            ),
          );
        }

        return isJetLag
            ? JetLagDarkBlueScope(
                child: Builder(builder: buildContent),
              )
            : buildContent(context);
      },
    );
  }

  Widget _buildClearedSectionHeader({
    required ThemeData theme,
    required bool isJetLag,
    required int count,
  }) {
    final isDark = theme.brightness == Brightness.dark || isJetLag;
    final muted = isDark
        ? Colors.white.withValues(alpha: 0.72)
        : theme.colorScheme.onSurfaceVariant;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: const Key('cleared_curses_section_header'),
        borderRadius: BorderRadius.circular(10),
        onTap: () =>
            setState(() => _clearedSectionExpanded = !_clearedSectionExpanded),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Cleared Curses ($count)',
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.2,
                    color: muted,
                  ),
                ),
              ),
              Icon(
                _clearedSectionExpanded
                    ? Icons.expand_less
                    : Icons.expand_more,
                size: 20,
                color: muted,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActiveCurseCard({
    required ThemeData theme,
    required HiderCard curse,
    required bool isJetLag,
    required bool isHider,
    required Color clearPurple,
  }) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      color: isJetLag ? JetLagPalette.navy : null,
      shape: isJetLag
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(
                color: Colors.deepPurple.shade300.withValues(alpha: 0.55),
              ),
            )
          : null,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: 4,
              color: JetLagPalette.curseViolet,
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CircleAvatar(
                          radius: 18,
                          backgroundColor: clearPurple,
                          foregroundColor: Colors.white,
                          child: const Icon(
                            Icons.auto_fix_high,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                curse.name,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  color: isJetLag ? Colors.white : null,
                                ),
                              ),
                              if (curse.description.trim().isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(
                                  curse.description,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    height: 1.35,
                                    color: isJetLag
                                        ? JetLagPalette.textMuted
                                        : null,
                                  ),
                                ),
                              ],
                              if ((curse.castingCost ?? '')
                                  .trim()
                                  .isNotEmpty) ...[
                                const SizedBox(height: 8),
                                CurseCastingCostBox(
                                  castingCost: curse.castingCost!,
                                ),
                              ],
                              if (curse.hasTimer) ...[
                                const SizedBox(height: 8),
                                _ActiveCurseTimerBadge(
                                  key: Key('curse_timer_${curse.id}'),
                                  controller: controller,
                                  curse: curse,
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (curse.effectiveBlocksQuestions) ...[
                          const SizedBox(width: 8),
                          const NoQuestionsBlockedIcon(),
                        ],
                        if (isHider)
                          IconButton(
                            key: Key('delete_curse_${curse.id}'),
                            tooltip: 'Delete curse',
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints.tightFor(
                              width: 34,
                              height: 34,
                            ),
                            padding: EdgeInsets.zero,
                            onPressed: () => controller.removeCurse(curse.id),
                            icon: const Icon(
                              Icons.delete_outline,
                              size: 20,
                            ),
                          ),
                      ],
                    ),
                    if (!isHider &&
                        (!curse.hasTimer ||
                            controller.isDebugModeEnabled)) ...[
                      const SizedBox(height: 12),
                      Align(
                        alignment: Alignment.centerRight,
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: clearPurple,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            minimumSize: const Size(0, 34),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () => controller.clearCurse(curse.id),
                          icon: const Icon(
                            Icons.check_circle_outline,
                            size: 18,
                          ),
                          label: const Text(
                            'Clear',
                            maxLines: 1,
                            softWrap: false,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildClearedCurseCard({
    required ThemeData theme,
    required HiderCard curse,
    required bool isJetLag,
    required bool isHider,
    required bool expanded,
  }) {
    final isDark = theme.brightness == Brightness.dark || isJetLag;
    final clearedAccent =
        isDark ? Colors.deepPurple.shade200 : Colors.deepPurple.shade600;
    final mutedText = isJetLag
        ? JetLagPalette.textMuted
        : theme.colorScheme.onSurfaceVariant;
    final card = Card(
      key: Key('cleared_curse_card_${curse.id}'),
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      color: isJetLag ? JetLagPalette.navy : null,
      shape: isJetLag
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(
                color: clearedAccent.withValues(alpha: 0.30),
              ),
            )
          : null,
      child: InkWell(
        onTap: () => _toggleClearedCurseExpanded(curse.id),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                width: 4,
                color: clearedAccent.withValues(alpha: 0.55),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 11, 10, 11),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          CircleAvatar(
                            radius: 16,
                            backgroundColor: clearedAccent.withValues(
                              alpha: isDark ? 0.22 : 0.14,
                            ),
                            foregroundColor: clearedAccent,
                            child: const Icon(
                              Icons.auto_fix_high,
                              size: 17,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              curse.name,
                              maxLines: expanded ? 3 : 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                                decoration: TextDecoration.lineThrough,
                                color: mutedText,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            key: Key('curse_cleared_badge_${curse.id}'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: clearedAccent.withValues(
                                alpha: isDark ? 0.20 : 0.12,
                              ),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: clearedAccent.withValues(alpha: 0.45),
                              ),
                            ),
                            child: Text(
                              'Cleared',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: clearedAccent,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            expanded ? Icons.expand_less : Icons.expand_more,
                            size: 18,
                            color: mutedText,
                          ),
                        ],
                      ),
                      if (expanded) ...[
                        if (curse.description.trim().isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Padding(
                            padding: const EdgeInsets.only(left: 42),
                            child: Text(
                              curse.description,
                              style: theme.textTheme.bodySmall?.copyWith(
                                height: 1.35,
                                color: mutedText,
                              ),
                            ),
                          ),
                        ],
                        if ((curse.castingCost ?? '').trim().isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Padding(
                            padding: const EdgeInsets.only(left: 42),
                            child: CurseCastingCostBox(
                              castingCost: curse.castingCost!,
                            ),
                          ),
                        ],
                        if (isHider) ...[
                          const SizedBox(height: 6),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
                              key: Key('delete_curse_${curse.id}'),
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                foregroundColor: isDark
                                    ? Colors.red.shade300
                                    : Colors.red.shade700,
                              ),
                              onPressed: () => controller.removeCurse(curse.id),
                              icon: const Icon(Icons.delete_outline, size: 18),
                              label: const Text('Delete'),
                            ),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Opacity(opacity: 0.74, child: card);
  }

  Future<void> _showAddCurseSheet(BuildContext context) async {
    final allCurses = CardCatalog.cursesForSize(controller.activeGame.size);
    final isJetLag = controller.themeMode == AppThemeMode.jetLag;
    HiderCard? pickedCustomTimedCurse;
    final openCustom = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: isJetLag ? jetLagNavyColor : null,
      builder: (ctx) {
        final sheet = _AddCurseSheetBody(
          allCurses: allCurses,
          isJetLag: isJetLag,
          onSelectCurse: (tpl) async {
            if (controller.activeGame.size == GameSize.custom &&
                CardCatalog.durationTiersForCurse(tpl.id) != null) {
              pickedCustomTimedCurse = tpl;
              if (ctx.mounted) Navigator.of(ctx).pop(false);
              return;
            }
            await controller.addCardFromCatalog(tpl);
            if (ctx.mounted) Navigator.of(ctx).pop(false);
          },
          onOpenCustom: () => Navigator.of(ctx).pop(true),
        );
        return isJetLag ? JetLagDarkBlueScope(child: sheet) : sheet;
      },
    );
    if (pickedCustomTimedCurse != null && context.mounted) {
      final tiers =
          CardCatalog.durationTiersForCurse(pickedCustomTimedCurse!.id)!;
      final chosenMinutes = await showAppDialog<int>(
        context: context,
        builder: (_) => _CustomTimedCurseDurationDialog(
          curseName: pickedCustomTimedCurse!.name,
          tiers: tiers,
        ),
      );
      if (chosenMinutes != null) {
        await controller.addCardFromCatalog(
          pickedCustomTimedCurse!,
          durationMinutesOverride: chosenMinutes > 0 ? chosenMinutes : null,
        );
      }
      return;
    }
    if (openCustom == true && context.mounted) {
      await _showCustomCurseDialog(context);
    }
  }

  Future<void> _showCustomCurseDialog(BuildContext context) async {
    final result = await showAppDialog<
        ({
          String name,
          String description,
          String castingCost,
          int? durationMinutes,
          bool blocksQuestions,
        })>(
      context: context,
      builder: (_) => const _CustomCurseDialog(),
    );
    if (result == null) return;
    await controller.addCustomCard(
      name: result.name,
      type: DeckCardType.curse,
      description: result.description,
      castingCost: result.castingCost,
      durationMinutes: result.durationMinutes,
      blocksQuestions: result.blocksQuestions,
    );
  }
}

class _AddCurseSheetBody extends StatefulWidget {
  const _AddCurseSheetBody({
    required this.allCurses,
    required this.isJetLag,
    required this.onSelectCurse,
    required this.onOpenCustom,
  });

  final List<HiderCard> allCurses;
  final bool isJetLag;
  final Future<void> Function(HiderCard template) onSelectCurse;
  final VoidCallback onOpenCustom;

  @override
  State<_AddCurseSheetBody> createState() => _AddCurseSheetBodyState();
}

class _AddCurseSheetBodyState extends State<_AddCurseSheetBody> {
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _searchCtrl.text.trim().toLowerCase();
    final curses = query.isEmpty
        ? widget.allCurses
        : [
            for (final c in widget.allCurses)
              if (c.name.toLowerCase().contains(query) ||
                  c.description.toLowerCase().contains(query) ||
                  (c.castingCost ?? '').toLowerCase().contains(query))
                c,
          ];

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      minChildSize: 0.45,
      maxChildSize: 0.92,
      builder: (sheetCtx, scrollController) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Add Active Curse',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(sheetCtx).textTheme.titleLarge,
                  ),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor:
                        Theme.of(sheetCtx).brightness == Brightness.dark
                            ? Colors.deepPurple.shade200
                            : Colors.deepPurple,
                  ),
                  onPressed: widget.onOpenCustom,
                  icon: const Icon(Icons.edit, size: 18),
                  label: const Text(
                    'Custom',
                    maxLines: 1,
                    softWrap: false,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: TextField(
              controller: _searchCtrl,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                isDense: true,
                hintText: 'Search ${widget.allCurses.length} curses...',
                prefixIcon: const Icon(Icons.search, size: 19),
                suffixIcon: query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() {});
                        },
                      ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
              ),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView.builder(
              controller: scrollController,
              padding: EdgeInsets.fromLTRB(
                12,
                10,
                12,
                MediaQuery.viewPaddingOf(sheetCtx).bottom + 14,
              ),
              itemCount: curses.length,
              itemBuilder: (sheetCtx, i) {
                final tpl = curses[i];
                final theme = Theme.of(sheetCtx);
                final isDark = theme.brightness == Brightness.dark;
                return Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  clipBehavior: Clip.antiAlias,
                  color: widget.isJetLag ? JetLagPalette.navyElevated : null,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(
                      color: widget.isJetLag || isDark
                          ? Colors.deepPurple.shade300.withValues(alpha: 0.45)
                          : theme.colorScheme.outlineVariant,
                    ),
                  ),
                  child: InkWell(
                    onTap: () => widget.onSelectCurse(tpl),
                    child: IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Container(
                            width: 4,
                            color: JetLagPalette.curseViolet,
                          ),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  CircleAvatar(
                                    radius: 16,
                                    backgroundColor: Colors.deepPurple.shade500,
                                    foregroundColor: Colors.white,
                                    child: const Icon(
                                      Icons.auto_fix_high,
                                      size: 17,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Expanded(
                                              child: Text(
                                                tpl.name,
                                                style: theme
                                                    .textTheme.titleSmall
                                                    ?.copyWith(
                                                  fontWeight: FontWeight.w800,
                                                  color: widget.isJetLag
                                                      ? Colors.white
                                                      : null,
                                                ),
                                              ),
                                            ),
                                            if (tpl.durationMinutes != null ||
                                                CardCatalog
                                                        .durationTiersForCurse(
                                                      tpl.id,
                                                    ) !=
                                                    null) ...[
                                              const SizedBox(width: 6),
                                              _CurseDurationTag(
                                                label: tpl.durationMinutes !=
                                                        null
                                                    ? CardCatalog
                                                        .formatDurationMinutes(
                                                        tpl.durationMinutes!,
                                                      )
                                                    : 'Timed',
                                                isJetLag: widget.isJetLag,
                                              ),
                                            ],
                                            if (tpl
                                                .effectiveBlocksQuestions) ...[
                                              const SizedBox(width: 8),
                                              const NoQuestionsBlockedIcon(),
                                            ],
                                          ],
                                        ),
                                        const SizedBox(height: 5),
                                        Text(
                                          tpl.description,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                            height: 1.35,
                                            color: widget.isJetLag
                                                ? JetLagPalette.textMuted
                                                : null,
                                          ),
                                        ),
                                        if ((tpl.castingCost ?? '')
                                            .trim()
                                            .isNotEmpty) ...[
                                          const SizedBox(height: 8),
                                          CurseCastingCostBox(
                                            castingCost: tpl.castingCost!,
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _CustomCurseDialog extends StatefulWidget {
  const _CustomCurseDialog();

  @override
  State<_CustomCurseDialog> createState() => _CustomCurseDialogState();
}

class _CustomCurseDialogState extends State<_CustomCurseDialog> {
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _descCtrl = TextEditingController();
  final TextEditingController _costCtrl = TextEditingController();
  final TextEditingController _durationCtrl = TextEditingController();
  bool _blocksQuestions = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    _costCtrl.dispose();
    _durationCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add Custom Curse'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(labelText: 'Curse Name'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _descCtrl,
              decoration: const InputDecoration(
                labelText: 'Clear Requirement / Effect',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _costCtrl,
              decoration: const InputDecoration(
                labelText: 'Casting Cost (optional)',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('custom_curse_timer_field'),
              controller: _durationCtrl,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: 'Timer (optional)',
                hintText: 'e.g. 20',
                suffixText: 'min',
                helperText: 'Auto-clears when timer runs out',
                prefixIcon: Icon(Icons.timer_outlined, size: 18),
              ),
            ),
            const SizedBox(height: 6),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              activeColor: Colors.deepPurple.shade600,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('Cannot ask questions until cleared'),
              value: _blocksQuestions,
              onChanged: (v) => setState(() => _blocksQuestions = v ?? false),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Colors.deepPurple.shade600,
            foregroundColor: Colors.white,
          ),
          onPressed: () {
            if (_nameCtrl.text.trim().isEmpty) return;
            final parsedMinutes = int.tryParse(_durationCtrl.text.trim());
            Navigator.of(context).pop((
              name: _nameCtrl.text,
              description: _descCtrl.text,
              castingCost: _costCtrl.text,
              durationMinutes:
                  parsedMinutes != null && parsedMinutes > 0
                      ? parsedMinutes
                      : null,
              blocksQuestions: _blocksQuestions,
            ));
          },
          child: const Text('Add'),
        ),
      ],
    );
  }
}

class _ActiveCurseTimerBadge extends StatelessWidget {
  const _ActiveCurseTimerBadge({
    super.key,
    required this.controller,
    required this.curse,
  });

  final GameController controller;
  final HiderCard curse;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return ValueListenableBuilder<int>(
      valueListenable: controller.clockTickListenable,
      builder: (_, _, _) {
        final remSeconds = curse.remainingSeconds();
        final isUrgent = remSeconds <= 60;
        final accent = isUrgent
            ? (isDark ? Colors.amber.shade300 : Colors.orange.shade800)
            : (isDark ? Colors.deepPurple.shade200 : Colors.deepPurple.shade700);
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: isDark ? 0.20 : 0.10),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: accent.withValues(alpha: isDark ? 0.55 : 0.35),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.timer_outlined, size: 16, color: accent),
              const SizedBox(width: 6),
              Text(
                CardCatalog.formatCountdownSeconds(remSeconds),
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: accent,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _CurseDurationTag extends StatelessWidget {
  const _CurseDurationTag({
    required this.label,
    required this.isJetLag,
  });

  final String label;
  final bool isJetLag;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark || isJetLag;
    final fg = isDark ? Colors.deepPurple.shade200 : Colors.deepPurple.shade700;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: fg.withValues(alpha: isDark ? 0.22 : 0.10),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: fg.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.timer_outlined, size: 12, color: fg),
          const SizedBox(width: 3),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: fg,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _CustomTimedCurseDurationDialog extends StatefulWidget {
  const _CustomTimedCurseDurationDialog({
    required this.curseName,
    required this.tiers,
  });

  final String curseName;
  final ({int small, int medium, int large}) tiers;

  @override
  State<_CustomTimedCurseDurationDialog> createState() =>
      _CustomTimedCurseDurationDialogState();
}

class _CustomTimedCurseDurationDialogState
    extends State<_CustomTimedCurseDurationDialog> {
  final TextEditingController _customCtrl = TextEditingController();

  @override
  void dispose() {
    _customCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.tiers;
    return AlertDialog(
      title: const Text('Set Curse Timer'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.curseName,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonal(
                  onPressed: () => Navigator.of(context).pop(t.small),
                  child: Text(
                    'Small (${CardCatalog.formatDurationMinutes(t.small)})',
                  ),
                ),
                FilledButton.tonal(
                  onPressed: () => Navigator.of(context).pop(t.medium),
                  child: Text(
                    'Medium (${CardCatalog.formatDurationMinutes(t.medium)})',
                  ),
                ),
                FilledButton.tonal(
                  onPressed: () => Navigator.of(context).pop(t.large),
                  child: Text(
                    'Large (${CardCatalog.formatDurationMinutes(t.large)})',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _customCtrl,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: 'Or custom minutes',
                hintText: 'e.g. 25',
                suffixText: 'min',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onSubmitted: (_) {
                final mins = int.tryParse(_customCtrl.text.trim());
                if (mins != null && mins > 0) {
                  Navigator.of(context).pop(mins);
                }
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(0),
          child: const Text('No Timer'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Colors.deepPurple.shade600,
            foregroundColor: Colors.white,
          ),
          onPressed: () {
            final mins = int.tryParse(_customCtrl.text.trim());
            Navigator.of(context).pop(
              mins != null && mins > 0 ? mins : t.medium,
            );
          },
          child: const Text('Start Curse'),
        ),
      ],
    );
  }
}

/// Side-by-side tactile powerup tile for Hider Veto & Randomize tokens.
class _PowerupTokenTile extends StatelessWidget {
  const _PowerupTokenTile({
    required this.tokenKeyPrefix,
    required this.label,
    required this.icon,
    required this.accentColor,
    required this.count,
    required this.onDecrement,
    required this.onIncrement,
  });

  final String tokenKeyPrefix;
  final String label;
  final IconData icon;
  final Color accentColor;
  final int count;
  final VoidCallback onDecrement;
  final VoidCallback onIncrement;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: accentColor.withValues(alpha: isDark ? 0.42 : 0.32),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, size: 16, color: accentColor),
                const SizedBox(width: 6),
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      label,
                      maxLines: 1,
                      softWrap: false,
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  key: Key('${tokenKeyPrefix}_token_minus'),
                  tooltip: 'Decrease $label',
                  visualDensity: VisualDensity.compact,
                  constraints:
                      const BoxConstraints.tightFor(width: 30, height: 30),
                  padding: EdgeInsets.zero,
                  onPressed: count > 0 ? onDecrement : null,
                  icon: const Icon(Icons.remove_circle_outline, size: 20),
                ),
                Text(
                  '$count',
                  key: Key('${tokenKeyPrefix}_token_count'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w900,
                    color: accentColor,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                IconButton(
                  key: Key('${tokenKeyPrefix}_token_plus'),
                  tooltip: 'Increase $label',
                  visualDensity: VisualDensity.compact,
                  constraints:
                      const BoxConstraints.tightFor(width: 30, height: 30),
                  padding: EdgeInsets.zero,
                  onPressed: onIncrement,
                  icon: const Icon(Icons.add_circle_outline, size: 20),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
