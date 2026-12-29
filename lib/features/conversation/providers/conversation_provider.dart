import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/utils/foreground.dart';
import '../../../core/utils/ids.dart';
import '../../../core/utils/tick_pacing.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/attachment_repository.dart';
import '../../../data/repositories/chat_repository.dart';
import '../../../data/repositories/e2ee_repository.dart';
import '../../auth/providers/auth_provider.dart';
import '../../chats/providers/chats_provider.dart';
import '../../chats/providers/disappearing_provider.dart';
import 'message_marks_provider.dart';

/// One chat from the chat list, or from Hidden chats, for the chat screen.
final chatByIdProvider = Provider.family<Chat?, String>((ref, chatId) {
  bool isIt(Chat chat) => chat.id == chatId;
  return (ref.watch(chatsProvider).value ?? const []).where(isIt).firstOrNull ??
      // Only looked for (and fetched) when it isn't on the list.
      (ref.watch(hiddenChatsProvider).value ?? const [])
          .where(isIt)
          .firstOrNull;
});

/// The messages loaded so far in one chat, oldest first.
class ConversationState {
  final List<Message> messages;
  final bool hasMore;
  final int? nextCursor;
  final bool loadingOlder;

  /// See [MessagePage.deleteForEveryoneMinutes].
  final int deleteForEveryoneMinutes;

  /// Messages that aren't in [messages] but that a reply there quotes,
  /// looked up by id; `null` if the server has none for the user.
  final Map<String, Message?> quoted;

  const ConversationState({
    this.messages = const [],
    this.hasMore = false,
    this.nextCursor,
    this.loadingOlder = false,
    this.deleteForEveryoneMinutes = 0,
    this.quoted = const {},
  });

  /// [messages] without those only the app needs: calls' keys.
  List<Message> get shown => [
    for (final message in messages)
      if (message.kind != MessageKind.callKey) message,
  ];

  Message? _loaded(String messageId) =>
      messages.where((m) => m.id == messageId).firstOrNull;

  /// A message loaded here or looked up; `null` if it's neither, or the
  /// server has none for the user.
  Message? find(String messageId) => _loaded(messageId) ?? quoted[messageId];

  /// Whether [find] has an answer for [messageId].
  bool knows(String messageId) =>
      _loaded(messageId) != null || quoted.containsKey(messageId);

  /// [message] with what it quotes, if it doesn't say so itself.
  Message withQuote(Message message) {
    final reply = message.replyTo;
    if (reply == null || !reply.isBare) return message;
    final id = reply.messageId;
    final original = _loaded(id) ?? quoted[id];
    if (original != null) {
      return message.copyWith(replyTo: ReplyTo.of(original));
    }
    return quoted.containsKey(id)
        ? message.copyWith(replyTo: ReplyTo.gone(id))
        : message;
  }

  /// A message still to be looked up for [withQuote], the newest reply's
  /// first.
  String? get missingQuote {
    for (final message in messages.reversed) {
      final reply = message.replyTo;
      if (reply != null &&
          reply.isBare &&
          !quoted.containsKey(reply.messageId) &&
          _loaded(reply.messageId) == null) {
        return reply.messageId;
      }
    }
    return null;
  }

  /// [message] was sent too long ago to be deleted for everyone.
  bool tooLateToDelete(Message message) =>
      deleteForEveryoneMinutes > 0 &&
      clock.now().difference(message.time) >=
          Duration(minutes: deleteForEveryoneMinutes);

  ConversationState copyWith({
    List<Message>? messages,
    bool? hasMore,
    int? nextCursor,
    bool? loadingOlder,
    int? deleteForEveryoneMinutes,
    Map<String, Message?>? quoted,
  }) => ConversationState(
    messages: messages ?? this.messages,
    hasMore: hasMore ?? this.hasMore,
    nextCursor: nextCursor ?? this.nextCursor,
    loadingOlder: loadingOlder ?? this.loadingOlder,
    deleteForEveryoneMinutes:
        deleteForEveryoneMinutes ?? this.deleteForEveryoneMinutes,
    quoted: quoted ?? this.quoted,
  );
}

