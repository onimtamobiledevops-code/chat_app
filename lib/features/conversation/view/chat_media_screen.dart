import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/utils/links.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/attachment_repository.dart';
import '../../auth/providers/auth_provider.dart';
import '../../links/link_previews.dart';
import '../providers/conversation_provider.dart';
import '../widgets/attachment_view.dart';
import '../widgets/link_preview_bubble.dart';
import '../widgets/media_actions.dart';
import '../widgets/open_in_app.dart';
import 'photo_gallery_screen.dart';

/// A chat's photos, videos, documents, voice messages and links, each
/// newest first, as WhatsApp's "Media, links and docs" sorts them. Only
/// messages that can be read and opened here count.
class ChatMedia {
  final List<Message> photos;
  final List<Message> videos;
  final List<Message> docs;

  /// Voice messages, and audio files.
  final List<Message> voice;

  /// Messages with a link, with their first one.
  final List<({Message message, Uri url})> links;

  const ChatMedia._({
    required this.photos,
    required this.videos,
    required this.docs,
    required this.voice,
    required this.links,
  });

  /// From a chat's [messages], oldest first.
  factory ChatMedia.of(List<Message> messages) {
    final photos = <Message>[];
    final videos = <Message>[];
    final docs = <Message>[];
    final voice = <Message>[];
    final links = <({Message message, Uri url})>[];
    for (final message in messages.reversed) {
      if (!message.isReadable) continue;
      final attachment = message.attachment;
      if (attachment != null && attachment.canOpen) {
        switch (attachment.kind) {
          case AttachmentKind.image:
            photos.add(message);
          case AttachmentKind.video:
            videos.add(message);
          case AttachmentKind.file:
            docs.add(message);
          case AttachmentKind.voice || AttachmentKind.audio:
            voice.add(message);
        }
      }
      final link = findLinks(message.text).firstOrNull;
      if (link != null) links.add((message: message, url: link.uri));
    }
    return ChatMedia._(
      photos: photos,
      videos: videos,
      docs: docs,
      voice: voice,
      links: links,
    );
  }

  int get count =>
      photos.length + videos.length + docs.length + voice.length + links.length;
}

const _monthNames = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// The heading over [time]'s month, as on WhatsApp: "This month",
/// "November", or "November 2025" for another year.
String mediaMonth(DateTime time, {DateTime? now}) {
  final local = time.toLocal();
  final today = now ?? clock.now();
  if (local.year == today.year && local.month == today.month) {
    return 'This month';
  }
  final name = _monthNames[local.month - 1];
  return local.year == today.year ? name : '$name ${local.year}';
}

/// [items] (newest first) under their months' headings.
List<(String, List<T>)> _byMonth<T>(
  List<T> items,
  DateTime Function(T) timeOf,
) {
  final months = <(String, List<T>)>[];
  for (final item in items) {
    final month = mediaMonth(timeOf(item));
    if (months.isEmpty || months.last.$1 != month) months.add((month, []));
    months.last.$2.add(item);
  }
  return months;
}

/// WhatsApp's "Media, links and docs" for a chat, a tab for each:
/// photos, videos, documents, voice messages and links. Older messages are
/// loaded meanwhile, so it's the whole chat's.
class ChatMediaScreen extends ConsumerStatefulWidget {
  final String chatId;

  /// Who the chat is with, or the group: the title.
  final User peer;

  /// A group's members, for who sent what. None in a one-to-one chat: what
  /// isn't the user's is [peer]'s.
  final List<User> members;

  /// "Show in chat": back to the chat, at the message. Not offered
  /// without it.
  final ValueChanged<String>? onShowInChat;

  const ChatMediaScreen({
    super.key,
    required this.chatId,
    required this.peer,
    this.members = const [],
    this.onShowInChat,
  });

  /// Most pages of older messages loaded for it.
  static const maxPages = 30;

  @override
  ConsumerState<ChatMediaScreen> createState() => _ChatMediaScreenState();
}

