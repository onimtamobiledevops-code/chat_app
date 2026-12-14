import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../data/models/models.dart';
import '../providers/chats_provider.dart';

/// Mutes [chat], asking for how long first, or unmutes it. Says so if the
/// server refuses.
Future<void> toggleMute(BuildContext context, WidgetRef ref, Chat chat) async {
  final messenger = ScaffoldMessenger.of(context);
  final chats = ref.read(chatsProvider.notifier);
  try {
    if (chat.isMuted) {
      await chats.unmute(chat.id);
      return;
    }
    final duration = await showDialog<MuteFor>(
      context: context,
      builder: (_) => const MuteDialog(),
    );
    if (duration == null) return;
    await chats.mute(chat.id, duration);
  } catch (e) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('$e')));
  }
}

/// "Muted until 5:30 PM", "… until tomorrow, 9:00 AM", "… until 21/12/26",
/// or "Muted until you unmute it".
String muteLabel(Chat chat, {DateTime? now}) {
  final until = chat.mutedUntil;
  if (until == null) return 'Muted until you unmute it';
  final local = until.toLocal();
  final days = DateUtils.dateOnly(
    local,
  ).difference(DateUtils.dateOnly(now ?? clock.now())).inDays;
  final when = switch (days) {
    <= 0 => formatClock(local),
    1 => 'tomorrow, ${formatClock(local)}',
    _ => '${local.day}/${local.month}/${local.year % 100}',
  };
  return 'Muted until $when';
}

/// How long to mute a chat for, as WhatsApp asks. Pops with the choice,
/// or `null` if cancelled.
class MuteDialog extends StatefulWidget {
  const MuteDialog({super.key});

  @override
  State<MuteDialog> createState() => _MuteDialogState();
}

class _MuteDialogState extends State<MuteDialog> {
  var _choice = MuteFor.eightHours;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Mute notifications'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "You won't be notified of new messages in this chat, on any of "
            'your devices. Calls still ring.',
            style: TextStyle(color: context.subtext, fontSize: 13.5),
          ),
          const SizedBox(height: 8),
          RadioGroup<MuteFor>(
            groupValue: _choice,
            onChanged: (choice) {
              if (choice != null) setState(() => _choice = choice);
            },
            child: Column(
              children: [
                for (final duration in MuteFor.values)
                  RadioListTile<MuteFor>(
                    key: ValueKey('mute-${duration.id}'),
                    value: duration,
                    title: Text(duration.label),
                    contentPadding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_choice),
          child: const Text('Mute'),
        ),
      ],
    );
  }
}