/// Where WhatsApp's "N unread messages" goes in [messages] (oldest first):
/// at the oldest of the [unread] newest messages from others, as the chat
/// list counted them, or the first shown one after it (calls' keys aren't).
/// `complete` is false while fewer of them are loaded: then it's the oldest
/// of those, until older messages are.
({String id, bool complete})? firstUnread(List<Message> messages, int unread) {
  if (unread <= 0) return null;
  var counted = 0;
  int? at;
  for (var i = messages.length - 1; i >= 0; i--) {
    if (!_isIncoming(messages[i])) continue;
    at = i;
    if (++counted == unread) break;
  }
  if (at == null) return null;
  for (var i = at; i < messages.length; i++) {
    if (messages[i].kind != MessageKind.callKey) {
      return (id: messages[i].id, complete: counted == unread);
    }
  }
  return null;
}

/// Sent by someone else, so read once the user sees it. Not the app's own
/// lines in a group, unless the ChatWBee team wrote them.
bool _isIncoming(Message m) =>
    !m.isMe && (m.kind != MessageKind.system || m.isFromTeam);

/// [m] is from someone else and names [userId] with "@": a mention for
/// WhatsApp's "@" button to go to. Not once it's deleted.
bool namesUser(Message m, String? userId) =>
    _isIncoming(m) && m.kind != MessageKind.deleted && m.mentionsUser(userId);

/// The messages that were unread when the chat was opened (from
/// [firstUnread] on) and name [userId] with "@", oldest first: where
/// WhatsApp's "@" button goes, one after the other.
List<String> unreadMentions(
  List<Message> messages,
  int unread,
  String? userId,
) {
  final first = firstUnread(messages, unread)?.id;
  if (first == null) return const [];
  final from = messages.indexWhere((m) => m.id == first);
  return [
    for (final m in messages.skip(from))
      if (namesUser(m, userId)) m.id,
  ];
}

/// A file kept on this device for [messageId], to send with [caption].
typedef OutgoingAttachment = ({
  String messageId,
  MessageAttachment attachment,
  String caption,
});

/// An open chat: loads the newest page, catches up every few seconds while
/// on screen (there's no Firestore listener yet), marks incoming messages
/// read, sends with a "sending" bubble until the server confirms, and edits,
/// deletes, reacts to and forwards messages (MOBILE_INTEGRATION §8–§9).
class ConversationNotifier extends AsyncNotifier<ConversationState> {
  ConversationNotifier(this.chatId);

  final String chatId;

  static const _catchUpEvery = Duration(seconds: 5);

  /// How many of the newest messages are watched for their second tick.
  static const _ticksFor = 50;

  ChatRepository get _repository => ref.read(chatRepositoryProvider);
  bool _catchingUp = false;
  bool _askingTicks = false;
  final _tickPacing = TickPacing();

  /// Came while the app was in the background: read once it's back.
  final _unseen = <Message>[];

  /// How many messages were unread when the chat was opened, as the chat
  /// list said before they were marked read: for [firstUnread].
  int get unreadAtOpen => _unreadAtOpen;
  int _unreadAtOpen = 0;
  bool _findingQuoted = false;

  /// Messages to look up though no reply here quotes them: pinned ones.
  final _wanted = <String>{};

  @override
  Future<ConversationState> build() async {
    listenSelf((_, _) => _findQuoted());
    listenSelf((_, _) => _waitForExpiry());
    final repository = ref.watch(chatRepositoryProvider);
    final page = await repository.fetchMessages(chatId);
    final timer = Timer.periodic(_catchUpEvery, (_) => catchUp());
    final lifecycle = AppLifecycleListener(onShow: _cameBack);
    ref.onDispose(() {
      timer.cancel();
      lifecycle.dispose();
      _expiry?.cancel();
    });
    _unreadAtOpen = _unreadInList();
    final messages = [
      for (final message in page.messages)
        if (!message.hasExpired) message,
    ];
    _markRead(messages);
    return ConversationState(
      messages: messages,
      hasMore: page.hasMore,
      nextCursor: page.nextCursor,
      deleteForEveryoneMinutes: page.deleteForEveryoneMinutes,
    );
  }

  List<Message> get _messages => state.value?.messages ?? const [];

  /// When the soonest message here disappears.
  Timer? _expiry;

