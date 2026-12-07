import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/media/media_info.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/theme_mode_provider.dart';
import '../../../core/utils/format.dart';
import '../../../core/utils/ids.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/attachment_repository.dart';
import '../../../data/repositories/chat_repository.dart';
import '../../../shared/widgets/avatar.dart';
import '../../../data/models/call_models.dart';
import '../../auth/providers/auth_provider.dart';
import '../../calls/providers/call_history_provider.dart';
import '../../calls/providers/call_provider.dart';
import '../../calls/view/call_overlay.dart';
import '../../groups/view/group_info_screen.dart';
import '../providers/conversation_provider.dart';
import '../widgets/chat_doodle_pattern.dart';
import '../widgets/message_actions.dart';
import '../widgets/message_bubble.dart';
import '../widgets/message_input.dart';
import 'attachment_preview_screen.dart';
import 'forward_screen.dart';

/// One chat. [peer] is shown in the header for a chat that isn't in the
/// chat list yet (a new chat opened from Contacts).
class ChatScreen extends ConsumerStatefulWidget {
  final String chatId;
  final User? peer;

  const ChatScreen({super.key, required this.chatId, this.peer});

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

enum _AttachFrom { gallery, camera, video, document }

typedef _Picked = ({
  Uint8List bytes,
  String name,
  AttachmentKind kind,
  int? width,
  int? height,

  /// Videos: where the picker put it, its thumbnail and length.
  String? path,
  Uint8List? thumbnail,
  int? seconds,
});

class _ChatScreenState extends ConsumerState<ChatScreen> {
  /// The typing indicator expires on other devices after ~5 s, so say
  /// it again while the user keeps typing.
  static const _typingEvery = Duration(seconds: 4);

  late final ChatRepository _repository = ref.read(chatRepositoryProvider);
  Timer? _typing;
  bool _isTyping = false;

  /// The message being replied to, or edited.
  Message? _replyTo;
  Message? _editing;

  /// Seen as a group: if it leaves the chat list, the user was removed.
  bool _wasGroup = false;

  ConversationNotifier get _conversation =>
      ref.read(conversationProvider(widget.chatId).notifier);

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

  Message? _takeReply() {
    final reply = _replyTo;
    if (reply != null) setState(() => _replyTo = null);
    return reply;
  }

  Future<void> _send(String text, List<Mention> mentions) async {
    _setTyping(false);
    final editing = _editing;
    if (editing != null) {
      setState(() => _editing = null);
      if (text == editing.text) return;
      return _run(() => _conversation.edit(editing, text, mentions: mentions));
    }
    await _run(
      () => _conversation.send(text, replyTo: _takeReply(), mentions: mentions),
    );
  }

  Future<void> _retry(Message message) =>
      _run(() => _conversation.retry(message));

