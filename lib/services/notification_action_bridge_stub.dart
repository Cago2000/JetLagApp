Future<bool?> dispatchNotificationActionToMainIsolate(
  String payload,
  String actionId,
) async =>
    null;

void registerMainNotificationActionHandler(
  Future<bool> Function(String? payload, String? actionId) handler,
) {}

void unregisterMainNotificationActionHandler() {}