  void _waitForExpiry() {
    _expiry?.cancel();
    DateTime? next;
    for (final message in _messages) {
      final at = message.expiresAt;
      if (at != null && (next == null || at.isBefore(next))) next = at;
    }
    if (next == null || !ref.mounted) return;
    final wait = next.difference(clock.now());
    _expiry = Timer(wait.isNegative ? Duration.zero : wait, _expire);
  }

  /// Messages disappeared (MOBILE_INTEGRATION §7 "Disappearing messages"):
  /// they go from the screen at once, without waiting for the server, and
  /// from this phone, with their stars and pins.
  void _expire() {
    if (!ref.mounted) return;
    final gone = [
      for (final message in _messages)
        if (message.hasExpired) message,
    ];
    if (gone.isEmpty) return _waitForExpiry();
    final ids = {for (final message in gone) message.id};
    _removeWhere((m) => ids.contains(m.id));
    for (final message in gone) {
      _forgetMarks(message.id);
      _repository
          .forgetLocally(message.id)
          .catchError((Object e) => debugPrint('${message.id} stayed: $e'));
    }
    unawaited(ref.read(disappearingProvider).sweep());
    unawaited(ref.read(chatsProvider.notifier).refreshFor(chatId));
  }

  /// When a message sent now disappears, if the chat's timer is on.
  DateTime? _expiresAt(DateTime sent) {
    final seconds = ref.read(chatByIdProvider(chatId))?.disappearingSeconds;
    return seconds == null || seconds <= 0
        ? null
        : sent.add(Duration(seconds: seconds));
  }

  /// The app is in front again without having been locked, e.g. after a PDF
  /// in another app: what came meanwhile, and the ticks.
  Future<void> _cameBack() async {
    if (!(ref.read(authProvider).value?.canUseApp ?? false)) return;
    final seen = [..._unseen];
    _unseen.clear();
    if (seen.isNotEmpty) _markRead(seen);
    await catchUp();
    if (ref.mounted) await reloadLatest();
  }

  /// Fetches messages newer than the newest one here. Not while the app is
  /// in the background: they'd be marked read without having been seen
  /// (MOBILE_INTEGRATION §8).
  Future<void> catchUp() async {
    final current = state.value;
    if (current == null || _catchingUp || !isAppInForeground) return;
    final after = current.messages
        .map((m) => m.cursor)
        .whereType<int>()
        .fold<int?>(null, (a, b) => a == null || b > a ? b : a);
    if (after == null) return reloadLatest();
    _catchingUp = true;
    try {
      final newer = await _repository.fetchNewer(chatId, after);
      if (newer.isNotEmpty) _merge(newer);
      unawaited(_refreshTicks());
      // Those that couldn't be asked for before, e.g. offline.
      unawaited(_findQuoted());
    } on Object catch (e) {
      debugPrint('Catching up $chatId failed: $e');
    } finally {
      _catchingUp = false;
    }
  }

  /// Asks how far the user's newest messages got, from the first that
  /// hasn't been delivered: no push says when it is. That one was read does
  /// come as a push, for [reloadLatest]. Less often once they're a few
  /// minutes old ([TickPacing]).
  Future<void> _refreshTicks() async {
    if (!ref.mounted || _askingTicks) return;
    final newest = _messages.skip(math.max(0, _messages.length - _ticksFor));
    final undelivered = [
      for (final message in newest)
        if (message.isUndelivered && message.cursor != null) message,
    ];
    if (!_tickPacing.shouldAsk(undelivered)) return;
    final waiting = undelivered.map((m) => m.cursor!);
    final Map<String, MessageStatus> statuses;
    _askingTicks = true;
    try {
      statuses = await _repository.fetchStatuses(
        chatId,
        waiting.reduce(math.min) - 1,
      );
    } on Object catch (e) {
      debugPrint('Asking for the ticks in $chatId failed: $e');
      return;
    } finally {
      _askingTicks = false;
    }
    final current = ref.mounted ? state.value : null;
    if (current == null) return;
    final messages = [
      for (final message in current.messages)
        if (statuses[message.id] case final status? when message.hasTicks)
          message.reached(status)
        else
          message,
    ];
    // The same ones where nothing changed.
    if (listEquals(messages, current.messages)) return;
    state = AsyncData(current.copyWith(messages: messages));
  }

