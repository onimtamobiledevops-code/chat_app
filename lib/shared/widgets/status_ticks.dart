import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/models.dart';

/// How far a message of the user's own got (MOBILE_INTEGRATION §8): a clock
/// until the server has it, one tick, two once it's on someone's device,
/// two blue ones once it's read.
class StatusTicks extends StatelessWidget {
  final MessageStatus status;
  final Color? color;

  const StatusTicks({super.key, required this.status, this.color});

  @override
  Widget build(BuildContext context) {
    final base = color ?? context.subtext;
    return Icon(
      switch (status) {
        MessageStatus.sending => Icons.schedule_rounded,
        MessageStatus.sent => Icons.done_rounded,
        MessageStatus.failed => Icons.error_outline_rounded,
        _ => Icons.done_all_rounded,
      },
      semanticLabel: switch (status) {
        MessageStatus.sending => 'Sending',
        MessageStatus.sent => 'Sent',
        MessageStatus.delivered => 'Delivered',
        MessageStatus.read => 'Read',
        MessageStatus.failed => 'Not sent',
      },
      size: status == MessageStatus.sending ? 13 : 16,
      color: switch (status) {
        MessageStatus.read => const Color(0xFF38BDF8),
        MessageStatus.failed => Colors.redAccent,
        _ => base,
      },
    );
  }
}
