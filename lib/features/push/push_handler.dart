import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/notifications/push_notification_service.dart';
import '../../data/repositories/chat_repository.dart';
import '../../data/repositories/devices_repository.dart';
import '../../data/repositories/e2ee_repository.dart';
import '../auth/providers/auth_provider.dart';
import '../calls/providers/call_history_provider.dart';
import '../calls/providers/call_provider.dart';
import '../calls/services/call_alerts.dart';
import '../chats/providers/chats_provider.dart';
import '../conversation/providers/conversation_provider.dart';
import '../devices/providers/devices_provider.dart';
import '../encryption/providers/e2ee_provider.dart';
import '../groups/providers/groups_provider.dart';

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

  // iOS rings for calls from PushKit pushes (MOBILE_INTEGRATION §12).
  final alerts = ref.watch(callAlertsProvider);
  Future<void> sendVoipToken() async {
    final token = await alerts.voipToken();
    if (!active || token == null) return;
    try {
      await devices.setVoipToken(token);
    } on Object catch (e) {
      debugPrint('Could not send the VoIP token: $e');
    }
  }

  sendVoipToken();
  final subscriptions = <StreamSubscription<Object?>>[
    push.tokenRefreshes.listen(send, onError: (_) {}),
    alerts.voipTokenChanges.listen((_) => sendVoipToken(), onError: (_) {}),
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
  final chatId = event.chatId;
  if (!event.isChatEvent) {
    ref.read(callProvider.notifier).onPush(event);
    // The chat's "Join" banner, and the call's line in the chat.
    if (chatId != null) ref.invalidate(activeCallProvider(chatId));
    if (const {'23', '25'}.contains(event.data['msg_type'])) {
      ref.read(chatsProvider.notifier).refresh();
    }
    return;
  }
  bool isOpen(String? chatId) =>
      chatId != null && ref.exists(conversationProvider(chatId));

  switch (event.action) {
    case 'new_message' || 'mention':
      ref.read(chatsProvider.notifier).refresh();
      if (isOpen(chatId)) {
        ref.read(conversationProvider(chatId!).notifier).catchUp();
      }
    case 'message_edited' ||
        'message_restored' ||
        'message_deleted' ||
        'message_hidden' ||
        'message_reaction':
      _refreshMessage(ref, chatId, event.messageId);
    case 'messages_read':
      ref.read(chatsProvider.notifier).refresh();
      if (isOpen(chatId)) {
        ref.read(conversationProvider(chatId!).notifier).reloadLatest();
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
    case 'group_removed' || 'group_left' || 'group_deleted':
      // No longer in the group: it leaves the chat list.
      if (chatId != null) {
        ref.read(chatsProvider.notifier).remove(chatId);
        ref.invalidate(groupProvider(chatId));
      }
      ref.read(chatsProvider.notifier).refresh();
    case final String action when action.startsWith('group_'):
      // Members, admins, name, photo or settings changed. New or removed
      // members change the devices messages are encrypted for.
      ref.read(e2eeRepositoryProvider).forgetChatDevices();
      if (chatId != null) ref.invalidate(groupProvider(chatId));
      ref.read(chatsProvider.notifier).refresh();
      if (isOpen(chatId)) {
        ref.read(conversationProvider(chatId!).notifier).catchUp();
      }
  }
}

/// Reads a changed message again (MOBILE_INTEGRATION §12): an edit brings
/// new envelopes, a delete a placeholder, a hide removes it here too. Read
/// before the chat list, so its preview shows the change.
Future<void> _refreshMessage(Ref ref, String? chatId, String? messageId) async {
  if (chatId != null && messageId != null) {
    if (ref.exists(conversationProvider(chatId))) {
      await ref
          .read(conversationProvider(chatId).notifier)
          .refreshMessage(messageId);
    } else {
      try {
        await ref.read(chatRepositoryProvider).fetchMessage(chatId, messageId);
      } on Object catch (e) {
        debugPrint('Reading message $messageId failed: $e');
      }
    }
  }
  ref.read(chatsProvider.notifier).refresh();
}
