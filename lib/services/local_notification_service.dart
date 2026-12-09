import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Cross-platform local push notification wrapper for question & answer alerts.
class LocalNotificationService {
  LocalNotificationService({this.plugin});

  final FlutterLocalNotificationsPlugin? plugin;
  bool _initialized = false;

  FlutterLocalNotificationsPlugin get _resolvedPlugin =>
      plugin ?? FlutterLocalNotificationsPlugin();

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    try {
      const settings = InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(),
        macOS: DarwinInitializationSettings(),
        linux: LinuxInitializationSettings(defaultActionName: 'Open'),
        windows: WindowsInitializationSettings(
          appName: 'Jet Lag: Hide & Seek',
          appUserModelId: 'com.example.jetlag_app',
          guid: 'a8a7e5c2-4d3b-4c9a-9f12-3e4b5c6d7e8f',
        ),
      );
      await _resolvedPlugin.initialize(settings: settings);
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        await _resolvedPlugin
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>()
            ?.requestNotificationsPermission();
      }
    } catch (_) {
      // No-op in headless/test environments without platform notification channels.
    }
  }

  Future<void> showPush({
    required int id,
    required String title,
    required String body,
  }) async {
    if (!_initialized) {
      await initialize();
    }
    try {
      const details = NotificationDetails(
        android: AndroidNotificationDetails(
          'jetlag_game_events',
          'Game Events',
          channelDescription:
              'Push notifications for incoming questions and answers',
          importance: Importance.high,
          priority: Priority.high,
        ),
        iOS: DarwinNotificationDetails(),
        macOS: DarwinNotificationDetails(),
        linux: LinuxNotificationDetails(),
        windows: WindowsNotificationDetails(),
      );
      await _resolvedPlugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: details,
      );
    } catch (_) {
      // Ignore platform channel errors in unsupported or test environments.
    }
  }
}
