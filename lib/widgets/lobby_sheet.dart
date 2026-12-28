import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../models/lobby_invite.dart';
import '../state/game_controller.dart';
import 'game_info_popup.dart';
import 'lobby_invite_sheet.dart';
import 'lobby_round_history_section.dart';
import 'lobby_team_roster_section.dart';
import 'ui_kit.dart';

export 'lobby_group_gps_tile.dart' show LobbyGroupGpsTile;
export 'lobby_round_history_section.dart' show LobbyRoundHistorySection;
export 'lobby_team_roster_section.dart' show LobbyTeamRosterSection;

Future<void> showLobbySheet(BuildContext context, GameController controller) {
  return showThemedBottomSheet<void>(
    context: context,
    cardColor: JetLagPalette.navyElevated,
    builder: (ctx) => DraggableScrollableSheet(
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
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
              children: [
                const SheetDragHandle(),
                SheetHeaderRow(
                  icon: Icons.groups,
                  title: 'Lobby',
                  titleTrailing: IconButton(
                    key: const Key('lobby_game_info_btn'),
                    tooltip: 'Game Information',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints.tightFor(
                      width: 30,
                      height: 30,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: () => showGameInfoPopup(context, controller),
                    icon: const Icon(Icons.info_outline, size: 19),
                  ),
                  onClose: () => Navigator.of(ctx).pop(),
                ),
                const SizedBox(height: 8),
                LobbyPanel(
                  controller: controller,
                  embedInCard: false,
                ),
                const KeyboardInsetSpacer(extra: 24),
              ],
            );
          },
        );
      },
    ),
  );
}

class LobbyPanel extends StatefulWidget {
  const LobbyPanel({
    super.key,
    required this.controller,
    this.embedInCard = true,
    this.onLeftLobby,
  });

  final GameController controller;
  final bool embedInCard;
  final VoidCallback? onLeftLobby;

  @override
  State<LobbyPanel> createState() => _LobbyPanelState();
}

class _LobbyPanelState extends State<LobbyPanel> {
  late final TextEditingController _roomController;
  late final TextEditingController _relayController;
  late final TextEditingController _nameController;
  late final FocusNode _relayFocusNode;
  late final FocusNode _nameFocusNode;
  Timer? _nameSyncDebounce;
  String? _relayValidationError;

  @override
  void initState() {
    super.initState();
    final lobby = widget.controller.lobby;
    _roomController = TextEditingController(text: lobby.roomCode);
    _relayController = TextEditingController(text: lobby.relayBaseUrl);
    _nameController = TextEditingController(text: lobby.playerName);
    _relayFocusNode = FocusNode();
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
    if (_relayController.text != lobby.relayBaseUrl &&
        !_relayFocusNode.hasFocus) {
      _relayController.text = lobby.relayBaseUrl;
    }
    if (_nameController.text != lobby.playerName && !_nameFocusNode.hasFocus) {
      _nameController.text = lobby.playerName;
    }
  }

