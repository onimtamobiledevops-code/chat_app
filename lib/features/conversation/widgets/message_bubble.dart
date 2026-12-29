import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/emoji.dart';
import '../../../core/utils/format.dart';
import '../../../core/utils/links.dart';
import '../../../data/models/models.dart';
import '../../../shared/widgets/status_ticks.dart';
import '../../links/link_previews.dart';
import '../../links/link_widgets.dart';
import 'attachment_view.dart';
import 'formatted_text.dart';
import 'mark_icons.dart';
import 'forward_button.dart';
import 'link_preview_bubble.dart';
import 'message_actions.dart';
import 'message_search.dart';
import 'swipe_to_reply.dart';
import 'view_once.dart';

/// A search result in a message, as WhatsApp marks it.
const _found = TextStyle(
  backgroundColor: Color(0xFFFFE082),
  color: Color(0xFF1B1B1B),
);

class MessageBubble extends StatelessWidget {
  final Message message;
  final double fontSize;
  final bool isFirstInGroup;
  final bool isLastInGroup;

  /// In groups: the sender's name above their first message.
  final bool showSender;

  /// Tapping a message that failed to send.
  final VoidCallback? onRetry;

  /// Opens the message's actions: react, reply, edit, delete, … With the
  /// bubble's place on screen, for the menu to sit around it.
  final ValueChanged<Rect>? onLongPress;

  /// Swiped to the right: reply to it.
  final VoidCallback? onReply;

  /// Tapped the message a reply quotes: go to it.
  final ValueChanged<String>? onOpenQuote;

  /// Plays the status that the message answers.
  final ValueChanged<StatusReply>? onOpenStatus;

  /// Tapped the reactions under it: who reacted.
  final VoidCallback? onShowReactions;

  /// A name for a user id, e.g. "You" or "Nimal", for reply quotes and
  /// reactions.
  final String Function(String? userId)? nameOf;

  /// The signed-in user, to show which reaction is theirs.
  final String? myId;

  /// Who sent it, for a voice note's photo.
  final User? author;

  /// Briefly lit up, e.g. after jumping to it from a reply.
  final bool highlighted;

  /// What's being searched for in the chat: marked in the text.
  final String? searchQuery;

  /// A photo was tapped: opens the chat's photos.
  final VoidCallback? onOpenPhoto;

  /// Photos and videos: forwards it, from a button beside it as on
  /// WhatsApp.
  final VoidCallback? onForward;

  /// A link in the text, or its preview, was tapped: opens it.
  final ValueChanged<Uri>? onOpenLink;

  /// Someone else's view once message was tapped: opens it, once.
  final Future<void> Function()? onOpenViewOnce;

  /// The user starred, or pinned, it: marked beside its time.
  final bool starred;
  final bool pinned;

  const MessageBubble({
    super.key,
    required this.message,
    this.fontSize = 15,
    this.isFirstInGroup = true,
    this.isLastInGroup = true,
    this.showSender = false,
    this.onRetry,
    this.onLongPress,
    this.onReply,
    this.onOpenQuote,
    this.onOpenStatus,
    this.onShowReactions,
    this.nameOf,
    this.myId,
    this.author,
    this.highlighted = false,
    this.searchQuery,
    this.onOpenPhoto,
    this.onForward,
    this.onOpenLink,
    this.onOpenViewOnce,
    this.starred = false,
    this.pinned = false,
  });

  @override
  Widget build(BuildContext context) {
    if (message.kind == MessageKind.system && !message.isFromTeam) {
      return _system(context);
    }
    final url = message.isFromTeam
        ? findLinks(message.text).firstOrNull?.uri
        : null;
    if (url == null) return _row(context, message.link);
    // Not encrypted, so it brings no preview: the server looks it up
    // (MOBILE_INTEGRATION §6 "Link previews").
    return Consumer(
      builder: (context, ref, _) {
        final preview =
            ref.watch(linkPreviewProvider(url)).value ??
            ref.read(linkPreviewsProvider).known(url);
        return _row(
          context,
          preview == null
              ? null
              : MessageLink(
                  url: '$url',
                  title: preview.title,
                  description: preview.description,
                  siteName: preview.siteName,
                  image: preview.image,
                  icon: preview.icon,
                ),
        );
      },
    );
  }

