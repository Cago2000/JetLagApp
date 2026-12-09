import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../state/game_controller.dart';

/// Opens the Debug Menu for Mock GPS, Hider GPS visibility override, and Map Previews.
Future<void> showDebugMenuSheet(
  BuildContext context,
  GameController controller, {
  GeoPoint? fallbackCenter,
}) {
  var stepMeters = 1000.0;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) {
        return ListenableBuilder(
          listenable: controller,
          builder: (ctx, _) {
            final enabled = controller.useMockGps;
            final pos = controller.mockGpsLocation;
            final center = fallbackCenter ??
                controller.currentLocation ??
                controller.activeGame.hidingStation ??
                const GeoPoint(47.3769, 8.5417);

            final hiderGps = controller.effectiveHiderGroupLocation;
            final seekerGps = controller.effectiveSeekerGroupLocation;

            return Padding(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                top: 16,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.bug_report, color: Colors.amber.shade800),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'Debug Menu',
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
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () =>
                                controller.setMockGpsLocation(center),
                            icon: const Icon(
                              Icons.center_focus_strong,
                              size: 18,
                            ),
                            label: const Text('Mock at Map Center'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: () {
                              Navigator.of(ctx).pop();
                              controller.setActiveTool(MapPlacementTool.mockGps);
                            },
                            icon: const Icon(Icons.touch_app, size: 18),
                            label: const Text('Tap Map to Move'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Move Mock GPS',
                      style: Theme.of(ctx).textTheme.labelLarge,
                    ),
                    const SizedBox(height: 6),
                    SegmentedButton<double>(
                      segments: const [
                        ButtonSegment(value: 500, label: Text('500 m')),
                        ButtonSegment(value: 1000, label: Text('1 km')),
                        ButtonSegment(value: 5000, label: Text('5 km')),
                      ],
                      selected: {stepMeters},
                      onSelectionChanged: (v) =>
                          setSheetState(() => stepMeters = v.first),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      alignment: WrapAlignment.center,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () => controller.moveMockGps(
                            meters: stepMeters,
                            bearingRadians: 0,
                          ),
                          icon: const Icon(Icons.north, size: 16),
                          label: const Text('N'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => controller.moveMockGps(
                            meters: stepMeters,
                            bearingRadians: math.pi / 2,
                          ),
                          icon: const Icon(Icons.east, size: 16),
                          label: const Text('E'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => controller.moveMockGps(
                            meters: stepMeters,
                            bearingRadians: math.pi,
                          ),
                          icon: const Icon(Icons.south, size: 16),
                          label: const Text('S'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => controller.moveMockGps(
                            meters: stepMeters,
                            bearingRadians: 3 * math.pi / 2,
                          ),
                          icon: const Icon(Icons.west, size: 16),
                          label: const Text('W'),
                        ),
                      ],
                    ),
                    const Divider(height: 24),
                    Text(
                      'Team Group GPS Debug',
                      style: Theme.of(ctx).textTheme.labelLarge,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Seeker GPS: ${seekerGps == null ? 'not set' : '${seekerGps.latitude.toStringAsFixed(5)}, ${seekerGps.longitude.toStringAsFixed(5)}'}\n'
                      'Hider GPS: ${hiderGps == null ? 'not set' : '${hiderGps.latitude.toStringAsFixed(5)}, ${hiderGps.longitude.toStringAsFixed(5)}'}',
                      style: Theme.of(ctx).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.tonalIcon(
                          onPressed: () async {
                            if (!controller.lobby.enabled) {
                              await controller.updateLobbyConfig(enabled: true);
                            }
                            await controller.applyMockGpsToTeam(
                              PlayerRole.seeker,
                            );
                          },
                          icon: const Icon(Icons.explore, size: 16),
                          label: const Text('Mock -> Seeker'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () async {
                            if (!controller.lobby.enabled) {
                              await controller.updateLobbyConfig(enabled: true);
                            }
                            if (!ctx.mounted) return;
                            Navigator.of(ctx).pop();
                            controller.setActiveTool(
                              MapPlacementTool.seekerGroupGps,
                            );
                          },
                          icon: const Icon(Icons.place, size: 16),
                          label: const Text('Pick Seeker Map'),
                        ),
                        FilledButton.tonalIcon(
                          onPressed: () async {
                            if (!controller.lobby.enabled) {
                              await controller.updateLobbyConfig(enabled: true);
                            }
                            await controller.applyMockGpsToTeam(
                              PlayerRole.hider,
                            );
                          },
                          icon: const Icon(Icons.visibility, size: 16),
                          label: const Text('Mock -> Hider'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () async {
                            if (!controller.lobby.enabled) {
                              await controller.updateLobbyConfig(enabled: true);
                            }
                            if (!ctx.mounted) return;
                            Navigator.of(ctx).pop();
                            controller.setActiveTool(
                              MapPlacementTool.hiderGroupGps,
                            );
                          },
                          icon: const Icon(Icons.place, size: 16),
                          label: const Text('Pick Hider Map'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    ),
  );
}
