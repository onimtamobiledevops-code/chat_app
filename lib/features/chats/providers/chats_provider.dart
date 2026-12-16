import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/models.dart';
import '../../../data/repositories/chat_repository.dart';
import '../../../data/sources/favourites_store.dart';
import '../../auth/providers/auth_provider.dart';
import '../../auth/providers/unlocked_data.dart';

/// The chat list, with each chat's last message decrypted.
class ChatsNotifier extends AsyncNotifier<List<Chat>>
    with UnlockedData<List<Chat>> {
  ChatRepository get _repository => ref.read(chatRepositoryProvider);

  @override
  List<Chat> get nothing => const [];

  @override
  Future<List<Chat>> build() {
    final notices = ref.watch(chatNoticesProvider);
    listenSelf((_, chats) {
      for (final chat in chats.value ?? const <Chat>[]) {
        notices[chat.id] = ChatNotice(chat);
      }
    });
    return super.build();
  }

  @override
  Future<List<Chat>> fetch() => _repository.fetchChats();

  /// Fetches the list again, as something happened in [chatId]. If that's
  /// one of the Hidden chats it stays there (MOBILE_INTEGRATION §7), so
  /// they're fetched again too.
  Future<void> refreshFor(String? chatId) async {
    final hidden = _hidden;
    await Future.wait([
      refresh(),
      if (hidden != null && hidden.lists(chatId)) hidden.refresh(),
    ]);
  }

  void _updateChat(String chatId, Chat Function(Chat) update) {
    final chats = shown;
    if (chats == null) return;
    show([for (final c in chats) c.id == chatId ? update(c) : c]);
  }

  /// After sending or receiving in an open chat. A chat that isn't listed
  /// yet (the first message of a new chat) appears on the next refresh.
  void showLastMessage(String chatId, Message message) {
    if (!ref.mounted) return;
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
    final chats = shown;
    if (chats == null) return;
    show([
      for (final c in chats)
        if (c.id != chatId) c,
    ]);
  }

  /// The user blocked, or unblocked, [userId]: their one-to-one chat
  /// leaves the list, or comes back, hidden or not.
  void showBlocked(String userId, bool blocked) {
    final chats = shown;
    if (chats != null) show(_withBlock(chats, userId, blocked));
    _hidden?.showBlocked(userId, blocked);
  }

  /// Hidden chats, if they've been fetched: kept in step with this list.
  HiddenChatsNotifier? get _hidden =>
      ref.mounted && ref.exists(hiddenChatsProvider)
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
    final asked = session;
    final before = state.value;
    _drop(chatId);
    try {
      await _repository.deleteChat(chatId, messageIds: messageIds);
    } catch (_) {
      if (before != null && isStill(asked)) show(before);
      rethrow;
    }
    // Not under Hidden chats either.
    _hidden?.forget(chatId);
  }

  Chat? _chat(String chatId) => shown?.where((c) => c.id == chatId).firstOrNull;

  /// Hides the chat, on all the user's devices, until it's unhidden. It's
  /// under Hidden chats meanwhile, and its new messages come silently.
  Future<void> hide(String chatId) async {
    final asked = session;
    final before = state.value;
    final chat = _chat(chatId);
    _drop(chatId);
    try {
      await _repository.hide(chatId);
    } catch (_) {
      if (before != null && isStill(asked)) show(before);
      rethrow;
    }
    if (chat != null && isStill(asked)) _hidden?.add(chat);
  }

  /// Puts a hidden [chat] back on the list.
  Future<void> unhide(Chat chat) async {
    final asked = session;
    final before = state.value;
    final hidden = _hidden;
    final wasHidden = hidden?.forget(chat.id) ?? false;
    if (before != null && !before.any((c) => c.id == chat.id)) {
      show([...before, chat]);
    }
    try {
      await _repository.unhide(chat.id);
    } catch (_) {
      if (isStill(asked)) {
        if (before != null) show(before);
        if (wasHidden) hidden?.add(chat);
      }
      rethrow;
    }
  }
}

final chatsProvider = AsyncNotifierProvider<ChatsNotifier, List<Chat>>(
  ChatsNotifier.new,
);