  /// Re-reads the newest page, e.g. after a read receipt. Messages of that
  /// page the server no longer has (deleted for good, or hidden on another
  /// device) go away.
  Future<void> reloadLatest() async {
    if (state.value == null) return;
    try {
      final page = await _repository.fetchMessages(chatId);
      final fresh = page.messages;
      state = AsyncData(
        state.value!.copyWith(
          deleteForEveryoneMinutes: page.deleteForEveryoneMinutes,
        ),
      );
      final cursors = fresh.map((m) => m.cursor).whereType<int>();
      // With nothing older than this page, it's all the chat has: its
      // oldest message, or its only one, can be gone too.
      final oldest = page.hasMore && cursors.isNotEmpty
          ? cursors.reduce((a, b) => a < b ? a : b)
          : null;
      if (oldest != null || !page.hasMore) {
        final ids = {for (final m in fresh) m.id};
        _removeWhere(
          (m) =>
              m.cursor != null &&
              (oldest == null || m.cursor! >= oldest) &&
              !ids.contains(m.id),
        );
      }
      _merge(fresh);
    } on Object catch (e) {
      debugPrint('Reloading $chatId failed: $e');
    }
  }

  /// Reads one message again after a push says it changed: edited,
  /// deleted, restored or reacted to. When it's one an admin changed or
  /// deleted, the newest page too: what's no longer there goes
  /// (MOBILE_INTEGRATION §8 "Message object").
  Future<void> refreshMessage(String messageId) async {
    final fromTeam = _byId(messageId)?.isFromTeam ?? false;
    try {
      final fresh = await _repository.fetchMessage(chatId, messageId);
      final current = state.value;
      if (current != null && current.quoted.containsKey(messageId)) {
        state = AsyncData(
          current.copyWith(quoted: {...current.quoted, messageId: fresh}),
        );
      }
      if (fresh == null) {
        _removeWhere((m) => m.id == messageId);
      } else if (_byId(messageId) != null) {
        _put(fresh);
      }
    } on Object catch (e) {
      debugPrint('Refreshing message $messageId failed: $e');
    }
    if (fromTeam) await reloadLatest();
  }

  /// Looks up [messageIds] that aren't loaded, e.g. pinned ones, for
  /// [ConversationState.find].
  void lookUp(Iterable<String> messageIds) {
    _wanted.addAll(messageIds);
    unawaited(_findQuoted());
  }

  /// Looks up the messages that replies here quote without saying what
  /// they say, as those written on ChatWBee Web do, one at a time; then
  /// those asked for with [lookUp].
  Future<void> _findQuoted() async {
    if (_findingQuoted) return;
    _findingQuoted = true;
    try {
      while (ref.mounted) {
        final now = state.value;
        final id =
            now?.missingQuote ??
            _wanted.where((id) => !(now?.knows(id) ?? true)).firstOrNull;
        if (id == null) return;
        Message? original;
        try {
          original = await _repository.fetchMessage(chatId, id);
        } on ApiException catch (e) {
          // Not the user's to see: asking again won't help.
          if (e.changesAuthState || e.statusCode != 403) rethrow;
        }
        if (!ref.mounted) return;
        final current = state.value;
        if (current == null) return;
        state = AsyncData(
          current.copyWith(quoted: {...current.quoted, id: original}),
        );
      }
    } on Object catch (e) {
      debugPrint('Looking up a quoted message in $chatId failed: $e');
    } finally {
      _findingQuoted = false;
    }
  }

  void _merge(List<Message> fresh) {
    final byId = {for (final m in _messages) m.id: m};
    final added = <Message>[];
    for (final message in fresh) {
      if (!byId.containsKey(message.id)) added.add(message);
      byId[message.id] = _withTicks(message, byId[message.id]);
    }
    final merged = byId.values.toList()
      ..sort((a, b) => a.time.compareTo(b.time));
    state = AsyncData(state.value!.copyWith(messages: merged));
    if (added.isNotEmpty) {
      _markRead(added);
      _showLast(merged.last);
    }
  }

