import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'notification_background_handler.dart';

/// Cross-platform local push notification wrapper for question & answer alerts.
class LocalNotificationService {
  LocalNotificationService({this.plugin});

  static const String answerQuestionActionId = 'answer_question';
  static const String waitQuestionActionId = 'wait_question';
  static const String vetoQuestionActionId = 'veto_question';
  static const String confirmVetoQuestionActionId = 'confirm_veto_question';
  static const String randomizeQuestionActionId = 'randomize_question';
  static const String confirmRandomizeQuestionActionId =
      'confirm_randomize_question';
  static const String cancelPowerupActionId = 'cancel_powerup_action';
  static const String dismissVetoActionId = 'dismiss_veto';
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
    bool includeVetoAction = false,
    bool vetoArmed = false,
    bool includeRandomizeAction = false,
    bool randomizeArmed = false,
    bool includeDismissAction = false,
    int? countdownToEpochMs,
    String? payload,
  }) async {
    if (!_initialized) {
      await initialize();
    }
    try {
      final hasCountdown = ongoing && countdownToEpochMs != null;
      final effectiveAutoCancel = autoCancel ?? !ongoing;
      final List<AndroidNotificationAction>? androidActions = includeDismissAction
          ? <AndroidNotificationAction>[
              const AndroidNotificationAction(
                dismissVetoActionId,
                'OK',
                titleColor: Color(0xFFF57A3C),
                showsUserInterface: false,
                cancelNotification: true,
              ),
            ]
          : includeAnswerAction
              ? ((vetoArmed || randomizeArmed)
              ? <AndroidNotificationAction>[
                  if (vetoArmed)
                    const AndroidNotificationAction(
                      confirmVetoQuestionActionId,
                      'Confirm',
                      titleColor: Color(0xFFEF4444),
                      showsUserInterface: false,
                      cancelNotification: false,
                    )
                  else
                    const AndroidNotificationAction(
                      confirmRandomizeQuestionActionId,
                      'Confirm',
                      titleColor: Color(0xFFF59E0B),
                      showsUserInterface: false,
                      cancelNotification: false,
                    ),
                  const AndroidNotificationAction(
                    cancelPowerupActionId,
                    'Cancel',
                    titleColor: Color(0xFF94A3B8),
                    showsUserInterface: false,
                    cancelNotification: false,
                  ),
                ]
              : <AndroidNotificationAction>[
                  const AndroidNotificationAction(
                    answerQuestionActionId,
                    'Send Answer',
                    titleColor: Color(0xFFF57A3C),
                    showsUserInterface: false,
                    cancelNotification: false,
                  ),
                  if (includeVetoAction)
                    const AndroidNotificationAction(
                      vetoQuestionActionId,
                      'Veto',
                      titleColor: Color(0xFFEF4444),
                      showsUserInterface: false,
                      cancelNotification: false,
                    ),
                  if (includeRandomizeAction)
                    const AndroidNotificationAction(
                      randomizeQuestionActionId,
                      'Randomize',
                      titleColor: Color(0xFFF59E0B),
                      showsUserInterface: false,
                      cancelNotification: false,
                    ),
                  if (!includeVetoAction && !includeRandomizeAction)
                    const AndroidNotificationAction(
                      waitQuestionActionId,
                      'Wait',
                      titleColor: Color(0xFFF57A3C),
                      showsUserInterface: false,
                      cancelNotification: false,
                    ),
                ])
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

  Future<NotificationResponse?> getLaunchNotificationResponse() async {
    try {
      final details =
          await _resolvedPlugin.getNotificationAppLaunchDetails();
      if (details != null && details.didNotificationLaunchApp) {
        return details.notificationResponse;
      }
    } catch (_) {
      // Unsupported in headless/test environments.
    }
    return null;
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
