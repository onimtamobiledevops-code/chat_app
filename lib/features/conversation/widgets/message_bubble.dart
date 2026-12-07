import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../data/models/models.dart';
import '../../../shared/widgets/status_ticks.dart';
import 'attachment_view.dart';

class MessageBubble extends StatelessWidget {
  final Message message;
  final double fontSize;
  final bool isFirstInGroup;
  final bool isLastInGroup;

  /// In groups: the sender's name above their first message.
  final bool showSender;

  /// Tapping a message that failed to send.
  final VoidCallback? onRetry;

  /// Opens the message's actions: react, reply, edit, delete, …
  final VoidCallback? onLongPress;

  /// A name for a user id, e.g. "You" or "Nimal", for reply quotes and
  /// reactions.
  final String Function(String? userId)? nameOf;

  /// The signed-in user, to show which reaction is theirs.
  final String? myId;

  /// Tapping a reaction: toggles that emoji for the user.
  final ValueChanged<String>? onReact;

  const MessageBubble({
    super.key,
    required this.message,
    this.fontSize = 15,
    this.isFirstInGroup = true,
    this.isLastInGroup = true,
    this.showSender = false,
    this.onRetry,
    this.onLongPress,
    this.nameOf,
    this.myId,
    this.onReact,
  });

  @override
  Widget build(BuildContext context) {
    if (message.kind == MessageKind.system) return _system(context);
    Widget bubble = _bubble(context);
    if (message.reactions.isNotEmpty) {
      bubble = Column(
        crossAxisAlignment: message.isMe
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [bubble, _reactions(context)],
      );
    }
    bubble = GestureDetector(onLongPress: onLongPress, child: bubble);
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

    final primary = Theme.of(context).colorScheme.primary;
    final textColor = isMe
        ? Colors.white
        : Theme.of(context).colorScheme.onSurface;
    final metaColor = isMe ? Colors.white70 : context.subtext;
    final hasFile = message.attachment != null && !muted;
    final hasMentions = message.mentions.any((m) => m.name.isNotEmpty);

    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: EdgeInsets.only(
          left: isMe ? 64 : 0,
          right: isMe ? 0 : 64,
          top: isFirstInGroup ? 8 : 2,
        ),
        padding: hasFile
            ? const EdgeInsets.fromLTRB(6, 6, 6, 6)
            : const EdgeInsets.fromLTRB(14, 10, 12, 8),
        decoration: BoxDecoration(
          gradient: isMe
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [primary, Color.lerp(primary, Colors.black, 0.22)!],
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
            if (message.isForwarded && !muted)
              _padded(
                hasFile,
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.shortcut_rounded, size: 14, color: metaColor),
                    const SizedBox(width: 4),
                    Text(
                      'Forwarded',
                      style: TextStyle(
                        color: metaColor,
                        fontSize: 12,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ],
                ),
              ),
            if (showSender && !isMe && message.senderName != null)
              _padded(
                hasFile,
                Text(
                  message.senderName!,
                  style: TextStyle(
                    color: primary,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            if (message.replyTo != null && !muted)
              _ReplyQuote(
                reply: message.replyTo!,
                name: nameOf?.call(message.replyTo!.senderId),
                isMe: isMe,
                textColor: textColor,
                metaColor: metaColor,
              ),
            if (hasFile) ...[
              AttachmentView(
                key: ValueKey('file-${message.id}'),
                message: message,
                textColor: textColor,
                metaColor: metaColor,
              ),
              const SizedBox(height: 4),
            ],
            _padded(
              hasFile,
              Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.end,
                spacing: 8,
                children: [
                  if (message.text.isNotEmpty && !muted && hasMentions)
                    Text.rich(
                      TextSpan(
                        children: mentionSpans(
                          message.text,
                          message.mentions,
                          myId: myId,
                          mention: TextStyle(
                            color: isMe
                                ? const Color(0xFFB3E5FC)
                                : AppColors.accent,
                            fontWeight: FontWeight.w600,
                          ),
                          me: TextStyle(
                            color: isMe ? Colors.white : primary,
                            fontWeight: FontWeight.w700,
                            backgroundColor: (isMe ? Colors.white : primary)
                                .withValues(alpha: 0.16),
                          ),
                        ),
                      ),
                      style: TextStyle(
                        color: textColor,
                        fontSize: fontSize,
                        height: 1.3,
                      ),
                    )
                  else if (message.text.isNotEmpty)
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
                        if (message.isEdited && !muted)
                          Text(
                            'edited · ',
                            style: TextStyle(color: metaColor, fontSize: 11),
                          ),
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
            ),
          ],
        ),
      ),
    );
  }

  /// Text next to a photo keeps the bubble's usual padding.
  static Widget _padded(bool hasFile, Widget child) => hasFile
      ? Padding(padding: const EdgeInsets.fromLTRB(8, 2, 6, 2), child: child)
      : child;

  /// One chip per emoji, with a count; the user's own is highlighted.
  Widget _reactions(BuildContext context) {
    final counts = <String, int>{};
    for (final reaction in message.reactions) {
      counts[reaction.emoji] = (counts[reaction.emoji] ?? 0) + 1;
    }
    final mine = {
      for (final reaction in message.reactions)
        if (reaction.userId == myId) reaction.emoji,
    };
    final primary = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: EdgeInsets.only(
        top: 2,
        left: message.isMe ? 64 : 8,
        right: message.isMe ? 8 : 64,
      ),
      child: Wrap(
        spacing: 4,
        runSpacing: 4,
        children: [
          for (final MapEntry(key: emoji, value: count) in counts.entries)
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onReact == null ? null : () => onReact!(emoji),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: context.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: mine.contains(emoji)
                        ? primary
                        : context.subtext.withValues(alpha: 0.25),
                  ),
                ),
                child: Text(
                  count > 1 ? '$emoji $count' : emoji,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The message a reply quotes, inside the reply's bubble.
class _ReplyQuote extends StatelessWidget {
  final ReplyTo reply;
  final String? name;
  final bool isMe;
  final Color textColor;
  final Color metaColor;

  const _ReplyQuote({
    required this.reply,
    required this.name,
    required this.isMe,
    required this.textColor,
    required this.metaColor,
  });

  @override
  Widget build(BuildContext context) {
    final accent = isMe ? Colors.white : Theme.of(context).colorScheme.primary;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(8, 6, 10, 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border(left: BorderSide(color: accent, width: 3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (name != null)
            Text(
              name!,
              style: TextStyle(
                color: accent,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          Text(
            reply.preview.isEmpty ? 'Message' : reply.preview,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: metaColor, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

/// [text] with each "@Name" of [mentions] in [mention] style, or [me]
/// for the signed-in user.
List<InlineSpan> mentionSpans(
  String text,
  List<Mention> mentions, {
  required TextStyle mention,
  required TextStyle me,
  String? myId,
}) {
  final named = <String, String>{
    for (final m in mentions)
      if (m.name.isNotEmpty) '@${m.name}': m.userId,
  };
  if (named.isEmpty) return [TextSpan(text: text)];
  // Longest first, so "@Nimal Perera" wins over "@Nimal".
  final names = named.keys.toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  final pattern = RegExp(names.map(RegExp.escape).join('|'));
  final spans = <InlineSpan>[];
  var at = 0;
  for (final match in pattern.allMatches(text)) {
    if (match.start > at) {
      spans.add(TextSpan(text: text.substring(at, match.start)));
    }
    final userId = named[match.group(0)];
    spans.add(
      TextSpan(
        text: match.group(0),
        style: userId != null && userId == myId ? me : mention,
      ),
    );
    at = match.end;
  }
  if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
  return spans;
}
