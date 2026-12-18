import 'package:flutter/material.dart';

/// Before a message's time, as on WhatsApp: a pin if the user pinned it,
/// a star if they starred it (MOBILE_INTEGRATION §7).
class MarkIcons extends StatelessWidget {
  final bool starred;
  final bool pinned;
  final Color color;

  const MarkIcons({
    super.key,
    required this.starred,
    required this.pinned,
    required this.color,
  });

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (pinned)
        Padding(
          padding: const EdgeInsets.only(right: 3),
          child: Icon(
            Icons.push_pin_rounded,
            key: const ValueKey('pinned-mark'),
            size: 12,
            color: color,
            semanticLabel: 'Pinned',
          ),
        ),
      if (starred)
        Padding(
          padding: const EdgeInsets.only(right: 3),
          child: Icon(
            Icons.star_rounded,
            key: const ValueKey('starred-mark'),
            size: 12,
            color: color,
            semanticLabel: 'Starred',
          ),
        ),
    ],
  );
}
