import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/utils/ids.dart';
import '../../core/utils/text_format.dart';
import '../../features/auth/providers/auth_provider.dart';
import '../models/call_key.dart';
import '../models/models.dart';
import 'attachment_repository.dart';
import 'e2ee_repository.dart';

/// One page of a chat's messages, oldest first.
class MessagePage {
  final List<Message> messages;
  final bool hasMore;

  /// Pass as `before` to load the next older page.
  final int? nextCursor;

  /// How long after sending a message can be deleted for everyone, as an
  /// admin set it; 0 for no limit (MOBILE_INTEGRATION §8).
  final int deleteForEveryoneMinutes;

  const MessagePage(
    this.messages, {
    this.hasMore = false,
    this.nextCursor,
    this.deleteForEveryoneMinutes = 0,
  });
}

/// A view once message's content, opened to be shown once and kept
/// nowhere (MOBILE_INTEGRATION §8 "View once"): its text, and its file,
/// in memory.
class ViewOnceContent {
  final String text;
  final MessageAttachment? attachment;
  final Uint8List? bytes;

  const ViewOnceContent({this.text = '', this.attachment, this.bytes});
}

/// Why a view once message can't be shown.
class ViewOnceException implements Exception {
  final String message;

  /// It can't be opened again: it was opened already, here or on another
  /// of the user's devices, or this open was used up without showing it.
  final bool used;

  const ViewOnceException(this.message, {this.used = false});

  static const opened = ViewOnceException(
    'You already opened this.',
    used: true,
  );

  @override
  String toString() => message;
}

/// The contract the UI depends on (MOBILE_INTEGRATION §7–§9).
abstract class ChatRepository {
  /// Pinned first, then by latest activity, with decrypted previews.
  Future<List<Chat>> fetchChats();

  /// The chats the user hid, in the same shape.
  Future<List<Chat>> fetchHiddenChats();

  /// The newest page, or the page older than [before].
  Future<MessagePage> fetchMessages(String chatId, {int? before});

  /// Everything newer than [after], to catch up.
  Future<List<Message>> fetchNewer(String chatId, int after);

  /// How far each message newer than [after] got, by id: no push says that
  /// one was delivered. Nothing is decrypted.
  Future<Map<String, MessageStatus>> fetchStatuses(String chatId, int after);

  /// One message, e.g. after a push says it changed. `null` if it was
  /// deleted for good or hidden.
  Future<Message?> fetchMessage(String chatId, String messageId);

  /// Whether one of the [unread] newest messages from others in [chatId]
  /// names the user with "@", for the "@" on the chat list. Nothing is
  /// decrypted: the server keeps whom a message mentions in the clear
  /// (MOBILE_INTEGRATION §5.4, "Message object").
  Future<bool> mentionsInUnread(String chatId, int unread);

  /// Encrypts the file of [attachment] and uploads it to [chatId].
  Future<MessageAttachment> upload(String chatId, MessageAttachment attachment);

  /// Encrypts and uploads several files in one request, at most
  /// [AttachmentRepository.maxFilesAtOnce]. Returns them in order.
  Future<List<MessageAttachment>> uploadAll(
    String chatId,
    List<MessageAttachment> attachments,
  );

  /// Encrypts and sends [message]: its text, the reply it quotes and its
  /// uploaded attachment. Retrying with the same id never sends it twice.
  /// A view once message comes back [Message.sealed]: its text and file
  /// are gone from this phone.
  Future<Message> send(String chatId, Message message);

  /// Opens someone's view once [message], a single time for all the
  /// user's devices: its text, and its file downloaded. Throws a
  /// [ViewOnceException] if it can't be shown.
  Future<ViewOnceContent> openViewOnce(String chatId, Message message);

  /// Sends a call's media [key] to everyone in the chat, as a message the
  /// app doesn't show (MOBILE_INTEGRATION §11 "Encrypting call media").
  Future<void> sendCallKey(String chatId, CallKey key);

  /// The sender changes the text of [message].
  /// [mentions] replace the message's own.
  Future<void> edit(
    String chatId,
    Message message,
    String text, {
    List<Mention> mentions = const [],
  });

  /// The sender deletes [messageId] for everyone. [restore] undoes it.
  /// Refused with a 403 once [MessagePage.deleteForEveryoneMinutes] passed.
  Future<void> deleteForEveryone(String chatId, String messageId);

  Future<void> restore(String chatId, String messageId);

  /// Hides [messageId] on all of the user's own devices.
  Future<void> deleteForMe(String chatId, String messageId);