  /// [newest] came: the chat list's last message. In a group the server
  /// leaves out messages from people the user blocked (MOBILE_INTEGRATION
  /// §7), which this can't tell, so someone else's is left to it.
  void _showLast(Message newest) {
    final chats = ref.read(chatsProvider.notifier);
    final isGroup =
        ref
            .read(chatsProvider)
            .value
            ?.any((c) => c.id == chatId && c.isGroup) ??
        false;
    if (isGroup && !newest.isMe) {
      unawaited(chats.refreshFor(chatId));
    } else {
      chats.showLastMessage(chatId, newest);
    }
  }

  /// Loads the page before the oldest message here. Called again while
  /// it does, it waits for that one.
  Future<void> loadOlder() =>
      _loadingOlder ??= _loadOlder().whenComplete(() => _loadingOlder = null);
  Future<void>? _loadingOlder;

  Future<void> _loadOlder() async {
    final current = state.value;
    if (current == null || !current.hasMore || current.loadingOlder) return;
    state = AsyncData(current.copyWith(loadingOlder: true));
    try {
      final page = await _repository.fetchMessages(
        chatId,
        before: current.nextCursor,
      );
      final known = {for (final m in _messages) m.id};
      state = AsyncData(
        ConversationState(
          messages: [
            ...page.messages.where((m) => !known.contains(m.id)),
            ..._messages,
          ],
          hasMore: page.hasMore,
          nextCursor: page.nextCursor,
          deleteForEveryoneMinutes: page.deleteForEveryoneMinutes,
          quoted: state.value?.quoted ?? const {},
        ),
      );
    } on Object catch (e) {
      debugPrint('Loading older messages failed: $e');
      state = AsyncData(state.value!.copyWith(loadingOlder: false));
    }
  }

  String? get _myId => ref.read(authProvider).value?.user.id;

  static ReplyTo? _quote(Message? message) =>
      message == null ? null : ReplyTo.of(message);

  /// Shows [text] as sending, then sends it end-to-end encrypted.
  /// [mentions]: the group members picked with "@"; only those still in
  /// [text] are sent. [link]: the preview of a link in it, made on this
  /// phone; sent with its small picture, or none, if the message would be
  /// too big.
  /// With [viewOnce], each recipient can open it a single time, without a
  /// link preview, and this phone doesn't keep it once it's sent
  /// (MOBILE_INTEGRATION §8).
  Future<void> send(
    String text, {
    Message? replyTo,
    List<Mention> mentions = const [],
    MessageLink? link,
    bool viewOnce = false,
  }) async {
    if (viewOnce || (link != null && !link.isFirstIn(text))) link = null;
    link = link?.fitting(
      utf8.encode(text).length,
      E2eeRepository.maxPayloadBytes - 8000,
    );
    final pending = Message(
      id: newUuid(),
      text: text,
      time: DateTime.now(),
      isMe: true,
      status: MessageStatus.sending,
      senderId: _myId,
      replyTo: _quote(replyTo),
      mentions: Mention.stillIn(text, mentions),
      link: link,
      viewOnce: viewOnce ? const ViewOnce() : null,
      expiresAt: _expiresAt(clock.now()),
    );
    _put(pending);
    await _send(pending);
  }

  /// Sends a file already kept on this device for [messageId]: encrypts
  /// and uploads it, then sends the message with its key.
  /// With [viewOnce], each recipient can open it a single time, and this
  /// phone doesn't keep it once it's sent (MOBILE_INTEGRATION §8).
  Future<void> sendAttachment({
    required String messageId,
    required MessageAttachment attachment,
    String caption = '',
    Message? replyTo,
    bool viewOnce = false,
  }) => sendAttachments(
    [(messageId: messageId, attachment: attachment, caption: caption)],
    replyTo: replyTo,
    viewOnce: viewOnce,
  );

