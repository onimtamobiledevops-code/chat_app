import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Swipe a message to the right to reply to it, as on WhatsApp: a reply
/// arrow shows up behind it, the phone ticks once far enough, and the
/// message springs back.
class SwipeToReply extends StatefulWidget {
  final Widget child;

  /// `null`: the message can't be replied to.
  final VoidCallback? onReply;

  const SwipeToReply({super.key, required this.child, this.onReply});

  /// How far to swipe before letting go replies.
  static const threshold = 64.0;

  @override
  State<SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<SwipeToReply>
    with SingleTickerProviderStateMixin {
  static const _max = 96.0;

  late final AnimationController _back;

  double _dx = 0;
  double _from = 0;
  bool _armed = false;

  @override
  void initState() {
    super.initState();
    _back = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    )..addListener(() => setState(() => _dx = _from * (1 - _back.value)));
  }

  @override
  void dispose() {
    _back.dispose();
    super.dispose();
  }

  void _update(DragUpdateDetails details) {
    _back.stop();
    // Harder to pull the further it goes.
    final pull = details.delta.dx * (1 - _dx / (_max * 1.4));
    setState(() => _dx = (_dx + pull).clamp(0.0, _max));
    final armed = _dx >= SwipeToReply.threshold;
    if (armed && !_armed) HapticFeedback.lightImpact();
    _armed = armed;
  }

  void _end([DragEndDetails? _]) {
    if (_armed) widget.onReply?.call();
    _armed = false;
    _from = _dx;
    _back.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.onReply == null) return widget.child;
    final shown = math.min(1.0, _dx / SwipeToReply.threshold);
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: _update,
      onHorizontalDragEnd: _end,
      onHorizontalDragCancel: _end,
      child: Stack(
        alignment: Alignment.centerLeft,
        children: [
          if (_dx > 0)
            Positioned(
              left: 4,
              child: Opacity(
                opacity: shown,
                child: Transform.scale(
                  scale: 0.6 + 0.4 * shown,
                  child: Container(
                    key: const ValueKey('swipe-reply'),
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.black.withValues(alpha: 0.18),
                    ),
                    child: const Icon(
                      Icons.reply_rounded,
                      color: Colors.white,
                      size: 20,
                    ),
                  ),
                ),
              ),
            ),
          Transform.translate(offset: Offset(_dx, 0), child: widget.child),
        ],
      ),
    );
  }
}
