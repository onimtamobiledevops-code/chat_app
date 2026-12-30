import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/utils/links.dart';
import '../../../core/utils/format.dart';
import '../../../core/utils/ids.dart';
import '../../../data/models/models.dart';
import '../../../data/models/status_models.dart';
import '../../../data/repositories/e2ee_repository.dart';
import '../../../shared/widgets/avatar.dart';
import '../../links/link_previews.dart';
import '../../links/link_widgets.dart';
import '../providers/statuses_provider.dart';
import 'status_style.dart';

/// Plays statuses full screen, as on WhatsApp: each for a few seconds,
/// then the next, then the next person's. Tap the right of the screen for
/// the next one, the left for the one before; hold to pause; drag down to
/// close.
///
/// Someone else's are marked seen as they show, and can be answered: the
/// reply goes to the chat with them. The user's own ([mine]) show who has
/// seen them and can be deleted. One whose time runs out meanwhile is
/// skipped.
class StatusViewerScreen extends ConsumerStatefulWidget {
  /// In the order to watch them.
  final List<PersonStatus> people;

  /// The person to start with, at their first status not seen yet.
  final int start;

  /// Their status to start with instead, e.g. one a reply in a chat quotes.
  final String? startAt;

  final bool mine;

  const StatusViewerScreen({
    super.key,
    required this.people,
    this.start = 0,
    this.startAt,
    this.mine = false,
  });

  /// How long each one shows.
  static const showFor = Duration(seconds: 5);