class _ChatMediaScreenState extends ConsumerState<ChatMediaScreen> {
  /// Older messages are being loaded, from its first frame on.
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    // Not while it's being built: that changes the conversation.
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_loadAll()));
  }

  /// Loads the chat's older messages, a page at a time.
  Future<void> _loadAll() async {
    final provider = conversationProvider(widget.chatId);
    try {
      var pages = 0;
      for (var waits = 0; pages < ChatMediaScreen.maxPages && waits < 300;) {
        if (!mounted) return;
        final before = ref.read(provider).value;
        if (before == null || !before.hasMore) return;
        if (before.loadingOlder) {
          // Already loading, e.g. from the chat.
          waits++;
          await Future<void>.delayed(const Duration(milliseconds: 100));
          continue;
        }
        pages++;
        await ref.read(provider.notifier).loadOlder();
        final after = ref.read(provider).value;
        // It failed: what's here is what there is.
        if (after == null ||
            (after.hasMore && after.nextCursor == before.nextCursor)) {
          return;
        }
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _senderOf(Message message) =>
      senderNameIn(message, peer: widget.peer, members: widget.members);

  /// Forward, share, add to status, show in chat.
  void _actions(Message message) => showMediaActions(
    context,
    ref,
    chatId: widget.chatId,
    message: message,
    onShowInChat: widget.onShowInChat,
  );

  @override
  Widget build(BuildContext context) {
    final messages =
        ref.watch(conversationProvider(widget.chatId)).value?.messages ??
        const <Message>[];
    final media = ChatMedia.of(messages);
    final me = ref.watch(authProvider.select((a) => a.value?.user));

    return DefaultTabController(
      length: 5,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: context.surface,
          title: Text(widget.peer.name),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(kTextTabBarHeight + 2),
            child: Column(
              children: [
                const TabBar(
                  tabs: [
                    Tab(text: 'Photos'),
                    Tab(text: 'Videos'),
                    Tab(text: 'Docs'),
                    Tab(text: 'Voice'),
                    Tab(text: 'Links'),
                  ],
                ),
                SizedBox(
                  height: 2,
                  child: _loading
                      ? const LinearProgressIndicator(
                          key: ValueKey('media-loading'),
                          minHeight: 2,
                        )
                      : null,
                ),
              ],
            ),
          ),
        ),
        body: TabBarView(
          children: [
            _grid(
              media.photos,
              empty: 'No photos',
              columns: 4,
              tile: (message) => ChatPhotoThumb(
                key: ValueKey('photo-${message.id}'),
                message: message,
                onTap: () => _openPhoto(messages, message),
                onLongPress: () => _actions(message),
              ),
            ),
            _grid(
              media.videos,
              empty: 'No videos',
              columns: 3,
              tile: (message) => GestureDetector(
                key: ValueKey('video-${message.id}'),
                onLongPress: () => _actions(message),
                child: AttachmentView(
                  message: message,
                  textColor: Colors.white,
                  metaColor: Colors.white70,
                  tile: true,
                ),
              ),
            ),
            _list(
              media.docs,
              empty: 'No documents',
              timeOf: (message) => message.time,
              item: (message) => _DocTile(
                key: ValueKey('doc-${message.id}'),
                message: message,
                sender: _senderOf(message),
                onLongPress: () => _actions(message),
              ),
            ),
            _list(
              media.voice,
              empty: 'No voice messages',
              timeOf: (message) => message.time,
              item: (message) => _VoiceItem(
                key: ValueKey('voice-${message.id}'),
                message: message,
                sender: _senderOf(message),
                author: message.isMe
                    ? me
                    : authorIn(
                        message,
                        peer: widget.peer,
                        members: widget.members,
                      ),
                onLongPress: () => _actions(message),
              ),
            ),
            _list(
              media.links,
              empty: 'No links',
              timeOf: (link) => link.message.time,
              item: (link) => _LinkItem(
                key: ValueKey('link-${link.message.id}'),
                message: link.message,
                url: link.url,
                sender: _senderOf(link.message),
                onLongPress: () => _actions(link.message),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openPhoto(List<Message> messages, Message photo) {
    final photos = PhotoGalleryScreen.photosIn(messages);
    final at = photos.indexWhere((m) => m.id == photo.id);
    if (at < 0) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PhotoGalleryScreen(
          photos: photos,
          initial: at,
          senderOf: _senderOf,
          chatId: widget.chatId,
          onShowInChat: widget.onShowInChat,
        ),
      ),
    );
  }

  Widget _empty(String text) => Center(
    child: Text(text, style: TextStyle(color: context.subtext)),
  );

  Widget _heading(String month) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
    child: Text(
      month,
      style: TextStyle(
        color: context.subtext,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  /// Squares, as many to a row as [columns], under their months.
  Widget _grid(
    List<Message> messages, {
    required String empty,
    required int columns,
    required Widget Function(Message) tile,
  }) {
    if (messages.isEmpty) return _loading ? const SizedBox() : _empty(empty);
    return CustomScrollView(
      slivers: [
        for (final (month, items) in _byMonth(messages, (m) => m.time)) ...[
          SliverToBoxAdapter(child: _heading(month)),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            sliver: SliverGrid.count(
              crossAxisCount: columns,
              mainAxisSpacing: 2,
              crossAxisSpacing: 2,
              children: [for (final message in items) tile(message)],
            ),
          ),
        ],
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );
  }

  /// One under another, under their months.
  Widget _list<T>(
    List<T> items, {
    required String empty,
    required DateTime Function(T) timeOf,
    required Widget Function(T) item,
  }) {
    if (items.isEmpty) return _loading ? const SizedBox() : _empty(empty);
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        for (final (month, inMonth) in _byMonth(items, timeOf)) ...[
          _heading(month),
          for (final entry in inMonth) item(entry),
        ],
      ],
    );
  }
}

/// Who sent [message], by name: "You", one of a group's [members], or in a
/// one-to-one chat (no [members]), [peer].
String senderNameIn(
  Message message, {
  required User peer,
  List<User> members = const [],
}) {
  if (message.isMe) return 'You';
  if (members.isEmpty) return peer.name;
  return authorIn(message, peer: peer, members: members)?.name ??
      message.senderName ??
      message.senderId ??
      '';
}

/// Who sent someone else's [message]: one of a group's [members], or in a
/// one-to-one chat, [peer].
User? authorIn(
  Message message, {
  required User peer,
  List<User> members = const [],
}) {
  if (members.isEmpty) return peer;
  for (final member in members) {
    if (member.id == message.senderId) return member;
  }
  return null;
}

/// "Media, links and docs" in a contact's or a group's info, as on
/// WhatsApp: how many, the newest photos, and a way to all of them
/// ([ChatMediaScreen]). Its count waits for the whole chat to be loaded:
/// that screen loads the rest.
class ChatMediaSection extends ConsumerWidget {
  final String chatId;
  final User peer;
  final List<User> members;
  final ValueChanged<String>? onShowInChat;

  const ChatMediaSection({
    super.key,
    required this.chatId,
    required this.peer,
    this.members = const [],
    this.onShowInChat,
  });

  /// Most photos shown in its row; the rest are a swipe away.
  static const photosShown = 12;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loaded = ref.watch(conversationProvider(chatId)).value;
    final messages = loaded?.messages ?? const <Message>[];
    final photos = PhotoGalleryScreen.photosIn(messages);
    final media = ChatMedia.of(messages);
    String senderOf(Message message) =>
        senderNameIn(message, peer: peer, members: members);

    void openPhoto(int index) => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PhotoGalleryScreen(
          photos: photos,
          initial: index,
          senderOf: senderOf,
          chatId: chatId,
          onShowInChat: onShowInChat,
        ),
      ),
    );

    return Column(
      children: [
        ListTile(
          title: const Text('Media, links and docs'),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (loaded != null && !loaded.hasMore)
                Text(
                  '${media.count}',
                  key: const ValueKey('media-count'),
                  style: TextStyle(color: context.subtext),
                ),
              Icon(Icons.chevron_right_rounded, color: context.subtext),
            ],
          ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => ChatMediaScreen(
                chatId: chatId,
                peer: peer,
                members: members,
                onShowInChat: onShowInChat,
              ),
            ),
          ),
        ),
        if (photos.isNotEmpty)
          SizedBox(
            height: 84,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              children: [
                for (
                  var i = photos.length - 1;
                  i >= 0 && i >= photos.length - photosShown;
                  i--
                )
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChatPhotoThumb(
                      key: ValueKey('media-${photos[i].id}'),
                      message: photos[i],
                      size: 72,
                      onTap: () => openPhoto(i),
                      onLongPress: () => showMediaActions(
                        context,
                        ref,
                        chatId: chatId,
                        message: photos[i],
                        onShowInChat: onShowInChat,
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Who sent it and when, under a document, voice message or link.
String _sentBy(String sender, Message message) =>
    '$sender · ${formatDateTime(message.time.toLocal())}';

/// A document, as WhatsApp lists them: its type, name and details; tapped,
/// it's downloaded if need be and opened in another app.
class _DocTile extends ConsumerStatefulWidget {
  final Message message;
  final String sender;
  final VoidCallback onLongPress;

  const _DocTile({
    super.key,
    required this.message,
    required this.sender,
    required this.onLongPress,
  });

  @override
  ConsumerState<_DocTile> createState() => _DocTileState();
}

class _DocTileState extends ConsumerState<_DocTile> {
  bool _opening = false;

  Future<void> _open() async {
    final attachment = widget.message.attachment!;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _opening = true);
    try {
      final file = await ref
          .read(attachmentRepositoryProvider)
          .open(widget.message.id, attachment);
      final problem = await openInAnotherApp(ref, file, mime: attachment.mime);
      if (problem != null) {
        messenger.showSnackBar(SnackBar(content: Text(problem)));
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final attachment = widget.message.attachment!;
    final name = attachment.fileName ?? attachment.kind.label;
    final dot = name.lastIndexOf('.');
    final type = dot > 0 && name.length - dot <= 6
        ? name.substring(dot + 1).toUpperCase()
        : 'FILE';
    final details = documentDetails(
      fileName: attachment.fileName,
      size: attachment.size,
      pages: attachment.pages,
    );
    return ListTile(
      leading: Container(
        width: 44,
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: type == 'PDF'
              ? const Color(0xFFE53935)
              : Theme.of(context).colorScheme.primary,
          borderRadius: BorderRadius.circular(8),
        ),
        child: _opening
            ? const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              )
            : Text(
                type,
                maxLines: 1,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
      ),
      title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          if (details.isNotEmpty) details,
          _sentBy(widget.sender, widget.message),
        ].join('\n'),
      ),
      isThreeLine: details.isNotEmpty,
      onTap: _opening ? null : _open,
      onLongPress: widget.onLongPress,
    );
  }
}

/// A voice message or audio file, playable where it is, with who sent it.
class _VoiceItem extends StatelessWidget {
  final Message message;
  final String sender;
  final User? author;
  final VoidCallback onLongPress;

  const _VoiceItem({
    super.key,
    required this.message,
    required this.sender,
    required this.onLongPress,
    this.author,
  });

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onLongPress: onLongPress,
    child: _item(context),
  );

  Widget _item(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _sentBy(sender, message),
          style: TextStyle(color: context.subtext, fontSize: 12),
        ),
        const SizedBox(height: 4),
        Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: context.incomingBubble,
            borderRadius: BorderRadius.circular(16),
          ),
          child: AttachmentView(
            message: message,
            textColor: Theme.of(context).colorScheme.onSurface,
            metaColor: context.subtext,
            author: author,
          ),
        ),
      ],
    ),
  );
}

