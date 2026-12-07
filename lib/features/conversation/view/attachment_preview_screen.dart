import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/utils/format.dart';
import '../../../data/models/models.dart';
import 'video_player_screen.dart';

/// Shows a picked file before sending, with a caption box. Pops with the
/// caption (maybe empty), or `null` if the user goes back.
class AttachmentPreviewScreen extends StatefulWidget {
  final Uint8List bytes;
  final String fileName;
  final AttachmentKind kind;

  /// A video's file, to play it here.
  final String? path;

  const AttachmentPreviewScreen({
    super.key,
    required this.bytes,
    required this.fileName,
    required this.kind,
    this.path,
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
        title: Text(
          video == null
              ? widget.kind.label
              : '${widget.kind.label} · ${formatBytes(widget.bytes.length)}',
        ),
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
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          switch (widget.kind) {
                            AttachmentKind.video =>
                              Icons.movie_creation_outlined,
                            AttachmentKind.audio => Icons.audiotrack_rounded,
                            _ => Icons.insert_drive_file_outlined,
                          },
                          color: Colors.white70,
                          size: 72,
                        ),
                        const SizedBox(height: 16),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 32),
                          child: Text(
                            widget.fileName,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          formatBytes(widget.bytes.length),
                          style: const TextStyle(color: Colors.white54),
                        ),
                      ],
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