  /// Opens [viewer], fading in. Unlike a [MaterialPageRoute], this leaves
  /// the screen under it where it is, to be seen as the status is dragged
  /// away.
  static Route<void> route(StatusViewerScreen viewer) => PageRouteBuilder(
    transitionDuration: const Duration(milliseconds: 220),
    reverseTransitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (_, _, _) => viewer,
    transitionsBuilder: (_, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
  );

  @override
  ConsumerState<StatusViewerScreen> createState() => _StatusViewerState();
}

class _StatusViewerState extends ConsumerState<StatusViewerScreen>
    with TickerProviderStateMixin {
  late final _progress =
      AnimationController(vsync: this, duration: StatusViewerScreen.showFor)
        ..addStatusListener((status) {
          if (status == AnimationStatus.completed) _next();
        });

  /// How far down it's dragged, in pixels.
  late final _drag = AnimationController.unbounded(vsync: this, value: 0)
    ..addListener(_onDragged);
  var _dragging = false;

  late var _person = widget.start;
  late var _index = _first();

  /// The photo shown, and which status it is.
  Uint8List? _photo;
  String? _photoOf;
  var _photoFailed = false;

  /// Held down, or a sheet or dialog is open.
  var _held = false;
  var _pauses = 0;
  var _closing = false;

  /// A link is open in the browser: on again once the user is back.
  var _linkOpen = false;
  late final AppLifecycleListener _lifecycle;

  late final _reply = TextEditingController()..addListener(_onReply);
  late final _replyFocus = FocusNode()..addListener(_onReply);

  /// The statuses with a reply on its way.
  final _sending = <String>{};

  /// The reply last tried: the same one again keeps its id, so it never
  /// arrives twice.
  ({String statusId, String text, String messageId})? _tried;

  /// The user is answering the one shown, so it stays.
  bool get _replying =>
      _replyFocus.hasFocus ||
      _reply.text.trim().isNotEmpty ||
      _sending.contains(_update.id);

  int _first() {
    final asked = _who.updates.indexWhere((u) => u.id == widget.startAt);
    if (asked >= 0) return asked;
    return widget.mine ? 0 : _who.firstUnviewed;
  }

  PersonStatus get _who => widget.people[_person];
  StatusUpdate get _update => _who.updates[_index];
  StatusesNotifier get _statuses => ref.read(statusesProvider.notifier);

  bool _isLive(String statusId) =>
      ref.read(statusesProvider).value?.find(statusId) != null;

  /// A photo isn't timed until it's there.
  bool get _ready =>
      !_update.isPhoto ||
      (_photoOf == _update.id && (_photo != null || _photoFailed));

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _begin());
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (!_linkOpen) return;
        _linkOpen = false;
        _play();
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _progress.dispose();
    _drag.dispose();
    _reply.dispose();
    _replyFocus.dispose();
    super.dispose();
  }

  /// Shows the current one from the start.
  void _begin() {
    if (!mounted || _closing) return;
    final update = _update;
    if (!_isLive(update.id)) return _next();
    // What was being written was for the one before.
    if (_reply.text.isNotEmpty) _reply.clear();
    _replyFocus.unfocus();
    _linkOpen = false;
    _progress
      ..stop()
      ..value = 0;
    if (!widget.mine) unawaited(_statuses.markViewed(update.id));
    if (!update.isPhoto || _photoOf == update.id && _photo != null) {
      return _play();
    }
    setState(() {
      _photo = null;
      _photoOf = update.id;
      _photoFailed = false;
    });
    _statuses
        .photo(update.id)
        .then(
          (bytes) {
            if (!mounted || _update.id != update.id) return;
            setState(() => _photo = bytes);
            _play();
          },
          onError: (Object e) {
            if (!mounted || _update.id != update.id) return;
            debugPrint('Status photo failed: $e');
            setState(() => _photoFailed = true);
            _play();
          },
        );
  }

  void _play() {
    if (!_held && _pauses == 0 && !_linkOpen && !_replying && _ready) {
      _progress.forward();
    }
  }

  void _onReply() {
    if (!mounted || _closing) return;
    _replying ? _progress.stop() : _play();
    setState(() {});
  }

  Future<void> _sendReply() async {
    final text = _reply.text.trim();
    final update = _update;
    if (text.isEmpty || _sending.contains(update.id)) return;
    final messenger = ScaffoldMessenger.of(context);
    void tell(String text) => messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          behavior: SnackBarBehavior.floating,
          // Not over the reply.
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 84),
        ),
      );
    if (!Message.fits(text)) {
      return tell('This message is too long. Send it in parts.');
    }
    final tried = _tried;
    final messageId =
        tried != null && tried.statusId == update.id && tried.text == text
        ? tried.messageId
        : newUuid();
    _tried = (statusId: update.id, text: text, messageId: messageId);
    _sending.add(update.id);
    _replyFocus.unfocus();
    _onReply();
    var sent = false;
    try {
      await _statuses.reply(
        update,
        text,
        ownerId: _who.user.id,
        messageId: messageId,
      );
      sent = true;
      tell('Reply sent');
    } on Object catch (e) {
      debugPrint('Replying to a status failed: $e');
      // Its words stay, to try again.
      tell(
        e is ApiException || e is E2eeException
            ? '$e'
            : "Couldn't send your reply. Please try again.",
      );
    } finally {
      _sending.remove(update.id);
      if (mounted && !_closing) {
        if (sent && _update.id == update.id) _reply.clear();
        _onReply();
      }
    }
  }

  /// Opens [url] in the browser, pausing till the user is back.
  Future<void> _openLink(Uri url) async {
    _linkOpen = true;
    _progress.stop();
    final opened = await openLink(context, ref, url);
    if (!opened && mounted) {
      _linkOpen = false;
      _play();
    }
  }

  void _next() {
    if (_closing) return;
    if (_index + 1 < _who.updates.length) {
      setState(() => _index++);
    } else if (_person + 1 < widget.people.length) {
      setState(() {
        _person++;
        _index = widget.mine ? 0 : _who.firstUnviewed;
      });
    } else {
      return _close();
    }
    _begin();
  }

  void _previous() {
    if (_index > 0) {
      setState(() => _index--);
    } else if (_person > 0) {
      setState(() {
        _person--;
        _index = 0;
      });
    }
    _begin();
  }

  void _close() {
    if (_closing) return;
    _closing = true;
    _progress.stop();
    // Closed already, e.g. by the app locking while away, which closes all
    // over the chats: a pop now would close the chats too, and the screen
    // would be left black.
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) return;
    final navigator = Navigator.of(context);
    // With what's open over it, e.g. its viewers when it's deleted.
    navigator.popUntil((open) => open == route);
    navigator.pop();
  }

  /// The screen under this one is only drawn while some of it shows.
  void _onDragged() {
    if (!mounted || _closing) return;
    ModalRoute.of(context)?.overlayEntries.firstOrNull?.opaque =
        _drag.value <= 0;
  }

  void _dragStart(DragStartDetails _) {
    if (_closing) return;
    // The first drag only puts the keyboard away.
    if (_replyFocus.hasFocus) return _replyFocus.unfocus();
    _dragging = true;
    _held = true;
    _progress.stop();
    _drag.stop();
  }

  void _dragUpdate(DragUpdateDetails drag) {
    if (!_dragging || _closing) return;
    _drag.value = math.max(0, _drag.value + drag.delta.dy);
  }

  /// Closes it if it was dragged far enough or flicked down; if not, it
  /// goes back up and plays on.
  void _dragEnd([DragEndDetails? drag]) {
    if (!_dragging) return;
    _dragging = false;
    _held = false;
    if (_closing) return;
    final speed = drag?.primaryVelocity ?? 0;
    final close =
        drag != null &&
        _drag.value > 0 &&
        (speed > 700 || _drag.value > 120 && speed > -300);
    if (close) _close();
    _drag.animateTo(
      close ? MediaQuery.sizeOf(context).height : 0,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
    if (!close) _play();
  }

  /// [page] where it's dragged to, getting smaller, over the screen under
  /// it.
  Widget _dragged(Widget page) {
    final height = MediaQuery.sizeOf(context).height;
    return AnimatedBuilder(
      animation: _drag,
      child: page,
      builder: (_, page) {
        final down = (_drag.value / height).clamp(0.0, 1.0);
        return ColoredBox(
          color: Colors.black.withValues(alpha: 0.7 * (1 - down)),
          child: Transform.translate(
            offset: Offset(0, _drag.value),
            child: Transform.scale(
              scale: 1 - 0.3 * down,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(math.min(_drag.value, 20)),
                child: page,
              ),
            ),
          ),
        );
      },
    );
  }

  /// Not timed while [action] runs, e.g. a sheet is open.
  Future<T> _pausedWhile<T>(Future<T> Function() action) async {
    _pauses++;
    _progress.stop();
    try {
      return await action();
    } finally {
      _pauses--;
      if (mounted && !_closing) _play();
    }
  }

  Future<void> _showViewers() => _pausedWhile(
    () => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => _Viewers(statusId: _update.id),
    ),
  );

  Future<void> _delete() async {
    final statusId = _update.id;
    final sure = await _pausedWhile(
      () => showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Delete this status?'),
          content: const Text(
            'It will be deleted for everyone who can see it.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Delete'),
            ),
          ],
        ),
      ),
    );
    if (sure != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      // Once it's gone, the next one shows.
      await _statuses.delete(statusId);
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    // Gone meanwhile: its time ran out, or it was deleted.
    ref.listen(statusesProvider, (_, _) {
      if (!_closing && !_isLive(_update.id)) _next();
    });
    final update = _update;
    final viewCount =
        ref
            .watch(
              statusesProvider.select((feed) => feed.value?.find(update.id)),
            )
            ?.viewCount ??
        update.viewCount;
    final caption = update.isPhoto ? update.text : null;
    final typing = _replyFocus.hasFocus;

    final page = Scaffold(
      backgroundColor: Colors.black,
      // The status stays as it is under the keyboard; only the reply moves.
      resizeToAvoidBottomInset: false,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (tap) => typing
            ? _replyFocus.unfocus()
            : tap.globalPosition.dx < MediaQuery.sizeOf(context).width / 3
            ? _previous()
            : _next(),
        onLongPressStart: (_) {
          _held = true;
          _progress.stop();
        },
        onLongPressEnd: (_) {
          _held = false;
          _play();
        },
        onVerticalDragStart: _dragStart,
        onVerticalDragUpdate: _dragUpdate,
        onVerticalDragEnd: _dragEnd,
        onVerticalDragCancel: _dragEnd,
        child: Stack(
          fit: StackFit.expand,
          children: [
            KeyedSubtree(key: ValueKey(update.id), child: _content(update)),
            const Align(alignment: Alignment.topCenter, child: _Shade()),
            if (typing)
              const IgnorePointer(child: ColoredBox(color: Colors.black45)),
            SafeArea(
              child: Column(
                children: [
                  _bars(),
                  _header(update),
                  Expanded(
                    child: caption == null || typing
                        ? const SizedBox.expand()
                        : Align(
                            alignment: Alignment.bottomCenter,
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                              child: LinkText(
                                caption,
                                onOpen: _openLink,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 15,
                                  height: 1.35,
                                ),
                              ),
                            ),
                          ),
                  ),
                  if (!widget.mine)
                    Padding(
                      padding: EdgeInsets.only(
                        bottom: MediaQuery.viewInsetsOf(context).bottom,
                      ),
                      child: _ReplyBar(
                        text: _reply,
                        focus: _replyFocus,
                        sending: _sending.contains(update.id),
                        onSend: _sendReply,
                      ),
                    ),
                  if (widget.mine)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: TextButton.icon(
                        onPressed: _showViewers,
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                        ),
                        icon: const Icon(Icons.visibility_outlined),
                        label: Text('$viewCount'),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: _dragged(page),
    );
  }

  Widget _content(StatusUpdate update) {
    if (!update.isPhoto) {
      final text = update.text ?? '';
      final look = StatusLook.parse(update.look);
      return StatusBackground(
        color: update.background,
        look: look,
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(28, 96, 28, 112),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                LinkText(
                  text,
                  onOpen: _openLink,
                  textAlign: TextAlign.center,
                  style: StatusFont.parse(update.font).style(
                    TextStyle(
                      color: Colors.white,
                      fontSize: statusTextSize(text),
                      height: 1.3,
                      shadows: look == null ? null : statusTextShadows,
                    ),
                  ),
                ),
                // As on WhatsApp: a preview of the first link.
                if (findLinks(text).firstOrNull?.uri case final url?) ...[
                  const SizedBox(height: 20),
                  LinkPreviewCard(url: url, onTap: () => _openLink(url)),
                ],
              ],
            ),
          ),
        ),
      );
    }
    final photo = _photoOf == update.id ? _photo : null;
    return Center(
      child: photo != null
          ? Image.memory(photo, fit: BoxFit.contain, gaplessPlayback: true)
          : _photoFailed
          ? const Icon(
              Icons.broken_image_outlined,
              color: Colors.white54,
              size: 64,
            )
          : const CircularProgressIndicator(color: Colors.white),
    );
  }

  /// One bar per status of this person, filling as each one shows.
  Widget _bars() {
    final count = _who.updates.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
      child: AnimatedBuilder(
        animation: _progress,
        builder: (_, _) => Row(
          children: [
            for (var i = 0; i < count; i++)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: i < _index
                          ? 1
                          : i == _index
                          ? _progress.value
                          : 0,
                      minHeight: 2.5,
                      color: Colors.white,
                      backgroundColor: Colors.white30,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _header(StatusUpdate update) {
    return Row(
      children: [
        IconButton(
          tooltip: 'Back',
          color: Colors.white,
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: _close,
        ),
        Avatar(user: _who.user, size: 38, showOnline: false),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.mine ? 'My status' : _who.user.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  fontSize: 16,
                ),
              ),
              Text(
                formatStatusTime(update.createdAt, now: clock.now()),
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ],
          ),
        ),
        if (widget.mine)
          IconButton(
            tooltip: 'Delete',
            color: Colors.white,
            icon: const Icon(Icons.delete_outline_rounded),
            onPressed: _delete,
          ),
      ],
    );
  }
}

