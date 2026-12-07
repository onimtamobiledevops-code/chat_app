import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/models.dart';
import '../../../data/repositories/chat_repository.dart';
import '../../auth/providers/auth_provider.dart';
import '../../presence/presence.dart';

/// The chat list, with each chat's last message decrypted.
class ChatsNotifier extends AsyncNotifier<List<Chat>> {
  ChatRepository get _repository => ref.read(chatRepositoryProvider);

  @override
  Future<List<Chat>> build() async {
    // Refetch whenever the signed-in user changes; nothing to show when out.
    final repo = ref.watch(chatRepositoryProvider);
    final userId = await ref.watch(
      authProvider.selectAsync((account) => account?.user.id),
    );
    if (userId == null) return const [];
    return repo.fetchChats();
  }

  /// Fetches the list again, keeping the current one on screen meanwhile.
  Future<void> refresh() async {
    if (state.value == null) return ref.invalidateSelf();
    try {
      state = AsyncData(await _repository.fetchChats());
    } on Object catch (e) {
      debugPrint('Refreshing chats failed: $e');
    }
  }

  void _updateChat(String chatId, Chat Function(Chat) update) {
    final chats = state.value;
    if (chats == null) return;
    state = AsyncData([for (final c in chats) c.id == chatId ? update(c) : c]);
  }

  /// After sending or receiving in an open chat. A chat that isn't listed
  /// yet (the first message of a new chat) appears on the next refresh.
  void showLastMessage(String chatId, Message message) {
    final known = state.value?.any((c) => c.id == chatId) ?? false;
    if (!known) {
      refresh();
      return;
    }
    _updateChat(chatId, (c) {
      final last = c.lastMessage;
      return last == null || !message.time.isBefore(last.time)
          ? c.copyWith(lastMessage: message)
          : c;
    });
  }

  /// A group the user left, or that was deleted.
  void remove(String chatId) {
    final chats = state.value;
    if (chats == null) return;
    state = AsyncData([
      for (final c in chats)
        if (c.id != chatId) c,
    ]);
  }

  void clearUnread(String chatId) =>
      _updateChat(chatId, (c) => c.copyWith(unreadCount: 0));

  Future<void> setPinned(String chatId, bool pinned) async {
    _updateChat(chatId, (c) => c.copyWith(isPinned: pinned));
    try {
      await _repository.setPinned(chatId, pinned);
    } catch (_) {
      _updateChat(chatId, (c) => c.copyWith(isPinned: !pinned));
      rethrow;
    }
  }

  /// Hides the chat until a new message arrives in it.
  Future<void> hide(String chatId) async {
    final before = state.value;
    if (before != null) {
      state = AsyncData([
        for (final c in before)
          if (c.id != chatId) c,
      ]);
    }
    try {
      await _repository.hide(chatId);
    } catch (_) {
      if (before != null) state = AsyncData(before);
      rethrow;
    }
  }
}

final chatsProvider = AsyncNotifierProvider<ChatsNotifier, List<Chat>>(
  ChatsNotifier.new,
);

class SearchQueryNotifier extends Notifier<String> {
  @override
  String build() => '';

  void set(String value) => state = value;
}

final searchQueryProvider = NotifierProvider<SearchQueryNotifier, String>(
  SearchQueryNotifier.new,
);

/// Chats filtered by the search query, pinned first, then newest first.
final filteredChatsProvider = Provider<AsyncValue<List<Chat>>>((ref) {
  final query = ref.watch(searchQueryProvider).toLowerCase();
  return ref.watch(chatsProvider).whenData((chats) {
    final list = chats
        .where(
          (c) =>
              c.user.name.toLowerCase().contains(query) ||
              c.user.id.contains(query),
        )
        .toList();
    list.sort((a, b) {
      if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
      return b.time.compareTo(a.time);
    });
    return list;
  });
});

final totalUnreadProvider = Provider<int>((ref) {
  final chats = ref.watch(chatsProvider).value ?? const [];
  return chats.fold(0, (sum, c) => sum + c.unreadCount);
});

/// For the "Active now" row: people in the latest 1:1 chats who are
/// online now. Only the latest few, as each is asked about in turn.
final onlineUsersProvider = Provider.autoDispose<List<User>>((ref) {
  final chats = ref.watch(chatsProvider).value ?? const <Chat>[];
  final peers = [
    for (final chat in chats)
      if (!chat.isGroup) chat.user,
  ].take(onlineRowChecks);
  return [
    for (final peer in peers)
      if (ref.watch(presenceProvider(peer.id)).value?.isOnline ?? peer.isOnline)
        peer.copyWith(isOnline: true),
  ];
});

/// How many of the latest 1:1 chats "Active now" checks.
const onlineRowChecks = 12;
