import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LengthLimitingTextInputFormatter;

import '../../../core/utils/format.dart';
import '../../../data/models/models.dart';
import '../widgets/view_once.dart';
import 'photo_editor_screen.dart';
import 'video_player_screen.dart';

/// A file picked to send, before it's kept on this device and sent.
class PickedAttachment {
  final String name;
  final AttachmentKind kind;

  /// How big the file is, in bytes.
  final int size;

  /// The file's contents, for one already read: photos and documents.
  final Uint8List? bytes;

  /// Where the picker put it. Videos are read from here only when sent,
  /// so a few long ones don't all sit in memory.
  final String? path;

  final int? width;
  final int? height;

  /// Videos: a small first frame and the length. PDFs: the top of the
  /// first page.
  final Uint8List? thumbnail;
  final int? seconds;

  /// PDFs: how many pages.
  final int? pages;

  const PickedAttachment({
    required this.name,
    required this.kind,
    required this.size,
    this.bytes,
    this.path,
    this.width,
    this.height,
    this.thumbnail,
    this.seconds,
    this.pages,
  }) : assert(bytes != null || path != null);

  Future<Uint8List> read() async => bytes ?? await File(path!).readAsBytes();
}

/// One picked photo or video to send, its caption, and whether it's to
/// be seen once (MOBILE_INTEGRATION §8 "View once").
typedef MediaToSend = ({PickedAttachment media, String caption, bool viewOnce});

/// Photos and videos picked to send, as WhatsApp shows them: swipe
/// through them, give each its own caption, take any out, add more, and
/// send them all. Pops with them in order, or `null` if the user goes back
/// or takes them all out.
class MediaPreviewScreen extends StatefulWidget {
  final List<PickedAttachment> items;

  /// Picks up to `room` more; none if the user picks none.
  final Future<List<PickedAttachment>> Function(int room)? addMore;

  /// The most that can be sent at once.
  final int maxItems;

  /// The longest a caption can be, if shorter than a message.
  final int? captionLimit;

  /// A line above the caption, e.g. who else can see them.
  final String? notice;

  /// Offers "view once" while there's just one, as WhatsApp does.
  final bool canViewOnce;

  /// Photos can be cropped, drawn and written on, and given a filter first
  /// (PhotoEditorScreen), as on WhatsApp.
  final bool canEdit;

  const MediaPreviewScreen({
    super.key,
    required this.items,
    this.addMore,
    this.maxItems = 30,
    this.captionLimit,
    this.notice,
    this.canViewOnce = false,
    this.canEdit = true,
  });

  @override
  State<MediaPreviewScreen> createState() => _MediaPreviewScreenState();
}

class _MediaPreviewScreenState extends State<MediaPreviewScreen> {
  late final _items = [...widget.items];
  late final _captions = [for (final _ in widget.items) ''];

  /// Each one's photo as it came and how it was edited, to edit it again
  /// from there; `null` for one not edited.
  late final _edits = <({PickedAttachment original, PhotoEdits edits})?>[
    for (final _ in widget.items) null,
  ];
  final _caption = TextEditingController();
  final _pages = PageController();
  var _index = 0;
  var _adding = false;
  var _viewOnce = false;

  bool get _showsViewOnce => widget.canViewOnce && _items.length == 1;

  void _setViewOnce(bool on) => setState(() => _viewOnce = on);

  @override
  void dispose() {
    _caption.dispose();
    _pages.dispose();
    super.dispose();
  }

  void _showPage(int index) => setState(() {
    _index = index;
    _caption.text = _captions[index];
  });

  void _remove() {
    if (_items.length == 1) {
      Navigator.of(context).pop();
      return;
    }
    final at = _index;
    setState(() {
      _items.removeAt(at);
      _captions.removeAt(at);
      _edits.removeAt(at);
      _index = at < _items.length ? at : _items.length - 1;
      _caption.text = _captions[_index];
    });
    // The last one went: the one before it is shown now.
    if (_index != at) _pages.jumpToPage(_index);
  }

  bool get _hasRoom =>
      widget.addMore != null && _items.length < widget.maxItems;

