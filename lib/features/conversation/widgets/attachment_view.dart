import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

import '../../../core/media/media_info.dart';
import '../../../core/utils/format.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/attachment_repository.dart';
import '../view/video_player_screen.dart';
import 'open_in_app.dart';

/// A sharp first frame of a video on this device, for its bubble.
final _posterProvider = FutureProvider.autoDispose.family<Uint8List?, String>(
  (ref, path) => VideoFrames.first(path),
);

/// The file of a message: a photo, a video, a voice note, or a card for
/// other files that opens in another app. Encrypted files are downloaded
/// and decrypted on demand (MOBILE_INTEGRATION §9); photos and voice notes
/// straight away.
class AttachmentView extends ConsumerStatefulWidget {
  final Message message;
  final Color textColor;
  final Color metaColor;

  const AttachmentView({
    super.key,
    required this.message,
    required this.textColor,
    required this.metaColor,
  });

  @override
  ConsumerState<AttachmentView> createState() => _AttachmentViewState();
}

class _AttachmentViewState extends ConsumerState<AttachmentView> {
  Future<File>? _file;

  /// A video already on this device: sent from here, or downloaded.
  File? _kept;

  /// The video's thumbnail from the payload, decoded once.
  Uint8List? _thumbnail;

  MessageAttachment get _attachment => widget.message.attachment!;

  bool get _loadsAtOnce =>
      _attachment.kind == AttachmentKind.image ||
      _attachment.kind == AttachmentKind.voice;

  bool get _isVideo => _attachment.kind == AttachmentKind.video;

  @override
  void initState() {
    super.initState();
    _thumbnail = _decode(_attachment.thumbnail);
    if (_loadsAtOnce) _load();
    if (_isVideo) _findKept();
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
      if (_isVideo) _findKept();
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
      debugPrint('Could not look for the video: $e');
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
      AttachmentKind.voice => _VoiceNote(
        file: _load(),
        duration: attachment.durationSeconds,
        color: widget.textColor,
        metaColor: widget.metaColor,
        onRetry: _retry,
      ),
      _ => _fileCard(),
    };
  }

  Widget _image() => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 260, maxHeight: 340),
    child: AspectRatio(
      aspectRatio: _attachment.aspectRatio,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: FutureBuilder<File>(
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
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ImageViewer(file: file, title: _from),
                ),
              ),
              child: Image.file(
                file,
                fit: BoxFit.cover,
                cacheWidth: 720,
                errorBuilder: (_, _, _) => const _Placeholder(
                  child: Icon(Icons.broken_image_outlined, size: 36),
                ),
              ),
            );
          },
        ),
      ),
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
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 260, maxHeight: 340),
      child: AspectRatio(
        aspectRatio: attachment.aspectRatio,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: FutureBuilder<File>(
            future: _file,
            builder: (context, snapshot) {
              final loading =
                  _file != null &&
                  snapshot.connectionState != ConnectionState.done;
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
        ),
      ),
    );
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

/// Plays a voice note once its file is ready.
class _VoiceNote extends StatefulWidget {
  final Future<File> file;
  final int? duration;
  final Color color;
  final Color metaColor;
  final VoidCallback onRetry;

  const _VoiceNote({
    required this.file,
    required this.duration,
    required this.color,
    required this.metaColor,
    required this.onRetry,
  });

  @override
  State<_VoiceNote> createState() => _VoiceNoteState();
}

class _VoiceNoteState extends State<_VoiceNote> {
  AudioPlayer? _player;
  final _subscriptions = <StreamSubscription<Object?>>[];
  bool _playing = false;
  bool _failed = false;
  Duration _position = Duration.zero;
  Duration? _length;

  @override
  void dispose() {
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    _player?.dispose();
    super.dispose();
  }

  Future<AudioPlayer> _ready() async {
    final existing = _player;
    if (existing != null) return existing;
    final file = await widget.file;
    final player = AudioPlayer();
    _player = player;
    final length = await player.setFilePath(file.path);
    _subscriptions
      ..add(
        player.positionStream.listen((position) {
          if (mounted) setState(() => _position = position);
        }),
      )
      ..add(
        player.playerStateStream.listen((state) async {
          if (state.processingState == ProcessingState.completed) {
            await player.pause();
            await player.seek(Duration.zero);
          }
          if (mounted) setState(() => _playing = player.playing);
        }),
      );
    if (mounted) setState(() => _length = length);
    return player;
  }

  Future<void> _toggle() async {
    if (_failed) {
      setState(() => _failed = false);
      widget.onRetry();
      return;
    }
    try {
      final player = await _ready();
      player.playing ? await player.pause() : unawaited(player.play());
    } catch (e) {
      debugPrint('Voice note failed: $e');
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final total =
        _length ??
        (widget.duration == null ? null : Duration(seconds: widget.duration!));
    final progress = total == null || total.inMilliseconds == 0
        ? 0.0
        : (_position.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
    return SizedBox(
      width: 220,
      child: Row(
        children: [
          IconButton(
            onPressed: _toggle,
            color: widget.color,
            tooltip: _playing ? 'Pause' : 'Play',
            icon: Icon(
              _failed
                  ? Icons.refresh_rounded
                  : _playing
                  ? Icons.pause_rounded
                  : Icons.play_arrow_rounded,
              size: 30,
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                LinearProgressIndicator(
                  value: progress,
                  color: widget.color,
                  backgroundColor: widget.metaColor.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(2),
                ),
                const SizedBox(height: 6),
                Text(
                  _failed
                      ? "Couldn't play"
                      : formatDuration(
                          _playing || _position > Duration.zero
                              ? _position
                              : total ?? Duration.zero,
                        ),
                  style: TextStyle(color: widget.metaColor, fontSize: 11),
                ),
              ],
            ),
          ),
        ],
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
    ),
    body: Center(
      child: InteractiveViewer(
        maxScale: 5,
        child: Image.file(file, fit: BoxFit.contain),
      ),
    ),
  );
}
