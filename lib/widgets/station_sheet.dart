import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../models/station_models.dart';
import '../state/game_controller.dart';
import 'gps_info_popup.dart';
import 'ui_kit.dart';

/// Opens a quick action sheet for an individual train station marker.
Future<void> showStationDetailSheet(
  BuildContext context,
  GameController controller,
  TrainStation station,
) {
  final hasArea = controller.activeGame.hasGameArea;
  final isValid = controller.isStationInValidRegion(station);
  final centerInValid = controller.isStationPointInValidRegion(station);
  final radiusLabel = GeoMath.formatMeters(
    controller.activeGame.effectiveHidingZoneRadiusMeters,
  );
  final isEndgameHere = controller.activeGame.endgameStation != null &&
      GeoMath.haversineMeters(
            controller.activeGame.endgameStation!,
            station.location,
          ) <
          1.0;

  return showThemedBottomSheet<void>(
    context: context,
    cardColor: JetLagPalette.navyElevated,
    builder: (ctx) {
      final isJetLag = isJetLagHudTheme(Theme.of(ctx));
      Widget buildDetail(BuildContext sheetCtx) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetDragHandle(),
              Row(
                children: [
                  CircleAvatar(
                    backgroundColor: !hasArea
                        ? Colors.teal.shade700
                        : isValid
                            ? (station.source == StationSource.custom
                                ? Colors.deepPurple.shade600
                                : Colors.teal.shade700)
                            : Colors.grey.shade500,
                    child: const Icon(Icons.train, color: Colors.white),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      station.name,
                      style: Theme.of(sheetCtx).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: isJetLag ? Colors.white : null,
                          ),
                    ),
                  ),
                  if (hasArea)
                    Chip(
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      label: Text(
                        isValid ? 'Valid' : 'Eliminated',
                        maxLines: 1,
                        softWrap: false,
                        style: isJetLag
                            ? const TextStyle(color: Colors.white)
                            : null,
                      ),
                      backgroundColor: isValid
                          ? Colors.teal
                              .withValues(alpha: isJetLag ? 0.34 : 0.14)
                          : Colors.red
                              .withValues(alpha: isJetLag ? 0.34 : 0.14),
                    ),
                ],
              ),
              if (hasArea && isValid && !centerInValid) ...[
                const SizedBox(height: 8),
                Text(
                  'Station marker is outside the remaining area, but its $radiusLabel hiding zone still overlaps — still possible.',
                  style: Theme.of(sheetCtx).textTheme.bodySmall?.copyWith(
                        color: Theme.of(sheetCtx).brightness == Brightness.dark
                            ? Colors.teal.shade200
                            : Colors.teal.shade800,
                        fontWeight: FontWeight.w500,
                      ),
                ),
              ],
              const SizedBox(height: 12),
              Builder(
                builder: (_) {
                  final role = controller.activeGame.role;
                  final myPos = controller.currentLocation ??
                      (role == PlayerRole.hider
                          ? controller.lobby.hiderGroupGps?.location
                          : controller.lobby.seekerGroupGps?.location);
                  if (myPos == null) return const SizedBox.shrink();
                  final dist =
                      GeoMath.haversineMeters(myPos, station.location);
                  final insideZone = dist <=
                      controller.activeGame.effectiveHidingZoneRadiusMeters;
                  return PinInfoRow(
                    icon: Icons.straighten,
                    label: 'Distance from you',
                    value:
                        '${GeoMath.formatMeters(dist)}${insideZone ? ' • Inside zone' : ''}',
                  );
                },
              ),
              LocationInfoRows(
                controller: controller,
                position: station.location,
                // Stations skip online lookup by default, except inside an
                // overarching region (e.g. Ruhrgebiet) when constituent cities
                // aren't preloaded yet so [City]-[District] never shows region.
                reverseGeocode: controller.activeGame.selectedRegions
                        .any((r) => !r.isCityPlace) &&
                    controller.localLocationInfo(station.location).city == null,
              ),
              const SizedBox(height: 14),
              if (controller.activeGame.role == PlayerRole.hider) ...[
                if (isEndgameHere)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        Icon(
                          Icons.flag_circle,
                          size: 18,
                          color: Colors.deepOrange.shade600,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Active Endgame Zone ($radiusLabel)',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(sheetCtx)
                                .textTheme
                                .labelLarge
                                ?.copyWith(
                                  color: Theme.of(sheetCtx).brightness ==
                                          Brightness.dark
                                      ? Colors.deepOrange.shade200
                                      : Colors.deepOrange.shade800,
                                ),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (controller.phase == GamePhase.playing) ...[
                  if (controller.activeGame.hidingStation == station.location)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.adjust,
                            size: 18,
                            color: Colors.blue,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Current Hiding Zone ($radiusLabel)',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(sheetCtx)
                                  .textTheme
                                  .labelLarge
                                  ?.copyWith(
                                    color: Theme.of(sheetCtx).brightness ==
                                            Brightness.dark
                                        ? Colors.blue.shade200
                                        : Colors.blue.shade800,
                                  ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ] else ...[
                  if (controller.activeGame.hidingStation == station.location)
                    OutlinedButton.icon(
                      onPressed: () async {
                        await controller.setHidingStation(null);
                        if (ctx.mounted) Navigator.of(ctx).pop();
                      },
                      icon: const Icon(Icons.clear),
                      label: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'Remove Hiding Zone ($radiusLabel)',
                          maxLines: 1,
                          softWrap: false,
                        ),
                      ),
                    )
                  else
                    FilledButton.icon(
                      onPressed: () async {
                        await controller.setHidingStation(station.location);
                        if (ctx.mounted) Navigator.of(ctx).pop();
                      },
                      icon: const Icon(Icons.adjust),
                      label: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'Choose as Hiding Zone ($radiusLabel)',
                          maxLines: 1,
                          softWrap: false,
                        ),
                      ),
                    ),
                  const SizedBox(height: 8),
                ],
              ],
              if (controller.activeGame.role == PlayerRole.seeker &&
                  hasArea) ...[
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.deepOrange.shade700,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () async {
                    if (isEndgameHere) {
                      await controller.clearEndgame();
                    } else {
                      await controller.startEndgameAtStation(station.location);
                    }
                    if (ctx.mounted) Navigator.of(ctx).pop();
                  },
                  icon: Icon(isEndgameHere ? Icons.close : Icons.flag_circle),
                  label: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      isEndgameHere ? 'Exit endgame' : 'Start endgame',
                      maxLines: 1,
                      softWrap: false,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              if (station.source == StationSource.custom &&
                  !controller.isSetupLocked) ...[
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton.icon(
                      onPressed: () async {
                        await controller.removeCustomStation(station.id);
                        if (ctx.mounted) Navigator.of(ctx).pop();
                      },
                      icon: Icon(
                        Icons.delete_outline,
                        color: Theme.of(sheetCtx).brightness == Brightness.dark
                            ? Colors.red.shade300
                            : Colors.red,
                      ),
                      label: Text(
                        'Remove',
                        style: TextStyle(
                          color:
                              Theme.of(sheetCtx).brightness == Brightness.dark
                                  ? Colors.red.shade300
                                  : Colors.red,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              const KeyboardInsetSpacer(extra: 20),
            ],
          ),
        );
      }

      return Builder(builder: buildDetail);
    },
  );
}
