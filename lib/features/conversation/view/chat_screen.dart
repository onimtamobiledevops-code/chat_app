import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/media/media_info.dart';
import '../../../core/media/pdf_preview.dart';
import '../../../core/network/api_client.dart';
import '../../../core/notifications/message_notifications.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/theme_mode_provider.dart';
import '../../../core/utils/format.dart';
import '../../../core/utils/ids.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/attachment_repository.dart';
import '../../../data/repositories/calls_repository.dart';
import '../../../data/repositories/chat_repository.dart';
import '../../../shared/widgets/avatar.dart';
import '../../../shared/widgets/sliding_text.dart';
import '../../../data/models/call_models.dart';
import '../../auth/providers/auth_provider.dart';
import '../../blocks/providers/blocks_provider.dart';
import '../../blocks/widgets/block_actions.dart';
import '../../calls/providers/call_history_provider.dart';
import '../../calls/providers/call_provider.dart';
import '../../calls/view/call_overlay.dart';
import '../../chats/widgets/chat_actions.dart';
import '../../chats/widgets/disappearing_icon.dart';
import '../../chats/widgets/mute_dialog.dart';
import '../../connection/connection_notice.dart';
import '../../connection/connection_provider.dart';
import '../../groups/view/group_info_screen.dart';
import '../../links/link_previews.dart';
import '../../presence/presence.dart';
import '../../realtime/realtime.dart';
import '../../realtime/typing_sender.dart';
import '../../status/view/status_screen.dart' show watchRepliedStatus;
import '../providers/conversation_provider.dart';
import '../providers/message_marks_provider.dart';
import '../widgets/album_bubble.dart';
import '../widgets/attach_sheet.dart';
import '../widgets/chat_doodle_pattern.dart';
import '../widgets/message_actions.dart';
import '../widgets/message_bubble.dart';
import '../widgets/message_input.dart';
import '../widgets/message_search.dart';
import '../widgets/pinned_bar.dart';
import '../widgets/security_line.dart';
import '../widgets/select_mode.dart';
import '../widgets/share_messages.dart';
import '../widgets/typing_bubble.dart';
import '../widgets/voice_note_view.dart' show resampleWaveform;
import 'attachment_preview_screen.dart';
import 'contact_info_screen.dart';
import 'forward_screen.dart';
import 'media_preview_screen.dart';
import 'photo_gallery_screen.dart';
import 'view_once_viewer.dart';

/// One chat. [peer] is shown in the header for a chat that isn't in the
/// chat list yet (a new chat opened from Contacts).
class ChatScreen extends ConsumerStatefulWidget {
  final String chatId;
  final User? peer;

  /// Opens the chat at this message, lit up, e.g. a starred one.
  final String? openAt;

  const ChatScreen({super.key, required this.chatId, this.peer, this.openAt});

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  late final ChatRepository _repository = ref.read(chatRepositoryProvider);

  /// "typing…" for the others while the user types here.
  late final TypingSender _typing;

  /// The message being replied to, or edited.
  Message? _replyTo;
  Message? _editing;

  /// Seen as a group: if it leaves the chat list, the user was removed.
  bool _wasGroup = false;

  /// Seen as the ChatWBee chat, which can leave the list too: deleted on
  /// another device.
  bool _wasOfficial = false;

  /// The user blocked the other person: there's no text box to write in.
  bool _blocked = false;

  final _scroll = ScrollController();

  /// Up among older messages: there's a button to go back to the newest.
  final _farUp = ValueNotifier(false);
  final _inputFocus = FocusNode();

  /// Each message on screen, to scroll to the one a reply quotes.
  final _keys = <String, GlobalKey>{};

  /// A message shown in an album: the album's first message, whose key
  /// the album has.
  var _albumOf = <String, String>{};

  /// Lit up for a moment after jumping to it.
  String? _highlighted;
  Timer? _unhighlight;

  /// WhatsApp's "N unread messages" bar: above this message, with how many
  /// were unread when the chat was opened. It stays until it's closed.
  String? _firstUnread;
  int _unread = 0;

  /// Most older pages loaded to find [_firstUnread].
  static const _unreadPages = 10;

  /// WhatsApp's "@" button in a group: the messages naming the user that
  /// came unread and haven't been on screen yet, oldest first. Each tap
  /// goes to the next one.
  var _mentions = <String>[];

  /// Every message [_mentions] has had, so one already seen doesn't come
  /// back when messages load again.
  final _mentionsHad = <String>{};

  /// The unread messages' mentions are known: new ones join as they come.
  bool _mentionsFound = false;
  bool _mentionCheckDue = false;

  /// Scrolling by itself, e.g. to a pinned message: what goes by on the
  /// way hasn't been seen.
  int _travelling = 0;

  /// Where the messages are, to tell which ones are on screen.
  final _messagesArea = GlobalKey();

  /// Most older pages loaded to find a message to go to, e.g. a pinned one.
  static const _findPages = 40;

  /// Which pinned message the bar above the chat shows: the newest pinned
  /// is the first.
  int _pinnedAt = 0;

  /// The messages ticked while choosing some to delete, as on WhatsApp
  /// (MOBILE_INTEGRATION §7 "Deleting several messages"); null otherwise.
  Set<String>? _selected;

  /// The rows on screen, newest first: each a message, or an album.
  var _rows = <List<Message>>[];

  /// Space either side of the messages.
  static const _edge = 14.0;

  /// The message box, or what's there instead of it.
  final _bottom = GlobalKey();

  /// "Search" in the chat, as on WhatsApp: what's typed, the result shown
  /// (one of [searchMessages], newest first), and whether older messages
  /// are being loaded to find more.
  bool _searching = false;
  final _searchText = TextEditingController();
  String _query = '';
  String? _match;
  bool _searched = false;
  bool _searchingOlder = false;
  Timer? _searchDelay;

  /// Bumped when the search changes, so a slow one gives up.
  int _searchRun = 0;

  ConversationNotifier get _conversation =>
      ref.read(conversationProvider(widget.chatId).notifier);

  MessageMarksNotifier get _marks =>
      ref.read(messageMarksProvider(widget.chatId).notifier);

  @override
  void initState() {
    super.initState();
    _typing = ref.read(typingSenderProvider);
    // Its messages are read here now.
    unawaited(ref.read(messageNotificationsProvider).cancel(widget.chatId));
    var lookedForUnread = false;
    ref.listenManual(conversationProvider(widget.chatId), (_, next) {
      if (lookedForUnread || !next.hasValue) return;
      lookedForUnread = true;
      final openAt = widget.openAt;
      unawaited(
        (openAt == null ? _showUnread() : _goTo(openAt)).whenComplete(
          _findMentions,
        ),
      );
    }, fireImmediately: true);
    ref.listenManual(conversationProvider(widget.chatId), (previous, next) {
      if (_mentionsFound) _mentionsCame(previous?.value, next.value);
    });
    // The pinned messages that aren't loaded, for the bar above the chat.
    ref.listenManual(messageMarksProvider(widget.chatId), (_, next) {
      final pinned = next.value?.pinned ?? const [];
      if (pinned.isNotEmpty) _conversation.lookUp(pinned);
    }, fireImmediately: true);
    // Couldn't be opened without a connection: it is once there's one.
    ref.listenManual(connectionProvider.select((c) => c.comebacks), (_, _) {
      final chat = conversationProvider(widget.chatId);
      if (ref.read(chat).hasError) ref.invalidate(chat);
    });
  }

