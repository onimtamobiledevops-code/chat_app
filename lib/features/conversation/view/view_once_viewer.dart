import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/screen_security.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/attachment_repository.dart';
import '../../../data/repositories/chat_repository.dart';
import '../widgets/formatted_text.dart';
import '../widgets/view_once.dart';
import '../widgets/voice_note_view.dart';
import 'video_player_screen.dart';

/// Someone's view once message, opened: full screen, this one time
/// (MOBILE_INTEGRATION §8 "View once"). Nothing is kept: a photo is only
/// in memory, a video or voice message in a temporary file deleted when
/// this closes. There's nothing to save, forward or copy. The screen is
/// secured, so screenshots show it black; on iPhone it's also hidden
/// while being recorded.
class ViewOnceViewer extends ConsumerStatefulWidget {
  final Message message;
  final ViewOnceContent content;

  /// Who sent it.
  final String? senderName;

  const ViewOnceViewer({
    super.key,
    required this.message,
    required this.content,
    this.senderName,
  });

  @override
  ConsumerState<ViewOnceViewer> createState() => _ViewOnceViewerState();
}

class _ViewOnceViewerState extends ConsumerState<ViewOnceViewer> {
  late final ScreenSecurity _security = ref.read(screenSecurityProvider);
  late final AttachmentRepository _files = ref.read(
    attachmentRepositoryProvider,
  );
  StreamSubscription<bool>? _recording;
  bool _captured = false;

  /// A video or voice message, written for its player.
  Future<File>? _file;

  AttachmentKind? get _kind => widget.content.attachment?.kind;

  @override
  void initState() {
    super.initState();
    unawaited(_security.secure(true));
    _recording = _security.captured().listen((captured) {
      if (mounted) setState(() => _captured = captured);
    });
    final attachment = widget.content.attachment;
    final bytes = widget.content.bytes;
    if (attachment != null &&
        bytes != null &&
        attachment.kind != AttachmentKind.image) {
      _file = _files.holdBriefly(widget.message.id, attachment, bytes);
    }
  }

  @override
  void dispose() {
    unawaited(_recording?.cancel());
    unawaited(_security.secure(false));
    if (_file != null) {
      // After the player lets go of it.
      unawaited(
        _file!
            .then((_) => _files.dropBrief(widget.message.id))
            .catchError((Object e) => debugPrint('View once file stayed: $e')),
      );
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final viewOnce = widget.message.viewOnce ?? const ViewOnce();
    final caption = widget.content.attachment == null
        ? ''
        : widget.content.text.trim();
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        leading: IconButton(
          tooltip: 'Close',
          icon: const Icon(Icons.close_rounded),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        titleSpacing: 0,
        title: Row(
          children: [
            const ViewOnceMark(size: 20, color: Colors.white),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.senderName ?? 'View once',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 17),
                  ),
                  Text(
                    'View once ${viewOnce.label.toLowerCase()}',
                    style: const TextStyle(fontSize: 12, color: Colors.white70),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      body: SafeArea(
        top: false,
        child: _captured
            ? const _Hidden()
            : Column(
                children: [
                  Expanded(child: _content()),
                  if (caption.isNotEmpty)
                    Container(
                      width: double.infinity,
                      color: Colors.black54,
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                      child: formattedText(
                        caption,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          height: 1.3,
                        ),
                      ),
                    ),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: Text(
                      "Once you close this, it can't be opened again.",
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _content() {
    final content = widget.content;
    final bytes = content.bytes;
    final attachment = content.attachment;
    switch (_kind) {
      case AttachmentKind.image when bytes != null:
        return InteractiveViewer(
          maxScale: 5,
          child: Center(
            child: Image.memory(
              bytes,
              key: const ValueKey('view-once-photo'),
              fit: BoxFit.contain,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) =>
                  const _Problem("This photo can't be shown."),
            ),
          ),
        );
      case AttachmentKind.video:
        return FutureBuilder<File>(
          future: _file,
          builder: (context, snapshot) => switch (snapshot) {
            AsyncSnapshot(:final data?) => Center(
              child: VideoPlayerView(file: data, autoPlay: true),
            ),
            AsyncSnapshot(hasError: true) => const _Problem(
              "This video can't be played.",
            ),
            _ => const Center(
              child: CircularProgressIndicator(color: Colors.white),
            ),
          },
        );
      case AttachmentKind.voice || AttachmentKind.audio
          when attachment != null && _file != null:
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Container(
              constraints: const BoxConstraints(maxWidth: 420),
              padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: VoiceNoteView(
                      file: _file!,
                      attachment: attachment,
                      messageId: widget.message.id,
                      isMe: true,
                      color: Colors.white,
                      metaColor: Colors.white70,
                      onRetry: () {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      case null:
        return Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: formattedText(
              content.text,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 22,
                height: 1.4,
              ),
            ),
          ),
        );
      default:
        return const _Problem("This can't be shown.");
    }
  }
}

/// While the screen is recorded or shared (iPhone).
class _Hidden extends StatelessWidget {
  const _Hidden();

  @override
  Widget build(BuildContext context) => const Center(
    key: ValueKey('view-once-hidden'),
    child: Padding(
      padding: EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.visibility_off_rounded, color: Colors.white70, size: 56),
          SizedBox(height: 16),
          Text(
            'Hidden while your screen is being recorded or shared.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white, fontSize: 16),
          ),
        ],
      ),
    ),
  );
}

class _Problem extends StatelessWidget {
  final String text;

  const _Problem(this.text);

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: const TextStyle(color: Colors.white70, fontSize: 15),
      ),
    ),
  );
}
