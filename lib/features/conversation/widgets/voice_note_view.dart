import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../data/models/models.dart';
import '../../../shared/widgets/avatar.dart';

/// A voice message, as on WhatsApp: the sender's photo with a mic, a play
/// button, and a waveform to tap or drag to a point. While it plays, the
/// photo turns into a speed button (1×, 1.5×, 2×).
class VoiceNoteView extends StatefulWidget {
  /// The decrypted file; ready later for a voice note being downloaded.
  final Future<File> file;
  final MessageAttachment attachment;

  /// Draws a waveform for voice notes that didn't send one.
  final String messageId;
  final bool isMe;

  /// Who recorded it, for the photo.
  final User? author;
  final Color color;
  final Color metaColor;

  /// The message's time and ticks, at the bottom right.
  final Widget? footer;
  final VoidCallback onRetry;

  const VoiceNoteView({
    super.key,
    required this.file,
    required this.attachment,
    required this.messageId,
    required this.isMe,
    required this.color,
    required this.metaColor,
    required this.onRetry,
    this.author,
    this.footer,
  });

  @override
  State<VoiceNoteView> createState() => _VoiceNoteViewState();
}

class _VoiceNoteViewState extends State<VoiceNoteView> {
  /// One voice note plays at a time.
  static _VoiceNoteViewState? _playing;

  static const _speeds = [1.0, 1.5, 2.0];

  AudioPlayer? _player;
  final _subscriptions = <StreamSubscription<Object?>>[];
  File? _file;
  bool _failed = false;
  bool _isPlaying = false;
  Duration _position = Duration.zero;
  Duration? _length;
  double _speed = 1;

  /// While a finger is on the waveform: where it is, 0–1.
  double? _dragging;

  late List<int> _bars = _barsFor(widget);

  @override
  void initState() {
    super.initState();
    _wait();
  }

  @override
  void didUpdateWidget(VoiceNoteView old) {
    super.didUpdateWidget(old);
    if (old.file != widget.file) {
      _file = null;
      _failed = false;
      _wait();
    }
    if (old.attachment.waveform != widget.attachment.waveform) {
      _bars = _barsFor(widget);
    }
  }

  @override
  void dispose() {
    if (_playing == this) _playing = null;
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    _player?.dispose();
    super.dispose();
  }

  Future<void> _wait() async {
    final future = widget.file;
    try {
      final file = await future;
      if (mounted && future == widget.file) setState(() => _file = file);
    } on Object catch (e) {
      debugPrint('Voice note not ready: $e');
      if (mounted && future == widget.file) setState(() => _failed = true);
    }
  }

  Duration? get _total =>
      _length ??
      (widget.attachment.durationSeconds == null
          ? null
          : Duration(seconds: widget.attachment.durationSeconds!));