/// Where to answer someone's status. The send button shows once there's
/// something to send.
class _ReplyBar extends StatelessWidget {
  const _ReplyBar({
    required this.text,
    required this.focus,
    required this.sending,
    required this.onSend,
  });

  final TextEditingController text;
  final FocusNode focus;
  final bool sending;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(26),
      borderSide: const BorderSide(color: Colors.white38),
    );
    return GestureDetector(
      // Just beside the box isn't the next status.
      behavior: HitTestBehavior.opaque,
      onTap: sending ? null : focus.requestFocus,
      onLongPress: () {},
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: TextField(
                controller: text,
                focusNode: focus,
                readOnly: sending,
                minLines: 1,
                maxLines: 4,
                textCapitalization: TextCapitalization.sentences,
                keyboardAppearance: Brightness.dark,
                cursorColor: Colors.white,
                style: const TextStyle(color: Colors.white, fontSize: 16),
                decoration: InputDecoration(
                  hintText: 'Reply…',
                  hintStyle: const TextStyle(color: Colors.white70),
                  fillColor: Colors.black54,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 12,
                  ),
                  enabledBorder: border,
                  focusedBorder: border,
                ),
              ),
            ),
            if (sending || text.text.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: IconButton.filled(
                  tooltip: 'Send',
                  style: IconButton.styleFrom(
                    fixedSize: const Size.square(48),
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: Theme.of(
                      context,
                    ).colorScheme.primary,
                  ),
                  onPressed: sending ? null : onSend,
                  icon: sending
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.5,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.send_rounded, size: 22),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A dark fade behind the bars and names, so they show on a light photo.
class _Shade extends StatelessWidget {
  const _Shade();

  @override
  Widget build(BuildContext context) {
    return const IgnorePointer(
      child: SizedBox(
        height: 140,
        width: double.infinity,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.black54, Colors.transparent],
            ),
          ),
        ),
      ),
    );
  }
}