  /// Sends several files kept on this device, one message each, as
  /// WhatsApp sends photos picked together: they all show at once, in one
  /// album, then go up five at a time (`/upload/multiple`) and are sent in
  /// order. [replyTo] is quoted by the first. One that fails is marked so
  /// and the rest still go; the first error is rethrown at the end.
  Future<void> sendAttachments(
    List<OutgoingAttachment> items, {
    Message? replyTo,
    bool viewOnce = false,
  }) async {
    // View once goes alone, never in an album.
    final albumId = items.length > 1 && !viewOnce ? newUuid() : null;
    final expiresAt = _expiresAt(clock.now());
    final pending = [
      for (final (i, item) in items.indexed)
        Message(
          id: item.messageId,
          text: item.caption,
          time: DateTime.now(),
          isMe: true,
          status: MessageStatus.sending,
          senderId: _myId,
          attachment: item.attachment,
          replyTo: i == 0 ? _quote(replyTo) : null,
          albumId: albumId,
          viewOnce: viewOnce && ViewOnce.allows(item.attachment.kind)
              ? ViewOnce(kind: item.attachment.kind)
              : null,
          expiresAt: expiresAt,
        ),
    ];
    pending.forEach(_put);
    // Leaving the chat mustn't stop the rest from going.
    final alive = pending.length > 1 ? ref.keepAlive() : null;
    (Object, StackTrace)? failed;
    try {
      for (final batch in _uploadBatches(pending)) {
        for (final message in await _uploadAll(batch)) {
          try {
            await _send(message);
          } catch (e, trace) {
            failed ??= (e, trace);
          }
        }
      }
    } finally {
      alive?.close();
    }
    if (failed case (final error, final trace)) {
      Error.throwWithStackTrace(error, trace);
    }
  }

  /// Files that go up in one request: up to five, not too big together.
  static List<List<Message>> _uploadBatches(List<Message> messages) {
    bool fits(Message message) {
      final attachment = message.attachment;
      return attachment != null &&
          attachment.id == null &&
          attachment.kind != AttachmentKind.voice;
    }

    final batches = <List<Message>>[];
    var bytes = 0;
    for (final message in messages) {
      final size = message.attachment?.size ?? 0;
      final batch = batches.lastOrNull;
      if (batch != null &&
          fits(batch.first) &&
          fits(message) &&
          batch.length < AttachmentRepository.maxFilesAtOnce &&
          bytes + size <= AttachmentRepository.maxBytesAtOnce) {
        batch.add(message);
        bytes += size;
      } else {
        batches.add([message]);
        bytes = size;
      }
    }
    return batches;
  }

  /// Uploads the files of [batch] in one request. If that fails, they go
  /// back as they were, to go up one at a time when sent.
  Future<List<Message>> _uploadAll(List<Message> batch) async {
    if (batch.length < 2) return batch;
    try {
      final uploaded = await _repository.uploadAll(chatId, [
        for (final message in batch) message.attachment!,
      ]);
      final ready = [
        for (final (i, message) in batch.indexed)
          message.copyWith(attachment: uploaded[i]),
      ];
      ready.forEach(_put);
      return ready;
    } on Object catch (e) {
      debugPrint('Uploading ${batch.length} files at once failed: $e');
      return batch;
    }
  }

  /// Tries a failed message again, with the same id so it's never sent
  /// twice (and its file, if already uploaded, isn't uploaded again).
  Future<void> retry(Message message) async {
    final sending = message.copyWith(status: MessageStatus.sending);
    _put(sending);
    await _send(sending);
  }

  /// Removes a message that wasn't sent. A view once one's file goes too.
  void discard(Message message) {
    _removeWhere((m) => m.id == message.id);
    if (message.viewOnce == null || message.attachment == null) return;
    ref
        .read(attachmentRepositoryProvider)
        .forget(message.id)
        .catchError((Object e) => debugPrint('Unsent file stayed: $e'));
  }

  /// Opens someone's view once [message], a single time: its content, to
  /// show and then forget. It's marked opened, also when it can't be shown
  /// because that one time is gone.
  Future<ViewOnceContent> openViewOnce(Message message) async {
    void opened() {
      if (!ref.mounted) return;
      final now = _byId(message.id) ?? message;
      final viewOnce = now.viewOnce;
      if (viewOnce == null || viewOnce.opened) return;
      _put(now.copyWith(viewOnce: viewOnce.withOpened(true)));
    }

    try {
      final content = await _repository.openViewOnce(chatId, message);
      opened();
      return content;
    } on ViewOnceException catch (e) {
      if (e.used) opened();
      rethrow;
    } finally {
      // The chat list says "Opened" too.
      if (ref.mounted) {
        unawaited(ref.read(chatsProvider.notifier).refreshFor(chatId));
      }
    }
  }

