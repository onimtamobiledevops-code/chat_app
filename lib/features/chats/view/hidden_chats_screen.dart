import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/models.dart';
import '../../auth/providers/auth_provider.dart';
import '../../conversation/view/chat_screen.dart';
import '../providers/chats_provider.dart';
import '../widgets/chat_actions.dart';
import '../widgets/chat_tile.dart';

/// The chats the user hid (MOBILE_INTEGRATION §7). Each goes back to the
/// chat list when it's unhidden here, or when a new message arrives in it.
class HiddenChatsScreen extends ConsumerStatefulWidget {
  const HiddenChatsScreen({super.key});

  @override
  ConsumerState<HiddenChatsScreen> createState() => _HiddenChatsScreenState();
}

class _HiddenChatsScreenState extends ConsumerState<HiddenChatsScreen> {
  @override
  void initState() {
    super.initState();
    // Fetched before: again, as new messages may have brought chats back.
    final fetched = ref.exists(hiddenChatsProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && fetched) _refresh();
    });
  }

  void _refresh() => ref.read(hiddenChatsProvider.notifier).refresh();

  Future<void> _open(Chat chat) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChatScreen(chatId: chat.id, peer: chat.user),
      ),
    );
    if (!mounted) return;
    // A message sent there brings it back to the list.
    ref.read(chatsProvider.notifier).refresh();
    _refresh();
  }

  Future<void> _unhide(Chat chat) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(chatsProvider.notifier).unhide(chat);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('${chat.user.name} is back in your chats')),
        );
    } catch (e) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _menu(Chat chat) async {
    final danger = Theme.of(context).colorScheme.error;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.visibility_outlined),
              title: const Text('Unhide chat'),
              subtitle: const Text('Show it in your chat list again'),
              onTap: () => Navigator.of(context).pop('unhide'),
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
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'unhide':
        await _unhide(chat);
      case 'delete':
        await deleteChatAsked(context, ref, chat);
      case 'exit':
        await exitGroupAsked(context, ref, chat);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hidden = ref.watch(hiddenChatsProvider);
    final myId = ref.watch(authProvider.select((a) => a.value?.user.id));
    final favourites = ref.watch(favouritesProvider).value ?? const {};
    // Those a new message brought back are on the chat list now.
    final listed = {
      for (final chat in ref.watch(chatsProvider).value ?? const <Chat>[])
        chat.id,
    };

    return Scaffold(
      appBar: AppBar(title: const Text('Hidden chats')),
      body: SafeArea(
        top: false,
        child: hidden.when(
          data: (chats) {
            final shown = [
              for (final chat in chats)
                if (!listed.contains(chat.id) && !chat.isBlocked) chat,
            ]..sort((a, b) => b.time.compareTo(a.time));
            if (shown.isEmpty) return const _NoHiddenChats();
            return ListView.builder(
              padding: const EdgeInsets.only(bottom: 16),
              itemCount: shown.length + 1,
              itemBuilder: (_, i) => i == 0
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                      child: Text(
                        'These chats go back to your list when a new message '
                        'arrives. Touch and hold one to unhide it.',
                        style: TextStyle(color: context.subtext, height: 1.4),
                      ),
                    )
                  : ChatTile(
                      chat: shown[i - 1],
                      myId: myId,
                      isFavourite: favourites.contains(shown[i - 1].id),
                      onTap: () => _open(shown[i - 1]),
                      onLongPress: () => _menu(shown[i - 1]),
                    ),
            );
          },
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  "Hidden chats couldn't load",
                  style: TextStyle(color: context.subtext),
                ),
                TextButton(
                  onPressed: () => ref.invalidate(hiddenChatsProvider),
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NoHiddenChats extends StatelessWidget {
  const _NoHiddenChats();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(28, 24, 28, 72),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: colors.secondary.withValues(alpha: 0.2),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.visibility_off_outlined,
                color: colors.primary,
                size: 34,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'No hidden chats',
              style: Theme.of(context).textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              'Touch and hold a chat in your list and choose "Hide chat". '
              'It comes back when a new message arrives.',
              style: TextStyle(color: context.subtext, height: 1.4),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
