import 'dart:async';
import 'dart:convert';

import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/data/models/call_models.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/data/repositories/calls_repository.dart';
import 'package:chat_app/features/calls/services/call_alerts.dart';
import 'package:chat_app/features/calls/services/call_media.dart';
import 'package:chat_app/features/calls/services/ringback.dart';
import 'package:livekit_client/livekit_client.dart' show Room;

import 'fake_chats.dart';

/// Stands in for the phone's call UI (CallKit / the Android notification).
class FakeCallAlerts implements CallAlerts {
  final _actions = StreamController<CallAction>.broadcast();
  final log = <String>[];
  List<SystemCall> shown = const [];

  /// The user did [action] in the system UI.
  void act(CallAction action) => _actions.add(action);

  @override
  Stream<CallAction> get actions => _actions.stream;

  @override
  Stream<void> get voipTokenChanges => const Stream.empty();

  @override
  Future<void> ring(IncomingCall call) async => log.add('ring ${call.callId}');

  @override
  Future<void> answeredInApp(IncomingCall call) async =>
      log.add('answered in app ${call.callId}');

  @override
  Future<void> calling(
    String callId, {
    required String name,
    required String handle,
    required bool video,
  }) async => log.add('calling $callId $name');

  @override
  Future<void> connected(String callId) async => log.add('connected $callId');

  /// Where Telecom can play the call (Android); `null`: it doesn't route
  /// calls, as on iOS.
  AudioRoutes? routes;

  @override
  Future<AudioRoutes?> audioRoutes(String callId) async => routes;

  @override
  Future<void> setAudioRoute(String callId, AudioRoute route) async {
    log.add('route $callId ${route.name}');
    routes = routes?.withCurrent(route);
  }

  /// "Resume": the phone takes the call off hold a moment later, unless
  /// false, as a phone that won't.
  bool resumes = true;

  /// No system call holds the call: the app resumes it itself.
  bool hostsCalls = true;

  @override
  Future<bool> resume(String callId) async {
    log.add('resume $callId');
    if (!hostsCalls) return false;
    if (resumes) {
      Timer(const Duration(milliseconds: 200), () {
        if (!_actions.isClosed) _actions.add(CallHeld(callId, false));
      });
    }
    return true;
  }

  @override
  Future<void> end(String callId, {bool missed = false}) async =>
      log.add('${missed ? 'missed' : 'end'} $callId');

  @override
  Future<List<SystemCall>> active() async => shown;

  @override
  Future<String?> voipToken() async => null;
}

/// Stands in for the LiveKit room.
class FakeCallMedia implements CallMedia {
  final _events = StreamController<CallMediaEvent>.broadcast();
  final log = <String>[];
  String? url;
  String? token;
  bool? camera;
  String? key;
  bool left = false;

  /// Something happened in the room.
  void emit(CallMediaEvent event) => _events.add(event);

  @override
  Stream<CallMediaEvent> get events => _events.stream;

  @override
  Room? get room => null;

  @override
  int get remoteCount => 0;

  @override
  Future<void> connect(
    String url,
    String token, {
    required bool camera,
    required String key,
  }) async {
    this.key = key;
    this.url = url;
    this.token = token;
    this.camera = camera;
  }

  @override
  Future<void> setMicrophone(bool on) async => log.add('mic $on');

  @override
  Future<void> setCamera(bool on) async => log.add('camera $on');

  @override
  Future<void> switchCamera() async => log.add('switch camera');

  @override
  Future<void> setSpeaker(bool on, {bool force = false}) async =>
      log.add('speaker $on${force ? ' forced' : ''}');

  /// Like Android: the screen can be shared.
  @override
  bool canShareScreen = true;

  /// The user agrees to share the screen when the phone asks.
  bool shareAllowed = true;

  /// Sharing the screen fails, e.g. the service didn't start.
  Object? shareError;

  @override
  Future<bool> setScreenShare(bool on) async {
    log.add('screen $on');
    final error = shareError;
    if (on && error != null) throw error;
    return on && shareAllowed;
  }

  @override
  Future<void> setOnHold(bool held) async => log.add('hold $held');

  @override
  Future<void> send(CallSignal signal) async =>
      log.add('signal ${jsonEncode(signal.toJson())}');

  @override
  Future<void> disconnect() async => left = true;
}

/// The chats calls' keys come and go in, answering at once.
class FakeCallChats extends DummyChatRepository {
  FakeCallChats() : super(DummyChatSource());