  Future<void> _send(Message message) async {
    var current = message;
    try {
      final attachment = current.attachment;
      if (attachment != null && attachment.id == null) {
        current = current.copyWith(
          attachment: await _repository.upload(chatId, attachment),
        );
        _put(current);
      }
      final sent = await _repository.send(chatId, current);
      _put(sent);
      ref.read(chatsProvider.notifier).showLastMessage(chatId, sent);
    } catch (e) {
      _put(current.copyWith(status: MessageStatus.failed));
      // Maybe blocked, or made admins-only, on another device or by someone
      // else: the list says, and the chat screen shows it.
      if (e is ApiException && e.statusCode == 403 && !e.changesAuthState) {
        unawaited(ref.read(chatsProvider.notifier).refresh());
      }
      rethrow;
    }
  }

  /// Changes the text of the user's own message.
  /// [mentions]: the message's own and any picked while editing; only
  /// those still in [text] are kept.
  Future<void> edit(
    Message message,
    String text, {
    List<Mention> mentions = const [],
  }) async {
    final before = _byId(message.id) ?? message;
    final kept = Mention.stillIn(text, [...before.mentions, ...mentions]);
    _put(
      before.copyWith(
        text: text,
        isEdited: true,
        mentions: kept,
        // An edit that takes the link out drops its preview.
        dropLink: !(before.link?.isFirstIn(text) ?? true),
      ),
    );
    try {
      await _repository.edit(chatId, before, text, mentions: kept);
    } catch (_) {
      _put(before);
      rethrow;
    }
  }

  /// Deletes the user's own message for everyone; [restore] undoes it.
  Future<void> deleteForEveryone(Message message) async {
    _put(
      message.copyWith(text: Message.deletedText, kind: MessageKind.deleted),
    );
    try {
      await _repository.deleteForEveryone(chatId, message.id);
      _forgetMarks(message.id);
    } catch (e) {
      _put(message);
      // Maybe too late, as an admin changed the limit since: read it again.
      if (e is ApiException && e.statusCode == 403 && !e.changesAuthState) {
        unawaited(reloadLatest());
      }
      rethrow;
    }
  }

  /// Brings back [message] as it was before [deleteForEveryone].
  Future<void> restore(Message message) async {
    _put(message);
    try {
      await _repository.restore(chatId, message.id);
    } catch (_) {
      _put(
        message.copyWith(text: Message.deletedText, kind: MessageKind.deleted),
      );
      rethrow;
    }
    // Whatever marks the server gives it back.
    if (ref.mounted && ref.exists(messageMarksProvider(chatId))) {
      unawaited(ref.read(messageMarksProvider(chatId).notifier).refresh());
    }
  }

  /// Calls made at the same time by [deleteForMe].
  static const _deletingAtOnce = 4;

  /// Hides [messages] on all of the user's devices, with a call for each
  /// (MOBILE_INTEGRATION §7 "Deleting several messages"). They go at once;
  /// those that couldn't be deleted come back in their place, and are
  /// returned. The chat list then shows the newest one left, as the server
  /// says.
  Future<List<Message>> deleteForMe(List<Message> messages) async {
    final ids = {for (final m in messages) m.id};
    _removeWhere((m) => ids.contains(m.id));
    final failed = <String>{};
    var next = 0;
    Future<void> deleteNext() async {
      while (next < messages.length) {
        final message = messages[next++];
        try {
          await _repository.deleteForMe(chatId, message.id);
          _forgetMarks(message.id);
        } on Object catch (e) {
          debugPrint('Deleting ${message.id} for me failed: $e');
          failed.add(message.id);
        }
      }
    }

    await Future.wait([for (var i = 0; i < _deletingAtOnce; i++) deleteNext()]);
    final back = [
      for (final m in messages)
        if (failed.contains(m.id)) m,
    ];
    _putBack(back);
    if (ref.mounted && back.length < messages.length) {
      unawaited(ref.read(chatsProvider.notifier).refreshFor(chatId));
    }
    return back;
  }

  /// [messages], oldest first, are in the chat again, each where it was.
  void _putBack(List<Message> messages) {
    final current = state.value;
    if (messages.isEmpty || current == null || !ref.mounted) return;
    final ids = {for (final m in messages) m.id};
    final all = [...current.messages.where((m) => !ids.contains(m.id))];
    for (final message in messages) {
      final at = all.indexWhere((m) => m.time.isAfter(message.time));
      all.insert(at < 0 ? all.length : at, message);
    }
    state = AsyncData(current.copyWith(messages: all));
  }