  /// The same emoji again removes it. Returns whether it's now set.
  Future<bool> react(String chatId, String messageId, String emoji);

  /// Sends [message] to each of [toChatIds]. Returns the chats it couldn't
  /// be sent to. Photos forwarded together share an [albumId] there.
  Future<List<String>> forward(
    String chatId,
    Message message,
    List<String> toChatIds, {
    String? albumId,
  });

  /// Who has read [messageId], and when.
  Future<List<ReadReceipt>> seenBy(String chatId, String messageId);

  Future<void> markRead(String chatId, List<String> messageIds);

  /// Finds or creates the 1:1 chat with [userId]. Returns its id.
  Future<String> openChat(String userId);

  Future<void> setPinned(String chatId, bool pinned);

  /// Adds the chat to the user's favourites, or takes it off, on all their
  /// devices. Doing it twice is fine.
  Future<void> setFavourite(String chatId, bool favourite);

  /// The user's starred and pinned messages in [chatId].
  Future<MessageMarks> fetchMarks(String chatId);

  /// The user's starred messages in every chat, the oldest star first.
  Future<List<StarredMessage>> fetchStarred();

  /// Stars [messageId] for the user, or unstars it. Doing it twice is fine.
  Future<void> setStarred(String chatId, String messageId, bool starred);

  /// Pins [messageId] for the user, or unpins it: several can be. Only the
  /// user sees it pinned.
  Future<void> setMessagePinned(String chatId, String messageId, bool pinned);

  /// Mutes the chat on all the user's devices; returns when the mute ends
  /// (`null`: until unmuted).
  Future<DateTime?> mute(String chatId, MuteFor duration);

  /// Turns the chat's disappearing messages on or off, for everyone in it
  /// (MOBILE_INTEGRATION §7 "Disappearing messages"): only messages sent
  /// from now on. A group's admins only. Returns the chat's
  /// `disappearingSeconds` now.
  Future<int> setDisappearing(String chatId, Disappearing timer);

  /// Forgets what this device kept of a message that disappeared: its text
  /// and its files.
  Future<void> forgetLocally(String messageId);

  Future<void> unmute(String chatId);

  /// Takes the chat off the list until it's unhidden. New messages in it
  /// come silently meanwhile.
  Future<void> hide(String chatId);

  /// Puts a hidden chat back on the list.
  Future<void> unhide(String chatId);

  /// Clears the user's copy of every message in a one-to-one chat or the
  /// ChatWBee chat, on all their devices, and forgets what this device
  /// kept of it: its messages ([messageIds] too) and their files.
  Future<void> deleteChat(
    String chatId, {
    Iterable<String> messageIds = const [],
  });

  Future<void> setTyping(String chatId, bool typing);
}

/// Chats and messages from the ChatWBee API, end-to-end encrypted with
/// [E2eeRepository].
class ChatWBeeChatRepository implements ChatRepository {
  ChatWBeeChatRepository({
    required ApiClient api,
    required E2eeRepository e2ee,
    required AttachmentRepository attachments,
    required Account? Function() account,
  }) : _api = api,
       _e2ee = e2ee,
       _attachments = attachments,
       _accountOf = account;

  final ApiClient _api;
  final E2eeRepository _e2ee;
  final AttachmentRepository _attachments;
  final Account? Function() _accountOf;

  Account get _account {
    final account = _accountOf();
    if (account == null) throw const ApiException('You are signed out.');
    return account;
  }

  @override
  Future<List<Chat>> fetchChats() => _chatsAt('/chats');

  @override
  Future<List<Chat>> fetchHiddenChats() => _chatsAt('/chats/hidden');

  Future<List<Chat>> _chatsAt(String path) async {
    final account = _account;
    final body = await _api.get(path);
    final chats = <Chat>[];
    for (final json in body['chats'] as List? ?? const []) {
      chats.add(await _chat((json as Map).cast(), account));
    }
    return chats;
  }

