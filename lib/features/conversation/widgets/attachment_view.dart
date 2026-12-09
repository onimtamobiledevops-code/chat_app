import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/media/media_info.dart';
import '../../../core/media/pdf_preview.dart';
import '../../../core/utils/format.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/attachment_repository.dart';
import '../view/video_player_screen.dart';
import 'open_in_app.dart';
import 'save_to_gallery.dart';
import 'voice_note_view.dart';

/// A sharp first frame of a video on this device, for its bubble.
final _posterProvider = FutureProvider.autoDispose.family<Uint8List?, String>(
  (ref, path) => VideoFrames.first(path),
);

/// The first page and length of a PDF on this device, for a bubble whose
/// payload didn't say.
final _pdfProvider = FutureProvider.autoDispose.family<PdfDetails, String>(
  (ref, path) => PdfPreviews.ofFile(path),
);

/// The file of a message: a photo, a video, a voice note, or a card for
/// other files that opens in another app. Encrypted files are downloaded
/// and decrypted on demand (MOBILE_INTEGRATION §9); photos and voice notes
/// straight away.
class AttachmentView extends ConsumerStatefulWidget {
  final Message message;
  final Color textColor;
  final Color metaColor;

  /// Voice notes: who recorded it, for their photo.
  final User? author;

  /// Voice notes: the message's time and ticks, shown inside the player.
  final Widget? footer;

  /// Photos: opens the chat's photos at this one. Without it, a tap shows
  /// this photo alone.
  final VoidCallback? onOpenPhoto;

  /// A photo or video in an album: fills its square instead of keeping
  /// its own shape.
  final bool tile;

  const AttachmentView({
    super.key,
    required this.message,
    required this.textColor,
    required this.metaColor,
    this.author,
    this.footer,
    this.onOpenPhoto,
    this.tile = false,
  });

  @override
  ConsumerState<AttachmentView> createState() => _AttachmentViewState();
}

class _AttachmentViewState extends ConsumerState<AttachmentView> {
  Future<File>? _file;

  /// A video, or a PDF to draw, already on this device: sent from here,
  /// or downloaded.
  File? _kept;

  /// The video's or PDF's thumbnail from the payload, decoded once.
  Uint8List? _thumbnail;

  MessageAttachment get _attachment => widget.message.attachment!;

  bool get _loadsAtOnce =>
      _attachment.kind == AttachmentKind.image ||
      _attachment.kind == AttachmentKind.voice;

  bool get _isVideo => _attachment.kind == AttachmentKind.video;

  bool get _isPdf =>
      _attachment.kind == AttachmentKind.file &&
      PdfPreviews.isPdf(_attachment.fileName, mime: _attachment.mime);

  /// A PDF whose payload has no picture of it: drawn here once it's on
  /// this device.
  bool get _drawsPdf => _isPdf && _attachment.thumbnail == null;

  @override
  void initState() {
    super.initState();
    _thumbnail = _decode(_attachment.thumbnail);
    if (_loadsAtOnce) _load();
    if (_isVideo || _drawsPdf) _findKept();
  }

  @override
  void didUpdateWidget(AttachmentView old) {
    super.didUpdateWidget(old);
    final thumbnail = _attachment.thumbnail;
    if (old.message.attachment?.thumbnail != thumbnail) {
      _thumbnail = _decode(thumbnail);
    }
    // Sent: the server's copy replaces the local one, same file.
    if (old.message.id != widget.message.id) {
      _file = null;
      _kept = null;
      if (_loadsAtOnce) _load();
      if (_isVideo || _drawsPdf) _findKept();
    }
  }

  static Uint8List? _decode(String? thumbnail) {
    if (thumbnail == null) return null;
    try {
      return base64Decode(thumbnail);
    } on FormatException {
      return null;
    }
  }

