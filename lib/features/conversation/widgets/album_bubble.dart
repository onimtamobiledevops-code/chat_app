import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../data/models/models.dart';
import '../../../shared/widgets/status_ticks.dart';
import 'attachment_view.dart';
import 'formatted_text.dart';
import 'forward_button.dart';
import 'mark_icons.dart';
import 'message_actions.dart';

/// How many photos and videos sent together make an album, as on
/// WhatsApp.
const albumMinimum = 2;

/// Whether [message] can go in an album: a photo or video being sent or
/// sent, with no reply quote to show.
bool _fitsAlbum(Message message) {
  final attachment = message.attachment;
  return message.albumId != null &&
      message.kind == MessageKind.text &&
      message.status != MessageStatus.failed &&
      message.replyTo == null &&
      attachment != null &&
      attachment.canOpen &&
      (attachment.kind == AttachmentKind.image ||
          attachment.kind == AttachmentKind.video);
}

/// The chat's [messages] (oldest first) as the chat shows them: one
/// message a row, or [albumMinimum] or more photos and videos sent
/// together, next to each other, as one album.
List<List<Message>> albumRows(List<Message> messages) {
  final rows = <List<Message>>[];
  var i = 0;
  while (i < messages.length) {
    final album = messages[i].albumId;
    var end = i + 1;
    if (_fitsAlbum(messages[i])) {
      while (end < messages.length &&
          messages[end].albumId == album &&
          _fitsAlbum(messages[end])) {
        end++;
      }
    }
    if (end - i >= albumMinimum) {
      rows.add(messages.sublist(i, end));
    } else {
      for (var j = i; j < end; j++) {
        rows.add([messages[j]]);
      }
    }
    i = end;
  }
  return rows;
}

/// Photos and videos sent together, as WhatsApp shows them: two side by
/// side, three as one wide and two below, four or more as a square of four
/// with how many more there are on the last. Their captions and time go
/// underneath. Each opens, and long-presses, as its own message.
class AlbumBubble extends StatelessWidget {
  /// Oldest first.
  final List<Message> messages;

  /// The captions' size, as the user set it for messages.
  final double fontSize;
  final bool isFirstInGroup;
  final bool isLastInGroup;

  /// In groups: the sender's name above it.
  final bool showSender;

  /// Briefly lit up, e.g. after jumping to one of its messages.
  final bool highlighted;

  /// The signed-in user, to show which reaction is theirs.
  final String? myId;

  /// The user starred, or pinned, any of its photos.
  final bool starred;
  final bool pinned;

  /// A photo was tapped: opens the chat's photos at it.
  final ValueChanged<Message> onOpenPhoto;

  /// Opens that message's actions, with the tile's place on screen.
  final void Function(Message message, Rect anchor)? onLongPress;

  /// Tapped the reactions on a tile: who reacted.
  final ValueChanged<Message>? onShowReactions;

  /// Forwards them all, from a button beside the album as on WhatsApp.
  final VoidCallback? onForward;

  const AlbumBubble({
    super.key,
    required this.messages,
    required this.onOpenPhoto,
    this.fontSize = 15,
    this.isFirstInGroup = true,
    this.isLastInGroup = true,
    this.showSender = false,
    this.highlighted = false,
    this.myId,
    this.onLongPress,
    this.onShowReactions,
    this.onForward,
    this.starred = false,
    this.pinned = false,
  });

  static const _width = 260.0;
  static const _gap = 3.0;
  static const _padding = 3.0;

  /// The shape of [messages]' photos together, width over height.
  static double _shape(List<Message> messages) {
    var sum = 0.0;
    for (final message in messages) {
      sum += message.attachment?.aspectRatio ?? 1;
    }
    return sum / messages.length;
  }

  /// Its ticks: the least far any of them got.
  static MessageStatus statusOf(List<Message> messages) {
    var status = MessageStatus.read;
    for (final message in messages) {
      if (message.status.index < status.index) status = message.status;
    }
    return status;
  }