  Future<Chat> _chat(Map<String, dynamic> json, Account account) async {
    final chatId = (json['chatId'] ?? json['id']) as String;
    final isGroup = json['isGroup'] == true;
    // Before the last message, as it's older: see [_messages].
    final lastReaction = await _lastReaction(
      json['lastReaction'],
      chatId,
      account,
    );
    final last = (json['lastMessage'] as Map?)?.cast<String, dynamic>();
    return Chat(
      id: chatId,
      user: isGroup ? _group(json, chatId) : _peer(json, account),
      isGroup: isGroup,
      lastMessage: last == null
          ? null
          : await _message(
              {
                ...last,
                'messageId': last['id'],
                if (last['isRead'] == true) 'read': true,
                if (last['isDelivered'] == true) 'delivered': true,
              },
              chatId,
              account,
              fallback: last['preview'] as String?,
              isPreview: true,
            ),
      lastReaction: lastReaction,
      lastActivity: _time(json['lastMessageTime']),
      unreadCount: (json['unreadCount'] as num?)?.toInt() ?? 0,
      isPinned: json['isPinned'] == true,
      isFavourite: json['isFavourite'] == true,
      members: [
        for (final member in json['participants'] as List? ?? const [])
          ChatMember.fromJson((member as Map).cast()),
      ],
      role: GroupRole.parse(json['role']),
      adminOnlyMessaging: json['adminOnlyMessaging'] == true,
      muted: json['isMuted'] == true,
      mutedUntil: _time(json['mutedUntil']),
      isSystem: isGroup && json['createdBy'] == 'system',
      isBlocked: !isGroup && json['isBlocked'] == true,
      disappearingSeconds: (json['disappearingSeconds'] as num?)?.toInt() ?? 0,
    );
  }

  /// A chat's `lastReaction`, with the message it's to decrypted.
  Future<LastReaction?> _lastReaction(
    Object? json,
    String chatId,
    Account account,
  ) async {
    if (json is! Map) return null;
    final userId = json['userId'], emoji = json['emoji'];
    if (userId is! String || emoji is! String) return null;
    final name = (json['userName'] as String?)?.trim() ?? '';
    final to = (json['message'] as Map?)?.cast<String, dynamic>();
    return LastReaction(
      userId: userId,
      userName: name.isEmpty ? null : name,
      emoji: emoji,
      message: to == null || (to['id'] ?? to['messageId']) is! String
          ? null
          : await _message(
              {...to, 'messageId': to['id'] ?? to['messageId']},
              chatId,
              account,
              fallback: to['preview'] as String?,
              isPreview: true,
            ),
    );
  }

  static User _group(Map<String, dynamic> json, String chatId) {
    final name = (json['groupName'] as String?)?.trim() ?? '';
    if (json['createdBy'] == 'system') {
      return User(
        id: chatId,
        name: name.isEmpty ? 'ChatWBee' : name,
        photoAsset: chatWBeeLogo,
      );
    }
    return User(
      id: chatId,
      name: name.isEmpty ? 'Group' : name,
      photoUrl: pictureUrl(json['groupAvatarUrl']),
    );
  }

  static User _peer(Map<String, dynamic> json, Account account) {
    final participants = [
      for (final member in json['participants'] as List? ?? const [])
        (member as Map).cast<String, dynamic>(),
    ];
    final other = participants.firstWhere(
      (member) => member['userId'] != account.user.id,
      orElse: () => participants.isEmpty
          ? {'userId': account.user.id}
          : participants.first,
    );
    return User.fromJson(other);
  }

  /// Its ticks (MOBILE_INTEGRATION §8). In a group, as soon as one member
  /// has it, or has read it.
  static MessageStatus _statusOf(Map<String, dynamic> json) {
    final seen = (json['seenBy'] as List?)?.isNotEmpty ?? false;
    if (json['read'] == true || seen) return MessageStatus.read;
    return json['delivered'] == true
        ? MessageStatus.delivered
        : MessageStatus.sent;
  }

