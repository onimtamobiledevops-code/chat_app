import 'dart:async';
import 'dart:convert';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A ChatWBee push, read from FCM's data (MOBILE_INTEGRATION §12): every
/// field is a string, and `Details` is a JSON string with the rest.
class PushEvent {
  final String? action;
  final Map<String, String> data;

  const PushEvent(this.action, this.data);

  factory PushEvent.fromData(Map<String, dynamic> raw) {
    final data = <String, String>{
      for (final entry in raw.entries) entry.key: '${entry.value}',
    };
    final details = raw['Details'];
    if (details is String) {
      try {
        final parsed = jsonDecode(details);
        if (parsed is Map) {
          for (final entry in parsed.entries) {
            data['${entry.key}'] = '${entry.value}';
          }
        }
      } on FormatException {
        // Keep the top-level fields.
      }
    }
    return PushEvent(data['action'], data);
  }

  String? get chatId => data['chatId'];

  String? get messageId => data['messageId'];

  /// Chat events (`msg_type` 11), not calls.
  bool get isChatEvent => data['msg_type'] == null || data['msg_type'] == '11';
}

/// Notification permission, this device's FCM token, and pushes that
/// arrive while the app is open.
class PushNotificationService {
  PushNotificationService(this._messaging);

  final FirebaseMessaging _messaging;
  bool _openedTaken = false;

  /// Asks for permission and returns the FCM registration token, or `null`
  /// when the user denies notifications.
  ///
  /// The ChatWBee API sends to the FCM registration token
  /// (`PUT /devices/me/fcm-token`), which `getToken` returns; FCM's newer
  /// `register()` gives an installation id instead.
  Future<String?> token() async {
    final settings = await _messaging.requestPermission();
    if (settings.authorizationStatus == AuthorizationStatus.denied) {
      return null;
    }
    // iOS: while the app is open it shows messages itself, decrypted, and
    // not for the chat on screen; the server's alert only says "New
    // message".
    await _messaging.setForegroundNotificationPresentationOptions(
      alert: false,
      badge: true,
      sound: false,
    );
    // ignore: deprecated_member_use
    return _messaging.getToken();
  }

  /// A new token after FCM rotated it.
  // ignore: deprecated_member_use
  Stream<String> get tokenRefreshes => _messaging.onTokenRefresh;

  /// iOS: the push alert that started the app, if one did.
  Future<PushEvent?> openedFrom() async {
    if (_openedTaken) return null;
    _openedTaken = true;
    final message = await _messaging.getInitialMessage();
    return message == null ? null : PushEvent.fromData(message.data);
  }

  /// iOS: push alerts tapped while the app runs in the background.
  Stream<PushEvent> get opened => FirebaseMessaging.onMessageOpenedApp.map(
    (message) => PushEvent.fromData(message.data),
  );

  /// Pushes that arrive while the app is in the foreground.
  Stream<PushEvent> get foregroundEvents =>
      FirebaseMessaging.onMessage.map((message) {
        final event = PushEvent.fromData(message.data);
        debugPrint('Push: ${event.action}');
        return event;
      });
}

final pushNotificationServiceProvider = Provider<PushNotificationService>(
  (ref) => PushNotificationService(FirebaseMessaging.instance),
);
