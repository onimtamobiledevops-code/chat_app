import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';

import '../../../core/network/api_client.dart';
import '../../../core/notifications/push_notification_service.dart';
import '../../../data/models/call_models.dart';
import '../../../data/repositories/calls_repository.dart';
import '../../../data/sources/session_storage.dart';
import 'call_alerts.dart';

/// App in the background or closed (see `onBackgroundPush` in main.dart):
/// stops ringing when the call is over or answered elsewhere. Android,
/// where FCM runs this in its own isolate, also rings for an incoming
/// call; iOS rings from the VoIP push in AppDelegate instead.
Future<void> handleBackgroundCallPush(PushEvent event) async {
  if (Platform.isAndroid) return (_ringing ??= _start()).onPush(event);
  // iOS runs this in the app's isolate, whose CallKitAlerts has the events.
  final callId = event.data['callId'];
  if (callId == null || callId.isEmpty) return;
  if (const {'22', '23', '25', '27'}.contains(event.data['msg_type'])) {
    await FlutterCallkitIncoming.endCall(callId);
  }
}

BackgroundRinging? _ringing;

BackgroundRinging _start() {
  final ringing = BackgroundRinging(CallKitAlerts(), () async {
    final session = await SessionStorage().readSession();
    if (session == null) return null;
    return CallsRepository(ApiClient()..token = session.token);
  });
  final port = ReceivePort()
    ..listen((callId) => ringing.takenOver(callId as String));
  RingingHandover.register(port.sendPort);
  return ringing;
}

/// Android, in FCM's isolate: rings for calls that come while the app is in
/// the background or closed, and tells the server when the user declines
/// one. The app may not be running, or not know the call.
class BackgroundRinging {
  BackgroundRinging(this._alerts, this._calls) {
    _alerts.actions.listen(_onAction);
  }

  final CallAlerts _alerts;

  /// The calls API as the signed-in user; `null` when signed out.
  final Future<CallsRepository?> Function() _calls;

  /// Rung from here, and neither answered nor over yet.
  final _live = <String>{};

  /// When calls stopped ringing here. The server repeats the push of a call
  /// that rings: one still on its way mustn't ring again.
  final _over = <String, DateTime>{};

  static const _rememberFor = Duration(minutes: 1);
  static const _declineTries = 3;

  Future<void> onPush(PushEvent event) async {
    final callId = event.data['callId'];
    if (callId == null || callId.isEmpty) return;
    switch (event.data['msg_type']) {
      case '20':
        final call = IncomingCall.fromPush(event.data);
        if (call == null || _isOver(callId) || _live.contains(callId)) return;
        for (final shown in await _alerts.active()) {
          if (shown.callId == callId) return;
        }
        _live.add(callId);
        await _alerts.ring(call);
        // Not awaited: FCM holds back the next push until this returns.
        unawaited(_watch(callId));
      case '22' || '27':
        await _stop(callId, missed: false);
      case '23' || '25':
        await _stop(callId, missed: true);
    }
  }

  /// The app's isolate answers or ends the call itself: what the system UI
  /// says next isn't the user declining.
  void takenOver(String callId) => _forget(callId);

  void _onAction(CallAction action) {
    final callId = action.callId;
    if (!_live.contains(callId)) return;
    switch (action) {
      case CallDeclined():
        _forget(callId);
        unawaited(_decline(callId));
      case CallAccepted() || CallHungUp() || CallTimedOut():
        _forget(callId);
      default:
        break;
    }
  }

  Future<void> _decline(String callId) async {
    for (var attempt = 1; ; attempt++) {
      try {
        await (await _calls())?.decline(callId);
        return;
      } on Object catch (e) {
        debugPrint('Declining $callId failed: $e');
        final status = e is ApiException ? e.statusCode : null;
        final refused = status != null && status < 500;
        if (refused || attempt == _declineTries) return;
      }
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }

  /// Stops ringing for [callId]. A [missed] call that wasn't answered here
  /// leaves a missed call notification.
  Future<void> _stop(String callId, {required bool missed}) {
    _forget(callId);
    return _alerts.end(callId, missed: missed);
  }

  /// Tells the caller this phone rings, then asks the server every
  /// [CallKitAlerts.checkEvery] whether [callId] still does, until it's
  /// answered or rings out. The server takes both from a locked app.
  Future<void> _watch(String callId) async {
    try {
      final calls = await _calls();
      if (calls == null) return;
      var live = true;
      try {
        live = await calls.ringing(callId);
      } on Object catch (e) {
        debugPrint('Could not say the phone is ringing: $e');
      }
      final checks =
          CallKitAlerts.ringFor.inSeconds ~/ CallKitAlerts.checkEvery.inSeconds;
      for (var i = 0; i < checks; i++) {
        // Over already, says the server: how it ended is asked at once.
        if (live || i > 0) await Future<void>.delayed(CallKitAlerts.checkEvery);
        if (!_live.contains(callId)) return;
        try {
          final (call, _) = await calls.details(callId);
          if (!_live.contains(callId)) return;
          if (!call.canAnswer) {
            return await _stop(callId, missed: call.wasMissed);
          }
        } on ApiException catch (e) {
          // Gone, e.g. long over.
          if (e.statusCode == 404) return await _stop(callId, missed: true);
          debugPrint('Call $callId not checked: $e');
        }
      }
    } on Object catch (e) {
      debugPrint('Ringing call not checked: $e');
    }
  }

  void _forget(String callId) {
    _live.remove(callId);
    _over[callId] = clock.now();
  }

  bool _isOver(String callId) {
    final now = clock.now();
    _over.removeWhere((_, at) => now.difference(at) > _rememberFor);
    return _over.containsKey(callId);
  }
}
