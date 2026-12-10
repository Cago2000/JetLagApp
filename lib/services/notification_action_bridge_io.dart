import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

const String _kNotificationActionPortName = 'jetlag_notification_action_port';

ReceivePort? _mainActionReceivePort;

/// Registers the live main-isolate handler so silent background notification
/// action buttons ("Send Answer") execute directly on the active controller
/// without opening the app or causing storage races.
void registerMainNotificationActionHandler(
  Future<bool> Function(String? payload, String? actionId) handler,
) {
  unregisterMainNotificationActionHandler();
  final port = ReceivePort();
  _mainActionReceivePort = port;
  IsolateNameServer.registerPortWithName(
    port.sendPort,
    _kNotificationActionPortName,
  );
  port.listen((dynamic message) async {
    if (message is! List || message.length < 3) return;
    final payload = message[0] as String?;
    final actionId = message[1] as String?;
    final replyPort = message[2];
    var result = false;
    try {
      result = await handler(payload, actionId);
    } catch (_) {
      result = false;
    }
    if (replyPort is SendPort) {
      replyPort.send(result);
    }
  });
}

void unregisterMainNotificationActionHandler() {
  IsolateNameServer.removePortNameMapping(_kNotificationActionPortName);
  _mainActionReceivePort?.close();
  _mainActionReceivePort = null;
}

/// Sends a notification action from the background isolate to the live main
/// isolate if it is running. Returns `null` if the main isolate is not alive.
Future<bool?> dispatchNotificationActionToMainIsolate(
  String payload,
  String actionId,
) async {
  final sendPort =
      IsolateNameServer.lookupPortByName(_kNotificationActionPortName);
  if (sendPort == null) return null;
  final replyPort = ReceivePort();
  try {
    sendPort.send(<Object?>[payload, actionId, replyPort.sendPort]);
    final reply = await replyPort.first.timeout(const Duration(seconds: 12));
    return reply is bool ? reply : false;
  } catch (_) {
    return null;
  } finally {
    replyPort.close();
  }
}
