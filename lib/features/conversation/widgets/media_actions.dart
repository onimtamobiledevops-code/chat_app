import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/media/sharer.dart';
import '../../../core/utils/links.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/attachment_repository.dart';
import '../../auth/providers/auth_provider.dart';
import '../../status/view/status_screen.dart' show postPhotoAsStatus;
import '../view/forward_screen.dart';
import 'message_actions.dart';

/// What WhatsApp offers for a photo, video, document, voice message or
/// link in a chat's media, or for a photo being looked at.
enum MediaAction {
  forward('Forward', Icons.shortcut_rounded),
  share('Share', Icons.share_outlined),
  status('Add to status', Icons.add_circle_outline_rounded),
  showInChat('Show in chat', Icons.chat_outlined);

  const MediaAction(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// What can be done with [message]: forwarded, as in the chat; its file or
/// link shared with another app; a photo added to the user's status; and
/// shown where it is in the chat, if [canShowInChat].
List<MediaAction> mediaActionsFor(
  Message message, {
  required bool canShowInChat,
}) {
  final attachment = message.attachment;
  return [
    if (actionsFor(message).contains(MessageAction.forward))
      MediaAction.forward,
    if (attachment != null
        ? attachment.canOpen
        : findLinks(message.text).isNotEmpty)
      MediaAction.share,
    // Statuses are words or photos.
    if (attachment != null &&
        attachment.kind == AttachmentKind.image &&
        attachment.canOpen)
      MediaAction.status,
    if (canShowInChat) MediaAction.showInChat,
  ];
}

/// Asks what to do with [message], from the chat [chatId], and does it.
Future<void> showMediaActions(
  BuildContext context,
  WidgetRef ref, {
  required String chatId,
  required Message message,
  ValueChanged<String>? onShowInChat,
}) async {
  final actions = mediaActionsFor(message, canShowInChat: onShowInChat != null);
  if (actions.isEmpty) return;
  final chosen = await showModalBottomSheet<MediaAction>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final action in actions)
            ListTile(
              leading: Icon(action.icon),
              title: Text(action.label),
              onTap: () => Navigator.of(context).pop(action),
            ),
        ],
      ),
    ),
  );
  if (chosen == null || !context.mounted) return;
  await runMediaAction(
    context,
    ref,
    chosen,
    chatId: chatId,
    message: message,
    onShowInChat: onShowInChat,
  );
}

/// Does [action] with [message], from the chat [chatId]. Says what went
/// wrong, if anything.
Future<void> runMediaAction(
  BuildContext context,
  WidgetRef ref,
  MediaAction action, {
  required String chatId,
  required Message message,
  ValueChanged<String>? onShowInChat,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final files = ref.read(attachmentRepositoryProvider);
  final sharer = ref.read(sharerProvider);
  final auth = ref.read(authProvider.notifier);
  void tell(String text) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
  // Where an iPad's share sheet points from: what was tapped, or the
  // screen.
  final box = context.findRenderObject();
  final origin = box is RenderBox && box.hasSize
      ? box.localToGlobal(Offset.zero) & box.size
      : null;

  try {
    switch (action) {
      case MediaAction.forward:
        final failed = await Navigator.of(context).push<List<String>>(
          MaterialPageRoute(
            builder: (_) =>
                ForwardScreen(fromChatId: chatId, messages: [message]),
          ),
        );
        if (failed == null) return;
        tell(
          failed.isEmpty
              ? 'Forwarded'
              : "Couldn't forward to ${failed.join(', ')}",
        );
      case MediaAction.share:
        final attachment = message.attachment;
        if (attachment == null) {
          final url = findLinks(message.text).first.uri;
          // The share sheet takes the app to the background: no PIN
          // after it.
          await auth.keepUnlockedWhileAway(
            () => sharer.shareText('$url', origin: origin),
          );
        } else {
          final file = await files.open(message.id, attachment);
          await auth.keepUnlockedWhileAway(
            () => sharer.shareFile(
              file.path,
              mime: attachment.mime,
              origin: origin,
            ),
          );
        }
      case MediaAction.status:
        final attachment = message.attachment!;
        final bytes = await files.read(message.id, attachment);
        if (!context.mounted) return;
        await postPhotoAsStatus(
          context,
          ref,
          bytes,
          name: attachment.fileName ?? 'photo.jpg',
        );
      case MediaAction.showInChat:
        onShowInChat?.call(message.id);
    }
  } on Object catch (e) {
    tell('$e');
  }
}
