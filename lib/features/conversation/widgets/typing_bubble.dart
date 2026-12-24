import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/models.dart';
import '../../../shared/widgets/avatar.dart';

/// WhatsApp-style incoming typing bubble with three animated dots. In a
/// group, the photos of who's typing come first, overlapping.
class TypingBubble extends StatefulWidget {
  /// Who's typing, for their photos: empty in a 1:1 chat.
  final List<User> people;
  final bool animate;

  /// Photos shown at most; the rest are a "+N".
  static const maxFaces = 3;

  const TypingBubble({super.key, this.people = const [], this.animate = true});

  @override
  State<TypingBubble> createState() => _TypingBubbleState();
}

class _TypingBubbleState extends State<TypingBubble>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(TypingBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animate != widget.animate) {
      _syncAnimation();
    }
  }

  void _syncAnimation() {
    final disabled = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final shouldRun = widget.animate && !disabled;
    if (shouldRun && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!shouldRun && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dotBase = Theme.of(context).colorScheme.onSurface;
    final people = widget.people;

    final bubble = Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: context.incomingBubble,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: context.isDark ? 0 : 0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: AnimatedBuilder(
        animation: _controller,
        builder: (_, _) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < 3; i++) ...[
              if (i > 0) const SizedBox(width: 5),
              _dot(dotBase, i),
            ],
          ],
        ),
      ),
    );

    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(top: 8, right: 48),
        child: Semantics(
          label: switch (people) {
            [] => 'Typing',
            [final one] => '${one.name} is typing',
            _ => '${people.length} people are typing',
          },
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (people.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: _Faces(people: people),
                ),
                const SizedBox(width: 6),
              ],
              bubble,
            ],
          ),
        ),
      ),
    );
  }

  Widget _dot(Color baseColor, int index) {
    const window = 0.55;
    final shifted = (_controller.value - index * 0.16) % 1.0;
    final pulse = widget.animate && shifted < window
        ? math.sin(shifted / window * math.pi)
        : 0.0;
    return Transform.translate(
      offset: Offset(0, -4.0 * pulse),
      child: Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          color: baseColor.withValues(alpha: 0.38 + 0.44 * pulse),
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

/// Small photos of [people], overlapping left to right, as WhatsApp shows
/// who's typing in a group.
class _Faces extends StatelessWidget {
  final List<User> people;

  const _Faces({required this.people});

  /// The same size as the photo beside a group member's messages.
  static const size = 26.0;
  static const ring = 1.5;

  @override
  Widget build(BuildContext context) {
    final more = people.length - TypingBubble.maxFaces;
    final shown = more > 0
        ? people.take(TypingBubble.maxFaces - 1).toList()
        : people;
    final faces = <Widget>[
      for (final person in shown)
        Avatar(user: person, size: size, showOnline: false),
      if (more > 0)
        Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: context.incomingBubble,
            shape: BoxShape.circle,
          ),
          child: Text(
            '+${more + 1}',
            style: TextStyle(
              color: context.subtext,
              fontSize: 10,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
    ];
    // Each one sits over the one before, with a thin ring of the chat's
    // background between them.
    const step = size * 0.62;
    const outer = size + ring * 2;
    return SizedBox(
      width: outer + step * (faces.length - 1),
      height: outer,
      child: Stack(
        children: [
          for (var i = 0; i < faces.length; i++)
            Positioned(
              left: step * i,
              child: Container(
                padding: const EdgeInsets.all(ring),
                decoration: BoxDecoration(
                  color: Theme.of(context).scaffoldBackgroundColor,
                  shape: BoxShape.circle,
                ),
                child: faces[i],
              ),
            ),
        ],
      ),
    );
  }
}
