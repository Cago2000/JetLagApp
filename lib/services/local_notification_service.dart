import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'notification_background_handler.dart';

/// Cross-platform local push notification wrapper for question & answer alerts.
class LocalNotificationService {
  LocalNotificationService({this.plugin});

  static const String answerQuestionActionId = 'answer_question';
  static const String waitQuestionActionId = 'wait_question';
  static const String pendingQuestionCategoryId = 'jetlag_pending_question';

  final FlutterLocalNotificationsPlugin? plugin;
  bool _initialized = false;
  void Function(String? payload, String? actionId)? _onNotificationResponse;

  FlutterLocalNotificationsPlugin get _resolvedPlugin =>
      plugin ?? FlutterLocalNotificationsPlugin();

  void setOnNotificationResponse(
    void Function(String? payload, String? actionId)? handler,
  ) {
    _onNotificationResponse = handler;
  }

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    try {
      final darwinCategories = <DarwinNotificationCategory>[
        DarwinNotificationCategory(
          pendingQuestionCategoryId,
          actions: <DarwinNotificationAction>[
            DarwinNotificationAction.plain(
              answerQuestionActionId,
              'Send Answer',
            ),
            DarwinNotificationAction.plain(
              waitQuestionActionId,
              'Wait',
            ),
          ],
        ),
      ];
      final settings = InitializationSettings(
        android: const AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: true,
          requestBadgePermission: true,
          requestSoundPermission: true,
          defaultPresentAlert: true,
          defaultPresentBanner: true,
          defaultPresentList: true,
          defaultPresentSound: true,
          notificationCategories: darwinCategories,
        ),
        macOS: DarwinInitializationSettings(
          requestAlertPermission: true,
          requestBadgePermission: true,
          requestSoundPermission: true,
          defaultPresentAlert: true,
          defaultPresentBanner: true,
          defaultPresentList: true,
          defaultPresentSound: true,
          notificationCategories: darwinCategories,
        ),
        linux: const LinuxInitializationSettings(defaultActionName: 'Open'),
        windows: const WindowsInitializationSettings(
          appName: 'Jet Lag: Hide & Seek',
          appUserModelId: 'com.example.jetlag_app',
          guid: 'a8a7e5c2-4d3b-4c9a-9f12-3e4b5c6d7e8f',
        ),
      );
      await _resolvedPlugin.initialize(
        settings: settings,
        onDidReceiveNotificationResponse: (response) {
          _onNotificationResponse?.call(response.payload, response.actionId);
        },
        onDidReceiveBackgroundNotificationResponse:
            jetLagNotificationTapBackground,
      );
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
    bool ongoing = false,
    bool? autoCancel,
    bool onlyAlertOnce = false,
    bool includeAnswerAction = false,
    int? countdownToEpochMs,
    String? payload,
  }) async {
    if (!_initialized) {
      await initialize();
    }
    try {
      final hasCountdown = ongoing && countdownToEpochMs != null;
      final effectiveAutoCancel = autoCancel ?? !ongoing;
      final androidActions = includeAnswerAction
          ? const <AndroidNotificationAction>[
              AndroidNotificationAction(
                answerQuestionActionId,
                'Send Answer',
                titleColor: Color(0xFFF57A3C),
                showsUserInterface: false,
                cancelNotification: false,
              ),
              AndroidNotificationAction(
                waitQuestionActionId,
                'Wait',
                titleColor: Color(0xFFF57A3C),
                showsUserInterface: false,
                cancelNotification: false,
              ),
            ]
          : null;
      final darwinCategory =
          includeAnswerAction ? pendingQuestionCategoryId : null;
      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          ongoing ? 'jetlag_pending_questions' : 'jetlag_game_events',
          ongoing ? 'Pending Questions' : 'Game Events',
          channelDescription: ongoing
              ? 'Persistent notifications for questions awaiting an answer'
              : 'Push notifications for incoming questions and answers',
          importance: Importance.high,
          priority: Priority.high,
          color: const Color(0xFF202F40),
          ongoing: ongoing,
          autoCancel: effectiveAutoCancel,
          onlyAlertOnce: onlyAlertOnce,
          showWhen: true,
          when: hasCountdown ? countdownToEpochMs : null,
          usesChronometer: hasCountdown,
          chronometerCountDown: hasCountdown,
          actions: androidActions,
          styleInformation: BigTextStyleInformation(body),
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBanner: true,
          presentList: true,
          presentSound: true,
          categoryIdentifier: darwinCategory,
          interruptionLevel: InterruptionLevel.timeSensitive,
        ),
        macOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBanner: true,
          presentList: true,
          presentSound: true,
          categoryIdentifier: darwinCategory,
          interruptionLevel: InterruptionLevel.timeSensitive,
        ),
        linux: const LinuxNotificationDetails(),
        windows: const WindowsNotificationDetails(),
      );
      await _resolvedPlugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: details,
        payload: payload,
      );
    } catch (_) {
      // Ignore platform channel errors in unsupported or test environments.
    }
  }

  Future<void> cancel(int id) async {
    if (!_initialized) {
      await initialize();
    }
    try {
      await _resolvedPlugin.cancel(id: id);
    } catch (_) {
      // Ignore platform channel errors in unsupported or test environments.
    }
  }
}
