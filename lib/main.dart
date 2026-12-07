import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/notifications/push_notification_service.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/theme_mode_provider.dart';
import 'features/auth/view/auth_gate.dart';
import 'features/calls/services/call_alerts.dart';
import 'features/calls/view/call_overlay.dart';

/// Pushes that arrive while the app is in the background or closed. Runs
/// in its own isolate: rings for incoming calls on Android.
@pragma('vm:entry-point')
Future<void> onBackgroundPush(RemoteMessage message) async {
  try {
    await handleBackgroundCallPush(PushEvent.fromData(message.data));
  } on Object catch (e) {
    debugPrint('Background push failed: $e');
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();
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
