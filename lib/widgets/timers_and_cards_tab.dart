import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../state/game_controller.dart';
import 'map_hud_widgets.dart';

/// Active Curses tracker.
class TimersAndCardsTab extends StatelessWidget {
  const TimersAndCardsTab({super.key, required this.controller});

  final GameController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final game = controller.activeGame;
        final activeCurses = game.activeCurses;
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
                padding: EdgeInsets.fromLTRB(16, isHider ? 0 : 12, 16, 8),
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
                          onPressed:
                              isHider ? () => _showAddCurseSheet(tabCtx) : null,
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
              Expanded(
                child: activeCurses.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 420),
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
                      )
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 32),
                        children: [
                          for (final curse in activeCurses)
                            Card(
                              margin: const EdgeInsets.only(bottom: 12),
                              clipBehavior: Clip.antiAlias,
                              color: isJetLag ? JetLagPalette.navy : null,
                              shape: isJetLag
                                  ? RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(18),
                                      side: BorderSide(
                                        color: Colors.deepPurple.shade300
                                            .withValues(alpha: 0.55),
                                      ),
                                    )
                                  : null,
                              child: IntrinsicHeight(
                                child: Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Container(
                                      width: 4,
                                      color: JetLagPalette.curseViolet,
                                    ),
                                    Expanded(
                                      child: Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                          14,
                                          14,
                                          14,
                                          14,
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            Row(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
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
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      Text(
                                                        curse.name,
                                                        style: theme.textTheme
                                                            .titleMedium
                                                            ?.copyWith(
                                                          fontWeight:
                                                              FontWeight.w800,
                                                          color: isJetLag
                                                              ? Colors.white
                                                              : null,
                                                        ),
                                                      ),
                                                      if (curse.description
                                                          .trim()
                                                          .isNotEmpty) ...[
                                                        const SizedBox(
                                                          height: 6,
                                                        ),
                                                        Text(
                                                          curse.description,
                                                          style: theme.textTheme
                                                              .bodyMedium
                                                              ?.copyWith(
                                                            height: 1.35,
                                                            color: isJetLag
                                                                ? JetLagPalette
                                                                    .textMuted
                                                                : null,
                                                          ),
                                                        ),
                                                      ],
                                                    ],
                                                  ),
                                                ),
                                                if (curse
                                                    .effectiveBlocksQuestions) ...[
                                                  const SizedBox(width: 10),
                                                  const NoQuestionsBlockedIcon(),
                                                ],
                                              ],
                                            ),
                                            if (!isHider) ...[
                                              const SizedBox(height: 12),
                                              Align(
                                                alignment:
                                                    Alignment.centerRight,
                                                child: FilledButton.icon(
                                                  style: FilledButton.styleFrom(
                                                    backgroundColor:
                                                        clearPurple,
                                                    foregroundColor:
                                                        Colors.white,
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 12,
                                                      vertical: 6,
                                                    ),
                                                    minimumSize:
                                                        const Size(0, 34),
                                                    tapTargetSize:
                                                        MaterialTapTargetSize
                                                            .shrinkWrap,
                                                  ),
                                                  onPressed: () => controller
                                                      .clearCurse(curse.id),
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
                            ),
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

  Future<void> _showAddCurseSheet(BuildContext context) async {
    final curses = CardCatalog.curses;
    final isJetLag = controller.themeMode == AppThemeMode.jetLag;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: isJetLag ? jetLagNavyColor : null,
      builder: (ctx) {
        Widget buildSheet(BuildContext sheetCtx) => DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.65,
              minChildSize: 0.4,
              maxChildSize: 0.9,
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
                          onPressed: () {
                            Navigator.of(sheetCtx).pop();
                            _showCustomCurseDialog(context);
                          },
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
                  const Divider(height: 1),
                  Expanded(
                    child: ListView.builder(
                      controller: scrollController,
                      padding: EdgeInsets.only(
                        bottom:
                            MediaQuery.viewPaddingOf(sheetCtx).bottom + 12,
                      ),
                      itemCount: curses.length,
                      itemBuilder: (sheetCtx, i) {
                        final tpl = curses[i];
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 6,
                          ),
                          leading: CircleAvatar(
                            radius: 16,
                            backgroundColor: Colors.deepPurple.shade500,
                            foregroundColor: Colors.white,
                            child: const Icon(Icons.auto_fix_high, size: 17),
                          ),
                          title: Text(tpl.name),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(tpl.description),
                          ),
                          trailing: tpl.effectiveBlocksQuestions
                              ? const NoQuestionsBlockedIcon()
                              : null,
                          onTap: () async {
                            await controller.addCardFromCatalog(tpl);
                            if (sheetCtx.mounted) {
                              Navigator.of(sheetCtx).pop();
                            }
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
        return isJetLag
            ? JetLagDarkBlueScope(
                child: Builder(builder: buildSheet),
              )
            : buildSheet(ctx);
      },
    );
  }

  Future<void> _showCustomCurseDialog(BuildContext context) async {
    final nameCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    var blocksQuestions = false;

    await showAppDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Add Custom Curse'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Curse Name'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: descCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Clear Requirement / Effect',
                  ),
                ),
                const SizedBox(height: 6),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  activeColor: Colors.deepPurple.shade600,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('Cannot ask questions until cleared'),
                  value: blocksQuestions,
                  onChanged: (v) =>
                      setDialogState(() => blocksQuestions = v ?? false),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Colors.deepPurple.shade600,
                foregroundColor: Colors.white,
              ),
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty) return;
                await controller.addCustomCard(
                  name: nameCtrl.text,
                  type: DeckCardType.curse,
                  description: descCtrl.text,
                  blocksQuestions: blocksQuestions,
                );
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
              child: const Text('Add'),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();
    descCtrl.dispose();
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
