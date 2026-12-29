import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/notifications/message_notifications.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/chat_repository.dart';
import '../../../data/sources/favourites_store.dart';
import '../../auth/providers/auth_provider.dart';
import '../../auth/providers/unlocked_data.dart';
import 'disappearing_provider.dart';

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
      final shown = chats.value;
      if (shown != null) unawaited(_moveFavourites(shown));
      _waitForExpiry(shown);
      if (shown != null) _sweepIfTimersChanged(shown);
    });
    ref.onDispose(() => _expiry?.cancel());
    return super.build();
  }

  /// When the soonest last message disappears.
  Timer? _expiry;

  /// The chats' disappearing messages timers, as last listed.
  Map<String, int> _timers = const {};

  /// What the phone showed itself on iOS disappears after its chat's timer,
  /// which is only known now, e.g. after the app started.
  void _sweepIfTimersChanged(List<Chat> chats) {
    final timers = {
      for (final chat in chats)
        if (chat.isDisappearing) chat.id: chat.disappearingSeconds,
    };
    if (mapEquals(timers, _timers)) return;
    _timers = timers;
    if (timers.isNotEmpty) unawaited(ref.read(disappearingProvider).sweep());
  }

  void _waitForExpiry(List<Chat>? chats) {
    _expiry?.cancel();
    DateTime? next;
    for (final chat in chats ?? const <Chat>[]) {
      final at = chat.lastMessage?.expiresAt;
      if (at != null && (next == null || at.isBefore(next))) next = at;
    }
    if (next == null) return;
    final wait = next.difference(clock.now());
    _expiry = Timer(wait.isNegative ? Duration.zero : wait, _expire);
  }

  /// A last message disappeared (MOBILE_INTEGRATION §7 "Disappearing
  /// messages"): it goes from the list at once, with its notification,
  /// and the server says what's last now.
  void _expire() {
    final chats = shown;
    if (chats == null) return;
    final gone = {
      for (final chat in chats)
        if (chat.lastMessage?.hasExpired ?? false) chat.id,
    };
    if (gone.isEmpty) return _waitForExpiry(chats);
    show([
      for (final chat in chats)
        gone.contains(chat.id) ? chat.copyWith(dropLastMessage: true) : chat,
    ]);
    final notifications = ref.read(messageNotificationsProvider);
    for (final chat in chats) {
      final last = chat.lastMessage;
      if (last != null && gone.contains(chat.id)) {
        unawaited(notifications.forget(chat.id, [last.id]));
      }
    }
    unawaited(ref.read(disappearingProvider).sweep());
    unawaited(refresh());
  }

  /// The session in which the favourites an earlier version kept on this
  /// phone were sent to the server.
  int? _favouritesMovedIn;

  /// Sends each favourite an earlier version of the app kept on this phone
  /// to the server, once, then forgets it here (MOBILE_INTEGRATION §7
  /// "Favourites"). Only those of chats the server lists: after a wrong
  /// PIN it lists none, and drops what's sent, so nothing moves then. One
  /// on neither the chat list nor Hidden chats, deleted or left, is no
  /// longer a favourite. Those that fail wait for the next unlock.
  Future<void> _moveFavourites(List<Chat> chats) async {
    // Also what's shown while the list loads.
    if (chats.isEmpty) return;
    final asked = session;
    final myId = ref.read(authProvider).value?.user.id;
    if (myId == null || _favouritesMovedIn == asked) return;
    _favouritesMovedIn = asked;
    final store = ref.read(favouritesStoreProvider);
    try {
      final ids = await store.read(myId);
      if (ids.isEmpty) return;
      final known = {for (final chat in chats) chat.id: chat};
      var listsAll = true;
      if (!ids.every(known.containsKey)) {
        try {
          for (final chat in await ref.read(hiddenChatsProvider.future)) {
            known.putIfAbsent(chat.id, () => chat);
          }
          listsAll = isStill(asked);
        } on Object catch (e) {
          debugPrint('Hidden chats not fetched: $e');
          listsAll = false;
        }
      }
      final left = <String>{};
      for (final id in ids) {
        final chat = known[id];
        if (chat == null) {
          if (!listsAll) left.add(id);
        } else if (!chat.isFavourite) {
          if (!isStill(asked)) {
            left.add(id);
            continue;
          }
          try {
            await _repository.setFavourite(id, true);
            if (isStill(asked)) _markFavourite(id, true);
          } on ApiException catch (e) {
            // No longer in the chat (403), or it's gone (404).
            if (e.statusCode != 403 && e.statusCode != 404) left.add(id);
          } on Object {
            left.add(id);
          }
        }
      }
      await store.write(myId, left);
    } on Object catch (e) {
      debugPrint('Moving the favourites to the server failed: $e');
    }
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

  /// The last favourite change asked for, by chat: see [setFavourite].
  final _favouriteAsks = <String, int>{};

  /// Adds the chat to the user's favourites, or takes it off, on all their
  /// devices (MOBILE_INTEGRATION §7 "Favourites"). The star changes at
  /// once, and back if the server says no. Hidden chats too.
  Future<void> setFavourite(String chatId, bool favourite) async {
    final ask = (_favouriteAsks[chatId] ?? 0) + 1;
    _favouriteAsks[chatId] = ask;
    // Only the last change the user made counts.
    bool isLast() => _favouriteAsks[chatId] == ask;
    _markFavourite(chatId, favourite);
    try {
      await _repository.setFavourite(chatId, favourite);
    } catch (_) {
      if (isLast()) _markFavourite(chatId, !favourite);
      rethrow;
    }
    // A list fetched meanwhile may not have had it yet.
    if (isLast()) _markFavourite(chatId, favourite);
  }

  void _markFavourite(String chatId, bool favourite) {
    _updateChat(chatId, (c) => c.copyWith(isFavourite: favourite));
    _hidden?.updateChat(chatId, (c) => c.copyWith(isFavourite: favourite));
  }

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

  /// Turns the chat's disappearing messages on or off, for everyone in it
  /// (MOBILE_INTEGRATION §7). Shown once the server agrees, with its line
  /// in the chat; a hidden chat's too.
  Future<void> setDisappearing(String chatId, Disappearing timer) async {
    final seconds = await _repository.setDisappearing(chatId, timer);
    Chat timed(Chat chat) => chat.copyWith(disappearingSeconds: seconds);
    _updateChat(chatId, timed);
    _hidden?.updateChat(chatId, timed);
    await refreshFor(chatId);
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
      disappearingSeconds = chat.disappearingSeconds,
      _muted = chat.muted,
      _mutedUntil = chat.mutedUntil;

  final String name;

  /// See [Chat.disappearingSeconds].
  final int disappearingSeconds;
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

  /// Changes [chatId], if it's listed.
  void updateChat(String chatId, Chat Function(Chat) update) {
    final chats = shown;
    if (chats == null || !lists(chatId)) return;
    show([for (final c in chats) c.id == chatId ? update(c) : c]);
  }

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

/// The chat list's chips, as on WhatsApp and ChatWBee Web: every chat,
/// those with unread messages, the user's favourites, or groups. The
/// ChatWBee chat isn't a group to the user.
enum ChatFilter {
  all,
  unread,
  favourites,
  groups;

  bool keeps(Chat chat) => switch (this) {
    all => true,
    unread => chat.unreadCount > 0,
    favourites => chat.isFavourite,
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

/// What the chat list says of a chat's unread messages, for its "@".
typedef _UnreadLine = ({
  int unread,
  String? lastId,
  bool lastNamesMe,
  bool lastIsAll,
});

/// Groups found to have an unread message naming the user, with how many
/// were unread then: so while only more come, until they're read.
final _mentionedAtProvider = Provider<Map<String, int>>((ref) {
  ref.watch(authProvider.select((auth) => auth.value?.user.id));
  final known = <String, int>{};
  ref.listen(chatsProvider, (_, chats) {
    for (final chat in chats.value ?? const <Chat>[]) {
      if (chat.unreadCount == 0) known.remove(chat.id);
    }
  });
  return known;
});

/// Whether one of a group's unread messages names the user with "@", for
/// WhatsApp's "@" on the chat list: the last message says so itself, the
/// server tells of those before it. Asked again as more come, while the
/// last answer still shows; kept a few minutes after its tile scrolls
/// away, so scrolling back doesn't ask again. Not asked again when it
/// fails: the next message asks anyway.
final unreadMentionProvider = FutureProvider.autoDispose.family<bool, String>((
  ref,
  chatId,
) {
  final keep = ref.keepAlive();
  final forget = Timer(const Duration(minutes: 5), keep.close);
  ref.onDispose(forget.cancel);
  final myId = ref.watch(authProvider.select((auth) => auth.value?.user.id));
  _UnreadLine? lineOf(List<Chat>? chats) {
    final chat = chats?.where((c) => c.id == chatId).firstOrNull;
    if (chat == null) return null;
    final last = chat.lastMessage;
    final fromOthers = last != null && !last.isMe;
    return (
      unread: chat.unreadCount,
      lastId: last?.id,
      lastNamesMe: fromOthers && last.mentionsUser(myId),
      // The last message is the only unread one, and could be read.
      lastIsAll:
          chat.unreadCount == 1 &&
          fromOthers &&
          last.kind != MessageKind.locked,
    );
  }

  final line =
      ref.watch(chatsProvider.select((chats) => lineOf(chats.value))) ??
      (ref.exists(hiddenChatsProvider)
          ? ref.watch(hiddenChatsProvider.select((c) => lineOf(c.value)))
          : null);
  final known = ref.read(_mentionedAtProvider);
  if (line == null || line.unread == 0) {
    known.remove(chatId);
    return false;
  }
  if (line.lastNamesMe) {
    known[chatId] = line.unread;
    return true;
  }
  if (line.lastIsAll) {
    known.remove(chatId);
    return false;
  }
  final since = known[chatId];
  // Only more came since one named the user: it's still unread.
  if (since != null && line.unread >= since) return true;
  return ref
      .watch(chatRepositoryProvider)
      .mentionsInUnread(chatId, line.unread)
      .then((named) {
        if (named) {
          known[chatId] = line.unread;
        } else {
          known.remove(chatId);
        }
        return named;
      });
}, retry: (_, _) => null);
