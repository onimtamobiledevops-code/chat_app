import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/ids.dart';
import '../../core/utils/links.dart';
import '../../data/models/models.dart';
import '../../data/repositories/attachment_repository.dart';
import '../../data/repositories/chat_repository.dart';
import '../../data/repositories/e2ee_repository.dart';
import '../auth/providers/auth_provider.dart';
import '../chats/providers/chats_provider.dart';
import '../conversation/providers/conversation_provider.dart';
import '../conversation/view/media_preview_screen.dart';
import '../links/page_previews.dart';
import 'shared_in.dart';

/// What the user chose to send of another app's share: photos and videos
/// with their captions (as one album, if several), other files, and words.
class ShareOutgoing {
  final List<MediaToSend> media;
  final List<PickedAttachment> files;
  final String text;

  /// Each file's type, as the other app said.
  final Map<PickedAttachment, String> mimes;

  /// The share, to let go of once sent.
  final SharedInBatch batch;

  const ShareOutgoing({
    this.media = const [],
    this.files = const [],
    this.text = '',
    this.mimes = const {},
    required this.batch,
  });

  MessageAttachment attachmentOf(PickedAttachment picked, String path) =>
      MessageAttachment(
        kind: picked.kind,
        fileName: picked.name,
        mime: mimes[picked] ?? mimeTypeOf(picked.name),
        size: picked.size,
        width: picked.width,
        height: picked.height,
        durationSeconds: picked.seconds,
        thumbnail: picked.thumbnail == null
            ? null
            : base64Encode(picked.thumbnail!),
        pages: picked.pages,
        localPath: path,
      );

  /// The words, in as many messages as they need.
  List<String> get textParts {
    final words = text.trim();
    if (words.isEmpty) return const [];
    if (Message.fits(words)) return [words];
    final parts = <String>[];
    final part = StringBuffer();
    var bytes = 0;
    for (final rune in words.runes) {
      final char = String.fromCharCode(rune);
      final size = utf8.encode(char).length;
      if (bytes + size > Message.maxTextBytes) {
        parts.add('$part');
        part.clear();
        bytes = 0;
      }
      part.write(char);
      bytes += size;
    }
    if (part.isNotEmpty) parts.add('$part');
    return parts;
  }
}

/// Sends what another app shared to the chats the user picked
/// (ShareToScreen), as WhatsApp does: photos, then files, then words, with
/// a preview of a link in them made on this phone.
class ShareSender {
  ShareSender(this._ref);

  final Ref _ref;

  /// To the one chat opened for it, through its conversation, as if picked
  /// there: they show as sending at once, and one that fails can be tried
  /// again from its bubble.
  Future<void> sendHere(String chatId, ShareOutgoing what) async {
    final link = _linkFor(what.text);
    // Open while it sends, even if the user leaves the chat.
    final open = _ref.listen(conversationProvider(chatId), (_, _) {});
    try {
      await _ref.read(conversationProvider(chatId).future);
      final conversation = _ref.read(conversationProvider(chatId).notifier);
      final files = _ref.read(attachmentRepositoryProvider);
      Future<OutgoingAttachment> keep(
        PickedAttachment picked,
        String caption,
      ) async {
        final messageId = newUuid();
        final path = await files.keep(
          messageId,
          picked.name,
          await picked.read(),
        );
        return (
          messageId: messageId,
          attachment: what.attachmentOf(picked, path),
          caption: caption.trim(),
        );
      }

      Future<void> step(Future<void> Function() send) async {
        try {
          await send();
        } on Object catch (e) {
          // Its bubble says so, to try again.
          debugPrint('Sending what was shared to $chatId failed: $e');
        }
      }

      if (what.media.isNotEmpty) {
        final media = [
          for (final item in what.media) await keep(item.media, item.caption),
        ];
        await step(() => conversation.sendAttachments(media));
      }
      for (final file in what.files) {
        final kept = await keep(file, '');
        await step(
          () => conversation.sendAttachment(
            messageId: kept.messageId,
            attachment: kept.attachment,
          ),
        );
      }
      final parts = what.textParts;
      for (final (i, part) in parts.indexed) {
        final preview = i == 0 ? await link : null;
        await step(() => conversation.send(part, link: preview));
      }
    } on Object catch (e) {
      debugPrint('What was shared could not be sent to $chatId: $e');
    } finally {
      open.close();
      await _ref.read(sharedInboxProvider).discard(what.batch);
    }
  }