  /// Opens the chat at its unread messages, under a bar saying how many,
  /// as WhatsApp does. Few enough to fit, it stays at the newest.
  Future<void> _showUnread() async {
    final unread = _conversation.unreadAtOpen;
    List<Message> messages() =>
        ref.read(conversationProvider(widget.chatId)).value?.messages ??
        const [];
    var found = firstUnread(messages(), unread);
    for (var i = 0; i < _unreadPages && found != null && !found.complete; i++) {
      if (!(ref.read(conversationProvider(widget.chatId)).value?.hasMore ??
          false)) {
        break;
      }
      await _conversation.loadOlder();
      if (!mounted) return;
      found = firstUnread(messages(), unread);
    }
    if (found == null || !mounted) return;
    setState(() {
      _firstUnread = found!.id;
      _unread = unread;
    });
    await WidgetsBinding.instance.endOfFrame;
    // Not if the user has scrolled meanwhile.
    if (!mounted || !_scroll.hasClients || _scroll.position.pixels > 0) return;
    await _scrollTo(
      found.id,
      older: true,
      // Its top at the top of the screen (the list is upside down).
      alignment: 1,
      duration: Duration.zero,
    );
  }

  String? get _myId => ref.read(authProvider).value?.user.id;

  /// The unread messages naming the user, for the "@" button, once the
  /// chat has opened at them: those on screen there are seen already.
  void _findMentions() {
    if (!mounted || _mentionsFound) return;
    _mentionsFound = true;
    final messages =
        ref.read(conversationProvider(widget.chatId)).value?.messages ??
        const [];
    final found = unreadMentions(messages, _conversation.unreadAtOpen, _myId);
    if (found.isEmpty) return;
    _mentionsHad.addAll(found);
    setState(() => _mentions = found);
    _checkMentionsSoon();
  }

  /// Messages naming the user that came while the chat is open join the
  /// "@" button, unless they're on screen; one deleted, or no longer
  /// naming the user after an edit, leaves it.
  void _mentionsCame(ConversationState? before, ConversationState? now) {
    if (before == null || now == null || !mounted) return;
    final myId = _myId;
    final had = {for (final m in before.messages) m.id};
    // Not older pages loading: those were read before.
    final oldest = before.messages.firstOrNull?.time;
    final added = [
      for (final m in now.messages)
        if (!had.contains(m.id) &&
            !_mentionsHad.contains(m.id) &&
            (oldest == null || !m.time.isBefore(oldest)) &&
            namesUser(m, myId))
          m.id,
    ];
    final byId = {for (final m in now.messages) m.id: m};
    // One not loaded now stays: it can be gone to still.
    final kept = [
      for (final id in _mentions)
        if (byId[id] == null || namesUser(byId[id]!, myId)) id,
    ];
    if (added.isEmpty && kept.length == _mentions.length) return;
    _mentionsHad.addAll(added);
    setState(() => _mentions = [...kept, ...added]);
    _checkMentionsSoon();
  }

