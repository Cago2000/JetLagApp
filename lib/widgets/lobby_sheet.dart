import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/lobby_invite.dart';
import '../models/lobby_models.dart';
import '../state/game_controller.dart';
import 'lobby_invite_sheet.dart';
import 'map_hud_widgets.dart';

/// Bottom spacer that subscribes ONLY itself to keyboard `viewInsets` so
/// typing/opening the IME does not rebuild outer sheets or lists.
class _ModalKeyboardSpacer extends StatelessWidget {
  const _ModalKeyboardSpacer({this.extra = 16});

  final double extra;

  @override
  Widget build(BuildContext context) {
    final insetBottom = MediaQuery.viewInsetsOf(context).bottom;
    final viewBottom = MediaQuery.viewPaddingOf(context).bottom;
    final systemBottom = insetBottom > 0 ? 0.0 : viewBottom;
    return SizedBox(height: insetBottom + systemBottom + extra);
  }
}

Future<void> showLobbySheet(BuildContext context, GameController controller) {
  final isJetLag = isJetLagHudTheme(Theme.of(context));
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: isJetLag ? jetLagNavyColor : null,
    builder: (ctx) {
      Widget buildSheet(BuildContext sheetCtx) => DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.88,
            minChildSize: 0.5,
            maxChildSize: 0.96,
            builder: (_, scrollController) {
              return ListenableBuilder(
                listenable: controller,
                builder: (context, _) {
                  final dark = Theme.of(context).brightness == Brightness.dark;
                  return ListView(
                    controller: scrollController,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.groups,
                            color: dark
                                ? Colors.white
                                : Theme.of(ctx).colorScheme.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Lobby',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: dark ? Colors.white : null,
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
                        embedInCard: false,
                      ),
                      const _ModalKeyboardSpacer(extra: 24),
                    ],
                  );
                },
              );
            },
          );
      return isJetLag
          ? JetLagDarkBlueScope(
              cardColor: const Color(0xFF283A4E),
              child: Builder(builder: buildSheet),
            )
          : buildSheet(ctx);
    },
  );
}

class LobbyPanel extends StatefulWidget {
  const LobbyPanel({
    super.key,
    required this.controller,
    this.showRoomCodeSection = true,
    this.embedInCard = true,
    this.onLeftLobby,
  });

  final GameController controller;
  final bool showRoomCodeSection;
  final bool embedInCard;
  final VoidCallback? onLeftLobby;

  @override
  State<LobbyPanel> createState() => _LobbyPanelState();
}

class _LobbyPanelState extends State<LobbyPanel> {
  late final TextEditingController _roomController;
  late final TextEditingController _nameController;
  late final FocusNode _nameFocusNode;
  Timer? _nameSyncDebounce;

  @override
  void initState() {
    super.initState();
    final lobby = widget.controller.lobby;
    _roomController = TextEditingController(text: lobby.roomCode);
    _nameController = TextEditingController(text: lobby.playerName);
    _nameFocusNode = FocusNode()..addListener(_handleNameFocusChange);
  }

  void _handleNameFocusChange() {
    if (_nameFocusNode.hasFocus || widget.controller.isPlayerNameLocked) return;
    _nameSyncDebounce?.cancel();
    _nameSyncDebounce = null;
    final trimmed = _nameController.text.trim();
    if (_nameController.text != trimmed) {
      _nameController.text = trimmed;
    }
    unawaited(_commitNameAndPublish(trimmed));
  }

  Future<void> _commitNameAndPublish(String name) async {
    await widget.controller.updateLobbyConfig(playerName: name);
    final lobby = widget.controller.lobby;
    if (lobby.enabled &&
        lobby.liveSyncEnabled &&
        lobby.roomCode.trim().isNotEmpty) {
      await widget.controller.publishLobbyPresence();
    }
  }

  void _scheduleNamePresencePublish() {
    _nameSyncDebounce?.cancel();
    final lobby = widget.controller.lobby;
    if (!lobby.enabled ||
        !lobby.liveSyncEnabled ||
        lobby.roomCode.trim().isEmpty) {
      return;
    }
    _nameSyncDebounce = Timer(const Duration(milliseconds: 600), () {
      if (!mounted) return;
      final current = widget.controller.lobby;
      if (current.enabled &&
          current.liveSyncEnabled &&
          current.roomCode.trim().isNotEmpty) {
        unawaited(widget.controller.publishLobbyPresence());
      }
    });
  }

