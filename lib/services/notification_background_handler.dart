import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../state/game_controller.dart';
import 'local_notification_service.dart';
import 'notification_action_bridge.dart';

/// Top-level background entry point invoked by Android/iOS when the user taps
/// an action button (e.g. "Send Answer") on a notification without opening the app.
@pragma('vm:entry-point')
Future<void> jetLagNotificationTapBackground(
  NotificationResponse response,
) async {
  WidgetsFlutterBinding.ensureInitialized();
  final payload = response.payload;
  final actionId = response.actionId;
  final isSupportedAction =
      actionId == LocalNotificationService.answerQuestionActionId ||
          actionId == LocalNotificationService.waitQuestionActionId;
  if (!isSupportedAction ||
      actionId == null ||
      payload == null ||
      !payload.startsWith('pending:')) {
    return;
  }

  // 1. Prefer delegating directly to the live main-isolate GameController when
  // the app is backgrounded in memory (zero persistence races, instant sync).
  final handledByMain = await dispatchNotificationActionToMainIsolate(
    payload,
    actionId,
  );
  if (handledByMain != null) {
    return;
  }

  // "Wait" leaves the pending notification active and needs no headless work.
  if (actionId == LocalNotificationService.waitQuestionActionId) {
    return;
  }

  // 2. Headless fallback when the main app process was terminated by the OS.
  final notifService = LocalNotificationService();
  final controller = GameController(notificationService: notifService);
  try {
    await controller.initialize(restorePendingNotifications: false);
    final qId = payload.substring('pending:'.length);
    final ok = await controller.answerQuestionEarly(qId);
    if (ok) {
      await notifService.cancel(
        GameController.pendingQuestionNotificationId(qId),
      );
    }
  } finally {
    controller.dispose();
  }
}
