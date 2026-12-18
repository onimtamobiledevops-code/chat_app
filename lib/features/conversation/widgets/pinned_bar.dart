import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/models.dart';

/// The user's pinned messages above the chat, as on ChatWBee Web and
/// WhatsApp (MOBILE_INTEGRATION §7): one at a time, the newest pinned
/// first, with "Pinned message 1 of 2" and a mark for each down its side.
/// Tapping goes to the message; touching and holding offers to unpin it.
class PinnedBar extends StatelessWidget {
  /// The newest pinned first.
  final List<Message> pinned;

  /// Which one shows.
  final int index;

  /// In a group: who wrote it, before what it says.
  final String Function(Message)? senderOf;

  final VoidCallback onTap;
  final VoidCallback onLongPress;

  const PinnedBar({
    super.key,
    required this.pinned,
    required this.index,
    required this.onTap,
    required this.onLongPress,
    this.senderOf,
  });

  static const _height = 36.0;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final message = pinned[index];
    final sender = senderOf?.call(message);
    final count = pinned.length;
    return Material(
      key: const ValueKey('pinned-bar'),
      color: context.surface,
      elevation: 1,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 12, 8),
          child: Row(
            children: [
              _Marks(count: count, index: index, color: primary),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      count > 1
                          ? 'Pinned message ${index + 1} of $count'
                          : 'Pinned message',
                      style: TextStyle(
                        color: primary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      sender == null || sender.isEmpty
                          ? message.preview
                          : '$sender: ${message.preview}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.push_pin_rounded,
                size: 18,
                color: context.subtext,
                semanticLabel: 'Pinned',
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A mark for each pinned message, the one showing lit up. Past
/// [_most], those around it.
class _Marks extends StatelessWidget {
  final int count;
  final int index;
  final Color color;

  const _Marks({required this.count, required this.index, required this.color});

  static const _gap = 2.0;
  static const _most = 6;

  @override
  Widget build(BuildContext context) {
    final shown = count < _most ? count : _most;
    final first = (index - shown ~/ 2).clamp(0, count - shown);
    final height = (PinnedBar._height - _gap * (shown - 1)) / shown;
    return SizedBox(
      width: 3,
      height: PinnedBar._height,
      child: Column(
        children: [
          for (var i = first; i < first + shown; i++) ...[
            if (i > first) const SizedBox(height: _gap),
            Container(
              height: height,
              decoration: BoxDecoration(
                color: i == index ? color : color.withValues(alpha: 0.3),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
