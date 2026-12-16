import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/e2ee_repository.dart';

/// When each contact's security code changed, by user id.
final codeChangesProvider =
    StreamProvider.autoDispose<Map<String, List<DateTime>>>(
      (ref) => ref.watch(e2eeRepositoryProvider).codeChanges(),
    );

const _codeChanged = 'security_code_changed';

/// [message] is one of [withCodeChanges]' own lines.
bool isCodeChange(Message message) => message.systemEvent == _codeChanged;

/// The chat's [messages] (oldest first) with a line wherever the security
/// code of one of [people] changed, as on WhatsApp. Only between messages:
/// a change from before the first one here says nothing about this chat.
List<Message> withCodeChanges(
  List<Message> messages,
  Map<String, List<DateTime>> changes,
  Iterable<User> people,
) {
  final lines = [
    for (final person in people)
      for (final time in changes[person.id] ?? const <DateTime>[])
        Message(
          id: '$_codeChanged ${person.id} ${time.microsecondsSinceEpoch}',
          text: person.name,
          time: time,
          isMe: false,
          senderId: person.id,
          kind: MessageKind.system,
          systemEvent: _codeChanged,
        ),
  ]..sort((a, b) => a.time.compareTo(b.time));
  if (lines.isEmpty || messages.isEmpty) return messages;
  final all = [...messages];
  for (final line in lines.reversed) {
    final after = all.lastIndexWhere((m) => !m.time.isAfter(line.time));
    if (after != -1) all.insert(after + 1, line);
  }
  return all;
}

/// "Your security code with Nimal changed" (MOBILE_INTEGRATION §5.7).
class SecurityLine extends StatelessWidget {
  final String name;

  const SecurityLine({super.key, required this.name});

  Future<void> _explain(BuildContext context) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Security code changed'),
      content: Text(
        '$name may have reinstalled ChatWBee or changed phones. Your '
        'messages are still end-to-end encrypted.\n\n'
        "If you didn't expect this, check with $name in person or by phone "
        'before you send anything private.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('OK'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Material(
        color: context.surface.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _explain(context),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Text(
              '🔒 Your security code with $name changed. Tap to learn more.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: context.subtext),
            ),
          ),
        ),
      ),
    ),
  );
}
