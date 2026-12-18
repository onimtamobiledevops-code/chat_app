import 'dart:math';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../data/models/models.dart';
import '../../../data/models/status_models.dart';
import '../../../data/repositories/status_repository.dart';
import '../../../shared/widgets/app_logo.dart';
import '../../../shared/widgets/avatar.dart';
import '../../auth/providers/auth_provider.dart';
import '../../contacts/providers/contacts_provider.dart';
import '../../conversation/view/media_preview_screen.dart';
import '../providers/statuses_provider.dart';
import 'status_viewer_screen.dart';
import 'text_status_screen.dart';
import '../../connection/connection_notice.dart';
import '../../connection/connection_provider.dart';

/// Statuses aren't end-to-end encrypted, and the app must say so
/// (MOBILE_INTEGRATION §6).
const statusNotice = 'Not end-to-end encrypted: admins can see your status.';

/// The Status tab: the user's own statuses, then their chat partners',
/// those not seen yet first, as on WhatsApp.
class StatusScreen extends ConsumerStatefulWidget {
  const StatusScreen({super.key});

  @override
  ConsumerState<StatusScreen> createState() => _StatusScreenState();
}

class _StatusScreenState extends ConsumerState<StatusScreen> {
  @override
  void initState() {
    super.initState();
    // New ones only show when asked for: the server pushes nothing.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(statusesProvider.notifier).refresh();
    });
  }

  @override
  Widget build(BuildContext context) {
    final feed = ref.watch(statusesProvider);
    final notifier = ref.read(statusesProvider.notifier);

    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
            child: Row(
              children: [
                const AppLogo(markSize: 38),
                const SizedBox(width: 12),
                Text(
                  'Status',
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
              ],
            ),
          ),
          const ConnectionNotice(),
          Expanded(
            child: switch (feed) {
              AsyncData(:final value) => RefreshIndicator(
                onRefresh: notifier.refresh,
                child: _Feed(feed: value),
              ),
              // No answer: the notice above says so, and it loads by itself.
              AsyncError(:final error) when isUnanswered(error) => const Center(
                child: CircularProgressIndicator(),
              ),
              AsyncError(:final error) => _Message(
                icon: Icons.error_outline_rounded,
                title: "Couldn't load statuses",
                message: error.toString(),
                action: 'Try again',
                onAction: () => ref.invalidate(statusesProvider),
              ),
              _ => const Center(child: CircularProgressIndicator()),
            },
          ),
        ],
      ),
    );
  }
}

class _Feed extends ConsumerWidget {
  final StatusFeed feed;

  const _Feed({required this.feed});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (:recent, :viewed) = sortStatuses(feed.people);
    void watch(List<PersonStatus> people, int start) =>
        watchStatuses(context, people, start);

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 160),
      children: [
        _MyStatus(mine: feed.mine),
        if (recent.isNotEmpty) ...[
          const _SectionLabel('RECENT UPDATES'),
          for (var i = 0; i < recent.length; i++)
            _PersonTile(person: recent[i], onTap: () => watch(recent, i)),
        ],
        if (viewed.isNotEmpty) ...[
          const _SectionLabel('VIEWED UPDATES'),
          for (var i = 0; i < viewed.length; i++)
            _PersonTile(person: viewed[i], onTap: () => watch(viewed, i)),
        ],
        if (feed.people.isEmpty)
          const _Message(
            icon: Icons.motion_photos_on_outlined,
            title: 'No updates yet',
            message:
                'Statuses from people you chat with show up here for 24 '
                'hours.',
          ),
      ],
    );
  }
}

class _MyStatus extends ConsumerWidget {
  final List<StatusUpdate> mine;

  const _MyStatus({required this.mine});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(authProvider.select((auth) => auth.value?.user));
    final sending = ref.watch(statusesSendingProvider);
    if (me == null) return const SizedBox.shrink();
    final String subtitle;
    if (sending > 0) {
      subtitle = 'Sending…';
    } else if (mine.isEmpty) {
      subtitle = 'Tap to add a status update';
    } else {
      subtitle = formatStatusTime(mine.last.createdAt, now: clock.now());
    }

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
      leading: MyStatusPhoto(user: me, mine: mine),
      title: const Text(
        'My status',
        style: TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Row(
        children: [
          if (sending > 0) ...[
            const SizedBox.square(
              dimension: 12,
              child: CircularProgressIndicator(strokeWidth: 1.5),
            ),
            const SizedBox(width: 6),
          ],
          Flexible(child: Text(subtitle)),
        ],
      ),
      onTap: () => openMyStatus(context, ref),
    );
  }
}

