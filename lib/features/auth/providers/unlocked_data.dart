import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'auth_provider.dart';

/// Something the server tells an unlocked app: the chats, calls, statuses...
///
/// After a wrong PIN the server answers everything with nothing, and
/// nothing from before may show (MOBILE_INTEGRATION §3). The app can't know
/// that the PIN was wrong, so this is forgotten whenever the app is locked
/// or unlocked, and fetched again: until the server answers, however slowly,
/// or if it doesn't, there's only [nothing].
///
/// An answer asked for before that may come after it, and mustn't show. So
/// whoever waits for one takes [session] first, and only shows the answer if
/// it [isStill] that one.
mixin UnlockedData<T> on AsyncNotifier<T> {
  /// What there is until the server has answered.
  T get nothing;

  /// Asks the server.
  Future<T> fetch();

  /// Another one each time the app is locked or unlocked.
  int get session => ref.read(appSessionProvider);

  bool isStill(int session) => ref.mounted && session == this.session;

  bool get _isOpen => ref.read(authProvider).value?.canUseApp ?? false;

  @override
  Future<T> build() async {
    ref.watch(appSessionProvider);
    if (!ref.isFirstBuild) {
      // Riverpod keeps the last value while it loads, and if that fails.
      state = AsyncData(nothing);
      state = AsyncLoading<T>();
    }
    return _isOpen ? fetch() : nothing;
  }

  /// Fetches it again, keeping what's shown meanwhile.
  Future<void> refresh() async {
    if (!_isOpen) return;
    if (state.hasError) return ref.invalidateSelf();
    final asked = session;
    if (state.isLoading) {
      // On its way, but maybe asked for before what's new now.
      try {
        await future;
      } on Object {
        return; // It shows why, and offers to try again.
      }
      if (!isStill(asked)) return;
    }
    try {
      final value = await fetch();
      if (isStill(asked)) show(value);
    } on Object catch (e) {
      debugPrint('Refreshing $runtimeType failed: $e');
    }
  }

  /// Shows [value]. After waiting for the server, see above.
  void show(T value) {
    if (ref.mounted) state = AsyncData(value);
  }

  /// What's shown now, if anything: after waiting for the server, too.
  T? get shown => ref.mounted ? state.value : null;
}
