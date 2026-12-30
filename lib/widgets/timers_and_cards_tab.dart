import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/question_models.dart';
import '../state/game_controller.dart';
import 'curse_widgets.dart';
import 'ui_kit.dart';

part 'curse_picker_dialogs.dart';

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
          final isDark = theme.brightness == Brightness.dark || isJetLag;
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
                          child: PowerupTokenTile(
                            tokenKeyPrefix: 'veto',
                            label: 'Veto',
                            icon: Icons.block,
                            accentColor: isDark
                                ? Colors.redAccent.shade100
                                : Colors.red.shade700,
                            count: game.vetoTokens,
                            onDecrement: () =>
                                controller.adjustVetoTokens(-1),
                            onIncrement: () =>
                                controller.adjustVetoTokens(1),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: PowerupTokenTile(
                            tokenKeyPrefix: 'randomize',
                            label: 'Randomize',
                            icon: Icons.shuffle,
                            accentColor: isDark
                                ? JetLagPalette.gold
                                : Colors.amber.shade900,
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
                                  )
                                else if (controller.isHidingPeriod)
                                  Text(
                                    'Curses can be played once the hiding period ends.',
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
                            onPressed: isHider && !controller.isHidingPeriod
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
                                ActiveCurseTimerBadge(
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
                            onPressed: () {
                              appHapticLight();
                              controller.removeCurse(curse.id);
                              ScaffoldMessenger.of(context)
                                ..hideCurrentSnackBar()
                                ..showSnackBar(
                                  SnackBar(
                                    content: Text('Removed "${curse.name}"'),
                                    action: SnackBarAction(
                                      label: 'Undo',
                                      onPressed: controller.undoLastCurse,
                                    ),
                                  ),
                                );
                            },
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
                              onPressed: () {
                                appHapticLight();
                                controller.removeCurse(curse.id);
                                ScaffoldMessenger.of(context)
                                  ..hideCurrentSnackBar()
                                  ..showSnackBar(
                                    SnackBar(
                                      content: Text('Removed "${curse.name}"'),
                                      action: SnackBarAction(
                                        label: 'Undo',
                                        onPressed: controller.undoLastCurse,
                                      ),
                                    ),
                                  );
                              },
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
          hasActiveQuestionBlocker: controller.hasActiveQuestionBlockingCurse,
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
      builder: (_) => _CustomCurseDialog(
        hasActiveQuestionBlocker: controller.hasActiveQuestionBlockingCurse,
      ),
    );
    if (result == null) return;
    final added = await controller.addCustomCard(
      name: result.name,
      type: DeckCardType.curse,
      description: result.description,
      castingCost: result.castingCost,
      durationMinutes: result.durationMinutes,
      blocksQuestions: result.blocksQuestions,
    );
    if (!added && context.mounted) {
      showAppSnackBar(
        context,
        'Cannot play another question-blocking curse while one is active.',
      );
    }
  }
}
