import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';

/// A row of the chat, a message or an album, that can be ticked while
/// choosing messages to delete (MOBILE_INTEGRATION §7 "Deleting several
/// messages"), as on WhatsApp: a round tick on the left, and a tap
/// anywhere on the row ticks or unticks it. Nothing in the row can be
/// opened meanwhile.
///
/// The bubble keeps its size, so the list doesn't move: one on the left
/// moves over into the empty space on its other side to make room for the
/// tick. Out of [selecting], it's just [child].
class SelectableRow extends StatelessWidget {
  /// Room for the tick, on the left of the row.
  static const tickWidth = 32.0;

  /// Whether messages are being chosen.
  final bool selecting;

  /// Whether this row can be chosen: not one still sending, say.
  final bool selectable;
  final bool selected;

  /// The bubble is on the left: someone else's.
  final bool onLeft;

  /// How far the tint goes past the row on each side, to the edges of the
  /// screen.
  final double edge;

  /// For the tick's key: the row's first message.
  final String id;
  final VoidCallback onToggle;
  final Widget child;

  const SelectableRow({
    super.key,
    required this.selecting,
    required this.selectable,
    required this.selected,
    required this.onLeft,
    required this.id,
    required this.onToggle,
    required this.child,
    this.edge = 0,
  });

  @override
  Widget build(BuildContext context) {
    final choosable = selecting && selectable;
    final ticked = choosable && selected;
    final primary = Theme.of(context).colorScheme.primary;
    // The same widgets either way, so the bubble isn't built anew (a voice
    // note playing goes on) when choosing starts or ends.
    // A long press is a tap here too.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: choosable ? onToggle : null,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: -edge,
            right: -edge,
            top: 0,
            bottom: 0,
            child: ColoredBox(
              color: ticked
                  ? primary.withValues(alpha: 0.12)
                  : Colors.transparent,
            ),
          ),
          AbsorbPointer(
            absorbing: selecting,
            child: Transform.translate(
              offset: Offset(choosable && onLeft ? tickWidth : 0, 0),
              child: child,
            ),
          ),
          if (choosable)
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: tickWidth,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Icon(
                  ticked
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked_rounded,
                  key: ValueKey('tick-$id'),
                  size: 22,
                  color: ticked ? primary : context.subtext,
                  semanticLabel: ticked ? 'Selected' : 'Not selected',
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// In place of the message box while choosing messages to delete: how
/// many are ticked, Cancel, and a red Delete.
class SelectionBar extends StatelessWidget {
  /// The least it needs, at the bottom of the screen.
  static double heightIn(BuildContext context) =>
      56 + MediaQuery.paddingOf(context).bottom;

  final int count;
  final VoidCallback onCancel;
  final VoidCallback onDelete;

  /// To another app, as on WhatsApp: `null` unless all those chosen can
  /// go, e.g. photos.
  final VoidCallback? onShare;

  const SelectionBar({
    super.key,
    required this.count,
    required this.onCancel,
    required this.onDelete,
    this.onShare,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      key: const ValueKey('selection-bar'),
      color: context.surface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: [
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '$count selected',
                  key: const ValueKey('selected-count'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              TextButton(onPressed: onCancel, child: const Text('Cancel')),
              if (onShare != null)
                IconButton(
                  key: const ValueKey('share-selected'),
                  tooltip: 'Share',
                  onPressed: onShare,
                  icon: const Icon(Icons.share_outlined),
                ),
              const SizedBox(width: 6),
              FilledButton.icon(
                key: const ValueKey('delete-selected'),
                onPressed: count == 0 ? null : onDelete,
                style: FilledButton.styleFrom(
                  backgroundColor: colors.error,
                  foregroundColor: colors.onError,
                ),
                icon: const Icon(Icons.delete_outline_rounded, size: 20),
                label: const Text('Delete'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