  @override
  void didUpdateWidget(covariant LobbyPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final lobby = widget.controller.lobby;
    if (_roomController.text != lobby.roomCode &&
        !FocusScope.of(context).hasPrimaryFocus) {
      _roomController.text = lobby.roomCode;
    }
    if (_nameController.text != lobby.playerName && !_nameFocusNode.hasFocus) {
      _nameController.text = lobby.playerName;
    }
  }

  @override
  void dispose() {
    final hadPendingPublish = _nameSyncDebounce?.isActive ?? false;
    _nameSyncDebounce?.cancel();
    _nameFocusNode.removeListener(_handleNameFocusChange);
    _nameFocusNode.dispose();
    if (hadPendingPublish) {
      final lobby = widget.controller.lobby;
      if (lobby.enabled &&
          lobby.liveSyncEnabled &&
          lobby.roomCode.trim().isNotEmpty) {
        unawaited(widget.controller.publishLobbyPresence());
      }
    }
    _roomController.dispose();
    _nameController.dispose();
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

  Future<void> _joinFromInput(String raw) async {
    final controller = widget.controller;
    final parsed = LobbyInvite.tryParseString(raw);
    if (parsed != null && parsed.relayBaseUrl != null) {
      await controller.updateLobbyConfig(relayBaseUrl: parsed.relayBaseUrl);
    }
    final res = await controller.joinLobbyAndPullSetup(parsed?.roomCode ?? raw);
    if (res.isSuccess) {
      _roomController.text = controller.lobby.roomCode;
    }
    _showSnack(
      res.isSuccess
          ? 'Joined room ${controller.lobby.roomCode}!'
          : (res.errorMessage ?? 'Join failed'),
      isError: !res.isSuccess,
    );
  }

  Future<void> _toggleMyGps(bool enabled, PlayerRole team) async {
    final controller = widget.controller;
    await controller.setGpsSharingEnabled(enabled);
    if (!enabled) {
      _showSnack('GPS sharing turned off.');
      return;
    }
    if (controller.currentLocation == null) {
      final reason = controller.locationError ??
          'No device GPS fix available — enable location permissions or use Debug Mock GPS.';
      await controller.setGpsSharingEnabled(false);
      _showSnack(reason, isError: true);
      return;
    }
    _showSnack('GPS enabled for ${team.label} team.');
  }

  Future<void> _confirmEndGame(BuildContext context) async {
    final rounds = widget.controller.roundHistory.length;
    final detail = rounds == 0
        ? 'No completed rounds have been recorded yet. Ending the game will close the lobby.'
        : 'All players will see the Top ${rounds >= 3 ? 3 : rounds} podium and the lobby will be closed.';
    final nav = Navigator.of(context);
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(
          Icons.warning_amber_rounded,
          color: Theme.of(ctx).brightness == Brightness.dark
              ? Colors.red.shade300
              : Colors.red.shade700,
          size: 32,
        ),
        title: const Text('End Game?'),
        content: Text(detail),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.red.shade700,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('End Game'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (!widget.embedInCard && nav.canPop()) {
      nav.pop();
    }
    await widget.controller.endGameAndDeleteFromRelay();
  }

  Future<void> _confirmEndRound(BuildContext context) async {
    final controller = widget.controller;
    final roundNum = controller.roundNumber;
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(
          Icons.warning_amber_rounded,
          color: Theme.of(ctx).brightness == Brightness.dark
              ? Colors.red.shade300
              : Colors.red.shade700,
          size: 32,
        ),
        title: Text('End Round $roundNum?'),
        content: Text(
          'Are you sure you want to end Round $roundNum?\n\n'
          'Current questions, curses, and the hiding zone will be cleared once the Hider enters any time bonus, teams will be rotated round-robin, and everyone will return to the Lobby for Round ${roundNum + 1}.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.red.shade700,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (!widget.embedInCard && nav.canPop()) {
      nav.pop();
    }
    final res = await controller.beginRoundOverTimeBonus(
      baseElapsedSeconds: controller.effectiveRunElapsedSeconds,
    );
    if (!res.isSuccess &&
        controller.phase != GamePhase.endingRound &&
        controller.phase != GamePhase.lobby) {
      messenger?.showSnackBar(
        SnackBar(
          content: Text(res.errorMessage ?? 'Could not end round.'),
          backgroundColor: Colors.red.shade700,
        ),
      );
    }
  }

  Future<void> _confirmLeaveLobby(BuildContext context) async {
    final lobby = widget.controller.lobby;
    final room = lobby.roomCode;
    final isHost = lobby.isHost;
    final nav = Navigator.of(context);
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(
          Icons.logout,
          color: Theme.of(ctx).brightness == Brightness.dark
              ? Colors.red.shade300
              : Colors.red.shade700,
          size: 30,
        ),
        title: const Text('Leave Lobby?'),
        content: Text(
          isHost
              ? (room.isEmpty
                  ? 'Leave this lobby and stop push notifications? The lobby will stay open.'
                  : 'Leave lobby $room and stop push notifications? The lobby will stay open even when empty.')
              : (room.isEmpty
                  ? 'Leave this lobby and stop push notifications?'
                  : 'Leave lobby $room and stop push notifications?'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.red.shade700,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Leave Lobby'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (!widget.embedInCard && nav.canPop()) {
      nav.pop();
    }
    await widget.controller.leaveLobby();
    widget.onLeftLobby?.call();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final lobby = controller.lobby;
    final role = controller.activeGame.role;
    final myTeamGps = role == PlayerRole.seeker
        ? lobby.seekerGroupGps
        : lobby.hiderGroupGps;
    final isHostMode = lobby.isHost;
    final canEditRoomCode = isHostMode && !controller.isRoomCodeLocked;
    final canEditPlayerName = !controller.isPlayerNameLocked;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    InputDecoration buildLobbyFieldDecoration({
      required String labelText,
      required String hintText,
      required bool enabled,
      String? counterText,
    }) {
      final mutedBorderColor = isDark
          ? Colors.white.withValues(alpha: 0.16)
          : Colors.black.withValues(alpha: 0.18);
      final mutedLabelColor = isDark
          ? Colors.white.withValues(alpha: 0.45)
          : Theme.of(context).disabledColor;
      return InputDecoration(
        labelText: labelText,
        labelStyle: enabled
            ? (isDark ? const TextStyle(color: Color(0xFFD1D5DB)) : null)
            : TextStyle(color: mutedLabelColor),
        hintText: hintText,
        counterText: counterText,
        filled: true,
        fillColor: enabled
            ? (isDark
                ? const Color(0xFF283A4E)
                : Theme.of(context).colorScheme.surface)
            : (isDark
                ? const Color(0xFF1A2634)
                : Theme.of(context)
                    .colorScheme
                    .surfaceContainerHighest
                    .withValues(alpha: 0.55)),
        border: const OutlineInputBorder(),
        disabledBorder: OutlineInputBorder(
          borderSide: BorderSide(color: mutedBorderColor),
        ),
        isDense: true,
      );
    }

    TextStyle? lobbyFieldStyle(bool enabled) {
      if (!enabled) {
        return TextStyle(
          color: isDark
              ? Colors.white.withValues(alpha: 0.48)
              : Theme.of(context).disabledColor,
        );
      }
      return isDark ? const TextStyle(color: Colors.white) : null;
    }

    final content = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.showRoomCodeSection) ...[
              if (isHostMode) ...[
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _roomController,
                        enabled: canEditRoomCode,
                        readOnly: !canEditRoomCode,
                        keyboardType: TextInputType.visiblePassword,
                        textCapitalization: TextCapitalization.characters,
                        autocorrect: false,
                        enableSuggestions: false,
                        maxLength: 14,
                        style: lobbyFieldStyle(canEditRoomCode),
                        decoration: buildLobbyFieldDecoration(
                          labelText: 'Room Code',
                          hintText: 'e.g. K7M2QX9TPA',
                          enabled: canEditRoomCode,
                          counterText: '',
                        ),
                        onSubmitted: !canEditRoomCode
                            ? null
                            : (val) async {
                                final res =
                                    await controller.changeHostRoomCode(val);
                                _roomController.text =
                                    controller.lobby.roomCode;
                                _showSnack(
                                  res.isSuccess
                                      ? 'Room code updated to ${controller.lobby.roomCode}.'
                                      : (res.errorMessage ??
                                          'Could not update room code'),
                                  isError: !res.isSuccess,
                                );
                              },
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: 'Show Invite QR Code',
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints.tightFor(
                        width: 36,
                        height: 36,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: lobby.roomCode.trim().isEmpty
                          ? null
                          : () => showLobbyInviteSheet(context, controller),
                      icon: const Icon(Icons.qr_code_2, size: 22),
                    ),
                    if (canEditRoomCode)
                      IconButton(
                        tooltip: 'Generate New Room Code',
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints.tightFor(
                          width: 36,
                          height: 36,
                        ),
                        padding: EdgeInsets.zero,
                        onPressed: controller.isSyncingLobby
                            ? null
                            : () async {
                                final res =
                                    await controller.changeHostRoomCode('');
                                _roomController.text =
                                    controller.lobby.roomCode;
                                _showSnack(
                                  res.isSuccess
                                      ? 'New room code: ${controller.lobby.roomCode}.'
                                      : (res.errorMessage ??
                                          'Could not update room code'),
                                  isError: !res.isSuccess,
                                );
                              },
                        icon: const Icon(Icons.refresh, size: 20),
                      ),
                  ],
                ),
              ] else ...[
                if (canEditRoomCode) ...[
                  Text(
                    'Connected room code. Enter another code to switch rooms.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                ],
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _roomController,
                        enabled: canEditRoomCode,
                        readOnly: !canEditRoomCode,
                        keyboardType: TextInputType.visiblePassword,
                        textCapitalization: TextCapitalization.characters,
                        autocorrect: false,
                        enableSuggestions: false,
                        maxLength: 500,
                        style: lobbyFieldStyle(canEditRoomCode),
                        decoration: buildLobbyFieldDecoration(
                          labelText: 'Room Code',
                          hintText: 'e.g. K7M2QX9TPA',
                          enabled: canEditRoomCode,
                          counterText: '',
                        ),
                        onSubmitted: canEditRoomCode ? _joinFromInput : null,
                      ),
                    ),
                    if (canEditRoomCode) ...[
                      const SizedBox(width: 6),
                      FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                        ),
                        onPressed: controller.isSyncingLobby
                            ? null
                            : () => _joinFromInput(_roomController.text),
                        icon: const Icon(Icons.login, size: 16),
                        label: const Text('Join', maxLines: 1, softWrap: false),
                      ),
                    ],
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: 'Show Invite QR Code',
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints.tightFor(
                        width: 36,
                        height: 36,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: lobby.roomCode.trim().isEmpty
                          ? null
                          : () => showLobbyInviteSheet(context, controller),
                      icon: const Icon(Icons.qr_code_2, size: 22),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
            ],
            TextField(
                controller: _nameController,
                focusNode: _nameFocusNode,
                enabled: canEditPlayerName,
                style: lobbyFieldStyle(canEditPlayerName),
                decoration: buildLobbyFieldDecoration(
                  labelText: 'Your Player Name',
                  hintText: 'e.g. Alex',
                  enabled: canEditPlayerName,
                ),
                onChanged: canEditPlayerName
                    ? (val) {
                        controller.updateLobbyConfig(playerName: val);
                        _scheduleNamePresencePublish();
                      }
                    : null,
                onSubmitted: canEditPlayerName
                    ? (val) async {
                        _nameSyncDebounce?.cancel();
                        await _commitNameAndPublish(val.trim());
                      }
                    : null,
              ),
              const SizedBox(height: 12),
              LobbyTeamRosterSection(
                controller: controller,
                allowRoleSwitch: !controller.isTeamsLocked,
              ),
              const SizedBox(height: 12),
              LobbyRoundHistorySection(controller: controller),
              if (controller.lobbySyncError != null) ...[
                const SizedBox(height: 8),
                Text(
                  controller.lobbySyncError!,
                  style: TextStyle(
                    color: isDark ? Colors.red.shade300 : Colors.red.shade700,
                    fontSize: 12,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Theme.of(context)
                      .colorScheme
                      .surfaceContainerHighest
                      .withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      myTeamGps != null
                          ? Icons.gps_fixed
                          : Icons.gps_not_fixed,
                      color: (controller.gpsSharingEnabled || myTeamGps != null)
                          ? const Color(0xFFF57A3C)
                          : Theme.of(context).colorScheme.outline,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'GPS',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                              color: Theme.of(context).colorScheme.onSurface,
                            ),
                          ),
                          Text(
                            myTeamGps != null
                                ? '${myTeamGps.location.latitude.toStringAsFixed(5)}, ${myTeamGps.location.longitude.toStringAsFixed(5)}'
                                : 'Share your location with the ${role.label} team.',
                            maxLines: myTeamGps != null ? 1 : 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (controller.isLocating)
                      const Padding(
                        padding: EdgeInsets.only(right: 8),
                        child: SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    Switch(
                      value: controller.gpsSharingEnabled,
                      onChanged: controller.isLocating
                          ? null
                          : (v) => _toggleMyGps(v, role),
                    ),
                  ],
                ),
              ),
              if (controller.phase == GamePhase.playing) ...[
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.red.shade700,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                    ),
                    onPressed: () => _confirmEndRound(context),
                    icon: const Icon(Icons.flag, size: 18),
                    label: const Text('End round'),
                  ),
                ),
              ],
              if (lobby.enabled) ...[
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: isDark
                          ? Colors.orange.shade200
                          : Colors.orange.shade900,
                      side: BorderSide(
                        color: isDark
                            ? Colors.orange.shade300.withValues(alpha: 0.6)
                            : Colors.orange.shade700.withValues(alpha: 0.6),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                    ),
                    onPressed: () => _confirmLeaveLobby(context),
                    icon: const Icon(Icons.logout, size: 18),
                    label: const Text('Leave Lobby'),
                  ),
                ),
              ],
              if ((isHostMode || !lobby.enabled) &&
                  controller.phase == GamePhase.lobby &&
                  (controller.activeGame.roundHistory.isNotEmpty ||
                      controller.activeGame.roundNumber > 1)) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHighest
                        .withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.flag_outlined,
                        color: isDark
                            ? Colors.red.shade300
                            : Colors.red.shade700,
                        size: 20,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Game Session',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                                color: Theme.of(context).colorScheme.onSurface,
                              ),
                            ),
                            Text(
                              'Finish game & show top 3 runs',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.red.shade700,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                        ),
                        onPressed: () => _confirmEndGame(context),
                        child: const Text('End Game'),
                      ),
                    ],
                  ),
                ),
              ],
          ],
        );

    if (!widget.embedInCard) {
      return Padding(
        padding: const EdgeInsets.only(top: 4),
        child: content,
      );
    }

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: content,
      ),
    );
  }
}

