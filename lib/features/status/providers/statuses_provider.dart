import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;

import '../../../core/network/api_client.dart';
import '../../../core/utils/data_image.dart';
import '../../../data/models/models.dart';
import '../../../data/models/status_models.dart';
import '../../../data/repositories/chat_repository.dart';
import '../../../data/repositories/status_repository.dart';
import '../../auth/providers/auth_provider.dart';
import '../../auth/providers/unlocked_data.dart';
import '../../chats/providers/chats_provider.dart';

/// The live statuses: the user's own and their chat partners'
/// (MOBILE_INTEGRATION §6). Fetched when the Status tab opens, on
/// pull-to-refresh and when the app comes back; the server pushes nothing
/// for them.
///
/// Each one goes as soon as its time is up, even on screen. Photos are only
/// kept in memory, and forgotten then too, and when the app is locked.
class StatusesNotifier extends AsyncNotifier<StatusFeed>
    with UnlockedData<StatusFeed> {
  StatusRepository get _repository => ref.read(statusRepositoryProvider);

  Timer? _expiry;
  final _photos = <String, Future<Uint8List>>{};
  final _loaded = <String, Uint8List>{};

  @override
  StatusFeed get nothing => StatusFeed.none;

  @override
  Future<StatusFeed> build() {
    ref.onDispose(_forgetAll);
    return super.build();
  }

  @override
  Future<StatusFeed> fetch() async {
    final asked = session;
    final feed = await _repository.fetch();
    return isStill(asked) ? _keep(feed) : feed;
  }

  /// Nothing says when there are new ones, so those on their way are the
  /// latest.
  @override
  Future<void> refresh() async {
    if (!state.isLoading) await super.refresh();
  }

  Future<void> postText(
    String text, {
    int? background,
    String? look,
    String? font,
  }) => _post(
    () => _repository.postText(
      text,
      background: background,
      look: look,
      font: font,
    ),
  );

  Future<void> postPhoto(Uint8List bytes, {String? caption}) =>
      _post(() => _repository.postPhoto(bytes, caption: caption));

  Future<void> _post(Future<StatusUpdate?> Function() send) async {
    final asked = session;
    final sending = ref.read(statusesSendingProvider.notifier)..change(1);
    try {
      final update = await send();
      if (!isStill(asked)) return;
      final feed = state.value;
      if (update == null || feed == null) return await refresh();
      show(feed.withMine(update));
    } finally {
      sending.change(-1);
    }
  }

  /// Whether [statusId] is still live. Asks the server again if it isn't
  /// listed, as it may be newer than the list. Throws if the server can't
  /// be asked.
  Future<bool> isLive(String statusId) async {
    bool listed() => state.value?.find(statusId) != null;
    final asked = session;
    try {
      await future; // fetched the first time
    } on Object {
      // Asked again below.
    }
    if (listed()) return true;
    final feed = await fetch();
    if (!isStill(asked)) return false;
    show(feed);
    return listed();
  }

  /// Someone else's status was shown. Once is enough.
  Future<void> markViewed(String statusId) async {
    final feed = state.value;
    final update = feed?.find(statusId);
    if (feed == null || update == null || update.viewed) return;
    if (feed.isMine(statusId)) return;
    show(feed.map((u) => u.id == statusId ? u.copyWith(viewed: true) : u));
    try {
      await _repository.markViewed(statusId);
    } on ApiException catch (e) {
      _goneIf404(statusId, e);
      if (e.statusCode != 404) debugPrint('Marking a status seen failed: $e');
    }
  }

  /// A photo status's picture, downloaded once.
  Future<Uint8List> photo(String statusId) =>
      _photos.putIfAbsent(statusId, () async {
        final asked = session;
        try {
          final bytes = await _repository.photo(statusId);
          if (isStill(asked) && state.value?.find(statusId) != null) {
            _loaded[statusId] = bytes;
          }
          return bytes;
        } on Object catch (e) {
          // Tried again next time it shows.
          _photos.remove(statusId);
          if (e is ApiException) _goneIf404(statusId, e);
          rethrow;
        }
      });

  /// Answers [ownerId]'s status [update] with [text]: a message in the chat
  /// with them that quotes it, encrypted like any other. Trying again with
  /// the same [messageId] never sends it twice.
  Future<void> reply(
    StatusUpdate update,
    String text, {
    required String ownerId,
    required String messageId,
  }) async {
    final asked = session;
    final myId = ref.read(authProvider).value?.user.id;
    final chats = ref.read(chatRepositoryProvider);
    final photo = _loaded[update.id];
    final thumbnail = photo == null
        ? null
        : await compute(statusThumbnail, photo);
    final chatId = await chats.openChat(ownerId);
    final sent = await chats.send(
      chatId,
      Message(
        id: messageId,
        text: text,
        time: clock.now(),
        isMe: true,
        status: MessageStatus.sending,
        senderId: myId,
        statusReply: StatusReply(
          statusId: update.id,
          ownerId: ownerId,
          isPhoto: update.isPhoto,
          text: update.text,
          thumbnail: thumbnail,
        ),
      ),
    );
    if (isStill(asked)) {
      ref.read(chatsProvider.notifier).showLastMessage(chatId, sent);
    }
  }

  /// Who has seen one of the user's statuses.
  Future<List<StatusViewer>> viewers(String statusId) async {
    try {
      final seen = await _repository.viewers(statusId);
      final feed = shown;
      if (feed != null) {
        show(
          feed.map(
            (u) => u.id == statusId ? u.copyWith(viewCount: seen.count) : u,
          ),
        );
      }
      return seen.viewers;
    } on ApiException catch (e) {
      _goneIf404(statusId, e);
      rethrow;
    }
  }

  /// Deletes one of the user's own statuses now.
  Future<void> delete(String statusId) async {
    try {
      await _repository.delete(statusId);
    } on ApiException catch (e) {
      if (e.statusCode != 404) rethrow;
    }
    if (ref.mounted) remove(statusId);
  }

  /// A `404`: it expired, was deleted, or can't be seen any more.
  void _goneIf404(String statusId, ApiException e) {
    if (e.statusCode == 404 && ref.mounted) remove(statusId);
  }

  void remove(String statusId) {
    final feed = state.value;
    if (feed != null) show(feed.without(statusId));
  }

  @override
  void show(StatusFeed value) {
    if (ref.mounted) super.show(_keep(value));
  }

  /// [feed] without the ones whose time is up, and their photos forgotten.
  /// Checks again when the next one's is.
  StatusFeed _keep(StatusFeed feed) {
    final live = feed.liveAt(clock.now());
    for (final statusId in {..._photos.keys, ..._loaded.keys}) {
      if (live.find(statusId) == null) _forget(statusId);
    }
    _expiry?.cancel();
    final next = live.nextExpiry;
    if (next != null) {
      _expiry = Timer(next.difference(clock.now()), () {
        final feed = shown;
        if (feed != null) show(feed);
      });
    }
    return live;
  }

  void _forget(String statusId) {
    _photos.remove(statusId);
    final bytes = _loaded.remove(statusId);
    if (bytes != null) {
      PaintingBinding.instance.imageCache.evict(MemoryImage(bytes));
    }
  }

  void _forgetAll() {
    _expiry?.cancel();
    for (final statusId in {..._photos.keys, ..._loaded.keys}) {
      _forget(statusId);
    }
  }
}

/// A photo status as a small JPEG, for the message that answers it; `null`
/// if it isn't a picture. Slow for a big photo: run it with `compute`.
Uint8List? statusThumbnail(Uint8List photo) {
  try {
    final image = img.decodeImage(photo);
    if (image == null) return null;
    final small = onWhite(
      pictureWithin(img.bakeOrientation(image), StatusReply.thumbnailSide),
    )..exif = img.ExifData(); // not where it was taken
    return img.encodeJpg(small, quality: 70);
  } on Object {
    return null;
  }
}

final statusesProvider = AsyncNotifierProvider<StatusesNotifier, StatusFeed>(
  StatusesNotifier.new,
);

/// How many statuses are on their way up.
class StatusesSendingNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void change(int by) => state += by;
}

final statusesSendingProvider = NotifierProvider<StatusesSendingNotifier, int>(
  StatusesSendingNotifier.new,
);
