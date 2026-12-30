part of 'timers_and_cards_tab.dart';

class _AddCurseSheetBody extends StatefulWidget {
  const _AddCurseSheetBody({
    required this.allCurses,
    required this.isJetLag,
    required this.hasActiveQuestionBlocker,
    required this.onSelectCurse,
    required this.onOpenCustom,
  });

  final List<HiderCard> allCurses;
  final bool isJetLag;
  final bool hasActiveQuestionBlocker;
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
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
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
                IconButton(
                  key: const Key('close_add_curse_sheet_btn'),
                  tooltip: 'Close',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(
                    width: 36,
                    height: 36,
                  ),
                  padding: EdgeInsets.zero,
                  onPressed: () => Navigator.of(sheetCtx).pop(),
                  icon: const Icon(Icons.close, size: 22),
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
            child: curses.isEmpty
                ? Padding(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      16,
                      16,
                      MediaQuery.viewInsetsOf(sheetCtx).bottom +
                          MediaQuery.viewPaddingOf(sheetCtx).bottom +
                          14,
                    ),
                    child: Center(
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            EmptyStatePanel(
                              icon: Icons.search_off_rounded,
                              title: 'No matching curses',
                              subtitle:
                                  'No preset curse matched "${_searchCtrl.text.trim()}".',
                              inCard: false,
                            ),
                            const SizedBox(height: 8),
                            FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: Colors.deepPurple.shade600,
                                foregroundColor: Colors.white,
                              ),
                              onPressed: widget.onOpenCustom,
                              icon: const Icon(Icons.add, size: 18),
                              label: const Text('Create Custom Curse'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: scrollController,
                    padding: EdgeInsets.fromLTRB(
                      12,
                      10,
                      12,
                      MediaQuery.viewInsetsOf(sheetCtx).bottom +
                          MediaQuery.viewPaddingOf(sheetCtx).bottom +
                          14,
                    ),
                    itemCount: curses.length,
              itemBuilder: (sheetCtx, i) {
                final tpl = curses[i];
                final theme = Theme.of(sheetCtx);
                final isDark = theme.brightness == Brightness.dark;
                final isBlockedByActive = widget.hasActiveQuestionBlocker &&
                    tpl.effectiveBlocksQuestions;
                final card = Card(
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
                    key: Key('add_curse_option_${tpl.id}'),
                    onTap: isBlockedByActive
                        ? null
                        : () => widget.onSelectCurse(tpl),
                    child: IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Container(
                            width: 4,
                            color: isBlockedByActive
                                ? Colors.grey
                                : JetLagPalette.curseViolet,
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
                                              CurseDurationTag(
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
                                        if (isBlockedByActive) ...[
                                          const SizedBox(height: 4),
                                          Text(
                                            'Cannot play while another question-blocking curse is active.',
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                              color: isDark || widget.isJetLag
                                                  ? Colors.orange.shade200
                                                  : Colors.deepOrange.shade700,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ],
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
                return isBlockedByActive
                    ? Opacity(opacity: 0.55, child: card)
                    : card;
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _CustomCurseDialog extends StatefulWidget {
  const _CustomCurseDialog({this.hasActiveQuestionBlocker = false});

  final bool hasActiveQuestionBlocker;

  @override
  State<_CustomCurseDialog> createState() => _CustomCurseDialogState();
}

class _CustomCurseDialogState extends State<_CustomCurseDialog> {
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _descCtrl = TextEditingController();
  final TextEditingController _costCtrl = TextEditingController();
  final TextEditingController _durationCtrl = TextEditingController();
  bool _blocksQuestions = false;
  String? _nameError;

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
              decoration: InputDecoration(
                labelText: 'Curse Name',
                errorText: _nameError,
              ),
              onChanged: (_) {
                if (_nameError != null) {
                  setState(() => _nameError = null);
                }
              },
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
              subtitle: widget.hasActiveQuestionBlocker
                  ? const Text(
                      'Unavailable while another question-blocking curse is active.',
                    )
                  : null,
              value: widget.hasActiveQuestionBlocker ? false : _blocksQuestions,
              onChanged: widget.hasActiveQuestionBlocker
                  ? null
                  : (v) => setState(() => _blocksQuestions = v ?? false),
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
            if (_nameCtrl.text.trim().isEmpty) {
              setState(() => _nameError = 'Enter a curse name');
              return;
            }
            final parsedMinutes = int.tryParse(_durationCtrl.text.trim());
            Navigator.of(context).pop((
              name: _nameCtrl.text,
              description: _descCtrl.text,
              castingCost: _costCtrl.text,
              durationMinutes: parsedMinutes != null && parsedMinutes > 0
                  ? parsedMinutes
                  : null,
              blocksQuestions:
                  widget.hasActiveQuestionBlocker ? false : _blocksQuestions,
            ));
          },
          child: const Text('Add'),
        ),
      ],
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