/// Those with statuses not seen yet first, then the rest; the newest
/// first in each.
({List<PersonStatus> recent, List<PersonStatus> viewed}) sortStatuses(
  List<PersonStatus> people,
) {
  int newestFirst(PersonStatus a, PersonStatus b) =>
      b.latestAt.compareTo(a.latestAt);
  return (
    recent: people.where((p) => p.hasUnviewed).toList()..sort(newestFirst),
    viewed: people.where((p) => !p.hasUnviewed).toList()..sort(newestFirst),
  );
}

/// Plays [people]'s statuses, from [start]'s on.
void watchStatuses(
  BuildContext context,
  List<PersonStatus> people,
  int start,
) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => StatusViewerScreen(people: people, start: start),
  ),
);

/// Plays the status that a reply in a chat quotes, then the rest of that
/// person's, as WhatsApp does. Says so if it's gone: a reply keeps its
/// quote after the status has expired (MOBILE_INTEGRATION "Replying to a
/// status").
Future<void> watchRepliedStatus(
  BuildContext context,
  WidgetRef ref,
  StatusReply reply,
) async {
  final messenger = ScaffoldMessenger.of(context);
  void tell(String text) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), persist: false));
  final me = ref.read(authProvider).value?.user;
  final statusId = reply.statusId;
  var live = false;
  if (me != null && statusId.isNotEmpty) {
    try {
      live = await ref.read(statusesProvider.notifier).isLive(statusId);
    } on Object catch (e) {
      debugPrint('Looking for status $statusId failed: $e');
      tell("Couldn't open the status. Check your internet connection.");
      return;
    }
  }
  if (!context.mounted) return;
  final feed = ref.read(statusesProvider).value;
  final mine = reply.ownerId == me?.id;
  final person = !live || feed == null || me == null
      ? null
      : mine
      ? PersonStatus(user: me, updates: feed.mine)
      : feed.people.where((p) => p.user.id == reply.ownerId).firstOrNull;
  if (person == null || !person.updates.any((u) => u.id == statusId)) {
    return tell('This status is no longer available.');
  }
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          StatusViewerScreen(people: [person], startAt: statusId, mine: mine),
    ),
  );
}

/// Plays the user's own statuses, or asks what to post if there are none.
void openMyStatus(BuildContext context, WidgetRef ref) {
  final me = ref.read(authProvider).value?.user;
  final mine = ref.read(statusesProvider).value?.mine ?? const [];
  if (me == null) return;
  if (mine.isEmpty) {
    newStatus(context, ref);
    return;
  }
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => StatusViewerScreen(
        people: [PersonStatus(user: me, updates: mine)],
        mine: true,
      ),
    ),
  );
}

/// The user's photo: with a "+" to add a status while they have none, in
/// a ring once they have.
class MyStatusPhoto extends StatelessWidget {
  final User user;
  final List<StatusUpdate> mine;
  final double size;

  const MyStatusPhoto({
    super.key,
    required this.user,
    required this.mine,
    this.size = 52,
  });

  @override
  Widget build(BuildContext context) {
    if (mine.isNotEmpty) {
      return StatusRing(
        user: user,
        seen: [for (final _ in mine) false],
        size: size,
      );
    }
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Avatar(user: user, size: size, showOnline: false),
        Positioned(
          right: -2,
          bottom: -2,
          child: Container(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primary,
              shape: BoxShape.circle,
              border: Border.all(color: context.surface, width: 2),
            ),
            child: const Icon(Icons.add_rounded, color: Colors.white, size: 18),
          ),
        ),
      ],
    );
  }
}

class _PersonTile extends StatelessWidget {
  final PersonStatus person;
  final VoidCallback onTap;

  const _PersonTile({required this.person, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
      leading: StatusRing(
        user: person.user,
        seen: [for (final update in person.updates) update.viewed],
      ),
      title: Text(
        person.user.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(formatStatusTime(person.latestAt, now: clock.now())),
      onTap: onTap,
    );
  }
}

/// [user]'s photo in a ring with one piece per status: in colour for those
/// not [seen] yet, grey for the rest.
class StatusRing extends StatelessWidget {
  final User user;
  final List<bool> seen;
  final double size;

