import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/chat_repository.dart';
import '../../../shared/widgets/avatar.dart';
import '../../auth/providers/auth_provider.dart';
import '../providers/conversation_provider.dart';
import '../providers/message_marks_provider.dart';
import '../widgets/message_bubble.dart';
import 'chat_screen.dart';

/// A starred message, and the chat it's in.
typedef StarredEntry = ({String chatId, Message message});

/// The user's starred messages, the newest star first: in every chat, or
/// in [chatId] (MOBILE_INTEGRATION §7 "Starred and pinned messages"). The
/// server only says which they are, so each is fetched, a few at a time.
final starredMessagesProvider = FutureProvider.autoDispose
    .family<List<StarredEntry>, String?>(
      (ref, chatId) async {
        ref.watch(appSessionProvider);
        final repository = ref.watch(chatRepositoryProvider);
        final marks = chatId == null
            ? await repository.fetchStarred()
            : [
                for (final id in (await repository.fetchMarks(chatId)).starred)
                  (chatId: chatId, messageId: id),
              ];
        final wanted = marks.reversed.toList();
        final found = List<Message?>.filled(wanted.length, null);
        var next = 0;
        Future<void> fetchNext() async {
          while (next < wanted.length) {
            final i = next++;
            try {
              found[i] = await repository.fetchMessage(
                wanted[i].chatId,
                wanted[i].messageId,
              );
            } on ApiException catch (e) {
              // No longer the user's to see.
              if (e.changesAuthState || e.statusCode != 403) rethrow;
            }
          }
        }

        await Future.wait([for (var i = 0; i < _atOnce; i++) fetchNext()]);
        return [
          for (final (i, message) in found.indexed)
            if (message != null &&
                message.kind != MessageKind.deleted &&
                // The app's own, e.g. starred on an older version.
                message.kind != MessageKind.callKey)
              (chatId: wanted[i].chatId, message: message),
        ];
      },
      // The screen offers to try again.
      retry: (_, _) => null,
    );

/// Messages fetched at the same time for [starredMessagesProvider].
const _atOnce = 4;

/// "Starred messages", as on WhatsApp: each with who sent it where, and
/// when. Tapping one opens its chat there; touching and holding unstars it.
class StarredMessagesScreen extends ConsumerStatefulWidget {
  /// Only this chat's, from its info.
  final String? chatId;

  /// From a chat's info: back to the chat, at the message.
  final ValueChanged<String>? onShowInChat;

  const StarredMessagesScreen({super.key, this.chatId, this.onShowInChat});

  @override
  ConsumerState<StarredMessagesScreen> createState() =>
      _StarredMessagesScreenState();
}

class _StarredMessagesScreenState extends ConsumerState<StarredMessagesScreen> {
  /// Unstarred here: gone from the list at once.
  final _unstarred = <String>{};

