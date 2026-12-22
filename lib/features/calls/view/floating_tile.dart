import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// The small picture over a video call, e.g. this phone's camera, as on
/// WhatsApp: drag it anywhere and it settles in the nearest corner (or
/// the one it was flicked toward); a tap does [onTap].
///
/// Fills its parent, which is the area it can move in.
class FloatingTile extends StatefulWidget {
  const FloatingTile({
    super.key,
    required this.child,
    this.onTap,
    this.corner = Alignment.topRight,
  });

  static const size = Size(112, 160);

  /// From the edges of the area.
  static const margin = 16.0;

  final Widget child;
  final VoidCallback? onTap;

  /// Where it starts: one of the four corners.
  final Alignment corner;

  @override
  State<FloatingTile> createState() => _FloatingTileState();
}

class _FloatingTileState extends State<FloatingTile> {
  /// Where it rests: one of the four corners.
  late Alignment _corner = widget.corner;

  /// Its top left while a finger moves it.
  Offset? _dragged;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, area) {
      const size = FloatingTile.size, margin = FloatingTile.margin;
      final maxX = max(0.0, area.maxWidth - size.width);
      final maxY = max(0.0, area.maxHeight - size.height);
      Offset cornerAt(Alignment corner) => Offset(
        (corner.x < 0 ? margin : maxX - margin).clamp(0.0, maxX),
        (corner.y < 0 ? margin : maxY - margin).clamp(0.0, maxY),
      );
      final at = _dragged ?? cornerAt(_corner);
      final radius = BorderRadius.circular(16);
      return Stack(
        children: [
          AnimatedPositioned(
            // It follows the finger, then glides to its corner.
            duration: _dragged == null
                ? const Duration(milliseconds: 250)
                : Duration.zero,
            curve: Curves.easeOutCubic,
            left: at.dx,
            top: at.dy,
            width: size.width,
            height: size.height,
            child: GestureDetector(
              key: const ValueKey('floating-tile'),
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              // Stays under the finger from the first touch.
              dragStartBehavior: DragStartBehavior.down,
              onPanStart: (_) => setState(() => _dragged = at),
              onPanUpdate: (details) => setState(() {
                final from = _dragged ?? at;
                _dragged = Offset(
                  (from.dx + details.delta.dx).clamp(0.0, maxX),
                  (from.dy + details.delta.dy).clamp(0.0, maxY),
                );
              }),
              onPanEnd: (details) => setState(() {
                // A flick carries on toward where it was thrown.
                final to =
                    (_dragged ?? at) + details.velocity.pixelsPerSecond * 0.2;
                _corner = Alignment(
                  to.dx + size.width / 2 < area.maxWidth / 2 ? -1 : 1,
                  to.dy + size.height / 2 < area.maxHeight / 2 ? -1 : 1,
                );
                _dragged = null;
              }),
              onPanCancel: () => setState(() => _dragged = null),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: radius,
                  color: Colors.black,
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black45,
                      blurRadius: 12,
                      offset: Offset(0, 4),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: radius,
                  // LiveKit puts pinch-to-zoom and tap-to-focus on this
                  // phone's own camera. Here they'd win every tap and drag
                  // (a drag only got through after holding still).
                  child: IgnorePointer(child: widget.child),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}
