import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/theme_mode_provider.dart';
import '../../../core/utils/format.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/chat_repository.dart';
import '../../../shared/widgets/avatar.dart';
import '../providers/conversation_provider.dart';
import '../widgets/chat_doodle_pattern.dart';
import '../widgets/message_bubble.dart';
import '../widgets/message_input.dart';

/// One chat. [peer] is shown in the header for a chat that isn't in the
/// chat list yet (a new chat opened from Contacts).
class ChatScreen extends ConsumerStatefulWidget {
  final String chatId;
  final User? peer;

  const ChatScreen({super.key, required this.chatId, this.peer});

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  /// The typing indicator expires on other devices after ~5 s, so say
  /// it again while the user keeps typing.
  static const _typingEvery = Duration(seconds: 4);

  late final ChatRepository _repository = ref.read(chatRepositoryProvider);
  Timer? _typing;
  bool _isTyping = false;

  @override
  void dispose() {
    _setTyping(false);
    super.dispose();
  }

  void _setTyping(bool typing) {
    _typing?.cancel();
    _typing = null;
    if (!typing && !_isTyping) return;
    _isTyping = typing;
    void tell() => _repository
        .setTyping(widget.chatId, typing)
        .catchError((Object e) => debugPrint('Typing update failed: $e'));
    tell();
    if (typing) _typing = Timer.periodic(_typingEvery, (_) => tell());
  }

  Future<void> _send(String text) async {
    _setTyping(false);
    try {
      await ref.read(conversationProvider(widget.chatId).notifier).send(text);
    } catch (e) {
      _showError(e);
    }
  }

  Future<void> _retry(Message message) async {
    try {
      await ref
          .read(conversationProvider(widget.chatId).notifier)
          .retry(message);
    } catch (e) {
      _showError(e);
    }
  }

  void _showError(Object error) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(error.toString())));
  }

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  @override
  Widget build(BuildContext context) {
    final chat = ref.watch(chatByIdProvider(widget.chatId));
    final user = chat?.user ?? widget.peer;
    final conversation = ref.watch(conversationProvider(widget.chatId));
    final wallpaper = ref.watch(chatWallpaperProvider);
    final messageFontSize = ref.watch(messageFontSizeProvider);
    final isGroup = chat?.isGroup ?? false;
    final header = user ?? User(id: widget.chatId, name: 'Chat');

    return Scaffold(
      appBar: AppBar(
        backgroundColor: context.surface,
        titleSpacing: 0,
        title: Row(
          children: [
            Hero(
              tag: 'avatar-${header.id}',
              child: Avatar(user: header, size: 40),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    header.name,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    chat?.isTyping ?? false
                        ? 'typing…'
                        : isGroup
                        ? 'Group'
                        : header.isOnline
                        ? 'Online'
                        : 'End-to-end encrypted',
                    style: TextStyle(
                      fontSize: 12,
                      color: header.isOnline || (chat?.isTyping ?? false)
                          ? AppColors.accent
                          : context.subtext,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: DecoratedBox(
              decoration: wallpaper.decoration,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const ChatDoodlePattern(),
                  conversation.when(
                    data: (state) => _messages(
                      state,
                      fontSize: messageFontSize,
                      isGroup: isGroup,
                    ),
                    loading: () =>
                        const Center(child: CircularProgressIndicator()),
                    error: (e, _) => Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(e.toString(), textAlign: TextAlign.center),
                            TextButton(
                              onPressed: () => ref.invalidate(
                                conversationProvider(widget.chatId),
                              ),
                              child: const Text('Try again'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          MessageInput(onSend: _send, onTypingChanged: _setTyping),
        ],
      ),
    );
  }

  Widget _messages(
    ConversationState state, {
    required double fontSize,
    required bool isGroup,
  }) {
    // Reversed so the list starts at the bottom (newest message).
    final reversed = state.messages.reversed.toList();
    if (reversed.isEmpty) {
      return Center(
        child: Container(
          margin: const EdgeInsets.all(32),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: context.surface,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Text(
            '🔒 Messages are end-to-end encrypted. Say hi!',
            textAlign: TextAlign.center,
            style: TextStyle(color: context.subtext),
          ),
        ),
      );
    }
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.metrics.extentAfter < 400) {
          ref.read(conversationProvider(widget.chatId).notifier).loadOlder();
        }
        return false;
      },
      child: ListView.builder(
        reverse: true,
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        itemCount: reversed.length + (state.loadingOlder ? 1 : 0),
        itemBuilder: (_, i) {
          if (i == reversed.length) {
            return const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          final m = reversed[i];
          final Message? newer = i > 0 ? reversed[i - 1] : null;
          final Message? older = i < reversed.length - 1
              ? reversed[i + 1]
              : null;

          final showDay = older == null || !_sameDay(older.time, m.time);
          final first =
              showDay || older.isMe != m.isMe || older.senderId != m.senderId;
          final last =
              newer == null ||
              newer.isMe != m.isMe ||
              newer.senderId != m.senderId ||
              !_sameDay(newer.time, m.time);

          return Column(
            children: [
              if (showDay) _DayChip(label: formatDayHeader(m.time)),
              MessageBubble(
                key: ValueKey(m.id),
                message: m,
                fontSize: fontSize,
                isFirstInGroup: first,
                isLastInGroup: last,
                showSender: isGroup && first,
                onRetry: () => _retry(m),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _DayChip extends StatelessWidget {
  final String label;

  const _DayChip({required this.label});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: context.surface,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: context.subtext,
          ),
        ),
      ),
    );
  }
}
