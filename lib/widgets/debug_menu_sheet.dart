import 'package:material_ui/material_ui.dart';

import '../models/geo_models.dart';
import '../models/lobby_models.dart';
import '../state/game_controller.dart';
import 'lobby_sheet.dart';
import 'map_hud_widgets.dart';

/// Opens the Debug Menu for Mock GPS, Hider GPS visibility override, and Map Previews.
Future<void> showDebugMenuSheet(
  BuildContext context,
  GameController controller, {
  GeoPoint? fallbackCenter,
}) {
  Future<void> ensureLobbyEnabled() async {
    if (!controller.lobby.enabled) {
      await controller.updateLobbyConfig(enabled: true);
    }
  }

  Future<void> setDebugTeamFromRealGps(
    BuildContext ctx,
    PlayerRole team,
  ) async {
    await ensureLobbyEnabled();
    final gps = await controller.fetchCurrentLocation();
    if (gps == null) return;
    await controller.setGroupGpsManual(
      team: team,
      location: gps,
      publishIfLive: true,
    );
  }

  Future<void> setDebugTeamFromMockGps(PlayerRole team) async {
    await ensureLobbyEnabled();
    await controller.applyMockGpsToTeam(team);
  }

  Future<void> pickDebugTeamOnMap(BuildContext ctx, PlayerRole team) async {
    await ensureLobbyEnabled();
    if (!ctx.mounted) return;
    Navigator.of(ctx).pop();
    controller.setActiveTool(
      team == PlayerRole.seeker
          ? MapPlacementTool.seekerGroupGps
          : MapPlacementTool.hiderGroupGps,
    );
  }

  GroupGpsReading? readingForTeam(PlayerRole team, GeoPoint? effectiveLoc) {
    final stored = team == PlayerRole.seeker
        ? controller.lobby.seekerGroupGps
        : controller.lobby.hiderGroupGps;
    if (stored != null) return stored;
    if (effectiveLoc == null) return null;
    return GroupGpsReading(
      location: effectiveLoc,
      updatedAt: DateTime.now(),
    );
  }

  final isJetLag = isJetLagHudTheme(Theme.of(context));
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: isJetLag ? jetLagNavyColor : null,
    builder: (modalCtx) {
      Widget buildSheet(BuildContext ctx) => ListenableBuilder(
            listenable: controller,
            builder: (ctx, _) {
              final enabled = controller.useMockGps;
              final pos = controller.mockGpsLocation;
              final center = fallbackCenter ??
                  controller.currentLocation ??
                  controller.activeGame.hidingStation ??
                  GeoMath.defaultCenter;

              final role = controller.activeGame.role;
              final hiderGps = controller.effectiveHiderGroupLocation;
              final seekerGps = controller.effectiveSeekerGroupLocation;

              final mq = MediaQuery.of(ctx);
              final systemBottom =
                  mq.viewInsets.bottom > 0 ? 0.0 : mq.viewPadding.bottom;

              return Padding(
                padding: EdgeInsets.only(
                  left: 16,
                  right: 16,
                  top: 16,
                  bottom: mq.viewInsets.bottom + systemBottom + 16,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.bug_report,
                            color: Theme.of(ctx).brightness == Brightness.dark
                                ? Colors.white
                                : Colors.amber.shade800,
                          ),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              'Debug Menu',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.of(ctx).pop(),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Role (Debug Switch)',
                        style: Theme.of(ctx).textTheme.labelLarge,
                      ),
                      const SizedBox(height: 6),
                      SegmentedButton<PlayerRole>(
                        showSelectedIcon: false,
                        style: SegmentedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          visualDensity: VisualDensity.compact,
                        ),
                        segments: const [
                          ButtonSegment<PlayerRole>(
                            value: PlayerRole.seeker,
                            icon: Icon(Icons.search, size: 18),
                            label: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text('Seeker', maxLines: 1, softWrap: false),
                            ),
                          ),
                          ButtonSegment<PlayerRole>(
                            value: PlayerRole.hider,
                            icon: Icon(Icons.visibility_off, size: 18),
                            label: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text('Hider', maxLines: 1, softWrap: false),
                            ),
                          ),
                        ],
                        selected: {role},
                        onSelectionChanged: (selection) {
                          if (selection.isNotEmpty) {
                            controller.setRole(
                              selection.first,
                              forceDebug: true,
                            );
                          }
                        },
                      ),
                      const SizedBox(height: 8),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Reveal Hider GPS to Seekers'),
                        subtitle: Text(
                          controller.lobby.enabled
                              ? (hiderGps == null
                                  ? 'No Hider Group GPS set yet.'
                                  : 'Hider GPS: ${hiderGps.latitude.toStringAsFixed(5)}, ${hiderGps.longitude.toStringAsFixed(5)}')
                              : 'Enable Lobby to track Hider & Seeker groups.',
                        ),
                        value: controller.debugRevealHiderToSeeker,
                        onChanged: controller.setDebugRevealHiderToSeeker,
                      ),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Disable 5-Min Question Wait'),
                        subtitle: Text(
                          controller.debugDisableQuestionWait
                              ? 'Disabled: answers resolve immediately with no cooldown'
                              : (controller.isQuestionWaitActive
                                  ? 'Wait active: ${controller.questionWaitRemainingSeconds}s remaining'
                                  : 'Enforces 5:00 wait before revealing answers / next question'),
                        ),
                        value: controller.debugDisableQuestionWait,
                        onChanged: controller.setDebugDisableQuestionWait,
                      ),
                      const Divider(height: 24),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Enable Mock GPS'),
                        subtitle: Text(
                          enabled
                              ? 'Mock position: ${pos.latitude.toStringAsFixed(5)}, ${pos.longitude.toStringAsFixed(5)}'
                              : 'Simulated GPS for Linux/desktop testing',
                        ),
                        value: enabled,
                        onChanged: (val) => controller.setMockGpsEnabled(
                          val,
                          initialLocation: center,
                        ),
                      ),
                      const SizedBox(height: 8),
                      FilledButton.icon(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          controller.setActiveTool(MapPlacementTool.mockGps);
                        },
                        icon: const Icon(Icons.touch_app, size: 18),
                        label: const Text('Tap Map to Move'),
                      ),
                      const Divider(height: 24),
                      Text(
                        'Team Group GPS Debug',
                        style: Theme.of(ctx).textTheme.labelLarge,
                      ),
                      const SizedBox(height: 8),
                      LobbyGroupGpsTile(
                        title: 'Seeker Group GPS',
                        color: Theme.of(ctx).brightness == Brightness.dark
                            ? Colors.blue.shade300
                            : Colors.blue.shade800,
                        reading: readingForTeam(PlayerRole.seeker, seekerGps),
                        hideCoordinates: false,
                        isMyRole: role == PlayerRole.seeker,
                        showUseMock: true,
                        showPickOnMap: true,
                        onSelectRole: () => controller.setRole(
                          PlayerRole.seeker,
                          forceDebug: true,
                        ),
                        onUseMyGps: () =>
                            setDebugTeamFromRealGps(ctx, PlayerRole.seeker),
                        onUseMockGps: () =>
                            setDebugTeamFromMockGps(PlayerRole.seeker),
                        onPickOnMap: () =>
                            pickDebugTeamOnMap(ctx, PlayerRole.seeker),
                      ),
                      const SizedBox(height: 8),
                      LobbyGroupGpsTile(
                        title: 'Hider Group GPS',
                        color: Theme.of(ctx).brightness == Brightness.dark
                            ? Colors.green.shade300
                            : Colors.green.shade700,
                        reading: readingForTeam(PlayerRole.hider, hiderGps),
                        hideCoordinates: false,
                        isMyRole: role == PlayerRole.hider,
                        showUseMock: true,
                        showPickOnMap: true,
                        onSelectRole: () => controller.setRole(
                          PlayerRole.hider,
                          forceDebug: true,
                        ),
                        onUseMyGps: () =>
                            setDebugTeamFromRealGps(ctx, PlayerRole.hider),
                        onUseMockGps: () =>
                            setDebugTeamFromMockGps(PlayerRole.hider),
                        onPickOnMap: () =>
                            pickDebugTeamOnMap(ctx, PlayerRole.hider),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
      return isJetLag
          ? JetLagDarkBlueScope(
              cardColor: const Color(0xFF283A4E),
              child: Builder(builder: buildSheet),
            )
          : buildSheet(modalCtx);
    },
  );
}