  /// To several chats, without opening them: their messages aren't marked
  /// read, as they would be if each were opened. Returns those it couldn't
  /// be sent to.
  Future<List<String>> sendTo(List<String> chatIds, ShareOutgoing what) async {
    final failed = <String>[];
    try {
      final link = await _linkFor(what.text);
      for (final chatId in chatIds) {
        try {
          await _sendWithoutOpening(chatId, what, link);
        } on Object catch (e) {
          debugPrint('What was shared could not be sent to $chatId: $e');
          failed.add(chatId);
        }
      }
    } finally {
      await _ref.read(sharedInboxProvider).discard(what.batch);
      if (_ref.mounted) _ref.read(chatsProvider.notifier).refresh();
    }
    return failed;
  }

  Future<void> _sendWithoutOpening(
    String chatId,
    ShareOutgoing what,
    MessageLink? link,
  ) async {
    final repository = _ref.read(chatRepositoryProvider);
    final files = _ref.read(attachmentRepositoryProvider);
    final me = _ref.read(authProvider).value?.user.id;
    final timer = _ref.read(chatByIdProvider(chatId))?.disappearingSeconds ?? 0;
    // As ConversationNotifier sends them.
    Message outgoing({
      String text = '',
      String? albumId,
      MessageLink? preview,
    }) => Message(
      id: newUuid(),
      text: text,
      time: DateTime.now(),
      isMe: true,
      status: MessageStatus.sending,
      senderId: me,
      albumId: albumId,
      link: preview,
      expiresAt: timer > 0 ? clock.now().add(Duration(seconds: timer)) : null,
    );

    Future<void> post(Message message) async {
      var ready = message;
      final attachment = message.attachment;
      if (attachment != null) {
        ready = ready.copyWith(
          attachment: await repository.upload(chatId, attachment),
        );
      }
      final sent = await repository.send(chatId, ready);
      if (_ref.mounted) {
        _ref.read(chatsProvider.notifier).showLastMessage(chatId, sent);
      }
    }

    Future<void> postFile(
      PickedAttachment picked, {
      String caption = '',
      String? albumId,
    }) async {
      final message = outgoing(text: caption.trim(), albumId: albumId);
      final path = await files.keep(
        message.id,
        picked.name,
        await picked.read(),
      );
      await post(message.copyWith(attachment: what.attachmentOf(picked, path)));
    }

    final albumId = what.media.length > 1 ? newUuid() : null;
    for (final item in what.media) {
      await postFile(item.media, caption: item.caption, albumId: albumId);
    }
    for (final file in what.files) {
      await postFile(file);
    }
    for (final (i, part) in what.textParts.indexed) {
      var preview = i == 0 ? link : null;
      if (preview != null && !preview.isFirstIn(part)) preview = null;
      await post(
        outgoing(
          text: part,
          preview: preview?.fitting(
            utf8.encode(part).length,
            E2eeRepository.maxPayloadBytes - 8000,
          ),
        ),
      );
    }
  }

  /// The preview of the first link in [text], made on this phone as when
  /// one is typed (PagePreviews); `null` if there's none, or it can't be had.
  Future<MessageLink?> _linkFor(String text) async {
    final url = findLinks(text).firstOrNull?.uri;
    if (url == null) return null;
    try {
      return await _ref.read(pagePreviewsProvider).of(url);
    } on Object catch (e) {
      debugPrint('No preview of $url: $e');
      return null;
    }
  }
}

final shareSenderProvider = Provider<ShareSender>(ShareSender.new);
