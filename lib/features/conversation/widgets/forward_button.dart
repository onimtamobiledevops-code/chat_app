import 'package:flutter/material.dart';

/// [child], a photo, video or document bubble, with WhatsApp's round
/// forward button in the empty space beside it: left of the user's own,
/// right of others'.
class ForwardGutter extends StatelessWidget {
  /// The empty space bubbles leave on their other side.
  static const width = 64.0;

  final bool isMe;
  final VoidCallback onForward;
  final Widget child;

  const ForwardGutter({
    super.key,
    required this.isMe,
    required this.onForward,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final gutter = SizedBox(
      width: width,
      child: Align(
        alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: ForwardButton(onPressed: onForward),
        ),
      ),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isMe) gutter,
        Flexible(child: child),
        if (!isMe) gutter,
      ],
    );
  }
}

class ForwardButton extends StatelessWidget {
  final VoidCallback onPressed;

  const ForwardButton({super.key, required this.onPressed});

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'Forward',
    child: Material(
      color: Colors.black.withValues(alpha: 0.3),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onPressed,
        child: const SizedBox.square(
          dimension: 36,
          child: Icon(Icons.shortcut_rounded, color: Colors.white, size: 20),
        ),
      ),
    ),
  );
}
