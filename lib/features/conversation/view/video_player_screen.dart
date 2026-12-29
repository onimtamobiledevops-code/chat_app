import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../../core/media/sharer.dart';
import '../../../core/utils/format.dart';
import '../../auth/providers/auth_provider.dart';
import '../widgets/open_in_app.dart';
import '../widgets/save_to_gallery.dart';

/// A video message, full screen, played inside the app: going back
/// returns to the chat without leaving the app, so no PIN is asked.
class VideoPlayerScreen extends ConsumerWidget {
  final File file;
  final String? title;
  final String? mime;

  const VideoPlayerScreen({
    super.key,
    required this.file,
    this.title,
    this.mime,
  });

  /// To another app, as WhatsApp's "Share". The share sheet takes the app
  /// to the background: no PIN after it.
  Future<void> _share(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final box = context.findRenderObject();
    final origin = box is RenderBox && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
    try {
      await ref
          .read(authProvider.notifier)
          .keepUnlockedWhileAway(
            () => ref
                .read(sharerProvider)
                .shareFile(file.path, mime: mime, origin: origin),
          );
    } on Object catch (e) {
      debugPrint('Sharing the video failed: $e');
      messenger.showSnackBar(
        const SnackBar(content: Text("Couldn't share it. Please try again.")),
      );
    }
  }

  Future<void> _openElsewhere(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final problem = await openInAnotherApp(ref, file, mime: mime);
    if (problem != null) {
      messenger.showSnackBar(SnackBar(content: Text(problem)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      backgroundColor: Colors.black,
      foregroundColor: Colors.white,
      title: title == null ? null : Text(title!),
      actions: [
        SaveToGalleryButton(video: true, file: (_) async => file),
        Builder(
          builder: (context) => IconButton(
            key: const ValueKey('share-video'),
            tooltip: 'Share',
            onPressed: () => _share(context, ref),
            icon: const Icon(Icons.share_outlined),
          ),
        ),
        IconButton(
          tooltip: 'Open in another app',
          onPressed: () => _openElsewhere(context, ref),
          icon: const Icon(Icons.open_in_new_rounded),
        ),
      ],
    ),
    body: SafeArea(
      top: false,
      child: VideoPlayerView(file: file, autoPlay: true),
    ),
  );
}

/// Plays [file]: tap to show or hide the controls, play/pause in the
/// middle, a seek bar below. Keeps the screen on while playing, so the
/// phone doesn't go to sleep (and lock the app) in the middle of it.
class VideoPlayerView extends StatefulWidget {
  final File file;
  final bool autoPlay;

  const VideoPlayerView({super.key, required this.file, this.autoPlay = false});

  @override
  State<VideoPlayerView> createState() => _VideoPlayerViewState();
}

class _VideoPlayerViewState extends State<VideoPlayerView> {
  static const _hideAfter = Duration(seconds: 3);

  late final VideoPlayerController _player = VideoPlayerController.file(
    widget.file,
  );
  bool _ready = false;
  bool _failed = false;
  bool _showControls = true;
  bool _awake = false;
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    _player.addListener(_changed);
    _start();
  }

  @override
  void dispose() {
    _hide?.cancel();
    _player
      ..removeListener(_changed)
      ..dispose();
    _keepAwake(false);
    super.dispose();
  }

  Future<void> _start() async {
    try {
      await _player.initialize();
      if (!mounted) return;
      setState(() => _ready = true);
      if (widget.autoPlay) await _play();
    } on Object catch (e) {
      debugPrint('Video failed: $e');
      if (mounted) setState(() => _failed = true);
    }
  }

  void _changed() {
    final value = _player.value;
    _keepAwake(value.isPlaying);
    if (value.hasError && !_failed && mounted) {
      debugPrint('Video failed: ${value.errorDescription}');
      setState(() => _failed = true);
    }
    // Finished: show the replay button.
    if (value.isCompleted && !_showControls && mounted) {
      setState(() => _showControls = true);
    }
  }

  void _keepAwake(bool on) {
    if (on == _awake) return;
    _awake = on;
    (on ? WakelockPlus.enable() : WakelockPlus.disable()).catchError(
      (Object e) => debugPrint('Wakelock failed: $e'),
    );
  }

  Future<void> _play() async {
    if (_player.value.isCompleted) await _player.seekTo(Duration.zero);
    await _player.play();
    _hideSoon();
  }

  Future<void> _toggle() async {
    if (_player.value.isPlaying) {
      _hide?.cancel();
      await _player.pause();
    } else {
      await _play();
    }
  }

  void _hideSoon() {
    _hide?.cancel();
    _hide = Timer(_hideAfter, () {
      if (mounted && _player.value.isPlaying) {
        setState(() => _showControls = false);
      }
    });
  }

  void _tapped() {
    setState(() => _showControls = !_showControls);
    if (_showControls) _hideSoon();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.error_outline_rounded,
                color: Colors.white70,
                size: 48,
              ),
              SizedBox(height: 12),
              Text(
                "This video can't be played here.",
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white70),
              ),
            ],
          ),
        ),
      );
    }
    if (!_ready) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.white),
      );
    }
    final primary = Theme.of(context).colorScheme.primary;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _tapped,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: AspectRatio(
              aspectRatio: _player.value.aspectRatio,
              child: VideoPlayer(_player),
            ),
          ),
          IgnorePointer(
            ignoring: !_showControls,
            child: AnimatedOpacity(
              opacity: _showControls ? 1 : 0,
              duration: const Duration(milliseconds: 200),
              child: ValueListenableBuilder<VideoPlayerValue>(
                valueListenable: _player,
                builder: (context, value, _) => Stack(
                  fit: StackFit.expand,
                  children: [
                    Center(
                      child: _RoundButton(
                        icon: value.isCompleted
                            ? Icons.replay_rounded
                            : value.isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        tooltip: value.isPlaying ? 'Pause' : 'Play',
                        size: 64,
                        onPressed: _toggle,
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: DecoratedBox(
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Colors.transparent, Colors.black54],
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 24, 16, 12),
                          child: Row(
                            children: [
                              _Time(value.position),
                              Expanded(
                                child: VideoProgressIndicator(
                                  _player,
                                  allowScrubbing: true,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 14,
                                  ),
                                  colors: VideoProgressColors(
                                    playedColor: primary,
                                    bufferedColor: Colors.white38,
                                    backgroundColor: Colors.white24,
                                  ),
                                ),
                              ),
                              _Time(value.duration),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Time extends StatelessWidget {
  final Duration time;

  const _Time(this.time);

  @override
  Widget build(BuildContext context) => Text(
    formatDuration(time),
    style: const TextStyle(
      color: Colors.white,
      fontSize: 12,
      fontFeatures: [FontFeature.tabularFigures()],
    ),
  );
}

/// A white icon on a dark disc, as on WhatsApp's videos.
class _RoundButton extends StatelessWidget {
  final IconData icon;
  final String? tooltip;
  final double size;
  final VoidCallback? onPressed;

  const _RoundButton({
    required this.icon,
    this.tooltip,
    this.size = 52,
    this.onPressed,
  });

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.black45,
    shape: const CircleBorder(),
    clipBehavior: Clip.antiAlias,
    child: IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      iconSize: size * 0.6,
      color: Colors.white,
      constraints: BoxConstraints.tightFor(width: size, height: size),
      icon: Icon(icon),
    ),
  );
}
