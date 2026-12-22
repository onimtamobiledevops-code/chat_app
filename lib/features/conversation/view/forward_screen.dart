import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/models.dart';
import '../../../shared/widgets/avatar.dart';
import '../../chats/providers/chats_provider.dart';
import '../providers/conversation_provider.dart';

/// Picks chats to forward [messages] to (one, or an album's photos), then
/// sends them to each, encrypted again for that chat (MOBILE_INTEGRATION
/// §8 "Forwarding"). Pops with the names of the chats it couldn't reach.
class ForwardScreen extends ConsumerStatefulWidget {
  final String fromChatId;
  final List<Message> messages;

  const ForwardScreen({
    super.key,
    required this.fromChatId,
    required this.messages,
  });

  @override
  ConsumerState<ForwardScreen> createState() => _ForwardScreenState();
}

class _ForwardScreenState extends ConsumerState<ForwardScreen> {
  final _selected = <String>{};
  String _query = '';
  bool _sending = false;

  Future<void> _send(List<Chat> chats) async {
    setState(() => _sending = true);
    try {
      final failed = await ref
          .read(conversationProvider(widget.fromChatId).notifier)
          .forward(widget.messages, _selected.toList());
      if (!mounted) return;
      final names = [
        for (final chat in chats)
          if (failed.contains(chat.id)) chat.user.name,
      ];
      Navigator.of(context).pop(names);
    } catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    final chats = ref.watch(chatsProvider);
    final query = _query.toLowerCase();
    final list = [
      for (final chat in chats.value ?? const <Chat>[])
        if (chat.canSend &&
            !chat.isBlocked &&
            (chat.user.name.toLowerCase().contains(query) ||
                chat.user.id.contains(query)))
          chat,
    ]..sort((a, b) => b.time.compareTo(a.time));

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _selected.isEmpty ? 'Forward to…' : '${_selected.length} selected',
        ),
      ),
      floatingActionButton: _selected.isEmpty
          ? null
          : FloatingActionButton(
              tooltip: 'Send',
              onPressed: _sending ? null : () => _send(list),
              child: _sending
                  ? const SizedBox.square(
                      dimension: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    )
                  : const Icon(Icons.send_rounded),
            ),
      body: chats.isLoading && chats.value == null
          ? const Center(child: CircularProgressIndicator())
          : ListView.builder(
              padding: const EdgeInsets.only(bottom: 96),
              itemCount: list.length + 1,
              itemBuilder: (context, i) {
                if (i == 0) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: TextField(
                      onChanged: (value) => setState(() => _query = value),
                      decoration: const InputDecoration(
                        hintText: 'Search chats',
                        prefixIcon: Icon(Icons.search_rounded),
                      ),
                    ),
                  );
                }
                final chat = list[i - 1];
                final selected = _selected.contains(chat.id);
                return CheckboxListTile(
                  value: selected,
                  onChanged: _sending
                      ? null
                      : (_) => setState(
                          () => selected
                              ? _selected.remove(chat.id)
                              : _selected.add(chat.id),
                        ),
                  secondary: Avatar(
                    user: chat.user,
                    size: 44,
                    showOnline: false,
                    group: chat.isGroup,
                  ),
                  title: Text(chat.user.name),
                  subtitle: Text(
                    chat.isGroup ? 'Group' : chat.user.id,
                    style: TextStyle(color: context.subtext),
                  ),
                );
              },
            ),
    );
  }
}