/// A link, with its preview if the message brought one; tapped, it opens.
class _LinkItem extends ConsumerWidget {
  final Message message;
  final Uri url;
  final String sender;
  final VoidCallback onLongPress;

  const _LinkItem({
    super.key,
    required this.message,
    required this.url,
    required this.sender,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void open() => openLink(context, ref, url);
    final preview = message.link;
    final address = Text(
      '$url',
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(color: Theme.of(context).colorScheme.primary),
    );
    if (preview != null) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: double.infinity,
                child: MessageLinkCard(
                  link: preview,
                  isMe: false,
                  onTap: open,
                  compact: true,
                ),
              ),
              const SizedBox(height: 4),
              GestureDetector(onTap: open, child: address),
              Text(
                _sentBy(sender, message),
                style: TextStyle(color: context.subtext, fontSize: 12),
              ),
            ],
          ),
        ),
      );
    }
    return ListTile(
      leading: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: context.incomingBubble,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(Icons.link_rounded, color: context.subtext),
      ),
      title: address,
      subtitle: Text(_sentBy(sender, message)),
      onTap: open,
      onLongPress: onLongPress,
    );
  }
}

/// A photo of a chat's, small and square: the one on the phone, or its
/// blurry preview until it's downloaded (opening it downloads it).
class ChatPhotoThumb extends ConsumerStatefulWidget {
  final Message message;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  /// Its side; without, it fills its place.
  final double? size;