  /// Turns a message from the API into what the app shows, decrypting it
  /// with this device's envelope or the history copy. A chat list
  /// [isPreview] has no `editedAt`, so any remembered text will do.
  Future<Message> _message(
    Map<String, dynamic> json,
    String chatId,
    Account account, {
    String? fallback,
    bool isPreview = false,
  }) async {
    final id = (json['messageId'] ?? json['id']) as String;
    final senderId = json['senderId'] as String?;
    final isMe = senderId == account.user.id;
    final time = _time(json['timestamp']) ?? DateTime.now();
    final status = _statusOf(json);
    final type = json['type'] as String?;
    final isEdited = json['isEdited'] == true;
    final replyToId = json['replyToMessageId'] as String?;
    final expiresAt = _time(json['expiresAt']);
    final servedFiles = [
      for (final file in json['attachments'] as List? ?? const [])
        (file as Map).cast<String, dynamic>(),
    ];

    Message build(
      String text,
      MessageKind kind, {
      MessageAttachment? attachment,
      Map<String, dynamic>? payload,
      ViewOnce? viewOnce,
    }) => Message(
      id: id,
      text: text,
      time: time,
      isMe: isMe,
      status: status,
      kind: kind,
      cursor: (json['cursor'] as num?)?.toInt(),
      senderId: senderId,
      senderName: json['senderName'] as String?,
      attachment: attachment,
      replyTo: replyToId == null || kind != MessageKind.text
          ? null
          : ReplyTo(
              messageId: replyToId,
              senderId: payload?['replySenderId'] as String?,
              preview: payload?['replyPreview'] as String? ?? '',
            ),
      statusReply: kind == MessageKind.text
          ? StatusReply.fromPayload(payload)
          : null,
      isEdited: isEdited,
      isForwarded: json['isForwarded'] == true,
      mentions: kind == MessageKind.text
          ? Mention.parse(payload?['mentions'], json['mentions'])
          : const [],
      albumId: kind == MessageKind.text && payload?['album'] is String
          ? payload!['album'] as String
          : null,
      link: kind == MessageKind.text && attachment == null
          ? MessageLink.fromPayload(payload)
          : null,
      reactions: [
        for (final reaction in json['reactions'] as List? ?? const [])
          if (reaction is Map &&
              reaction['userId'] is String &&
              reaction['emoji'] is String)
            Reaction(reaction['userId'] as String, reaction['emoji'] as String),
      ],
      systemEvent: json['systemEvent'] as String?,
      callKey: kind == MessageKind.callKey
          ? CallKey.fromPayload(payload)
          : null,
      viewOnce: viewOnce,
      expiresAt: expiresAt,
    );

    // First, as an admin can delete a system message: an announcement.
    if (json['isDeleted'] == true) {
      return build(
        json['text'] as String? ?? Message.deletedText,
        MessageKind.deleted,
      );
    }
    if (json['isSystem'] == true) {
      // The chat list may only have its `preview`.
      return build(
        json['text'] as String? ?? fallback ?? '',
        MessageKind.system,
      );
    }
    // Comes without its content, which is only fetched to be shown
    // (MOBILE_INTEGRATION §8 "View once").
    if (json['viewOnce'] == true || json['viewOnce'] == 'true') {
      final viewOnce = ViewOnce.ofType(
        type,
        opened: json['viewOnceOpened'] == true,
        senderDevice: (json['senderSignalDeviceId'] as num?)?.toInt(),
      );
      return build(viewOnce.preview, MessageKind.viewOnce, viewOnce: viewOnce);
    }
    final payload = senderId == null
        ? null
        : await _e2ee.decrypt(
            account,
            chatId: chatId,
            messageId: id,
            senderId: senderId,
            senderSignalDeviceId: (json['senderSignalDeviceId'] as num?)
                ?.toInt(),
            envelope: (json['envelope'] as Map?)?.cast(),
            history: (json['history'] as Map?)?.cast(),
            editedAt: isPreview || !isEdited
                ? null
                : json['editedAt'] as String? ?? 'edited',
            anyVersion: isPreview,
            fetchHistory: () => _historyCopy(chatId, id),
          );
    if (payload == null) {
      return fallback != null && fallback.isNotEmpty
          ? build(fallback, MessageKind.text)
          : build(Message.lockedText, MessageKind.locked);
    }
    // To be forgotten then, even if the chat isn't open; a guess made
    // from a push is put right.
    if (json.containsKey('expiresAt')) await _e2ee.noteExpiry(id, expiresAt);
    if (CallKey.isIn(payload)) {
      return build(CallKey.text, MessageKind.callKey, payload: payload);
    }

    final text = payload['text'] is String ? payload['text'] as String : '';
    final file =
        payload['attachment'] ?? (payload['attachments'] as List?)?.firstOrNull;
    MessageAttachment? attachment;
    if (file is Map) {
      final described = file.cast<String, dynamic>();
      attachment = MessageAttachment.fromPayload({
        'kind': ?type,
        ...described,
      }, server: _served(servedFiles, described['id']));
    } else if (servedFiles.isNotEmpty) {
      attachment = MessageAttachment.fromServer(servedFiles.first);
    }
    if (text.isEmpty && attachment == null) {
      return build(_typeLabel(type), MessageKind.text, payload: payload);
    }
    return build(
      text,
      MessageKind.text,
      attachment: attachment,
      payload: payload,
    );
  }

  /// The server's entry for the attachment the payload calls [id]; a
  /// forwarded message's attachment can have a new id.
  static Map<String, dynamic>? _served(
    List<Map<String, dynamic>> served,
    Object? id,
  ) {
    for (final file in served) {
      if (id != null && (file['attachmentId'] ?? file['id']) == id) return file;
    }
    return served.length == 1 ? served.first : null;
  }

