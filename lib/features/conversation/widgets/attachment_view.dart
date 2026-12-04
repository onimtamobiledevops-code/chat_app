import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:open_filex/open_filex.dart';

import '../../../core/utils/format.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/attachment_repository.dart';

/// The file of a message: a photo, a voice note, or a card for other files
/// that opens in another app. Encrypted files are downloaded and decrypted
/// on demand (MOBILE_INTEGRATION §9); photos and voice notes straight away.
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

  MessageAttachment get _attachment => widget.message.attachment!;

  bool get _loadsAtOnce =>
      _attachment.kind == AttachmentKind.image ||
      _attachment.kind == AttachmentKind.voice;

  @override
  void initState() {
    super.initState();
    if (_loadsAtOnce) _load();
  }

  @override
  void didUpdateWidget(AttachmentView old) {
    super.didUpdateWidget(old);
    // Sent: the server's copy replaces the local one, same file.
    if (old.message.id != widget.message.id) {
      _file = null;
      if (_loadsAtOnce) _load();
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
      final result = await OpenFilex.open(file.path, type: _attachment.mime);
      if (result.type != ResultType.done && mounted) {
        _tell(
          result.type == ResultType.noAppToOpen
              ? 'No app on this phone can open this file.'
              : result.message,
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _file = null);
        _tell(e.toString());
      }
    }
  }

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
                  builder: (_) => ImageViewer(
                    file: file,
                    title: widget.message.isMe
                        ? 'You'
                        : widget.message.senderName,
                  ),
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
            AttachmentKind.video => Icons.play_circle_outline_rounded,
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
