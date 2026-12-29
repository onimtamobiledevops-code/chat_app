import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/models.dart';
import '../../data/repositories/attachment_repository.dart';
import '../../shared/widgets/avatar.dart';
import '../chats/providers/chats_provider.dart';
import '../conversation/view/chat_screen.dart';
import '../conversation/view/media_preview_screen.dart';
import 'share_sender.dart';
import 'shared_in.dart';

/// "Send to…", as WhatsApp asks when another app shares with it: the
/// user picks chats, sees and captions the photos and videos, and sends.
/// One chat opens with them sending in it; to several, they're sent
/// without opening them, and the chat list says how it went.
class ShareToScreen extends ConsumerStatefulWidget {
  final SharedInBatch batch;

  const ShareToScreen({super.key, required this.batch});

  @override
  ConsumerState<ShareToScreen> createState() => _ShareToScreenState();
}

class _ShareToScreenState extends ConsumerState<ShareToScreen> {
  /// In the order picked, as the bar at the bottom names them.
  final _chosen = <String>[];
  String _query = '';
  bool _preparing = false;

  /// Given to the sender, which lets go of it once sent.
  bool _handedOver = false;
  late final SharedInbox _inbox;

  /// The most photos and videos sent at once, as WhatsApp allows.
  static const _maxMedia = 30;

  SharedInBatch get _batch => widget.batch;

