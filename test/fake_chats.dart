import 'package:chat_app/core/network/api_client.dart';
import 'package:clock/clock.dart';
import 'package:chat_app/core/utils/ids.dart';
import 'package:chat_app/data/models/call_key.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/data/repositories/blocks_repository.dart';
import 'package:chat_app/data/repositories/chat_repository.dart';

/// A sample chat with all its messages.
class DummyChat {
  final String id;
  final User user;
  final List<Message> messages;
  final int unreadCount;
  final bool isPinned;
  final bool isTyping;

  /// Groups: everyone in it; the signed-in user is its admin.
  final List<User>? members;

  const DummyChat({
    required this.id,
    required this.user,
    required this.messages,
    this.unreadCount = 0,
    this.isPinned = false,
    this.isTyping = false,
    this.members,
  });

  Chat toChat() => Chat(
    id: id,
    user: user,
    isGroup: members != null,
    lastMessage: messages.isEmpty ? null : messages.last,
    unreadCount: unreadCount,
    isPinned: isPinned,
    isTyping: isTyping,
    members: [
      for (final member in members ?? const <User>[]) ChatMember(member),
    ],
    role: GroupRole.admin,
  );
}

/// Hardcoded sample data for the tests.
class DummyChatSource {
  final _now = DateTime.now();

  DateTime _ago({int days = 0, int hours = 0, int minutes = 0}) =>
      _now.subtract(Duration(days: days, hours: hours, minutes: minutes));

  static const users = [
    User(id: '1', name: 'Nimali Perera', isOnline: true),
    User(id: '2', name: 'Kasun Silva', isOnline: true),
    User(id: '3', name: 'Dilini Fernando'),
    User(id: '4', name: 'Ruwan Jayasinghe', isOnline: true),
    User(id: '5', name: 'Sachini Wickrama'),
    User(id: '6', name: 'Team Ballys', isOnline: true),
    User(id: '7', name: 'Amila Bandara'),
  ];

  List<DummyChat> chats() => [
    DummyChat(
      id: 'c1',
      user: users[0],
      unreadCount: 2,
      isPinned: true,
      messages: [
        Message(
          id: 'm1',
          text: 'Hi! Oyata kohomada? 😊',
          time: _ago(minutes: 42),
          isMe: false,
        ),
        Message(
          id: 'm2',
          text: 'Mama hondin, oyata?',
          time: _ago(minutes: 40),
          isMe: true,
        ),
        Message(
          id: 'm3',
          text: 'Hondai. Ada meeting eka 3.00 ta neda?',
          time: _ago(minutes: 38),
          isMe: false,
        ),
        Message(
          id: 'm4',
          text: 'Ow, 3.00 ta. Mama slides tika ready karannam.',
          time: _ago(minutes: 30),
          isMe: true,
        ),
        Message(
          id: 'm5',
          text: 'Supiri! Design eka balala feedback ekak denna puluwanda?',
          time: _ago(minutes: 5),
          isMe: false,
        ),
        Message(
          id: 'm6',
          text: 'Thanks 🙏',
          time: _ago(minutes: 4),
          isMe: false,
        ),
      ],
    ),
    DummyChat(
      id: 'c6',
      user: users[5],
      isPinned: true,
      isTyping: true,
      members: [users[0], users[1], users[3]],
      messages: [
        Message(
          id: 'm7',
          text: 'New release eka deploy kala 🚀',
          time: _ago(minutes: 20),
          isMe: false,
        ),
        Message(
          id: 'm8',
          text: 'Great work everyone!',
          time: _ago(minutes: 18),
          isMe: true,
          status: MessageStatus.delivered,
        ),
      ],
    ),
    DummyChat(
      id: 'c2',
      user: users[1],
      unreadCount: 5,
      messages: [
        Message(
          id: 'm9',
          text: 'Machan, match eka balanna enawada?',
          time: _ago(hours: 1),
          isMe: false,
        ),
      ],
    ),
    DummyChat(
      id: 'c3',
      user: users[2],
      messages: [
        Message(
          id: 'm10',
          text: 'Photos tika email kala.',
          time: _ago(hours: 3),
          isMe: true,
        ),
      ],
    ),
    DummyChat(
      id: 'c4',
      user: users[3],
      messages: [
        Message(
          id: 'm11',
          text: 'Ok, heta kathaa karamu.',
          time: _ago(days: 1),
          isMe: false,
        ),
      ],
    ),
    DummyChat(
      id: 'c5',
      user: users[4],
      messages: [
        Message(
          id: 'm12',
          text: 'Happy birthday! 🎉🎂',
          time: _ago(days: 2),
          isMe: true,
          status: MessageStatus.sent,
        ),
      ],
    ),
    DummyChat(
      id: 'c7',
      user: users[6],
      messages: [
        Message(
          id: 'm13',
          text: 'Invoice eka attach kara thiyenawa.',
          time: _ago(days: 5),
          isMe: false,
        ),
      ],
    ),
  ];
}