  /// Chats the user isn't in.
  final notMine = <String>{};

  /// The chat list.
  List<Chat> listed = const [];

  @override
  Future<List<Chat>> fetchChats() async => listed;

  @override
  Future<Message?> fetchMessage(String chatId, String messageId) async {
    if (notMine.contains(chatId)) {
      throw const ApiException('Not your chat', statusCode: 403);
    }
    return super.fetchMessage(chatId, messageId);
  }
}

class FakeRingback implements Ringback {
  bool playing = false;

  @override
  Future<void> start() async => playing = true;

  @override
  Future<void> stop() async => playing = false;
}

/// The calls API: every call is answered with a LiveKit token.
class FakeCallsRepository extends CallsRepository {
  FakeCallsRepository() : super(ApiClient());

  final log = <String>[];
  List<CallLogEntry> recent = const [];
  CallInfo? running;

  /// Both call at once, and the other one was first.
  bool startedByOther = false;

  /// Makes `join` fail, e.g. with a 410 when the call is over.
  Object? joinError;

  CallJoin _join(String callId, CallType type, {bool wasRunning = false}) =>
      CallJoin(
        callId: callId,
        livekitUrl: 'wss://livekit.test',
        token: 'token-$callId',
        type: type,
        wasRunning: wasRunning,
      );

  @override
  Future<CallJoin> start(String chatId, CallType type) async {
    log.add('start $chatId ${type.name}');
    return _join('call-1', type, wasRunning: startedByOther);
  }

  @override
  Future<bool> ringing(String callId) async {
    log.add('ringing $callId');
    return true;
  }

  @override
  Future<CallJoin> join(String callId) async {
    log.add('join $callId');
    final error = joinError;
    if (error != null) throw error;
    return _join(callId, running?.type ?? CallType.audio, wasRunning: true);
  }

  @override
  Future<void> decline(String callId) async => log.add('decline $callId');

  @override
  Future<bool> end(String callId, {String reason = 'hangup'}) async {
    log.add('end $callId');
    return true;
  }

  @override
  Future<void> invite(String callId, String userId) async =>
      log.add('invite $callId $userId');

  @override
  Future<void> activity(String callId, CallActivity event) async =>
      log.add('activity $callId ${event.event}');

  /// Recents a page of this many at a time, if set; the cursor is where
  /// the next page starts.
  int? historyPage;
  int historyAsked = 0;

  /// Makes asking for an older page fail.
  Object? olderError;

  /// Makes asking for any page fail.
  Object? historyError;

  /// Holds older pages until completed, if set.
  Completer<void>? olderHeld;

  @override
  Future<CallHistoryPage> history({int limit = 30, int? before}) async {
    historyAsked++;
    if (before != null) await olderHeld?.future;
    final error = before == null ? historyError : olderError ?? historyError;
    if (error != null) throw error;
    final size = historyPage;
    if (size == null) return CallHistoryPage(recent);
    final from = before ?? 0;
    final to = from + size < recent.length ? from + size : recent.length;
    return CallHistoryPage(
      recent.sublist(from, to),
      nextCursor: to < recent.length ? to : null,
    );
  }

  /// Each `POST /calls/history/delete`, with its ids.
  final deletes = <List<String>>[];

  /// Makes the next deletes fail.
  Object? deleteError;

  /// Makes a delete with any of these calls fail.
  final failDeletesWith = <String>{};

  /// Holds each delete until completed, if set.
  Completer<void>? deleteHeld;

  @override
  Future<int> deleteHistory(List<String> callIds) async {
    deletes.add(callIds);
    await deleteHeld?.future;
    final error =
        deleteError ??
        (callIds.any(failDeletesWith.contains)
            ? const ApiException('Something went wrong', statusCode: 500)
            : null);
    if (error != null) throw error;
    final before = recent.length;
    recent = [
      for (final call in recent)
        if (!callIds.contains(call.callId)) call,
    ];
    return before - recent.length;
  }

  @override
  Future<CallInfo?> activeCall(String chatId) async => running;

  /// What `GET /calls/{callId}` says: a 1:1 call ringing, unless set.
  final callInfo = <String, CallInfo>{};

  @override
  Future<(CallInfo, List<CallParticipantInfo>)> details(String callId) async =>
      (
        callInfo[callId] ?? CallInfo(callId: callId, status: 'ringing'),
        const <CallParticipantInfo>[],
      );
}
