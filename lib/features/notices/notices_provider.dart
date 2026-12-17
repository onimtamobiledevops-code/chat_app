import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../data/models/notice_models.dart';
import '../realtime/realtime.dart';

/// The notices switched on for this platform, newest first. They're the
/// same for everyone, so they stay through locking and logging out.
class NoticesNotifier extends Notifier<List<AppNotice>> {
  int _asked = 0;
  int _answered = 0;

  @override
  List<AppNotice> build() => const [];

  /// Asks the server again. A notice it no longer returns was switched
  /// off. Offline, or when the server is in trouble, what was there stays:
  /// a notice about maintenance is needed most then.
  Future<void> refresh() async {
    final asked = ++_asked;
    final Map<String, dynamic> answer;
    try {
      answer = await ref
          .read(apiClientProvider)
          .get('/notices?platform=$_platform', authenticated: false);
    } on Object catch (e) {
      debugPrint('Notices not refreshed: $e');
      return;
    }
    // Slower than one asked for later, or not the server's own answer,
    // e.g. a Wi-Fi sign-in page.
    if (!ref.mounted || asked < _answered || answer['notices'] is! List) {
      return;
    }
    _answered = asked;
    final notices = AppNotice.listFrom(answer);
    if (!listEquals(notices, state)) state = notices;
  }

  static String get _platform =>
      defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android';
}

final noticesProvider = NotifierProvider<NoticesNotifier, List<AppNotice>>(
  NoticesNotifier.new,
);

/// The notices as they were when last opened: their icon stops blinking
/// until one changes or another comes. One switched off is forgotten, so
/// it blinks again when switched back on.
class OpenedNotices extends Notifier<Set<AppNotice>> {
  @override
  Set<AppNotice> build() {
    ref.listen(
      noticesProvider,
      (_, notices) => state = state.intersection(notices.toSet()),
    );
    return const {};
  }

  void add(Iterable<AppNotice> notices) => state = {...state, ...notices};
}

final openedNoticesProvider = NotifierProvider<OpenedNotices, Set<AppNotice>>(
  OpenedNotices.new,
);

/// Goes up each time an admin changes the notices, from 0 when this is
/// first watched.
final noticeChangesProvider = StreamProvider.autoDispose<int>((ref) {
  final realtime = ref.watch(realtimeProvider).value;
  return realtime == null ? Stream.value(0) : realtime.noticeChanges();
});