  /// A message in a line, e.g. for its notification: "Hi!", "📷 Photo" or
  /// "📷 Look!".
  static String previewOf(Map<String, dynamic>? payload, String? type) {
    final text = payload?['text'] is String
        ? plainText(payload!['text'] as String).trim()
        : '';
    final label = _typeLabel(type);
    if (text.isEmpty) return label;
    if (type == null || type == 'text' || !label.contains(' ')) return text;
    return '${label.split(' ').first} $text';
  }

  static String _typeLabel(String? type) => switch (type) {
    'image' => '📷 Photo',
    'video' => '🎥 Video',
    'audio' => '🎵 Audio',
    'voice' => '🎤 Voice message',
    'file' => '📄 File',
    'sticker' => 'Sticker',
    'location' => '📍 Location',
    'contact' => '👤 Contact',
    _ => 'Message',
  };

  static DateTime? _time(Object? value) =>
      DateTime.tryParse(value as String? ?? '')?.toLocal();

  @override
  Future<MessagePage> fetchMessages(String chatId, {int? before}) async {
    final account = _account;
    final body = await _api.get(
      '/chats/${pathSegment(chatId)}/messages?limit=50'
      '${before == null ? '' : '&before=$before'}',
    );
    final messages = await _messages(body, chatId, account);
    if (before == null) unawaited(_e2ee.checkSecurityCodes(account, chatId));
    return MessagePage(
      messages,
      hasMore: body['hasMore'] == true,
      nextCursor: (body['nextCursor'] as num?)?.toInt(),
      deleteForEveryoneMinutes:
          (body['deleteForEveryoneMinutes'] as num?)?.toInt() ?? 0,
    );
  }

  @override
  Future<List<Message>> fetchNewer(String chatId, int after) async {
    final account = _account;
    final body = await _api.get(
      '/chats/${pathSegment(chatId)}/messages?after=$after&limit=100',
    );
    final messages = await _messages(body, chatId, account);
    if (messages.isNotEmpty) {
      unawaited(_e2ee.checkSecurityCodes(account, chatId));
    }
    return messages;
  }

  @override
  Future<Map<String, MessageStatus>> fetchStatuses(
    String chatId,
    int after,
  ) async {
    final body = await _api.get(
      '/chats/${pathSegment(chatId)}/messages?after=$after&limit=100',
    );
    return {
      for (final message in body['messages'] as List? ?? const [])
        if (message case {'messageId': final String id})
          id: _statusOf(message.cast()),
    };
  }

  @override
  Future<bool> mentionsInUnread(String chatId, int unread) async {
    if (unread <= 0) return false;
    final me = _account.user.id;
    // The user's own messages come between the unread ones.
    final body = await _api.get(
      '/chats/${pathSegment(chatId)}/messages'
      '?limit=${(unread + 20).clamp(20, 100)}',
    );
    final messages = body['messages'] as List? ?? const [];
    var counted = 0;
    // Oldest first: from the newest back, as the chat list counts them.
    for (final json in messages.reversed) {
      if (json is! Map || json['senderId'] == me) continue;
      // The app's own lines in a group aren't counted, the team's are
      // ([Message.isFromTeam]).
      if (json['isSystem'] == true &&
          !const {
            'announcement',
            'welcome',
            'admin_message',
          }.contains(json['systemEvent'])) {
        continue;
      }
      final mentions = json['mentions'];
      if (json['isDeleted'] != true &&
          mentions is List &&
          mentions.contains(me)) {
        return true;
      }
      if (++counted >= unread) break;
    }
    return false;
  }

  Future<List<Message>> _messages(
    Map<String, dynamic> body,
    String chatId,
    Account account,
  ) async => [
    // In order, oldest first: a Signal session must see its first
    // message before the next ones.
    for (final json in body['messages'] as List? ?? const [])
      await _message((json as Map).cast(), chatId, account),
  ];

  /// The history copy of a message, which the server only sends when asked
  /// once there's an envelope: for when the envelope can't be opened
  /// (MOBILE_INTEGRATION §5.6).
  Future<Map<String, dynamic>?> _historyCopy(
    String chatId,
    String messageId,
  ) async {
    final body = await _api.get(
      '/chats/${pathSegment(chatId)}/messages/${pathSegment(messageId)}'
      '?includeHistory=true',
    );
    final message = (body['message'] as Map?)?.cast<String, dynamic>();
    return (message?['history'] as Map?)?.cast();
  }

  @override
  Future<Message?> fetchMessage(String chatId, String messageId) async {
    final account = _account;
    try {
      final body = await _api.get(
        '/chats/${pathSegment(chatId)}/messages/${pathSegment(messageId)}',
      );
      final json = (body['message'] as Map?)?.cast<String, dynamic>();
      return json == null ? null : await _message(json, chatId, account);
    } on ApiException catch (e) {
      if (e.statusCode != 404) rethrow;
      await _forgetLocally(messageId);
      return null;
    }
  }