  Future<AudioPlayer?> _ready() async {
    final existing = _player;
    if (existing != null) return existing;
    final file = _file;
    if (file == null) return null;
    final player = AudioPlayer();
    _player = player;
    final length = await player.setFilePath(file.path);
    _subscriptions
      ..add(
        player.positionStream.listen((position) {
          if (mounted && _dragging == null) {
            setState(() => _position = position);
          }
        }),
      )
      ..add(
        player.playerStateStream.listen((state) async {
          if (state.processingState == ProcessingState.completed) {
            await player.pause();
            await player.seek(Duration.zero);
            if (mounted) setState(() => _position = Duration.zero);
          }
          if (mounted) setState(() => _isPlaying = player.playing);
        }),
      );
    await player.setSpeed(_speed);
    if (mounted && length != null && length > Duration.zero) {
      setState(() => _length = length);
    }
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
      if (player == null) return;
      if (player.playing) {
        await player.pause();
      } else {
        final other = _playing;
        if (other != null && other != this) await other._player?.pause();
        _playing = this;
        unawaited(player.play());
      }
    } on Object catch (e) {
      debugPrint('Voice note failed: $e');
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _nextSpeed() async {
    final next = _speeds[(_speeds.indexOf(_speed) + 1) % _speeds.length];
    setState(() => _speed = next);
    await _player?.setSpeed(next);
  }

  void _drag(double fraction) =>
      setState(() => _dragging = fraction.clamp(0.0, 1.0));

  Future<void> _seekTo(double fraction) async {
    setState(() => _dragging = null);
    try {
      final player = await _ready();
      final total = _length ?? _total;
      if (player == null || total == null) return;
      final to = total * fraction.clamp(0.0, 1.0);
      setState(() => _position = to);
      await player.seek(to);
    } on Object catch (e) {
      debugPrint('Seeking failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = _total;
    final progress =
        _dragging ??
        (total == null || total.inMilliseconds == 0
            ? 0.0
            : (_position.inMilliseconds / total.inMilliseconds).clamp(
                0.0,
                1.0,
              ));
    final started = _isPlaying || _position > Duration.zero;
    final shown = _dragging != null && total != null
        ? total * _dragging!
        : started
        ? _position
        : total ?? Duration.zero;
    final accent = widget.isMe
        ? Colors.white
        : Theme.of(context).colorScheme.primary;

    final side = SizedBox(
      width: 52,
      height: 52,
      child: started
          ? Center(
              child: _SpeedButton(
                speed: _speed,
                color: widget.color,
                onTap: _nextSpeed,
              ),
            )
          : _Photo(author: widget.author, isMe: widget.isMe),
    );

    final player = Expanded(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              double at(Offset position) => position.dx / width;
              return GestureDetector(
                key: const ValueKey('voice-waveform'),
                behavior: HitTestBehavior.opaque,
                onTapUp: (details) => _seekTo(at(details.localPosition)),
                onHorizontalDragStart: (details) =>
                    _drag(at(details.localPosition)),
                onHorizontalDragUpdate: (details) =>
                    _drag(at(details.localPosition)),
                onHorizontalDragEnd: (_) => _seekTo(_dragging ?? progress),
                onHorizontalDragCancel: () => setState(() => _dragging = null),
                child: SizedBox(
                  height: 30,
                  width: width,
                  child: CustomPaint(
                    painter: _Waveform(
                      bars: _bars,
                      progress: progress,
                      played: widget.color,
                      unplayed: widget.color.withValues(alpha: 0.35),
                      thumb: accent,
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Text(
                _failed ? "Couldn't play" : formatDuration(shown),
                style: TextStyle(
                  color: widget.metaColor,
                  fontSize: 11,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const Spacer(),
              ?widget.footer,
            ],
          ),
        ],
      ),
    );

    final button = SizedBox(
      width: 40,
      height: 52,
      child: _file == null && !_failed
          ? Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: widget.color,
                ),
              ),
            )
          : IconButton(
              onPressed: _toggle,
              padding: EdgeInsets.zero,
              color: widget.color,
              tooltip: _failed
                  ? 'Try again'
                  : _isPlaying
                  ? 'Pause'
                  : 'Play',
              icon: Icon(
                _failed
                    ? Icons.refresh_rounded
                    : _isPlaying
                    ? Icons.pause_rounded
                    : Icons.play_arrow_rounded,
                size: 34,
              ),
            ),
    );

    return SizedBox(
      width: 268,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(2, 0, 4, 0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: widget.isMe
              ? [
                  button,
                  const SizedBox(width: 4),
                  player,
                  const SizedBox(width: 10),
                  side,
                ]
              : [
                  side,
                  const SizedBox(width: 8),
                  button,
                  const SizedBox(width: 4),
                  player,
                ],
        ),
      ),
    );
  }

  /// The recorded waveform, or a steady made-up one for voice notes from
  /// apps that don't send it.
  static List<int> _barsFor(VoiceNoteView widget) {
    final recorded = widget.attachment.waveform;
    if (recorded != null && recorded.isNotEmpty) {
      return resampleWaveform(recorded, bars: _barCount);
    }
    final random = math.Random(widget.messageId.hashCode);
    var level = 40.0;
    return [
      for (var i = 0; i < _barCount; i++)
        (level = (level + random.nextDouble() * 50 - 25).clamp(12, 95)).round(),
    ];
  }

  static const _barCount = 36;
}

/// [levels] stretched or squeezed to [bars] bars, each the loudest of the
/// levels it covers.
List<int> resampleWaveform(List<int> levels, {required int bars}) {
  if (levels.isEmpty) return List.filled(bars, 0);
  return [
    for (var i = 0; i < bars; i++)
      () {
        final from = (i * levels.length / bars).floor();
        final to = math.max(from + 1, ((i + 1) * levels.length / bars).ceil());
        return levels
            .sublist(from, math.min(to, levels.length))
            .reduce(math.max);
      }(),
  ];
}

class _Waveform extends CustomPainter {
  final List<int> bars;
  final double progress;
  final Color played;
  final Color unplayed;
  final Color thumb;

  const _Waveform({
    required this.bars,
    required this.progress,
    required this.played,
    required this.unplayed,
    required this.thumb,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty) return;
    final step = size.width / bars.length;
    final barWidth = math.max(2.0, step * 0.55);
    final paint = Paint()..strokeCap = StrokeCap.round;
    final middle = size.height / 2;
    for (var i = 0; i < bars.length; i++) {
      final x = step * i + step / 2;
      final height = math.max(3.0, size.height * 0.9 * bars[i] / 100);
      paint
        ..color = (i + 0.5) / bars.length <= progress ? played : unplayed
        ..strokeWidth = barWidth;
      canvas.drawLine(
        Offset(x, middle - height / 2),
        Offset(x, middle + height / 2),
        paint,
      );
    }
    canvas.drawCircle(
      Offset((size.width * progress).clamp(6, size.width - 6), middle),
      6.5,
      Paint()..color = thumb,
    );
  }

  @override
  bool shouldRepaint(_Waveform old) =>
      old.progress != progress ||
      old.bars != bars ||
      old.played != played ||
      old.thumb != thumb;
}

/// Who recorded the voice note, with a mic on their photo.
class _Photo extends StatelessWidget {
  final User? author;
  final bool isMe;

  const _Photo({required this.author, required this.isMe});

  @override
  Widget build(BuildContext context) {
    final user = author;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (user != null)
          Avatar(user: user, size: 52, showOnline: false)
        else
          CircleAvatar(
            radius: 26,
            backgroundColor: Colors.grey.shade400,
            child: const Icon(Icons.person_rounded, color: Colors.white),
          ),
        Positioned(
          right: isMe ? null : -2,
          left: isMe ? -2 : null,
          bottom: -2,
          child: Icon(
            Icons.mic_rounded,
            size: 20,
            color: isMe ? Colors.white : AppColors.accent,
            shadows: const [Shadow(blurRadius: 3, color: Colors.black26)],
          ),
        ),
      ],
    );
  }
}

class _SpeedButton extends StatelessWidget {
  final double speed;
  final Color color;
  final VoidCallback onTap;

  const _SpeedButton({
    required this.speed,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final label = speed == speed.roundToDouble()
        ? '${speed.round()}×'
        : '$speed×';
    return Material(
      color: color.withValues(alpha: 0.18),
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Text(
            label,
            key: const ValueKey('voice-speed'),
            style: TextStyle(
              color: color,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}
