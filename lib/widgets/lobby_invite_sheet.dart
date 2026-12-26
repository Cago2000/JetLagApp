import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:share_plus/share_plus.dart';

import '../models/lobby_invite.dart';
import '../state/game_controller.dart';
import 'ui_kit.dart';

/// Builds the shareable [LobbyInvite] for [controller]'s active lobby, always
/// embedding the active sync server URL when configured so devices without a
/// built-in default URL (such as the public APK) can join via QR or share link.
LobbyInvite buildLobbyInviteForController(GameController controller) {
  final lobby = controller.lobby;
  final rawRelay = lobby.relayBaseUrl.trim();
  final relay = (rawRelay.isNotEmpty
          ? rawRelay
          : (lobby.isHost ? controller.defaultRelayBaseUrl.trim() : ''))
      .replaceAll(RegExp(r'/+$'), '');
  return LobbyInvite(
    roomCode: lobby.roomCode,
    relayBaseUrl: relay.isNotEmpty ? relay : null,
    lobbyName: controller.activeGame.name,
  );
}

/// Slide-up sheet showing a QR code (plus room code and link) that friends can
/// scan with their phone camera to open the app and join this lobby.
Future<void> showLobbyInviteSheet(
  BuildContext context,
  GameController controller,
) {
  final invite = buildLobbyInviteForController(controller);

  return showThemedBottomSheet<void>(
    context: context,
    builder: (ctx) => _LobbyInviteSheet(invite: invite),
  );
}

class _LobbyInviteSheet extends StatefulWidget {
  const _LobbyInviteSheet({required this.invite});

  final LobbyInvite invite;

  @override
  State<_LobbyInviteSheet> createState() => _LobbyInviteSheetState();
}

class _LobbyInviteSheetState extends State<_LobbyInviteSheet> {
  bool _boostBrightness = false;
  bool _copiedCode = false;
  bool _copiedLink = false;
  Timer? _copyFeedbackTimer;
  Timer? _copyLinkFeedbackTimer;

  void _markCopiedCode() {
    _copyFeedbackTimer?.cancel();
    setState(() => _copiedCode = true);
    _copyFeedbackTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() => _copiedCode = false);
      }
    });
  }

  void _markCopiedLink() {
    _copyLinkFeedbackTimer?.cancel();
    setState(() => _copiedLink = true);
    _copyLinkFeedbackTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() => _copiedLink = false);
      }
    });
  }

  Future<void> _copyInviteLinkFallback(String shareLink) async {
    await Clipboard.setData(ClipboardData(text: shareLink)).catchError((_) {});
    if (!mounted) return;
    _markCopiedLink();
    showAppSnackBar(context, 'Invite link copied to clipboard.');
  }

  Future<void> _shareInviteLink(BuildContext buttonCtx) async {
    final shareLink = widget.invite.toShareLink();
    final isDesktop = !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.linux ||
            defaultTargetPlatform == TargetPlatform.macOS ||
            defaultTargetPlatform == TargetPlatform.windows);
    if (isDesktop) {
      await _copyInviteLinkFallback(shareLink);
      return;
    }
    final box = buttonCtx.findRenderObject() as RenderBox?;
    final origin =
        box == null ? null : (box.localToGlobal(Offset.zero) & box.size);
    try {
      final result = await SharePlus.instance.share(
        ShareParams(
          text: shareLink,
          subject: widget.invite.shareHeadline,
          sharePositionOrigin: origin,
        ),
      );
      if (result.status == ShareResultStatus.unavailable) {
        await _copyInviteLinkFallback(shareLink);
      }
    } catch (_) {
      await _copyInviteLinkFallback(shareLink);
    }
  }

  Future<void> _setBrightnessBoost(bool enabled) async {
    setState(() => _boostBrightness = enabled);
    try {
      if (enabled) {
        await ScreenBrightness.instance.setApplicationScreenBrightness(1.0);
      } else {
        await ScreenBrightness.instance.resetApplicationScreenBrightness();
      }
    } catch (_) {
      // Brightness plugin may be unavailable in tests/unsupported platforms.
    }
  }

  @override
  void dispose() {
    _copyFeedbackTimer?.cancel();
    _copyLinkFeedbackTimer?.cancel();
    if (_boostBrightness) {
      unawaited(
        ScreenBrightness.instance
            .resetApplicationScreenBrightness()
            .catchError((_) {}),
      );
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final systemBottom = mq.viewInsets.bottom > 0 ? 0.0 : mq.viewPadding.bottom;
    final theme = Theme.of(context);
    final qrData = widget.invite.toString();

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        16,
        10,
        16,
        mq.viewInsets.bottom + systemBottom + 16,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetDragHandle(),
          SheetHeaderRow(
            icon: Icons.qr_code_2,
            title: 'Invite Players',
            trailing: IconButton(
              tooltip: _boostBrightness
                  ? 'Reset brightness'
                  : 'Increase brightness',
              isSelected: _boostBrightness,
              selectedIcon: Icon(
                Icons.wb_sunny,
                color: Colors.amber.shade400,
              ),
              icon: const Icon(Icons.wb_sunny_outlined),
              onPressed: () => _setBrightnessBoost(!_boostBrightness),
            ),
            compactClose: true,
          ),
          const SizedBox(height: 4),
          Text(
            'Scan with the phone camera — the app opens and joins this lobby.',
            style: theme.textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 14),
          Center(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
              ),
              child: QrImageView(
                data: qrData,
                version: QrVersions.auto,
                size: 240,
                backgroundColor: Colors.white,
                errorCorrectionLevel: QrErrorCorrectLevel.M,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Center(
            child: SelectableText(
              widget.invite.roomCode,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
                letterSpacing: 2,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () {
                    unawaited(
                      Clipboard.setData(
                        ClipboardData(text: widget.invite.roomCode),
                      ).catchError((_) {}),
                    );
                    _markCopiedCode();
                  },
                  icon: Icon(_copiedCode ? Icons.check : Icons.copy, size: 16),
                  label: Text(_copiedCode ? 'Copied code!' : 'Copy code'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Builder(
                  builder: (shareCtx) => FilledButton.icon(
                    onPressed: () => _shareInviteLink(shareCtx),
                    icon: Icon(_copiedLink ? Icons.check : Icons.share, size: 16),
                    label: Text(_copiedLink ? 'Copied link!' : 'Share'),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
