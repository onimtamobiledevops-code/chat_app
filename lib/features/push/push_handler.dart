import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/notifications/message_notifications.dart';
import '../../core/notifications/push_notification_service.dart';
import '../../core/utils/foreground.dart';
import '../../data/models/models.dart';
import '../../data/repositories/chat_repository.dart';
import '../../data/repositories/devices_repository.dart';
import '../../data/repositories/e2ee_repository.dart';
import '../auth/providers/auth_provider.dart';
import '../calls/providers/call_history_provider.dart';
import '../calls/providers/call_provider.dart';
import '../calls/services/call_alerts.dart';
import '../calls/services/call_keys.dart';
import '../chats/providers/chats_provider.dart';
import '../conversation/providers/conversation_provider.dart';
import '../devices/providers/devices_provider.dart';
import '../encryption/providers/e2ee_provider.dart';
import '../groups/providers/groups_provider.dart';
import '../realtime/realtime.dart';
import 'message_push.dart';
import 'open_chat.dart';
import 'push_relay.dart';

/// While someone is signed in (pending devices and accounts waiting for
/// approval too): sends this device's FCM token to ChatWBee, again
/// whenever FCM rotates it (MOBILE_INTEGRATION §4), acts on pushes that
/// arrive while the app is open (§12), shows new messages as
/// notifications, and opens the chat of one the user taps.
///
/// Listened to by AuthGate, so it lives as long as the app. Sends the token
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

  // A tapped notification opens its chat, once the chats are on screen.
  final notifications = ref.watch(messageNotificationsProvider);
  void open(String? chatId) {
    if (active && chatId != null && chatId.isNotEmpty) {
      ref.read(openChatRequestProvider.notifier).request(chatId);
    }
  }

  notifications.onOpen = open;
  notifications.launchedFrom().then(open).catchError((Object e) {
    debugPrint('Notification launch not read: $e');
  });
  push.openedFrom().then((event) => open(event?.chatId)).catchError((Object e) {
    debugPrint('Push launch not read: $e');
  });

  final subscriptions = <StreamSubscription<Object?>>[
    push.opened.listen((event) => open(event.chatId), onError: (_) {}),
    // Pushes that came while the app was in the background: new messages
    // FCM's isolate passed over (Android), call events (iOS).
    PushRelay.events.listen(
      (event) => event.isChatEvent ? _notify(ref, event) : _handle(ref, event),
      onError: (_) {},
    ),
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

/// Call events from Firestore while the app is open: sooner than FCM's
/// (MOBILE_INTEGRATION §13). Listened to by AuthGate.
final callSignalsProvider = Provider<void>((ref) {
  final realtime = ref.watch(realtimeProvider).value;
  if (realtime == null) return;
  final subscription = realtime.callSignals().listen(
    (event) => _handle(ref, event),
    onError: (Object e) => debugPrint('Call signals stopped: $e'),
  );
  ref.onDispose(subscription.cancel);
});

/// Call events already handled: FCM and Firestore both bring each one.
final _handledCallEventsProvider = Provider<Set<String>>((ref) => {});

void _handle(Ref ref, PushEvent event) {
  final chatId = event.chatId;
  if (!event.isChatEvent) {
    final handled = ref.read(_handledCallEventsProvider);
    final data = event.data;
    // Who: a group call has one "left" for each person.
    final who = data['senderId'] ?? data['userId'] ?? '';
    final key = '${data['callId']} ${data['msg_type']} ${event.action} $who';
    if (!handled.add(key)) return;
    if (handled.length > 100) handled.remove(handled.first);
    ref.read(callProvider.notifier).onPush(event);
    // The chat's "Join" banner, and the call's line in the chat.
    if (chatId != null) ref.invalidate(activeCallProvider(chatId));
    if (const {'23', '25'}.contains(event.data['msg_type'])) {
      ref.read(chatsProvider.notifier).refreshFor(chatId);
    }
    return;
  }
  bool isOpen(String? chatId) =>
      chatId != null && ref.exists(conversationProvider(chatId));

  switch (event.action) {
    case 'new_message' || 'mention':
      ref.read(chatsProvider.notifier).refreshFor(chatId);
      if (isOpen(chatId)) {
        ref.read(conversationProvider(chatId!).notifier).catchUp();
      }
      _notify(ref, event);
    case 'message_edited' ||
        'message_restored' ||
        'message_deleted' ||
        'message_hidden' ||
        'message_reaction' ||
        // A view once message was opened: by someone, or by the user on
        // another device (MOBILE_INTEGRATION §8).
        'message_viewed':
      _refreshMessage(ref, chatId, event.messageId);
    case 'messages_read':
      ref.read(chatsProvider.notifier).refreshFor(chatId);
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
    case 'account_deleted' || 'device_signed_out':
      // An admin deleted the account, or the primary, an admin or a
      // recovery signed this device out.
      ref.read(authProvider.notifier).signedOutElsewhere();
    case 'pin_status_changed':
      // An admin reset the PIN or sent a one-time PIN: show its screen.
      ref.read(authProvider.notifier).refresh();
    case 'group_announcement' || 'group_welcome' || 'group_admin_message':
      // From ChatWBee: an alert, and a silent copy to refresh the chat. No
      // one joined or left.
      ref.read(chatsProvider.notifier).refreshFor(chatId);
      if (isOpen(chatId)) {
        ref.read(conversationProvider(chatId!).notifier).catchUp();
      }
      _announce(ref, event);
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
      ref.read(chatsProvider.notifier).refreshFor(chatId);
      if (isOpen(chatId)) {
        ref.read(conversationProvider(chatId!).notifier).catchUp();
      }
  }
}

/// Whether the user is looking at the chat.
bool _isOnScreen(Ref ref, String chatId) {
  return isAppInForeground && ref.exists(conversationProvider(chatId));
}

/// An alert from ChatWBee that came while the app is open, unless its chat
/// is on screen. Muting the chat doesn't stop it (MOBILE_INTEGRATION §7).
Future<void> _announce(Ref ref, PushEvent event) async {
  final push = AnnouncementPush.from(event);
  if (push == null || _isOnScreen(ref, push.chatId)) return;
  try {
    if (!await _mayTell(ref, push.chatId)) return;
    await ref
        .read(messageNotificationsProvider)
        .showAnnouncement(
          chatId: push.chatId,
          title: push.title,
          body: push.body,
        );
  } on Object catch (e) {
    debugPrint('Announcement not shown: $e');
  }
}

/// Whether a notification may say what came in the chat. After a wrong PIN
/// the server lists no chats, and nothing may tell that there are any
/// (MOBILE_INTEGRATION §3).
Future<bool> _mayTell(Ref ref, String chatId) async {
  bool isLocked() => !(ref.read(authProvider).value?.canUseApp ?? false);
  if (isLocked()) return true;
  bool isListed() =>
      ref.read(chatsProvider).value?.any((chat) => chat.id == chatId) ?? false;
  if (isListed()) return true;
  // Maybe a new chat.
  await ref.read(chatsProvider.notifier).refresh();
  return ref.mounted && (isLocked() || isListed());
}

/// A new message's notification, unless its chat is on screen.
Future<void> _notify(Ref ref, PushEvent event) async {
  final push = MessagePush.from(event);
  final account = ref.read(authProvider).value;
  if (push == null || account == null || push.senderId == account.user.id) {
    return;
  }
  if (_isOnScreen(ref, push.chatId)) return;
  try {
    if (!await _mayTell(ref, push.chatId)) return;
    final chat = ref.read(chatNoticesProvider)[push.chatId];
    // The server sends a muted chat's messages silently; this is in case
    // one comes with a sound anyway.
    if (chat?.isMuted ?? false) return;
    var isCallKey = false;
    String? text;
    if (push.envelope == null && !push.viewOnce && account.canUseApp) {
      // Too big for the push: read it from the server.
      final message = await ref
          .read(chatRepositoryProvider)
          .fetchMessage(push.chatId, push.messageId);
      if (message != null && message.isReadable) text = message.preview;
      isCallKey = message?.kind == MessageKind.callKey;
    }
    final notice = isCallKey
        ? null
        : await push.notice(
            ref.read(e2eeRepositoryProvider),
            account,
            chatTitle: push.isGroup ? chat?.name : null,
            text: text,
          );
    if (notice == null) {
      // A call's key: nothing for the user to read.
      if (!account.canUseApp) return;
      await ref.read(callKeysProvider).seen(push.chatId, push.messageId);
      if (ref.mounted) {
        ref.read(chatsProvider.notifier).refreshFor(push.chatId);
      }
      return;
    }
    await ref.read(messageNotificationsProvider).show(notice);
    // Its text and notification go when it disappears, even if the chat
    // isn't opened (MOBILE_INTEGRATION §7 "Disappearing messages").
    final expiresAt = push.expiresAfter(chat?.disappearingSeconds ?? 0);
    if (expiresAt != null) {
      await ref
          .read(e2eeRepositoryProvider)
          .noteExpiry(push.messageId, expiresAt);
    }
  } on Object catch (e) {
    debugPrint('Message notification not shown: $e');
  }
}

/// Reads a changed message again (MOBILE_INTEGRATION §12): an edit brings
/// new envelopes, a delete a placeholder, a hide removes it here too. Read
/// before the chat list, so its preview shows the change.
Future<void> _refreshMessage(Ref ref, String? chatId, String? messageId) async {
  if (chatId != null && ref.exists(conversationProvider(chatId))) {
    final open = ref.read(conversationProvider(chatId).notifier);
    await (messageId == null
        ? open.reloadLatest()
        : open.refreshMessage(messageId));
  } else if (chatId != null && messageId != null) {
    try {
      await ref.read(chatRepositoryProvider).fetchMessage(chatId, messageId);
    } on Object catch (e) {
      debugPrint('Reading message $messageId failed: $e');
    }
  }
  ref.read(chatsProvider.notifier).refreshFor(chatId);
}