  @override
  void initState() {
    super.initState();
    // Not in dispose, where providers can't be read.
    _inbox = ref.read(sharedInboxProvider);
    final tooBig = _batch.tooBig;
    if (tooBig > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final nothingElse = _batch.files.isEmpty && _batch.text.trim().isEmpty;
        _tell(
          nothingElse
              ? SharedInbox.tooBig.message
              : '${SharedInbox.tooBig.message} $tooBig '
                    "${tooBig == 1 ? "wasn't" : "weren't"} added.",
        );
      });
    }
  }

  @override
  void dispose() {
    if (!_handedOver) unawaited(_inbox.discard(_batch));
    super.dispose();
  }

  void _tell(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  void _toggle(String chatId) => setState(
    () =>
        _chosen.contains(chatId) ? _chosen.remove(chatId) : _chosen.add(chatId),
  );

  Future<void> _send(List<Chat> chats) async {
    if (_preparing || chats.isEmpty) return;
    setState(() => _preparing = true);
    try {
      final media = <PickedAttachment>[];
      final files = <PickedAttachment>[];
      final mimes = Map<PickedAttachment, String>.identity();
      var unreadable = 0;
      for (final file in _batch.files) {
        try {
          final (:picked, :mime) = await _inbox.pick(file);
          mimes[picked] = mime;
          final seen =
              picked.kind == AttachmentKind.image ||
              picked.kind == AttachmentKind.video;
          (seen && media.length < _maxMedia ? media : files).add(picked);
        } on Object catch (e) {
          debugPrint('A shared file was left out: $e');
          unreadable++;
        }
      }
      if (!mounted) return;
      final text = _batch.text.trim();
      if (media.isEmpty && files.isEmpty && text.isEmpty) {
        setState(() => _preparing = false);
        return _tell(
          unreadable > 0
              ? "This can't be sent: it couldn't be read."
              : 'There is nothing to send.',
        );
      }
      var captioned = const <MediaToSend>[];
      if (media.isNotEmpty) {
        final names = [for (final chat in chats) chat.user.name];
        // Not over the preview's Send button.
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        final chosen = await Navigator.of(context).push<List<MediaToSend>>(
          MaterialPageRoute(
            builder: (_) => MediaPreviewScreen(
              items: media,
              maxItems: _maxMedia,
              notice: 'To ${names.join(', ')}',
            ),
          ),
        );
        if (!mounted) return;
        if (chosen == null || chosen.isEmpty) {
          setState(() => _preparing = false);
          return;
        }
        captioned = chosen;
      }
      if (unreadable > 0) {
        _tell(
          '$unreadable ${unreadable == 1 ? "file couldn't" : "files couldn't"} '
          'be read, and ${unreadable == 1 ? "isn't" : "aren't"} sent.',
        );
      }
      final outgoing = ShareOutgoing(
        media: captioned,
        files: files,
        text: text,
        mimes: mimes,
        batch: _batch,
      );
      _handedOver = true;
      final sender = ref.read(shareSenderProvider);
      final navigator = Navigator.of(context);
      if (chats.length == 1) {
        final chat = chats.single;
        unawaited(
          navigator.pushReplacement(
            MaterialPageRoute<void>(
              builder: (_) => ChatScreen(chatId: chat.id, peer: chat.user),
            ),
          ),
        );
        unawaited(sender.sendHere(chat.id, outgoing));
        return;
      }
      final messenger = ScaffoldMessenger.of(context);
      navigator.pop();
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('Sending to ${chats.length} chats…')),
        );
      final failed = await sender.sendTo([
        for (final chat in chats) chat.id,
      ], outgoing);
      final missed = [
        for (final chat in chats)
          if (failed.contains(chat.id)) chat.user.name,
      ];
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              missed.isEmpty
                  ? 'Sent to ${chats.length} chats.'
                  : "Couldn't send to ${missed.join(', ')}.",
            ),
          ),
        );
    } on Object catch (e, trace) {
      debugPrint('Sharing failed: $e\n$trace');
      if (!mounted) return;
      setState(() => _preparing = false);
      _tell('$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final chats = ref.watch(chatsProvider);
    final all = chats.value ?? const <Chat>[];
    final query = _query.toLowerCase();
    final list = [
      for (final chat in all)
        if (chat.canSend &&
            !chat.isBlocked &&
            (chat.user.name.toLowerCase().contains(query) ||
                chat.user.id.contains(query)))
          chat,
    ]..sort((a, b) => b.time.compareTo(a.time));
    final chosen = [
      for (final id in _chosen)
        for (final chat in all)
          if (chat.id == id) chat,
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _chosen.isEmpty ? 'Send to…' : '${_chosen.length} selected',
        ),
      ),
      bottomNavigationBar: chosen.isEmpty
          ? null
          : _SendBar(
              names: [for (final chat in chosen) chat.user.name],
              sending: _preparing,
              onSend: () => _send(chosen),
            ),
      body: Column(
        children: [
          _SharedSummary(batch: _batch),
          const Divider(height: 1),
          Expanded(
            child: chats.isLoading && chats.value == null
                ? const Center(child: CircularProgressIndicator())
                : ListView.builder(
                    padding: const EdgeInsets.only(bottom: 24),
                    itemCount: list.length + 1,
                    itemBuilder: (context, i) {
                      if (i == 0) {
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                          child: TextField(
                            onChanged: (value) =>
                                setState(() => _query = value),
                            decoration: const InputDecoration(
                              hintText: 'Search chats',
                              prefixIcon: Icon(Icons.search_rounded),
                            ),
                          ),
                        );
                      }
                      final chat = list[i - 1];
                      return CheckboxListTile(
                        key: ValueKey('share-to-${chat.id}'),
                        value: _chosen.contains(chat.id),
                        onChanged: _preparing ? null : (_) => _toggle(chat.id),
                        secondary: Avatar(
                          user: chat.user,
                          size: 44,
                          showOnline: false,
                          group: chat.isGroup,
                        ),
                        title: Text(chat.user.name),
                        subtitle: Text(
                          chat.isGroup ? 'Group' : chat.user.id,
                          style: TextStyle(color: context.subtext),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// What's being sent, in a line: "2 photos, 1 video", a file's name, or
/// the words.
class _SharedSummary extends StatelessWidget {
  final SharedInBatch batch;

  const _SharedSummary({required this.batch});

  @override
  Widget build(BuildContext context) {
    final kinds = [
      for (final file in batch.files)
        attachmentKindOf(file.mime ?? mimeTypeOf(file.name)),
    ];
    int count(AttachmentKind kind) => kinds.where((k) => k == kind).length;
    String some(int n, String one) => n == 1 ? '1 $one' : '$n ${one}s';

    final photos = count(AttachmentKind.image);
    final videos = count(AttachmentKind.video);
    final others = kinds.length - photos - videos;
    final text = batch.text.trim();
    final parts = [
      if (photos > 0) some(photos, 'photo'),
      if (videos > 0) some(videos, 'video'),
      if (others == 1 && kinds.length == 1)
        batch.files.single.name
      else if (others > 0)
        some(others, 'file'),
    ];
    final line = parts.isEmpty
        ? text.split('\n').first
        : text.isEmpty
        ? parts.join(', ')
        : '${parts.join(', ')} and a message';
    final icon = switch ((photos, videos, others)) {
      (0, 0, 0) => Icons.notes_rounded,
      (_, 0, 0) => Icons.photo_outlined,
      (0, _, 0) => Icons.videocam_outlined,
      (0, 0, _) => Icons.insert_drive_file_outlined,
      _ => Icons.perm_media_outlined,
    };
    return ListTile(
      key: const ValueKey('shared-summary'),
      leading: Icon(icon, color: context.subtext),
      title: Text(
        line.isEmpty ? 'Something shared' : line,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

/// Who it goes to, and Send: at the bottom, as on WhatsApp.
class _SendBar extends StatelessWidget {
  final List<String> names;
  final bool sending;
  final VoidCallback onSend;

  const _SendBar({
    required this.names,
    required this.sending,
    required this.onSend,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 12, 10),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  names.join(', '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 12),
              FloatingActionButton(
                key: const ValueKey('share-send'),
                tooltip: 'Send',
                elevation: 0,
                onPressed: sending ? null : onSend,
                child: sending
                    ? const SizedBox.square(
                        dimension: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      )
                    : const Icon(Icons.send_rounded),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