  Future<void> _addMore() async {
    final addMore = widget.addMore;
    if (addMore == null || _adding) return;
    setState(() => _adding = true);
    try {
      final room = widget.maxItems - _items.length;
      final more = (await addMore(room)).take(room).toList();
      if (!mounted || more.isEmpty) return;
      final first = _items.length;
      setState(() {
        _items.addAll(more);
        _captions.addAll([for (final _ in more) '']);
        _edits.addAll([for (final _ in more) null]);
        _index = first;
        _caption.text = '';
      });
      // Show the first one added, once its page is there.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_pages.hasClients) _pages.jumpToPage(first);
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  /// A photo that can be edited: not a video, nor a GIF, which would stop
  /// moving.
  bool _canEdit(int at) {
    if (!widget.canEdit) return false;
    final photo = _edits[at]?.original ?? _items[at];
    final bytes = photo.bytes;
    return photo.kind == AttachmentKind.image &&
        bytes != null &&
        !_isGif(bytes);
  }

  static bool _isGif(Uint8List bytes) =>
      bytes.length > 3 &&
      bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46;

  /// Edits the photo shown with [tool], from the photo as it came, so its
  /// words and lines can still be moved. Done with no edits, it's the
  /// photo as it came again.
  Future<void> _edit(PhotoTool tool) async {
    final at = _index;
    if (!_canEdit(at)) return;
    final shown = _items[at];
    final before = _edits[at];
    final original = before?.original ?? shown;
    final edited = await PhotoEditorScreen.open(
      context,
      bytes: original.bytes!,
      edits: before?.edits ?? PhotoEdits.none,
      tool: tool,
    );
    // Gone meanwhile? Then it's not this one's.
    if (edited == null || !mounted || at >= _items.length) return;
    if (!identical(_items[at], shown)) return;
    setState(() {
      if (edited.edits.isEmpty) {
        _items[at] = original;
        _edits[at] = null;
      } else {
        _items[at] = PickedAttachment(
          name: _asJpeg(original.name),
          kind: AttachmentKind.image,
          size: edited.bytes.length,
          bytes: edited.bytes,
          width: edited.width,
          height: edited.height,
        );
        _edits[at] = (original: original, edits: edited.edits);
      }
    });
  }

  /// [name] for an edited photo, which is a JPEG now.
  static String _asJpeg(String name) {
    final dot = name.lastIndexOf('.');
    return '${dot > 0 ? name.substring(0, dot) : name}.jpg';
  }

  void _send() => Navigator.of(context).pop<List<MediaToSend>>([
    for (var i = 0; i < _items.length; i++)
      (
        media: _items[i],
        caption: _captions[i],
        viewOnce: _showsViewOnce && _viewOnce,
      ),
  ]);

  @override
  Widget build(BuildContext context) {
    final current = _items[_index];
    final editable = _canEdit(_index);
    Widget tool(PhotoTool tool, IconData icon, String tip) => IconButton(
      key: ValueKey('edit-${tool.name}'),
      tooltip: tip,
      visualDensity: VisualDensity.compact,
      onPressed: () => _edit(tool),
      icon: Icon(icon),
    );
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(
          _items.length > 1
              ? '${_index + 1} of ${_items.length}'
              : current.kind.label,
        ),
        titleSpacing: 0,
        actions: [
          if (editable) ...[
            tool(PhotoTool.crop, Icons.crop_rotate_rounded, 'Crop and rotate'),
            tool(PhotoTool.sticker, Icons.emoji_emotions_outlined, 'Stickers'),
            tool(PhotoTool.text, Icons.title_rounded, 'Text'),
            tool(PhotoTool.draw, Icons.edit_outlined, 'Draw'),
          ],
          IconButton(
            tooltip: 'Remove',
            icon: const Icon(Icons.delete_outline_rounded),
            onPressed: _remove,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: PageView.builder(
              controller: _pages,
              itemCount: _items.length,
              onPageChanged: _showPage,
              itemBuilder: (_, i) => GestureDetector(
                // Swiped up: the filters, as on WhatsApp.
                onVerticalDragEnd: (details) {
                  if ((details.primaryVelocity ?? 0) < -250) {
                    _edit(PhotoTool.filter);
                  }
                },
                child: _Page(
                  key: ObjectKey(_items[i]),
                  media: _items[i],
                  showing: i == _index,
                ),
              ),
            ),
          ),
          if (editable)
            TextButton.icon(
              key: const ValueKey('edit-filter'),
              onPressed: () => _edit(PhotoTool.filter),
              style: TextButton.styleFrom(
                foregroundColor: Colors.white70,
                visualDensity: VisualDensity.compact,
              ),
              icon: const Icon(Icons.keyboard_arrow_up_rounded),
              label: const Text('Filters'),
            ),
          if (_items.length > 1)
            _Strip(
              items: _items,
              selected: _index,
              onTap: (i) => _pages.jumpToPage(i),
            ),
          if (_showsViewOnce && _viewOnce)
            const Padding(
              key: ValueKey('view-once-notice'),
              padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: ViewOnceNotice(color: Colors.white70),
            ),
          if (widget.notice case final notice?)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                notice,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white60, fontSize: 12),
              ),
            ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 12, 12),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Add more',
                    color: Colors.white,
                    disabledColor: Colors.white24,
                    onPressed: _hasRoom && !_adding ? _addMore : null,
                    icon: _adding
                        ? const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.add_photo_alternate_outlined),
                  ),
                  Expanded(
                    child: TextField(
                      controller: _caption,
                      onChanged: (text) => _captions[_index] = text,
                      inputFormatters: [
                        if (widget.captionLimit case final limit?)
                          LengthLimitingTextInputFormatter(limit),
                      ],
                      minLines: 1,
                      maxLines: 4,
                      textCapitalization: TextCapitalization.sentences,
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        hintText: 'Add a caption…',
                        hintStyle: const TextStyle(color: Colors.white54),
                        fillColor: Colors.white.withValues(alpha: 0.12),
                        suffixIcon: _showsViewOnce
                            ? ViewOnceToggle(
                                on: _viewOnce,
                                onChanged: _setViewOnce,
                                onDark: true,
                              )
                            : null,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Badge(
                    label: Text('${_items.length}'),
                    isLabelVisible: _items.length > 1,
                    child: FloatingActionButton(
                      tooltip: 'Send',
                      onPressed: _send,
                      child: const Icon(Icons.send_rounded),
                    ),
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

/// One photo or video, as large as fits. Only the one [showing] plays.
class _Page extends StatelessWidget {
  final PickedAttachment media;
  final bool showing;

  const _Page({super.key, required this.media, required this.showing});

  @override
  Widget build(BuildContext context) {
    final path = media.path;
    if (media.kind == AttachmentKind.video && showing && path != null) {
      return Center(child: VideoPlayerView(file: File(path)));
    }
    final picture = media.bytes ?? media.thumbnail;
    return Center(
      child: picture == null
          ? const Icon(
              Icons.movie_creation_outlined,
              color: Colors.white70,
              size: 72,
            )
          : Image.memory(
              picture,
              fit: BoxFit.contain,
              cacheWidth: 1440,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => const Icon(
                Icons.broken_image_outlined,
                color: Colors.white54,
                size: 64,
              ),
            ),
    );
  }
}

/// Small copies of them all, to jump to one; the one shown is outlined.
class _Strip extends StatelessWidget {
  final List<PickedAttachment> items;
  final int selected;
  final ValueChanged<int> onTap;

  const _Strip({
    required this.items,
    required this.selected,
    required this.onTap,
  });

  static const _size = 56.0;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return SizedBox(
      height: _size + 16,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (_, i) {
          final media = items[i];
          final picture = media.kind == AttachmentKind.video
              ? media.thumbnail
              : media.bytes;
          final seconds = media.seconds;
          return Semantics(
            button: true,
            selected: i == selected,
            label: '${media.kind.label} ${i + 1}',
            child: GestureDetector(
              key: ValueKey('strip-$i'),
              onTap: () => onTap(i),
              child: Container(
                width: _size,
                height: _size,
                decoration: BoxDecoration(
                  color: Colors.white12,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: i == selected ? accent : Colors.transparent,
                    width: 2,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (picture != null)
                      Image.memory(
                        picture,
                        fit: BoxFit.cover,
                        cacheWidth: 168,
                        gaplessPlayback: true,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                    if (media.kind == AttachmentKind.video)
                      Align(
                        alignment: Alignment.bottomLeft,
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.videocam_rounded,
                                color: Colors.white,
                                size: 14,
                              ),
                              if (seconds != null)
                                Text(
                                  formatDuration(Duration(seconds: seconds)),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 10,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
