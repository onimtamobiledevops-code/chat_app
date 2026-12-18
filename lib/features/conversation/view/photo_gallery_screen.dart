import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/format.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/attachment_repository.dart';
import '../widgets/formatted_text.dart';
import '../widgets/media_actions.dart';
import '../widgets/save_to_gallery.dart';

/// The photos of a chat, full screen, as on WhatsApp: swipe between them,
/// pinch or double-tap to zoom, tap to hide or show who sent it and when.
class PhotoGalleryScreen extends StatefulWidget {
  /// Oldest first: swiping right goes back in time.
  final List<Message> photos;

  /// The photo tapped, in [photos].
  final int initial;

  /// "You", or who sent it.
  final String Function(Message) senderOf;

  /// The chat they're in: its menu forwards, shares or adds to status the
  /// photo on screen, as on WhatsApp. No menu without it.
  final String? chatId;

  /// The menu's "Show in chat": back to the chat, at the photo.
  final ValueChanged<String>? onShowInChat;

  const PhotoGalleryScreen({
    super.key,
    required this.photos,
    required this.initial,
    required this.senderOf,
    this.chatId,
    this.onShowInChat,
  });

  /// The chat's photos that can be shown, from [messages] (oldest first).
  static List<Message> photosIn(List<Message> messages) => [
    for (final message in messages)
      if (message.isReadable &&
          message.attachment?.kind == AttachmentKind.image &&
          message.attachment!.canOpen)
        message,
  ];

  @override
  State<PhotoGalleryScreen> createState() => _PhotoGalleryScreenState();
}

class _PhotoGalleryScreenState extends State<PhotoGalleryScreen> {
  late final _pages = PageController(initialPage: widget.initial);
  late int _index = widget.initial;
  bool _barsShown = true;

  /// The photo on screen is zoomed in: a drag moves around it, not to the
  /// next one.
  bool _zoomed = false;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final photo = widget.photos[_index];
    final caption = photo.text.trim();
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            PageView.builder(
              controller: _pages,
              physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
              itemCount: widget.photos.length,
              onPageChanged: (index) => setState(() {
                _index = index;
                _zoomed = false;
              }),
              itemBuilder: (_, index) => _PhotoPage(
                key: ValueKey(widget.photos[index].id),
                message: widget.photos[index],
                onTap: () => setState(() => _barsShown = !_barsShown),
                onZoomed: (zoomed) {
                  if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
                },
              ),
            ),
            _Bar(
              shown: _barsShown,
              top: true,
              child: Row(
                children: [
                  const BackButton(color: Colors.white),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          widget.senderOf(photo),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          '${formatDayHeader(photo.time)}, '
                          '${formatClock(photo.time)}',
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                  SaveToGalleryButton(
                    key: ValueKey('save-${photo.id}'),
                    video: false,
                    file: (ref) => ref
                        .read(attachmentRepositoryProvider)
                        .open(photo.id, photo.attachment!),
                  ),
                  if (widget.chatId case final chatId?)
                    _Menu(
                      chatId: chatId,
                      photo: photo,
                      onShowInChat: widget.onShowInChat,
                    ),
                ],
              ),
            ),
            if (caption.isNotEmpty)
              _Bar(
                shown: _barsShown,
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                  child: formattedText(
                    caption,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 15),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// "⋮" over a photo: forward, share, add to status, show in chat.
class _Menu extends ConsumerWidget {
  final String chatId;
  final Message photo;
  final ValueChanged<String>? onShowInChat;

  const _Menu({required this.chatId, required this.photo, this.onShowInChat});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final actions = mediaActionsFor(photo, canShowInChat: onShowInChat != null);
    if (actions.isEmpty) return const SizedBox();
    return PopupMenuButton<MediaAction>(
      tooltip: 'More',
      icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
      onSelected: (action) => runMediaAction(
        context,
        ref,
        action,
        chatId: chatId,
        message: photo,
        onShowInChat: onShowInChat,
      ),
      itemBuilder: (_) => [
        for (final action in actions)
          PopupMenuItem(value: action, child: Text(action.label)),
      ],
    );
  }
}

/// The top bar or the caption, fading out of the way on a tap.
class _Bar extends StatelessWidget {
  final bool shown;
  final bool top;
  final Widget child;

  const _Bar({required this.shown, required this.top, required this.child});

