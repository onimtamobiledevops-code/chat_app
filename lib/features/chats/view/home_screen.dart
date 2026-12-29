import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/foreground.dart';
import '../../../core/utils/tick_pacing.dart';
import '../../../data/models/models.dart';
import '../../../data/models/status_models.dart';
import '../../../shared/widgets/app_logo.dart';
import '../../../shared/widgets/avatar.dart';
import '../../auth/providers/auth_provider.dart';
import '../../auth/widgets/auth_layout.dart';
import '../../blocks/widgets/block_actions.dart';
import '../../calls/view/calls_screen.dart';
import '../../contacts/view/contacts_screen.dart';
import '../../conversation/view/chat_screen.dart';
import '../../conversation/view/starred_messages_screen.dart';
import '../../groups/view/new_group_screen.dart';
import '../../notices/notice_button.dart';
import '../../push/open_chat.dart';
import '../../settings/view/settings_screen.dart';
import '../../share_in/share_to_screen.dart';
import '../../share_in/shared_in.dart';
import '../../status/providers/statuses_provider.dart';
import '../../status/view/status_screen.dart';
import '../providers/chats_provider.dart';
import '../widgets/chat_actions.dart';
import '../widgets/chat_tile.dart';
import '../widgets/mute_dialog.dart';
import 'hidden_chats_screen.dart';
import '../../connection/connection_notice.dart';
import '../../connection/connection_provider.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  // Purely local UI state, so it stays out of Riverpod.
  int _tab = 0;
  static const _statusTab = 1;

  /// How often the list asks whether a message got its second tick.
  static const _ticksEvery = Duration(seconds: 10);
  final _searchController = TextEditingController();

  /// Let go of when the user taps anywhere else, e.g. a chat. Otherwise it
  /// keeps the keyboard behind the chat, and gets it back when the chat is
  /// closed, as Flutter gives focus back to what had it.
  final _searchFocus = FocusNode();
  late final AppLifecycleListener _lifecycle;
  late final Timer _ticks;
  final _tickPacing = TickPacing();

  /// The statuses above the chats only show once the user pulls the list
  /// down, and are away again the next time they come to this screen. Till
  /// then a few show small in the header: see [_StatusPeek].
  bool _statusesShown = false;
  final _statusesKey = GlobalKey();

  /// How far past its top the list is pulled, and how far shows them.
  double _pulled = 0;
  static const _pullToShow = 40.0;

  @override
  void initState() {
    super.initState();
    // After an unlock the chats are on their way already. Otherwise, e.g.
    // after entering the recovery code, show what's new since. After the
    // first frame, as providers can't change while widgets build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!ref.read(chatsProvider).isLoading) {
        ref.read(chatsProvider.notifier).refresh();
      }
      ref.read(statusesProvider.notifier).refresh();
      _openRequested();
      _shareRequested();
    });
    // Back from a picker or another app without locking: new statuses and
    // ticks only show when asked for (MOBILE_INTEGRATION §6, §8).
    _lifecycle = AppLifecycleListener(
      onShow: () {
        if (mounted && (ref.read(authProvider).value?.canUseApp ?? false)) {
          ref.read(statusesProvider.notifier).refresh();
          ref.read(chatsProvider.notifier).refresh();
        }
      },
    );
    _ticks = Timer.periodic(_ticksEvery, (_) => _refreshTicks());
  }

  /// No push says that a message was delivered (MOBILE_INTEGRATION §8), so
  /// while the list is on screen this asks, if it shows one that isn't.
  void _refreshTicks() {
    if (!mounted || _tab != 0 || !isAppInForeground) return;
    if (!(ModalRoute.isCurrentOf(context) ?? true)) return;
    final chats = ref.read(filteredChatsProvider).value ?? const [];
    final waiting = chats
        .map((chat) => chat.lastMessage)
        .whereType<Message>()
        .where((message) => message.isUndelivered);
    if (_tickPacing.shouldAsk(waiting)) {
      ref.read(chatsProvider.notifier).refresh();
    }
  }

  /// The chat of a notification the user tapped, maybe before unlocking.
  void _openRequested() {
    if (!mounted) return;
    final chatId = ref.read(openChatRequestProvider.notifier).take();
    if (chatId == null) return;
    // Not to show the keyboard again when the chat is closed: see
    // [_searchFocus].
    FocusManager.instance.primaryFocus?.unfocus();
    // From wherever the user was, e.g. another chat.
    Navigator.of(context).popUntil((route) => route.isFirst);
    final chats = ref.read(chatsProvider).value;
    final chat = chats?.where((chat) => chat.id == chatId).firstOrNull;
    // Maybe new, e.g. the first message from ChatWBee: find out what it is.
    if (chats != null && chat == null) {
      ref.read(chatsProvider.notifier).refresh();
    }
    _push(ChatScreen(chatId: chatId, peer: chat?.user));
  }

  /// What another app shared, maybe before unlocking: "Send to…", from
  /// wherever the user was, as on WhatsApp.
  void _shareRequested() {
    if (!mounted) return;
    final batch = ref.read(shareRequestProvider.notifier).take();
    if (batch == null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).popUntil((route) => route.isFirst);
    _push(ShareToScreen(batch: batch));
  }

  @override
  void dispose() {
    _ticks.cancel();
    _lifecycle.dispose();
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  bool _onScroll(ScrollNotification scroll) {
    // Not the rows in it that scroll sideways.
    if (scroll.depth != 0) return false;
    switch (scroll) {
      case ScrollStartNotification():
        _pulled = 0;
      // Android keeps the list at its top, and says how far the finger went.
      case OverscrollNotification(:final overscroll, dragDetails: _?):
        _pulled = math.max(0, _pulled - overscroll);
      // iOS lets the list follow the finger.
      case ScrollUpdateNotification(:final metrics, dragDetails: _?):
        _pulled = math.max(0, metrics.minScrollExtent - metrics.pixels);
      case ScrollEndNotification():
        // Not now: a list can also stop while it's being laid out.
        scheduleMicrotask(() => _hideStatuses(onlyIfPast: true));
    }
    if (_pulled >= _pullToShow &&
        !_statusesShown &&
        ref.read(searchQueryProvider).isEmpty) {
      setState(() => _statusesShown = true);
    }
    return false;
  }

  /// Puts the statuses away, without moving the chats if they're scrolled
  /// past them. With [onlyIfPast], only then.
  void _hideStatuses({bool onlyIfPast = false}) {
    if (!mounted || !_statusesShown) return;
    final row = _statusesKey.currentContext;
    final scroll = row == null ? null : Scrollable.of(row).position;
    var past = 0.0;
    var height = 0.0;
    if (row != null) {
      final box = row.findRenderObject()! as RenderBox;
      final top = RenderAbstractViewport.of(box).getOffsetToReveal(box, 0);
      height = box.size.height;
      past = (scroll!.pixels - top.offset).clamp(0.0, height);
    }
    // Nothing is past them while they're still coming in.
    if (onlyIfPast && (past == 0 || past < height)) return;
    scroll?.correctBy(-past);
    setState(() => _statusesShown = false);
  }

  /// Opens [page] over this screen, until it's closed.
  Future<void> _push(Widget page) {
    final route = MaterialPageRoute<void>(builder: (_) => page);
    final closed = Navigator.of(context).push(route);
    // Once it covers them.
    route.animation?.addStatusListener((status) {
      if (status.isCompleted) _hideStatuses();
    });
    return closed;
  }

  void _clearSearch() {
    _searchController.clear();
    ref.read(searchQueryProvider.notifier).set('');
  }

  Future<void> _open(Chat chat) async {
    await _push(ChatScreen(chatId: chat.id, peer: chat.user));
    if (mounted) ref.read(chatsProvider.notifier).refresh();
  }

  Future<void> _chatMenu(Chat chat) async {
    final danger = Theme.of(context).colorScheme.error;
    final myId = ref.read(authProvider).value?.user.id;
    final isFavourite = chat.isFavourite;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      // As tall as its actions: more than half of a small phone.
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: Icon(
                  chat.isPinned
                      ? Icons.push_pin_outlined
                      : Icons.push_pin_rounded,
                ),
                title: Text(chat.isPinned ? 'Unpin chat' : 'Pin chat'),
                onTap: () => Navigator.of(context).pop('pin'),
              ),
              ListTile(
                leading: Icon(
                  isFavourite ? Icons.star_rounded : Icons.star_outline_rounded,
                ),
                title: Text(
                  isFavourite ? 'Remove from favourites' : 'Add to favourites',
                ),
                onTap: () => Navigator.of(context).pop('favourite'),
              ),
              ListTile(
                leading: Icon(
                  chat.isMuted
                      ? Icons.volume_up_outlined
                      : Icons.volume_off_outlined,
                ),
                title: Text(
                  chat.isMuted ? 'Unmute notifications' : 'Mute notifications',
                ),
                subtitle: chat.isMuted ? Text(muteLabel(chat)) : null,
                onTap: () => Navigator.of(context).pop('mute'),
              ),
              ListTile(
                leading: const Icon(Icons.visibility_off_outlined),
                title: const Text('Hide chat'),
                subtitle: const Text('Hidden and silent until you unhide it'),
                onTap: () => Navigator.of(context).pop('hide'),
              ),
              if (!chat.isGroup && chat.user.id != myId)
                ListTile(
                  leading: Icon(Icons.block_rounded, color: danger),
                  title: Text('Block', style: TextStyle(color: danger)),
                  onTap: () => Navigator.of(context).pop('block'),
                ),
              if (chat.canDelete)
                ListTile(
                  leading: Icon(Icons.delete_outline_rounded, color: danger),
                  title: Text('Delete chat', style: TextStyle(color: danger)),
                  onTap: () => Navigator.of(context).pop('delete'),
                )
              else if (chat.isGroup)
                ListTile(
                  leading: Icon(Icons.logout_rounded, color: danger),
                  title: Text('Exit group', style: TextStyle(color: danger)),
                  onTap: () => Navigator.of(context).pop('exit'),
                ),
            ],
          ),
        ),
      ),
    );
    if (action == null || !mounted) return;
    if (action == 'mute') return toggleMute(context, ref, chat);
    if (action == 'block') {
      await blockAsked(context, ref, chat.user);
      return;
    }
    if (action == 'delete') {
      await deleteChatAsked(context, ref, chat);
      return;
    }
    if (action == 'exit') {
      await exitGroupAsked(context, ref, chat);
      return;
    }
    final chats = ref.read(chatsProvider.notifier);
    final messenger = ScaffoldMessenger.of(context);
    void say(String text, {SnackBarAction? action}) => messenger
      ..hideCurrentSnackBar()
      // With an action (Undo), Flutter keeps it up until tapped unless told.
      ..showSnackBar(
        SnackBar(content: Text(text), action: action, persist: false),
      );
    if (action == 'favourite') {
      try {
        await chats.setFavourite(chat.id, !isFavourite);
      } on Object catch (e) {
        debugPrint('Favourite not saved: $e');
        say(
          isFavourite
              ? "Couldn't remove it from your favourites. Try again."
              : "Couldn't add it to your favourites. Try again.",
        );
      }
      return;
    }
    try {
      if (action == 'pin') {
        await chats.setPinned(chat.id, !chat.isPinned);
      } else {
        await chats.hide(chat.id);
        say(
          'Chat hidden',
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => chats.unhide(chat).catchError((Object e) {
              say('$e');
            }),
          ),
        );
      }
    } catch (e) {
      say('$e');
    }
  }

  Future<void> _openHidden() async {
    await _push(const HiddenChatsScreen());
    if (mounted) ref.read(chatsProvider.notifier).refresh();
  }

  void _newChat() => _push(const ContactsScreen(asPage: true));

  @override
  Widget build(BuildContext context) {
    ref.listen(openChatRequestProvider, (_, chatId) {
      if (chatId != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _openRequested());
      }
    });
    ref.listen(shareRequestProvider, (_, batch) {
      if (batch != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _shareRequested());
      }
    });
    final chats = ref.watch(filteredChatsProvider);
    final query = ref.watch(searchQueryProvider);
    final filter = ref.watch(chatFilterProvider);
    final unread = ref.watch(totalUnreadProvider);
    final myId = ref.watch(authProvider.select((a) => a.value?.user.id));
    final newStatuses = ref.watch(
      statusesProvider.select(
        (feed) => feed.value?.people.any((p) => p.hasUnviewed) ?? false,
      ),
    );

    return Scaffold(
      body: _tab == 4
          ? const SettingsScreen()
          : _tab == 3
          ? const ContactsScreen()
          : _tab == 2
          ? const CallsScreen()
          : _tab == _statusTab
          ? const StatusScreen()
          : SafeArea(
              bottom: false,
              child: NotificationListener<ScrollNotification>(
                onNotification: _onScroll,
                child: CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(child: _header(context)),
                    const SliverToBoxAdapter(child: ConnectionNotice()),
                    SliverToBoxAdapter(child: _searchBar()),
                    if (query.isEmpty && _statusesShown)
                      SliverToBoxAdapter(
                        child: _Unfolding(
                          key: _statusesKey,
                          child: const Column(
                            children: [_SectionLabel('STATUS'), _StatusRow()],
                          ),
                        ),
                      ),
                    // The top of the card the chips and chats are on, with
                    // no empty band above the label.
                    SliverToBoxAdapter(
                      child: Container(
                        margin: const EdgeInsets.only(top: 8),
                        padding: const EdgeInsets.only(top: 6),
                        decoration: BoxDecoration(
                          color: context.surface,
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(28),
                          ),
                        ),
                        child: _SectionLabel(
                          query.isEmpty ? 'MESSAGES' : 'SEARCH RESULTS',
                          count: chats.value?.length,
                        ),
                      ),
                    ),
                    const SliverToBoxAdapter(child: _ChatFilters()),
                    ...chats.when(
                      data: (list) => list.isEmpty
                          ? [
                              SliverToBoxAdapter(
                                child: ColoredBox(
                                  color: context.surface,
                                  child: _EmptyChats(
                                    isSearching: query.isNotEmpty,
                                    filter: filter,
                                    onClearSearch: _clearSearch,
                                    onShowAll: () => ref
                                        .read(chatFilterProvider.notifier)
                                        .set(ChatFilter.all),
                                  ),
                                ),
                              ),
                            ]
                          : [
                              SliverList.builder(
                                itemCount: list.length,
                                itemBuilder: (_, i) => ColoredBox(
                                  color: context.surface,
                                  child: ChatTile(
                                    chat: list[i],
                                    myId: myId,
                                    onTap: () => _open(list[i]),
                                    onLongPress: () => _chatMenu(list[i]),
                                  ),
                                ),
                              ),
                            ],
                      loading: () => [
                        SliverToBoxAdapter(
                          child: ColoredBox(
                            color: context.surface,
                            child: const Padding(
                              padding: EdgeInsets.all(32),
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          ),
                        ),
                      ],
                      error: (e, _) => [
                        SliverToBoxAdapter(
                          child: ColoredBox(
                            color: context.surface,
                            child: Padding(
                              padding: const EdgeInsets.all(32),
                              // No answer: the notice above says so, and the
                              // list loads by itself.
                              child: isUnanswered(e)
                                  ? const Center(
                                      child: CircularProgressIndicator(),
                                    )
                                  : Column(
                                      children: [
                                        Text(
                                          'Chats load karanna bari una',
                                          style: TextStyle(
                                            color: context.subtext,
                                          ),
                                        ),
                                        TextButton(
                                          onPressed: () =>
                                              ref.invalidate(chatsProvider),
                                          child: const Text('Retry'),
                                        ),
                                      ],
                                    ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: ColoredBox(color: context.surface),
                    ),
                  ],
                ),
              ),
            ),
      floatingActionButton: switch (_tab) {
        0 => FloatingActionButton(
          tooltip: 'New chat',
          onPressed: _newChat,
          backgroundColor: Theme.of(context).colorScheme.primary,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          child: const Icon(Icons.edit_rounded),
        ),
        _statusTab => const StatusButtons(),
        _ => null,
      },
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() {
          if (i != _tab) _statusesShown = false;
          _tab = i;
        }),
        destinations: [
          NavigationDestination(
            icon: Badge(
              isLabelVisible: unread > 0,
              label: Text('$unread'),
              child: const Icon(Icons.chat_bubble_outline_rounded),
            ),
            selectedIcon: Badge(
              isLabelVisible: unread > 0,
              label: Text('$unread'),
              child: const Icon(Icons.chat_bubble_rounded),
            ),
            label: 'Chats',
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: newStatuses,
              child: const Icon(Icons.motion_photos_on_outlined),
            ),
            selectedIcon: Badge(
              isLabelVisible: newStatuses,
              child: const Icon(Icons.motion_photos_on_rounded),
            ),
            label: 'Status',
          ),
          const NavigationDestination(
            icon: Icon(Icons.call_outlined),
            selectedIcon: Icon(Icons.call_rounded),
            label: 'Calls',
          ),
          const NavigationDestination(
            icon: Icon(Icons.people_outline_rounded),
            selectedIcon: Icon(Icons.people_rounded),
            label: 'Contacts',
          ),
          const NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings_rounded),
            label: 'Settings',
          ),
        ],
      ),
    );
  }

  Widget _header(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
      child: Row(
        children: [
          const AppLogo(markSize: 38),
          const SizedBox(width: 12),
          Expanded(
            child: Row(
              children: [
                Flexible(
                  // Smaller rather than cut off, beside the statuses.
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Messages',
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                  ),
                ),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 220),
                  child: _statusesShown || ref.watch(searchQueryProvider) != ''
                      ? const SizedBox.shrink()
                      : _StatusPeek(
                          onTap: () => setState(() => _statusesShown = true),
                        ),
                ),
              ],
            ),
          ),
          // IconButton(
          //   onPressed: () {},
          //   icon: const Icon(Icons.camera_alt_outlined),
          // ),
          // An admin's notices, e.g. an update, beside the menu.
          const NoticeButton(),
          _menu(),
        ],
      ),
    );
  }

  Widget _menu() {
    final me = ref.watch(authProvider).value?.user;
    return PopupMenuButton<String>(
      icon: const Icon(Icons.more_vert_rounded),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      onSelected: (v) {
        if (v == 'group') startNewGroup(context);
        if (v == 'hidden') _openHidden();
        if (v == 'starred') _push(const StarredMessagesScreen());
        if (v == 'logout') confirmLogOut(context, ref);
      },
      itemBuilder: (_) => [
        if (me != null)
          PopupMenuItem(
            enabled: false,
            child: Row(
              children: [
                Avatar(user: me, size: 36, showOnline: false),
                const SizedBox(width: 12),
                Text(me.name, style: Theme.of(context).textTheme.titleMedium),
              ],
            ),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem(
          value: 'group',
          child: Row(
            children: [
              Icon(Icons.group_add_outlined),
              SizedBox(width: 12),
              Text('New group'),
            ],
          ),
        ),
        const PopupMenuItem(
          value: 'hidden',
          child: Row(
            children: [
              Icon(Icons.visibility_off_outlined),
              SizedBox(width: 12),
              Text('Hidden chats'),
            ],
          ),
        ),
        const PopupMenuItem(
          value: 'starred',
          child: Row(
            children: [
              Icon(Icons.star_outline_rounded),
              SizedBox(width: 12),
              Flexible(
                child: Text(
                  'Starred messages',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        const PopupMenuItem(
          value: 'logout',
          child: Row(
            children: [
              Icon(Icons.logout_rounded, color: Colors.redAccent),
              SizedBox(width: 12),
              Text('Logout', style: TextStyle(color: Colors.redAccent)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _searchBar() {
    final query = ref.watch(searchQueryProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      child: TextField(
        controller: _searchController,
        focusNode: _searchFocus,
        onTapOutside: (_) => _searchFocus.unfocus(),
        onChanged: ref.read(searchQueryProvider.notifier).set,
        decoration: InputDecoration(
          hintText: 'Search chats',
          prefixIcon: Icon(Icons.search_rounded),
          suffixIcon: query.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear search',
                  onPressed: _clearSearch,
                  icon: const Icon(Icons.close_rounded),
                ),
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String label;
  final int? count;

  const _SectionLabel(this.label, {this.count});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(
              color: context.subtext,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.1,
            ),
          ),
          if (count != null) ...[
            const SizedBox(width: 8),
            Text(
              '$count',
              style: TextStyle(
                color: context.subtext,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The chips above the chat list, as on WhatsApp: All, Unread (with how
/// many chats have unread messages), Favourites and Groups.
class _ChatFilters extends ConsumerWidget {
  const _ChatFilters();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chosen = ref.watch(chatFilterProvider);
    final unread = ref.watch(unreadChatsProvider);
    final primary = Theme.of(context).colorScheme.primary;

    Widget chip(ChatFilter filter, String label) {
      final selected = filter == chosen;
      return ChoiceChip(
        key: ValueKey('chat-filter-${filter.name}'),
        label: Text(label),
        selected: selected,
        showCheckmark: false,
        onSelected: (_) => ref.read(chatFilterProvider.notifier).set(filter),
        shape: const StadiumBorder(),
        side: BorderSide.none,
        backgroundColor: context.subtext.withValues(alpha: 0.12),
        selectedColor: primary.withValues(alpha: 0.16),
        labelStyle: TextStyle(
          color: selected ? primary : context.subtext,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
        ),
      );
    }

    return ColoredBox(
      color: context.surface,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
        child: Row(
          spacing: 8,
          children: [
            chip(ChatFilter.all, 'All'),
            chip(ChatFilter.unread, unread > 0 ? 'Unread $unread' : 'Unread'),
            chip(ChatFilter.favourites, 'Favourites'),
            chip(ChatFilter.groups, 'Groups'),
          ],
        ),
      ),
    );
  }
}

class _EmptyChats extends StatelessWidget {
  final bool isSearching;
  final ChatFilter filter;
  final VoidCallback onClearSearch;
  final VoidCallback onShowAll;

  const _EmptyChats({
    required this.isSearching,
    required this.filter,
    required this.onClearSearch,
    required this.onShowAll,
  });

  @override
  Widget build(BuildContext context) {
    final (icon, title, message) = switch ((isSearching, filter)) {
      (true, _) => (
        Icons.search_off_rounded,
        'No chats found',
        'Try another name or clear your search.',
      ),
      (_, ChatFilter.unread) => (
        Icons.mark_chat_read_outlined,
        'No unread chats',
        "You're all caught up.",
      ),
      (_, ChatFilter.favourites) => (
        Icons.star_outline_rounded,
        'No favourites yet',
        'Touch and hold a chat to add it to your favourites.',
      ),
      (_, ChatFilter.groups) => (
        Icons.groups_outlined,
        'No groups yet',
        'Groups you create or are added to show up here.',
      ),
      _ => (
        Icons.forum_outlined,
        'No conversations yet',
        'Your conversations will show up here.',
      ),
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 56, 28, 72),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: Theme.of(
                context,
              ).colorScheme.secondary.withValues(alpha: 0.2),
              shape: BoxShape.circle,
            ),
            child: Icon(
              icon,
              color: Theme.of(context).colorScheme.primary,
              size: 34,
            ),
          ),
          const SizedBox(height: 18),
          Text(
            title,
            style: Theme.of(context).textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            message,
            style: TextStyle(color: context.subtext, height: 1.4),
            textAlign: TextAlign.center,
          ),
          if (isSearching) ...[
            const SizedBox(height: 14),
            TextButton(
              onPressed: onClearSearch,
              child: const Text('Clear search'),
            ),
          ] else if (filter != ChatFilter.all) ...[
            const SizedBox(height: 14),
            TextButton(
              onPressed: onShowAll,
              child: const Text('View all chats'),
            ),
          ],
        ],
      ),
    );
  }
}

/// Makes room for [child] little by little when it comes in.
class _Unfolding extends StatelessWidget {
  final Widget child;

  const _Unfolding({super.key, required this.child});

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: const Duration(milliseconds: 220),
    curve: Curves.easeOutCubic,
    builder: (_, shown, child) => ClipRect(
      child: Align(
        alignment: Alignment.topCenter,
        heightFactor: shown,
        child: child,
      ),
    ),
    child: child,
  );
}

/// A few of the statuses there are, small and one over the other in the
/// header, as on WhatsApp: those not seen yet first, the user's own last.
/// Nothing if there are none. Tap to show them all, as pulling the list
/// down does.
class _StatusPeek extends ConsumerWidget {
  final VoidCallback onTap;

  const _StatusPeek({required this.onTap});

  static const _most = 3;
  static const _size = 34.0;

  /// How much of one shows beside the one over it.
  static const _step = 20.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(authProvider.select((auth) => auth.value?.user));
    final feed = ref.watch(statusesProvider).value ?? StatusFeed.none;
    final (:recent, :viewed) = sortStatuses(feed.people);
    final shown = [
      for (final person in [...recent, ...viewed])
        (user: person.user, seen: !person.hasUnviewed),
      if (me != null && feed.mine.isNotEmpty) (user: me, seen: true),
    ].take(_most).toList();
    if (shown.isEmpty) return const SizedBox.shrink();

    return Tooltip(
      message: 'Show statuses',
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
          child: SizedBox(
            width: _size + (shown.length - 1) * _step,
            height: _size,
            child: Stack(
              children: [
                // The first is over the others.
                for (var i = shown.length - 1; i >= 0; i--)
                  Positioned(
                    left: i * _step,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Theme.of(context).scaffoldBackgroundColor,
                        shape: BoxShape.circle,
                      ),
                      child: StatusRing(
                        user: shown[i].user,
                        seen: [shown[i].seen],
                        size: _size,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Statuses, as on WhatsApp: the user's own first, then those not seen
/// yet, then the rest. Tap one to watch.
class _StatusRow extends ConsumerWidget {
  const _StatusRow();

  static const _size = 60.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(authProvider.select((auth) => auth.value?.user));
    final feed = ref.watch(statusesProvider).value ?? StatusFeed.none;
    final sending = ref.watch(statusesSendingProvider) > 0;
    final (:recent, :viewed) = sortStatuses(feed.people);
    final people = [...recent, ...viewed];

    return SizedBox(
      height: 100,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: people.length + 1,
        separatorBuilder: (_, _) => const SizedBox(width: 14),
        itemBuilder: (_, i) {
          if (i == 0) {
            return _item(
              context,
              photo: me == null
                  ? const SizedBox.square(dimension: _size)
                  : MyStatusPhoto(user: me, mine: feed.mine, size: _size),
              label: sending ? 'Sending…' : 'My status',
              onTap: () => openMyStatus(context, ref),
            );
          }
          final person = people[i - 1];
          return _item(
            context,
            photo: StatusRing(
              user: person.user,
              seen: [for (final update in person.updates) update.viewed],
              size: _size,
            ),
            label: person.user.name.split(' ').first,
            onTap: () => watchStatuses(context, people, i - 1),
          );
        },
      ),
    );
  }

  Widget _item(
    BuildContext context, {
    required Widget photo,
    required String label,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: _size + 6,
        child: Column(
          children: [
            photo,
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