  Future<void> _findKept() async {
    try {
      final local = _attachment.localPath;
      final kept = local != null && await File(local).exists()
          ? File(local)
          : await ref
                .read(attachmentRepositoryProvider)
                .existing(widget.message.id);
      if (mounted && kept != null) setState(() => _kept = kept);
    } on Object catch (e) {
      debugPrint('Could not look for the file: $e');
    }
  }

  Future<File> _load() => _file ??= ref
      .read(attachmentRepositoryProvider)
      .open(widget.message.id, _attachment);

  void _retry() {
    setState(() => _file = null);
    _load();
  }

  Future<void> _openExternally() async {
    final loading = _load();
    setState(() {});
    try {
      final file = await loading;
      if (_drawsPdf && mounted) setState(() => _kept = file);
      final problem = await openInAnotherApp(ref, file, mime: _attachment.mime);
      if (problem != null && mounted) _tell(problem);
    } catch (e) {
      if (mounted) {
        setState(() => _file = null);
        _tell(e.toString());
      }
    }
  }

  /// Downloads the video if needed, then plays it inside the app.
  Future<void> _playVideo() async {
    final loading = _load();
    setState(() {});
    try {
      final file = await loading;
      if (!mounted) return;
      setState(() => _kept = file);
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => VideoPlayerScreen(
            file: file,
            title: _from,
            mime: _attachment.mime,
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _file = null);
        _tell(e.toString());
      }
    }
  }

  String? get _from => widget.message.isMe ? 'You' : widget.message.senderName;

  void _tell(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  @override
  Widget build(BuildContext context) {
    final attachment = _attachment;
    if (!attachment.canOpen) {
      return _FileCard(
        icon: Icons.lock_outline_rounded,
        title: '${attachment.kind.emoji} ${attachment.kind.label}',
        subtitle: "Can't be opened on this device",
        color: widget.textColor,
        metaColor: widget.metaColor,
      );
    }
    return switch (attachment.kind) {
      AttachmentKind.image => _image(),
      AttachmentKind.video => _video(),
      AttachmentKind.voice => VoiceNoteView(
        file: _load(),
        attachment: attachment,
        messageId: widget.message.id,
        isMe: widget.message.isMe,
        author: widget.author,
        footer: widget.footer,
        color: widget.textColor,
        metaColor: widget.metaColor,
        onRetry: _retry,
      ),
      AttachmentKind.file => _document(),
      _ => _fileCard(),
    };
  }

  /// A photo or video as big as a bubble allows, in its own shape; or, in
  /// an album, filling its square.
  Widget _frame(Widget child) => widget.tile
      ? ClipRRect(borderRadius: BorderRadius.circular(6), child: child)
      : ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 260, maxHeight: 340),
          child: AspectRatio(
            aspectRatio: _attachment.aspectRatio,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: child,
            ),
          ),
        );

  Widget _image() => _frame(
    FutureBuilder<File>(
      future: _file,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _Placeholder(
            child: TextButton.icon(
              onPressed: _retry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Retry'),
            ),
          );
        }
        final file = snapshot.data;
        if (file == null) {
          return const _Placeholder(
            child: SizedBox.square(
              dimension: 28,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
          );
        }
        return GestureDetector(
          onTap:
              widget.onOpenPhoto ??
              () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ImageViewer(file: file, title: _from),
                ),
              ),
          child: Image.file(
            file,
            fit: BoxFit.cover,
            cacheWidth: widget.tile ? 400 : 720,
            errorBuilder: (_, _, _) => const _Placeholder(
              child: Icon(Icons.broken_image_outlined, size: 36),
            ),
          ),
        );
      },
    ),
  );

  /// As on WhatsApp: the first frame with the video's length, and a play
  /// button, or a download button with its size until it's downloaded.
  Widget _video() {
    final attachment = _attachment;
    final kept = _kept;
    final picture =
        (kept == null ? null : ref.watch(_posterProvider(kept.path)).value) ??
        _thumbnail;
    return _frame(
      FutureBuilder<File>(
        future: _file,
        builder: (context, snapshot) {
          final loading =
              _file != null && snapshot.connectionState != ConnectionState.done;
          final size = attachment.size;
          return GestureDetector(
            onTap: loading ? null : _playVideo,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (picture != null)
                  Image.memory(
                    picture,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => const _VideoBackdrop(),
                  )
                else
                  const _VideoBackdrop(),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: _VideoLength(seconds: attachment.durationSeconds),
                ),
                Center(
                  child: loading
                      ? const _Disc(
                          child: Padding(
                            padding: EdgeInsets.all(14),
                            child: CircularProgressIndicator(
                              strokeWidth: 2.5,
                              color: Colors.white,
                            ),
                          ),
                        )
                      : kept != null || snapshot.hasData
                      ? const _Disc(
                          child: Icon(
                            Icons.play_arrow_rounded,
                            color: Colors.white,
                            size: 36,
                          ),
                        )
                      : _DownloadPill(
                          label: size == null ? null : formatBytes(size),
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// As on WhatsApp: the top of a PDF's first page, over the file's name,
  /// pages, size and type.
  Widget _document() {
    final attachment = _attachment;
    final kept = _kept;
    final drawn = kept == null || !_drawsPdf
        ? null
        : ref.watch(_pdfProvider(kept.path)).value;
    return FutureBuilder<File>(
      future: _file,
      builder: (context, snapshot) {
        final loading =
            _file != null && snapshot.connectionState != ConnectionState.done;
        return _DocumentCard(
          picture: _thumbnail ?? drawn?.thumbnail,
          name: attachment.fileName ?? attachment.kind.label,
          details: _documentDetails(
            attachment,
            pages: attachment.pages ?? drawn?.pages,
          ),
          isPdf: _isPdf,
          color: widget.textColor,
          metaColor: widget.metaColor,
          loading: loading,
          onTap: loading ? null : _openExternally,
        );
      },
    );
  }

  /// E.g. "3 pages • 556 KB • PDF", as WhatsApp writes it.
  static String _documentDetails(MessageAttachment attachment, {int? pages}) {
    final size = attachment.size;
    final name = attachment.fileName ?? '';
    final dot = name.lastIndexOf('.');
    final type = dot > 0 && name.length - dot <= 6
        ? name.substring(dot + 1).toUpperCase()
        : '';
    return [
      if (pages != null && pages > 0) '$pages ${pages == 1 ? 'page' : 'pages'}',
      if (size != null) formatBytes(size),
      if (type.isNotEmpty) type,
    ].join(' • ');
  }

  Widget _fileCard() {
    final attachment = _attachment;
    final size = attachment.size;
    final name = attachment.fileName ?? attachment.kind.label;
    return FutureBuilder<File>(
      future: _file,
      builder: (context, snapshot) {
        final loading =
            _file != null && snapshot.connectionState != ConnectionState.done;
        return _FileCard(
          icon: switch (attachment.kind) {
            AttachmentKind.audio => Icons.audiotrack_rounded,
            _ => Icons.insert_drive_file_outlined,
          },
          title: name,
          subtitle: [
            if (size != null) formatBytes(size),
            if (attachment.durationSeconds != null)
              formatDuration(Duration(seconds: attachment.durationSeconds!)),
            loading ? 'Opening…' : 'Tap to open',
          ].join(' · '),
          color: widget.textColor,
          metaColor: widget.metaColor,
          loading: loading,
          onTap: loading ? null : _openExternally,
        );
      },
    );
  }
}

class _Placeholder extends StatelessWidget {
  final Widget child;

  const _Placeholder({required this.child});

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.black.withValues(alpha: 0.08),
    child: Center(child: child),
  );
}

class _VideoBackdrop extends StatelessWidget {
  const _VideoBackdrop();

  @override
  Widget build(BuildContext context) =>
      const ColoredBox(color: Color(0xFF1F2C34));
}

/// The camera icon and length along the bottom of a video.
class _VideoLength extends StatelessWidget {
  final int? seconds;

  const _VideoLength({required this.seconds});

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.transparent, Colors.black54],
      ),
    ),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(8, 16, 8, 6),
      child: Row(
        children: [
          const Icon(Icons.videocam_rounded, color: Colors.white, size: 18),
          if (seconds != null) ...[
            const SizedBox(width: 4),
            Text(
              formatDuration(Duration(seconds: seconds!)),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ],
      ),
    ),
  );
}

class _Disc extends StatelessWidget {
  final Widget child;

  const _Disc({required this.child});

  @override
  Widget build(BuildContext context) => Container(
    width: 54,
    height: 54,
    decoration: const BoxDecoration(
      color: Colors.black45,
      shape: BoxShape.circle,
    ),
    child: Center(child: child),
  );
}

/// Download arrow and the file's size, until the video is downloaded.
class _DownloadPill extends StatelessWidget {
  final String? label;

  const _DownloadPill({this.label});

  @override
  Widget build(BuildContext context) {
    final label = this.label;
    if (label == null) {
      return const _Disc(
        child: Icon(Icons.download_rounded, color: Colors.white, size: 30),
      );
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 14, 8),
      decoration: BoxDecoration(
        color: Colors.black45,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.download_rounded, color: Colors.white, size: 22),
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _FileCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;
  final Color metaColor;
  final bool loading;
  final VoidCallback? onTap;

  const _FileCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
    required this.metaColor,
    this.loading = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(12),
    child: Container(
      constraints: const BoxConstraints(minWidth: 200, maxWidth: 260),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: 36,
            child: loading
                ? Padding(
                    padding: const EdgeInsets.all(8),
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: color,
                    ),
                  )
                : Icon(icon, color: color, size: 32),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: color, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(color: metaColor, fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// A document as WhatsApp shows one: a PDF's first page, if there's a
/// picture of it, over its name and details.
class _DocumentCard extends StatelessWidget {
  final Uint8List? picture;
  final String name;
  final String details;
  final bool isPdf;
  final Color color;
  final Color metaColor;
  final bool loading;
  final VoidCallback? onTap;

  const _DocumentCard({
    required this.picture,
    required this.name,
    required this.details,
    required this.isPdf,
    required this.color,
    required this.metaColor,
    this.loading = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final picture = this.picture;
    return SizedBox(
      width: 260,
      child: Material(
        color: Colors.black.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (picture != null)
                AspectRatio(
                  aspectRatio: PdfPreviews.aspectRatio,
                  child: ColoredBox(
                    color: Colors.white,
                    child: Image.memory(
                      picture,
                      key: const ValueKey('document-picture'),
                      fit: BoxFit.cover,
                      alignment: Alignment.topCenter,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                child: Row(
                  children: [
                    if (picture == null) ...[
                      Icon(
                        isPdf
                            ? Icons.picture_as_pdf_rounded
                            : Icons.insert_drive_file_rounded,
                        color: isPdf ? const Color(0xFFE53935) : color,
                        size: 34,
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: color,
                              fontSize: 15.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          if (details.isNotEmpty) ...[
                            const SizedBox(height: 3),
                            Text(
                              details,
                              style: TextStyle(
                                color: metaColor,
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (loading) ...[
                      const SizedBox(width: 10),
                      SizedBox.square(
                        dimension: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: color,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A photo, full screen, to zoom into.
class ImageViewer extends StatelessWidget {
  final File file;
  final String? title;

  const ImageViewer({super.key, required this.file, this.title});

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      backgroundColor: Colors.black,
      foregroundColor: Colors.white,
      title: title == null ? null : Text(title!),
      actions: [SaveToGalleryButton(video: false, file: (_) async => file)],
    ),
    body: Center(
      child: InteractiveViewer(
        maxScale: 5,
        child: Image.file(file, fit: BoxFit.contain),
      ),
    ),
  );
}