  const StatusRing({
    super.key,
    required this.user,
    required this.seen,
    this.size = 52,
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _RingPainter(
        seen: seen,
        fresh: Theme.of(context).colorScheme.primary,
        old: context.subtext.withValues(alpha: 0.5),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Avatar(user: user, size: size - 8, showOnline: false),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final List<bool> seen;
  final Color fresh;
  final Color old;

  _RingPainter({required this.seen, required this.fresh, required this.old});

  static const _width = 2.5;

  @override
  void paint(Canvas canvas, Size size) {
    if (seen.isEmpty) return;
    final count = seen.length;
    final gap = count > 1 ? 0.12 : 0.0;
    final sweep = (2 * pi - count * gap) / count;
    final rect = (Offset.zero & size).deflate(_width / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _width
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < count; i++) {
      paint.color = seen[i] ? old : fresh;
      final start = -pi / 2 + gap / 2 + i * (sweep + gap);
      canvas.drawArc(rect, start, sweep, false, paint);
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.fresh != fresh || old.old != this.old || !_same(old.seen, seen);

  static bool _same(List<bool> a, List<bool> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// The Status tab's buttons: a text status, or a photo one.
class StatusButtons extends ConsumerWidget {
  const StatusButtons({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        FloatingActionButton.small(
          heroTag: 'text-status',
          tooltip: 'Text status',
          onPressed: () => newTextStatus(context, ref),
          child: const Icon(Icons.edit_rounded),
        ),
        const SizedBox(height: 16),
        FloatingActionButton(
          heroTag: 'photo-status',
          tooltip: 'Photo status',
          onPressed: () => newStatus(context, ref, text: false),
          backgroundColor: Theme.of(context).colorScheme.primary,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          child: const Icon(Icons.camera_alt_rounded),
        ),
      ],
    );
  }
}

enum _NewStatus { text, camera, gallery }

/// Asks what kind of status to post: a text (unless not [text]), a photo
/// from the camera, or photos from the gallery.
Future<void> newStatus(
  BuildContext context,
  WidgetRef ref, {
  bool text = true,
}) async {
  final kind = await showModalBottomSheet<_NewStatus>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (text)
            ListTile(
              leading: const Icon(Icons.edit_rounded),
              title: const Text('Text'),
              onTap: () => Navigator.of(context).pop(_NewStatus.text),
            ),
          ListTile(
            leading: const Icon(Icons.camera_alt_outlined),
            title: const Text('Camera'),
            onTap: () => Navigator.of(context).pop(_NewStatus.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Gallery'),
            onTap: () => Navigator.of(context).pop(_NewStatus.gallery),
          ),
        ],
      ),
    ),
  );
  if (kind == null || !context.mounted) return;
  switch (kind) {
    case _NewStatus.text:
      return newTextStatus(context, ref);
    case _NewStatus.camera || _NewStatus.gallery:
      return _newPhotoStatus(context, ref, camera: kind == _NewStatus.camera);
  }
}

/// Writes a text status and posts it.
Future<void> newTextStatus(BuildContext context, WidgetRef ref) async {
  final notifier = ref.read(statusesProvider.notifier);
  if (!_hasRoom(context, ref)) return;
  await _reachContacts(context, ref);
  if (!context.mounted) return;
  final status = await Navigator.of(context).push<TextStatus>(
    MaterialPageRoute(builder: (_) => const TextStatusScreen()),
  );
  if (status == null || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  try {
    await notifier.postText(
      status.text,
      background: status.background,
      look: status.look?.id,
      font: status.font.id,
    );
  } on ApiException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
  }
}

/// Only the user's contacts see a status (MOBILE_INTEGRATION §6): asks to
/// read the address book if needed, so the server knows who they are.
/// Says so if the user doesn't allow it; the status can still go.
Future<void> _reachContacts(BuildContext context, WidgetRef ref) async {
  final messenger = ScaffoldMessenger.of(context);
  if (await ref.read(contactsSyncProvider).allow()) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      const SnackBar(
        content: Text(
          'Only your contacts see your status. Allow ChatWBee to read your '
          'contacts so they can.',
        ),
      ),
    );
}

/// How many more statuses the user can post now.
int _room(WidgetRef ref) =>
    StatusRepository.maxLive -
    (ref.read(statusesProvider).value?.mine.length ?? 0) -
    ref.read(statusesSendingProvider);

bool _hasRoom(BuildContext context, WidgetRef ref) {
  if (_room(ref) > 0) return true;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      const SnackBar(
        content: Text(
          'You can have up to ${StatusRepository.maxLive} statuses at a '
          'time.',
        ),
      ),
    );
  return false;
}

/// A photo from a chat, [bytes], posted as a status with a caption the
/// user may add first, as WhatsApp's "Add to status" does. Whether it was.
Future<bool> postPhotoAsStatus(
  BuildContext context,
  WidgetRef ref,
  Uint8List bytes, {
  String name = 'photo.jpg',
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final notifier = ref.read(statusesProvider.notifier);
  void tell(String message) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));

