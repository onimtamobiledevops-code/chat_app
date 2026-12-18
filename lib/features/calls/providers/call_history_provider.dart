import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/call_models.dart';
import '../../../data/repositories/calls_repository.dart';
import '../../auth/providers/unlocked_data.dart';
import 'call_provider.dart';

/// The Calls tab: recent calls, newest first, a page at a time.
class CallHistory {
  final List<CallLogEntry> calls;
  final int? nextCursor;
  final bool loadingMore;

  const CallHistory(this.calls, {this.nextCursor, this.loadingMore = false});

  bool get hasMore => nextCursor != null;
}

class CallHistoryNotifier extends AsyncNotifier<CallHistory>
    with UnlockedData<CallHistory> {
  static const pageSize = 30;

  CallsRepository get _calls => ref.read(callsRepositoryProvider);

  /// Calls deleted, or being deleted: kept out of what the server says
  /// meanwhile, which may be from before.
  final _gone = <String>{};

  List<CallLogEntry> _without(Iterable<CallLogEntry> calls) => [
    for (final call in calls)
      if (!_gone.contains(call.callId)) call,
  ];

  @override
  CallHistory get nothing => const CallHistory([]);

  @override
  Future<CallHistory> build() {
    // A call that just ended joins the list.
    ref.listen(callProvider.select((call) => call?.phase), (before, phase) {
      if (before != null && before != CallPhase.ended && !_isLive(phase)) {
        refresh();
      }
    });
    return super.build();
  }

  @override
  Future<CallHistory> fetch() async {
    final page = await _calls.history(limit: pageSize);
    return CallHistory(_without(page.calls), nextCursor: page.nextCursor);
  }

  static bool _isLive(CallPhase? phase) =>
      phase != null && phase != CallPhase.ended;

  Future<void> loadMore() async {
    final current = state.value;
    final cursor = current?.nextCursor;
    if (current == null || cursor == null || current.loadingMore) return;
    final asked = session;
    show(CallHistory(current.calls, nextCursor: cursor, loadingMore: true));
    try {
      final page = await _calls.history(limit: pageSize, before: cursor);
      if (!isStill(asked)) return;
      // As it is now: some may have been deleted meanwhile.
      final now = shown ?? current;
      final seen = {for (final call in now.calls) call.callId};
      show(
        CallHistory([
          ..._without(now.calls),
          for (final call in _without(page.calls))
            if (!seen.contains(call.callId)) call,
        ], nextCursor: page.nextCursor),
      );
    } on Object {
      if (isStill(asked)) {
        show(CallHistory((shown ?? current).calls, nextCursor: cursor));
      }
      rethrow;
    }
  }

  /// Takes [callIds] off the user's Recents, on all their devices
  /// (MOBILE_INTEGRATION §11 "Deleting calls from Recents"), as few
  /// requests as can be. They go from the list at once; those that couldn't
  /// be deleted come back in their place, and are returned.
  Future<List<String>> delete(Iterable<String> callIds) async {
    final ids = [
      for (final id in callIds.toSet())
        if (!_gone.contains(id)) id,
    ];
    if (ids.isEmpty) return const [];
    final asked = session;
    final before = shown;
    final taken = [
      for (final call in before?.calls ?? const <CallLogEntry>[])
        if (ids.contains(call.callId)) call,
    ];
    _gone.addAll(ids);
    if (before != null) {
      show(
        CallHistory(
          _without(before.calls),
          nextCursor: before.nextCursor,
          loadingMore: before.loadingMore,
        ),
      );
    }
    final failed = <String>[];
    for (var i = 0; i < ids.length; i += CallsRepository.deleteAtOnce) {
      final some = ids.sublist(
        i,
        math.min(i + CallsRepository.deleteAtOnce, ids.length),
      );
      try {
        await _calls.deleteHistory(some);
      } on Object catch (e) {
        debugPrint('Deleting ${some.length} calls failed: $e');
        failed.addAll(some);
      }
    }
    if (failed.isEmpty) return const [];
    _gone.removeAll(failed);
    final now = shown;
    if (isStill(asked) && now != null) {
      final calls = [...now.calls];
      for (final call in taken) {
        if (!failed.contains(call.callId)) continue;
        if (calls.any((c) => c.callId == call.callId)) continue;
        // Newest first.
        final at = calls.indexWhere((c) => c.time.isBefore(call.time));
        calls.insert(at < 0 ? calls.length : at, call);
      }
      show(
        CallHistory(
          calls,
          nextCursor: now.nextCursor,
          loadingMore: now.loadingMore,
        ),
      );
    }
    return failed;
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
