import 'package:material_ui/material_ui.dart';

import 'ui_kit.dart';

/// Tactile floating-pill command bar used as the main playing bottom bar.
class TransitCommandNavBar extends StatelessWidget {
  const TransitCommandNavBar({
    super.key,
    required this.selectedIndex,
    required this.onSelected,
    required this.activeQuestions,
    required this.activeCurses,
    required this.isJetLag,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final int activeQuestions;
  final int activeCurses;
  final bool isJetLag;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final barBg = isJetLag
        ? JetLagPalette.navy
        : (isDark
            ? theme.colorScheme.surfaceContainer
            : theme.colorScheme.surface);
    final borderColor = isJetLag
        ? JetLagPalette.borderSubtle
        : theme.colorScheme.outlineVariant;
    final activeAccent =
        isJetLag ? JetLagPalette.activeOrange : theme.colorScheme.primary;
    final inactiveColor = isJetLag
        ? JetLagPalette.textMuted
        : theme.colorScheme.onSurfaceVariant;

    final items = [
      (
        icon: Icons.map_outlined,
        selectedIcon: Icons.map_rounded,
        label: 'Map',
        count: 0,
      ),
      (
        icon: Icons.quiz_outlined,
        selectedIcon: Icons.quiz_rounded,
        label: 'Questions',
        count: activeQuestions,
      ),
      (
        icon: Icons.auto_fix_high_outlined,
        selectedIcon: Icons.auto_fix_high,
        label: 'Curses',
        count: activeCurses,
      ),
      (
        icon: Icons.settings_outlined,
        selectedIcon: Icons.settings_rounded,
        label: 'Settings',
        count: 0,
      ),
    ];

    return Container(
      decoration: BoxDecoration(
        color: barBg,
        border: Border(top: BorderSide(color: borderColor, width: 1)),
        boxShadow: [
          BoxShadow(
            color:
                Colors.black.withValues(alpha: isJetLag || isDark ? 0.32 : 0.08),
            blurRadius: 14,
            offset: const Offset(0, -3),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 7, 10, 8),
          child: Row(
            children: [
              for (var i = 0; i < items.length; i++)
                Expanded(
                  child: _TransitNavItem(
                    icon: items[i].icon,
                    selectedIcon: items[i].selectedIcon,
                    label: items[i].label,
                    badgeCount: items[i].count,
                    selected: selectedIndex == i,
                    activeAccent: activeAccent,
                    inactiveColor: inactiveColor,
                    isJetLag: isJetLag,
                    onTap: () => onSelected(i),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TransitNavItem extends StatelessWidget {
  const _TransitNavItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.badgeCount,
    required this.selected,
    required this.activeAccent,
    required this.inactiveColor,
    required this.isJetLag,
    required this.onTap,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final int badgeCount;
  final bool selected;
  final Color activeAccent;
  final Color inactiveColor;
  final bool isJetLag;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected
        ? (isJetLag ? Colors.white : activeAccent)
        : inactiveColor;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          decoration: BoxDecoration(
            color: selected
                ? activeAccent.withValues(alpha: isJetLag ? 0.22 : 0.14)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected
                  ? activeAccent.withValues(alpha: isJetLag ? 0.65 : 0.45)
                  : Colors.transparent,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Badge(
                isLabelVisible: badgeCount > 0,
                backgroundColor:
                    label == 'Curses' ? JetLagPalette.curseViolet : activeAccent,
                label: Text(
                  '$badgeCount',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
                child: Icon(
                  selected ? selectedIcon : icon,
                  size: 21,
                  color: selected ? activeAccent : inactiveColor,
                ),
              ),
              const SizedBox(height: 3),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    letterSpacing: selected ? 0.1 : 0,
                    color: fg,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