  @override
  Future<MessageAttachment> upload(
    String chatId,
    MessageAttachment attachment,
  ) => _attachments.upload(chatId, attachment);

  @override
  Future<List<MessageAttachment>> uploadAll(
    String chatId,
    List<MessageAttachment> attachments,
  ) => _attachments.uploadAll(chatId, attachments);

  /// What goes inside the envelopes (MOBILE_INTEGRATION §5.4): the text,
  /// the quoted reply or status, the attachment's key, who is
  /// "@"-mentioned, the album it was sent in and a link's preview.
  static Map<String, dynamic> _payload(Message message) {
    final reply = message.replyTo;
    return {
      'text': message.text,
      if (reply != null) ...{
        'replyPreview': reply.preview,
        'replySenderId': ?reply.senderId,
      },
      if (message.attachment != null)
        'attachment': message.attachment!.toPayload(),
      if (message.mentions.isNotEmpty)
        'mentions': [for (final mention in message.mentions) mention.toJson()],
      'album': ?message.albumId,
      'preview': ?message.link?.toJson(),
      'statusReply': ?message.statusReply?.toJson(),
    };
  }

  @override
  Future<Message> send(String chatId, Message outgoing) async {
    final account = _account;
    final attachment = outgoing.attachment;
    if (attachment != null && attachment.id == null) {
      throw const ApiException('The file has not been uploaded yet.');
    }
    var message = outgoing;
    // A chat of many devices gets the link's small picture: each device
    // gets its own copy (MOBILE_INTEGRATION §6 "Link previews").
    final link = message.link;
    if (link?.smallImage != null) {
      message = message.copyWith(
        link: link!.forDevices(await _e2ee.deviceCount(chatId)),
      );
    }
    final viewOnce = message.viewOnce != null;
    final sent = await _e2ee.send(
      account,
      chatId: chatId,
      messageId: message.id,
      payload: _payload(message),
      type: message.type,
      replyToMessageId: message.replyTo?.messageId,
      attachmentIds: [?attachment?.id],
      mentions: [for (final mention in message.mentions) mention.userId],
      viewOnce: viewOnce,
    );
    // Disappearing: when the server says, else as long after it was sent
    // as the chat's timer.
    final lasts = message.expiresAt?.difference(message.time);
    final expiresAt = sent.saysExpiry
        ? sent.expiresAt
        : lasts == null
        ? null
        : sent.time.add(lasts);
    final done = message.copyWith(
      status: MessageStatus.sent,
      cursor: sent.cursor,
      time: sent.time,
      expiresAt: expiresAt,
      dropExpiry: expiresAt == null,
    );
    if (expiresAt != null && !viewOnce) {
      await _e2ee.noteExpiry(message.id, expiresAt);
    }
    if (!viewOnce) return done;
    // The sender never sees it again (MOBILE_INTEGRATION §8 "View once").
    try {
      await _attachments.forget(message.id);
    } on Object catch (e) {
      debugPrint('The file of view once ${message.id} stayed: $e');
    }
    return done.sealed();
  }

  @override
  Future<ViewOnceContent> openViewOnce(String chatId, Message message) async {
    final account = _account;
    final senderId = message.senderId;
    if (message.isMe || senderId == null) {
      throw const ViewOnceException(
        "You can't open your own view once message.",
      );
    }
    final Map<String, dynamic> body;
    try {
      body = await _api.post('${_messagePath(chatId, message.id)}/open');
    } on ApiException catch (e) {
      throw switch (e.statusCode) {
        410 => ViewOnceException.opened,
        409 => const ViewOnceException(
          "This can't be opened on this device. "
          'Try another of your devices.',
        ),
        403 => const ViewOnceException(
          "You can't open your own view once message.",
        ),
        404 => const ViewOnceException(
          'This message is no longer available.',
          used: true,
        ),
        _ => e,
      };
    }
    // From here on it's been opened: it can't be fetched again.
    final payload = await _e2ee.decrypt(
      account,
      chatId: chatId,
      messageId: message.id,
      senderId: senderId,
      senderSignalDeviceId:
          (body['senderSignalDeviceId'] as num?)?.toInt() ??
          message.viewOnce?.senderDevice,
      envelope: (body['envelope'] as Map?)?.cast(),
      history: (body['history'] as Map?)?.cast(),
      remember: false,
    );
    if (payload == null) {
      throw const ViewOnceException(
        "This couldn't be opened on this device.",
        used: true,
      );
    }
    final text = payload['text'] is String ? payload['text'] as String : '';
    final served = [
      for (final file in body['attachments'] as List? ?? const [])
        if (file is Map) file.cast<String, dynamic>(),
    ];
    final file =
        payload['attachment'] ?? (payload['attachments'] as List?)?.firstOrNull;
    if (file is! Map) return ViewOnceContent(text: text);
    final described = file.cast<String, dynamic>();
    final attachment = MessageAttachment.fromPayload({
      'kind': ?message.viewOnce?.kind?.name,
      ...described,
    }, server: _served(served, described['id']));
    try {
      return ViewOnceContent(
        text: text,
        attachment: attachment,
        bytes: await _attachments.download(attachment),
      );
    } on Object catch (e) {
      debugPrint('The file of view once ${message.id} not downloaded: $e');
      throw const ViewOnceException(
        "The file couldn't be downloaded.",
        used: true,
      );
    }
  }

