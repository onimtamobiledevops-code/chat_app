import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/call_models.dart';
import '../../../data/repositories/calls_repository.dart';
import 'call_provider.dart';

/// The Calls tab: recent calls, newest first, a page at a time.
class CallHistory {
  final List<CallLogEntry> calls;
  final int? nextCursor;
  final bool loadingMore;

  const CallHistory(this.calls, {this.nextCursor, this.loadingMore = false});

  bool get hasMore => nextCursor != null;
}

class CallHistoryNotifier extends AsyncNotifier<CallHistory> {
  static const pageSize = 30;

  CallsRepository get _calls => ref.read(callsRepositoryProvider);

  @override
  Future<CallHistory> build() async {
    // A call that just ended joins the list.
    ref.listen(callProvider.select((call) => call?.phase), (before, phase) {
      if (before != null && before != CallPhase.ended && !_isLive(phase)) {
        refresh();
      }
    });
    final page = await _calls.history(limit: pageSize);
    return CallHistory(page.calls, nextCursor: page.nextCursor);
  }

  static bool _isLive(CallPhase? phase) =>
      phase != null && phase != CallPhase.ended;

  Future<void> refresh() async {
    try {
      final page = await _calls.history(limit: pageSize);
      state = AsyncData(CallHistory(page.calls, nextCursor: page.nextCursor));
    } on Object catch (e, stack) {
      if (!state.hasValue) state = AsyncError(e, stack);
    }
  }

  Future<void> loadMore() async {
    final current = state.value;
    final cursor = current?.nextCursor;
    if (current == null || cursor == null || current.loadingMore) return;
    state = AsyncData(
      CallHistory(current.calls, nextCursor: cursor, loadingMore: true),
    );
    try {
      final page = await _calls.history(limit: pageSize, before: cursor);
      final seen = {for (final call in current.calls) call.callId};
      state = AsyncData(
        CallHistory([
          ...current.calls,
          for (final call in page.calls)
            if (!seen.contains(call.callId)) call,
        ], nextCursor: page.nextCursor),
      );
    } on Object {
      state = AsyncData(CallHistory(current.calls, nextCursor: cursor));
      rethrow;
    }
  }
}

final callHistoryProvider =
    AsyncNotifierProvider<CallHistoryNotifier, CallHistory>(
      CallHistoryNotifier.new,
    );

/// A group's running call, for the chat's "Join" banner. Call pushes for
/// the chat read it again.
final activeCallProvider = FutureProvider.autoDispose.family<CallInfo?, String>(
  (ref, chatId) async {
    try {
      final call = await ref.read(callsRepositoryProvider).activeCall(chatId);
      return call != null && call.isLive ? call : null;
    } on Object {
      return null;
    }
  },
);
