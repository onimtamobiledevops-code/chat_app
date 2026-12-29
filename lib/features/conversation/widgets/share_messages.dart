import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/media/sharer.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/attachment_repository.dart';
import '../../auth/providers/auth_provider.dart';
import 'message_actions.dart';

/// Whether [message] can go to another app with the phone's share sheet,
/// as with WhatsApp's "Share": its photo, video, document or voice
/// message, or its words. Not view once, which can't be copied
/// (MOBILE_INTEGRATION §8), nor a deleted, locked or unsent one.
bool canShare(Message message) =>
    actionsFor(message).contains(MessageAction.share);

/// Shares [messages] with another app, all at once: their files, downloaded
/// first if they aren't on the phone yet, and the words of those that are
/// only words. A caption stays behind, as on WhatsApp. Says what went
/// wrong, if anything.
Future<void> shareMessages(
  BuildContext context,
  WidgetRef ref,
  List<Message> messages,
) async {
  final shared = messages.where(canShare).toList();
  if (shared.isEmpty) return;
  final messenger = ScaffoldMessenger.of(context);
  final files = ref.read(attachmentRepositoryProvider);
  final sharer = ref.read(sharerProvider);
  final auth = ref.read(authProvider.notifier);
  void tell(String text) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
  // Where an iPad's share sheet points from: what was tapped.
  final box = context.findRenderObject();
  final origin = box is RenderBox && box.hasSize
      ? box.localToGlobal(Offset.zero) & box.size
      : null;

  try {
    final attached = [
      for (final message in shared)
        if (message.attachment != null) message,
    ];
    var downloading = false;
    for (final message in attached) {
      if (message.attachment!.localPath == null &&
          await files.existing(message.id) == null) {
        downloading = true;
        break;
      }
    }
    if (downloading) tell('Getting it ready to share…');
    final ready = <SharedFile>[
      for (final message in attached)
        (
          path: (await files.open(message.id, message.attachment!)).path,
          mime: message.attachment!.mime,
        ),
    ];
    if (downloading) messenger.hideCurrentSnackBar();
    final words = [
      for (final message in shared)
        if (message.attachment == null) message.text,
    ];
    // The share sheet takes the app to the background: no PIN after it.
    await auth.keepUnlockedWhileAway(
      () => sharer.shareAll(
        ready,
        text: words.isEmpty ? null : words.join('\n\n'),
        origin: origin,
      ),
    );
  } on Object catch (e) {
    debugPrint('Sharing failed: $e');
    tell("Couldn't share it. Please try again.");
  }
}
