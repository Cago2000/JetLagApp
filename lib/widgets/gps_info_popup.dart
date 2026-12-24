import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../models/geo_models.dart';
import '../models/location_info_models.dart';
import '../state/game_controller.dart';
import 'ui_kit.dart';

/// Formats [updatedAt] relative to [now] as e.g. `12 seconds ago`.
String formatGpsUpdatedAgo(DateTime updatedAt, {DateTime? now}) {
  final ref = now ?? DateTime.now();
  final rawSeconds = ref.difference(updatedAt).inSeconds;
  final secs = rawSeconds < 0 ? 0 : rawSeconds;
  if (secs < 60) {
    return '$secs ${secs == 1 ? 'second' : 'seconds'} ago';
  }
  final mins = secs ~/ 60;
  if (mins < 60) {
    return '$mins ${mins == 1 ? 'minute' : 'minutes'} ago';
  }
  final hours = mins ~/ 60;
  return '$hours ${hours == 1 ? 'hour' : 'hours'} ago';
}

/// Shows a small slide-up info sheet about a GPS pin at [position] (place and sea
/// level; unavailable values are left out). [title] names whose pin it is,
/// e.g. `Your Position (Seeker)` or `Alex (Hider)`.
Future<void> showGpsInfoPopup(
  BuildContext context,
  GameController controller, {
  required GeoPoint position,
  required String title,
  Color? accent,
  DateTime? updatedAt,
  DateTime? Function()? updatedAtProvider,
}) =>
    showThemedBottomSheet<void>(
      context: context,
      cardColor: JetLagPalette.navyElevated,
      builder: (_) => _GpsInfoDialog(
        controller: controller,
        position: position,
        title: title,
        accent: accent,
        updatedAt: updatedAt,
        updatedAtProvider: updatedAtProvider,
      ),
    );

class _GpsInfoDialog extends StatefulWidget {
  const _GpsInfoDialog({
    required this.controller,
    required this.position,
    required this.title,
    this.accent,
    this.updatedAt,
    this.updatedAtProvider,
  });

  final GameController controller;
  final GeoPoint position;
  final String title;
  final Color? accent;
  final DateTime? updatedAt;
  final DateTime? Function()? updatedAtProvider;

  @override
  State<_GpsInfoDialog> createState() => _GpsInfoDialogState();
}

class _GpsInfoDialogState extends State<_GpsInfoDialog> {
  bool _resolving = true;
  Timer? _ageTicker;

  @override
  void initState() {
    super.initState();
    if (widget.updatedAt != null || widget.updatedAtProvider != null) {
      _ageTicker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _ageTicker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isJetLag = isJetLagHudTheme(theme);
    final accent = widget.accent ?? Colors.blue.shade700;
    final mq = MediaQuery.of(context);
    final systemBottom = mq.viewInsets.bottom > 0 ? 0.0 : mq.viewPadding.bottom;
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final effectiveUpdatedAt =
            widget.updatedAtProvider?.call() ?? widget.updatedAt;
        return Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            10,
            12,
            mq.viewInsets.bottom + systemBottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SheetDragHandle(),
              SheetHeaderRow(
                icon: Icons.my_location,
                iconColor: isJetLag ? Colors.white : accent,
                title: widget.title,
                compactClose: true,
                trailing: _resolving
                    ? Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: isJetLag ? Colors.white : null,
                          ),
                        ),
                      )
                    : null,
              ),
              const SizedBox(height: 12),
              if (effectiveUpdatedAt != null)
                _InfoRow(
                  icon: Icons.schedule,
                  label: 'Last updated',
                  value: formatGpsUpdatedAgo(effectiveUpdatedAt),
                ),
              LocationInfoRows(
                controller: widget.controller,
                position: widget.position,
                emptyText: effectiveUpdatedAt == null
                    ? 'No details available for this position.'
                    : null,
                onResolved: () {
                  if (mounted) setState(() => _resolving = false);
                },
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Lists the place (`City-District`) and sea level of [position]. Values that
/// are unavailable are left out. Local data is shown instantly; missing parts
/// are filled in asynchronously (reverse geocoding / elevation lookup).
class LocationInfoRows extends StatefulWidget {
  const LocationInfoRows({
    super.key,
    required this.controller,
    required this.position,
    this.emptyText,
    this.onResolved,
    this.reverseGeocode = true,
  });

  final GameController controller;
  final GeoPoint position;

  /// Whether missing city/district may be looked up online. Disable for points
  /// that are always inside the loaded region data (e.g. stations).
  final bool reverseGeocode;

  /// Shown when, after lookups finished, nothing could be determined.
  final String? emptyText;

  /// Called once the async lookups have finished.
  final VoidCallback? onResolved;

  @override
  State<LocationInfoRows> createState() => _LocationInfoRowsState();
}

class _LocationInfoRowsState extends State<LocationInfoRows> {
  GpsLocationInfo? _info;
  bool _resolving = true;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(covariant LocationInfoRows oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.position.latitude != widget.position.latitude ||
        oldWidget.position.longitude != widget.position.longitude) {
      _start();
    }
  }

  void _start() {
    final local = widget.controller.localLocationInfo(widget.position);
    _info = local;
    _resolving = true;
    unawaited(_resolve(local));
  }

  Future<void> _resolve(GpsLocationInfo base) async {
    final resolved = await widget.controller.resolveLocationInfo(
      base,
      reverseGeocode: widget.reverseGeocode,
    );
    if (!mounted ||
        base.position.latitude != widget.position.latitude ||
        base.position.longitude != widget.position.longitude) {
      return;
    }
    setState(() {
      _info = resolved;
      _resolving = false;
    });
    widget.onResolved?.call();
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    final rows = <Widget>[];
    if (info != null) {
      final place = info.placeLabel;
      if (place != null) {
        rows.add(
          _InfoRow(
            icon: Icons.location_city,
            label: 'Place',
            value: place,
            emphasize: true,
          ),
        );
      }
      final elev = info.elevationMeters;
      if (elev != null) {
        rows.add(
          _InfoRow(
            icon: Icons.terrain,
            label: 'Sea level',
            value: '${elev.round()} m',
          ),
        );
      }
    }
    if (rows.isEmpty) {
      if (!_resolving && widget.emptyText != null) {
        final theme = Theme.of(context);
        final isJetLag = isJetLagHudTheme(theme);
        return Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 8, right: 8),
          child: Text(
            widget.emptyText!,
            style: isJetLag ? const TextStyle(color: Colors.white70) : null,
          ),
        );
      }
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: rows,
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
    this.emphasize = false,
  });

  final IconData icon;
  final String label;
  final String value;
  final bool emphasize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isJetLag = isJetLagHudTheme(theme);
    return Padding(
      padding: const EdgeInsets.only(top: 8, right: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            icon,
            size: 18,
            color: isJetLag ? Colors.white : theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: isJetLag ? Colors.white70 : null,
                  ),
                ),
                Text(
                  value,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: emphasize ? FontWeight.w700 : null,
                    color: isJetLag ? Colors.white : null,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
