import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Bridges Dart lobby state with the Android [LobbySyncForegroundService]
/// so an active lobby stays connected and delivers push notifications even
/// when the app is backgrounded or closed from Recents.
class BackgroundLobbyService {
  BackgroundLobbyService._();

  static const MethodChannel _channel =
      MethodChannel('com.example.jetlag_app/lobby_sync');

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<void> startOrUpdate({
    required String roomCode,
    required String roleLabel,
    required String phaseLabel,
  }) async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<void>('startOrUpdate', {
        'roomCode': roomCode,
        'roleLabel': roleLabel,
        'phaseLabel': phaseLabel,
      });
    } catch (_) {
      // Safe no-op in headless/test environments without Android platform channels.
    }
  }

  static Future<void> stop() async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<void>('stop');
    } catch (_) {
      // Safe no-op in headless/test environments without Android platform channels.
    }
  }

  static Future<bool> consumeLaunchedFromLobbyNotification() async {
    if (!_isAndroid) return false;
    try {
      final result = await _channel.invokeMethod<bool>(
        'consumeLaunchedFromLobbyNotification',
      );
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Launches an external `https://` URL using the host platform browser.
  static Future<bool> openExternalUrl(String url) async {
    if (!_isAndroid) return false;
    try {
      final result = await _channel.invokeMethod<bool>(
        'openUrl',
        {'url': url},
      );
      return result ?? false;
    } catch (_) {
      return false;
    }
  }
}
