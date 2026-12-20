import 'package:material_ui/material_ui.dart';

import '../../models/geo_models.dart';
import '../../models/question_models.dart';
import '../../state/game_controller.dart';
import '../map_hud_widgets.dart';

enum SheetCloseReason {
  pickOnMap,
  previewOnMap,
  submitted,
}

/// Opens a question modal bottom sheet themed in JetLag dark blue when the
/// active theme uses the JetLag palette, including lighter-blue tags & fonts.
Future<T?> showQuestionBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  final isJetLag = isJetLagHudTheme(Theme.of(context));
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: isJetLag ? jetLagNavyColor : null,
    builder: (ctx) => isJetLag
        ? JetLagDarkBlueScope(
            cardColor: const Color(0xFF283A4E),
            child: Builder(builder: builder),
          )
        : Builder(builder: builder),
  );
}

/// Tiny leaf spacer subscribing only itself to `MediaQuery.viewInsetsOf`
/// so keyboard open/close animations never rebuild enclosing sheets.
class KeyboardInsetSpacer extends StatelessWidget {
  const KeyboardInsetSpacer({super.key, this.extra = 16});

  final double extra;

  @override
  Widget build(BuildContext context) =>
      SizedBox(height: questionSheetBottomPadding(context, extra: extra));
}

double questionSheetBottomPadding(BuildContext context, {double extra = 16}) {
  final insetBottom = MediaQuery.viewInsetsOf(context).bottom;
  final viewBottom = MediaQuery.viewPaddingOf(context).bottom;
  final systemBottom = insetBottom > 0 ? 0.0 : viewBottom;
  return insetBottom + systemBottom + extra;
}

/// Returns the index and distance (in meters) of the point in [targets] closest
/// to [origin]. [targets] must not be empty.
({int index, double distanceMeters}) findNearestPointIndex(
  GeoPoint origin,
  List<GeoPoint> targets,
) {
  var bestIdx = 0;
  var best = GeoMath.haversineMeters(origin, targets.first);
  for (var i = 1; i < targets.length; i++) {
    final d = GeoMath.haversineMeters(origin, targets[i]);
    if (d < best) {
      best = d;
      bestIdx = i;
    }
  }
  return (index: bestIdx, distanceMeters: best);
}

/// Shared scrollable bottom-sheet container with Android 15 edge-to-edge and
/// keyboard inset padding.
class QuestionSheetShell extends StatelessWidget {
  const QuestionSheetShell({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    return Padding(
      padding: EdgeInsets.only(
        left: 16 + pad.left,
        right: 16 + pad.right,
        top: 16,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ...children,
            const KeyboardInsetSpacer(extra: 16),
          ],
        ),
      ),
    );
  }
}

class QuestionMapPreviewButton extends StatelessWidget {
  const QuestionMapPreviewButton({
    super.key,
    required this.onPressed,
    this.label = 'Map',
  });

  final VoidCallback onPressed;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        backgroundColor: isDark
            ? jetLagLightBlueTagColor
            : cs.surfaceContainerHighest.withValues(alpha: 0.45),
        foregroundColor: isDark ? Colors.white : cs.primary,
        side: BorderSide(
          color: isDark ? const Color(0xFF4E6D92) : cs.outline,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        minimumSize: const Size(0, 34),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: onPressed,
      icon: const Icon(Icons.map, size: 16),
      label: Text(label, maxLines: 1, softWrap: false),
    );
  }
}

/// Scrollable vertical list of [QuestionDistanceChip] tags ordered closest-first,
/// forcing one item per row.
class QuestionDistanceChipList extends StatelessWidget {
  const QuestionDistanceChipList({super.key, required this.items});

  final List<({String name, double? distanceMeters})> items;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 150),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const SizedBox(height: 6),
              QuestionDistanceChip(
                name: items[i].name,
                distanceMeters: items[i].distanceMeters,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Chip that shows a place name alongside its distance from the seeker,
/// truncating only the name when narrow so the distance always stays visible.
class QuestionDistanceChip extends StatelessWidget {
  const QuestionDistanceChip({
    super.key,
    required this.name,
    this.distanceMeters,
  });

  final String name;
  final double? distanceMeters;

  @override
  Widget build(BuildContext context) {
    return Chip(
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      label: distanceMeters == null
          ? Text(name, maxLines: 1, overflow: TextOverflow.ellipsis)
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  ' (${GeoMath.formatMeters(distanceMeters!)})',
                  maxLines: 1,
                  softWrap: false,
                ),
              ],
            ),
    );
  }
}

class QuestionWaitLockBanner extends StatelessWidget {
  const QuestionWaitLockBanner({super.key, required this.remainingSeconds});

  final int remainingSeconds;

