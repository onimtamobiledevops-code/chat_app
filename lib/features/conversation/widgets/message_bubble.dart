import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../data/models/models.dart';
import '../../../shared/widgets/status_ticks.dart';

class MessageBubble extends StatelessWidget {
  final Message message;
  final double fontSize;
  final bool isFirstInGroup;
  final bool isLastInGroup;

  /// In groups: the sender's name above their first message.
  final bool showSender;

  /// Tapping a message that failed to send.
  final VoidCallback? onRetry;

  const MessageBubble({
    super.key,
    required this.message,
    this.fontSize = 15,
    this.isFirstInGroup = true,
    this.isLastInGroup = true,
    this.showSender = false,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    if (message.kind == MessageKind.system) return _system(context);
    final bubble = _bubble(context);
    if (message.status != MessageStatus.failed) return bubble;
    return GestureDetector(
      onTap: onRetry,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          bubble,
          Padding(
            padding: const EdgeInsets.only(top: 2, right: 4),
            child: Text(
              'Not sent. Tap to try again.',
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _system(BuildContext context) => Center(
    child: Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: context.surface.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        message.text,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 12, color: context.subtext),
      ),
    ),
  );

  Widget _bubble(BuildContext context) {
    final isMe = message.isMe;
    final muted =
        message.kind == MessageKind.deleted ||
        message.kind == MessageKind.locked;
    const r = Radius.circular(20);
    const small = Radius.circular(6);

    final radius = BorderRadius.only(
      topLeft: isMe || isFirstInGroup ? r : small,
      bottomLeft: isMe || isLastInGroup ? r : small,
      topRight: !isMe || isFirstInGroup ? r : small,
      bottomRight: !isMe || isLastInGroup ? r : small,
    );

    final textColor = isMe
        ? Colors.white
        : Theme.of(context).colorScheme.onSurface;
    final metaColor = isMe ? Colors.white70 : context.subtext;

    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: EdgeInsets.only(
          left: isMe ? 64 : 0,
          right: isMe ? 0 : 64,
          top: isFirstInGroup ? 8 : 2,
        ),
        padding: const EdgeInsets.fromLTRB(14, 10, 12, 8),
        decoration: BoxDecoration(
          gradient: isMe
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Theme.of(context).colorScheme.primary,
                    Color.lerp(
                      Theme.of(context).colorScheme.primary,
                      Colors.black,
                      0.22,
                    )!,
                  ],
                )
              : null,
          color: isMe ? null : context.incomingBubble,
          borderRadius: radius,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: context.isDark ? 0 : 0.04),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (showSender && !isMe && message.senderName != null)
              Text(
                message.senderName!,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.primary,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.end,
              spacing: 8,
              children: [
                Text(
                  message.text,
                  style: TextStyle(
                    color: muted ? metaColor : textColor,
                    fontSize: fontSize,
                    fontStyle: muted ? FontStyle.italic : FontStyle.normal,
                    height: 1.3,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        formatClock(message.time),
                        style: TextStyle(color: metaColor, fontSize: 11),
                      ),
                      if (isMe) ...[
                        const SizedBox(width: 3),
                        StatusTicks(status: message.status, color: metaColor),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