/// [DummyChatSource]'s chats kept in memory, standing in for the server.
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

  /// [chat] with [messages] as the server has them now: one it made, e.g.
  /// the ChatWBee chat, or one whose messages an admin changed.
  void serve(Chat chat, List<Message> messages) {
    _messages[chat.id] = [...messages];
    _chats[chat.id] = chat.copyWith(lastMessage: messages.lastOrNull);
  }

  /// [userId] reacted to a message, newer than the last one in its chat.
  void reactedTo(String chatId, String messageId, String userId, String emoji) {
    _chats[chatId] = _chats[chatId]!.copyWith(
      lastReaction: LastReaction(
        userId: userId,
        userName: DummyChatSource.users
            .where((user) => user.id == userId)
            .firstOrNull
            ?.name,
        emoji: emoji,
        message: _find(chatId, messageId),
      ),
    );
  }

  /// The messages marked read, by chat.
  final read = <String, List<String>>{};

  /// How many times the chat list was asked for.
  int listsAsked = 0;

  @override
  Future<List<Chat>> fetchChats() async {
    listsAsked++;
    await Future.delayed(_latency);
    return [
      for (final chat in _chats.values)
        _withoutExpired(
          chat,
        ).copyWith(isBlocked: !chat.isGroup && blocked.contains(chat.user.id)),
    ];
  }

  /// A last message that disappeared is the last no more.
  Chat _withoutExpired(Chat chat) {
    if (!(chat.lastMessage?.hasExpired ?? false)) return chat;
    final left = _live(chat.id).lastOrNull;
    return chat.copyWith(lastMessage: left, dropLastMessage: left == null);
  }

  /// Who the user blocked, by id: see [FakeBlocks].
  final blocked = <String>{};

  /// Chats hidden, until unhidden.
  final _hidden = <String, Chat>{};

  @override
  Future<List<Chat>> fetchHiddenChats() async {
    await Future.delayed(_latency);
    return _hidden.values.toList();
  }

  /// How long messages can be deleted for everyone, as an admin set it.
  int deleteForEveryoneMinutes = 0;

  /// How many messages a page has; `null` for all of them in one.
  int? pageSize;

  /// The messages of [chatId] the server still gives: not those that
  /// disappeared.
  List<Message> _live(String chatId) => [
    for (final m in _messages[chatId] ?? const <Message>[])
      if (!m.hasExpired) m,
  ];

  @override
  Future<MessagePage> fetchMessages(String chatId, {int? before}) async {
    final all = [
      for (final m in _live(chatId))
        if (before == null || (m.cursor ?? 0) < before) m,
    ];
    final size = pageSize;
    if (size == null || all.length <= size) {
      return MessagePage(
        all,
        deleteForEveryoneMinutes: deleteForEveryoneMinutes,
      );
    }
    final page = all.sublist(all.length - size);
    return MessagePage(
      page,
      hasMore: true,
      nextCursor: page.first.cursor,
      deleteForEveryoneMinutes: deleteForEveryoneMinutes,
    );
  }

  @override
  Future<List<Message>> fetchNewer(String chatId, int after) async => [
    for (final message in _live(chatId))
      if ((message.cursor ?? 0) > after) message,
  ];

  /// The chats [mentionsInUnread] was asked about, for tests.
  final mentionsAsked = <String>[];

  @override
  Future<bool> mentionsInUnread(String chatId, int unread) async {
    mentionsAsked.add(chatId);
    var counted = 0;
    for (final m in (_messages[chatId] ?? const <Message>[]).reversed) {
      if (m.isMe || (m.kind == MessageKind.system && !m.isFromTeam)) continue;
      if (m.kind != MessageKind.deleted && m.mentionsUser(myId)) return true;
      if (++counted >= unread) break;
    }
    return false;
  }

  /// What [fetchStatuses] was asked for, for tests.
  final statusesAsked = <(String, int)>[];

  @override
  Future<Map<String, MessageStatus>> fetchStatuses(
    String chatId,
    int after,
  ) async {
    statusesAsked.add((chatId, after));
    return {
      for (final message in await fetchNewer(chatId, after))
        message.id: message.status,
    };
  }

  /// The user's messages in [chatId] got to someone's device, or were read.
  void reached(String chatId, MessageStatus status) {
    for (final message in [...?_messages[chatId]]) {
      if (message.isMe) _replace(chatId, message.id, (m) => m.reached(status));
    }
    for (final chats in [_chats, _hidden]) {
      final chat = chats[chatId], last = chat?.lastMessage;
      if (chat != null && last != null && last.isMe) {
        chats[chatId] = chat.copyWith(lastMessage: last.reached(status));
      }
    }
  }

  @override
  Future<Message?> fetchMessage(String chatId, String messageId) async =>
      _find(chatId, messageId);

  Message? _find(String chatId, String messageId) {
    for (final message in _live(chatId)) {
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

  /// How many files each [uploadAll] took, for tests.
  final uploadedTogether = <int>[];

  @override
  Future<List<MessageAttachment>> uploadAll(
    String chatId,
    List<MessageAttachment> attachments,
  ) async {
    uploadedTogether.add(attachments.length);
    return [
      for (final attachment in attachments) await upload(chatId, attachment),
    ];
  }

  @override
  Future<Message> send(String chatId, Message message) async {
    given.add(message);
    await Future.delayed(_latency);
    if (blocked.contains(_chats[chatId]?.user.id)) {
      throw const ApiException('You blocked this person.', statusCode: 403);
    }
    // Its place in the chat, as the server gives it.
    final cursor = [
      for (final m in _messages[chatId] ?? const <Message>[]) m.cursor ?? 0,
    ].fold(0, (a, b) => a > b ? a : b);
    final timer = _chats[chatId]?.disappearingSeconds ?? 0;
    final done = message.copyWith(
      status: MessageStatus.sent,
      time: DateTime.now(),
      cursor: cursor + 1,
      // As the server sets it.
      expiresAt: clock.now().add(Duration(seconds: timer)),
      dropExpiry: timer == 0,
    );
    final sent = message.viewOnce == null ? done : done.sealed();
    _messages.putIfAbsent(chatId, () => []).add(sent);
    for (final chats in [_chats, _hidden]) {
      final chat = chats[chatId];
      if (chat != null) chats[chatId] = chat.copyWith(lastMessage: sent);
    }
    return sent;
  }

  /// The messages of [chatId] as the server has them.
  List<Message> serverMessages(String chatId) => [...?_messages[chatId]];

  /// Every message [send] was given, as it was given: a view once one
  /// before it's sealed.
  final given = <Message>[];

  /// What each view once message holds, by id, for [openViewOnce].
  final viewOnceContents = <String, ViewOnceContent>{};

  /// The view once messages opened, in order.
  final viewOnceOpened = <String>[];

  @override
  Future<ViewOnceContent> openViewOnce(String chatId, Message message) async {
    await Future.delayed(_latency);
    if (message.isMe) {
      throw const ViewOnceException(
        "You can't open your own view once message.",
      );
    }
    final served = _find(chatId, message.id);
    final viewOnce = served?.viewOnce;
    if (served == null || viewOnce == null) {
      throw const ViewOnceException(
        'This message is no longer available.',
        used: true,
      );
    }
    if (viewOnce.opened) throw ViewOnceException.opened;
    final content = viewOnceContents[message.id];
    if (content == null) {
      throw const ViewOnceException(
        "This can't be opened on this device. Try another of your devices.",
      );
    }
    viewOnceOpened.add(message.id);
    markViewOnceOpened(chatId, message.id);
    return content;
  }

  /// The view once message [messageId] was opened, e.g. on another of the
  /// user's devices.
  void markViewOnceOpened(String chatId, String messageId) {
    final viewOnce = _find(chatId, messageId)?.viewOnce;
    if (viewOnce == null) return;
    final opened = viewOnce.withOpened(true);
    _replace(chatId, messageId, (m) => m.copyWith(viewOnce: opened));
    for (final chats in [_chats, _hidden]) {
      final chat = chats[chatId], last = chat?.lastMessage;
      if (chat != null && last?.id == messageId) {
        chats[chatId] = chat.copyWith(
          lastMessage: last!.copyWith(viewOnce: opened),
        );
      }
    }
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
  Future<void> deleteForEveryone(String chatId, String messageId) async {
    final sent = _find(chatId, messageId)?.time;
    final limit = Duration(minutes: deleteForEveryoneMinutes);
    if (limit > Duration.zero &&
        sent != null &&
        DateTime.now().difference(sent) >= limit) {
      throw const ApiException(
        'This message is too old to delete for everyone.',
        statusCode: 403,
      );
    }
    _replace(
      chatId,
      messageId,
      (m) => m.copyWith(text: Message.deletedText, kind: MessageKind.deleted),
    );
    _unmark(chatId, messageId);
  }

  @override
  Future<void> restore(String chatId, String messageId) async {}

  /// Messages deleted for the user, in the order asked.
  final deletedForMe = <String>[];

  /// Messages the server won't delete for the user.
  final deleteForMeErrors = <String>{};

  /// How long each delete for the user takes, if not at once.
  Duration? deleteForMeDelay;

  /// Deletes for the user being made right now, and the most at once.
  int deletingForMe = 0;
  int mostDeletingForMe = 0;

  @override
  Future<void> deleteForMe(String chatId, String messageId) async {
    deletingForMe++;
    if (deletingForMe > mostDeletingForMe) mostDeletingForMe = deletingForMe;
    try {
      if (deleteForMeDelay case final delay?) await Future.delayed(delay);
    } finally {
      deletingForMe--;
    }
    deletedForMe.add(messageId);
    if (deleteForMeErrors.contains(messageId)) {
      throw const ApiException('Something went wrong', statusCode: 500);
    }
    _messages[chatId]?.removeWhere((m) => m.id == messageId);
    _unmark(chatId, messageId);
    // The chat list's last message is the newest the user can see
    // (MOBILE_INTEGRATION §7), even if older.
    final newest = _newestSeen(chatId);
    for (final chats in [_chats, _hidden]) {
      final chat = chats[chatId];
      if (chat == null || chat.lastMessage?.id != messageId) continue;
      if (newest != null) chats[chatId] = chat.copyWith(lastMessage: newest);
    }
  }

  /// The newest message in [chatId] not from someone the user blocked.
  Message? _newestSeen(String chatId) {
    for (final m in (_messages[chatId] ?? const <Message>[]).reversed) {
      if (m.isMe || !blocked.contains(m.senderId)) return m;
    }
    return null;
  }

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
    if (reacted) reactedTo(chatId, messageId, myId, emoji);
    return reacted;
  }

  /// The album each forward put its message in, for tests.
  final forwardedAlbums = <String?>[];

  @override
  Future<List<String>> forward(
    String chatId,
    Message message,
    List<String> toChatIds, {
    String? albumId,
  }) async {
    forwardedAlbums.add(albumId);
    for (final target in toChatIds) {
      forwarded.putIfAbsent(target, () => []).add(message);
    }
    return const [];
  }

  /// Who has read which message.
  final seen = <String, List<ReadReceipt>>{};

  @override
  Future<List<ReadReceipt>> seenBy(String chatId, String messageId) async =>
      seen[messageId] ?? const [];

  @override
  Future<void> markRead(String chatId, List<String> messageIds) async {
    read.putIfAbsent(chatId, () => []).addAll(messageIds);
    final chat = _chats[chatId];
    if (chat != null) _chats[chatId] = chat.copyWith(unreadCount: 0);
  }

  /// The calls' keys this phone sent, and where.
  final callKeysSent = <(String, CallKey)>[];

  /// Makes [sendCallKey] fail, until it returns `null`.
  Object? Function()? callKeyError;

  @override
  Future<void> sendCallKey(String chatId, CallKey key) async {
    final error = callKeyError?.call();
    if (error != null) throw error;
    callKeysSent.add((chatId, key));
    _addCallKey(chatId, key, senderId: myId);
  }

  /// The key of a call [senderId] started in [chatId] came.
  Message callKeyCame(
    String chatId,
    String callId, {
    String senderId = '2',
    String secret = 'their-key',
  }) => _addCallKey(
    chatId,
    CallKey(callId: callId, secret: secret),
    senderId: senderId,
  );

  Message _addCallKey(String chatId, CallKey key, {required String senderId}) {
    final messages = _messages.putIfAbsent(chatId, () => []);
    final message = Message(
      id: CallKey.messageIdFor(key.callId, chatId),
      text: CallKey.text,
      time: DateTime.now(),
      isMe: senderId == myId,
      status: MessageStatus.sent,
      kind: MessageKind.callKey,
      cursor: messages.length + 1,
      senderId: senderId,
      callKey: key,
    );
    messages.add(message);
    final chat = _chats[chatId];
    if (chat != null) {
      _chats[chatId] = chat.copyWith(
        lastMessage: message,
        unreadCount: message.isMe ? null : chat.unreadCount + 1,
      );
    }
    return message;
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

  /// Each favourite change asked for, in order.
  final favouritesAsked = <(String, bool)>[];

  /// What the server answers a favourite change with, by chat: an error
  /// to throw. Without one, a chat on neither list is refused (`403`).
  final favouriteErrors = <String, Object>{};

  @override
  Future<void> setFavourite(String chatId, bool favourite) async {
    favouritesAsked.add((chatId, favourite));
    final error = favouriteErrors[chatId];
    if (error != null) throw error;
    final chats = _hidden.containsKey(chatId) ? _hidden : _chats;
    final chat = chats[chatId];
    if (chat == null) {
      throw const ApiException('You are not in this chat.', statusCode: 403);
    }
    chats[chatId] = chat.copyWith(isFavourite: favourite);
  }

  /// The user's starred and pinned messages, by chat, the oldest first.
  final starred = <String, List<String>>{};
  final pinned = <String, List<String>>{};

  /// Each star, unstar, pin and unpin asked for, in order: e.g.
  /// `('star', 'c1', 'm3')`.
  final marksAsked = <(String, String, String)>[];

  /// How many times the marks of a chat were read.
  int marksRead = 0;

  /// What the server answers a mark change with, by message: an error.
  final markErrors = <String, Object>{};

  @override
  Future<MessageMarks> fetchMarks(String chatId) async {
    marksRead++;
    return MessageMarks(
      starred: [...?starred[chatId]],
      pinned: [...?pinned[chatId]],
    );
  }

  @override
  Future<List<StarredMessage>> fetchStarred() async => [
    for (final MapEntry(key: chatId, value: ids) in starred.entries)
      for (final id in ids) (chatId: chatId, messageId: id),
  ];

  @override
  Future<void> setStarred(String chatId, String messageId, bool on) =>
      _mark(starred, on ? 'star' : 'unstar', chatId, messageId, on);

  @override
  Future<void> setMessagePinned(String chatId, String messageId, bool on) =>
      _mark(pinned, on ? 'pin' : 'unpin', chatId, messageId, on);

  Future<void> _mark(
    Map<String, List<String>> marks,
    String what,
    String chatId,
    String messageId,
    bool on,
  ) async {
    marksAsked.add((what, chatId, messageId));
    final error = markErrors[messageId];
    if (error != null) throw error;
    if (_find(chatId, messageId) == null) {
      throw const ApiException('Message not found.', statusCode: 404);
    }
    final ids = marks.putIfAbsent(chatId, () => []);
    ids.remove(messageId);
    if (on) ids.add(messageId);
  }

  /// A deleted message leaves the marks, as on the server.
  void _unmark(String chatId, String messageId) {
    starred[chatId]?.remove(messageId);
    pinned[chatId]?.remove(messageId);
  }

  /// Each disappearing messages timer set, by chat.
  final timersSet = <(String, Disappearing)>[];

  /// Thrown by [setDisappearing], e.g. a 403 for a group's member.
  ApiException? refuseTimer;

  @override
  Future<int> setDisappearing(String chatId, Disappearing timer) async {
    timersSet.add((chatId, timer));
    await Future.delayed(_latency);
    if (refuseTimer case final refused?) throw refused;
    final seconds = timer.duration.inSeconds;
    for (final chats in [_chats, _hidden]) {
      final chat = chats[chatId];
      if (chat == null || chat.disappearingSeconds == seconds) continue;
      final line = Message(
        id: newUuid(),
        text: timer.isOn
            ? 'You turned on disappearing messages. New messages will '
                  'disappear from this chat after ${timer.label}.'
            : 'You turned off disappearing messages.',
        time: DateTime.now(),
        isMe: true,
        kind: MessageKind.system,
        systemEvent: 'disappearing_changed',
        cursor:
            [
              for (final m in _messages[chatId] ?? const <Message>[])
                m.cursor ?? 0,
            ].fold(0, (a, b) => a > b ? a : b) +
            1,
      );
      _messages.putIfAbsent(chatId, () => []).add(line);
      chats[chatId] = chat.copyWith(
        disappearingSeconds: seconds,
        lastMessage: line,
      );
    }
    return seconds;
  }

  /// The messages [forgetLocally] forgot, in order.
  final forgotten = <String>[];

  @override
  Future<void> forgetLocally(String messageId) async =>
      forgotten.add(messageId);

  /// Each mute asked for, by chat, and each unmute (`null`).
  final mutes = <(String, MuteFor?)>[];

  @override
  Future<DateTime?> mute(String chatId, MuteFor duration) async {
    mutes.add((chatId, duration));
    final until = duration.endsAfter(DateTime.now());
    final chat = _chats[chatId];
    if (chat != null) _chats[chatId] = chat.withMute(muted: true, until: until);
    return until;
  }

  @override
  Future<void> unmute(String chatId) async {
    mutes.add((chatId, null));
    final chat = _chats[chatId];
    if (chat != null) _chats[chatId] = chat.withMute(muted: false);
  }

  @override
  Future<void> hide(String chatId) async {
    final chat = _chats.remove(chatId);
    if (chat != null) _hidden[chatId] = chat;
  }

  @override
  Future<void> unhide(String chatId) async {
    final chat = _hidden.remove(chatId);
    if (chat != null) _chats[chatId] = chat;
  }

  /// Someone wrote [message]. A hidden chat stays hidden, as on the server.
  /// One from someone the user blocked, in a group, isn't the chat list's
  /// last message (MOBILE_INTEGRATION §7).
  void receive(String chatId, Message message) {
    _messages.putIfAbsent(chatId, () => []).add(message);
    final chats = _hidden.containsKey(chatId) ? _hidden : _chats;
    final chat = chats[chatId]!;
    chats[chatId] = chat.copyWith(
      lastMessage: blocked.contains(message.senderId) ? null : message,
      unreadCount: chat.unreadCount + 1,
    );
  }

  /// The user left [chatId], a group: it's on neither list.
  void left(String chatId) {
    _chats.remove(chatId);
    _hidden.remove(chatId);
  }

  /// Chats deleted, with the message ids the app knew of.
  final deleted = <(String, List<String>)>[];

  @override
  Future<void> deleteChat(
    String chatId, {
    Iterable<String> messageIds = const [],
  }) async {
    deleted.add((chatId, messageIds.toList()));
    starred.remove(chatId);
    pinned.remove(chatId);
    _chats.remove(chatId);
    _hidden.remove(chatId);
    _messages.remove(chatId);
  }

  @override
  Future<void> setTyping(String chatId, bool typing) async {}
}

/// Blocks and unblocks on the same made-up server as [chats].
class FakeBlocks extends BlocksRepository {
  FakeBlocks(this.chats, [this.users = const []]) : super(ApiClient()) {
    chats.blocked.addAll(users.map((user) => user.id));
  }

  final DummyChatRepository chats;

  /// Newest first.
  List<User> users;

  @override
  Future<List<User>> blocked() async => users;

  @override
  Future<void> block(String userId) async {
    final chat = (await chats.fetchChats()).firstWhere(
      (chat) => chat.user.id == userId,
    );
    users = [chat.user, ...users];
    chats.blocked.add(userId);
  }

  @override
  Future<void> unblock(String userId) async {
    users = [...users.where((user) => user.id != userId)];
    chats.blocked.remove(userId);
  }
}
