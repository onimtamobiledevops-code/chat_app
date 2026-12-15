import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// One line that slides in each time it changes. If it's too long for its
/// place it then slides along once, to show its end, as on WhatsApp: the
/// time is the part of "last seen today at 9:41 AM" people look for.
class SlidingText extends StatefulWidget {
  final String text;

  /// What the line can do without, if it starts with it, e.g. "last seen ":
  /// when the line is too long this slides away whole, so it doesn't stop in
  /// the middle of a word.
  final String lead;
  final TextStyle? style;

  const SlidingText(this.text, {super.key, this.lead = '', this.style});

  @override
  State<SlidingText> createState() => _SlidingTextState();
}

class _SlidingTextState extends State<SlidingText> {
  /// The first text waits for the screen it's on to open.
  bool _opening = true;

  @override
  void didUpdateWidget(SlidingText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) _opening = false;
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      return Text(
        widget.text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: widget.style,
      );
    }
    return _Line(
      widget.text,
      key: ValueKey(widget.text),
      lead: widget.text.startsWith(widget.lead) ? widget.lead.length : 0,
      style: widget.style,
      wait: _opening ? const Duration(milliseconds: 400) : Duration.zero,
    );
  }
}

class _Line extends StatefulWidget {
  final String text;

  /// How many of its first letters can slide away.
  final int lead;
  final TextStyle? style;

  /// How long until it slides in.
  final Duration wait;

  const _Line(
    this.text, {
    super.key,
    required this.lead,
    this.style,
    required this.wait,
  });

  @override
  State<_Line> createState() => _LineState();
}

class _LineState extends State<_Line> with TickerProviderStateMixin {
  static const _enterTime = Duration(milliseconds: 300);

  /// How far from the right it comes in.
  static const _enterFrom = 28.0;

  /// Time to read its start before it slides along.
  static const _readTime = Duration(milliseconds: 1200);
  static const _pixelsPerSecond = 40.0;

  /// A side where it's cut off fades out over this much.
  static const _fade = 12.0;

  late final _enter = AnimationController(
    vsync: this,
    duration: widget.wait + _enterTime,
  );
  late final Animation<double> _entered = CurvedAnimation(
    parent: _enter,
    curve: Interval(
      widget.wait.inMilliseconds / _enter.duration!.inMilliseconds,
      1,
      curve: Curves.easeOutCubic,
    ),
  );
  late final _along = AnimationController(vsync: this);
  final _text = GlobalKey();

  /// How much of the line doesn't fit, and how far it slides to show its
  /// end: at least that.
  double _hidden = 0;
  double _distance = 0;

  @override
  void initState() {
    super.initState();
    _enter
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) _slideAlong();
      })
      ..forward();
  }

  @override
  void dispose() {
    _enter.dispose();
    _along.dispose();
    super.dispose();
  }

  /// Laid out, or its place got wider or narrower.
  bool _onMetrics(ScrollMetricsNotification notification) {
    final hidden = notification.metrics.maxScrollExtent;
    if (mounted && hidden != _hidden) {
      setState(() {
        _hidden = hidden;
        _distance = hidden <= 0 ? 0 : math.max(hidden, _leadWidth);
      });
      if (_enter.isCompleted) _slideAlong();
    }
    return true;
  }

  double get _leadWidth {
    final text = _text.currentContext?.findRenderObject();
    if (widget.lead == 0 || text is! RenderParagraph) return 0;
    return text
        .getOffsetForCaret(TextPosition(offset: widget.lead), Rect.zero)
        .dx;
  }

  void _slideAlong() {
    if (_distance <= 0) return _along.reset();
    _along
      ..duration =
          _readTime +
          Duration(milliseconds: (_distance / _pixelsPerSecond * 1000).round())
      ..forward(from: 0);
  }

  /// How far it has slid along.
  double get _slid {
    final duration = _along.duration;
    if (duration == null) return 0;
    final slide = Interval(
      _readTime.inMilliseconds / duration.inMilliseconds,
      1,
      curve: Curves.easeInOut,
    );
    return _distance * slide.transform(_along.value);
  }

  Shader _fadeCutOff(Rect bounds, double slid) {
    // Not where the line starts or ends, nor where its lead ends.
    final beforeStart = _distance > _hidden
        ? math.min(slid, _distance - slid)
        : slid;
    Color side(double cutOff) =>
        Color.fromRGBO(0, 0, 0, 1 - (cutOff / _fade).clamp(0, 1).toDouble());
    final width = math.min(_fade / math.max(bounds.width, 1), 0.25);
    return LinearGradient(
      colors: [
        side(beforeStart),
        Colors.black,
        Colors.black,
        side(_hidden - slid),
      ],
      stops: [0, width, 1 - width, 1],
    ).createShader(bounds);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([_enter, _along]),
      builder: (context, text) {
        final slid = _slid;
        return Opacity(
          opacity: _entered.value,
          child: Transform.translate(
            offset: Offset(_enterFrom * (1 - _entered.value), 0),
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (bounds) => _fadeCutOff(bounds, slid),
              child: NotificationListener<ScrollMetricsNotification>(
                onNotification: _onMetrics,
                // Never scrolled: it lets the line be as long as it is, cuts
                // it off at its place, and tells by how much.
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  physics: const NeverScrollableScrollPhysics(),
                  child: Transform.translate(
                    offset: Offset(-slid, 0),
                    child: text,
                  ),
                ),
              ),
            ),
          ),
        );
      },
      child: Text(
        widget.text,
        key: _text,
        maxLines: 1,
        softWrap: false,
        style: widget.style,
      ),
    );
  }
}
