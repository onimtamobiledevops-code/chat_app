import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/utils/ids.dart';
import '../../features/auth/providers/auth_provider.dart';
import '../models/models.dart';
import '../sources/dummy_chat_source.dart';
import 'attachment_repository.dart';
import 'e2ee_repository.dart';

/// One page of a chat's messages, oldest first.
class MessagePage {
  final List<Message> messages;
  final bool hasMore;

  /// Pass as `before` to load the next older page.
  final int? nextCursor;

  const MessagePage(this.messages, {this.hasMore = false, this.nextCursor});
}

/// The contract the UI depends on (MOBILE_INTEGRATION §7–§9).
abstract class ChatRepository {
  /// Pinned first, then by latest activity, with decrypted previews.
  Future<List<Chat>> fetchChats();

  /// The newest page, or the page older than [before].
  Future<MessagePage> fetchMessages(String chatId, {int? before});

  /// Everything newer than [after], to catch up.
  Future<List<Message>> fetchNewer(String chatId, int after);

  /// One message, e.g. after a push says it changed. `null` if it was
  /// deleted for good or hidden.
  Future<Message?> fetchMessage(String chatId, String messageId);

  /// Encrypts the file of [attachment] and uploads it to [chatId].
  Future<MessageAttachment> upload(String chatId, MessageAttachment attachment);

  /// Encrypts and sends [message]: its text, the reply it quotes and its
  /// uploaded attachment. Retrying with the same id never sends it twice.
  Future<Message> send(String chatId, Message message);

  /// The sender changes the text of [message].
  /// [mentions] replace the message's own.
  Future<void> edit(
    String chatId,
    Message message,
    String text, {
    List<Mention> mentions = const [],
  });

  /// The sender deletes [messageId] for everyone. [restore] undoes it.
  Future<void> deleteForEveryone(String chatId, String messageId);

  Future<void> restore(String chatId, String messageId);

  /// Hides [messageId] on all of the user's own devices.
  Future<void> deleteForMe(String chatId, String messageId);

  /// The same emoji again removes it. Returns whether it's now set.
  Future<bool> react(String chatId, String messageId, String emoji);

  /// Sends [message] to each of [toChatIds]. Returns the chats it couldn't
  /// be sent to.
  Future<List<String>> forward(
    String chatId,
    Message message,
    List<String> toChatIds,
  );

  /// Who has read [messageId], and when.
  Future<List<ReadReceipt>> seenBy(String chatId, String messageId);

  Future<void> markRead(String chatId, List<String> messageIds);

  /// Finds or creates the 1:1 chat with [userId]. Returns its id.
  Future<String> openChat(String userId);

  Future<void> setPinned(String chatId, bool pinned);

  /// Hidden chats come back when a new message arrives.
  Future<void> hide(String chatId);

  Future<void> setTyping(String chatId, bool typing);

  /// For the "Active now" row.
  Future<List<User>> fetchOnlineUsers();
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

  /// The last chat list, for the "Active now" row.
  List<Chat> _chats = const [];

  Account get _account {
    final account = _accountOf();
    if (account == null) throw const ApiException('You are signed out.');
    return account;
  }

  @override
  Future<List<Chat>> fetchChats() async {
    final account = _account;
    final body = await _api.get('/chats');
    final chats = <Chat>[];
    for (final json in body['chats'] as List? ?? const []) {
      chats.add(await _chat((json as Map).cast(), account));
    }
    return _chats = chats;
  }

