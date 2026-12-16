/// A shareable invite to a lobby, encoded as `jetlag://join?room=<CODE>`
/// (optionally with `&relay=<database url>` when a non-default server is used).
///
/// Shown as a QR code by the host; scanning it with the phone camera opens
/// the app and joins the lobby.
class LobbyInvite {
  const LobbyInvite({required this.roomCode, this.relayBaseUrl});

  static const String scheme = 'jetlag';
  static const String host = 'join';

  final String roomCode;

  /// Only set when the host uses a non-default sync server.
  final String? relayBaseUrl;

  Uri toUri() => Uri(
        scheme: scheme,
        host: host,
        queryParameters: {
          'room': roomCode,
          if (relayBaseUrl != null && relayBaseUrl!.isNotEmpty)
            'relay': relayBaseUrl!,
        },
      );

  @override
  String toString() => toUri().toString();

  /// Parses an invite link, returning `null` if [uri] is not a valid invite.
  static LobbyInvite? tryParse(Uri uri) {
    if (uri.scheme.toLowerCase() != scheme ||
        uri.host.toLowerCase() != host) {
      return null;
    }
    final room = (uri.queryParameters['room'] ?? '').trim();
    if (room.isEmpty) return null;
    final relay = (uri.queryParameters['relay'] ?? '').trim();
    return LobbyInvite(
      roomCode: room,
      relayBaseUrl: relay.isEmpty ? null : relay,
    );
  }

  /// Parses an invite URI from arbitrary user input (returns `null` if [raw] is
  /// just a plain room code rather than a `jetlag://join?...` link).
  static LobbyInvite? tryParseString(String raw) {
    final trimmed = raw.trim();
    if (!trimmed.toLowerCase().startsWith('$scheme://')) return null;
    final uri = Uri.tryParse(trimmed);
    return uri == null ? null : tryParse(uri);
  }
}
