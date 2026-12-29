import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/models.dart';
import '../../../shared/widgets/avatar.dart';

enum MessageAction {
  reply,
  copy,
  forward,
  share,
  star,
  unstar,
  pin,
  unpin,
  edit,
  info,
  deleteForEveryone,
  deleteForMe,
  retry,
  discard,
}

/// What the user picked: an [action], or an [emoji] to react with.
class MessageActionChoice {
  final MessageAction? action;
  final String? emoji;

  const MessageActionChoice.action(MessageAction this.action) : emoji = null;
  const MessageActionChoice.react(String this.emoji) : action = null;
}

const quickReactions = ['👍', '❤️', '😂', '😮', '😢', '🙏'];

/// What can be done with [message] (MOBILE_INTEGRATION §8): only the sender
/// edits or deletes for everyone; sent messages only. What the ChatWBee
/// team wrote can only be copied, starred and pinned. View once can be
/// replied to, but not copied, forwarded, edited, starred or pinned (§7).
/// [starred] and [pinned]: by the user, so it can be undone.
List<MessageAction> actionsFor(
  Message message, {
  bool starred = false,
  bool pinned = false,
}) {
  final marks = [
    starred ? MessageAction.unstar : MessageAction.star,
    pinned ? MessageAction.unpin : MessageAction.pin,
  ];
  if (message.kind == MessageKind.system || message.systemEvent != null) {
    final fromTeam = message.isFromTeam && message.text.isNotEmpty;
    return [
      if (fromTeam) ...[MessageAction.copy, ...marks],
    ];
  }
  if (message.status == MessageStatus.failed) {
    return const [MessageAction.retry, MessageAction.discard];
  }
  final sent = message.status != MessageStatus.sending;
  if (!sent) return const [];
  final readable = message.isReadable;
  final deleted = message.kind == MessageKind.deleted;
  return [
    if (readable || message.isViewOnce) MessageAction.reply,
    if (readable && message.text.isNotEmpty) MessageAction.copy,
    if (readable) MessageAction.forward,
    // To another app, as on WhatsApp.
    if (readable &&
        (message.attachment?.canOpen ?? message.text.trim().isNotEmpty))
      MessageAction.share,
    if (readable) ...marks,
    if (readable && message.isMe) MessageAction.edit,
    if (message.isMe && !deleted) MessageAction.info,
    if (message.isMe && !deleted) MessageAction.deleteForEveryone,
    MessageAction.deleteForMe,
  ];
}

/// Whether [message] can get a reaction.
bool canReactTo(Message message) =>
    message.status != MessageStatus.failed &&
    message.status != MessageStatus.sending &&
    message.kind != MessageKind.deleted &&
    message.kind != MessageKind.system;

/// The long-press menu, as on WhatsApp: the chat dims except the message
/// ([anchor], its place on screen), with the quick reactions above it and
/// the actions below. Those in [disabled] show why they can't be used now.
Future<MessageActionChoice?> showMessageActions(
  BuildContext context,
  Message message, {
  String? myReaction,
  Rect? anchor,
  Map<MessageAction, String> disabled = const {},
  bool starred = false,
  bool pinned = false,
}) {
  final actions = actionsFor(message, starred: starred, pinned: pinned);
  final canReact = canReactTo(message);
  if (actions.isEmpty && !canReact) return Future.value();
  HapticFeedback.mediumImpact();
  return Navigator.of(context).push(
    PageRouteBuilder<MessageActionChoice>(
      opaque: false,
      barrierDismissible: true,
      barrierLabel: 'Close',
      transitionDuration: const Duration(milliseconds: 180),
      reverseTransitionDuration: const Duration(milliseconds: 120),
      pageBuilder: (_, _, _) => _MessageMenu(
        isMe: message.isMe,
        actions: actions,
        disabled: disabled,
        canReact: canReact,
        myReaction: myReaction,
        anchor: anchor,
      ),
      transitionsBuilder: (_, animation, _, child) =>
          FadeTransition(opacity: animation, child: child),
    ),
  );
}

class _MessageMenu extends StatelessWidget {
  final bool isMe;
  final List<MessageAction> actions;
  final Map<MessageAction, String> disabled;
  final bool canReact;
  final String? myReaction;
  final Rect? anchor;