  /// Runs [action], showing what went wrong.
  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      _showError(e);
    }
  }

  void _showError(Object error) => _tell(error.toString());

  void _tell(String text, {SnackBarAction? action}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), action: action));
  }

  // ───────────────────────── Message actions ─────────────────────────

  Future<void> _onLongPress(Message message, String? myId) async {
    final mine = message.reactions
        .where((r) => r.userId == myId)
        .map((r) => r.emoji)
        .firstOrNull;
    final choice = await showMessageActions(context, message, myReaction: mine);
    if (choice == null || !mounted) return;
    final emoji = choice.emoji;
    if (emoji != null) return _run(() => _conversation.react(message, emoji));

    switch (choice.action!) {
      case MessageAction.reply:
        setState(() {
          _replyTo = message;
          _editing = null;
        });
      case MessageAction.copy:
        await Clipboard.setData(ClipboardData(text: message.text));
        _tell('Copied');
      case MessageAction.forward:
        final failed = await Navigator.of(context).push<List<String>>(
          MaterialPageRoute(
            builder: (_) =>
                ForwardScreen(fromChatId: widget.chatId, message: message),
          ),
        );
        if (failed == null) return;
        _tell(
          failed.isEmpty
              ? 'Forwarded'
              : "Couldn't forward to ${failed.join(', ')}",
        );
      case MessageAction.edit:
        setState(() {
          _editing = message;
          _replyTo = null;
        });
      case MessageAction.info:
        await _showInfo(message);
      case MessageAction.deleteForEveryone:
        if (!await _confirm(
          'Delete for everyone?',
          'This message will be deleted for everyone in this chat.',
        )) {
          return;
        }
        await _run(() async {
          await _conversation.deleteForEveryone(message);
          _tell(
            'Message deleted',
            action: SnackBarAction(
              label: 'Undo',
              onPressed: () => _run(() => _conversation.restore(message)),
            ),
          );
        });
      case MessageAction.deleteForMe:
        if (!await _confirm(
          'Delete for me?',
          'This message will be removed from all your devices. Others in '
              'the chat can still see it.',
        )) {
          return;
        }
        await _run(() => _conversation.deleteForMe(message));
      case MessageAction.retry:
        await _retry(message);
      case MessageAction.discard:
        _conversation.discard(message);
    }
  }

  Future<bool> _confirm(String title, String message) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
              ),
              child: const Text('Delete'),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _showInfo(Message message) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (_) => _SeenBySheet(
      seenBy: _repository.seenBy(widget.chatId, message.id),
      sentAt: message.time,
    ),
  );

  // ─────────────────────────── Attachments ───────────────────────────

  Future<void> _attach() async {
    final from = await showModalBottomSheet<_AttachFrom>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (from, icon, label) in const [
              (_AttachFrom.gallery, Icons.photo_outlined, 'Photo'),
              (_AttachFrom.camera, Icons.photo_camera_outlined, 'Camera'),
              (_AttachFrom.video, Icons.videocam_outlined, 'Video'),
              (_AttachFrom.document, Icons.insert_drive_file_outlined, 'File'),
            ])
              ListTile(
                leading: Icon(
                  icon,
                  color: Theme.of(context).colorScheme.primary,
                ),
                title: Text(label),
                onTap: () => Navigator.of(context).pop(from),
              ),
          ],
        ),
      ),
    );
    if (from == null || !mounted) return;
    try {
      // Pickers take the app to the background: don't lock meanwhile.
      final picked = await ref
          .read(authProvider.notifier)
          .keepUnlockedWhile(() => _pick(from));
      if (picked == null || !mounted) return;
      final caption = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => AttachmentPreviewScreen(
            bytes: picked.bytes,
            fileName: picked.name,
            kind: picked.kind,
            path: picked.path,
          ),
        ),
      );
      if (caption == null || !mounted) return;
      final messageId = newUuid();
      final path = await ref
          .read(attachmentRepositoryProvider)
          .keep(messageId, picked.name, picked.bytes);
      await _conversation.sendAttachment(
        messageId: messageId,
        attachment: MessageAttachment(
          kind: picked.kind,
          fileName: picked.name,
          mime: mimeTypeOf(picked.name),
          size: picked.bytes.length,
          width: picked.width,
          height: picked.height,
          durationSeconds: picked.seconds,
          thumbnail: picked.thumbnail == null
              ? null
              : base64Encode(picked.thumbnail!),
          localPath: path,
        ),
        caption: caption.trim(),
        replyTo: _takeReply(),
      );
    } catch (e) {
      _showError(e);
    }
  }

  static const _tooBig = ApiException('Files can be up to 25 MB.');

  Future<_Picked?> _pick(_AttachFrom from) async {
    switch (from) {
      case _AttachFrom.gallery || _AttachFrom.camera:
        final file = await ImagePicker().pickImage(
          source: from == _AttachFrom.camera
              ? ImageSource.camera
              : ImageSource.gallery,
          imageQuality: 85,
          maxWidth: 2560,
          maxHeight: 2560,
        );
        if (file == null) return null;
        final bytes = await file.readAsBytes();
        if (bytes.length > AttachmentRepository.maxBytes) throw _tooBig;
        final (width, height) = await imageSizeOf(bytes);
        return (
          bytes: bytes,
          name: file.name,
          kind: AttachmentKind.image,
          width: width,
          height: height,
          path: null,
          thumbnail: null,
          seconds: null,
        );
      case _AttachFrom.video:
        final file = await ImagePicker().pickVideo(source: ImageSource.gallery);
        if (file == null) return null;
        if (await file.length() > AttachmentRepository.maxBytes) throw _tooBig;
        final video = await VideoFrames.details(file.path);
        return (
          bytes: await file.readAsBytes(),
          name: file.name,
          kind: AttachmentKind.video,
          width: video.width,
          height: video.height,
          path: file.path,
          thumbnail: video.thumbnail,
          seconds: video.seconds,
        );
      case _AttachFrom.document:
        final file = await FilePicker.pickFile();
        if (file == null) return null;
        if ((await file.length() ?? 0) > AttachmentRepository.maxBytes) {
          throw _tooBig;
        }
        final bytes = await file.readAsBytes();
        if (bytes.length > AttachmentRepository.maxBytes) throw _tooBig;
        return (
          bytes: bytes,
          name: file.name,
          kind: AttachmentKind.file,
          width: null,
          height: null,
          path: null,
          thumbnail: null,
          seconds: null,
        );
    }
  }

  Future<void> _sendVoice(VoiceNote note) async {
    try {
      final recorded = File(note.path);
      final bytes = await recorded.readAsBytes();
      final messageId = newUuid();
      final path = await ref
          .read(attachmentRepositoryProvider)
          .keep(messageId, 'voice.m4a', bytes);
      unawaited(recorded.delete().then((_) {}, onError: (_) {}));
      await _conversation.sendAttachment(
        messageId: messageId,
        attachment: MessageAttachment(
          kind: AttachmentKind.voice,
          fileName: 'voice.m4a',
          mime: 'audio/mp4',
          size: bytes.length,
          durationSeconds: note.seconds,
          localPath: path,
        ),
        replyTo: _takeReply(),
      );
    } catch (e) {
      _showError(e);
    }
  }

  // ───────────────────────────── Layout ─────────────────────────────

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  @override
  Widget build(BuildContext context) {
    final chat = ref.watch(chatByIdProvider(widget.chatId));
    final user = chat?.user ?? widget.peer;
    final conversation = ref.watch(conversationProvider(widget.chatId));
    final wallpaper = ref.watch(chatWallpaperProvider);
    final messageFontSize = ref.watch(messageFontSizeProvider);
    final myId = ref.watch(authProvider.select((a) => a.value?.user.id));
    final isGroup = chat?.isGroup ?? _wasGroup;
    if (chat?.isGroup ?? false) _wasGroup = true;
    final removed = _wasGroup && chat == null;
    final header = user ?? User(id: widget.chatId, name: 'Chat');

    String nameOf(String? userId) {
      if (userId == null) return '';
      if (userId == myId) return 'You';
      for (final member in chat?.members ?? const <ChatMember>[]) {
        if (member.user.id == userId) return member.user.name;
      }
      if (!isGroup && header.id == userId) return header.name;
      return userId;
    }

    final typing = chat?.isTyping ?? false;
    final subtitle = typing
        ? 'typing…'
        : isGroup
        ? _memberNames(chat, nameOf)
        : header.isOnline
        ? 'Online'
        : 'End-to-end encrypted';

    return Scaffold(
      appBar: AppBar(
        backgroundColor: context.surface,
        titleSpacing: 0,
        title: InkWell(
          onTap: isGroup && !removed
              ? () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => GroupInfoScreen(groupId: widget.chatId),
                  ),
                )
              : null,
          child: Row(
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
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: header.isOnline || typing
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
        actions: [
          if (!removed)
            for (final type in CallType.values)
              IconButton(
                tooltip: type.isVideo ? 'Video call' : 'Voice call',
                onPressed: () => placeCall(
                  context,
                  ref,
                  chatId: widget.chatId,
                  peer: header,
                  isGroup: isGroup,
                  type: type,
                ),
                icon: Icon(
                  type.isVideo ? Icons.videocam_outlined : Icons.call_outlined,
                ),
              ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          if (isGroup && !removed)
            _RunningCall(chatId: widget.chatId, group: header),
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
                      myId: myId,
                      nameOf: nameOf,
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
          if (removed)
            const _Notice("You're no longer in this group.")
          else if (chat != null && !chat.canSend)
            const _Notice('Only admins can send messages.')
          else
            MessageInput(
              onSend: _send,
              onTypingChanged: _setTyping,
              onAttach: _attach,
              onVoice: _sendVoice,
              editingText: _editing?.text,
              mentionable: [
                if (isGroup)
                  for (final member in chat?.members ?? const <ChatMember>[])
                    if (member.user.id != myId) member,
              ],
              banner: _editing != null
                  ? InputBanner(
                      icon: Icons.edit_outlined,
                      title: 'Edit message',
                      text: _editing!.text,
                      onClose: () => setState(() => _editing = null),
                    )
                  : _replyTo != null
                  ? InputBanner(
                      icon: Icons.reply_rounded,
                      title: 'Replying to ${nameOf(_replyTo!.senderId)}',
                      text: _replyTo!.preview,
                      onClose: () => setState(() => _replyTo = null),
                    )
                  : null,
            ),
        ],
      ),
    );
  }

  /// E.g. "You, Kasun, Nimal".
  static String _memberNames(Chat? chat, String Function(String?) nameOf) {
    final members = chat?.members ?? const <ChatMember>[];
    if (members.isEmpty) return 'Group';
    final names = [for (final m in members) nameOf(m.user.id)]
      ..sort((a, b) => a == 'You' ? -1 : (b == 'You' ? 1 : a.compareTo(b)));
    return names.join(', ');
  }

  Widget _messages(
    ConversationState state, {
    required double fontSize,
    required bool isGroup,
    required String? myId,
    required String Function(String?) nameOf,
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
          _conversation.loadOlder();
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
                onLongPress: () => _onLongPress(m, myId),
                nameOf: nameOf,
                myId: myId,
                onReact: (emoji) => _run(() => _conversation.react(m, emoji)),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Instead of the text box.
/// A group call is on in this chat and the user isn't in it: join it
/// (MOBILE_INTEGRATION §11, "anyone can join late").
class _RunningCall extends ConsumerWidget {
  final String chatId;
  final User group;

  const _RunningCall({required this.chatId, required this.group});

  Future<void> _join(BuildContext context, WidgetRef ref, CallInfo call) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref
          .read(callProvider.notifier)
          .joinRunning(chatId: chatId, group: group, call: call);
    } on Object catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final call = ref.watch(activeCallProvider(chatId)).value;
    final mine = ref.watch(
      callProvider.select((mine) => mine?.isLive == true ? mine?.callId : null),
    );
    if (call == null || call.callId == mine) return const SizedBox.shrink();
    return Material(
      color: AppColors.accent.withValues(alpha: 0.12),
      child: ListTile(
        key: const ValueKey('running-call'),
        dense: true,
        leading: Icon(
          call.type.isVideo ? Icons.videocam_rounded : Icons.call_rounded,
          color: AppColors.accent,
        ),
        title: Text(
          'A ${call.type.isVideo ? 'video' : 'voice'} call is on',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: call.callerName == null
            ? null
            : Text('Started by ${call.callerName}'),
        trailing: FilledButton(
          style: FilledButton.styleFrom(backgroundColor: AppColors.accent),
          onPressed: () => _join(context, ref, call),
          child: const Text('Join'),
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  final String text;

  const _Notice(this.text);

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    color: context.surface,
    padding: const EdgeInsets.all(18),
    child: SafeArea(
      top: false,
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(color: context.subtext),
      ),
    ),
  );
}

/// Who has read a message (`GET …/seen`).
class _SeenBySheet extends StatelessWidget {
  final Future<List<ReadReceipt>> seenBy;
  final DateTime sentAt;

  const _SeenBySheet({required this.seenBy, required this.sentAt});

  @override
  Widget build(BuildContext context) => SafeArea(
    child: FutureBuilder<List<ReadReceipt>>(
      future: seenBy,
      builder: (context, snapshot) {
        final receipts = snapshot.data;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                'Sent ${formatChatTime(sentAt)}'
                '${formatChatTime(sentAt).contains(':') ? '' : ', ${formatClock(sentAt)}'}',
                style: TextStyle(color: context.subtext),
              ),
            ),
            if (snapshot.hasError)
              Padding(
                padding: const EdgeInsets.all(20),
                child: Text(snapshot.error.toString()),
              )
            else if (receipts == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (receipts.isEmpty)
              const ListTile(
                leading: Icon(Icons.done_rounded),
                title: Text('Not read yet'),
              )
            else
              for (final receipt in receipts)
                ListTile(
                  leading: const Icon(
                    Icons.done_all_rounded,
                    color: AppColors.accent,
                  ),
                  title: Text(receipt.name),
                  subtitle: receipt.readAt == null
                      ? null
                      : Text(
                          'Read ${formatChatTime(receipt.readAt!)}'
                          '${formatChatTime(receipt.readAt!).contains(':') ? '' : ', ${formatClock(receipt.readAt!)}'}',
                        ),
                ),
            const SizedBox(height: 8),
          ],
        );
      },
    ),
  );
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
