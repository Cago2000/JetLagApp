import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../models/game_models.dart';
import '../state/game_controller.dart';
import 'background_lobby_service.dart';
import 'local_notification_service.dart';
import 'notification_action_bridge.dart';

/// Top-level background entrypoint launched by [LobbySyncForegroundService]
/// when the app is swiped/closed while still in an active lobby. Keeps Firebase
/// SSE/polling and game timers running so players stay connected and receive
/// push notifications for incoming questions, curses, answers, and phase changes.
@pragma('vm:entry-point')
Future<void> jetLagBackgroundSyncMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  final notifService = LocalNotificationService(requestPermissionOnInit: false);
  await notifService.initialize();
  final controller = GameController(
    notificationService: notifService,
    isHeadlessBackground: true,
  );
  registerMainNotificationActionHandler(
    (payload, actionId) => controller.handleNotificationAction(
      payload: payload,
      actionId: actionId,
    ),
  );
  await controller.initialize(restorePendingNotifications: true);

  bool shouldStayAlive() {
    if (controller.activeLobbyGames.isNotEmpty) return true;
    final l = controller.lobby;
    return l.enabled &&
        l.liveSyncEnabled &&
        l.roomCode.trim().isNotEmpty &&
        controller.phase != GamePhase.setup &&
        controller.phase != GamePhase.gameOver;
  }

  if (!shouldStayAlive()) {
    unregisterMainNotificationActionHandler();
    controller.dispose();
    await BackgroundLobbyService.stop();
    return;
  }

  void onStateChanged() {
    if (!shouldStayAlive()) {
      controller.removeListener(onStateChanged);
      unregisterMainNotificationActionHandler();
      controller.dispose();
      unawaited(BackgroundLobbyService.stop());
    }
  }

  controller.addListener(onStateChanged);
}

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
          actionId == LocalNotificationService.cannotSendPhotoActionId ||
          actionId == LocalNotificationService.waitQuestionActionId ||
          actionId == LocalNotificationService.vetoQuestionActionId ||
          actionId == LocalNotificationService.confirmVetoQuestionActionId ||
          actionId == LocalNotificationService.randomizeQuestionActionId ||
          actionId ==
              LocalNotificationService.confirmRandomizeQuestionActionId ||
          actionId == LocalNotificationService.cancelPowerupActionId);
  final isVetoDismissAction = payload != null &&
      (payload.startsWith('vetoed:') ||
          payload.startsWith('cleared:') ||
          payload.startsWith('endgame:')) &&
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
  final notifService = LocalNotificationService(requestPermissionOnInit: false);
  await notifService.initialize();
  final controller = GameController(
    notificationService: notifService,
    isHeadlessBackground: true,
  );
  try {
    await controller.initialize(restorePendingNotifications: false);
    final ok = await controller.handleNotificationAction(
      payload: payload,
      actionId: actionId,
    );
    final isOneTapResolve =
        actionId == LocalNotificationService.answerQuestionActionId ||
            actionId == LocalNotificationService.cannotSendPhotoActionId ||
            actionId == LocalNotificationService.confirmVetoQuestionActionId ||
            actionId ==
                LocalNotificationService.confirmRandomizeQuestionActionId;
    if (ok && isVetoDismissAction) {
      if (payload.startsWith('cleared:')) {
        final cId = payload.substring('cleared:'.length);
        await notifService.cancel(
          GameController.curseReceivedNotificationId('cleared:$cId'),
        );
      } else if (payload.startsWith('endgame:')) {
        final parsed = GameController.parseEndgameNotificationPayload(payload);
        if (parsed != null) {
          await notifService.cancel(
            GameController.endgameNotificationId(parsed.eventId),
          );
        }
      } else {
        final qId = payload.substring('vetoed:'.length);
        await notifService.cancel(
          GameController.answeredQuestionNotificationId(qId),
        );
      }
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
