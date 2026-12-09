import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/media/pdf_preview.dart';
import '../../../core/utils/format.dart';
import '../../../data/models/models.dart';
import 'video_player_screen.dart';

/// Shows a picked file before sending, with a caption box. A document
/// shows as on WhatsApp: a PDF's first page, or a big icon, over its name
/// and details. Pops with the caption (maybe empty), or `null` if the user
/// goes back.
class AttachmentPreviewScreen extends StatefulWidget {
  final Uint8List bytes;
  final String fileName;
  final AttachmentKind kind;

  /// A video's file, to play it here.
  final String? path;

  /// PDFs: how many pages, and the first one drawn (`null` if it can't
  /// be).
  final int? pages;
  final Future<Uint8List?>? firstPage;

  const AttachmentPreviewScreen({
    super.key,
    required this.bytes,
    required this.fileName,
    required this.kind,
    this.path,
    this.pages,
    this.firstPage,
  });

  @override
  State<AttachmentPreviewScreen> createState() =>
      _AttachmentPreviewScreenState();
}

class _AttachmentPreviewScreenState extends State<AttachmentPreviewScreen> {
  final _caption = TextEditingController();

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isImage = widget.kind == AttachmentKind.image;
    final video = widget.kind == AttachmentKind.video ? widget.path : null;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        leading: IconButton(
          tooltip: 'Close',
          icon: const Icon(Icons.close_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: video != null
            ? Text('${widget.kind.label} · ${formatBytes(widget.bytes.length)}')
            : isImage
            ? Text(widget.kind.label)
            : null,
      ),
      body: Column(
        children: [
          Expanded(
            child: Center(
              child: video != null
                  ? VideoPlayerView(file: File(video))
                  : isImage
                  ? InteractiveViewer(
                      child: Image.memory(
                        widget.bytes,
                        fit: BoxFit.contain,
                        cacheWidth: 1440,
                        errorBuilder: (_, _, _) => const Icon(
                          Icons.broken_image_outlined,
                          color: Colors.white54,
                          size: 64,
                        ),
                      ),
                    )
                  : _Document(
                      fileName: widget.fileName,
                      kind: widget.kind,
                      size: widget.bytes.length,
                      pages: widget.pages,
                      firstPage: widget.firstPage,
                    ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _caption,
                      minLines: 1,
                      maxLines: 4,
                      textCapitalization: TextCapitalization.sentences,
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        hintText: 'Add a caption…',
                        hintStyle: const TextStyle(color: Colors.white54),
                        fillColor: Colors.white.withValues(alpha: 0.12),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FloatingActionButton(
                    tooltip: 'Send',
                    onPressed: () => Navigator.of(context).pop(_caption.text),
                    child: const Icon(Icons.send_rounded),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A document as WhatsApp shows one before it's sent: a PDF's first page
/// like a sheet of paper, or a big icon, over its name and details.
class _Document extends StatelessWidget {
  final String fileName;
  final AttachmentKind kind;
  final int size;
  final int? pages;
  final Future<Uint8List?>? firstPage;

  const _Document({
    required this.fileName,
    required this.kind,
    required this.size,
    this.pages,
    this.firstPage,
  });

  @override
  Widget build(BuildContext context) {
    final firstPage = this.firstPage;
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 16, 32, 16),
      child: Column(
        children: [
          Expanded(
            child: Center(
              child: firstPage == null
                  ? _icon()
                  : FutureBuilder<Uint8List?>(
                      future: firstPage,
                      builder: (context, snapshot) {
                        if (snapshot.connectionState != ConnectionState.done) {
                          return const _Paper();
                        }
                        final page = snapshot.data;
                        return page == null ? _icon() : _Paper(page: page);
                      },
                    ),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            fileName,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            documentDetails(fileName: fileName, size: size, pages: pages),
            style: const TextStyle(color: Colors.white54, fontSize: 13),
          ),
        ],
      ),
    );
  }

  Widget _icon() {
    if (kind == AttachmentKind.audio) {
      return const Icon(
        Icons.audiotrack_rounded,
        color: Colors.white70,
        size: 96,
      );
    }
    final isPdf = PdfPreviews.isPdf(fileName);
    return Icon(
      isPdf ? Icons.picture_as_pdf_rounded : Icons.insert_drive_file_rounded,
      color: isPdf ? const Color(0xFFE53935) : Colors.white70,
      size: 96,
    );
  }
}

/// A PDF's page like a sheet of paper; without one, a blank sheet while
/// it's drawn.
class _Paper extends StatelessWidget {
  final Uint8List? page;

  const _Paper({this.page});

  @override
  Widget build(BuildContext context) {
    final page = this.page;
    final sheet = BoxDecoration(
      color: page == null ? Colors.white12 : Colors.white,
      borderRadius: BorderRadius.circular(4),
      boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 12)],
    );
    if (page == null) {
      return AspectRatio(
        // A4.
        aspectRatio: 1 / 1.414,
        child: DecoratedBox(
          decoration: sheet,
          child: const Center(
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              color: Colors.white70,
            ),
          ),
        ),
      );
    }
    return DecoratedBox(
      decoration: sheet,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: Image.memory(
          page,
          key: const ValueKey('pdf-page'),
          fit: BoxFit.contain,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        ),
      ),
    );
  }
}