  /// After the next frame, takes the mentions on screen off the "@"
  /// button: they've been seen.
  void _checkMentionsSoon() {
    if (_mentions.isEmpty || _mentionCheckDue) return;
    _mentionCheckDue = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _mentionCheckDue = false;
        _dropSeenMentions();
      })
      ..ensureVisualUpdate();
  }

  void _dropSeenMentions() {
    if (!mounted || _mentions.isEmpty || _travelling > 0) return;
    // Not under another screen, e.g. the group's info.
    if (!(ModalRoute.isCurrentOf(context) ?? true)) return;
    final area = _messagesArea.currentContext?.findRenderObject();
    if (area is! RenderBox || !area.attached || !area.hasSize) return;
    final screen = area.localToGlobal(Offset.zero) & area.size;
    final seen = {
      for (final id in _mentions)
        if (_isOnScreen(id, screen)) id,
    };
    if (seen.isEmpty) return;
    setState(
      () => _mentions = [
        for (final id in _mentions)
          if (!seen.contains(id)) id,
      ],
    );
  }

  /// At least 40 points of [messageId], or all of a shorter one, are
  /// within [screen].
  bool _isOnScreen(String messageId, Rect screen) {
    final box = _keys[_albumOf[messageId] ?? messageId]?.currentContext
        ?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return false;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    final shown = rect.intersect(screen);
    return shown.height > 0 && shown.height >= math.min(rect.height, 40) - 1;
  }

  /// The "@" button: to the oldest mention not seen yet, lit up.
  Future<void> _toNextMention() async {
    if (_mentions.isEmpty) return;
    final id = _mentions.first;
    setState(() => _mentions = _mentions.sublist(1));
    final loaded =
        ref
            .read(conversationProvider(widget.chatId))
            .value
            ?.messages
            .any((m) => m.id == id) ??
        false;
    if (!loaded) return _goTo(id);
    if (await _scrollTo(id, older: _isAboveShown(id))) {
      _highlight(id);
    } else {
      _tell("This message couldn't be found in the chat.");
    }
  }

  /// Whether [messageId] is further up (older) than the messages built
  /// now, so scrolling to it goes up rather than down.
  bool _isAboveShown(String messageId) {
    int? target, shown;
    for (
      var i = 0;
      i < _rows.length && (target == null || shown == null);
      i++
    ) {
      final row = _rows[i];
      if (target == null && row.any((m) => m.id == messageId)) target = i;
      if (shown == null && (_keys[row.first.id]?.currentContext != null)) {
        shown = i;
      }
    }
    return target == null || shown == null || target >= shown;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Back from another screen: what's on screen now has been seen.
    if (ModalRoute.isCurrentOf(context) ?? true) _checkMentionsSoon();
  }

  @override
  void dispose() {
    unawaited(_typing.stop());
    _unhighlight?.cancel();
    _searchDelay?.cancel();
    _searchText.dispose();
    _scroll.dispose();
    _farUp.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  Message? _takeReply() {
    final reply = _replyTo;
    if (reply != null) setState(() => _replyTo = null);
    return reply;
  }

  Future<void> _send(
    String text,
    List<Mention> mentions,
    MessageLink? link,
    bool viewOnce,
  ) async {
    unawaited(_typing.stop());
    final editing = _editing;
    if (editing != null) {
      setState(() => _editing = null);
      if (text == editing.text) return;
      return _run(() => _conversation.edit(editing, text, mentions: mentions));
    }
    await _run(
      () => _conversation.send(
        text,
        replyTo: _takeReply(),
        mentions: mentions,
        link: link,
        viewOnce: viewOnce,
      ),
    );
  }

  /// Deletes the chat or exits the group, as [ask]ed, then goes back to
  /// the chat list.
  Future<void> _leaveChat(
    Future<bool> Function(BuildContext, WidgetRef, Chat) ask,
    Chat chat,
  ) async {
    if (await ask(context, ref, chat) && mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  /// The chat's photos, full screen, at [photo]: as on WhatsApp.
  void _openPhotos(
    List<Message> messages,
    Message photo,
    String Function(Message) senderOf,
  ) {
    final photos = PhotoGalleryScreen.photosIn(messages);
    final at = photos.indexWhere((m) => m.id == photo.id);
    if (at < 0) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PhotoGalleryScreen(
          photos: photos,
          initial: at,
          senderOf: senderOf,
          chatId: widget.chatId,
          onShowInChat: _showInChat,
        ),
      ),
    );
  }

  /// Someone's view once message, full screen, this one time
  /// (MOBILE_INTEGRATION §8 "View once").
  Future<void> _openViewOnce(Message message, String sender) async {
    // Shown even if the chat closes meanwhile: it can't be opened again.
    final navigator = Navigator.of(context);
    final ViewOnceContent content;
    try {
      content = await _conversation.openViewOnce(message);
    } catch (e) {
      return _showError(
        e is ViewOnceException || e is ApiException
            ? e
            : "Couldn't open it. Check your connection and try again.",
      );
    }
    if (!navigator.mounted) return;
    await navigator.push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => ViewOnceViewer(
          message: message,
          content: content,
          senderName: sender,
        ),
      ),
    );
  }

  /// Picks chats and forwards [messages] to them: one, or an album.
  Future<void> _forward(List<Message> messages) async {
    final failed = await Navigator.of(context).push<List<String>>(
      MaterialPageRoute(
        builder: (_) =>
            ForwardScreen(fromChatId: widget.chatId, messages: messages),
      ),
    );
    if (failed == null) return;
    _tell(
      failed.isEmpty ? 'Forwarded' : "Couldn't forward to ${failed.join(', ')}",
    );
  }

  /// WhatsApp's quick forward button, beside photos, videos and documents
  /// that can be forwarded: all of them, for an album.
  static bool _canForwardFast(List<Message> messages) => messages.every(
    (m) =>
        (m.attachment?.kind == AttachmentKind.image ||
            m.attachment?.kind == AttachmentKind.video ||
            m.attachment?.kind == AttachmentKind.file) &&
        actionsFor(m).contains(MessageAction.forward),
  );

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
      // With an action (Undo), Flutter keeps it up until tapped unless told.
      ..showSnackBar(
        SnackBar(content: Text(text), action: action, persist: false),
      );
  }

  // ───────────────────────── Message actions ─────────────────────────

  Future<void> _onLongPress(Message message, String? myId, Rect anchor) async {
    final mine = message.reactions
        .where((r) => r.userId == myId)
        .map((r) => r.emoji)
        .firstOrNull;
    final chat = ref.read(conversationProvider(widget.chatId)).value;
    final marks =
        ref.read(messageMarksProvider(widget.chatId)).value ??
        const MessageMarks();
    final choice = await showMessageActions(
      context,
      message,
      myReaction: mine,
      anchor: anchor,
      starred: marks.isStarred(message.id),
      pinned: marks.isPinned(message.id),
      disabled: {
        if (chat != null && chat.tooLateToDelete(message))
          MessageAction.deleteForEveryone:
              'Only within ${formatMinutes(chat.deleteForEveryoneMinutes)}',
      },
    );
    if (choice == null || !mounted) return;
    final emoji = choice.emoji;
    if (emoji != null) return _run(() => _conversation.react(message, emoji));

    switch (choice.action!) {
      case MessageAction.reply:
        _reply(message);
      case MessageAction.copy:
        await Clipboard.setData(ClipboardData(text: message.shownText));
        _tell('Copied');
      case MessageAction.forward:
        await _forward([message]);
      case MessageAction.share:
        await shareMessages(context, ref, [message]);
      case MessageAction.star || MessageAction.unstar:
        await _run(
          () => _marks.star(message.id, choice.action == MessageAction.star),
        );
      case MessageAction.pin:
        // The bar shows it: the newest pinned comes first.
        setState(() => _pinnedAt = 0);
        await _run(() => _marks.pin(message.id, true));
      case MessageAction.unpin:
        await _run(() => _marks.pin(message.id, false));
      case MessageAction.edit:
        if (_blocked) return _tell('Unblock this person to edit messages.');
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
        _startSelecting(message);
      case MessageAction.retry:
        await _retry(message);
      case MessageAction.discard:
        _conversation.discard(message);
    }
  }

  // ───────────────────── Deleting several messages ─────────────────────

  /// What in [row] can be deleted for the user.
  static List<Message> _deletable(List<Message> row) => [
    for (final m in row)
      if (actionsFor(m).contains(MessageAction.deleteForMe)) m,
  ];

  /// "Delete" in a message's menu: choose it, with all of its album, and
  /// then more.
  void _startSelecting(Message message) {
    final row = _rows.firstWhere(
      (r) => r.any((m) => m.id == message.id),
      orElse: () => [message],
    );
    _inputFocus.unfocus();
    setState(() => _selected = {for (final m in _deletable(row)) m.id});
  }

  /// Ticks [row], or unticks it if it's ticked.
  void _toggle(List<Message> row) {
    final ids = [for (final m in _deletable(row)) m.id];
    setState(() {
      final selected = _selected ??= {};
      if (ids.every(selected.contains)) {
        selected.removeAll(ids);
      } else {
        selected.addAll(ids);
      }
    });
  }

  void _stopSelecting() => setState(() => _selected = null);

  /// The ticked messages still in the chat, oldest first.
  List<Message> _chosen(ConversationState? state) {
    final selected = _selected;
    if (selected == null || state == null) return const [];
    return [
      for (final m in state.shown)
        if (selected.contains(m.id)) m,
    ];
  }

  /// Shares [chosen] with another app, all at once, and stops choosing,
  /// as WhatsApp does.
  Future<void> _shareChosen(List<Message> chosen) async {
    _stopSelecting();
    await shareMessages(context, ref, chosen);
  }

  /// Deletes [chosen] for the user, a call each. They go at once; any that
  /// couldn't be deleted come back ticked.
  Future<void> _deleteChosen(List<Message> chosen) async {
    final count = chosen.length;
    if (count == 0) return;
    final one = count == 1;
    if (!await _confirm(
          one ? 'Delete 1 message?' : 'Delete $count messages?',
          one
              ? 'Deleted only for you, on all your devices. Others can still '
                    'see it.'
              : 'Deleted only for you, on all your devices. Others can still '
                    'see them.',
        ) ||
        !mounted) {
      return;
    }
    setState(() => _selected = null);
    final failed = await _conversation.deleteForMe(chosen);
    if (!mounted || failed.isEmpty) return;
    setState(() => _selected = {...?_selected, for (final m in failed) m.id});
    // Above the bar, so Delete can be tapped again.
    final bar = _bottom.currentContext?.size?.height ?? 0;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            failed.length == 1
                ? "1 message couldn't be deleted. Try again."
                : "${failed.length} messages couldn't be deleted. Try again.",
          ),
          behavior: SnackBarBehavior.floating,
          margin: EdgeInsets.fromLTRB(12, 0, 12, bar + 8),
          persist: false,
        ),
      );
  }

  /// Swiped or picked "Reply": quote it above the text box and type.
  void _reply(Message message) {
    if (_blocked) return _tell('Unblock this person to reply.');
    setState(() {
      _replyTo = message;
      _editing = null;
    });
    _inputFocus.requestFocus();
  }

  /// Who reacted with what; tapping your own reaction takes it back.
  Future<void> _showReactions(
    Message message,
    String? myId,
    String Function(String?) nameOf,
  ) async {
    final remove = await showReactions(
      context,
      reactions: message.reactions,
      nameOf: nameOf,
      myId: myId,
    );
    if (remove != null && mounted) {
      await _run(() => _conversation.react(message, remove));
    }
  }

  bool _openingStatus = false;

  Future<void> _openStatus(StatusReply reply) async {
    if (_openingStatus) return;
    _openingStatus = true;
    try {
      await watchRepliedStatus(context, ref, reply);
    } finally {
      _openingStatus = false;
    }
  }

  GlobalKey _keyFor(String messageId) =>
      _keys.putIfAbsent(messageId, GlobalKey.new);

  /// Scrolls to the message a reply quotes and lights it up, as on
  /// WhatsApp. The list only builds what's near the screen, so it scrolls
  /// a screen at a time until the message is built.
  Future<void> _jumpTo(
    String messageId, {
    String notFound = "The original message isn't loaded.",
  }) async {
    final loaded = ref.read(conversationProvider(widget.chatId)).value;
    if (loaded == null ||
        !loaded.messages.any((m) => m.id == messageId) ||
        !await _scrollTo(messageId, older: true)) {
      _tell(notFound);
      return;
    }
    _highlight(messageId);
  }

  /// Goes to a message wherever it is in the chat, e.g. a pinned or
  /// starred one: older messages load until it's there.
  Future<void> _goTo(String messageId) async {
    for (var i = 0; i < _findPages && mounted; i++) {
      final before = ref.read(conversationProvider(widget.chatId)).value;
      if (before == null ||
          !before.hasMore ||
          before.messages.any((m) => m.id == messageId)) {
        break;
      }
      await _conversation.loadOlder();
      final after = ref.read(conversationProvider(widget.chatId)).value;
      // It failed: no further.
      if (after == null || after.nextCursor == before.nextCursor) break;
    }
    if (!mounted) return;
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    await _jumpTo(
      messageId,
      notFound: "This message couldn't be found in the chat.",
    );
  }

  /// The pinned messages that can be shown, the newest pinned first:
  /// those that are loaded or have been looked up, and aren't deleted.
  List<Message> _pinned(ConversationState? state, MessageMarks marks) {
    if (state == null) return const [];
    final found = [for (final id in marks.pinned.reversed) ?state.find(id)];
    return [
      for (final message in found)
        if (message.kind != MessageKind.deleted &&
            message.kind != MessageKind.callKey)
          message,
    ];
  }

  /// Tapped the pinned bar: to the message it shows, and the bar on to
  /// the next.
  void _openPinned(List<Message> pinned) {
    final at = _pinnedAt % pinned.length;
    setState(() => _pinnedAt = (at + 1) % pinned.length);
    unawaited(_goTo(pinned[at].id));
  }

  Future<void> _pinnedMenu(List<Message> pinned) async {
    final message = pinned[_pinnedAt % pinned.length];
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.chat_outlined),
              title: const Text('Go to message'),
              onTap: () => Navigator.of(context).pop('open'),
            ),
            ListTile(
              leading: const Icon(Icons.push_pin_outlined),
              title: const Text('Unpin'),
              onTap: () => Navigator.of(context).pop('unpin'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (choice == 'open') unawaited(_goTo(message.id));
    if (choice == 'unpin') await _run(() => _marks.pin(message.id, false));
  }

  /// Brings a loaded message to the middle of the screen, or where
  /// [alignment] says. The list only builds what's near the screen, so it
  /// goes a screen at a time toward [older] messages (or newer), then the
  /// other way, until it's built.
  Future<bool> _scrollTo(
    String messageId, {
    required bool older,
    double alignment = 0.5,
    Duration duration = const Duration(milliseconds: 300),
  }) => _travel(() async {
    var towardOlder = older;
    var turned = false;
    for (var i = 0; i < 120 && mounted; i++) {
      final target = _keys[_albumOf[messageId] ?? messageId]?.currentContext;
      if (target != null && target.mounted) {
        await Scrollable.ensureVisible(
          target,
          alignment: alignment,
          duration: duration,
          curve: Curves.easeOut,
        );
        return true;
      }
      if (!_scroll.hasClients) return false;
      final position = _scroll.position;
      final atEnd = towardOlder
          ? position.pixels >= position.maxScrollExtent
          : position.pixels <= position.minScrollExtent;
      if (atEnd) {
        if (turned) break;
        turned = true;
        towardOlder = !towardOlder;
        continue;
      }
      final step = position.viewportDimension * 0.8;
      _scroll.jumpTo(
        (position.pixels + (towardOlder ? step : -step)).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
      await WidgetsBinding.instance.endOfFrame;
    }
    return false;
  });

  /// Scrolls with [move]: the mentions it goes by aren't seen, only those
  /// on screen where it stops.
  Future<T> _travel<T>(Future<T> Function() move) async {
    _travelling++;
    try {
      return await move();
    } finally {
      _travelling--;
      if (mounted) _checkMentionsSoon();
    }
  }

  /// Scrolls down to the newest message, taking a little longer from
  /// further up.
  Future<void> _toNewest() async {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final screens = position.extentBefore / position.viewportDimension;
    await _travel(
      () => _scroll.animateTo(
        position.minScrollExtent,
        duration: Duration(
          milliseconds: (250 + 60 * screens).clamp(250, 800).round(),
        ),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  /// "Show in chat", from its media or a photo: back to this chat, at the
  /// message, lit up.
  void _showInChat(String messageId) {
    final route = ModalRoute.of(context);
    Navigator.of(context).popUntil((other) => other == route);
    unawaited(_goTo(messageId));
  }

  /// Their contact info, as on WhatsApp; its "Search" searches this chat.
  Future<void> _openContactInfo(User user) async {
    _inputFocus.unfocus();
    final result = await Navigator.of(context).push<ContactInfoResult>(
      MaterialPageRoute(
        builder: (_) => ContactInfoScreen(
          chatId: widget.chatId,
          user: user,
          onShowInChat: _showInChat,
        ),
      ),
    );
    if (result == ContactInfoResult.search && mounted) _openSearch();
  }

  void _openSearch() {
    _inputFocus.unfocus();
    setState(() => _searching = true);
  }

  void _closeSearch() {
    _searchDelay?.cancel();
    _searchRun++;
    _searchText.clear();
    setState(() {
      _searching = false;
      _query = '';
      _match = null;
      _searched = false;
      _searchingOlder = false;
    });
  }

  List<String> get _matches {
    final state = ref.read(conversationProvider(widget.chatId)).value;
    return state == null ? const [] : searchMessages(state.messages, _query);
  }

  /// Marks what's typed in the messages on screen, then goes to the newest
  /// message with it once the user pauses.
  void _onQuery(String text) {
    _searchDelay?.cancel();
    _searchRun++;
    setState(() {
      _query = text.trim();
      _match = null;
      _searched = false;
      _searchingOlder = false;
    });
    if (_query.isEmpty) return;
    _searchDelay = Timer(
      const Duration(milliseconds: 400),
      () => _step(older: true),
    );
  }

  /// The next result toward [older] messages, or newer ones. Past the
  /// oldest message loaded, older pages load until one turns up.
  Future<void> _step({required bool older}) async {
    _searchDelay?.cancel();
    final run = ++_searchRun;
    var matches = _matches;
    final current = _match == null ? -1 : matches.indexOf(_match!);
    final next = older ? current + 1 : current - 1;
    if (next < 0) return;
    if (next >= matches.length) {
      await _loadOlderMatch(run, matches.length);
      if (run != _searchRun || !mounted) return;
      matches = _matches;
    }
    if (next >= matches.length) {
      setState(() => _searched = true);
      return;
    }
    setState(() {
      _match = matches[next];
      _searched = true;
    });
    await _scrollTo(matches[next], older: older);
  }

  /// Loads older messages until there are more than [had] results, or
  /// there's nothing older. A few pages at a time, so a long chat doesn't
  /// load in one go: searching again goes on from there.
  Future<void> _loadOlderMatch(int run, int had) async {
    setState(() => _searchingOlder = true);
    try {
      var pages = 0;
      for (var waits = 0; pages < 20 && waits < 200; waits++) {
        if (run != _searchRun || !mounted) return;
        final before = ref.read(conversationProvider(widget.chatId)).value;
        if (before == null || !before.hasMore) return;
        if (before.loadingOlder) {
          // Already loading, e.g. from scrolling up.
          await Future<void>.delayed(const Duration(milliseconds: 100));
          continue;
        }
        pages++;
        await _conversation.loadOlder();
        final after = ref.read(conversationProvider(widget.chatId)).value;
        if (after == null) return;
        if (searchMessages(after.messages, _query).length > had) return;
        // It failed: try again later.
        if (after.hasMore && after.nextCursor == before.nextCursor) return;
      }
    } finally {
      if (mounted && run == _searchRun) {
        setState(() => _searchingOlder = false);
      }
    }
  }

  void _highlight(String messageId) {
    if (!mounted) return;
    setState(() => _highlighted = messageId);
    _unhighlight?.cancel();
    _unhighlight = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _highlighted = null);
    });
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
    final from = await showAttachSheet(context);
    if (from == null || !mounted) return;
    switch (from) {
      case AttachFrom.camera || AttachFrom.gallery:
        return _attachMedia(from);
      case AttachFrom.document || AttachFrom.audio:
        return _attachFile(audio: from == AttachFrom.audio);
    }
  }

  /// A document or a song, shown before it's sent.
  Future<void> _attachFile({required bool audio}) async {
    try {
      // Pickers take the app to the background: don't lock meanwhile.
      final picked = await ref
          .read(authProvider.notifier)
          .keepUnlockedWhile(() => _pickFile(audio: audio));
      if (picked == null || !mounted) return;
      final bytes = await picked.read();
      if (!mounted) return;
      final caption = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => AttachmentPreviewScreen(
            bytes: bytes,
            fileName: picked.name,
            kind: picked.kind,
            path: picked.path,
            pages: picked.pages,
            // Only PDFs that could be read have pages.
            firstPage: picked.pages == null
                ? null
                : PdfPreviews.firstPage(bytes),
          ),
        ),
      );
      if (caption == null || !mounted) return;
      final messageId = newUuid();
      final path = await ref
          .read(attachmentRepositoryProvider)
          .keep(messageId, picked.name, bytes);
      await _conversation.sendAttachment(
        messageId: messageId,
        attachment: _attachmentOf(picked, path),
        caption: caption.trim(),
        replyTo: _takeReply(),
      );
    } catch (e) {
      _showError(e);
    }
  }

  /// The most photos and videos sent at once, as WhatsApp allows.
  static const _maxMedia = 30;

  /// Photos and videos, many at once as on WhatsApp: picked with the
  /// phone's photo picker (or taken with the camera), then shown to
  /// caption, take out or add to, and sent one message each.
  Future<void> _attachMedia(AttachFrom from) async {
    try {
      final picked = from == AttachFrom.camera
          ? [?await _takePhoto()]
          : await _pickMedia(_maxMedia);
      if (picked.isEmpty || !mounted) return;
      final chosen = await Navigator.of(context).push<List<MediaToSend>>(
        MaterialPageRoute(
          builder: (_) => MediaPreviewScreen(
            items: picked,
            maxItems: _maxMedia,
            addMore: _pickMedia,
            canViewOnce: true,
          ),
        ),
      );
      if (chosen == null || chosen.isEmpty || !mounted) return;
      final files = ref.read(attachmentRepositoryProvider);
      final outgoing = <OutgoingAttachment>[];
      for (final (:media, :caption, viewOnce: _) in chosen) {
        final messageId = newUuid();
        final path = await files.keep(
          messageId,
          media.name,
          await media.read(),
        );
        outgoing.add((
          messageId: messageId,
          attachment: _attachmentOf(media, path),
          caption: caption.trim(),
        ));
      }
      if (!mounted) return;
      await _conversation.sendAttachments(
        outgoing,
        replyTo: _takeReply(),
        // Only ever one: see MediaPreviewScreen.canViewOnce.
        viewOnce: chosen.length == 1 && chosen.single.viewOnce,
      );
    } catch (e) {
      _showError(e);
    }
  }

  static MessageAttachment _attachmentOf(
    PickedAttachment picked,
    String path,
  ) => MessageAttachment(
    kind: picked.kind,
    fileName: picked.name,
    mime: mimeTypeOf(picked.name),
    size: picked.size,
    width: picked.width,
    height: picked.height,
    durationSeconds: picked.seconds,
    thumbnail: picked.thumbnail == null
        ? null
        : base64Encode(picked.thumbnail!),
    pages: picked.pages,
    localPath: path,
  );

  static const _tooBig = ApiException('Files can be up to 25 MB.');

  Future<PickedAttachment?> _takePhoto() async {
    // The camera takes the app to the background: don't lock meanwhile.
    final file = await ref
        .read(authProvider.notifier)
        .keepUnlockedWhile(
          () => ImagePicker().pickImage(
            source: ImageSource.camera,
            imageQuality: 85,
            maxWidth: 2560,
            maxHeight: 2560,
          ),
        );
    return file == null ? null : _image(file);
  }

  /// Up to [room] photos and videos from the phone's photo picker. Any
  /// over 25 MB are left out, and the user is told.
  Future<List<PickedAttachment>> _pickMedia(int room) async {
    final files = await ref
        .read(authProvider.notifier)
        .keepUnlockedWhile(
          () => ImagePicker().pickMultipleMedia(
            imageQuality: 85,
            maxWidth: 2560,
            maxHeight: 2560,
            limit: room,
          ),
        );
    final picked = <PickedAttachment>[];
    var tooBig = 0;
    for (final file in files.take(room)) {
      final mime = file.mimeType ?? mimeTypeOf(file.name);
      try {
        picked.add(
          attachmentKindOf(mime) == AttachmentKind.video
              ? await _video(file)
              : await _image(file),
        );
      } on ApiException {
        tooBig++;
      }
    }
    if (tooBig > 0) {
      _tell(
        picked.isEmpty
            ? _tooBig.message
            : '${_tooBig.message} $tooBig '
                  '${tooBig == 1 ? "wasn't" : "weren't"} added.',
      );
    }
    return picked;
  }

  Future<PickedAttachment?> _pickFile({required bool audio}) async {
    final file = await FilePicker.pickFile(
      type: audio ? FileType.audio : FileType.any,
    );
    if (file == null) return null;
    if ((await file.length() ?? 0) > AttachmentRepository.maxBytes) {
      throw _tooBig;
    }
    final bytes = await file.readAsBytes();
    if (bytes.length > AttachmentRepository.maxBytes) throw _tooBig;
    // As on WhatsApp: a PDF's bubble shows its first page.
    final pdf = !audio && PdfPreviews.isPdf(file.name)
        ? await PdfPreviews.of(bytes)
        : null;
    return PickedAttachment(
      name: file.name,
      kind: audio ? AttachmentKind.audio : AttachmentKind.file,
      size: bytes.length,
      bytes: bytes,
      thumbnail: pdf?.thumbnail,
      pages: pdf?.pages,
    );
  }

  Future<PickedAttachment> _image(XFile file) async {
    final bytes = await file.readAsBytes();
    if (bytes.length > AttachmentRepository.maxBytes) throw _tooBig;
    final (width, height) = await imageSizeOf(bytes);
    return PickedAttachment(
      name: file.name,
      kind: AttachmentKind.image,
      size: bytes.length,
      bytes: bytes,
      width: width,
      height: height,
    );
  }

  /// A video stays where the picker put it until it's sent.
  Future<PickedAttachment> _video(XFile file) async {
    final size = await file.length();
    if (size > AttachmentRepository.maxBytes) throw _tooBig;
    final video = await VideoFrames.details(file.path);
    return PickedAttachment(
      name: file.name,
      kind: AttachmentKind.video,
      size: size,
      path: file.path,
      width: video.width,
      height: video.height,
      thumbnail: video.thumbnail,
      seconds: video.seconds,
    );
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
          waveform: note.levels.isEmpty
              ? null
              : resampleWaveform([
                  for (final level in note.levels) (level * 100).round(),
                ], bars: 48),
        ),
        replyTo: _takeReply(),
        viewOnce: note.viewOnce,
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
    final marks =
        ref.watch(messageMarksProvider(widget.chatId)).value ??
        const MessageMarks();
    final wallpaper = ref.watch(chatWallpaperProvider);
    final chatColor = ref.watch(chatColorProvider);
    final messageFontSize = ref.watch(messageFontSizeProvider);
    final myId = ref.watch(authProvider.select((a) => a.value?.user.id));
    final me = ref.watch(authProvider.select((a) => a.value?.user));
    // The ChatWBee chat comes as a group, and shows as a one-to-one chat
    // that only ChatWBee writes in (MOBILE_INTEGRATION §7).
    final official = _wasOfficial = chat?.isSystem ?? _wasOfficial;
    final isGroup = !official && (chat?.isGroup ?? _wasGroup);
    if (isGroup) _wasGroup = true;
    // Locked, there are no chats at all: this screen is on its way out.
    final open = ref.watch(
      authProvider.select((a) => a.value?.canUseApp ?? false),
    );
    final removed = _wasGroup && chat == null && open;
    // Opened from a notification before the chat list has it: maybe the
    // ChatWBee chat, so nothing to write or call with yet.
    final unknown = user == null && !removed && !official;
    final header = user ?? User(id: widget.chatId, name: 'Chat');
    // A chat that isn't on the list (no messages yet) doesn't say itself.
    final blocked = _blocked =
        !isGroup &&
        !official &&
        user != null &&
        (chat?.isBlocked ??
            ref
                .watch(blockedUsersProvider)
                .value
                ?.any((u) => u.id == user.id) ??
            false);

    String nameOf(String? userId) {
      if (userId == null) return '';
      if (userId == myId) return 'You';
      for (final member in chat?.members ?? const <ChatMember>[]) {
        if (member.user.id == userId) return member.user.name;
      }
      if (!isGroup && header.id == userId) return header.name;
      return userId;
    }

    /// Who wrote [message]: in a 1:1 chat, anything not the user's is the
    /// other person's, even without a sender.
    String senderName(Message message) => message.isMe
        ? 'You'
        : nameOf(message.senderId ?? (isGroup ? null : header.id));

    /// Who sent [message], for a voice note's photo.
    User? authorOf(Message message) {
      if (message.isMe) return me;
      if (!isGroup) return header;
      for (final member in chat?.members ?? const <ChatMember>[]) {
        if (member.user.id == message.senderId) return member.user;
      }
      final id = message.senderId;
      return id == null ? null : User(id: id, name: message.senderName ?? id);
    }

    // Who's typing, live from Firestore (MOBILE_INTEGRATION §13).
    final typists = ref.watch(typingProvider(widget.chatId)).value ?? const [];
    final typing = typists.isNotEmpty || (chat?.isTyping ?? false);
    // 1:1: "online" or "last seen …", checked while the chat is open.
    final presence = isGroup || official || user == null || blocked
        ? null
        : presenceLabel(ref, header);
    final online = presence == 'online';
    final onlineOn = online && !typing
        ? onlineOnNow(ref, header)
        : const <OnlineOn>[];
    final subtitle = official
        ? 'Messages from the ChatWBee team'
        : blocked
        ? 'Blocked'
        : typing
        ? typingLabel(typists, isGroup: isGroup)
        : isGroup
        ? _memberNames(chat, nameOf)
        : presence ?? (unknown ? '' : 'End-to-end encrypted');
    final subtitleStyle = TextStyle(
      fontSize: 12,
      color: !blocked && (online || typing)
          ? AppColors.accent
          : context.subtext,
    );

    final loaded = conversation.value;
    final chosen = _chosen(loaded);
    final matches = _searching && loaded != null
        ? searchMessages(loaded.messages, _query)
        : const <String>[];

    final scaffold = Scaffold(
      appBar: _searching
          ? _searchBar(matches, hasOlder: loaded?.hasMore ?? false)
          : AppBar(
              backgroundColor: context.surface,
              titleSpacing: 0,
              title: InkWell(
                onTap: isGroup && !removed
                    ? () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => GroupInfoScreen(
                            groupId: widget.chatId,
                            onShowInChat: _showInChat,
                          ),
                        ),
                      )
                    : !isGroup && !official && user != null
                    ? () => _openContactInfo(user)
                    : null,
                child: Row(
                  children: [
                    Hero(
                      tag: 'avatar-${header.id}',
                      child: isGroup || official || user == null || blocked
                          ? Avatar(
                              user: header,
                              size: 40,
                              showOnline: false,
                              previewOnTap: true,
                              group: isGroup,
                            )
                          : PresenceAvatar(
                              user: header,
                              size: 40,
                              previewOnTap: true,
                            ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  header.name,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(
                                    context,
                                  ).textTheme.titleMedium,
                                ),
                              ),
                              if (chat?.isDisappearing ?? false)
                                const DisappearingIcon(),
                            ],
                          ),
                          Row(
                            children: [
                              Flexible(
                                child: isGroup || official
                                    ? Text(
                                        subtitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: subtitleStyle,
                                      )
                                    : SlidingText(
                                        subtitle,
                                        lead: 'last seen ',
                                        style: subtitleStyle,
                                      ),
                              ),
                              OnlineOnIcons(onlineOn),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                if (!removed &&
                    !official &&
                    !blocked &&
                    !unknown &&
                    // A call's key goes to the others as a message.
                    (chat?.canSend ?? true) &&
                    ref.watch(callingAvailableProvider))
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
                        type.isVideo
                            ? Icons.videocam_outlined
                            : Icons.call_outlined,
                      ),
                    ),
                PopupMenuButton<void Function()>(
                  tooltip: 'More',
                  icon: const Icon(Icons.more_vert_rounded),
                  onSelected: (action) => action(),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: _openSearch,
                      child: const Text('Search'),
                    ),
                    if (chat != null)
                      PopupMenuItem(
                        value: () => toggleMute(context, ref, chat),
                        child: Text(
                          chat.isMuted
                              ? 'Unmute notifications'
                              : 'Mute notifications',
                        ),
                      ),
                    if (!isGroup &&
                        !official &&
                        user != null &&
                        user.id != myId)
                      PopupMenuItem(
                        value: () => blocked
                            ? unblockUser(context, ref, user, inChat: true)
                            : blockAsked(context, ref, user, inChat: true),
                        child: Text(blocked ? 'Unblock' : 'Block'),
                      ),
                    if (chat != null && chat.canDelete)
                      PopupMenuItem(
                        value: () => _leaveChat(deleteChatAsked, chat),
                        child: const Text('Delete chat'),
                      )
                    else if (chat != null && chat.isGroup && !removed)
                      PopupMenuItem(
                        value: () => _leaveChat(exitGroupAsked, chat),
                        child: const Text('Exit group'),
                      ),
                  ],
                ),
              ],
            ),
      body: Theme(
        data: chatThemeData(Theme.of(context), chatColor),
        child: Column(
          children: [
            if (isGroup && !removed)
              _RunningCall(chatId: widget.chatId, group: header),
            const ConnectionNotice(margin: EdgeInsets.fromLTRB(12, 8, 12, 0)),
            if (_pinned(conversation.value, marks) case final pinned
                when pinned.isNotEmpty)
              PinnedBar(
                pinned: pinned,
                index: _pinnedAt % pinned.length,
                senderOf: isGroup ? senderName : null,
                onTap: () => _openPinned(pinned),
                onLongPress: () => _pinnedMenu(pinned),
              ),
            Expanded(
              child: DecoratedBox(
                decoration: wallpaper.decorationFor(
                  Theme.of(context).brightness,
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    const ChatDoodlePattern(),
                    conversation.when(
                      data: (state) => _messages(
                        state,
                        marks: marks,
                        fontSize: messageFontSize,
                        isGroup: isGroup,
                        official: official,
                        myId: myId,
                        people: [
                          if (isGroup)
                            for (final member
                                in chat?.members ?? const <ChatMember>[])
                              member.user
                          else if (!official)
                            header,
                        ],
                        nameOf: nameOf,
                        authorOf: authorOf,
                        senderOf: senderName,
                        typing: typing,
                        typists: typists,
                      ),
                      loading: () =>
                          const Center(child: CircularProgressIndicator()),
                      // No answer: the notice above says so, and it opens by
                      // itself.
                      error: (e, _) => isUnanswered(e)
                          ? const Center(child: CircularProgressIndicator())
                          : Center(
                              child: Padding(
                                padding: const EdgeInsets.all(32),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      e.toString(),
                                      textAlign: TextAlign.center,
                                    ),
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
            // While choosing, the bar is over the message box, which stays
            // (with what's typed) and keeps its size, so the list doesn't move.
            Stack(
              key: _bottom,
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(
                    minWidth: double.infinity,
                    minHeight: _selected == null
                        ? 0
                        : SelectionBar.heightIn(context),
                  ),
                  child: Visibility(
                    visible: _selected == null,
                    maintainState: true,
                    maintainAnimation: true,
                    maintainSize: true,
                    child: removed
                        ? const _Notice("You're no longer in this group.")
                        : official
                        ? const _Notice('Only ChatWBee can send messages here.')
                        : blocked
                        ? BlockedNotice(header)
                        : chat != null && !chat.canSend
                        ? const _Notice('Only admins can send messages.')
                        : unknown
                        ? const SizedBox.shrink()
                        : MessageInput(
                            focusNode: _inputFocus,
                            onSend: _send,
                            onTextChanged: (text) =>
                                _typing.onTextChanged(widget.chatId, text),
                            onAttach: _attach,
                            onVoice: _sendVoice,
                            editingText: _editing?.text,
                            mentionable: [
                              if (isGroup)
                                for (final member
                                    in chat?.members ?? const <ChatMember>[])
                                  if (member.user.id != myId) member,
                            ],
                            banner: _editing != null
                                ? InputBanner(
                                    icon: Icons.edit_outlined,
                                    title: 'Edit message',
                                    text: _editing!.text,
                                    onClose: () =>
                                        setState(() => _editing = null),
                                  )
                                : _replyTo != null
                                ? InputBanner(
                                    icon: Icons.reply_rounded,
                                    title:
                                        'Replying to ${senderName(_replyTo!)}',
                                    text: _replyTo!.preview,
                                    onClose: () =>
                                        setState(() => _replyTo = null),
                                  )
                                : null,
                          ),
                  ),
                ),
                if (_selected != null)
                  Positioned.fill(
                    child: SelectionBar(
                      count: chosen.length,
                      onCancel: _stopSelecting,
                      onDelete: () => _deleteChosen(chosen),
                      onShare: chosen.isNotEmpty && chosen.every(canShare)
                          ? () => _shareChosen(chosen)
                          : null,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
    return PopScope(
      canPop: !_searching && _selected == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        // Back leaves choosing first, without deleting.
        if (_selected != null) {
          _stopSelecting();
        } else {
          _closeSearch();
        }
      },
      child: scaffold,
    );
  }

  /// The app bar while searching the chat: what to find, which result is
  /// shown, and arrows to older and newer ones.
  PreferredSizeWidget _searchBar(
    List<String> matches, {
    required bool hasOlder,
  }) {
    final current = _match == null ? -1 : matches.indexOf(_match!);
    final subtext = TextStyle(color: context.subtext, fontSize: 13);
    return AppBar(
      backgroundColor: context.surface,
      titleSpacing: 0,
      leading: IconButton(
        tooltip: 'Close search',
        onPressed: _closeSearch,
        icon: const Icon(Icons.arrow_back_rounded),
      ),
      title: TextField(
        key: const ValueKey('chat-search'),
        controller: _searchText,
        autofocus: true,
        textInputAction: TextInputAction.search,
        onChanged: _onQuery,
        onSubmitted: (_) => _step(older: true),
        decoration: const InputDecoration(
          hintText: 'Search…',
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          filled: false,
          isDense: true,
          contentPadding: EdgeInsets.zero,
        ),
      ),
      actions: [
        if (_searchingOlder)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 8),
            child: SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          )
        else if (current >= 0)
          Text('${current + 1} of ${matches.length}', style: subtext)
        else if (_searched && _query.isNotEmpty)
          Text('No results', style: subtext),
        IconButton(
          tooltip: 'Older result',
          onPressed:
              _query.isEmpty ||
                  _searchingOlder ||
                  (current + 1 >= matches.length && !hasOlder)
              ? null
              : () => _step(older: true),
          icon: const Icon(Icons.keyboard_arrow_up_rounded),
        ),
        IconButton(
          tooltip: 'Newer result',
          onPressed: current > 0 ? () => _step(older: false) : null,
          icon: const Icon(Icons.keyboard_arrow_down_rounded),
        ),
      ],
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
    required MessageMarks marks,
    required double fontSize,
    required bool isGroup,
    required bool official,
    required String? myId,
    required List<User> people,
    required String Function(String?) nameOf,
    required User? Function(Message) authorOf,
    required String Function(Message) senderOf,
    required bool typing,
    required List<Typist> typists,
  }) {
    Widget withSenderAvatar(
      Message message,
      Widget child, {
      required bool show,
    }) {
      if (!show || message.isMe) return child;
      final author = authorOf(message);
      if (author == null) return child;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Avatar(
              user: author,
              size: 26,
              showOnline: false,
              previewOnTap: true,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(child: child),
        ],
      );
    }

    /// Three dots while someone types; in a group, after their photos.
    Widget typingBubble() => TypingBubble(
      people: [
        if (isGroup)
          for (final typist in typists)
            people.firstWhere(
              (person) => person.id == typist.id,
              orElse: () => User(id: typist.id, name: typist.name),
            ),
      ],
      animate: typists.isNotEmpty,
    );

    /// [child], the bubble of [row], to tick while choosing messages.
    Widget selectable(List<Message> row, Widget child) {
      final selected = _selected;
      final can = _deletable(row);
      return SelectableRow(
        selecting: selected != null,
        selectable: can.isNotEmpty,
        selected: selected != null && can.every((m) => selected.contains(m.id)),
        onLeft: !row.first.isMe,
        edge: _edge,
        id: row.first.id,
        onToggle: () => _toggle(row),
        child: child,
      );
    }

    // Reversed so the list starts at the bottom (newest message). A row is
    // one message, or an album of photos sent together.
    final reversed = _rows = albumRows(
      withCodeChanges(
        state.shown,
        ref.watch(codeChangesProvider).value ?? const {},
        people,
      ),
    ).reversed.toList();
    _albumOf = {
      for (final row in reversed)
        if (row.length > 1)
          for (final m in row.skip(1)) m.id: row.first.id,
    };
    if (reversed.isEmpty) {
      final notice = Container(
        margin: const EdgeInsets.all(32),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: context.surface,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          official
              ? 'Messages from the ChatWBee team will show here.'
              : '🔒 Messages are end-to-end encrypted. Say hi!',
          textAlign: TextAlign.center,
          style: TextStyle(color: context.subtext),
        ),
      );
      if (!typing) return Center(child: notice);
      final bubble = typingBubble();
      return Stack(
        children: [
          Center(child: notice),
          Positioned(left: 14, right: 14, bottom: 12, child: bubble),
        ],
      );
    }
    final typingOffset = typing ? 1 : 0;
    final list = NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.metrics.extentAfter < 400) {
          _conversation.loadOlder();
        }
        if (notification.depth == 0) _checkMentionsSoon();
        return false;
      },
      child: ListView.builder(
        controller: _scroll,
        reverse: true,
        padding: const EdgeInsets.fromLTRB(_edge, 12, _edge, 12),
        itemCount:
            reversed.length + typingOffset + (state.loadingOlder ? 1 : 0),
        itemBuilder: (_, i) {
          if (typing && i == 0) return typingBubble();
          final index = i - typingOffset;
          if (index == reversed.length) {
            return const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          final row = reversed[index];
          final m = row.first;
          final Message? newer = index > 0 ? reversed[index - 1].first : null;
          final Message? older = index < reversed.length - 1
              ? reversed[index + 1].last
              : null;

          final showDay = older == null || !_sameDay(older.time, m.time);
          final first =
              showDay || older.isMe != m.isMe || older.senderId != m.senderId;
          final last =
              newer == null ||
              newer.isMe != m.isMe ||
              newer.senderId != m.senderId ||
              !_sameDay(newer.time, row.last.time);

          if (row.length > 1) {
            return Column(
              key: _keyFor(m.id),
              children: [
                if (showDay) _DayChip(label: formatDayHeader(m.time)),
                if (row.any((x) => x.id == _firstUnread)) _UnreadBar(_unread),
                selectable(
                  row,
                  withSenderAvatar(
                    m,
                    AlbumBubble(
                      key: ValueKey('album-of-${m.id}'),
                      messages: row,
                      fontSize: fontSize,
                      isFirstInGroup: first,
                      isLastInGroup: last,
                      showSender: isGroup && first,
                      myId: myId,
                      starred: row.any((x) => marks.isStarred(x.id)),
                      pinned: row.any((x) => marks.isPinned(x.id)),
                      highlighted: row.any(
                        (x) =>
                            _highlighted == x.id ||
                            (_searching && _match == x.id),
                      ),
                      onOpenPhoto: (photo) =>
                          _openPhotos(state.messages, photo, senderOf),
                      onLongPress: (photo, anchor) =>
                          _onLongPress(photo, myId, anchor),
                      onShowReactions: (photo) =>
                          _showReactions(photo, myId, nameOf),
                      onForward: _selected == null && _canForwardFast(row)
                          ? () => _forward(row)
                          : null,
                    ),
                    show: isGroup && m.kind != MessageKind.system,
                  ),
                ),
              ],
            );
          }
          if (isCodeChange(m)) {
            return Column(
              key: _keyFor(m.id),
              children: [
                if (showDay) _DayChip(label: formatDayHeader(m.time)),
                if (m.id == _firstUnread) _UnreadBar(_unread),
                SecurityLine(key: ValueKey(m.id), name: m.text),
              ],
            );
          }
          final canReply = actionsFor(m).contains(MessageAction.reply);
          return Column(
            key: _keyFor(m.id),
            children: [
              if (showDay) _DayChip(label: formatDayHeader(m.time)),
              if (m.id == _firstUnread) _UnreadBar(_unread),
              selectable(
                row,
                withSenderAvatar(
                  m,
                  MessageBubble(
                    key: ValueKey(m.id),
                    message: state.withQuote(m),
                    fontSize: fontSize,
                    isFirstInGroup: first,
                    isLastInGroup: last,
                    showSender: isGroup && first,
                    onRetry: () => _retry(m),
                    onLongPress: (anchor) => _onLongPress(m, myId, anchor),
                    onReply: canReply ? () => _reply(m) : null,
                    onOpenQuote: _jumpTo,
                    onOpenStatus: _openStatus,
                    onShowReactions: () => _showReactions(m, myId, nameOf),
                    nameOf: nameOf,
                    myId: myId,
                    author: authorOf(m),
                    highlighted:
                        _highlighted == m.id || (_searching && _match == m.id),
                    searchQuery: _searching && _query.isNotEmpty
                        ? _query
                        : null,
                    onOpenPhoto: () => _openPhotos(state.messages, m, senderOf),
                    onForward: _selected == null && _canForwardFast(row)
                        ? () => _forward(row)
                        : null,
                    onOpenLink: (url) => openLink(context, ref, url),
                    onOpenViewOnce: () => _openViewOnce(m, senderOf(m)),
                    starred: marks.isStarred(m.id),
                    pinned: marks.isPinned(m.id),
                  ),
                  show: isGroup && m.kind != MessageKind.system,
                ),
              ),
            ],
          );
        },
      ),
    );
    return Stack(
      key: _messagesArea,
      fit: StackFit.expand,
      children: [
        // Also when it isn't scrolled, e.g. when messages go.
        NotificationListener<ScrollMetricsNotification>(
          onNotification: (notification) {
            if (notification.depth == 0) {
              _farUp.value = notification.metrics.extentBefore > 200;
              _checkMentionsSoon();
            }
            return false;
          },
          child: list,
        ),
        Positioned(
          right: 12,
          bottom: 12,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              // Above the arrow, as on WhatsApp.
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 150),
                transitionBuilder: (child, animation) =>
                    ScaleTransition(scale: animation, child: child),
                child: _mentions.isEmpty
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _ToMentionButton(
                          count: _mentions.length,
                          onPressed: _toNextMention,
                        ),
                      ),
              ),
              ValueListenableBuilder(
                valueListenable: _farUp,
                builder: (_, farUp, _) => AnimatedSwitcher(
                  duration: const Duration(milliseconds: 150),
                  transitionBuilder: (child, animation) =>
                      ScaleTransition(scale: animation, child: child),
                  child: farUp
                      ? _ToNewestButton(onPressed: _toNewest)
                      : const SizedBox.shrink(),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The round buttons over the messages, at the bottom on the right.
ButtonStyle _floatingButtonStyle(BuildContext context) => IconButton.styleFrom(
  // Lighter than a dark wallpaper, to stand out on it.
  backgroundColor: context.isDark
      ? Color.lerp(context.surface, Colors.white, 0.14)
      : context.surface,
  foregroundColor: context.isDark ? Colors.white70 : context.subtext,
  fixedSize: const Size.square(42),
  elevation: 2,
  shadowColor: Colors.black,
);

/// Back down to the newest message, as on WhatsApp.
class _ToNewestButton extends StatelessWidget {
  final VoidCallback onPressed;

  const _ToNewestButton({required this.onPressed});

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Go to the newest message',
    onPressed: onPressed,
    style: _floatingButtonStyle(context),
    icon: const Icon(Icons.keyboard_double_arrow_down_rounded, size: 24),
  );
}

/// WhatsApp's "@" in a group: to the next message naming the user, with
/// how many of those are still to be seen.
class _ToMentionButton extends StatelessWidget {
  final int count;
  final VoidCallback onPressed;

  const _ToMentionButton({required this.count, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        IconButton(
          key: const ValueKey('to-mention'),
          tooltip: count == 1
              ? 'Go to the mention of you'
              : 'Go to the next mention of you ($count)',
          onPressed: onPressed,
          style: _floatingButtonStyle(context),
          icon: Text(
            '@',
            style: TextStyle(
              color: primary,
              fontSize: 21,
              fontWeight: FontWeight.w700,
              height: 1,
            ),
          ),
        ),
        Positioned(
          top: -5,
          right: -5,
          child: IgnorePointer(
            child: Container(
              key: const ValueKey('mention-count'),
              constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
              padding: const EdgeInsets.symmetric(horizontal: 5),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: primary,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                count > 99 ? '99+' : '$count',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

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
    if (!ref.watch(callingAvailableProvider)) return const SizedBox.shrink();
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

/// Instead of the text box.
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
              // A big group's don't all fit.
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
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
                  ],
                ),
              ),
            const SizedBox(height: 8),
          ],
        );
      },
    ),
  );
}

/// Above the first message that was unread when the chat was opened, as
/// on WhatsApp.
class _UnreadBar extends StatelessWidget {
  final int count;

  const _UnreadBar(this.count);

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('unread-bar'),
    width: double.infinity,
    margin: const EdgeInsets.only(top: 4, bottom: 10),
    padding: const EdgeInsets.symmetric(vertical: 6),
    decoration: BoxDecoration(
      color: context.surface.withValues(alpha: 0.9),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      count == 1 ? '1 unread message' : '$count unread messages',
      textAlign: TextAlign.center,
      style: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
        color: Theme.of(context).colorScheme.primary,
      ),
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
