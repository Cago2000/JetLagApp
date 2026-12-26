import 'package:material_ui/material_ui.dart';

import '../models/geo_models.dart';
import '../models/lobby_models.dart';
import '../state/game_controller.dart';
import 'lobby_sheet.dart';
import 'map_hud_widgets.dart';
import 'ui_kit.dart';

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

  Future<void> setDebugTeamFromRealGps(PlayerRole team) async {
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

  return showThemedBottomSheet<void>(
    context: context,
    cardColor: JetLagPalette.navyElevated,
    builder: (ctx) => ListenableBuilder(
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
              final pad = MediaQuery.paddingOf(ctx);

              return Padding(
                padding: EdgeInsets.only(
                  left: 16 + pad.left,
                  right: 16 + pad.right,
                  top: 10,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SheetDragHandle(),
                      SheetHeaderRow(
                        icon: Icons.bug_report,
                        iconColor: Theme.of(ctx).brightness == Brightness.dark
                            ? Colors.white
                            : Colors.amber.shade800,
                        title: 'Debug Menu',
                        onClose: () => Navigator.of(ctx).pop(),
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
                          selectedBackgroundColor: teamRoleColor(
                            role,
                            isDark: false,
                          ),
                          selectedForegroundColor: Colors.white,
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
                        key: const Key('debug_skip_all_timers_switch'),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Skip All Timers'),
                        subtitle: Text(
                          controller.debugSkipAllTimers
                              ? 'Enabled: skips hiding, question answer, and curse timers'
                              : (controller.isQuestionWaitActive
                                  ? 'Question wait: ${controller.questionWaitRemainingSeconds}s remaining'
                                  : (controller.activeTimedCurseCount > 0
                                      ? '${controller.activeTimedCurseCount} timed curse(s) active'
                                      : 'Skips hiding, question answer, and curse timers')),
                        ),
                        value: controller.debugSkipAllTimers,
                        onChanged: controller.setDebugSkipAllTimers,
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
                        color: teamRoleColor(
                          PlayerRole.seeker,
                          isDark: Theme.of(ctx).brightness == Brightness.dark,
                        ),
                        reading: readingForTeam(PlayerRole.seeker, seekerGps),
                        isMyRole: role == PlayerRole.seeker,
                        onSelectRole: () => controller.setRole(
                          PlayerRole.seeker,
                          forceDebug: true,
                        ),
                        onUseMyGps: () =>
                            setDebugTeamFromRealGps(PlayerRole.seeker),
                        onUseMockGps: () =>
                            setDebugTeamFromMockGps(PlayerRole.seeker),
                        onPickOnMap: () =>
                            pickDebugTeamOnMap(ctx, PlayerRole.seeker),
                      ),
                      const SizedBox(height: 8),
                      LobbyGroupGpsTile(
                        title: 'Hider Group GPS',
                        color: teamRoleColor(
                          PlayerRole.hider,
                          isDark: Theme.of(ctx).brightness == Brightness.dark,
                        ),
                        reading: readingForTeam(PlayerRole.hider, hiderGps),
                        isMyRole: role == PlayerRole.hider,
                        onSelectRole: () => controller.setRole(
                          PlayerRole.hider,
                          forceDebug: true,
                        ),
                        onUseMyGps: () =>
                            setDebugTeamFromRealGps(PlayerRole.hider),
                        onUseMockGps: () =>
                            setDebugTeamFromMockGps(PlayerRole.hider),
                        onPickOnMap: () =>
                            pickDebugTeamOnMap(ctx, PlayerRole.hider),
                      ),
                      const KeyboardInsetSpacer(extra: 16),
                    ],
                  ),
                ),
              );
            },
          ),
  );
}