  /// The message, with [link]'s preview.
  Widget _row(BuildContext context, MessageLink? link) {
    Widget bubble = message.isAnnouncement
        ? _announcement(context, link)
        : SwipeToReply(onReply: onReply, child: _bubble(context, link));
    bubble = AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      color: highlighted
          ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.16)
          : Colors.transparent,
      child: bubble,
    );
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
      child: Text.rich(
        TextSpan(
          children: [
            // The chat's timer changed (MOBILE_INTEGRATION §7).
            if (message.systemEvent == 'disappearing_changed')
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(end: 4),
                  child: Icon(
                    Icons.timer_outlined,
                    size: 14,
                    color: context.subtext,
                  ),
                ),
              ),
            TextSpan(
              text: message.isCallLine
                  ? '${message.text} · ${formatClock(message.time)}'
                  : message.text,
            ),
          ],
        ),
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 12, color: context.subtext),
      ),
    ),
  );

  /// An admin's message to the group, apart from what its members write
  /// (MOBILE_INTEGRATION §8).
  Widget _announcement(BuildContext context, MessageLink? link) {
    final primary = Theme.of(context).colorScheme.primary;
    final query = searchQuery ?? '';
    final (:shown, :styles) = formatForBubble(message.shownText);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: _longPressable(
            Container(
              key: const ValueKey('announcement'),
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
              decoration: BoxDecoration(
                color: Color.alphaBlend(
                  primary.withValues(alpha: context.isDark ? 0.16 : 0.08),
                  context.surface,
                ),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: primary.withValues(alpha: 0.4)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: primary,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.campaign_rounded,
                          size: 20,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Announcement',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            Text(
                              'From ChatWBee',
                              style: TextStyle(
                                fontSize: 12,
                                color: context.subtext,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (link != null) ...[
                    _linkCard(link, isMe: false),
                    const SizedBox(height: 8),
                  ],
                  _messageBody(
                    hasReply: false,
                    shown: shown,
                    query: query,
                    styles: styles,
                    muted: false,
                    hasMentions: false,
                    found: searchMatches(shown, query).isNotEmpty,
                    isMe: false,
                    primary: primary,
                    textColor: Theme.of(context).colorScheme.onSurface,
                    metaColor: context.subtext,
                    linkColor: _linkColor(context),
                    meta: _meta(context.subtext),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _linkCard(MessageLink link, {required bool isMe}) => SizedBox(
    width: double.infinity,
    child: MessageLinkCard(
      link: link,
      isMe: isMe,
      onTap: onOpenLink == null ? null : () => onOpenLink!(link.uri),
    ),
  );

  /// [child], opening the message's actions around its place on screen.
  Widget _longPressable(Widget child) => Builder(
    builder: (context) => GestureDetector(
      onLongPress: onLongPress == null
          ? null
          : () {
              final box = context.findRenderObject() as RenderBox?;
              if (box == null || !box.hasSize) return;
              onLongPress!(box.localToGlobal(Offset.zero) & box.size);
            },
      child: child,
    ),
  );

  /// Nothing to read in it: deleted, or it can't be decrypted here.
  bool get _muted =>
      message.kind == MessageKind.deleted || message.kind == MessageKind.locked;

  /// Links in what others wrote.
  static Color _linkColor(BuildContext context) =>
      context.isDark ? const Color(0xFF64B5F6) : const Color(0xFF1565C0);

  /// "edited · 9:41 AM", with ticks on the user's own, unless deleted;
  /// a pin and a star first if the user marked it.
  Widget _meta(Color color) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if ((starred || pinned) && message.kind != MessageKind.deleted)
        MarkIcons(starred: starred, pinned: pinned, color: color),
      if (message.isEdited && !_muted)
        Text('edited · ', style: TextStyle(color: color, fontSize: 11)),
      Text(
        formatClock(message.time),
        style: TextStyle(color: color, fontSize: 11),
      ),
      if (message.hasTicks) ...[
        const SizedBox(width: 3),
        StatusTicks(status: message.status, color: color),
      ],
    ],
  );

  Widget _bubble(BuildContext context, MessageLink? link) {
    final isMe = message.isMe;
    final muted = _muted;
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
    // Shown as its card, never with what it says or holds.
    final viewOnce = message.isViewOnce;
    final hasFile = message.attachment != null && !muted && !viewOnce;
    final status = muted || viewOnce ? null : message.statusReply;
    final hasReply =
        (message.replyTo != null || status != null) && !muted && !viewOnce;
    if (muted || hasFile || viewOnce) link = null;
    final compact = hasFile || hasReply || link != null;
    final hasMentions = message.mentions.any((m) => m.name.isNotEmpty);
    final query = muted ? '' : searchQuery ?? '';
    final (:shown, :styles) = muted
        ? (shown: message.text, styles: const <StyledRange>[])
        : formatForBubble(message.text);
    final found = searchMatches(shown, query).isNotEmpty;

    final isVoice =
        hasFile &&
        message.attachment!.kind == AttachmentKind.voice &&
        message.text.isEmpty;
    final meta = _meta(metaColor);
    final reactions = message.reactions.isNotEmpty && !muted;
    // Only emoji: bigger, as on WhatsApp, and one alone without its bubble.
    final emoji =
        muted || hasFile || viewOnce || hasReply || link != null || found
        ? 0
        : emojiOnly(shown);
    final named = showSender && !isMe && message.senderName != null;
    final alone = emoji == 1 && !message.isForwarded && !named;

    final bubble = _longPressable(
      alone
          ? _loneEmoji(context, shown.trim(), isMe: isMe, meta: meta)
          : Container(
              padding: compact
                  ? const EdgeInsets.fromLTRB(5, 5, 5, 7)
                  : const EdgeInsets.fromLTRB(14, 10, 12, 8),
              decoration: BoxDecoration(
                gradient: isMe
                    ? LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          primary,
                          Color.lerp(primary, Colors.black, 0.22)!,
                        ],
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
              child: _wrapBubbleContent(
                stretchReply: hasReply && !hasFile,
                // As wide as its link's preview, as on WhatsApp.
                width: link == null ? null : linkCardWidth,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: hasReply && !hasFile
                      ? CrossAxisAlignment.stretch
                      : CrossAxisAlignment.start,
                  children: [
                    if (message.isForwarded && !muted)
                      _padded(
                        compact,
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.shortcut_rounded,
                              size: 14,
                              color: metaColor,
                            ),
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
                        compact,
                        Text(
                          message.senderName!,
                          style: TextStyle(
                            color: primary,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    if (status != null)
                      _Quote(
                        key: const ValueKey('status-quote'),
                        name: status.ownerId == myId
                            ? 'Your status'
                            : switch (nameOf?.call(status.ownerId) ?? '') {
                                '' => 'Status',
                                final name => '$name · Status',
                              },
                        text: status.preview.isEmpty
                            ? 'Status'
                            : status.preview,
                        picture: status.thumbnail,
                        isMe: isMe,
                        onTap: onOpenStatus == null
                            ? null
                            : () => onOpenStatus!(status),
                      )
                    else if (hasReply)
                      _Quote(
                        key: ValueKey('quote-${message.replyTo!.messageId}'),
                        name: switch (nameOf?.call(message.replyTo!.senderId)) {
                          '' => null,
                          final name => name,
                        },
                        // Until it's looked up, if it doesn't say.
                        text: message.replyTo!.isBare
                            ? 'Message'
                            : message.replyTo!.preview,
                        isMe: isMe,
                        onTap: onOpenQuote == null
                            ? null
                            : () => onOpenQuote!(message.replyTo!.messageId),
                      ),
                    if (link != null) ...[
                      _linkCard(link, isMe: isMe),
                      const SizedBox(height: 2),
                    ],
                    if (hasFile) ...[
                      AttachmentView(
                        key: ValueKey('file-${message.id}'),
                        message: message,
                        textColor: textColor,
                        metaColor: metaColor,
                        author: author,
                        footer: isVoice ? meta : null,
                        onOpenPhoto: onOpenPhoto,
                      ),
                      if (!isVoice) const SizedBox(height: 4),
                    ],
                    if (viewOnce)
                      ViewOnceCard(
                        key: ValueKey('view-once-${message.id}'),
                        message: message,
                        textColor: textColor,
                        metaColor: metaColor,
                        meta: meta,
                        onOpen: onOpenViewOnce,
                      )
                    else if (!isVoice)
                      _padded(
                        compact,
                        _messageBody(
                          hasReply: hasReply && !hasFile,
                          shown: shown,
                          query: query,
                          styles: styles,
                          muted: muted,
                          hasMentions: hasMentions,
                          found: found,
                          isMe: isMe,
                          primary: primary,
                          textColor: textColor,
                          metaColor: metaColor,
                          linkColor: isMe ? Colors.white : _linkColor(context),
                          meta: meta,
                          textSize: fontSize * emojiScale(emoji),
                        ),
                      ),
                  ],
                ),
              ),
            ),
    );

    final onForward = this.onForward;
    final content = reactions
        // The reactions sit on the bubble's bottom edge, inside the
        // stack so they can be tapped.
        ? Stack(
            alignment: isMe ? Alignment.bottomRight : Alignment.bottomLeft,
            children: [
              Padding(
                // A lone emoji's: under its time, not on it.
                padding: EdgeInsets.only(bottom: alone ? 26 : 16),
                child: bubble,
              ),
              Padding(
                padding: EdgeInsets.only(
                  left: isMe ? 0 : 12,
                  right: isMe ? 12 : 0,
                ),
                child: _ReactionPill(
                  reactions: message.reactions,
                  myId: myId,
                  onTap: onShowReactions,
                ),
              ),
            ],
          )
        : bubble;

    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Padding(
        padding: EdgeInsets.only(
          left: isMe && onForward == null ? ForwardGutter.width : 0,
          right: !isMe && onForward == null ? ForwardGutter.width : 0,
          top: isFirstInGroup ? 8 : 2,
        ),
        child: onForward == null
            ? content
            : ForwardGutter(isMe: isMe, onForward: onForward, child: content),
      ),
    );
  }

  /// A single emoji on its own, big and without a bubble, with its time
  /// under it in a small one, as on WhatsApp.
  Widget _loneEmoji(
    BuildContext context,
    String emoji, {
    required bool isMe,
    required Widget meta,
  }) => Column(
    key: const ValueKey('lone-emoji'),
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: isMe
        ? CrossAxisAlignment.end
        : CrossAxisAlignment.start,
    children: [
      Text(
        emoji,
        style: TextStyle(fontSize: fontSize * emojiScale(1), height: 1.2),
      ),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: isMe
              ? Theme.of(context).colorScheme.primary
              : context.incomingBubble,
          borderRadius: BorderRadius.circular(10),
        ),
        child: meta,
      ),
    ],
  );

  /// Text next to a photo or quote keeps the bubble's usual padding.
  static Widget _padded(bool compact, Widget child) => compact
      ? Padding(padding: const EdgeInsets.fromLTRB(9, 2, 7, 1), child: child)
      : child;

  static Widget _wrapBubbleContent({
    required bool stretchReply,
    double? width,
    required Widget child,
  }) {
    if (width != null) return SizedBox(width: width, child: child);
    if (!stretchReply) return child;
    return IntrinsicWidth(
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 168),
        child: child,
      ),
    );
  }

  Widget _messageBody({
    required bool hasReply,
    required String shown,
    required String query,
    required List<StyledRange> styles,
    required bool muted,
    required bool hasMentions,
    required bool found,
    required bool isMe,
    required Color primary,
    required Color textColor,
    required Color metaColor,
    required Color linkColor,
    required Widget meta,
    double? textSize,
  }) {
    final size = textSize ?? fontSize;
    Widget? textWidget;
    final onOpenLink = this.onOpenLink;
    final hasLinks =
        !muted &&
        onOpenLink != null &&
        findLinks(shown, shown: true).isNotEmpty;
    if (message.text.isNotEmpty &&
        !muted &&
        (hasMentions || found || styles.isNotEmpty || hasLinks)) {
      final spans = highlightSpans(
        styleSpans(
          mentionSpans(
            shown,
            message.mentions,
            myId: myId,
            mention: TextStyle(
              color: isMe ? const Color(0xFFB3E5FC) : AppColors.accent,
              fontWeight: FontWeight.w600,
            ),
            me: TextStyle(
              color: isMe ? Colors.white : primary,
              fontWeight: FontWeight.w700,
              backgroundColor: (isMe ? Colors.white : primary).withValues(
                alpha: 0.16,
              ),
            ),
          ),
          styles,
        ),
        shown,
        query,
        _found,
      );
      final style = TextStyle(color: textColor, fontSize: size, height: 1.3);
      textWidget = hasLinks
          // Links are underlined and open when tapped, as on WhatsApp.
          ? TappableLinks(
              text: shown,
              spans: spans,
              style: style,
              linkStyle: TextStyle(color: linkColor),
              onOpen: onOpenLink,
            )
          : Text.rich(TextSpan(children: spans), style: style);
    } else if (message.text.isNotEmpty) {
      textWidget = Text(
        shown,
        style: TextStyle(
          color: muted ? metaColor : textColor,
          fontSize: size,
          fontStyle: muted ? FontStyle.italic : FontStyle.normal,
          height: 1.3,
        ),
      );
    }

    final metaWidget = Padding(
      padding: const EdgeInsets.only(top: 4),
      child: meta,
    );

    if (textWidget == null) {
      return hasReply
          ? Align(alignment: Alignment.centerRight, child: metaWidget)
          : metaWidget;
    }

    // For short single-line replies, keep the text left and timestamp bottom-right.
    if (hasReply && !shown.contains('\n') && shown.length <= 22) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Flexible(child: textWidget),
          const SizedBox(width: 12),
          metaWidget,
        ],
      );
    }

    return Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.end,
      spacing: 8,
      children: [textWidget, metaWidget],
    );
  }
}

