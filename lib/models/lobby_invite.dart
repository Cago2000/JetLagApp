/// A shareable invite to a lobby, encoded as `jetlag://join?room=<CODE>`
/// (for QR codes / direct deep links) or
/// `https://your-project.web.app/join?room=<CODE>` (for clickable links
/// shared in WhatsApp/SMS/chat apps). Optionally appends `&relay=<url>` when a
/// non-default server is used.
class LobbyInvite {
  const LobbyInvite({
    required this.roomCode,
    this.relayBaseUrl,
    this.lobbyName,
  });

  static const String scheme = 'jetlag';
  static const String host = 'join';
  static const String _placeholderWebShareHost = 'your-project.web.app';
  static const String webShareHost = String.fromEnvironment(
    'FIREBASE_INVITE_HOST',
    defaultValue: _placeholderWebShareHost,
  );
  static const String webShareAltHost = String.fromEnvironment(
    'FIREBASE_INVITE_ALT_HOST',
    defaultValue: 'your-project.firebaseapp.com',
  );
  static const String webSharePath = '/join';
  static const String webShareHtmlPath = '/join.html';

  /// Derives the Firebase Hosting domain (`<project>.web.app`) directly from a
  /// Firebase Realtime Database URL so invite links work even when
  /// `FIREBASE_INVITE_HOST` was not supplied at compile time.
  static String? hostingHostFromRelayUrl(String? relayUrl) {
    final trimmed = relayUrl?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    final host = uri?.host.toLowerCase() ?? '';
    if (host.isEmpty) return null;
    String? subdomain;
    if (host.endsWith('.firebasedatabase.app')) {
      subdomain = host.split('.').first;
    } else if (host.endsWith('.firebaseio.com')) {
      subdomain = host.split('.').first;
    }
    if (subdomain == null || subdomain.isEmpty) return null;
    const rtdbSuffix = '-default-rtdb';
    final projectId = subdomain.endsWith(rtdbSuffix)
        ? subdomain.substring(0, subdomain.length - rtdbSuffix.length)
        : subdomain;
    if (projectId.isEmpty) return null;
    return '$projectId.web.app';
  }

  /// Effective HTTPS host used by [toShareUri]: prefers an explicit compile-time
  /// `FIREBASE_INVITE_HOST`, otherwise derives `<project>.web.app` from
  /// [relayBaseUrl], and falls back to [webShareHost].
  String get resolvedWebShareHost {
    if (webShareHost.isNotEmpty && webShareHost != _placeholderWebShareHost) {
      return webShareHost;
    }
    return hostingHostFromRelayUrl(relayBaseUrl) ?? webShareHost;
  }

  final String roomCode;

  /// Only set when the host uses a non-default sync server.
  final String? relayBaseUrl;

  /// Human-readable lobby / game name included in share messages & previews.
  final String? lobbyName;

  Map<String, String> get _queryParams => {
        'room': roomCode,
        if (relayBaseUrl != null && relayBaseUrl!.isNotEmpty)
          'relay': relayBaseUrl!,
      };

  /// Custom-scheme deep link (`jetlag://join?room=...`) used by the QR code.
  Uri toUri() => Uri(
        scheme: scheme,
        host: host,
        queryParameters: _queryParams,
      );

  /// HTTPS Firebase Hosting URL (`https://<project>.web.app/join?room=...`)
  /// so messaging apps like WhatsApp turn the shared invite into a tappable link.
  Uri toShareUri() {
    final cleanName = lobbyName?.trim() ?? '';
    return Uri(
      scheme: 'https',
      host: resolvedWebShareHost,
      path: webSharePath,
      queryParameters: {
        ..._queryParams,
        if (cleanName.isNotEmpty) 'name': cleanName,
      },
    );
  }

  String toShareLink() => toShareUri().toString();

  String get shareHeadline {
    final cleanName = lobbyName?.trim() ?? '';
    return cleanName.isEmpty ? 'Join Lobby' : 'Join Lobby: $cleanName';
  }

  String toShareMessage() => '$shareHeadline\n${toShareLink()}';

  @override
  String toString() => toUri().toString();

  static String? _queryParamIgnoreCase(
    Map<String, String> params,
    String targetKey,
  ) {
    final direct = params[targetKey];
    if (direct != null) return direct;
    final lower = targetKey.toLowerCase();
    for (final entry in params.entries) {
      if (entry.key.toLowerCase() == lower) return entry.value;
    }
    return null;
  }

  /// Parses an invite link (`jetlag://join?...` or Firebase Hosting `https://.../join?...`),
  /// returning `null` if [uri] is not a valid invite.
  static LobbyInvite? tryParse(Uri uri) {
    final s = uri.scheme.toLowerCase();
    final h = uri.host.toLowerCase();
    final isCustomScheme = s == scheme && h == host;
    final normalizedPath = uri.path.toLowerCase();
    final isFirebaseHostingHost = h == webShareHost ||
        h == webShareAltHost ||
        h.endsWith('.web.app') ||
        h.endsWith('.firebaseapp.com');
    final isWebShareLink = (s == 'https' || s == 'http') &&
        isFirebaseHostingHost &&
        (normalizedPath == webSharePath ||
            normalizedPath == webShareHtmlPath);
    if (!isCustomScheme && !isWebShareLink) {
      return null;
    }
    final room = (_queryParamIgnoreCase(uri.queryParameters, 'room') ?? '')
        .trim();
    if (room.isEmpty) return null;
    var relay =
        (_queryParamIgnoreCase(uri.queryParameters, 'relay') ?? '').trim();
    if (relay.contains('%3A') || relay.contains('%3a')) {
      try {
        relay = Uri.decodeComponent(relay).trim();
      } catch (_) {}
    }
    final name =
        (_queryParamIgnoreCase(uri.queryParameters, 'name') ?? '').trim();
    return LobbyInvite(
      roomCode: room,
      relayBaseUrl: relay.isEmpty ? null : relay,
      lobbyName: name.isEmpty ? null : name,
    );
  }

  static final RegExp _inviteUriPattern = RegExp(
    r'(?:jetlag|https?)://\S+',
    caseSensitive: false,
  );

  /// Parses an invite URI from arbitrary user input (returns `null` if [raw] is
  /// just a plain room code rather than an invite link).
  static LobbyInvite? tryParseString(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final match = _inviteUriPattern.firstMatch(trimmed);
    if (match == null) return null;
    final uri = Uri.tryParse(match.group(0)!);
    return uri == null ? null : tryParse(uri);
  }
}