/// What a notification needs to know of a chat while the app is locked,
/// when the chat list is forgotten: a group's name, and whether it's muted.
class ChatNotice {
  ChatNotice(Chat chat)
    : name = chat.user.name,
      _muted = chat.muted,
      _mutedUntil = chat.mutedUntil;

  final String name;
  final bool _muted;
  final DateTime? _mutedUntil;

  /// See [Chat.isMuted].
  bool get isMuted {
    final until = _mutedUntil;
    return _muted && (until == null || until.isAfter(clock.now()));
  }
}

/// The chats listed since signing in, by id. Only for notifications.
final chatNoticesProvider = Provider<Map<String, ChatNotice>>((ref) {
  ref.watch(authProvider.select((account) => account.value?.user.id));
  return {};
});

/// The chats the user hid (MOBILE_INTEGRATION §7), fetched when first
/// needed: for the Hidden chats screen, or to open one of them. They stay
/// hidden, whoever writes in them, until they're unhidden.
class HiddenChatsNotifier extends AsyncNotifier<List<Chat>>
    with UnlockedData<List<Chat>> {
  @override
  List<Chat> get nothing => const [];

  @override
  Future<List<Chat>> fetch() =>
      ref.read(chatRepositoryProvider).fetchHiddenChats();

  /// Just hidden.
  void add(Chat chat) {
    final chats = shown;
    if (chats == null) return;
    show([
      chat,
      for (final c in chats)
        if (c.id != chat.id) c,
    ]);
  }

  /// See [ChatsNotifier.showBlocked].
  void showBlocked(String userId, bool blocked) {
    final chats = shown;
    if (chats != null) show(_withBlock(chats, userId, blocked));
  }

  bool lists(String? chatId) => shown?.any((c) => c.id == chatId) ?? false;

  /// No longer hidden: unhidden, deleted or left. Whether it was listed.
  bool forget(String chatId) {
    final chats = shown;
    if (chats == null || !lists(chatId)) return false;
    show([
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
  String build() {
    // The search box is empty again after unlocking.
    ref.watch(appSessionProvider);
    return '';
  }

  void set(String value) => state = value;
}

final searchQueryProvider = NotifierProvider<SearchQueryNotifier, String>(
  SearchQueryNotifier.new,
);

/// The ids of the user's favourite chats, kept on this phone (MOBILE_INTEGRATION
/// §7 "Favourites"). A favourite that isn't listed, e.g. a hidden or
/// deleted chat, is still one if the chat comes back.
class FavouritesNotifier extends AsyncNotifier<Set<String>>
    with UnlockedData<Set<String>> {
  FavouritesStore get _store => ref.read(favouritesStoreProvider);

  String? get _myId => ref.read(authProvider).value?.user.id;

  @override
  Set<String> get nothing => const {};

  @override
  Future<Set<String>> fetch() async {
    final myId = _myId;
    return myId == null ? nothing : _store.read(myId);
  }

  Future<void> set(String chatId, {required bool favourite}) async {
    final myId = _myId;
    final asked = session;
    Set<String> changed(Set<String> ids, bool add) => {
      for (final id in ids)
        if (id != chatId) id,
      if (add) chatId,
    };
    // Maybe still being read, just after unlocking.
    final ids = changed(await future, favourite);
    if (myId == null || !isStill(asked)) return;
    show(ids);
    try {
      await _store.write(myId, ids);
    } catch (_) {
      final now = shown;
      if (now != null && isStill(asked)) show(changed(now, !favourite));
      rethrow;
    }
  }
}

final favouritesProvider =
    AsyncNotifierProvider<FavouritesNotifier, Set<String>>(
      FavouritesNotifier.new,
    );

/// The chat list's chips, as on WhatsApp and ChatWBee Web: every chat,
/// those with unread messages, the user's favourites, or groups. The
/// ChatWBee chat isn't a group to the user.
enum ChatFilter {
  all,
  unread,
  favourites,
  groups;

  bool keeps(Chat chat, {Set<String> favouriteIds = const {}}) =>
      switch (this) {
        all => true,
        unread => chat.unreadCount > 0,
        favourites => favouriteIds.contains(chat.id),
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
  final favourites = ref.watch(favouritesProvider).value ?? const {};
  return ref.watch(chatsProvider).whenData((chats) {
    final list = chats
        .where(
          (c) =>
              !c.isBlocked &&
              filter.keeps(c, favouriteIds: favourites) &&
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
