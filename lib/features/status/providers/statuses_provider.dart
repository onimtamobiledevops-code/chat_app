import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../data/models/status_models.dart';
import '../../../data/repositories/status_repository.dart';
import '../../auth/providers/auth_provider.dart';

/// The live statuses: the user's own and their chat partners'
/// (MOBILE_INTEGRATION §6). Fetched when the Status tab opens, on
/// pull-to-refresh and when the app comes back; the server pushes nothing
/// for them.
///
/// Each one goes as soon as its time is up, even on screen. Photos are only
/// kept in memory, and forgotten then too, and on logout.
class StatusesNotifier extends AsyncNotifier<StatusFeed> {
  StatusRepository get _repository => ref.read(statusRepositoryProvider);

  Timer? _expiry;
  final _photos = <String, Future<Uint8List>>{};
  final _loaded = <String, Uint8List>{};

  @override
  Future<StatusFeed> build() async {
    ref.onDispose(_forgetAll);
    final repository = ref.watch(statusRepositoryProvider);
    final userId = await ref.watch(
      authProvider.selectAsync((account) => account?.user.id),
    );
    if (userId == null) return StatusFeed.none;
    final feed = await repository.fetch();
    return ref.mounted ? _keep(feed) : feed;
  }

  /// Fetches them again, keeping the ones shown meanwhile.
  Future<void> refresh() async {
    if (!state.hasValue) {
      if (!state.isLoading) ref.invalidateSelf();
      return;
    }
    try {
      final feed = await _repository.fetch();
      if (ref.mounted) _show(feed);
    } on Object catch (e) {
      debugPrint('Refreshing statuses failed: $e');
    }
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
    final sending = ref.read(statusesSendingProvider.notifier)..change(1);
    try {
      final update = await send();
      if (!ref.mounted) return;
      final feed = state.value;
      if (update == null || feed == null) return await refresh();
      _show(feed.withMine(update));
    } finally {
      sending.change(-1);
    }
  }

  /// Someone else's status was shown. Once is enough.
  Future<void> markViewed(String statusId) async {
    final feed = state.value;
    final update = feed?.find(statusId);
    if (feed == null || update == null || update.viewed) return;
    if (feed.isMine(statusId)) return;
    _show(feed.map((u) => u.id == statusId ? u.copyWith(viewed: true) : u));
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
        try {
          final bytes = await _repository.photo(statusId);
          if (ref.mounted && state.value?.find(statusId) != null) {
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

  /// Who has seen one of the user's statuses.
  Future<List<StatusViewer>> viewers(String statusId) async {
    try {
      final seen = await _repository.viewers(statusId);
      final feed = state.value;
      if (ref.mounted && feed != null) {
        _show(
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
    if (feed != null) _show(feed.without(statusId));
  }

  void _show(StatusFeed feed) => state = AsyncData(_keep(feed));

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
        final feed = state.value;
        if (ref.mounted && feed != null) _show(feed);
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