  @override
  Widget build(BuildContext context) => Positioned(
    left: 0,
    right: 0,
    top: top ? 0 : null,
    bottom: top ? null : 0,
    child: IgnorePointer(
      ignoring: !shown,
      child: AnimatedOpacity(
        opacity: shown ? 1 : 0,
        duration: const Duration(milliseconds: 200),
        child: ColoredBox(
          color: Colors.black54,
          child: SafeArea(top: top, bottom: !top, child: child),
        ),
      ),
    ),
  );
}

/// One photo: downloaded and decrypted when it's first shown.
class _PhotoPage extends ConsumerStatefulWidget {
  final Message message;
  final VoidCallback onTap;
  final ValueChanged<bool> onZoomed;

  const _PhotoPage({
    super.key,
    required this.message,
    required this.onTap,
    required this.onZoomed,
  });

  @override
  ConsumerState<_PhotoPage> createState() => _PhotoPageState();
}

class _PhotoPageState extends ConsumerState<_PhotoPage>
    with SingleTickerProviderStateMixin {
  static const _doubleTapScale = 2.5;

  late Future<File> _file = _open();
  final _zoom = TransformationController();
  late final AnimationController _zooming;
  Animation<Matrix4> _zoomTo = AlwaysStoppedAnimation(Matrix4.identity());
  Offset _doubleTapAt = Offset.zero;
  bool _zoomed = false;

  /// The blurry preview from the message, shown until the photo is here.
  late final Uint8List? _thumbnail = _decode(
    widget.message.attachment?.thumbnail,
  );

  @override
  void initState() {
    super.initState();
    _zooming = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    )..addListener(() => _zoom.value = _zoomTo.value);
    _zoom.addListener(() {
      final zoomed = _zoom.value.getMaxScaleOnAxis() > 1.01;
      if (zoomed == _zoomed) return;
      setState(() => _zoomed = zoomed);
      widget.onZoomed(zoomed);
    });
  }

  @override
  void dispose() {
    _zooming.dispose();
    _zoom.dispose();
    super.dispose();
  }

  Future<File> _open() => ref
      .read(attachmentRepositoryProvider)
      .open(widget.message.id, widget.message.attachment!);

  static Uint8List? _decode(String? thumbnail) {
    if (thumbnail == null) return null;
    try {
      return base64Decode(thumbnail);
    } on FormatException {
      return null;
    }
  }

  /// In on the spot tapped, or back out.
  void _toggleZoom() {
    final Matrix4 to;
    if (_zoomed) {
      to = Matrix4.identity();
    } else {
      final at = _doubleTapAt;
      to = Matrix4.identity()
        ..translateByDouble(
          -at.dx * (_doubleTapScale - 1),
          -at.dy * (_doubleTapScale - 1),
          0,
          1,
        )
        ..scaleByDouble(_doubleTapScale, _doubleTapScale, 1, 1);
    }
    _zoomTo = Matrix4Tween(
      begin: _zoom.value,
      end: to,
    ).animate(CurvedAnimation(parent: _zooming, curve: Curves.easeOut));
    _zooming.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: widget.onTap,
    onDoubleTapDown: (details) => _doubleTapAt = details.localPosition,
    onDoubleTap: _toggleZoom,
    child: FutureBuilder<File>(
      future: _file,
      builder: (context, snapshot) {
        final file = snapshot.data;
        if (file != null) {
          return InteractiveViewer(
            transformationController: _zoom,
            maxScale: 5,
            // Not zoomed, a drag goes to the next photo.
            panEnabled: _zoomed,
            child: SizedBox.expand(
              child: Image.file(
                file,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const _Problem(
                  icon: Icons.broken_image_outlined,
                  text: "This photo can't be shown.",
                ),
              ),
            ),
          );
        }
        if (snapshot.hasError) {
          return _Problem(
            icon: Icons.error_outline_rounded,
            text: "This photo didn't download.",
            onRetry: () => setState(() => _file = _open()),
          );
        }
        final thumbnail = _thumbnail;
        return Stack(
          fit: StackFit.expand,
          children: [
            if (thumbnail != null)
              Image.memory(
                thumbnail,
                fit: BoxFit.contain,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            const Center(child: CircularProgressIndicator(color: Colors.white)),
          ],
        );
      },
    ),
  );
}

class _Problem extends StatelessWidget {
  final IconData icon;
  final String text;
  final VoidCallback? onRetry;

  const _Problem({required this.icon, required this.text, this.onRetry});

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, color: Colors.white54, size: 48),
        const SizedBox(height: 12),
        Text(text, style: const TextStyle(color: Colors.white70)),
        if (onRetry != null)
          TextButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Retry'),
            style: TextButton.styleFrom(foregroundColor: Colors.white),
          ),
      ],
    ),
  );
}