  const _MessageMenu({
    required this.isMe,
    required this.actions,
    required this.disabled,
    required this.canReact,
    required this.myReaction,
    required this.anchor,
  });

  static const _barHeight = 52.0;
  static const _barWidth = 6 * 44.0 + 44 + 16;
  static const _rowHeight = 46.0;
  static const _menuWidth = 232.0;
  static const _gap = 8.0;

  Future<void> _more(BuildContext context) async {
    final emoji = await pickEmoji(context);
    if (emoji != null && context.mounted) {
      Navigator.of(context).pop(MessageActionChoice.react(emoji));
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final top = padding.top + _gap;
    final bottom = size.height - padding.bottom - _gap;
    final rect =
        anchor ??
        Rect.fromCenter(center: size.center(Offset.zero), width: 0, height: 0);
    final menuHeight = actions.length * _rowHeight;

    var barTop = math.max(top, rect.top - _gap - _barHeight);
    var menuTop = rect.bottom + _gap;
    if (menuTop + menuHeight > bottom) {
      final above = (canReact ? barTop : rect.top) - _gap - menuHeight;
      menuTop = above >= top ? above : math.max(top, bottom - menuHeight);
    }
    if (anchor == null) {
      barTop = size.height / 2 - _barHeight - _gap - menuHeight / 2;
      menuTop = barTop + _barHeight + _gap;
    }

    double? left(double width) => isMe
        ? null
        : rect.left.clamp(_gap, math.max(_gap, size.width - width - _gap));
    double? right(double width) => isMe
        ? (size.width - rect.right).clamp(
            _gap,
            math.max(_gap, size.width - width - _gap),
          )
        : null;
    final pop = Navigator.of(context).pop;

    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            key: const ValueKey('message-menu-dim'),
            onTap: () => pop(),
            child: CustomPaint(
              painter: _Dim(
                hole: anchor?.inflate(2),
                color: Colors.black.withValues(alpha: 0.42),
              ),
            ),
          ),
        ),
        if (canReact)
          Positioned(
            top: barTop,
            left: left(_barWidth),
            right: right(_barWidth),
            child: _Pop(
              alignment: isMe ? Alignment.bottomRight : Alignment.bottomLeft,
              child: _EmojiBar(
                myReaction: myReaction,
                onPick: (emoji) => pop(MessageActionChoice.react(emoji)),
                onMore: () => _more(context),
              ),
            ),
          ),
        if (actions.isNotEmpty)
          Positioned(
            top: menuTop,
            left: left(_menuWidth),
            right: right(_menuWidth),
            width: _menuWidth,
            child: _Pop(
              alignment: isMe ? Alignment.topRight : Alignment.topLeft,
              child: Material(
                color: context.surface,
                elevation: 8,
                borderRadius: BorderRadius.circular(16),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (i, action) in actions.indexed) ...[
                      if (i > 0)
                        Divider(
                          height: 0.5,
                          thickness: 0.5,
                          color: context.subtext.withValues(alpha: 0.2),
                        ),
                      _ActionRow(
                        action: action,
                        whyNot: disabled[action],
                        onTap: () => pop(MessageActionChoice.action(action)),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Dims the screen except [hole], where the message is.
class _Dim extends CustomPainter {
  final Rect? hole;
  final Color color;

  const _Dim({required this.hole, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final screen = Path()..addRect(Offset.zero & size);
    final cut = hole;
    final path = cut == null
        ? screen
        : Path.combine(
            PathOperation.difference,
            screen,
            Path()..addRRect(
              RRect.fromRectAndRadius(cut, const Radius.circular(20)),
            ),
          );
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_Dim old) => old.hole != hole || old.color != color;
}

/// Pops in from [alignment].
class _Pop extends StatelessWidget {
  final Alignment alignment;
  final Widget child;

  const _Pop({required this.alignment, required this.child});

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0.6, end: 1),
    duration: const Duration(milliseconds: 260),
    curve: Curves.easeOutBack,
    builder: (_, scale, child) =>
        Transform.scale(scale: scale, alignment: alignment, child: child),
    child: child,
  );
}

class _EmojiBar extends StatelessWidget {
  final String? myReaction;
  final ValueChanged<String> onPick;
  final VoidCallback onMore;

  const _EmojiBar({
    required this.myReaction,
    required this.onPick,
    required this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return Material(
      color: context.surface,
      elevation: 8,
      shape: const StadiumBorder(),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final emoji in quickReactions)
              InkWell(
                customBorder: const CircleBorder(),
                onTap: () => onPick(emoji),
                child: Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: emoji == myReaction
                        ? primary.withValues(alpha: 0.18)
                        : null,
                  ),
                  child: Text(emoji, style: const TextStyle(fontSize: 27)),
                ),
              ),
            const SizedBox(width: 2),
            InkWell(
              customBorder: const CircleBorder(),
              onTap: onMore,
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: context.subtext.withValues(alpha: 0.15),
                ),
                child: Icon(
                  Icons.add_rounded,
                  color: context.subtext,
                  semanticLabel: 'More reactions',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionRow extends StatelessWidget {
  final MessageAction action;
  final VoidCallback onTap;

  /// Greyed out, for this reason.
  final String? whyNot;

  const _ActionRow({required this.action, required this.onTap, this.whyNot});

  @override
  Widget build(BuildContext context) {
    final whyNot = this.whyNot;
    final color = whyNot != null
        ? context.subtext.withValues(alpha: 0.6)
        : _destructive(action)
        ? Theme.of(context).colorScheme.error
        : null;
    final label = Text(
      _label(action),
      style: TextStyle(color: color, fontSize: 15),
    );
    return Semantics(
      button: true,
      enabled: whyNot == null,
      child: InkWell(
        // Taps on a greyed out one do nothing, and don't close the menu.
        onTap: whyNot == null ? onTap : null,
        child: SizedBox(
          height: _MessageMenu._rowHeight - 0.5,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: whyNot == null
                      ? label
                      // Both lines fit the row, however big the text is.
                      : FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              label,
                              Text(
                                whyNot,
                                style: TextStyle(
                                  color: context.subtext,
                                  fontSize: 11.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                ),
                Icon(_icon(action), size: 20, color: color ?? context.subtext),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

bool _destructive(MessageAction action) =>
    action == MessageAction.deleteForEveryone ||
    action == MessageAction.deleteForMe ||
    action == MessageAction.discard;

IconData _icon(MessageAction action) => switch (action) {
  MessageAction.reply => Icons.reply_rounded,
  MessageAction.copy => Icons.copy_rounded,
  MessageAction.forward => Icons.shortcut_rounded,
  MessageAction.share => Icons.share_outlined,
  MessageAction.star => Icons.star_outline_rounded,
  MessageAction.unstar => Icons.star_rounded,
  MessageAction.pin => Icons.push_pin_outlined,
  MessageAction.unpin => Icons.push_pin_rounded,
  MessageAction.edit => Icons.edit_outlined,
  MessageAction.info => Icons.info_outline_rounded,
  MessageAction.deleteForEveryone => Icons.delete_sweep_outlined,
  MessageAction.deleteForMe => Icons.delete_outline_rounded,
  MessageAction.retry => Icons.refresh_rounded,
  MessageAction.discard => Icons.delete_outline_rounded,
};

String _label(MessageAction action) => switch (action) {
  MessageAction.reply => 'Reply',
  MessageAction.copy => 'Copy',
  MessageAction.forward => 'Forward',
  MessageAction.share => 'Share',
  MessageAction.star => 'Star',
  MessageAction.unstar => 'Unstar',
  MessageAction.pin => 'Pin',
  MessageAction.unpin => 'Unpin',
  MessageAction.edit => 'Edit',
  MessageAction.info => 'Info',
  MessageAction.deleteForEveryone => 'Delete for everyone',
  MessageAction.deleteForMe => 'Delete',
  MessageAction.retry => 'Send again',
  MessageAction.discard => 'Delete',
};

const _moreEmoji = [
  '👍', '❤️', '😂', '😮', '😢', '🙏', '😀', '😃', //
  '😄', '😁', '😆', '😅', '🤣', '😊', '😇', '🙂',
  '😉', '😍', '🥰', '😘', '😋', '😜', '🤪', '😎',
  '🤩', '🥳', '😏', '😒', '😞', '😔', '😟', '🥺',
  '😭', '😤', '😠', '😡', '🤯', '😳', '😱', '😨',
  '🤔', '🤫', '🤭', '😶', '😐', '🙄', '😬', '😴',
  '🤤', '😷', '🤒', '🤢', '🤮', '🥵', '🥶', '😵',
  '👏', '🙌', '👌', '✌️', '🤞', '🤝', '💪', '👋',
  '👎', '✊', '👊', '🫶', '🔥', '✨', '🎉', '🎊',
  '💯', '✅', '❌', '⭐', '💔', '💕', '💖', '💙',
  '💚', '💛', '🧡', '💜', '🖤', '🤍', '🌹', '🌸',
  '☕', '🍰', '🎂', '⚽', '🏏', '🚀', '💰', '👀',
];

/// Every reaction to choose from, in a sheet. The emoji picked, or `null`.
Future<String?> pickEmoji(BuildContext context) => showModalBottomSheet<String>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (context) => SafeArea(
    child: SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.45,
      child: GridView.count(
        crossAxisCount: 8,
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        children: [
          for (final emoji in _moreEmoji)
            InkWell(
              customBorder: const CircleBorder(),
              onTap: () => Navigator.of(context).pop(emoji),
              child: Center(
                child: Text(emoji, style: const TextStyle(fontSize: 28)),
              ),
            ),
        ],
      ),
    ),
  ),
);

/// Who reacted with what (tapping the reactions under a message), as on
/// WhatsApp: all of them, or one emoji at a time. Tapping your own takes
/// it back: returns that emoji.
Future<String?> showReactions(
  BuildContext context, {
  required List<Reaction> reactions,
  required String Function(String? userId) nameOf,
  String? myId,
}) => showModalBottomSheet<String>(
  context: context,
  showDragHandle: true,
  builder: (_) =>
      _ReactionsSheet(reactions: reactions, nameOf: nameOf, myId: myId),
);

class _ReactionsSheet extends StatefulWidget {
  final List<Reaction> reactions;
  final String Function(String? userId) nameOf;
  final String? myId;

  const _ReactionsSheet({
    required this.reactions,
    required this.nameOf,
    required this.myId,
  });

  @override
  State<_ReactionsSheet> createState() => _ReactionsSheetState();
}

class _ReactionsSheetState extends State<_ReactionsSheet> {
  String? _only;

  @override
  Widget build(BuildContext context) {
    final counts = reactionCounts(widget.reactions);
    final shown =
        [
          for (final reaction in widget.reactions)
            if (_only == null || reaction.emoji == _only) reaction,
        ]..sort(
          (a, b) =>
              (a.userId == widget.myId ? 0 : 1) -
              (b.userId == widget.myId ? 0 : 1),
        );
    final primary = Theme.of(context).colorScheme.primary;

    Widget tab(String? emoji, String label) => Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: _only == emoji,
        showCheckmark: false,
        selectedColor: primary.withValues(alpha: 0.16),
        onSelected: (_) => setState(() => _only = emoji),
      ),
    );

    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(
              '${widget.reactions.length} '
              '${widget.reactions.length == 1 ? 'reaction' : 'reactions'}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                tab(null, 'All ${widget.reactions.length}'),
                for (final MapEntry(key: emoji, value: count) in counts)
                  tab(emoji, '$emoji $count'),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final reaction in shown)
                  _ReactionRow(
                    reaction: reaction,
                    name: widget.nameOf(reaction.userId),
                    mine: reaction.userId == widget.myId,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ReactionRow extends StatelessWidget {
  final Reaction reaction;
  final String name;
  final bool mine;

  const _ReactionRow({
    required this.reaction,
    required this.name,
    required this.mine,
  });

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Avatar(
      user: User(id: reaction.userId, name: name),
      size: 40,
      showOnline: false,
    ),
    title: Text(mine ? 'You' : name),
    subtitle: mine ? const Text('Tap to remove') : null,
    trailing: Text(reaction.emoji, style: const TextStyle(fontSize: 24)),
    onTap: mine ? () => Navigator.of(context).pop(reaction.emoji) : null,
  );
}

/// Each emoji and how many reacted with it, the most first.
List<MapEntry<String, int>> reactionCounts(List<Reaction> reactions) {
  final counts = <String, int>{};
  for (final reaction in reactions) {
    counts[reaction.emoji] = (counts[reaction.emoji] ?? 0) + 1;
  }
  return counts.entries.toList()..sort((a, b) => b.value - a.value);
}