/// Lists all lobby players grouped into Hiders and Seekers teams.
class LobbyTeamRosterSection extends StatelessWidget {
  const LobbyTeamRosterSection({
    super.key,
    required this.controller,
    this.allowRoleSwitch = true,
  });

  final GameController controller;
  final bool allowRoleSwitch;

  @override
  Widget build(BuildContext context) {
    final hiders = controller.hiderPlayers;
    final seekers = controller.seekerPlayers;
    final myRole = controller.activeGame.role;
    final myId = controller.localPlayerId;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TeamRosterBox(
          title: 'Hider Team',
          color: Theme.of(context).brightness == Brightness.dark
              ? Colors.green.shade300
              : Colors.green.shade700,
          players: hiders,
          localPlayerId: myId,
          isMyTeam: myRole == PlayerRole.hider,
          highlightLeadHider: true,
          onJoinTeam: allowRoleSwitch
              ? () => controller.setRole(PlayerRole.hider)
              : null,
          joinLabel: 'Join Hiders',
        ),
        const SizedBox(height: 8),
        _TeamRosterBox(
          title: 'Seeker Team',
          color: Theme.of(context).brightness == Brightness.dark
              ? Colors.blue.shade300
              : Colors.blue.shade800,
          players: seekers,
          localPlayerId: myId,
          isMyTeam: myRole == PlayerRole.seeker,
          highlightLeadHider: false,
          onJoinTeam: allowRoleSwitch
              ? () => controller.setRole(PlayerRole.seeker)
              : null,
          joinLabel: 'Join Seekers',
        ),
      ],
    );
  }
}

