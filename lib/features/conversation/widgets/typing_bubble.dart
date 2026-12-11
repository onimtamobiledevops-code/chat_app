import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';

/// WhatsApp-style incoming typing bubble with three animated dots.
class TypingBubble extends StatefulWidget {
  final List<String> typists;
  final bool isGroup;
  final bool animate;

  const TypingBubble({
    super.key,
    this.typists = const [],
    this.isGroup = false,
    this.animate = true,
  });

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

  String? get _senderLabel {
    if (!widget.isGroup || widget.typists.isEmpty) return null;
    return switch (widget.typists) {
      [final one] => one,
      [final one, final two] => '$one, $two',
      _ => '${widget.typists.first} +${widget.typists.length - 1}',
    };
  }

  @override
  Widget build(BuildContext context) {
    final sender = _senderLabel;
    final dotBase = Theme.of(context).colorScheme.onSurface;
    final primary = Theme.of(context).colorScheme.primary;

    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(top: 8, right: 48),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: context.incomingBubble,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(20),
              topRight: Radius.circular(20),
              bottomRight: Radius.circular(20),
              bottomLeft: Radius.circular(6),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(
                  alpha: context.isDark ? 0 : 0.04,
                ),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (sender != null) ...[
                Text(
                  sender,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: primary,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
              ],
              AnimatedBuilder(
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
