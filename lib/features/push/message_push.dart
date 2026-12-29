import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../core/crypto/background_crypto_lock.dart';
import '../../core/network/api_client.dart';
import '../../core/notifications/message_notifications.dart';
import '../../core/notifications/push_notification_service.dart';
import '../../data/models/call_key.dart';
import '../../data/models/models.dart';
import '../../data/repositories/chat_repository.dart';
import '../../data/repositories/e2ee_repository.dart';
import '../../data/sources/session_storage.dart';
import 'push_relay.dart';

/// A push about a new message to alert the user to (MOBILE_INTEGRATION
/// §12): `new_message` or `mention`, not the silent copy of a message sent
/// from the user's own other device.
class MessagePush {
  final String chatId;
  final String messageId;
  final String senderId;
  final String senderName;
  final int? senderSignalDeviceId;
  final String? messageType;
  final bool isGroup;
  final DateTime time;

  /// This device's ciphertext, when it fitted in the push.
  final Map<String, dynamic>? envelope;

  /// View once: the push has no content, and the notification says only
  /// what it is (MOBILE_INTEGRATION §8 "View once").
  final bool viewOnce;

  /// When it disappears, if the push says (MOBILE_INTEGRATION §7
  /// "Disappearing messages").
  final DateTime? expiresAt;

  const MessagePush({
    required this.chatId,
    required this.messageId,
    required this.senderId,
    required this.senderName,
    required this.time,
    this.senderSignalDeviceId,
    this.messageType,
    this.isGroup = false,
    this.envelope,
    this.viewOnce = false,
    this.expiresAt,
  });

  /// When it disappears: as the push says, else as long after it was sent
  /// as its chat's timer says, if the chat has one.
  DateTime? expiresAfter(int disappearingSeconds) =>
      expiresAt ??
      (disappearingSeconds > 0
          ? time.add(Duration(seconds: disappearingSeconds))
          : null);

  static MessagePush? from(PushEvent event) {
    final data = event.data;
    if (!event.isChatEvent ||
        !const {'new_message', 'mention'}.contains(event.action) ||
        event.isSilent) {
      return null;
    }
    final chatId = data['chatId'], messageId = data['messageId'];
    final senderId = data['senderId'];
    if (chatId == null || messageId == null || senderId == null) return null;
    final content = data['envelope'], type = data['envelopeType'];
    final sentAt = int.tryParse(data['timestamp'] ?? '');
    final name = data['senderName']?.trim() ?? '';
    return MessagePush(
      chatId: chatId,
      messageId: messageId,
      senderId: senderId,
      senderName: name.isEmpty ? senderId : name,
      senderSignalDeviceId: int.tryParse(data['senderSignalDeviceId'] ?? ''),
      messageType: data['messageType'],
      isGroup: data['isGroup'] == 'true',
      time: sentAt == null
          ? DateTime.now()
          : DateTime.fromMillisecondsSinceEpoch(sentAt),
      envelope: content == null || content.isEmpty || type == null
          ? null
          : {'type': type, 'content': content},
      viewOnce: data['viewOnce'] == 'true',
      expiresAt: DateTime.tryParse(data['expiresAt'] ?? '')?.toLocal(),
    );
  }

  /// Decrypts the message for its notification. A message that can't be
  /// read here (no envelope in the push, or a broken session) still says
  /// who it's from.
  ///
  /// [text] is the message already read some other way, e.g. fetched from
  /// the server because it didn't fit in the push.
  ///
  /// `null` for a call's key, which is for the app itself: the call rings.
  Future<MessageNotice?> notice(
    E2eeRepository e2ee,
    Account account, {
    String? chatTitle,
    String? text,
  }) async {
    if (viewOnce) {
      return MessageNotice(
        chatId: chatId,
        senderId: senderId,
        senderName: senderName,
        text: ViewOnce.ofType(messageType).preview,
        chatTitle: chatTitle,
        isGroup: isGroup,
        time: time,
      );
    }
    Map<String, dynamic>? payload;
    if (text == null) {
      try {
        payload = await e2ee.decrypt(
          account,
          chatId: chatId,
          messageId: messageId,
          senderId: senderId,
          senderSignalDeviceId: senderSignalDeviceId,
          envelope: envelope,
          anyVersion: true,
        );
      } on Object catch (e) {
        debugPrint('Message $messageId not decrypted for its notification: $e');
      }
    }
    if (CallKey.isIn(payload)) return null;
    return MessageNotice(
      chatId: chatId,
      senderId: senderId,
      senderName: senderName,
      text:
          text ??
          (payload == null
              ? 'New message'
              : ChatWBeeChatRepository.previewOf(payload, messageType)),
      chatTitle: chatTitle,
      isGroup: isGroup,
      time: time,
    );
  }
}

/// An alert from ChatWBee (MOBILE_INTEGRATION §12): an announcement in a
/// group, a welcome, or a message from its team to the user. Not encrypted:
/// the push brings the title and text to show. While the app is in the
/// background the phone shows it itself; while it's open the app does.
class AnnouncementPush {
  final String chatId;
  final String title;
  final String body;

  const AnnouncementPush({
    required this.chatId,
    required this.title,
    required this.body,
  });

  static const actions = {'group_announcement', 'group_welcome'};

  /// `null` for the silent copy that comes too, to refresh the chat.
  static AnnouncementPush? from(PushEvent event) {
    final chatId = event.chatId;
    final title = event.title?.trim() ?? '', body = event.body?.trim() ?? '';
    if (!event.isChatEvent ||
        !actions.contains(event.action) ||
        event.isSilent ||
        chatId == null ||
        (title.isEmpty && body.isEmpty)) {
      return null;
    }
    return AnnouncementPush(
      chatId: chatId,
      title: title.isEmpty ? 'ChatWBee' : title,
      body: body,
    );
  }
}

/// Android, in FCM's isolate: a new message while the app is in the
/// background or closed. The app's isolate shows it if it's alive;
/// otherwise this isolate decrypts it and shows it.
Future<void> handleBackgroundMessagePush(PushEvent event) async {
  if (!Platform.isAndroid) return;
  final push = MessagePush.from(event);
  if (push == null) return;
  if (await PushRelay.forward(event.data)) return;

  final storage = SessionStorage();
  final session = await storage.readSession();
  final account = session?.account;
  if (session == null || account == null || account.user.id == push.senderId) {
    return;
  }
  final notice = await BackgroundCryptoLock.hold(() async {
    final e2ee = E2eeRepository(
      api: ApiClient()..token = session.token,
      sessionStorage: storage,
    );
    // The server takes no requests from a locked app, so nothing is
    // fetched: what the push carries is all there is.
    final notice = await push.notice(e2ee, account);
    final expiresAt = push.expiresAt;
    if (expiresAt != null) await e2ee.noteExpiry(push.messageId, expiresAt);
    await e2ee.flush();
    return notice;
  });
  if (notice != null) await MessageNotifications().show(notice);
}