  if (!_hasRoom(context, ref)) return false;
  try {
    StatusRepository.checkStatusPhoto(bytes);
  } on ApiException catch (e) {
    tell(e.message);
    return false;
  }
  await _reachContacts(context, ref);
  if (!context.mounted) return false;
  final chosen = await Navigator.of(context).push<List<MediaToSend>>(
    MaterialPageRoute(
      builder: (_) => MediaPreviewScreen(
        items: [
          PickedAttachment(
            name: name,
            kind: AttachmentKind.image,
            size: bytes.length,
            bytes: bytes,
          ),
        ],
        maxItems: 1,
        captionLimit: StatusRepository.maxText,
        notice: statusNotice,
      ),
    ),
  );
  final photo = chosen?.firstOrNull;
  if (photo == null) return false;
  try {
    await notifier.postPhoto(
      await photo.media.read(),
      caption: photo.caption.trim(),
    );
  } on ApiException catch (e) {
    tell(e.message);
    return false;
  }
  tell('Added to your status');
  return true;
}

/// Takes a photo, or picks some, and posts each as a status with its own
/// caption.
Future<void> _newPhotoStatus(
  BuildContext context,
  WidgetRef ref, {
  required bool camera,
}) async {
  if (!_hasRoom(context, ref)) return;
  await _reachContacts(context, ref);
  if (!context.mounted) return;
  final auth = ref.read(authProvider.notifier);
  final notifier = ref.read(statusesProvider.notifier);
  final messenger = ScaffoldMessenger.of(context);
  final room = _room(ref);

  void tell(String message) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));

  /// Picks up to [room] photos, leaving out those that can't be posted.
  Future<List<PickedAttachment>> pick(int room, {bool camera = false}) async {
    // Pickers take the app to the background: don't lock meanwhile.
    final files = await auth.keepUnlockedWhile(
      () async => camera
          ? [
              ?await ImagePicker().pickImage(
                source: ImageSource.camera,
                imageQuality: 85,
                maxWidth: 2560,
                maxHeight: 2560,
              ),
            ]
          : await ImagePicker().pickMultiImage(
              imageQuality: 85,
              maxWidth: 2560,
              maxHeight: 2560,
              limit: room,
            ),
    );
    final picked = <PickedAttachment>[];
    String? problem;
    for (final file in files.take(room)) {
      final bytes = await file.readAsBytes();
      try {
        StatusRepository.checkStatusPhoto(bytes);
      } on ApiException catch (e) {
        problem = e.message;
        continue;
      }
      picked.add(
        PickedAttachment(
          name: file.name,
          kind: AttachmentKind.image,
          size: bytes.length,
          bytes: bytes,
        ),
      );
    }
    if (problem != null) tell(problem);
    return picked;
  }

  final picked = await pick(room, camera: camera);
  if (picked.isEmpty || !context.mounted) return;
  final chosen = await Navigator.of(context).push<List<MediaToSend>>(
    MaterialPageRoute(
      builder: (_) => MediaPreviewScreen(
        items: picked,
        maxItems: room,
        addMore: (room) => pick(room),
        captionLimit: StatusRepository.maxText,
        notice: statusNotice,
      ),
    ),
  );
  for (final photo in chosen ?? const <MediaToSend>[]) {
    try {
      await notifier.postPhoto(
        await photo.media.read(),
        caption: photo.caption.trim(),
      );
    } on ApiException catch (e) {
      tell(e.message);
      return;
    }
  }
}

class _SectionLabel extends StatelessWidget {
  final String label;

  const _SectionLabel(this.label);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
      child: Text(
        label,
        style: TextStyle(
          color: context.subtext,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.1,
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final String? action;
  final VoidCallback? onAction;

  const _Message({
    required this.icon,
    required this.title,
    required this.message,
    this.action,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 48, 32, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 48, color: context.subtext),
          const SizedBox(height: 16),
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(color: context.subtext, height: 1.4),
          ),
          if (action case final action?) ...[
            const SizedBox(height: 12),
            TextButton(onPressed: onAction, child: Text(action)),
          ],
        ],
      ),
    );
  }
}
