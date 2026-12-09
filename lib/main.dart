import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/media/photo_picker.dart';
import 'core/notifications/push_notification_service.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/theme_mode_provider.dart';
import 'features/auth/view/auth_gate.dart';
import 'features/calls/services/call_alerts.dart';
import 'features/calls/view/call_overlay.dart';
import 'features/push/message_push.dart';
import 'features/push/push_relay.dart';

/// Pushes that arrive while the app is in the background or closed. On
/// Android it runs in its own isolate: rings for incoming calls, and shows
/// new messages, decrypted (MOBILE_INTEGRATION §12). On iOS it runs in the
/// app's: call events go to the app, so a call that's over stops ringing.
@pragma('vm:entry-point')
Future<void> onBackgroundPush(RemoteMessage message) async {
  try {
    final event = PushEvent.fromData(message.data);
    if (Platform.isIOS && !event.isChatEvent && PushRelay.deliver(event)) {
      return;
    }
    if (event.isChatEvent) {
      await handleBackgroundMessagePush(event);
    } else {
      await handleBackgroundCallPush(event);
    }
  } on Object catch (e) {
    debugPrint('Background push failed: $e');
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  useSystemPhotoPicker();
  await Firebase.initializeApp();
  PushRelay.listen();
  FirebaseMessaging.onBackgroundMessage(onBackgroundPush);
  runApp(const ProviderScope(child: ChatApp()));
}

class ChatApp extends ConsumerWidget {
  const ChatApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);
    final palette = ref.watch(appThemePaletteProvider);
    return MaterialApp(
      title: 'ChatWBee',
      debugShowCheckedModeBanner: false,
      navigatorKey: rootNavigatorKey,
      theme: AppTheme.light(palette),
      darkTheme: AppTheme.dark(palette),
      themeMode: themeMode,
      builder: (context, child) => CallOverlay(child: child!),
      home: const AuthGate(),
    );
  }
}
