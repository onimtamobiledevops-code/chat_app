import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/models.dart';

/// The view once mark, as on WhatsApp: a "1" in a ring, broken at the top
/// right. [opened]: a dotted ring, without the "1".
class ViewOnceMark extends StatelessWidget {
  final double size;
  final Color color;
  final bool opened;

  const ViewOnceMark({
    super.key,
    this.size = 18,
    required this.color,
    this.opened = false,
  });

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(
      size: Size.square(size),
      painter: _MarkPainter(color: color, opened: opened),
    ),
  );
}

class _MarkPainter extends CustomPainter {
  final Color color;
  final bool opened;

  const _MarkPainter({required this.color, required this.opened});

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    final stroke = math.max(1.2, side * 0.1);
    final ring = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: (side - stroke) / 2,
    );
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    const start = -math.pi / 2;

    if (opened) {
      // Dotted all round.
      const dots = 10;
      for (var i = 0; i < dots; i++) {
        canvas.drawArc(
          ring,
          start + i * 2 * math.pi / dots,
          0.32,
          false,
          paint,
        );
      }
      return;
    }
    // Three quarters whole, then a few dashes back to the top.
    canvas.drawArc(ring, 0, 1.5 * math.pi, false, paint);
    for (var i = 0; i < 3; i++) {
      canvas.drawArc(ring, start + 0.1 + i * 0.5, 0.22, false, paint);
    }
    // The "1", drawn rather than written, so it's the same in any font.
    final c = size.center(Offset.zero);
    final top = c + Offset(side * 0.04, -side * 0.24);
    canvas
      ..drawLine(top, c + Offset(side * 0.04, side * 0.24), paint)
      ..drawLine(top, c + Offset(-side * 0.11, -side * 0.12), paint);
  }

  @override
  bool shouldRepaint(_MarkPainter old) =>
      old.color != color || old.opened != opened;
}

/// A view once message in the chat, as on WhatsApp: its mark and what it
/// is ("Photo"), or "Opened". Never its content: someone else's opens full
/// screen when tapped, once.
class ViewOnceCard extends StatefulWidget {
  final Message message;
  final Color textColor;
  final Color metaColor;

  /// The time and ticks.
  final Widget meta;

  /// Opens someone else's, not yet opened.
  final Future<void> Function()? onOpen;

  const ViewOnceCard({
    super.key,
    required this.message,
    required this.textColor,
    required this.metaColor,
    required this.meta,
    this.onOpen,
  });

  @override
  State<ViewOnceCard> createState() => _ViewOnceCardState();
}

class _ViewOnceCardState extends State<ViewOnceCard> {
  bool _opening = false;

  Future<void> _open() async {
    final onOpen = widget.onOpen;
    if (onOpen == null || _opening) return;
    setState(() => _opening = true);
    try {
      await onOpen();
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final message = widget.message;
    final viewOnce = message.viewOnce ?? const ViewOnce();
    final opened = viewOnce.opened;
    final canOpen = !message.isMe && !opened && widget.onOpen != null;
    final primary = Theme.of(context).colorScheme.primary;
    final markColor = opened
        ? widget.metaColor
        : message.isMe
        ? Colors.white
        : primary;
    final kind = viewOnce.label.toLowerCase();
    final (title, subtitle) = opened
        ? ('Opened', 'View once $kind')
        : message.isMe
        ? (viewOnce.label, 'View once')
        : (viewOnce.label, 'Tap to view once');

    final card = Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 2, 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(
                dimension: 34,
                child: Center(
                  child: _opening
                      ? SizedBox.square(
                          dimension: 22,
                          child: CircularProgressIndicator(
                            key: const ValueKey('view-once-opening'),
                            strokeWidth: 2.4,
                            color: markColor,
                          ),
                        )
                      : ViewOnceMark(
                          size: 28,
                          color: markColor,
                          opened: opened,
                        ),
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: opened ? widget.metaColor : widget.textColor,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        fontStyle: opened ? FontStyle.italic : null,
                      ),
                    ),
                    Text(
                      _opening ? 'Opening…' : subtitle,
                      style: TextStyle(color: widget.metaColor, fontSize: 12),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 24),
            ],
          ),
          widget.meta,
        ],
      ),
    );

    return Semantics(
      button: canOpen,
      label: opened
          ? 'View once ${viewOnce.label.toLowerCase()}, opened'
          : 'View once ${viewOnce.label.toLowerCase()}',
      hint: canOpen ? 'Opens it once' : null,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: canOpen ? _open : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 180),
          child: card,
        ),
      ),
    );
  }
}

/// The view once switch beside a caption, a text or a voice message being
/// sent, as on WhatsApp: the mark, filled in while it's on.
class ViewOnceToggle extends StatelessWidget {
  final bool on;
  final ValueChanged<bool> onChanged;

  /// Over a photo or video: white. Otherwise the theme's.
  final bool onDark;

  const ViewOnceToggle({
    super.key,
    required this.on,
    required this.onChanged,
    this.onDark = false,
  });

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final off = onDark ? Colors.white : context.subtext;
    return Semantics(
      toggled: on,
      child: IconButton(
        key: const ValueKey('view-once-toggle'),
        tooltip: on ? 'View once: on' : 'View once',
        onPressed: () => onChanged(!on),
        icon: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: on ? primary : Colors.transparent,
          ),
          padding: const EdgeInsets.all(2),
          child: ViewOnceMark(size: 24, color: on ? Colors.white : off),
        ),
      ),
    );
  }
}

/// Above what's about to be sent while [ViewOnceToggle] is on: what that
/// means.
class ViewOnceNotice extends StatelessWidget {
  final Color color;

  const ViewOnceNotice({super.key, required this.color});

  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      ViewOnceMark(size: 16, color: color),
      const SizedBox(width: 6),
      Flexible(
        child: Text(
          "View once: it can be opened once, and isn't kept.",
          textAlign: TextAlign.center,
          style: TextStyle(color: color, fontSize: 12),
        ),
      ),
    ],
  );
}
