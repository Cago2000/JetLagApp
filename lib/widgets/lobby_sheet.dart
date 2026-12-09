import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/geo_models.dart';
import '../models/lobby_models.dart';
import '../state/game_controller.dart';

Future<void> showLobbySheet(BuildContext context, GameController controller) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) {
      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.88,
        minChildSize: 0.5,
        maxChildSize: 0.96,
        builder: (_, scrollController) {
          return ListenableBuilder(
            listenable: controller,
            builder: (context, _) {
              return ListView(
                controller: scrollController,
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                children: [
                  Row(
                    children: [
                      const Icon(Icons.groups, color: Color(0xFF0F766E)),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Lobby & Group GPS Sync',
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
                  LobbyPanel(
                    controller: controller,
                    showPickOnMap: true,
                    onPickedMapTool: () => Navigator.of(ctx).pop(),
                  ),
                ],
              );
            },
          );
        },
      );
    },
  );
}

class LobbyPanel extends StatefulWidget {
  const LobbyPanel({
    super.key,
    required this.controller,
    this.showPickOnMap = false,
    this.onPickedMapTool,
  });

  final GameController controller;
  final bool showPickOnMap;
  final VoidCallback? onPickedMapTool;

  @override
  State<LobbyPanel> createState() => _LobbyPanelState();
}

class _LobbyPanelState extends State<LobbyPanel> {
  late final TextEditingController _roomController;
  late final TextEditingController _nameController;
  late final TextEditingController _relayController;
  bool _joinModeSelected = false;
  bool _showRelayAdvanced = false;

  @override
  void initState() {
    super.initState();
    final lobby = widget.controller.lobby;
    _roomController = TextEditingController(text: lobby.roomCode);
    _nameController = TextEditingController(text: lobby.playerName);
    _relayController = TextEditingController(text: lobby.relayBaseUrl);
    _joinModeSelected = lobby.enabled && !lobby.isHost;
  }

  @override
  void didUpdateWidget(covariant LobbyPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final lobby = widget.controller.lobby;
    if (_roomController.text != lobby.roomCode &&
        !FocusScope.of(context).hasPrimaryFocus) {
      _roomController.text = lobby.roomCode;
    }
    if (_nameController.text != lobby.playerName &&
        !FocusScope.of(context).hasPrimaryFocus) {
      _nameController.text = lobby.playerName;
    }
    if (_relayController.text != lobby.relayBaseUrl &&
        !FocusScope.of(context).hasPrimaryFocus) {
      _relayController.text = lobby.relayBaseUrl;
    }
  }

