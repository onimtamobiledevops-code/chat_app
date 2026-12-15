import 'dart:io';

import 'package:chat_app/core/notifications/message_notifications.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

/// Alerts from ChatWBee on Android (MOBILE_INTEGRATION §12): the phone shows
/// them itself while the app isn't open, the app while it is.
void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const plugin = MethodChannel('dexterous.com/flutter/local_notifications');
  late List<MethodCall> calls;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    calls = [];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(plugin, (
      call,
    ) async {
      calls.add(call);
      return call.method == 'initialize' ? true : null;
    });
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(plugin, null);
  });

  Map<Object?, Object?> argumentsOf(MethodCall call) =>
      call.arguments as Map<Object?, Object?>;

  test('the channel the manifest names is there before any message', () async {
    final notifications = MessageNotifications();
    await notifications.init();
    await notifications.init();
    final channel = argumentsOf(
      calls.singleWhere((c) => c.method == 'createNotificationChannel'),
    );
    expect(channel['importance'], Importance.high.value);

    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    final named = RegExp(
      r'default_notification_channel_id"\s+android:value="([^"]+)"',
    ).firstMatch(manifest)?.group(1);
    expect(channel['id'], named);
  });

  test('an alert has its own notification, in the same channel, and goes '
      'with the chat\'s', () async {
    final notifications = MessageNotifications();
    await notifications.showAnnouncement(
      chatId: 'c1',
      title: 'Team Ballys',
      body: '📢 Closed on Friday',
    );
    await notifications.show(
      MessageNotice(
        chatId: 'c1',
        senderId: '1',
        senderName: 'Nimali',
        text: 'Hi!',
        time: DateTime(2026, 12, 15),
      ),
    );
    final [alert, message] = [
      for (final call in calls)
        if (call.method == 'show') argumentsOf(call),
    ];
    expect(alert['title'], 'Team Ballys');
    expect(alert['body'], '📢 Closed on Friday');
    // Tapping either opens the chat.
    expect([alert['payload'], message['payload']], ['c1', 'c1']);
    expect(alert['id'], isNot(message['id']));
    String? channelOf(Map<Object?, Object?> shown) =>
        (shown['platformSpecifics'] as Map)['channelId'] as String?;
    expect(channelOf(alert), channelOf(message));

    await notifications.cancel('c1');
    expect([
      for (final call in calls)
        if (call.method == 'cancel') argumentsOf(call)['id'],
    ], unorderedEquals([alert['id'], message['id']]));
  });
}
