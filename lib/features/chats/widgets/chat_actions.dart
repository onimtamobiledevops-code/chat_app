import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/models.dart';
import '../../conversation/providers/conversation_provider.dart';
import '../../groups/providers/groups_provider.dart';
import '../providers/chats_provider.dart';

/// Asks, then deletes the user's copy of a one-to-one chat or the ChatWBee
/// chat (MOBILE_INTEGRATION §7 "Deleting a chat"). Whether it was deleted.
Future<bool> deleteChatAsked(
  BuildContext context,
  WidgetRef ref,
  Chat chat,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final name = chat.user.name;
  final yes = await confirmDanger(
    context,
    title: 'Delete this chat?',
    message: chat.isSystem
        ? 'Its messages will be removed from this phone and your other '
              'devices.'
        : 'Its messages will be removed from this phone and your other '
              'devices. $name will still have them.',
    action: 'Delete chat',
  );
  if (!yes) return false;
  // What this phone has shown of it goes too.
  final shown = ref.exists(conversationProvider(chat.id))
      ? ref.read(conversationProvider(chat.id)).value?.messages ?? const []
      : const <Message>[];
  try {
    await ref
        .read(chatsProvider.notifier)
        .deleteChat(
          chat.id,
          messageIds: {
            for (final message in shown) message.id,
            ?chat.lastMessage?.id,
            ?chat.lastReaction?.message?.id,
          },
        );
    return true;
  } catch (e) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('$e')));
    return false;
  }
}

/// Asks, then leaves a group: a group's chat can't be deleted. Whether the
/// user left.
Future<bool> exitGroupAsked(
  BuildContext context,
  WidgetRef ref,
  Chat chat,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final yes = await confirmDanger(
    context,
    title: 'Exit "${chat.user.name}"?',
    message: "You won't get messages from this group any more.",
    action: 'Exit group',
  );
  if (!yes) return false;
  try {
    await ref.read(groupActionsProvider).leave(chat.id);
    return true;
  } catch (e) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('$e')));
    return false;
  }
}

/// Asks before something that can't simply be undone, with [action] in red.
Future<bool> confirmDanger(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;
