import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' show IsolateNameServer;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/call_models.dart';

/// What the user did in the phone's own call UI: CallKit on iOS, the
/// incoming call notification and screen on Android.
sealed class CallAction {
  final String callId;

  const CallAction(this.callId);
}

class CallAccepted extends CallAction {
  /// The call's details, kept with the system UI: set when the app was
  /// started to answer it.
  final IncomingCall? call;

  const CallAccepted(super.callId, {this.call});
}

class CallDeclined extends CallAction {
  const CallDeclined(super.callId);
}

/// Hung up from the system UI, e.g. the ongoing call notification.
class CallHungUp extends CallAction {
  const CallHungUp(super.callId);
}

/// iOS: CallKit started ringing, e.g. for a VoIP push that woke the app in
/// the background: the app may not know the call yet. (On Android FCM's
/// isolate rings, and handles what the user does with calls the app
/// doesn't know: see background_ringing.dart.)
class CallRinging extends CallAction {
  final IncomingCall? call;

  const CallRinging(super.callId, {this.call});
}

/// Rang out in the system UI.
class CallTimedOut extends CallAction {
  const CallTimedOut(super.callId);
}

/// iOS: muted or unmuted in CallKit.
class CallMuted extends CallAction {
  final bool muted;

  const CallMuted(super.callId, this.muted);
}

/// The phone held the call for another one, e.g. a normal (SIM) call the
/// user answered, or resumed it after: Android's Telecom holds the call
/// and resumes it once the other call is over; iOS holds it for "Hold &
/// Accept" and resumes it from its call screen.
class CallHeld extends CallAction {
  final bool held;

  const CallHeld(super.callId, this.held);
}

/// A call the system UI still shows.
class SystemCall {
  final String callId;
  final bool accepted;
  final IncomingCall? call;

  const SystemCall(this.callId, {this.accepted = false, this.call});
}

/// The phone's own call UI, which rings even when the app is closed and
/// keeps a call going in the background.
abstract class CallAlerts {
  Stream<CallAction> get actions;

  /// iOS: the PushKit token changed.
  Stream<void> get voipTokenChanges;

  Future<void> ring(IncomingCall call);

  /// The user answered in the app instead: stop ringing, show it as an
  /// ongoing call.
  Future<void> answeredInApp(IncomingCall call);

  /// An outgoing call, so the system treats the app as in a call.
  Future<void> calling(
    String callId, {
    required String name,
    required String handle,
    required bool video,
  });

  Future<void> connected(String callId);

  /// Android: where Telecom, which hosts the call, can play its audio and
  /// where it does. `null` when the phone doesn't route the call itself
  /// (iOS, where the audio session follows LiveKit).
  Future<AudioRoutes?> audioRoutes(String callId);

  /// Android: asks Telecom to play the call's audio on [route]; it puts
  /// back any route set around it. iOS: nothing.
  Future<void> setAudioRoute(String callId, AudioRoute route);

  /// "Resume": takes the call off hold as the phone's own call UI would,
  /// which then says so ([CallHeld]). If the other call is still going,
  /// the phone holds that one instead. `false` when no system call holds
  /// it, so the app takes it off hold itself.
  Future<bool> resume(String callId);

  /// Removes the call from the system UI. [missed] leaves a missed call
  /// notification on Android.
  Future<void> end(String callId, {bool missed = false});

  Future<List<SystemCall>> active();

  /// iOS: the PushKit token for `PUT /devices/me/voip-token`.
  Future<String?> voipToken();
}

/// [CallAlerts] with flutter_callkit_incoming.
class CallKitAlerts implements CallAlerts {
  CallKitAlerts() {
    _subscription = FlutterCallkitIncoming.onEvent.listen(
      _onEvent,
      onError: (Object e) => debugPrint('CallKit event failed: $e'),
    );
  }

  late final StreamSubscription<CallEvent?> _subscription;
  final _actions = StreamController<CallAction>.broadcast();
  final _voipTokens = StreamController<void>.broadcast();

  /// Calls answered in the app: ending their ringing entry and starting it
  /// again as an ongoing call fires events that aren't the user's.
  final _restarting = <String>{};

  @override
  Stream<CallAction> get actions => _actions.stream;

  @override
  Stream<void> get voipTokenChanges => _voipTokens.stream;

