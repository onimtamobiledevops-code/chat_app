import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/notifications/push_notification_service.dart';
import '../../data/repositories/devices_repository.dart';
import '../../data/repositories/e2ee_repository.dart';
import '../auth/providers/auth_provider.dart';
import '../chats/providers/chats_provider.dart';
import '../conversation/providers/conversation_provider.dart';
import '../devices/providers/devices_provider.dart';
import '../encryption/providers/e2ee_provider.dart';

/// While someone is signed in (pending devices and accounts waiting for
/// approval too): sends this device's FCM token to ChatWBee, again
/// whenever FCM rotates it (MOBILE_INTEGRATION §4), and acts on pushes
/// that arrive while the app is open (§12).
///
/// Watched by AuthGate, so it lives as long as the app. Sends the token
/// again after each unlock, in case the server refused it while locked.
final pushHandlerProvider = Provider<void>((ref) {
  final (userId, _) = ref.watch(
    authProvider.select(
      (auth) => (auth.value?.user.id, auth.value?.canUseApp ?? false),
    ),
  );
  if (userId == null) return;

  final push = ref.watch(pushNotificationServiceProvider);
  final devices = ref.watch(devicesRepositoryProvider);
  var active = true;
  ref.onDispose(() => active = false);

  Future<void> send(String? token) async {
    if (!active || token == null || token.isEmpty) return;
    try {
      await devices.setFcmToken(token);
    } on Object catch (e) {
      debugPrint('Could not send the FCM token: $e');
    }
  }

  push.token().then(send).catchError((Object e) {
    debugPrint('No FCM token: $e');
  });
  final subscriptions = <StreamSubscription<Object?>>[
    push.tokenRefreshes.listen(send, onError: (_) {}),
    push.foregroundEvents.listen(
      (event) => _handle(ref, event),
      onError: (_) {},
    ),
  ];
  ref.onDispose(() {
    for (final subscription in subscriptions) {
      subscription.cancel();
    }
  });
});

void _handle(Ref ref, PushEvent event) {
  if (!event.isChatEvent) return; // Calls aren't supported yet.
  final chatId = event.chatId;

  void refreshChat() {
    ref.read(chatsProvider.notifier).refresh();
    if (chatId != null && ref.exists(conversationProvider(chatId))) {
      ref.read(conversationProvider(chatId).notifier).catchUp();
    }
  }

  switch (event.action) {
    case 'new_message' || 'mention' || 'message_edited' || 'message_restored':
      refreshChat();
    case 'message_deleted' ||
        'message_hidden' ||
        'message_reaction' ||
        'messages_read':
      ref.read(chatsProvider.notifier).refresh();
      if (chatId != null && ref.exists(conversationProvider(chatId))) {
        ref.read(conversationProvider(chatId).notifier).reloadLatest();
      }
    case 'device_linked' || 'device_removed' || 'device_identity_changed':
      ref.read(e2eeRepositoryProvider).forgetChatDevices();
      ref.invalidate(devicesProvider);
    case 'device_link_approved' ||
        'device_link_rejected' ||
        'account_status_changed':
      ref.read(authProvider.notifier).refresh();
    case 'device_promoted_primary':
      ref.read(authProvider.notifier).refresh();
      ref.invalidate(devicesProvider);
    case 'history_rotation_needed' || 'history_key_changed':
      ref.read(e2eeProvider.notifier).check();
    case 'account_deleted':
      ref.read(authProvider.notifier).signOut();
    case final String action when action.startsWith('group_'):
      ref.read(e2eeRepositoryProvider).forgetChatDevices();
      ref.read(chatsProvider.notifier).refresh();
  }
}
