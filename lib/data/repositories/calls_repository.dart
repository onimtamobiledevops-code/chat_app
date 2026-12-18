import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../models/call_models.dart';

/// Voice and video calls over LiveKit (MOBILE_INTEGRATION §11). The server
/// rings everyone and hands out LiveKit room tokens; the media goes
/// through LiveKit.
class CallsRepository {
  CallsRepository(this._api, {void Function(bool available)? onAvailability})
    : _onAvailability = onAvailability;

  final ApiClient _api;

  /// Told whether the server took a call request (`true`) or said calling
  /// isn't set up there (`false`, a 503).
  final void Function(bool available)? _onAvailability;

  static const _unavailable = ApiException(
    "Calls aren't available right now. Please try again later.",
    statusCode: 503,
    code: 'calling_disabled',
  );

  /// Rings every other member of the chat. If a call is already running in
  /// the chat (a group call, or both people calling at once), joins it.
  Future<CallJoin> start(String chatId, CallType type) async {
    try {
      return CallJoin.fromJson(
        await _guard(
          () => _api.post(
            '/calls/start',
            body: {'chatId': chatId, 'callType': type.name},
          ),
        ),
      );
    } on ApiException catch (e) {
      final running = e.body['callId'];
      if (e.statusCode == 409 && running is String && running.isNotEmpty) {
        return join(running);
      }
      rethrow;
    }
  }

  /// Tells the caller this device is ringing. `false` if the call is over.
  Future<bool> ringing(String callId) async {
    final body = await _api.post('/calls/${pathSegment(callId)}/ringing');
    return body['acknowledged'] != false;
  }

  /// Answers a ringing call, or joins a group call that's running.
  Future<CallJoin> join(String callId) async => CallJoin.fromJson(
    await _guard(() => _api.post('/calls/${pathSegment(callId)}/join')),
    wasRunning: true,
  );

  Future<void> decline(String callId) =>
      _guard(() => _api.post('/calls/${pathSegment(callId)}/decline'));

  /// Leaves the call; it ends once the last person has left. Returns
  /// whether the call has ended.
  Future<bool> end(String callId, {String reason = 'hangup'}) async {
    final body = await _guard(
      () => _api.post(
        '/calls/${pathSegment(callId)}/end',
        body: {'reason': reason},
      ),
    );
    return body['ended'] == true || body['alreadyEnded'] == true;
  }

  /// For the admin call log: this phone muted or unmuted its microphone,
  /// or turned its camera on or off.
  Future<void> activity(String callId, CallActivity event) => _api.post(
    '/calls/${pathSegment(callId)}/activity',
    body: {'event': event.event},
  );

  /// Rings [userId] into the call, which becomes a group call.
  Future<void> invite(String callId, String userId) => _guard(
    () => _api.post(
      '/calls/${pathSegment(callId)}/invite',
      body: {'userId': userId},
    ),
  );

  Future<(CallInfo, List<CallParticipantInfo>)> details(String callId) async {
    final body = await _api.get('/calls/${pathSegment(callId)}');
    return (
      CallInfo.fromJson((body['call'] as Map).cast()),
      [
        for (final participant in body['participants'] as List? ?? const [])
          CallParticipantInfo.fromJson((participant as Map).cast()),
      ],
    );
  }

  /// Recent calls, newest first. [before] is the previous page's cursor.
  Future<CallHistoryPage> history({int limit = 30, int? before}) async {
    final query = {'limit': '$limit', 'before': ?before?.toString()};
    final body = await _api.get(
      Uri(path: '/calls/history', queryParameters: query).toString(),
    );
    return CallHistoryPage(
      [
        for (final call in body['calls'] as List? ?? const [])
          CallLogEntry.fromJson((call as Map).cast()),
      ],
      nextCursor: body['hasMore'] == true
          ? (body['nextCursor'] as num?)?.toInt()
          : null,
    );
  }

  /// Most calls [deleteHistory] takes at once.
  static const deleteAtOnce = 200;

  /// Takes [callIds] off this user's Recents, on every device; the others
  /// in the calls keep theirs (MOBILE_INTEGRATION §11 "Deleting calls from
  /// Recents"). At most [deleteAtOnce]. Returns how many went.
  Future<int> deleteHistory(List<String> callIds) async {
    assert(callIds.isNotEmpty && callIds.length <= deleteAtOnce);
    final body = await _api.post(
      '/calls/history/delete',
      body: {'callIds': callIds},
    );
    return (body['deleted'] as num?)?.toInt() ?? 0;
  }

  /// The chat's ringing or ongoing call, if any.
  Future<CallInfo?> activeCall(String chatId) async {
    final body = await _api.get('/chats/${pathSegment(chatId)}/active-call');
    final call = body['call'];
    if (body['active'] != true || call is! Map) return null;
    return CallInfo.fromJson(call.cast());
  }

  /// Turns "calling is switched off" (503) into a message people get, and
  /// says whether calling works.
  Future<Map<String, dynamic>> _guard(
    Future<Map<String, dynamic>> Function() request,
  ) async {
    try {
      final body = await request();
      _onAvailability?.call(true);
      return body;
    } on ApiException catch (e) {
      if (e.statusCode == 503) {
        _onAvailability?.call(false);
        throw _unavailable;
      }
      rethrow;
    }
  }
}

/// Whether the server takes calls. A 503 from a call request means calling
/// isn't set up there (MOBILE_INTEGRATION §15): call buttons hide, and come
/// back after [checkAgainAfter] in case it is by then.
class CallingAvailable extends Notifier<bool> {
  static const checkAgainAfter = Duration(minutes: 30);

  Timer? _again;

  @override
  bool build() {
    ref.onDispose(() => _again?.cancel());
    return true;
  }

  void report(bool available) {
    _again?.cancel();
    if (!available) _again = Timer(checkAgainAfter, () => state = true);
    state = available;
  }
}

final callingAvailableProvider = NotifierProvider<CallingAvailable, bool>(
  CallingAvailable.new,
);

final callsRepositoryProvider = Provider<CallsRepository>(
  (ref) => CallsRepository(
    ref.watch(apiClientProvider),
    onAvailability: (available) =>
        ref.read(callingAvailableProvider.notifier).report(available),
  ),
);