/// The reactions to a message, on the edge of its bubble as on WhatsApp:
/// up to three emoji and how many reacted.
class _ReactionPill extends StatelessWidget {
  final List<Reaction> reactions;
  final String? myId;
  final VoidCallback? onTap;

  const _ReactionPill({required this.reactions, this.myId, this.onTap});

  @override
  Widget build(BuildContext context) {
    final emoji = [for (final entry in reactionCounts(reactions)) entry.key];
    final label =
        emoji.take(3).join() +
        (reactions.length > 1 ? ' ${reactions.length}' : '');
    final mine = reactions.any((reaction) => reaction.userId == myId);
    return TweenAnimationBuilder<double>(
      key: ValueKey(label),
      tween: Tween(begin: 0.4, end: 1),
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutBack,
      builder: (_, scale, child) => Transform.scale(scale: scale, child: child),
      child: Material(
        color: context.incomingBubble,
        elevation: 1.5,
        shape: StadiumBorder(
          side: BorderSide(
            color: mine
                ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.6)
                : Theme.of(context).scaffoldBackgroundColor,
            width: 1.5,
          ),
        ),
        child: InkWell(
          key: const ValueKey('reactions'),
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 14,
                color: context.subtext,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The message or status a reply quotes, inside the reply's bubble.
class _Quote extends StatelessWidget {
  final String? name;
  final String text;

  /// A photo status, small.
  final Uint8List? picture;
  final bool isMe;
  final VoidCallback? onTap;

  const _Quote({
    super.key,
    required this.name,
    required this.text,
    this.picture,
    required this.isMe,
    this.onTap,
  });

  static const _pictureSize = 54.0;

  @override
  Widget build(BuildContext context) {
    final accent = isMe
        ? Theme.of(context).colorScheme.secondary
        : (context.isDark
              ? Theme.of(context).colorScheme.secondary
              : Theme.of(context).colorScheme.primary);
    final bg = isMe
        ? Colors.black.withValues(alpha: 0.22)
        : (context.isDark
              ? Colors.black.withValues(alpha: 0.24)
              : Colors.black.withValues(alpha: 0.06));
    final previewColor = isMe
        ? Colors.white.withValues(alpha: 0.8)
        : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.72);

    final quote = Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: ColoredBox(
          color: bg,
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(width: 4, color: accent),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 6, 12, 7),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (name != null)
                          Text(
                            name!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: accent,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        if (name != null) const SizedBox(height: 1),
                        Text(
                          text,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: previewColor,
                            fontSize: 13,
                            height: 1.25,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (picture case final picture?)
                  ConstrainedBox(
                    constraints: const BoxConstraints(
                      minHeight: _pictureSize,
                      minWidth: _pictureSize,
                      maxWidth: _pictureSize,
                    ),
                    // As tall as the words beside it, whatever its shape.
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: Image.memory(
                            picture,
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                            errorBuilder: (_, _, _) => const SizedBox(),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    return onTap == null ? quote : GestureDetector(onTap: onTap, child: quote);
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