/// Lists completed rounds ranked from longest hiding time to shortest, plus
/// the currently active round if running.
class LobbyRoundHistorySection extends StatelessWidget {
  const LobbyRoundHistorySection({
    super.key,
    required this.controller,
  });

  final GameController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller.clockTickListenable,
      builder: (context, _) => _buildLeaderboard(context),
    );
  }

  Widget _buildLeaderboard(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark ||
        isJetLagHudTheme(theme);
    final colorScheme = theme.colorScheme;
    final game = controller.activeGame;
    final isLiveRound =
        (game.phase == GamePhase.selectingZone ||
            game.phase == GamePhase.playing) &&
        controller.isRoundTimerRunning;
    final rankedEntries = <({
      int roundNumber,
      List<String> hiderTeamNames,
      int durationSeconds,
      bool isLive,
    })>[
      for (final r in controller.roundHistory)
        (
          roundNumber: r.roundNumber,
          hiderTeamNames: r.hiderTeamNames,
          durationSeconds: r.durationSeconds,
          isLive: false,
        ),
      if (isLiveRound)
        (
          roundNumber: game.roundNumber,
          hiderTeamNames: controller.lobby.hiderPlayers
              .map((p) => p.displayName)
              .toList(),
          durationSeconds: controller.effectiveRunElapsedSeconds,
          isLive: true,
        ),
    ]..sort((a, b) {
        final byDuration = b.durationSeconds.compareTo(a.durationSeconds);
        return byDuration != 0
            ? byDuration
            : a.roundNumber.compareTo(b.roundNumber);
      });
    final totalRoundsCount = rankedEntries.length;
    final accentColor = isDark ? const Color(0xFFF57A3C) : colorScheme.primary;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.20)
        : colorScheme.outlineVariant;
    final fillColor = isDark
        ? jetLagLightBlueTagColor.withValues(alpha: 0.45)
        : colorScheme.surfaceContainerHighest.withValues(alpha: 0.55);

    var currentRank = 1;

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: fillColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.emoji_events_outlined, size: 15, color: accentColor),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Leaderboard',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                    color: isDark ? Colors.white : colorScheme.onSurface,
                  ),
                ),
              ),
              if (totalRoundsCount > 0)
                Text(
                  '$totalRoundsCount ${totalRoundsCount == 1 ? 'round' : 'rounds'}',
                  style: TextStyle(
                    fontSize: 11,
                    color: isDark
                        ? Colors.white70
                        : colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (rankedEntries.isEmpty)
            Text(
              'No completed rounds yet.',
              style: TextStyle(
                fontSize: 12,
                color: isDark ? Colors.white70 : colorScheme.onSurfaceVariant,
              ),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: SingleChildScrollView(
                primary: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < rankedEntries.length; i++) ...[
                      _RoundHistoryRow(
                        rank: i == 0 ||
                                rankedEntries[i].durationSeconds !=
                                    rankedEntries[i - 1].durationSeconds
                            ? (currentRank = i + 1)
                            : currentRank,
                        roundNumber: rankedEntries[i].roundNumber,
                        hiderNames: rankedEntries[i].hiderTeamNames,
                        durationText: JetLagGame.formatRoundDuration(
                          rankedEntries[i].durationSeconds,
                        ),
                        isDark: isDark,
                        accentColor: accentColor,
                        isLive: rankedEntries[i].isLive,
                      ),
                      if (i < rankedEntries.length - 1)
                        const SizedBox(height: 4),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _RoundHistoryRow extends StatelessWidget {
  const _RoundHistoryRow({
    required this.rank,
    required this.roundNumber,
    required this.hiderNames,
    required this.durationText,
    required this.isDark,
    required this.accentColor,
    this.isLive = false,
  });

  final int rank;
  final int roundNumber;
  final List<String> hiderNames;
  final String durationText;
  final bool isDark;
  final Color accentColor;
  final bool isLive;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final teamText =
        hiderNames.isEmpty ? 'No players listed' : hiderNames.join(', ');
    final secondaryColor =
        isDark ? Colors.white70 : colorScheme.onSurfaceVariant;
    final primaryColor = isDark ? Colors.white : colorScheme.onSurface;
    final isFirst = rank == 1;

    final (IconData icon, Color rankColor, String badgeLabel) = switch (rank) {
      1 => (
          Icons.emoji_events,
          isDark ? Colors.amber.shade300 : Colors.amber.shade800,
          '#1',
        ),
      2 => (
          Icons.military_tech,
          isDark ? const Color(0xFFD0D7E2) : Colors.blueGrey.shade600,
          '#2',
        ),
      3 => (
          Icons.military_tech,
          isDark ? const Color(0xFFE09F67) : Colors.brown.shade600,
          '#3',
        ),
      _ => (
          Icons.flag_outlined,
          secondaryColor,
          '#$rank',
        ),
    };
    final timeColor = isLive
        ? accentColor
        : (isFirst ? rankColor : primaryColor);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: isFirst ? rankColor.withValues(alpha: 0.12) : null,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isFirst
              ? rankColor.withValues(alpha: 0.35)
              : Colors.transparent,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 54,
            child: Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 16, color: rankColor),
                    const SizedBox(width: 4),
                    Text(
                      badgeLabel,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 11,
                        color: rankColor,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        'Round $roundNumber',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                          color: isLive ? accentColor : primaryColor,
                        ),
                      ),
                    ),
                    if (isLive) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: accentColor.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(
                            color: accentColor.withValues(alpha: 0.55),
                          ),
                        ),
                        child: Text(
                          'LIVE',
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w800,
                            color: accentColor,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 1),
                Text(
                  teamText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: secondaryColor,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Icon(Icons.timer_outlined, size: 13, color: timeColor),
          const SizedBox(width: 4),
          Text(
            durationText,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 12,
              color: timeColor,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _TeamRosterBox extends StatelessWidget {
  const _TeamRosterBox({
    required this.title,
    required this.color,
    required this.players,
    required this.localPlayerId,
    required this.isMyTeam,
    required this.highlightLeadHider,
    required this.joinLabel,
    this.onJoinTeam,
  });

  final String title;
  final Color color;
  final List<LobbyPlayer> players;
  final String localPlayerId;
  final bool isMyTeam;
  final bool highlightLeadHider;
  final String joinLabel;
  final VoidCallback? onJoinTeam;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isMyTeam ? 0.10 : 0.04),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: color.withValues(alpha: isMyTeam ? 0.6 : 0.25),
          width: isMyTeam ? 1.6 : 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '$title (${players.length})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    color: color,
                  ),
                ),
              ),
              if (isMyTeam)
                Chip(
                  avatar: Icon(Icons.check, size: 14, color: color),
                  label: Text(
                    'Your Team',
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
              else if (onJoinTeam != null)
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    minimumSize: const Size(0, 30),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: onJoinTeam,
                  child: Text(
                    joinLabel,
                    maxLines: 1,
                    softWrap: false,
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          if (players.isEmpty)
            Text(
              'No players yet',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontStyle: FontStyle.italic,
                  ),
            )
          else
            for (var i = 0; i < players.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Icon(
                      players[i].hasGps
                          ? Icons.gps_fixed
                          : Icons.gps_not_fixed,
                      size: 14,
                      color: players[i].hasGps
                          ? color
                          : Theme.of(context).colorScheme.outline,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        players[i].id == localPlayerId
                            ? '${players[i].displayName} (You)'
                            : players[i].displayName,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: players[i].id == localPlayerId
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (players[i].isHost) ...[
                      const SizedBox(width: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.teal.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          'Host',
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                    if (highlightLeadHider && i == 0) ...[
                      const SizedBox(width: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.amber.withValues(alpha: 0.22),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          'Zone Picker',
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

/// Displays a team's shared group GPS status, role selector, and update actions.
class LobbyGroupGpsTile extends StatelessWidget {
  const LobbyGroupGpsTile({
    super.key,
    required this.title,
    required this.color,
    required this.reading,
    required this.hideCoordinates,
    required this.isMyRole,
    required this.showUseMock,
    required this.showPickOnMap,
    required this.onSelectRole,
    required this.onUseMyGps,
    required this.onUseMockGps,
    required this.onPickOnMap,
  });

  final String title;
  final Color color;
  final GroupGpsReading? reading;
  final bool hideCoordinates;
  final bool isMyRole;
  final bool showUseMock;
  final bool showPickOnMap;
  final VoidCallback? onSelectRole;
  final VoidCallback onUseMyGps;
  final VoidCallback onUseMockGps;
  final VoidCallback onPickOnMap;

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
              if (showUseMock)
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
            ],
          ),
        ],
      ),
    );
  }
}