  @override
  void dispose() {
    _roomController.dispose();
    _nameController.dispose();
    _relayController.dispose();
    super.dispose();
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Colors.red.shade700 : null,
      ),
    );
  }

  Future<void> _editManualGpsDialog(PlayerRole team) async {
    final current = team == PlayerRole.seeker
        ? widget.controller.effectiveSeekerGroupLocation
        : widget.controller.effectiveHiderGroupLocation;
    final fallback = current ??
        widget.controller.currentLocation ??
        widget.controller.activeGame.hidingStation ??
        const GeoPoint(47.3769, 8.5417);
    final latCtrl = TextEditingController(
      text: fallback.latitude.toStringAsFixed(6),
    );
    final lonCtrl = TextEditingController(
      text: fallback.longitude.toStringAsFixed(6),
    );

    final result = await showDialog<GeoPoint>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Set ${team == PlayerRole.seeker ? 'Seeker' : 'Hider'} Group GPS',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: latCtrl,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Latitude',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: lonCtrl,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Longitude',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final lat = double.tryParse(latCtrl.text.trim());
              final lon = double.tryParse(lonCtrl.text.trim());
              if (lat == null ||
                  lon == null ||
                  lat < -90 ||
                  lat > 90 ||
                  lon < -180 ||
                  lon > 180) {
                return;
              }
              Navigator.of(ctx).pop(GeoPoint(lat, lon));
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );

    latCtrl.dispose();
    lonCtrl.dispose();

    if (result != null) {
      await widget.controller.setGroupGpsManual(
        team: team,
        location: result,
        sender: _nameController.text.trim().isEmpty
            ? 'Manual'
            : _nameController.text.trim(),
        publishIfLive: true,
      );
      _showSnack(
        '${team == PlayerRole.seeker ? 'Seeker' : 'Hider'} group GPS updated.',
      );
    }
  }

  Future<void> _setTeamFromRealGps(PlayerRole team) async {
    await widget.controller.fetchCurrentLocation();
    final loc = widget.controller.currentLocation;
    if (loc == null) {
      _showSnack(
        'No device GPS fix available — try Mock or Map instead.',
        isError: true,
      );
      return;
    }
    await widget.controller.setGroupGpsManual(
      team: team,
      location: loc,
      sender: _nameController.text.trim().isEmpty
          ? 'Device GPS'
          : _nameController.text.trim(),
      publishIfLive: true,
    );
    _showSnack('${team.label} group GPS updated from current location.');
  }

  Future<void> _setTeamFromMockGps(PlayerRole team) async {
    await widget.controller.applyMockGpsToTeam(team);
    final pos = widget.controller.mockGpsLocation;
    _showSnack(
      'Set ${team.label} Group GPS to Mock (${pos.latitude.toStringAsFixed(4)}, ${pos.longitude.toStringAsFixed(4)}).',
    );
  }

  void _pickTeamOnMap(PlayerRole team) {
    widget.controller.setActiveTool(
      team == PlayerRole.seeker
          ? MapPlacementTool.seekerGroupGps
          : MapPlacementTool.hiderGroupGps,
    );
    widget.onPickedMapTool?.call();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final lobby = controller.lobby;
    final role = controller.activeGame.role;
    final seekerGps = lobby.seekerGroupGps;
    final hiderGps = lobby.hiderGroupGps;
    final hideHiderCoords = role == PlayerRole.seeker &&
        lobby.hideHiderPinFromSeeker &&
        !controller.debugRevealHiderToSeeker;
    final isHostMode = lobby.enabled ? lobby.isHost : !_joinModeSelected;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Multiplayer Lobby & 2-Group GPS',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: const Text(
                'Host a room or join a host to pull setup, pick Seekers/Hiders, and share team GPS.',
              ),
              value: lobby.enabled,
              onChanged: (val) => controller.updateLobbyConfig(
                enabled: val,
                isHost: val ? !_joinModeSelected : lobby.isHost,
              ),
            ),
            if (lobby.enabled) ...[
              const Divider(),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                    value: true,
                    icon: Icon(Icons.dns_outlined),
                    label: Text('Host Lobby'),
                  ),
                  ButtonSegment(
                    value: false,
                    icon: Icon(Icons.login),
                    label: Text('Join Lobby'),
                  ),
                ],
                selected: {isHostMode},
                onSelectionChanged: (sel) {
                  final nextHost = sel.first;
                  setState(() => _joinModeSelected = !nextHost);
                  controller.updateLobbyConfig(isHost: nextHost);
                },
              ),
              const SizedBox(height: 10),
              if (isHostMode) ...[
                Text(
                  'Configure region/stations/landmarks on this host device, then host & publish the room code for other devices.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _roomController,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(
                          labelText: 'Host Room Code',
                          hintText: 'Auto-generated if empty',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      onPressed: controller.isSyncingLobby
                          ? null
                          : () async {
                              final res = await controller.hostLobby(
                                roomCode: _roomController.text,
                              );
                              _roomController.text = controller.lobby.roomCode;
                              _showSnack(
                                res.isSuccess
                                    ? 'Hosting ${controller.lobby.roomCode} & published game setup!'
                                    : (res.errorMessage ?? 'Host failed'),
                                isError: !res.isSuccess,
                              );
                            },
                      icon: const Icon(Icons.cloud_upload, size: 16),
                      label: const Text('Host & Publish'),
                    ),
                    IconButton(
                      tooltip: 'Copy Room Code',
                      onPressed: lobby.roomCode.trim().isEmpty
                          ? null
                          : () {
                              Clipboard.setData(
                                ClipboardData(text: lobby.roomCode.trim()),
                              );
                              _showSnack('Copied room code ${lobby.roomCode}.');
                            },
                      icon: const Icon(Icons.copy, size: 18),
                    ),
                  ],
                ),
              ] else ...[
                Text(
                  'Enter the Host\'s Room Code to pull their region, train stations, and cached landmarks.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _roomController,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(
                          labelText: 'Host Room Code',
                          hintText: 'e.g. JET-4821',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      onPressed: controller.isSyncingLobby
                          ? null
                          : () async {
                              final res = await controller
                                  .joinLobbyAndPullSetup(_roomController.text);
                              _showSnack(
                                res.isSuccess
                                    ? 'Joined ${controller.lobby.roomCode} & loaded host setup!'
                                    : (res.errorMessage ?? 'Join failed'),
                                isError: !res.isSuccess,
                              );
                            },
                      icon: const Icon(Icons.download, size: 16),
                      label: const Text('Join & Pull Setup'),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              const Text(
                'Your Role',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              SegmentedButton<PlayerRole>(
                segments: const [
                  ButtonSegment(
                    value: PlayerRole.seeker,
                    icon: Icon(Icons.explore),
                    label: Text('Seekers'),
                  ),
                  ButtonSegment(
                    value: PlayerRole.hider,
                    icon: Icon(Icons.visibility_off),
                    label: Text('Hiders'),
                  ),
                ],
                selected: {role},
                onSelectionChanged: (sel) => controller.setRole(sel.first),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: 'Your Group / Device Label',
                  hintText: 'e.g. Seeker Van',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (val) =>
                    controller.updateLobbyConfig(playerName: val),
              ),
              const SizedBox(height: 6),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('GPS Question Evaluation'),
                subtitle: const Text(
                  'Evaluate questions using Seeker & Hider GPS.',
                ),
                value: lobby.autoAnswerEnabled,
                onChanged: (val) =>
                    controller.updateLobbyConfig(autoAnswerEnabled: val),
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('Hide Hider Pin from Seekers'),
                subtitle: const Text(
                  'Keep Hider GPS hidden on Seeker maps.',
                ),
                value: lobby.hideHiderPinFromSeeker,
                onChanged: (val) =>
                    controller.updateLobbyConfig(hideHiderPinFromSeeker: val),
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('Live HTTP Room Sync (every 20s)'),
                subtitle: const Text(
                  'Share GPS & game setup over room code using ntfy.sh relay.',
                ),
                value: lobby.liveSyncEnabled,
                onChanged: (val) async {
                  await controller.updateLobbyConfig(
                    roomCode: _roomController.text.trim().toUpperCase(),
                    liveSyncEnabled: val,
                  );
                },
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: controller.isSyncingLobby
                        ? null
                        : () async {
                            await controller.updateLobbyConfig(
                              roomCode:
                                  _roomController.text.trim().toUpperCase(),
                              playerName: _nameController.text.trim(),
                            );
                            final res = await controller.syncLobbyNow(
                              forcePoll: true,
                            );
                            if (res.isSuccess) {
                              _showSnack('Synced lobby room GPS.');
                            } else {
                              _showSnack(
                                res.errorMessage ?? 'Lobby sync failed',
                                isError: true,
                              );
                            }
                          },
                    icon: controller.isSyncingLobby
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.sync, size: 16),
                    label: const Text('Sync Now'),
                  ),
                  OutlinedButton.icon(
                    onPressed: controller.isSyncingLobby
                        ? null
                        : () async {
                            final res =
                                await controller.publishMyLocationToLobby();
                            if (res.isSuccess) {
                              _showSnack('Published your team GPS to lobby.');
                            } else {
                              _showSnack(
                                res.errorMessage ?? 'Failed to publish GPS',
                                isError: true,
                              );
                            }
                          },
                    icon: const Icon(Icons.my_location, size: 16),
                    label: const Text('Push My GPS'),
                  ),
                  if (isHostMode)
                    OutlinedButton.icon(
                      onPressed: controller.isSyncingLobby
                          ? null
                          : () async {
                              final res =
                                  await controller.publishGameSetupToLobby();
                              _showSnack(
                                res.isSuccess
                                    ? 'Updated shared setup in ${controller.lobby.roomCode}.'
                                    : (res.errorMessage ?? 'Share failed'),
                                isError: !res.isSuccess,
                              );
                            },
                      icon: const Icon(Icons.upload, size: 16),
                      label: const Text('Update Setup'),
                    )
                  else
                    OutlinedButton.icon(
                      onPressed: controller.isSyncingLobby
                          ? null
                          : () async {
                              final res =
                                  await controller.pullGameSetupFromLobby();
                              _showSnack(
                                res.isSuccess
                                    ? 'Pulled host setup from lobby!'
                                    : (res.errorMessage ?? 'Pull failed'),
                                isError: !res.isSuccess,
                              );
                            },
                      icon: const Icon(Icons.download, size: 16),
                      label: const Text('Pull Host Setup'),
                    ),
                ],
              ),
              if (controller.lobbySyncError != null) ...[
                const SizedBox(height: 8),
                Text(
                  controller.lobbySyncError!,
                  style: TextStyle(color: Colors.red.shade700, fontSize: 12),
                ),
              ],
              const SizedBox(height: 12),
              _GroupGpsTile(
                title: 'Seeker Group GPS',
                color: Colors.blue.shade800,
                reading: seekerGps,
                hideCoordinates: false,
                showPickOnMap: widget.showPickOnMap,
                onUseMyGps: () => _setTeamFromRealGps(PlayerRole.seeker),
                onUseMockGps: () => _setTeamFromMockGps(PlayerRole.seeker),
                onPickOnMap: () => _pickTeamOnMap(PlayerRole.seeker),
                onEditManual: () => _editManualGpsDialog(PlayerRole.seeker),
              ),
              const SizedBox(height: 8),
              _GroupGpsTile(
                title: 'Hider Group GPS',
                color: Colors.green.shade700,
                reading: hiderGps,
                hideCoordinates: hideHiderCoords,
                showPickOnMap: widget.showPickOnMap,
                onUseMyGps: () => _setTeamFromRealGps(PlayerRole.hider),
                onUseMockGps: () => _setTeamFromMockGps(PlayerRole.hider),
                onPickOnMap: () => _pickTeamOnMap(PlayerRole.hider),
                onEditManual: () => _editManualGpsDialog(PlayerRole.hider),
              ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () =>
                      setState(() => _showRelayAdvanced = !_showRelayAdvanced),
                  icon: Icon(
                    _showRelayAdvanced
                        ? Icons.expand_less
                        : Icons.expand_more,
                    size: 16,
                  ),
                  label: const Text('Relay Server (Advanced)'),
                ),
              ),
              if (_showRelayAdvanced) ...[
                TextField(
                  controller: _relayController,
                  decoration: const InputDecoration(
                    labelText: 'HTTP Pub/Sub Relay URL',
                    hintText: GameLobbyState.defaultRelayBaseUrl,
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onSubmitted: (val) =>
                      controller.updateLobbyConfig(relayBaseUrl: val.trim()),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _GroupGpsTile extends StatelessWidget {
  const _GroupGpsTile({
    required this.title,
    required this.color,
    required this.reading,
    required this.hideCoordinates,
    required this.showPickOnMap,
    required this.onUseMyGps,
    required this.onUseMockGps,
    required this.onPickOnMap,
    required this.onEditManual,
  });

  final String title;
  final Color color;
  final GroupGpsReading? reading;
  final bool hideCoordinates;
  final bool showPickOnMap;
  final VoidCallback onUseMyGps;
  final VoidCallback onUseMockGps;
  final VoidCallback onPickOnMap;
  final VoidCallback onEditManual;

  @override
  Widget build(BuildContext context) {
    final loc = reading?.location;
    final subtitle = loc == null
        ? 'No GPS fix yet'
        : hideCoordinates
        ? 'Hidden from Seekers'
        : '${loc.latitude.toStringAsFixed(5)}, ${loc.longitude.toStringAsFixed(5)}'
            '${reading!.updatedBy.isNotEmpty ? ' · ${reading!.updatedBy}' : ''}';

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.25)),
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
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                        color: color,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: const TextStyle(fontSize: 11),
                    ),
                  ],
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
              if (showPickOnMap)
                TextButton.icon(
                  onPressed: onPickOnMap,
                  icon: const Icon(Icons.place, size: 14),
                  label: const Text('Pick Map'),
                ),
              TextButton(
                onPressed: onUseMyGps,
                child: const Text('GPS'),
              ),
              TextButton(
                onPressed: onEditManual,
                child: const Text('Set'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
