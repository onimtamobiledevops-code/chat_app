import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/models.dart';

enum MessageAction {
  reply,
  copy,
  forward,
  edit,
  info,
  deleteForEveryone,
  deleteForMe,
  retry,
  discard,
}

/// What the user picked: an [action], or an [emoji] to react with.
class MessageActionChoice {
  final MessageAction? action;
  final String? emoji;

  const MessageActionChoice.action(MessageAction this.action) : emoji = null;
  const MessageActionChoice.react(String this.emoji) : action = null;
}

const quickReactions = ['👍', '❤️', '😂', '😮', '😢', '🙏'];

/// What can be done with [message] (MOBILE_INTEGRATION §8): only the sender
/// edits or deletes for everyone; sent messages only.
List<MessageAction> actionsFor(Message message) {
  if (message.kind == MessageKind.system) return const [];
  if (message.status == MessageStatus.failed) {
    return const [MessageAction.retry, MessageAction.discard];
  }
  final sent = message.status != MessageStatus.sending;
  if (!sent) return const [];
  final readable = message.isReadable;
  final deleted = message.kind == MessageKind.deleted;
  return [
    if (readable) MessageAction.reply,
    if (readable && message.text.isNotEmpty) MessageAction.copy,
    if (readable) MessageAction.forward,
    if (readable && message.isMe) MessageAction.edit,
    if (message.isMe && !deleted) MessageAction.info,
    if (message.isMe && !deleted) MessageAction.deleteForEveryone,
    MessageAction.deleteForMe,
  ];
}

/// The long-press sheet: quick reactions on top, then the actions.
Future<MessageActionChoice?> showMessageActions(
  BuildContext context,
  Message message, {
  String? myReaction,
}) {
  final actions = actionsFor(message);
  final canReact =
      message.status != MessageStatus.failed &&
      message.status != MessageStatus.sending &&
      message.kind != MessageKind.deleted &&
      message.kind != MessageKind.system;
  if (actions.isEmpty && !canReact) return Future.value();

  return showModalBottomSheet<MessageActionChoice>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (canReact)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    for (final emoji in quickReactions)
                      InkWell(
                        borderRadius: BorderRadius.circular(24),
                        onTap: () => Navigator.of(
                          context,
                        ).pop(MessageActionChoice.react(emoji)),
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: emoji == myReaction
                                ? Theme.of(
                                    context,
                                  ).colorScheme.primary.withValues(alpha: 0.18)
                                : null,
                          ),
                          child: Text(
                            emoji,
                            style: const TextStyle(fontSize: 26),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            if (canReact && actions.isNotEmpty) const Divider(height: 1),
            for (final action in actions)
              ListTile(
                leading: Icon(
                  _icon(action),
                  color: _destructive(action)
                      ? Theme.of(context).colorScheme.error
                      : context.subtext,
                ),
                title: Text(
                  _label(action),
                  style: _destructive(action)
                      ? TextStyle(color: Theme.of(context).colorScheme.error)
                      : null,
                ),
                onTap: () => Navigator.of(
                  context,
                ).pop(MessageActionChoice.action(action)),
              ),
          ],
        ),
      ),
    ),
  );
}

bool _destructive(MessageAction action) =>
    action == MessageAction.deleteForEveryone ||
    action == MessageAction.deleteForMe ||
    action == MessageAction.discard;

IconData _icon(MessageAction action) => switch (action) {
  MessageAction.reply => Icons.reply_rounded,
  MessageAction.copy => Icons.copy_rounded,
  MessageAction.forward => Icons.shortcut_rounded,
  MessageAction.edit => Icons.edit_outlined,
  MessageAction.info => Icons.info_outline_rounded,
  MessageAction.deleteForEveryone => Icons.delete_sweep_outlined,
  MessageAction.deleteForMe => Icons.delete_outline_rounded,
  MessageAction.retry => Icons.refresh_rounded,
  MessageAction.discard => Icons.delete_outline_rounded,
};

String _label(MessageAction action) => switch (action) {
  MessageAction.reply => 'Reply',
  MessageAction.copy => 'Copy',
  MessageAction.forward => 'Forward',
  MessageAction.edit => 'Edit',
  MessageAction.info => 'Info',
  MessageAction.deleteForEveryone => 'Delete for everyone',
  MessageAction.deleteForMe => 'Delete for me',
  MessageAction.retry => 'Send again',
  MessageAction.discard => 'Delete',
};
