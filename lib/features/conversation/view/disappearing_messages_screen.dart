import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/models.dart';
import '../../chats/providers/chats_provider.dart';
import '../providers/conversation_provider.dart';

/// "Disappearing messages" in a chat's info, with its timer: opens
/// [DisappearingMessagesScreen]. Not in the ChatWBee chat, which refuses
/// it.
class DisappearingMessagesTile extends StatelessWidget {
  const DisappearingMessagesTile({super.key, required this.chat});

  final Chat chat;

  @override
  Widget build(BuildContext context) => ListTile(
    key: const ValueKey('disappearing-messages'),
    leading: const Icon(Icons.timer_outlined),
    title: const Text('Disappearing messages'),
    subtitle: Text(chat.disappearing.label),
    onTap: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DisappearingMessagesScreen(chatId: chat.id),
      ),
    ),
  );
}

/// Picks how long new messages in a chat last before they disappear for
/// everyone in it, as on WhatsApp (MOBILE_INTEGRATION §7 "Disappearing
/// messages"). Either person in a one-to-one chat can change it; in a
/// group, only an admin.
class DisappearingMessagesScreen extends ConsumerStatefulWidget {
  const DisappearingMessagesScreen({super.key, required this.chatId});

  final String chatId;

  @override
  ConsumerState<DisappearingMessagesScreen> createState() =>
      _DisappearingMessagesScreenState();
}

class _DisappearingMessagesScreenState
    extends ConsumerState<DisappearingMessagesScreen> {
  /// Picked, until the server agrees.
  Disappearing? _asking;

  static const _choices = [
    Disappearing.day,
    Disappearing.week,
    Disappearing.ninetyDays,
    Disappearing.off,
  ];

  Future<void> _pick(Disappearing timer) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _asking = timer);
    try {
      await ref
          .read(chatsProvider.notifier)
          .setDisappearing(widget.chatId, timer);
      // Its line in the chat.
      if (mounted && ref.exists(conversationProvider(widget.chatId))) {
        await ref.read(conversationProvider(widget.chatId).notifier).catchUp();
      }
    } on Object catch (e) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(_problem(e))));
    } finally {
      if (mounted) setState(() => _asking = null);
    }
  }

  static String _problem(Object e) => switch (e) {
    ApiException(statusCode: 403, changesAuthState: false) =>
      'Only group admins can change this.',
    ApiException(:final message) when message.isNotEmpty => message,
    _ => "Couldn't change it. Please try again.",
  };

  @override
  Widget build(BuildContext context) {
    final chat = ref.watch(chatByIdProvider(widget.chatId));
    final mayChange =
        chat != null && !chat.isSystem && (!chat.isGroup || chat.isAdmin);
    final current = _asking ?? chat?.disappearing ?? Disappearing.off;
    final busy = _asking != null;
    final note = TextStyle(color: context.subtext, fontSize: 13.5);
    final accent = Theme.of(context).colorScheme.primary;
    final whoChanges = chat?.isGroup ?? false
        ? 'Only group admins can change this.'
        : 'Anyone in the chat can change this.';
    return Scaffold(
      appBar: AppBar(title: const Text('Disappearing messages')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          const SizedBox(height: 24),
          Center(
            child: CircleAvatar(
              radius: 44,
              backgroundColor: accent.withValues(alpha: 0.12),
              child: Icon(Icons.timer_outlined, size: 48, color: accent),
            ),
          ),
          const SizedBox(height: 20),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              children: [
                Text(
                  'Make new messages disappear',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Text(
                  'For more privacy, new messages in this chat disappear '
                  'for everyone after the time you pick. Messages sent '
                  'before stay. $whoChanges',
                  textAlign: TextAlign.center,
                  style: note,
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text(
              'MESSAGE TIMER',
              style: TextStyle(
                color: context.subtext,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.6,
              ),
            ),
          ),
          RadioGroup<Disappearing>(
            groupValue: current,
            onChanged: (timer) {
              if (timer != null && timer != current && mayChange && !busy) {
                _pick(timer);
              }
            },
            child: Column(
              children: [
                for (final timer in _choices)
                  RadioListTile<Disappearing>(
                    key: ValueKey('timer-${timer.id}'),
                    value: timer,
                    enabled: mayChange && !busy,
                    title: Text(timer.label),
                    secondary: _asking == timer
                        ? const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : null,
                  ),
              ],
            ),
          ),
          if (chat != null && chat.isGroup && !chat.isAdmin)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text('Only group admins can change this.', style: note),
            ),
        ],
      ),
    );
  }
}