  void _open(StarredEntry entry) {
    final showInChat = widget.onShowInChat;
    if (showInChat != null) return showInChat(entry.message.id);
    final chat = ref.read(chatByIdProvider(entry.chatId));
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChatScreen(
          chatId: entry.chatId,
          peer: chat?.user,
          openAt: entry.message.id,
        ),
      ),
    );
  }

  Future<void> _menu(StarredEntry entry) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.chat_outlined),
              title: const Text('Go to message'),
              onTap: () => Navigator.of(context).pop('open'),
            ),
            ListTile(
              leading: const Icon(Icons.star_rounded),
              title: const Text('Unstar'),
              onTap: () => Navigator.of(context).pop('unstar'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (choice == 'open') return _open(entry);
    if (choice == 'unstar') await _unstar(entry);
  }

  Future<void> _unstar(StarredEntry entry) async {
    final id = entry.message.id;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _unstarred.add(id));
    try {
      await setStarredIn(ref, entry.chatId, id, false);
    } on Object catch (e) {
      debugPrint('Unstarring $id failed: $e');
      if (mounted) setState(() => _unstarred.remove(id));
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text("Couldn't unstar it. Try again.")),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final starred = ref.watch(starredMessagesProvider(widget.chatId));
    return Scaffold(
      appBar: AppBar(title: const Text('Starred messages')),
      body: SafeArea(
        top: false,
        child: starred.when(
          data: (all) {
            final shown = [
              for (final entry in all)
                if (!_unstarred.contains(entry.message.id)) entry,
            ];
            if (shown.isEmpty) return const _NoneStarred();
            return ListView.separated(
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: shown.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (_, i) => _StarredRow(
                key: ValueKey('starred-${shown[i].message.id}'),
                entry: shown[i],
                onTap: () => _open(shown[i]),
                onLongPress: () => _menu(shown[i]),
              ),
            );
          },
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    "Couldn't load your starred messages.",
                    textAlign: TextAlign.center,
                  ),
                  TextButton(
                    onPressed: () =>
                        ref.invalidate(starredMessagesProvider(widget.chatId)),
                    child: const Text('Try again'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Kasun ▸ You", "You ▸ Kasun" or "Nimal ▸ Team Ballys", the day it was
/// sent, then the message as the chat shows it.
class _StarredRow extends ConsumerWidget {
  final StarredEntry entry;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  const _StarredRow({
    super.key,
    required this.entry,
    required this.onTap,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final message = entry.message;
    final chat = ref.watch(chatByIdProvider(entry.chatId));
    final me = ref.watch(authProvider.select((a) => a.value?.user));
    final isGroup = (chat?.isGroup ?? false) && !(chat?.isSystem ?? false);
    final chatName = chat?.user.name ?? '';
    User? author;
    if (message.isMe) {
      author = me;
    } else if (isGroup) {
      for (final member in chat?.members ?? const <ChatMember>[]) {
        if (member.user.id == message.senderId) author = member.user;
      }
      author ??= message.senderId == null
          ? null
          : User(
              id: message.senderId!,
              name: message.senderName ?? message.senderId!,
            );
    } else {
      author = chat?.user;
    }
    final from = message.isMe ? 'You' : (author?.name ?? chatName);
    final to = isGroup ? chatName : (message.isMe ? chatName : 'You');

    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 12, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (author != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: Avatar(user: author, size: 28, showOnline: false),
                  ),
                Expanded(
                  child: Text(
                    to.isEmpty ? from : '$from ▸ $to',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  formatDayHeader(message.time),
                  style: TextStyle(color: context.subtext, fontSize: 12),
                ),
              ],
            ),
            const SizedBox(height: 4),
            IgnorePointer(
              child: MessageBubble(
                message: message,
                starred: true,
                myId: me?.id,
                author: author,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NoneStarred extends StatelessWidget {
  const _NoneStarred();

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.star_rounded, size: 64, color: context.subtext),
          const SizedBox(height: 16),
          const Text(
            'No starred messages',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Text(
            'Touch and hold a message, then tap Star to keep it here.',
            textAlign: TextAlign.center,
            style: TextStyle(color: context.subtext, height: 1.4),
          ),
        ],
      ),
    ),
  );
}

/// "Starred messages" in a contact's or group's info, with how many.
class StarredMessagesTile extends ConsumerWidget {
  final String chatId;
  final ValueChanged<String>? onShowInChat;

  const StarredMessagesTile({
    super.key,
    required this.chatId,
    this.onShowInChat,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(messageMarksProvider(chatId)).value?.starred.length;
    return ListTile(
      leading: const Icon(Icons.star_outline_rounded),
      title: const Text('Starred messages'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (count != null)
            Text(
              count == 0 ? 'None' : '$count',
              key: const ValueKey('starred-count'),
              style: TextStyle(color: context.subtext),
            ),
          Icon(Icons.chevron_right_rounded, color: context.subtext),
        ],
      ),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              StarredMessagesScreen(chatId: chatId, onShowInChat: onShowInChat),
        ),
      ),
    );
  }
}