/// Who has seen one of the user's statuses.
class _Viewers extends ConsumerStatefulWidget {
  final String statusId;

  const _Viewers({required this.statusId});

  @override
  ConsumerState<_Viewers> createState() => _ViewersState();
}

class _ViewersState extends ConsumerState<_Viewers> {
  late final _viewers = ref
      .read(statusesProvider.notifier)
      .viewers(widget.statusId);

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: FutureBuilder(
        future: _viewers,
        builder: (context, snapshot) {
          final viewers = snapshot.data;
          if (snapshot.hasError) {
            return _padded(
              Text(
                snapshot.error is ApiException
                    ? snapshot.error.toString()
                    : "Couldn't load who has seen it.",
                textAlign: TextAlign.center,
              ),
            );
          }
          if (viewers == null) {
            return _padded(const CircularProgressIndicator());
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  viewers.isEmpty
                      ? 'No views yet'
                      : 'Viewed by ${viewers.length}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final viewer in viewers)
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 20,
                        ),
                        leading: Avatar(
                          user: viewer.user,
                          size: 44,
                          showOnline: false,
                        ),
                        title: Text(viewer.user.name),
                        subtitle: viewer.viewedAt == null
                            ? null
                            : Text(
                                formatStatusTime(
                                  viewer.viewedAt!,
                                  now: clock.now(),
                                ),
                              ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
          );
        },
      ),
    );
  }

  static Widget _padded(Widget child) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
    child: Center(child: child),
  );
}