  /// Adds the user's [emoji], replacing their other one; the same emoji
  /// again removes it.
  Future<void> react(Message message, String emoji) async {
    final me = _myId;
    if (me == null) return;
    final chats = ref.read(chatsProvider.notifier);
    final before = _byId(message.id) ?? message;
    final had = before.reactions.any((r) => r.userId == me && r.emoji == emoji);
    _put(
      before.copyWith(
        reactions: [
          for (final r in before.reactions)
            if (r.userId != me) r,
          if (!had) Reaction(me, emoji),
        ],
      ),
    );
    try {
      await _repository.react(chatId, message.id, emoji);
    } catch (_) {
      _put(before);
      rethrow;
    }
    // The list shows a reaction newer than the last message, and no push
    // tells this device of its own.
    unawaited(chats.refresh());
  }

  /// Sends [message] to [toChatIds]. Returns those it couldn't reach.
  /// Sends [messages] to each of [toChatIds], in order. Several go as one
  /// album there, as WhatsApp forwards an album. Returns the chats any of
  /// them couldn't be sent to.
  Future<List<String>> forward(
    List<Message> messages,
    List<String> toChatIds,
  ) async {
    final albumId = messages.length > 1 ? newUuid() : null;
    final failed = <String>{};
    for (final message in messages) {
      failed.addAll(
        await _repository.forward(chatId, message, toChatIds, albumId: albumId),
      );
    }
    ref.read(chatsProvider.notifier).refresh();
    return failed.toList();
  }

  /// A deleted message leaves the user's starred and pinned ones, on the
  /// server too (MOBILE_INTEGRATION §7).
  void _forgetMarks(String messageId) {
    if (ref.mounted && ref.exists(messageMarksProvider(chatId))) {
      ref.read(messageMarksProvider(chatId).notifier).forget(messageId);
    }
  }

  Message? _byId(String id) {
    for (final m in _messages) {
      if (m.id == id) return m;
    }
    return null;
  }

  void _removeWhere(bool Function(Message) test) {
    final current = state.value;
    if (current == null) return;
    state = AsyncData(
      current.copyWith(
        messages: [...current.messages.where((m) => !test(m))],
        // Gone, so there's nothing to look up for the replies to them.
        quoted: {
          ...current.quoted,
          for (final m in current.messages.where(test)) m.id: null,
        },
      ),
    );
  }

  void _put(Message message) {
    final current = state.value ?? const ConversationState();
    final messages = [...current.messages];
    final index = messages.indexWhere((m) => m.id == message.id);
    if (index == -1) {
      messages.add(message);
    } else {
      messages[index] = _withTicks(message, messages[index]);
    }
    state = AsyncData(current.copyWith(messages: messages));
  }

  /// [message] with the ticks of [before], the same one until now, if those
  /// were further.
  static Message _withTicks(Message message, Message? before) => before == null
      ? message
      : message.copyWith(status: before.reached(message.status).status);

  /// Tells the server that the user has seen [messages]: not those that came
  /// while the app was in the background (MOBILE_INTEGRATION §8).
  /// The chat's unread count on the chat list, or on Hidden chats.
  int _unreadInList() {
    final lists = [
      ref.read(chatsProvider).value,
      if (ref.exists(hiddenChatsProvider)) ref.read(hiddenChatsProvider).value,
    ];
    for (final chats in lists) {
      for (final chat in chats ?? const <Chat>[]) {
        if (chat.id == chatId) return chat.unreadCount;
      }
    }
    return 0;
  }

  void _markRead(List<Message> messages) {
    if (!isAppInForeground) {
      _unseen.addAll(messages);
      return;
    }
    final incoming = [
      for (final m in messages)
        if (_isIncoming(m)) m.id,
    ];
    ref.read(chatsProvider.notifier).clearUnread(chatId);
    if (incoming.isEmpty) return;
    _repository
        .markRead(chatId, incoming)
        .catchError((Object e) => debugPrint('Mark read failed: $e'));
  }
}

final conversationProvider = AsyncNotifierProvider.autoDispose
    .family<ConversationNotifier, ConversationState, String>(
      ConversationNotifier.new,
    );