  void _onEvent(CallEvent? event) {
    switch (event) {
      case CallEventActionCallAccept(:final callKitParams):
        _actions.add(
          CallAccepted(
            callKitParams.id,
            call: IncomingCall.fromPush({...?callKitParams.extra}),
          ),
        );
      case CallEventActionCallDecline(:final callKitParams):
        if (!_restarting.contains(callKitParams.id)) {
          _actions.add(CallDeclined(callKitParams.id));
        }
      case CallEventActionCallEnded(:final callKitParams):
        if (!_restarting.contains(callKitParams.id)) {
          _actions.add(CallHungUp(callKitParams.id));
        }
      case CallEventActionCallIncoming(:final callKitParams)
          when Platform.isIOS:
        _actions.add(
          CallRinging(
            callKitParams.id,
            call: IncomingCall.fromPush({...?callKitParams.extra}),
          ),
        );
      case CallEventActionCallStart(:final callKitParams):
        _restarting.remove(callKitParams.id);
      case CallEventActionCallTimeout(:final id):
        _actions.add(CallTimedOut(id));
      case CallEventActionCallToggleMute(:final id, :final isMuted):
        _actions.add(CallMuted(id, isMuted));
      case CallEventActionCallToggleHold(:final id, :final isOnHold):
        _actions.add(CallHeld(id, isOnHold));
      case CallEventActionDidUpdateDevicePushTokenVoip():
        _voipTokens.add(null);
      default:
        break;
    }
  }

  @override
  Future<void> ring(IncomingCall call) =>
      _quietly(() => FlutterCallkitIncoming.showCallkitIncoming(params(call)));

  @override
  Future<void> answeredInApp(IncomingCall call) => _quietly(() async {
    RingingHandover.take(call.callId);
    _restarting.add(call.callId);
    // In case the events never come.
    Timer(const Duration(seconds: 5), () => _restarting.remove(call.callId));
    await FlutterCallkitIncoming.endCall(call.callId);
    await FlutterCallkitIncoming.startCall(params(call));
    await FlutterCallkitIncoming.setCallConnected(call.callId);
  });

  @override
  Future<void> calling(
    String callId, {
    required String name,
    required String handle,
    required bool video,
  }) => _quietly(
    () => FlutterCallkitIncoming.startCall(
      _params(callId, name: name, handle: handle, video: video),
    ),
  );

  @override
  Future<void> connected(String callId) =>
      _quietly(() => FlutterCallkitIncoming.setCallConnected(callId));

  /// MainActivity.kt: routes the call's Telecom connection, and takes it
  /// off hold.
  static const _audioRoute = MethodChannel('chatwbee/call_audio');

  @override
  Future<AudioRoutes?> audioRoutes(String callId) async {
    if (!Platform.isAndroid) return null;
    try {
      final map = await _audioRoute.invokeMethod<Map<Object?, Object?>>(
        'audioRoutes',
        {'callId': callId},
      );
      return map == null ? null : AudioRoutes.fromMap(map);
    } on Object catch (e) {
      debugPrint('Call audio routes: $e');
      return null;
    }
  }

  @override
  Future<void> setAudioRoute(String callId, AudioRoute route) async {
    if (!Platform.isAndroid) return;
    await _quietly(
      () => _audioRoute.invokeMethod<bool>('setAudioRoute', {
        'callId': callId,
        'route': route.name,
      }),
    );
  }

  @override
  Future<bool> resume(String callId) async {
    try {
      if (Platform.isAndroid) {
        final resumed = await _audioRoute.invokeMethod<bool>('resume', {
          'callId': callId,
        });
        return resumed ?? false;
      }
      // iOS: CallKit's CXSetHeldCallAction.
      await FlutterCallkitIncoming.holdCall(callId, isOnHold: false);
      return true;
    } on Object catch (e) {
      debugPrint('Resuming the call failed: $e');
      return false;
    }
  }

  @override
  Future<void> end(String callId, {bool missed = false}) => _quietly(() async {
    SystemCall? shown;
    if (missed && Platform.isAndroid) {
      for (final call in await active()) {
        if (call.callId == callId) shown = call;
      }
    }
    RingingHandover.take(callId);
    await FlutterCallkitIncoming.endCall(callId);
    final call = shown?.call;
    if (call != null && !(shown?.accepted ?? true)) {
      await _untilGone(callId);
      await FlutterCallkitIncoming.showMissCallNotification(params(call));
    }
  });

