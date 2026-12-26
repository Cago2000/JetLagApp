import 'package:material_ui/material_ui.dart';

import '../models/lobby_models.dart';

/// Displays a team's shared group GPS status, role selector, and update actions.
class LobbyGroupGpsTile extends StatelessWidget {
  const LobbyGroupGpsTile({
    super.key,
    required this.title,
    required this.color,
    required this.reading,
    required this.isMyRole,
    required this.onSelectRole,
    required this.onUseMyGps,
    required this.onUseMockGps,
    required this.onPickOnMap,
  });

  final String title;
  final Color color;
  final GroupGpsReading? reading;
  final bool isMyRole;
  final VoidCallback? onSelectRole;
  final VoidCallback onUseMyGps;
  final VoidCallback onUseMockGps;
  final VoidCallback onPickOnMap;

  @override
  Widget build(BuildContext context) {
    final loc = reading?.location;
    final subtitle = loc == null
        ? 'No GPS fix yet'
        : '${loc.latitude.toStringAsFixed(5)}, ${loc.longitude.toStringAsFixed(5)}'
            '${reading!.updatedBy.isNotEmpty ? ' · ${reading!.updatedBy}' : ''}';

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isMyRole ? 0.11 : 0.05),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: color.withValues(alpha: isMyRole ? 0.65 : 0.25),
          width: isMyRole ? 1.8 : 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                loc != null ? Icons.gps_fixed : Icons.gps_not_fixed,
                color: color,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                        color: color,
                      ),
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            fontSize: 11,
                          ),
                    ),
                  ],
                ),
              ),
              if (isMyRole)
                Chip(
                  avatar: Icon(Icons.check, size: 14, color: color),
                  label: Text(
                    'Your Role',
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: color,
                    ),
                  ),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  backgroundColor: color.withValues(alpha: 0.12),
                  side: BorderSide(color: color.withValues(alpha: 0.35)),
                )
              else if (onSelectRole != null)
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    minimumSize: const Size(0, 30),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: onSelectRole,
                  child: const Text(
                    'Select Role',
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(fontSize: 11),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 4,
            children: [
              TextButton.icon(
                onPressed: onUseMockGps,
                icon: const Icon(Icons.bug_report, size: 14),
                label: const Text('Use Mock'),
              ),
              TextButton.icon(
                onPressed: onPickOnMap,
                icon: const Icon(Icons.place, size: 14),
                label: const Text('Pick Map'),
              ),
              TextButton(
                onPressed: onUseMyGps,
                child: const Text('GPS'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
