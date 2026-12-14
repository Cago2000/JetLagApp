import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../models/lobby_invite.dart';
import '../models/lobby_models.dart';
import '../state/game_controller.dart';

/// Slide-up sheet showing a QR code (plus room code and link) that friends can
/// scan with their phone camera to open the app and join this lobby.
Future<void> showLobbyInviteSheet(
  BuildContext context,
  GameController controller,
) {
  final lobby = controller.lobby;
  final relay = lobby.relayBaseUrl.trim();
  final invite = LobbyInvite(
    roomCode: lobby.roomCode,
    // Only embed the server when it is not the built-in default.
    relayBaseUrl: relay.isNotEmpty && relay != GameLobbyState.defaultRelayBaseUrl
        ? relay
        : null,
  );
  final link = invite.toString();

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) {
      final mq = MediaQuery.of(ctx);
      final systemBottom =
          mq.viewInsets.bottom > 0 ? 0.0 : mq.viewPadding.bottom;
      final theme = Theme.of(ctx);
      return SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          mq.viewInsets.bottom + systemBottom + 16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.qr_code_2, color: Color(0xFF0F766E)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Invite Players',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(ctx).pop(),
                  icon: const Icon(Icons.close),
                ),
              ],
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
                  data: link,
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
                invite.roomCode,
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
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(text: invite.roomCode),
                      );
                      if (ctx.mounted) {
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          const SnackBar(content: Text('Room code copied.')),
                        );
                      }
                    },
                    icon: const Icon(Icons.copy, size: 16),
                    label: const Text('Copy code'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: link));
                      if (ctx.mounted) {
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          const SnackBar(content: Text('Invite link copied.')),
                        );
                      }
                    },
                    icon: const Icon(Icons.link, size: 16),
                    label: const Text('Copy link'),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    },
  );
}