  @override
  Future<void> sendCallKey(String chatId, CallKey key) => _e2ee.send(
    _account,
    chatId: chatId,
    messageId: CallKey.messageIdFor(key.callId, chatId),
    payload: key.toPayload(),
  );

  @override
  Future<void> edit(
    String chatId,
    Message message,
    String text, {
    List<Mention> mentions = const [],
  }) async {
    final account = _account;
    final original = await _e2ee.payloadOf(message.id) ?? _payload(message);
    // An edit that takes the link out drops its preview.
    final link = message.link?.isFirstIn(text) ?? false ? message.link : null;
    final payload = MessageLink.inPayload({...original, 'text': text}, link)
      ..remove('mentions');
    if (mentions.isNotEmpty) {
      payload['mentions'] = [for (final mention in mentions) mention.toJson()];
    }
    await _e2ee.edit(
      account,
      chatId: chatId,
      messageId: message.id,
      payload: payload,
    );
  }

  String _messagePath(String chatId, String messageId) =>
      '/chats/${pathSegment(chatId)}/messages/${pathSegment(messageId)}';

  @override
  Future<void> deleteForEveryone(String chatId, String messageId) =>
      _api.patch('${_messagePath(chatId, messageId)}/soft-delete');

  @override
  Future<void> restore(String chatId, String messageId) =>
      _api.patch('${_messagePath(chatId, messageId)}/restore');

  @override
  Future<void> deleteForMe(String chatId, String messageId) async {
    await _api.post('${_messagePath(chatId, messageId)}/delete-for-me');
    await _forgetLocally(messageId);
  }

  /// Its text and file shouldn't stay on this device.
  Future<void> _forgetLocally(String messageId) async {
    await _e2ee.forgetMessage(messageId);
    await _attachments.forget(messageId);
  }

  @override
  Future<void> forgetLocally(String messageId) => _forgetLocally(messageId);

  @override
  Future<bool> react(String chatId, String messageId, String emoji) async {
    final body = await _api.post(
      '${_messagePath(chatId, messageId)}/react',
      body: {'emoji': emoji},
    );
    return body['reacted'] != false;
  }

  @override
  Future<List<String>> forward(
    String chatId,
    Message message,
    List<String> toChatIds, {
    String? albumId,
  }) async {
    final account = _account;
    final original = await _e2ee.payloadOf(message.id) ?? _payload(message);
    // A new message in each chat, not a reply there (to a message or to a
    // status), and the people it named may not be in it. It's in an album there only if the photos
    // around it are forwarded with it.
    final payload = MessageLink.inPayload(original, message.link)
      ..remove('replyPreview')
      ..remove('replySenderId')
      ..remove('statusReply')
      ..remove('mentions')
      ..remove('album');
    if (albumId != null) payload['album'] = albumId;
    final failed = await _e2ee.forward(
      account,
      chatId: chatId,
      messageId: message.id,
      payload: payload,
      targets: {for (final target in toChatIds) target: newUuid()},
    );
    return failed.keys.toList();
  }

  @override
  Future<List<ReadReceipt>> seenBy(String chatId, String messageId) async {
    final body = await _api.get('${_messagePath(chatId, messageId)}/seen');
    return [
      for (final receipt in body['seenBy'] as List? ?? const [])
        ReadReceipt.fromJson((receipt as Map).cast()),
    ];
  }

  @override
  Future<void> markRead(String chatId, List<String> messageIds) async {
    if (messageIds.isEmpty) return;
    await _api.put(
      '/chats/${pathSegment(chatId)}/messages/read',
      body: {'messageIds': messageIds},
    );
  }