  @override
  Widget build(BuildContext context) {
    final mins = (remainingSeconds ~/ 60).toString().padLeft(2, '0');
    final rem = (remainingSeconds % 60).toString().padLeft(2, '0');
    final theme = Theme.of(context);
    final isJetLag = isJetLagHudTheme(theme);
    final isDark = theme.brightness == Brightness.dark;
    final bgColor = (isJetLag || isDark)
        ? jetLagLightBlueTagColor
        : Colors.lightBlue.shade100;
    final fgColor =
        (isJetLag || isDark) ? Colors.white : Colors.lightBlue.shade900;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        'Wait $mins:$rem for the current answer',
        style: TextStyle(
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
          color: fgColor,
        ),
      ),
    );
  }
}

class QuestionSendLockBanners extends StatelessWidget {
  const QuestionSendLockBanners({super.key, required this.controller});

  final GameController controller;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (controller.isCursedQuestionBlocked) ...[
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.deepPurple.shade700,
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Row(
              children: [
                Icon(Icons.auto_fix_high, size: 16, color: Colors.white),
                SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Cursed! Cannot ask questions!',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (controller.isQuestionWaitActive) ...[
          QuestionWaitLockBanner(
            remainingSeconds: controller.questionWaitRemainingSeconds,
          ),
          const SizedBox(height: 10),
        ],
      ],
    );
  }
}

class SendLobbyQuestionButton extends StatelessWidget {
  const SendLobbyQuestionButton({
    super.key,
    required this.hasHiderGps,
    required this.canRun,
    required this.onSendQuestion,
  });

  final bool hasHiderGps;
  final bool canRun;
  final VoidCallback onSendQuestion;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!hasHiderGps) ...[
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.amber.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Text(
              'Hider GPS not available yet — question will still be sent and held until Hider GPS arrives.',
              style: TextStyle(fontSize: 12),
            ),
          ),
          const SizedBox(height: 8),
        ],
        FilledButton.icon(
          onPressed: canRun ? onSendQuestion : null,
          icon: const Icon(Icons.send),
          label: const Text('Send Question'),
        ),
      ],
    );
  }
}

class QuestionSheetHeader extends StatelessWidget {
  const QuestionSheetHeader({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.costType,
    this.costMultiplier = 1,
    this.baseDrawCount,
    this.baseKeepCount,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final QuestionType? costType;
  final int costMultiplier;
  final int? baseDrawCount;
  final int? baseKeepCount;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CircleAvatar(
          backgroundColor: isDark ? jetLagLightBlueTagColor : null,
          foregroundColor: isDark ? Colors.white : null,
          child: Icon(icon),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  title,
                  maxLines: 1,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              const SizedBox(height: 2),
              Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
              if (costType != null) ...[
                const SizedBox(height: 2),
                _QuestionCostText(
                  type: costType!,
                  multiplier: costMultiplier,
                  baseDrawCount: baseDrawCount,
                  baseKeepCount: baseKeepCount,
                ),
              ],
            ],
          ),
        ),
        IconButton(
          tooltip: 'Close',
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints.tightFor(width: 36, height: 36),
          padding: EdgeInsets.zero,
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close, size: 20),
        ),
      ],
    );
  }
}

class _QuestionCostText extends StatelessWidget {
  const _QuestionCostText({
    required this.type,
    required this.multiplier,
    this.baseDrawCount,
    this.baseKeepCount,
  });

  final QuestionType type;
  final int multiplier;
  final int? baseDrawCount;
  final int? baseKeepCount;

  @override
  Widget build(BuildContext context) {
    final m = multiplier < 1 ? 1 : multiplier;
    final draw = (baseDrawCount ?? type.baseDrawCount) * m;
    final keep = (baseKeepCount ?? type.baseKeepCount) * m;
    final baseStyle = Theme.of(context).textTheme.bodySmall;
    if (m <= 1) {
      return Text('Draw $draw, Keep $keep', style: baseStyle);
    }
    final numberStyle = baseStyle?.copyWith(
      color: const Color(0xFFF57A3C),
      fontWeight: FontWeight.w700,
    );
    return Text.rich(
      TextSpan(
        style: baseStyle,
        children: [
          const TextSpan(text: 'Draw '),
          TextSpan(text: '$draw', style: numberStyle),
          const TextSpan(text: ', Keep '),
          TextSpan(text: '$keep', style: numberStyle),
        ],
      ),
    );
  }
}

class QuestionPointSelectorRow extends StatelessWidget {
  const QuestionPointSelectorRow({
    super.key,
    required this.label,
    required this.point,
    required this.isDraftSet,
    required this.isLocating,
    required this.onUseGps,
    required this.onPickOnMap,
    this.emptyHint = 'Not set',
    this.isLocked = false,
    this.onUnlock,
  });

