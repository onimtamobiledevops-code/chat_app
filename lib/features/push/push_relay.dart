import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

import '../../core/notifications/push_notification_service.dart';

/// Android runs pushes that arrive while the app is in the background in
/// FCM's own isolate. While the app's isolate is still alive, new messages
/// are passed over to it ([forward]), so only one isolate ever uses the
/// Signal store (MOBILE_INTEGRATION §5.6, §12).
class PushRelay {
  static const _name = 'chatwbee.push_relay';
  static final _events = StreamController<PushEvent>.broadcast();

  /// Pushes passed over from FCM's isolate.
  static Stream<PushEvent> get events => _events.stream;

  /// In the app's isolate, as it starts.
  static void listen() {
    final port = ReceivePort();
    IsolateNameServer.removePortNameMapping(_name);
    IsolateNameServer.registerPortWithName(port.sendPort, _name);
    port.listen((message) {
      if (message case [
        final SendPort reply,
        final Map<Object?, Object?> data,
      ]) {
        reply.send(true);
        _events.add(
          PushEvent.fromData({
            for (final entry in data.entries) '${entry.key}': entry.value,
          }),
        );
      }
    });
  }

  /// iOS, where FCM's background handler runs in the app's own isolate:
  /// hands [event] to the app as is. `false` while nothing takes it, e.g.
  /// before the app has signed in again.
  static bool deliver(PushEvent event) {
    if (!_events.hasListener) return false;
    _events.add(event);
    return true;
  }

  /// In FCM's isolate: whether the app's isolate took the push. A port left
  /// behind by an app that has since closed never answers.
  static Future<bool> forward(
    Map<String, String> data, {
    Duration wait = const Duration(seconds: 3),
  }) async {
    final app = IsolateNameServer.lookupPortByName(_name);
    if (app == null) return false;
    final reply = ReceivePort();
    try {
      app.send([reply.sendPort, data]);
      final answer = await reply.first.timeout(wait, onTimeout: () => false);
      return answer == true;
    } finally {
      reply.close();
    }
  }
}