  @override
  void dispose() {
    final hadPendingPublish = _nameSyncDebounce?.isActive ?? false;
    _nameSyncDebounce?.cancel();
    _relayFocusNode.dispose();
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
    _relayController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _saveHostRelayUrl(String raw) async {
    if (!GameController.isValidRelayUrlInput(raw)) {
      setState(() {
        _relayValidationError = 'Enter a valid https:// Firebase Database URL.';
      });
      return;
    }
    setState(() => _relayValidationError = null);
    final res = await widget.controller.changeHostRelayBaseUrl(raw);
    if (!mounted) return;
    _relayController.text = widget.controller.lobby.relayBaseUrl;
    _showSnack(
      res.isSuccess
          ? (widget.controller.lobby.relayBaseUrl.isEmpty
              ? 'Lobby Firebase URL cleared.'
              : 'Lobby Firebase URL updated.')
          : (res.errorMessage ?? 'Could not update Firebase URL.'),
      isError: !res.isSuccess,
    );
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    showAppSnackBar(context, message, isError: isError);
  }

  Future<void> _joinFromInput(String raw) async {
    final controller = widget.controller;
    final parsed = LobbyInvite.tryParseString(raw);
    if (parsed != null && parsed.relayBaseUrl != null) {
      await controller.updateLobbyConfig(relayBaseUrl: parsed.relayBaseUrl);
    }
    final res = await controller.joinLobbyAndPullSetup(
      parsed?.roomCode ?? raw,
      relayBaseUrl: parsed?.relayBaseUrl,
    );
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

  Future<void> _confirmEndGame(BuildContext context) async {
    final rounds = widget.controller.roundHistory.length;
    final detail = rounds == 0
        ? 'No completed rounds have been recorded yet. Ending the game will close the lobby.'
        : 'All players will see the Top ${rounds >= 3 ? 3 : rounds} podium and the lobby will be closed.';
    final nav = Navigator.of(context);
    final confirmed = await showConfirmDialog(
      context: context,
      icon: Icons.warning_amber_rounded,
      title: 'End Game?',
      message: detail,
      confirmLabel: 'End Game',
      isDestructive: true,
    );
    if (!confirmed || !mounted) return;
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
    final confirmed = await showConfirmDialog(
      context: context,
      icon: Icons.warning_amber_rounded,
      title: 'End Round $roundNum?',
      message:
          'Are you sure you want to end Round $roundNum?\n\n'
          'Current questions, curses, and the hiding zone will be cleared once the Hider enters any time bonus, teams will be rotated round-robin, and everyone will return to the Lobby for Round ${roundNum + 1}.',
      confirmLabel: 'Confirm',
      isDestructive: true,
    );
    if (!confirmed || !mounted) return;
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
    final confirmed = await showConfirmDialog(
      context: context,
      icon: Icons.logout,
      title: 'Leave Lobby?',
      message: isHost && room.isNotEmpty
          ? 'Leave lobby $room and stop push notifications? The lobby will stay open even when empty.'
          : isHost
              ? 'Leave this lobby and stop push notifications? The lobby will stay open.'
              : 'Leave this lobby and stop push notifications?',
      confirmLabel: 'Leave Lobby',
      isDestructive: true,
    );
    if (!confirmed || !mounted) return;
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
    final isHostMode = lobby.isHost;
    final canEditRoomCode = isHostMode && !controller.isRoomCodeLocked;
    final canEditRelayUrl = isHostMode && !controller.isRelayUrlLocked;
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
                ? JetLagPalette.navyElevated
                : Theme.of(context).colorScheme.surface)
            : (isDark
                ? JetLagPalette.navyDeep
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
            if (isHostMode) ...[
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _roomController,
                        enabled: canEditRoomCode,
                        readOnly: !canEditRoomCode,
                        keyboardType: TextInputType.text,
                        textCapitalization: TextCapitalization.characters,
                        inputFormatters: const [
                          RoomCodeTextInputFormatter(),
                        ],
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
                        onPressed: controller.isManualSyncingLobby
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
                if (canEditRelayUrl) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const Key('lobby_firebase_url_field'),
                          controller: _relayController,
                          focusNode: _relayFocusNode,
                          enabled: true,
                          readOnly: false,
                          keyboardType: TextInputType.url,
                          autocorrect: false,
                          enableSuggestions: false,
                          style: lobbyFieldStyle(true),
                          decoration: buildLobbyFieldDecoration(
                            labelText: 'Firebase Database URL',
                            hintText:
                                'https://your-project-default-rtdb.firebasedatabase.app',
                            enabled: true,
                          ).copyWith(
                            errorText: _relayValidationError,
                          ),
                          onChanged: (_) {
                            if (_relayValidationError != null) {
                              setState(() => _relayValidationError = null);
                            }
                          },
                          onSubmitted: _saveHostRelayUrl,
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        key: const Key('lobby_save_firebase_url_btn'),
                        tooltip: 'Save Lobby Firebase URL',
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints.tightFor(
                          width: 36,
                          height: 36,
                        ),
                        padding: EdgeInsets.zero,
                        onPressed: controller.isManualSyncingLobby
                            ? null
                            : () => _saveHostRelayUrl(_relayController.text),
                        icon: const Icon(Icons.check, size: 20),
                      ),
                    ],
                  ),
                ],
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
                        keyboardType: TextInputType.text,
                        textCapitalization: TextCapitalization.characters,
                        inputFormatters: const [
                          RoomCodeTextInputFormatter(),
                        ],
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
                        onPressed: controller.isManualSyncingLobby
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
