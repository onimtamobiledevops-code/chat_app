import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/ids.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/chat_repository.dart';
import '../../chats/providers/chats_provider.dart';

/// One chat from the chat list, for the chat screen's header.
final chatByIdProvider = Provider.family<Chat?, String>((ref, chatId) {
  final chats = ref.watch(chatsProvider).value ?? const [];
  for (final c in chats) {
    if (c.id == chatId) return c;
  }
  return null;
});

/// The messages loaded so far in one chat, oldest first.
class ConversationState {
  final List<Message> messages;
  final bool hasMore;
  final int? nextCursor;
  final bool loadingOlder;

  const ConversationState({
    this.messages = const [],
    this.hasMore = false,
    this.nextCursor,
    this.loadingOlder = false,
  });

  ConversationState copyWith({
    List<Message>? messages,
    bool? hasMore,
    int? nextCursor,
    bool? loadingOlder,
  }) => ConversationState(
    messages: messages ?? this.messages,
    hasMore: hasMore ?? this.hasMore,
    nextCursor: nextCursor ?? this.nextCursor,
    loadingOlder: loadingOlder ?? this.loadingOlder,
  );
}

/// An open chat: loads the newest page, catches up every few seconds while
/// open (there's no Firestore listener yet), marks incoming messages read,
/// and sends with a "sending" bubble until the server confirms.
class ConversationNotifier extends AsyncNotifier<ConversationState> {
  ConversationNotifier(this.chatId);

  final String chatId;

  static const _catchUpEvery = Duration(seconds: 5);

  ChatRepository get _repository => ref.read(chatRepositoryProvider);
  bool _catchingUp = false;

  @override
  Future<ConversationState> build() async {
    final repository = ref.watch(chatRepositoryProvider);
    final page = await repository.fetchMessages(chatId);
    final timer = Timer.periodic(_catchUpEvery, (_) => catchUp());
    ref.onDispose(timer.cancel);
    _markRead(page.messages);
    return ConversationState(
      messages: page.messages,
      hasMore: page.hasMore,
      nextCursor: page.nextCursor,
    );
  }

  List<Message> get _messages => state.value?.messages ?? const [];

  /// Fetches messages newer than the newest one here.
  Future<void> catchUp() async {
    final current = state.value;
    if (current == null || _catchingUp) return;
    final after = current.messages
        .map((m) => m.cursor)
        .whereType<int>()
        .fold<int?>(null, (a, b) => a == null || b > a ? b : a);
    if (after == null) return reloadLatest();
    _catchingUp = true;
    try {
      final newer = await _repository.fetchNewer(chatId, after);
      if (newer.isNotEmpty) _merge(newer);
    } on Object catch (e) {
      debugPrint('Catching up $chatId failed: $e');
    } finally {
      _catchingUp = false;
    }
  }

  /// Re-reads the newest page, e.g. after a read receipt.
  Future<void> reloadLatest() async {
    if (state.value == null) return;
    try {
      _merge((await _repository.fetchMessages(chatId)).messages);
    } on Object catch (e) {
      debugPrint('Reloading $chatId failed: $e');
    }
  }

  void _merge(List<Message> fresh) {
    final byId = {for (final m in _messages) m.id: m};
    final added = <Message>[];
    for (final message in fresh) {
      if (!byId.containsKey(message.id)) added.add(message);
      byId[message.id] = message;
    }
    final merged = byId.values.toList()
      ..sort((a, b) => a.time.compareTo(b.time));
    state = AsyncData(state.value!.copyWith(messages: merged));
    if (added.isNotEmpty) {
      _markRead(added);
      ref.read(chatsProvider.notifier).showLastMessage(chatId, merged.last);
    }
  }

  Future<void> loadOlder() async {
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
        ),
      );
    } on Object catch (e) {
      debugPrint('Loading older messages failed: $e');
      state = AsyncData(state.value!.copyWith(loadingOlder: false));
    }
  }

  /// Shows [text] as sending, then sends it end-to-end encrypted.
  Future<void> send(String text) async {
    final pending = Message(
      id: newUuid(),
      text: text,
      time: DateTime.now(),
      isMe: true,
      status: MessageStatus.sending,
    );
    _put(pending);
    await _send(pending);
  }

  /// Tries a failed message again, with the same id so it's never sent
  /// twice.
  Future<void> retry(Message message) async {
    final sending = message.copyWith(status: MessageStatus.sending);
    _put(sending);
    await _send(sending);
  }

  Future<void> _send(Message message) async {
    try {
      final sent = await _repository.sendText(
        chatId,
        message.text,
        messageId: message.id,
      );
      _put(sent);
      ref.read(chatsProvider.notifier).showLastMessage(chatId, sent);
    } catch (e) {
      _put(message.copyWith(status: MessageStatus.failed));
      rethrow;
    }
  }

  void _put(Message message) {
    final current = state.value ?? const ConversationState();
    final messages = [...current.messages];
    final index = messages.indexWhere((m) => m.id == message.id);
    if (index == -1) {
      messages.add(message);
    } else {
      messages[index] = message;
    }
    state = AsyncData(current.copyWith(messages: messages));
  }

  void _markRead(List<Message> messages) {
    final incoming = [
      for (final m in messages)
        if (!m.isMe && m.kind != MessageKind.system) m.id,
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
