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
  final isPendingAction = payload != null &&
      payload.startsWith('pending:') &&
      (actionId == LocalNotificationService.answerQuestionActionId ||
          actionId == LocalNotificationService.waitQuestionActionId ||
          actionId == LocalNotificationService.vetoQuestionActionId ||
          actionId == LocalNotificationService.confirmVetoQuestionActionId ||
          actionId == LocalNotificationService.randomizeQuestionActionId ||
          actionId ==
              LocalNotificationService.confirmRandomizeQuestionActionId ||
          actionId == LocalNotificationService.cancelPowerupActionId);
  final isVetoDismissAction = payload != null &&
      payload.startsWith('vetoed:') &&
      actionId == LocalNotificationService.dismissVetoActionId;
  if ((!isPendingAction && !isVetoDismissAction) || actionId == null) {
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
    final ok = await controller.handleNotificationAction(
      payload: payload,
      actionId: actionId,
    );
    final isOneTapResolve =
        actionId == LocalNotificationService.answerQuestionActionId ||
            actionId == LocalNotificationService.confirmVetoQuestionActionId ||
            actionId ==
                LocalNotificationService.confirmRandomizeQuestionActionId;
    if (ok && isVetoDismissAction) {
      final qId = payload.substring('vetoed:'.length);
      await notifService.cancel(
        GameController.answeredQuestionNotificationId(qId),
      );
    } else if (ok && isOneTapResolve) {
      final qId = payload.substring('pending:'.length);
      await notifService.cancel(
        GameController.pendingQuestionNotificationId(qId),
      );
    }
  } finally {
    controller.dispose();
  }
}