  final String label;
  final GeoPoint? point;
  final bool isDraftSet;
  final bool isLocating;
  final VoidCallback onUseGps;
  final VoidCallback onPickOnMap;
  final String emptyHint;
  final bool isLocked;
  final VoidCallback? onUnlock;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        border: Border.all(
          color: Theme.of(context).colorScheme.outlineVariant,
        ),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium,
                ),
                const SizedBox(height: 2),
                Text(
                  point == null
                      ? emptyHint
                      : '${point!.latitude.toStringAsFixed(5)}, ${point!.longitude.toStringAsFixed(5)}'
                          '${isDraftSet ? '' : ' (default)'}',
                  maxLines: point == null ? 2 : 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          if (isLocked) ...[
            if (onUnlock != null)
              IconButton(
                key: const Key('point_unlock_btn'),
                tooltip: 'Unlock $label',
                visualDensity: VisualDensity.compact,
                constraints:
                    const BoxConstraints.tightFor(width: 34, height: 34),
                padding: EdgeInsets.zero,
                onPressed: onUnlock,
                icon: Icon(
                  Icons.lock_outline,
                  size: 18,
                  color: Theme.of(context).colorScheme.primary,
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Icon(
                  Icons.lock_outline,
                  size: 18,
                  color: Theme.of(context).colorScheme.outline,
                ),
              ),
          ],
          IconButton(
            tooltip: isLocked ? '$label locked (GPS)' : 'Use current GPS',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 36, height: 36),
            padding: EdgeInsets.zero,
            onPressed: (isLocating || isLocked) ? null : onUseGps,
            icon: isLocating && !isLocked
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.gps_fixed, size: 20),
          ),
          TextButton.icon(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 34),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: isLocked ? null : onPickOnMap,
            icon: const Icon(Icons.touch_app, size: 17),
            label: const Text('Tap Map', maxLines: 1, softWrap: false),
          ),
        ],
      ),
    );
  }
}

/// Form-styled selector field that opens a capped-height bottom-sheet picker
/// with top headroom and a top-right X close button so long lists (e.g. Photo
/// prompts or Measuring categories) can be dismissed without choosing an item.
class QuestionOptionPickerField<T> extends StatelessWidget {
  const QuestionOptionPickerField({
    super.key,
    required this.labelText,
    required this.sheetTitle,
    required this.sheetIcon,
    required this.value,
    required this.items,
    required this.displayLabel,
    required this.itemLabelBuilder,
    required this.onSelected,
    this.isEmpty = false,
    this.filled = false,
    this.fillColor,
  });

  final String labelText;
  final String sheetTitle;
  final IconData sheetIcon;
  final T value;
  final List<T> items;
  final String displayLabel;
  final String Function(T item) itemLabelBuilder;
  final ValueChanged<T> onSelected;
  final bool isEmpty;
  final bool filled;
  final Color? fillColor;

  Future<void> _openPicker(BuildContext context) async {
    final picked = await showQuestionBottomSheet<T>(
      context: context,
      builder: (sheetCtx) {
        final maxHeight = MediaQuery.sizeOf(sheetCtx).height * 0.72;
        final bottomPad = questionSheetBottomPadding(sheetCtx, extra: 8);
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 8, bottomPad),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Icon(sheetIcon, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        sheetTitle,
                        style: Theme.of(sheetCtx)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      visualDensity: VisualDensity.compact,
                      constraints:
                          const BoxConstraints.tightFor(width: 36, height: 36),
                      padding: EdgeInsets.zero,
                      onPressed: () => Navigator.of(sheetCtx).pop(),
                      icon: const Icon(Icons.close, size: 20),
                    ),
                  ],
                ),
                const Divider(height: 12),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: items.length,
                    itemBuilder: (itemCtx, idx) {
                      final item = items[idx];
                      final selected = item == value;
                      return ListTile(
                        dense: true,
                        contentPadding:
                            const EdgeInsets.symmetric(horizontal: 8),
                        title: Text(
                          itemLabelBuilder(item),
                          style: selected
                              ? const TextStyle(fontWeight: FontWeight.w700)
                              : null,
                        ),
                        trailing: selected
                            ? Icon(
                                Icons.check,
                                size: 18,
                                color: Theme.of(itemCtx).colorScheme.primary,
                              )
                            : null,
                        onTap: () => Navigator.of(sheetCtx).pop(item),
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
    if (picked != null) {
      onSelected(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(4),
      onTap: () => _openPicker(context),
      child: InputDecorator(
        isEmpty: isEmpty,
        decoration: InputDecoration(
          labelText: labelText,
          filled: filled,
          fillColor: fillColor,
          border: const OutlineInputBorder(),
          isDense: true,
          suffixIcon: const Icon(Icons.arrow_drop_down),
        ),
        child: isEmpty
            ? const SizedBox.shrink()
            : Text(
                displayLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
      ),
    );
  }
}