  @override
  Future<String> openChat(String userId) async {
    try {
      final body = await _api.post('/chats/create', body: {'userId': userId});
      return body['chatId'] as String;
    } on ApiException catch (e) {
      if (e.statusCode != 404) rethrow;
      throw const ApiException(
        "This number isn't on ChatWBee.",
        statusCode: 404,
      );
    }
  }

  @override
  Future<void> setPinned(String chatId, bool pinned) =>
      _api.post('/chats/${pathSegment(chatId)}/${pinned ? 'pin' : 'unpin'}');

  @override
  Future<void> setFavourite(String chatId, bool favourite) => _api.post(
    '/chats/${pathSegment(chatId)}/${favourite ? 'favourite' : 'unfavourite'}',
  );

  @override
  Future<MessageMarks> fetchMarks(String chatId) async {
    final body = await _api.get('/chats/${pathSegment(chatId)}/marks');
    final marks = body['marks'];
    return MessageMarks.fromJson(marks is Map ? marks.cast() : body);
  }

  @override
  Future<List<StarredMessage>> fetchStarred() async {
    final body = await _api.get('/marks');
    final marks = body['marks'] is Map ? body['marks'] as Map : body;
    return [
      for (final mark in marks['starred'] as List? ?? const [])
        if (mark is Map &&
            mark['chatId'] is String &&
            mark['messageId'] is String)
          (
            chatId: mark['chatId'] as String,
            messageId: mark['messageId'] as String,
          ),
    ];
  }

  @override
  Future<void> setStarred(String chatId, String messageId, bool starred) =>
      _api.post(
        '/chats/${pathSegment(chatId)}/messages/${pathSegment(messageId)}/'
        '${starred ? 'star' : 'unstar'}',
      );

  @override
  Future<void> setMessagePinned(String chatId, String messageId, bool pinned) =>
      _api.post(
        '/chats/${pathSegment(chatId)}/messages/${pathSegment(messageId)}/'
        '${pinned ? 'pin' : 'unpin'}',
      );

  @override
  Future<int> setDisappearing(String chatId, Disappearing timer) async {
    final body = await _api.post(
      '/chats/${pathSegment(chatId)}/disappearing',
      body: {'duration': timer.id},
    );
    final chat = body['chat'];
    final said = chat is Map ? chat.cast<String, dynamic>() : body;
    return (said['disappearingSeconds'] as num?)?.toInt() ??
        timer.duration.inSeconds;
  }

  @override
  Future<DateTime?> mute(String chatId, MuteFor duration) async {
    final asked = clock.now();
    final body = await _api.post(
      '/chats/${pathSegment(chatId)}/mute',
      body: {'duration': duration.id},
    );
    // The server's end, if it says; else counted from now.
    final chat = body['chat'];
    final said = chat is Map ? chat.cast<String, dynamic>() : body;
    return said.containsKey('mutedUntil')
        ? _time(said['mutedUntil'])
        : duration.endsAfter(asked);
  }

  @override
  Future<void> unmute(String chatId) =>
      _api.post('/chats/${pathSegment(chatId)}/unmute');

  @override
  Future<void> hide(String chatId) =>
      _api.post('/chats/${pathSegment(chatId)}/hide');

  @override
  Future<void> unhide(String chatId) =>
      _api.post('/chats/${pathSegment(chatId)}/unhide');

  @override
  Future<void> deleteChat(
    String chatId, {
    Iterable<String> messageIds = const [],
  }) async {
    await _api.post('/chats/${pathSegment(chatId)}/delete');
    // No push tells this device (MOBILE_INTEGRATION §7 "Deleting a chat"):
    // what it kept goes now. Other devices drop the chat on their next
    // `GET /chats`.
    try {
      final gone = await _e2ee.forgetChat(chatId, messageIds: messageIds);
      for (final messageId in gone) {
        await _attachments.forget(messageId);
      }
    } on Object catch (e) {
      debugPrint('Forgetting the deleted chat $chatId failed: $e');
    }
  }

  @override
  Future<void> setTyping(String chatId, bool typing) => _api.post(
    '/chats/${pathSegment(chatId)}/typing',
    body: {'isTyping': typing},
  );
}

final chatRepositoryProvider = Provider<ChatRepository>(
  (ref) => ChatWBeeChatRepository(
    api: ref.watch(apiClientProvider),
    e2ee: ref.watch(e2eeRepositoryProvider),
    attachments: ref.watch(attachmentRepositoryProvider),
    account: () => ref.read(authProvider).value,
  ),
);
