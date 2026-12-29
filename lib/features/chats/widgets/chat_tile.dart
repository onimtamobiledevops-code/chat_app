import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../data/models/models.dart';
import '../../../shared/widgets/avatar.dart';
import '../../../shared/widgets/status_ticks.dart';
import '../../conversation/widgets/formatted_text.dart';
import '../../conversation/widgets/view_once.dart';
import '../../presence/presence.dart';
import '../../realtime/realtime.dart';
import '../providers/chats_provider.dart';
import 'disappearing_icon.dart';

class ChatTile extends ConsumerWidget {
  final Chat chat;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  /// The signed-in user: an unread message naming them shows "@".
  final String? myId;

  const ChatTile({
    super.key,
    required this.chat,
    required this.onTap,
    this.onLongPress,
    this.myId,
  });

  /// As WhatsApp writes it: 'You reacted 👍 to "Hello"', or in a group
  /// 'Nimal reacted …'. In a one-to-one chat the name is above already.
  TextSpan _reactionLine(LastReaction reaction) {
    final userId = reaction.userId;
    final who = userId == myId
        ? 'You reacted'
        : chat.isGroup
        ? '${_nameOf(reaction)} reacted'
        : 'Reacted';
    final line = '$who ${reaction.emoji} to ';
    final to = reaction.message;
    return to == null || to.kind == MessageKind.locked
        ? TextSpan(text: '${line}a message')
        : _quoting(to, before: '$line"', after: '"');
  }

  /// What [message] says, formatted as in the chat (MOBILE_INTEGRATION §8
  /// "Text formatting"), between [before] and [after], which aren't. View
  /// once: its mark and what it is, or "Opened".
  TextSpan _quoting(Message message, {String before = '', String after = ''}) {
    if (message.viewOnce case final viewOnce? when message.isViewOnce) {
      return TextSpan(
        children: [
          if (before.isNotEmpty) TextSpan(text: before),
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Builder(
                builder: (context) => ViewOnceMark(
                  key: const ValueKey('view-once-mark'),
                  size: 15,
                  opened: viewOnce.opened,
                  color:
                      DefaultTextStyle.of(context).style.color ??
                      context.subtext,
                ),
              ),
            ),
          ),
          TextSpan(text: viewOnce.opened ? 'Opened' : viewOnce.label),
          if (after.isNotEmpty) TextSpan(text: after),
        ],
      );
    }
    final text = message.markedPreview;
    final (:shown, :styles) = message.isWritten
        ? formatForBubble(text)
        : (shown: text, styles: const <StyledRange>[]);
    return TextSpan(
      children: [
        if (before.isNotEmpty) TextSpan(text: before),
        ...styleSpans([TextSpan(text: shown)], styles),
        if (after.isNotEmpty) TextSpan(text: after),
      ],
    );
  }

  String _nameOf(LastReaction reaction) =>
      reaction.userName ??
      chat.members
          .where((member) => member.user.id == reaction.userId)
          .firstOrNull
          ?.user
          .name ??
      reaction.userId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Live from Firestore while the tile is on screen (MOBILE_INTEGRATION
    // §13).
    final typists = ref.watch(typingProvider(chat.id)).value ?? const [];
    final typing = typists.isNotEmpty || chat.isTyping;
    final last = chat.lastMessage;
    final reaction = chat.lastReaction;
    final hasUnread = chat.unreadCount > 0;
    final muted = chat.isMuted;
    // A muted chat's unread messages are grey, as on WhatsApp.
    final unreadColor = muted
        ? context.subtext
        : Theme.of(context).colorScheme.primary;
    // Any unread message naming the user, as on WhatsApp: the last one
    // says so itself; the server tells of those before it.
    final mentioned =
        hasUnread &&
        chat.isGroup &&
        !chat.isSystem &&
        ((last != null && !last.isMe && last.mentionsUser(myId)) ||
            (ref.watch(unreadMentionProvider(chat.id)).value ?? false));
    final preview = reaction != null
        ? _reactionLine(reaction)
        : last == null
        ? const TextSpan()
        : chat.isGroup &&
              !last.isMe &&
              (last.kind == MessageKind.text ||
                  last.kind == MessageKind.viewOnce)
        ? _quoting(last, before: '${last.senderName ?? last.senderId}: ')
        : _quoting(last);

    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        child: Row(
          children: [
            Hero(
              tag: 'avatar-${chat.user.id}',
              child: chat.isGroup
                  ? Avatar(
                      user: chat.user,
                      showOnline: false,
                      previewOnTap: true,
                      group: true,
                    )
                  : PresenceAvatar(user: chat.user, previewOnTap: true),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                chat.user.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ),
                            if (chat.isDisappearing) const DisappearingIcon(),
                          ],
                        ),
                      ),
                      Text(
                        formatChatTime(chat.time),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: hasUnread
                              ? FontWeight.w700
                              : FontWeight.w400,
                          color: hasUnread ? unreadColor : context.subtext,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      if (last != null &&
                          last.hasTicks &&
                          reaction == null &&
                          !typing) ...[
                        StatusTicks(status: last.status),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: Text.rich(
                          typing
                              ? TextSpan(
                                  text: typingLabel(
                                    typists,
                                    isGroup: chat.isGroup,
                                  ),
                                )
                              : preview,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontStyle: typing
                                ? FontStyle.italic
                                : FontStyle.normal,
                            color: typing
                                ? Theme.of(context).colorScheme.primary
                                : hasUnread
                                ? Theme.of(context).colorScheme.onSurface
                                : context.subtext,
                            fontWeight: hasUnread
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ),
                      if (chat.isFavourite)
                        const Padding(
                          padding: EdgeInsets.only(left: 4, right: 4),
                          child: Icon(
                            Icons.star_rounded,
                            key: ValueKey('favourite'),
                            semanticLabel: 'Favourite',
                            size: 17,
                            color: AppColors.favourite,
                          ),
                        ),
                      if (muted)
                        Padding(
                          padding: const EdgeInsets.only(left: 4, right: 4),
                          child: Icon(
                            Icons.volume_off_rounded,
                            key: const ValueKey('muted'),
                            semanticLabel: 'Muted',
                            size: 17,
                            color: context.subtext,
                          ),
                        ),
                      if (chat.isPinned && !hasUnread)
                        Icon(
                          Icons.push_pin_rounded,
                          size: 16,
                          color: context.subtext,
                        ),
                      if (mentioned)
                        Container(
                          key: const ValueKey('mentioned'),
                          width: 22,
                          height: 22,
                          margin: const EdgeInsets.only(right: 4),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.primary,
                            shape: BoxShape.circle,
                          ),
                          child: const Text(
                            '@',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      if (hasUnread)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          constraints: const BoxConstraints(minWidth: 22),
                          decoration: BoxDecoration(
                            color: unreadColor,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            '${chat.unreadCount}',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
