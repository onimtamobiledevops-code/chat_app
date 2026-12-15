import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/models.dart';
import '../../../data/repositories/chat_repository.dart';
import '../../auth/providers/auth_provider.dart';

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

  /// A group the user left, or that was deleted: off Hidden chats too.
  void remove(String chatId) {
    _drop(chatId);
    _hidden?.forget(chatId);
  }

  void _drop(String chatId) {
    final chats = state.value;
    if (chats == null) return;
    state = AsyncData([
      for (final c in chats)
        if (c.id != chatId) c,
    ]);
  }

  /// The user blocked, or unblocked, [userId]: their one-to-one chat
  /// leaves the list, or comes back, hidden or not.
  void showBlocked(String userId, bool blocked) {
    final chats = state.value;
    if (chats != null) state = AsyncData(_withBlock(chats, userId, blocked));
    _hidden?.showBlocked(userId, blocked);
  }

  /// Hidden chats, if they've been fetched: kept in step with this list.
  HiddenChatsNotifier? get _hidden => ref.exists(hiddenChatsProvider)
      ? ref.read(hiddenChatsProvider.notifier)
      : null;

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

  /// Mutes the chat on all the user's devices (MOBILE_INTEGRATION §7):
  /// its new messages come silently, and its unread messages leave the
  /// app's badge. Other devices see it on their next refresh.
  Future<void> mute(String chatId, MuteFor duration) async {
    final before = _chat(chatId);
    _updateChat(
      chatId,
      (c) => c.withMute(muted: true, until: duration.endsAfter(clock.now())),
    );
    try {
      final until = await _repository.mute(chatId, duration);
      _updateChat(chatId, (c) => c.withMute(muted: true, until: until));
    } catch (_) {
      if (before != null) _updateChat(chatId, (_) => before);
      rethrow;
    }
  }

  Future<void> unmute(String chatId) async {
    final before = _chat(chatId);
    _updateChat(chatId, (c) => c.withMute(muted: false));
    try {
      await _repository.unmute(chatId);
    } catch (_) {
      if (before != null) _updateChat(chatId, (_) => before);
      rethrow;
    }
  }

  /// Deletes the user's copy of a one-to-one chat, or of the ChatWBee
  /// chat, on all their devices. It leaves the list, pinned or not, and
  /// comes back only with newer messages if someone writes again.
  /// [messageIds]: those this device has shown, to forget here too.
  Future<void> deleteChat(
    String chatId, {
    Iterable<String> messageIds = const [],
  }) async {
    final before = state.value;
    _drop(chatId);
    try {
      await _repository.deleteChat(chatId, messageIds: messageIds);
    } catch (_) {
      if (before != null) state = AsyncData(before);
      rethrow;
    }
    // Not under Hidden chats either.
    _hidden?.forget(chatId);
  }

  Chat? _chat(String chatId) =>
      state.value?.where((c) => c.id == chatId).firstOrNull;

  /// Hides the chat, on all the user's devices, until a new message
  /// arrives in it. It's under Hidden chats meanwhile.
  Future<void> hide(String chatId) async {
    final before = state.value;
    final chat = _chat(chatId);
    _drop(chatId);
    try {
      await _repository.hide(chatId);
    } catch (_) {
      if (before != null) state = AsyncData(before);
      rethrow;
    }
    if (chat != null) _hidden?.add(chat);
  }

  /// Puts a hidden [chat] back on the list.
  Future<void> unhide(Chat chat) async {
    final before = state.value;
    final hidden = _hidden;
    final wasHidden = hidden?.forget(chat.id) ?? false;
    if (before != null && !before.any((c) => c.id == chat.id)) {
      state = AsyncData([...before, chat]);
    }
    try {
      await _repository.unhide(chat.id);
    } catch (_) {
      if (before != null) state = AsyncData(before);
      if (wasHidden) hidden?.add(chat);
      rethrow;
    }
  }
}

final chatsProvider = AsyncNotifierProvider<ChatsNotifier, List<Chat>>(
  ChatsNotifier.new,
);

/// The chats the user hid (MOBILE_INTEGRATION §7), fetched when first
/// needed: for the Hidden chats screen, or to open one of them. Each comes
/// back to the chat list when a new message arrives in it.
class HiddenChatsNotifier extends AsyncNotifier<List<Chat>> {
  @override
  Future<List<Chat>> build() async {
    final repo = ref.watch(chatRepositoryProvider);
    final userId = await ref.watch(
      authProvider.selectAsync((account) => account?.user.id),
    );
    if (userId == null) return const [];
    return repo.fetchHiddenChats();
  }

