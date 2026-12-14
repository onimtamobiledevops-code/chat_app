import 'dart:async';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/utils/links.dart';
import '../../../core/utils/format.dart';
import '../../../data/models/status_models.dart';
import '../../../shared/widgets/avatar.dart';
import '../../links/link_previews.dart';
import '../../links/link_widgets.dart';
import '../providers/statuses_provider.dart';
import 'status_style.dart';

/// Plays statuses full screen, as on WhatsApp: each for a few seconds,
/// then the next, then the next person's. Tap the right of the screen for
/// the next one, the left for the one before; hold to pause.
///
/// Someone else's are marked seen as they show. The user's own ([mine])
/// show who has seen them and can be deleted. One whose time runs out
/// meanwhile is skipped.
class StatusViewerScreen extends ConsumerStatefulWidget {
  /// In the order to watch them.
  final List<PersonStatus> people;

  /// The person to start with, at their first status not seen yet.
  final int start;

  final bool mine;

  const StatusViewerScreen({
    super.key,
    required this.people,
    this.start = 0,
    this.mine = false,
  });

  /// How long each one shows.
  static const showFor = Duration(seconds: 5);

  @override
  ConsumerState<StatusViewerScreen> createState() => _StatusViewerState();
}

class _StatusViewerState extends ConsumerState<StatusViewerScreen>
    with SingleTickerProviderStateMixin {
  late final _progress =
      AnimationController(vsync: this, duration: StatusViewerScreen.showFor)
        ..addStatusListener((status) {
          if (status == AnimationStatus.completed) _next();
        });

  late var _person = widget.start;
  late var _index = widget.mine ? 0 : _who.firstUnviewed;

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
    super.dispose();
  }

  /// Shows the current one from the start.
  void _begin() {
    if (!mounted || _closing) return;
    final update = _update;
    if (!_isLive(update.id)) return _next();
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
    if (!_held && _pauses == 0 && !_linkOpen && _ready) _progress.forward();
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
    Navigator.of(context).pop();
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

    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (tap) =>
            tap.globalPosition.dx < MediaQuery.sizeOf(context).width / 3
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
        child: Stack(
          fit: StackFit.expand,
          children: [
            KeyedSubtree(key: ValueKey(update.id), child: _content(update)),
            const Align(alignment: Alignment.topCenter, child: _Shade()),
            SafeArea(
              child: Column(
                children: [
                  _bars(),
                  _header(update),
                  const Spacer(),
                  if (caption != null)
                    Padding(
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
            padding: const EdgeInsets.fromLTRB(28, 96, 28, 96),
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