  Future<Chat> _chat(Map<String, dynamic> json, Account account) async {
    print('chat json: $json');
    final chatId = (json['chatId'] ?? json['id']) as String;
    final isGroup = json['isGroup'] == true;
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
              },
              chatId,
              account,
              fallback: last['preview'] as String?,
              isPreview: true,
            ),
      lastActivity: _time(json['lastMessageTime']),
      unreadCount: (json['unreadCount'] as num?)?.toInt() ?? 0,
      isPinned: json['isPinned'] == true,
      members: [
        for (final member in json['participants'] as List? ?? const [])
          ChatMember.fromJson((member as Map).cast()),
      ],
      role: GroupRole.parse(json['role']),
      adminOnlyMessaging: json['adminOnlyMessaging'] == true,
    );
  }

  static User _group(Map<String, dynamic> json, String chatId) {
    final name = (json['groupName'] as String?)?.trim() ?? '';
    return User(
      id: chatId,
      name: name.isEmpty ? 'Group' : name,
      photoUrl: json['groupAvatarUrl'] as String?,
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
    print('message json: $json');
    final id = (json['messageId'] ?? json['id']) as String;
    final senderId = json['senderId'] as String?;
    final isMe = senderId == account.user.id;
    final time = _time(json['timestamp']) ?? DateTime.now();
    final seen = (json['seenBy'] as List?)?.isNotEmpty ?? false;
    final status = json['read'] == true || seen
        ? MessageStatus.read
        : MessageStatus.sent;
    final type = json['type'] as String?;
    final isEdited = json['isEdited'] == true;
    final replyToId = json['replyToMessageId'] as String?;
    final servedFiles = [
      for (final file in json['attachments'] as List? ?? const [])
        (file as Map).cast<String, dynamic>(),
    ];

    Message build(
      String text,
      MessageKind kind, {
      MessageAttachment? attachment,
      Map<String, dynamic>? payload,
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
      isEdited: isEdited,
      isForwarded: json['isForwarded'] == true,
      mentions: kind == MessageKind.text
          ? Mention.parse(payload?['mentions'], json['mentions'])
          : const [],
      reactions: [
        for (final reaction in json['reactions'] as List? ?? const [])
          if (reaction is Map &&
              reaction['userId'] is String &&
              reaction['emoji'] is String)
            Reaction(reaction['userId'] as String, reaction['emoji'] as String),
      ],
    );

    if (json['isSystem'] == true) {
      return build(json['text'] as String? ?? '', MessageKind.system);
    }
    if (json['isDeleted'] == true) {
      return build(
        json['text'] as String? ?? Message.deletedText,
        MessageKind.deleted,
      );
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
          );
    if (payload == null) {
      return fallback != null && fallback.isNotEmpty
          ? build(fallback, MessageKind.text)
          : build(Message.lockedText, MessageKind.locked);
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
    return MessagePage(
      await _messages(body, chatId, account),
      hasMore: body['hasMore'] == true,
      nextCursor: (body['nextCursor'] as num?)?.toInt(),
    );
  }

  @override
  Future<List<Message>> fetchNewer(String chatId, int after) async {
    final account = _account;
    final body = await _api.get(
      '/chats/${pathSegment(chatId)}/messages?after=$after&limit=100',
    );
    return _messages(body, chatId, account);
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

  /// What goes inside the envelopes (MOBILE_INTEGRATION §5.4): the text,
  /// the quoted reply, the attachment's key and who is "@"-mentioned.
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
    };
  }

  @override
  Future<Message> send(String chatId, Message message) async {
    print(
      'send: chatId=$chatId, messageId=${message.id}, type=${message.type}',
    );
    final account = _account;
    final attachment = message.attachment;
    if (attachment != null && attachment.id == null) {
      throw const ApiException('The file has not been uploaded yet.');
    }
    final sent = await _e2ee.send(
      account,
      chatId: chatId,
      messageId: message.id,
      payload: _payload(message),
      type: message.type,
      replyToMessageId: message.replyTo?.messageId,
      attachmentIds: [?attachment?.id],
      mentions: [for (final mention in message.mentions) mention.userId],
    );
    return message.copyWith(
      status: MessageStatus.sent,
      cursor: sent.cursor,
      time: sent.time,
    );
  }

  @override
  Future<void> edit(
    String chatId,
    Message message,
    String text, {
    List<Mention> mentions = const [],
  }) async {
    final account = _account;
    final payload = await _e2ee.payloadOf(message.id) ?? _payload(message);
    await _e2ee.edit(
      account,
      chatId: chatId,
      messageId: message.id,
      payload: {...payload, 'text': text}
        ..remove('mentions')
        ..addAll({
          if (mentions.isNotEmpty)
            'mentions': [for (final mention in mentions) mention.toJson()],
        }),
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
    List<String> toChatIds,
  ) async {
    final account = _account;
    final original = await _e2ee.payloadOf(message.id) ?? _payload(message);
    // A new message in each chat, not a reply there, and the people it
    // named may not be in it.
    final payload = {...original}
      ..remove('replyPreview')
      ..remove('replySenderId')
      ..remove('mentions');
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
    final body = await _api.post('/chats/create', body: {'userId': userId});
    return body['chatId'] as String;
  }

  @override
  Future<void> setPinned(String chatId, bool pinned) =>
      _api.post('/chats/${pathSegment(chatId)}/${pinned ? 'pin' : 'unpin'}');

  @override
  Future<void> hide(String chatId) =>
      _api.post('/chats/${pathSegment(chatId)}/hide');

  @override
  Future<void> setTyping(String chatId, bool typing) => _api.post(
    '/chats/${pathSegment(chatId)}/typing',
    body: {'isTyping': typing},
  );

  @override
  Future<List<User>> fetchOnlineUsers() async => [
    for (final chat in _chats)
      if (!chat.isGroup && chat.user.isOnline) chat.user,
  ];
}

/// Sample chats kept in memory, for tests and demos without the server.
class DummyChatRepository implements ChatRepository {
  DummyChatRepository(DummyChatSource source, {this.myId = 'me'})
    : _chats = {for (final chat in source.chats()) chat.id: chat.toChat()},
      _messages = {
        for (final chat in source.chats()) chat.id: [...chat.messages],
      };

  /// The signed-in user, for reactions.
  final String myId;
  final Map<String, Chat> _chats;
  final Map<String, List<Message>> _messages;

  /// What [forward] sent where, for tests.
  final forwarded = <String, List<Message>>{};

  static const _latency = Duration(milliseconds: 300);

  @override
  Future<List<Chat>> fetchChats() async {
    await Future.delayed(_latency);
    return _chats.values.toList();
  }

  @override
  Future<MessagePage> fetchMessages(String chatId, {int? before}) async =>
      MessagePage([...?_messages[chatId]]);

  @override
  Future<List<Message>> fetchNewer(String chatId, int after) async => const [];

  @override
  Future<Message?> fetchMessage(String chatId, String messageId) async =>
      _find(chatId, messageId);

  Message? _find(String chatId, String messageId) {
    for (final message in _messages[chatId] ?? const <Message>[]) {
      if (message.id == messageId) return message;
    }
    return null;
  }

  void _replace(String chatId, String messageId, Message Function(Message) f) {
    final messages = _messages[chatId];
    if (messages == null) return;
    final index = messages.indexWhere((m) => m.id == messageId);
    if (index != -1) messages[index] = f(messages[index]);
  }

  @override
  Future<MessageAttachment> upload(
    String chatId,
    MessageAttachment attachment,
  ) async => attachment.copyWith(id: newUuid(), key: '', digest: '');

  @override
  Future<Message> send(String chatId, Message message) async {
    await Future.delayed(_latency);
    final sent = message.copyWith(
      status: MessageStatus.sent,
      time: DateTime.now(),
    );
    _messages.putIfAbsent(chatId, () => []).add(sent);
    final chat = _chats[chatId];
    if (chat != null) _chats[chatId] = chat.copyWith(lastMessage: sent);
    return sent;
  }

  @override
  Future<void> edit(
    String chatId,
    Message message,
    String text, {
    List<Mention> mentions = const [],
  }) async => _replace(
    chatId,
    message.id,
    (m) => m.copyWith(text: text, isEdited: true, mentions: mentions),
  );

  @override
  Future<void> deleteForEveryone(String chatId, String messageId) async =>
      _replace(
        chatId,
        messageId,
        (m) => m.copyWith(text: Message.deletedText, kind: MessageKind.deleted),
      );

  @override
  Future<void> restore(String chatId, String messageId) async {}

  @override
  Future<void> deleteForMe(String chatId, String messageId) async =>
      _messages[chatId]?.removeWhere((m) => m.id == messageId);

  @override
  Future<bool> react(String chatId, String messageId, String emoji) async {
    var reacted = true;
    _replace(chatId, messageId, (m) {
      reacted = !m.reactions.any((r) => r.userId == myId && r.emoji == emoji);
      return m.copyWith(
        reactions: [
          for (final r in m.reactions)
            if (r.userId != myId) r,
          if (reacted) Reaction(myId, emoji),
        ],
      );
    });
    return reacted;
  }

  @override
  Future<List<String>> forward(
    String chatId,
    Message message,
    List<String> toChatIds,
  ) async {
    for (final target in toChatIds) {
      forwarded.putIfAbsent(target, () => []).add(message);
    }
    return const [];
  }

  @override
  Future<List<ReadReceipt>> seenBy(String chatId, String messageId) async =>
      const [];

  @override
  Future<void> markRead(String chatId, List<String> messageIds) async {
    final chat = _chats[chatId];
    if (chat != null) _chats[chatId] = chat.copyWith(unreadCount: 0);
  }

  @override
  Future<String> openChat(String userId) async {
    for (final chat in _chats.values) {
      if (chat.user.id == userId) return chat.id;
    }
    final user = DummyChatSource.users.firstWhere(
      (user) => user.id == userId,
      orElse: () => User(id: userId, name: userId),
    );
    final id = 'chat-$userId';
    _chats[id] = Chat(id: id, user: user);
    _messages[id] = [];
    return id;
  }

  @override
  Future<void> setPinned(String chatId, bool pinned) async {
    final chat = _chats[chatId];
    if (chat != null) _chats[chatId] = chat.copyWith(isPinned: pinned);
  }

  @override
  Future<void> hide(String chatId) async => _chats.remove(chatId);

  @override
  Future<void> setTyping(String chatId, bool typing) async {}

  @override
  Future<List<User>> fetchOnlineUsers() async =>
      DummyChatSource.users.where((u) => u.isOnline).toList();
}

final chatRepositoryProvider = Provider<ChatRepository>(
  (ref) => ChatWBeeChatRepository(
    api: ref.watch(apiClientProvider),
    e2ee: ref.watch(e2eeRepositoryProvider),
    attachments: ref.watch(attachmentRepositoryProvider),
    account: () => ref.read(authProvider).value,
  ),
);
