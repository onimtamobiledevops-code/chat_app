import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../features/auth/providers/auth_provider.dart';
import '../models/models.dart';
import '../sources/dummy_chat_source.dart';
import 'e2ee_repository.dart';

/// One page of a chat's messages, oldest first.
class MessagePage {
  final List<Message> messages;
  final bool hasMore;

  /// Pass as `before` to load the next older page.
  final int? nextCursor;

  const MessagePage(this.messages, {this.hasMore = false, this.nextCursor});
}

/// The contract the UI depends on (MOBILE_INTEGRATION §7 and the message
/// basics of §8).
abstract class ChatRepository {
  /// Pinned first, then by latest activity, with decrypted previews.
  Future<List<Chat>> fetchChats();

  /// The newest page, or the page older than [before].
  Future<MessagePage> fetchMessages(String chatId, {int? before});

  /// Everything newer than [after], to catch up.
  Future<List<Message>> fetchNewer(String chatId, int after);

  /// Encrypts and sends [text]. Retrying with the same [messageId] never
  /// sends it twice.
  Future<Message> sendText(
    String chatId,
    String text, {
    required String messageId,
  });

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
    required Account? Function() account,
  }) : _api = api,
       _e2ee = e2ee,
       _accountOf = account;

  final ApiClient _api;
  final E2eeRepository _e2ee;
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
            ),
      lastActivity: _time(json['lastMessageTime']),
      unreadCount: (json['unreadCount'] as num?)?.toInt() ?? 0,
      isPinned: json['isPinned'] == true,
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
  /// with this device's envelope or the history copy.
  Future<Message> _message(
       
    Map<String, dynamic> json,
    String chatId,
    Account account, {
    String? fallback,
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

    Message build(String text, MessageKind kind) => Message(
      id: id,
      text: text,
      time: time,
      isMe: isMe,
      status: status,
      kind: kind,
      cursor: (json['cursor'] as num?)?.toInt(),
      senderId: senderId,
      senderName: json['senderName'] as String?,
    );

    if (json['isSystem'] == true) {
      return build(json['text'] as String? ?? '', MessageKind.system);
    }
    if (json['isDeleted'] == true) {
      return build(
        json['text'] as String? ?? '⊘ This message was deleted',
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
          );
    if (payload == null) {
      return fallback != null && fallback.isNotEmpty
          ? build(fallback, MessageKind.text)
          : build(Message.lockedText, MessageKind.locked);
    }
    final text = payload['text'];
    if (text is String && text.isNotEmpty) return build(text, MessageKind.text);
    return build(_typeLabel(json['type'] as String?), MessageKind.text);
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
  Future<Message> sendText(
    String chatId,
    String text, {
    required String messageId,
  }) async {
    print('sendText: chatId=$chatId, text=$text, messageId=$messageId');
    final account = _account;
    final sent = await _e2ee.send(
      account,
      chatId: chatId,
      messageId: messageId,
      payload: {'text': text},
    );
    return Message(
      id: sent.messageId,
      text: text,
      time: sent.time,
      isMe: true,
      status: MessageStatus.sent,
      cursor: sent.cursor,
      senderId: account.user.id,
    );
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
  DummyChatRepository(DummyChatSource source)
    : _chats = {for (final chat in source.chats()) chat.id: chat.toChat()},
      _messages = {
        for (final chat in source.chats()) chat.id: [...chat.messages],
      };

  final Map<String, Chat> _chats;
  final Map<String, List<Message>> _messages;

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
  Future<Message> sendText(
    String chatId,
    String text, {
    required String messageId,
  }) async {
    await Future.delayed(_latency);
    final message = Message(
      id: messageId,
      text: text,
      time: DateTime.now(),
      isMe: true,
      status: MessageStatus.sent,
    );
    _messages.putIfAbsent(chatId, () => []).add(message);
    final chat = _chats[chatId];
    if (chat != null) _chats[chatId] = chat.copyWith(lastMessage: message);
    return message;
  }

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
    account: () => ref.read(authProvider).value,
  ),
);