  /// Ending a call only asks the plugin to: this waits until it has, as
  /// ChatApplication.kt then readies the next missed call notification.
  Future<void> _untilGone(String callId) async {
    for (var i = 0; i < 20; i++) {
      if (!(await active()).any((call) => call.callId == callId)) return;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  @override
  Future<List<SystemCall>> active() async {
    try {
      return [
        for (final call in await FlutterCallkitIncoming.activeCalls())
          SystemCall(
            call.id,
            accepted: call.isAccepted,
            call: IncomingCall.fromPush({...?call.extra}),
          ),
      ];
    } on Object catch (e) {
      debugPrint('No active system calls: $e');
      return const [];
    }
  }

  @override
  Future<String?> voipToken() async {
    if (!Platform.isIOS) return null;
    try {
      final token = await FlutterCallkitIncoming.getDevicePushTokenVoIP();
      return token == null || token.isEmpty ? null : token;
    } on Object catch (e) {
      debugPrint('No VoIP token: $e');
      return null;
    }
  }

  static Future<void> _quietly(Future<void> Function() action) async {
    try {
      await action();
    } on Object catch (e) {
      debugPrint('System call UI failed: $e');
    }
  }

  void dispose() {
    _subscription.cancel();
    _actions.close();
    _voipTokens.close();
  }

  /// How long the phone rings: a little longer than the server waits
  /// (~45 s), whose `call_missed` push then ends it.
  static const ringFor = Duration(seconds: 50);

  /// While a call rings, how often the server is asked whether it still
  /// does: the push saying it's over may come late or not at all (a dozing
  /// Android, iOS holding back background pushes).
  static const checkEvery = Duration(seconds: 4);

  /// The system UI's entry for [call].
  static CallKitParams params(IncomingCall call) => _params(
    call.callId,
    name: call.isGroup
        ? '${call.callerName} · ${call.chatTitle ?? 'Group'}'
        : call.callerName,
    handle: call.isGroup ? (call.chatTitle ?? call.callerId) : call.callerId,
    video: call.type.isVideo,
    avatar: call.imageUrl,
    extra: call.toExtra(),
  );

  static CallKitParams _params(
    String callId, {
    required String name,
    required String handle,
    required bool video,
    String? avatar,
    Map<String, Object?> extra = const {},
  }) => CallKitParams(
    id: callId,
    nameCaller: name,
    appName: 'ChatWBee',
    avatar: avatar,
    handle: handle,
    type: video ? 1 : 0,
    duration: ringFor.inMilliseconds,
    extra: {...extra},
    missedCallNotification: NotificationParams(
      showNotification: true,
      isShowCallback: false,
      subtitle: video ? 'Missed video call' : 'Missed voice call',
    ),
    callingNotification: NotificationParams(
      showNotification: true,
      isShowCallback: true,
      subtitle: video ? 'ChatWBee video call' : 'ChatWBee voice call',
      callbackText: 'Hang up',
    ),
    android: const AndroidParams(
      isCustomNotification: true,
      isShowLogo: false,
      ringtonePath: 'system_ringtone_default',
      backgroundColor: '#0B1B12',
      actionColor: '#16A34A',
      textColor: '#ffffff',
      incomingCallNotificationChannelName: 'Incoming calls',
      missedCallNotificationChannelName: 'Missed calls',
      isShowFullLockedScreen: true,
      isFullScreen: false,
      isImportant: true,
      textAccept: 'Answer',
      textDecline: 'Decline',
    ),
    ios: IOSParams(
      handleType: 'generic',
      supportsVideo: true,
      maximumCallGroups: 1,
      maximumCallsPerCallGroup: 1,
      audioSessionMode: video ? 'videoChat' : 'voiceChat',
      audioSessionActive: true,
      supportsDTMF: false,
      // "Hold & Accept" for a normal call that comes during this one.
      supportsHolding: true,
      supportsGrouping: false,
      supportsUngrouping: false,
      includesCallsInRecents: false,
      ringtonePath: 'system_ringtone_default',
    ),
  );
}

final callAlertsProvider = Provider<CallAlerts>((ref) {
  final alerts = CallKitAlerts();
  ref.onDispose(alerts.dispose);
  return alerts;
});

/// Android: how the app's isolate tells FCM's, which rings for calls that
/// come in the background (background_ringing.dart), that it ends or
/// answers a call itself. The system UI says "declined" for that too.
class RingingHandover {
  static const _name = 'chatwbee.background_ringing';

  static void register(SendPort port) {
    IsolateNameServer.removePortNameMapping(_name);
    IsolateNameServer.registerPortWithName(port, _name);
  }

  static void take(String callId) =>
      IsolateNameServer.lookupPortByName(_name)?.send(callId);
}