  @override
  Widget build(BuildContext context) {
    final first = messages.first;
    final isMe = first.isMe;
    const r = Radius.circular(16);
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
    final captions = [
      for (final message in messages)
        if (message.text.trim().isNotEmpty) message.text.trim(),
    ];

    Widget tile(int i, double width, double height, {int? more}) {
      final message = messages[i];
      return SizedBox(
        key: ValueKey('album-${message.id}'),
        width: width,
        height: height,
        child: _Tile(
          message: message,
          textColor: textColor,
          metaColor: metaColor,
          more: more,
          myId: myId,
          onOpenPhoto: () => onOpenPhoto(message),
          onLongPress: onLongPress == null
              ? null
              : (anchor) => onLongPress!(message, anchor),
          onShowReactions: onShowReactions == null
              ? null
              : () => onShowReactions!(message),
        ),
      );
    }

    Widget pair(int i, double cell, double height) => Row(
      children: [
        tile(i, cell, height),
        const SizedBox(width: _gap),
        tile(
          i + 1,
          cell,
          height,
          more: i == 2 && messages.length > 4 ? messages.length - 3 : null,
        ),
      ],
    );

    Widget grid(double width) {
      final cell = (width - _gap) / 2;
      return switch (messages.length) {
        // Tall photos stay tall, as WhatsApp shows two screenshots.
        2 => pair(0, cell, (cell / _shape(messages)).clamp(cell, 2 * cell)),
        3 => Column(
          children: [
            tile(0, width, cell),
            const SizedBox(height: _gap),
            pair(1, cell, cell),
          ],
        ),
        _ => Column(
          children: [
            pair(0, cell, cell),
            const SizedBox(height: _gap),
            pair(2, cell, cell),
          ],
        ),
      };
    }

    final meta = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (starred || pinned)
          MarkIcons(starred: starred, pinned: pinned, color: metaColor),
        Text(
          formatClock(messages.last.time),
          style: TextStyle(color: metaColor, fontSize: 11),
        ),
        if (isMe) ...[
          const SizedBox(width: 3),
          StatusTicks(status: statusOf(messages), color: metaColor),
        ],
      ],
    );

    final bubble = LayoutBuilder(
      builder: (context, constraints) {
        final width = math.min(_width, constraints.maxWidth - 2 * _padding);
        return Container(
          padding: const EdgeInsets.all(_padding),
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
                color: Colors.black.withValues(
                  alpha: context.isDark ? 0 : 0.04,
                ),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: SizedBox(
            width: width,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (showSender && !isMe && first.senderName != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(6, 2, 6, 4),
                    child: Text(
                      first.senderName!,
                      style: TextStyle(
                        color: primary,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                grid(width),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 6, 2),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: captions.isEmpty
                            ? const SizedBox.shrink()
                            : formattedText(
                                captions.join('\n'),
                                style: TextStyle(
                                  color: textColor,
                                  fontSize: fontSize,
                                  height: 1.3,
                                ),
                              ),
                      ),
                      const SizedBox(width: 8),
                      meta,
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    final onForward = this.onForward;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      color: highlighted ? primary.withValues(alpha: 0.16) : Colors.transparent,
      child: Align(
        alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
        child: Padding(
          padding: EdgeInsets.only(
            left: isMe && onForward == null ? ForwardGutter.width : 0,
            right: !isMe && onForward == null ? ForwardGutter.width : 0,
            top: isFirstInGroup ? 8 : 2,
          ),
          child: onForward == null
              ? bubble
              : ForwardGutter(isMe: isMe, onForward: onForward, child: bubble),
        ),
      ),
    );
  }
}

/// One photo or video of an album, with its reactions and, while it's
/// being sent, a spinner.
class _Tile extends StatelessWidget {
  final Message message;
  final Color textColor;
  final Color metaColor;

  /// On the fourth tile: how many aren't shown in full.
  final int? more;
  final String? myId;
  final VoidCallback onOpenPhoto;
  final ValueChanged<Rect>? onLongPress;
  final VoidCallback? onShowReactions;

  const _Tile({
    required this.message,
    required this.textColor,
    required this.metaColor,
    required this.onOpenPhoto,
    this.more,
    this.myId,
    this.onLongPress,
    this.onShowReactions,
  });

  @override
  Widget build(BuildContext context) {
    final more = this.more;
    final reactions = message.reactions;
    return GestureDetector(
      onLongPress: onLongPress == null
          ? null
          : () {
              final box = context.findRenderObject() as RenderBox?;
              if (box == null || !box.hasSize) return;
              onLongPress!(box.localToGlobal(Offset.zero) & box.size);
            },
      child: Stack(
        fit: StackFit.expand,
        children: [
          AttachmentView(
            key: ValueKey('file-${message.id}'),
            message: message,
            textColor: textColor,
            metaColor: metaColor,
            onOpenPhoto: onOpenPhoto,
            tile: true,
          ),
          if (more != null)
            IgnorePointer(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: ColoredBox(
                  color: Colors.black54,
                  child: Center(
                    child: Text(
                      '+$more',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 28,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (message.status == MessageStatus.sending)
            const IgnorePointer(
              child: Center(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.black45,
                    shape: BoxShape.circle,
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(10),
                    child: SizedBox.square(
                      dimension: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (reactions.isNotEmpty)
            Positioned(
              left: 4,
              bottom: 4,
              child: _Reactions(
                reactions: reactions,
                mine: reactions.any((r) => r.userId == myId),
                onTap: onShowReactions,
              ),
            ),
        ],
      ),
    );
  }
}

/// A photo's reactions, small, in its corner.
class _Reactions extends StatelessWidget {
  final List<Reaction> reactions;
  final bool mine;
  final VoidCallback? onTap;

  const _Reactions({required this.reactions, required this.mine, this.onTap});

  @override
  Widget build(BuildContext context) {
    final emoji = [for (final entry in reactionCounts(reactions)) entry.key];
    return Material(
      color: context.incomingBubble,
      shape: StadiumBorder(
        side: BorderSide(
          color: mine
              ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.6)
              : Colors.transparent,
          width: 1.5,
        ),
      ),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Text(
            emoji.take(2).join() +
                (reactions.length > 1 ? ' ${reactions.length}' : ''),
            style: const TextStyle(fontSize: 12),
          ),
        ),
      ),
    );
  }
}