  const ChatPhotoThumb({
    super.key,
    required this.message,
    required this.onTap,
    this.onLongPress,
    this.size,
  });

  @override
  ConsumerState<ChatPhotoThumb> createState() => _ChatPhotoThumbState();
}

class _ChatPhotoThumbState extends ConsumerState<ChatPhotoThumb> {
  File? _file;

  late final Uint8List? _preview = () {
    final thumbnail = widget.message.attachment?.thumbnail;
    if (thumbnail == null) return null;
    try {
      return base64Decode(thumbnail);
    } on FormatException {
      return null;
    }
  }();

  @override
  void initState() {
    super.initState();
    _find();
  }

  Future<void> _find() async {
    try {
      final local = widget.message.attachment?.localPath;
      final file = local != null && await File(local).exists()
          ? File(local)
          : await ref
                .read(attachmentRepositoryProvider)
                .existing(widget.message.id);
      if (mounted && file != null) setState(() => _file = file);
    } on Object catch (e) {
      debugPrint('Could not look for the photo: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final file = _file;
    final preview = _preview;
    final placeholder = Icon(Icons.photo_outlined, color: context.subtext);
    final Widget picture = file != null
        ? Image.file(
            file,
            fit: BoxFit.cover,
            cacheWidth: 240,
            errorBuilder: (_, _, _) => placeholder,
          )
        : preview != null
        ? Image.memory(
            preview,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => placeholder,
          )
        : placeholder;
    final size = widget.size;
    return GestureDetector(
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size == null ? 2 : 10),
        child: SizedBox(
          width: size ?? double.infinity,
          height: size ?? double.infinity,
          child: ColoredBox(
            // Seen on any background, until the picture's here.
            color: context.isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.06),
            child: picture,
          ),
        ),
      ),
    );
  }
}