  /// Fetches them again, keeping the current ones on screen meanwhile.
  Future<void> refresh() async {
    if (state.value == null) return ref.invalidateSelf();
    try {
      state = AsyncData(
        await ref.read(chatRepositoryProvider).fetchHiddenChats(),
      );
    } on Object catch (e) {
      debugPrint('Refreshing hidden chats failed: $e');
    }
  }

  /// Just hidden.
  void add(Chat chat) {
    final chats = state.value;
    if (chats == null) return;
    state = AsyncData([
      chat,
      for (final c in chats)
        if (c.id != chat.id) c,
    ]);
  }

  /// See [ChatsNotifier.showBlocked].
  void showBlocked(String userId, bool blocked) {
    final chats = state.value;
    if (chats != null) state = AsyncData(_withBlock(chats, userId, blocked));
  }

  /// No longer hidden: unhidden, deleted or left. Whether it was listed.
  bool forget(String chatId) {
    final chats = state.value;
    if (chats == null || !chats.any((c) => c.id == chatId)) return false;
    state = AsyncData([
      for (final c in chats)
        if (c.id != chatId) c,
    ]);
    return true;
  }
}

final hiddenChatsProvider =
    AsyncNotifierProvider<HiddenChatsNotifier, List<Chat>>(
      HiddenChatsNotifier.new,
      // The screen offers to try again.
      retry: (_, _) => null,
    );

List<Chat> _withBlock(List<Chat> chats, String userId, bool blocked) => [
  for (final chat in chats)
    !chat.isGroup && chat.user.id == userId
        ? chat.copyWith(isBlocked: blocked)
        : chat,
];

class SearchQueryNotifier extends Notifier<String> {
  @override
  String build() => '';

  void set(String value) => state = value;
}

final searchQueryProvider = NotifierProvider<SearchQueryNotifier, String>(
  SearchQueryNotifier.new,
);

/// The chat list's chips, as on WhatsApp: every chat, those with unread
/// messages, or groups. The ChatWBee chat isn't one of those to the user.
enum ChatFilter {
  all,
  unread,
  groups;

  bool keeps(Chat chat) => switch (this) {
    all => true,
    unread => chat.unreadCount > 0,
    groups => chat.isGroup && !chat.isSystem,
  };
}

class ChatFilterNotifier extends Notifier<ChatFilter> {
  @override
  ChatFilter build() {
    // Back to all chats for whoever signs in next.
    ref.watch(authProvider.select((account) => account.value?.user.id));
    return ChatFilter.all;
  }

  void set(ChatFilter filter) => state = filter;
}

final chatFilterProvider = NotifierProvider<ChatFilterNotifier, ChatFilter>(
  ChatFilterNotifier.new,
);

/// Chats filtered by the search query and the chip chosen, pinned first,
/// then newest first. Those with people the user blocked are under
/// Settings → Blocked users instead (MOBILE_INTEGRATION §6).
final filteredChatsProvider = Provider<AsyncValue<List<Chat>>>((ref) {
  final query = ref.watch(searchQueryProvider).toLowerCase();
  final filter = ref.watch(chatFilterProvider);
  return ref.watch(chatsProvider).whenData((chats) {
    final list = chats
        .where(
          (c) =>
              !c.isBlocked &&
              filter.keeps(c) &&
              (c.user.name.toLowerCase().contains(query) ||
                  c.user.id.contains(query)),
        )
        .toList();
    list.sort((a, b) {
      if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
      return b.time.compareTo(a.time);
    });
    return list;
  });
});

/// Unread messages for the Chats tab's badge, muted and blocked chats left
/// out.
final totalUnreadProvider = Provider<int>((ref) {
  final chats = ref.watch(chatsProvider).value ?? const [];
  return chats
      .where((c) => !c.isMuted && !c.isBlocked)
      .fold(0, (sum, c) => sum + c.unreadCount);
});

/// How many chats have unread messages, for the "Unread" chip. Muted ones
/// still show under it, but aren't counted.
final unreadChatsProvider = Provider<int>((ref) {
  final chats = ref.watch(chatsProvider).value ?? const [];
  return chats
      .where((c) => !c.isMuted && !c.isBlocked && ChatFilter.unread.keeps(c))
      .length;
});
