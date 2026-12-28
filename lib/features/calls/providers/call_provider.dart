import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:livekit_client/livekit_client.dart' show Room;

import '../../../core/network/api_client.dart';
import '../../../core/notifications/push_notification_service.dart';
import '../../../data/models/call_key.dart';
import '../../../data/models/call_models.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/calls_repository.dart';
import '../../../data/repositories/e2ee_repository.dart';
import '../../auth/providers/auth_provider.dart';
import '../../chats/providers/chats_provider.dart';
import '../services/call_alerts.dart';
import '../services/call_keys.dart';
import '../services/call_media.dart';
import '../services/ringback.dart';

enum CallPhase {
  /// Outgoing: waiting for someone to answer.
  calling,

  /// Ringing this phone.
  incoming,

  /// Answered or joining: connecting to the room.
  connecting,
  connected,

  /// Over: the screen shows why for a moment.
  ended,
}

/// Why a call can't start, e.g. another call is going on.
class CallException implements Exception {
  final String message;

  const CallException(this.message);

  @override
  String toString() => message;
}

/// The call on this phone.
class CallState {
  /// Tells one call from the next, e.g. for a call screen that was closed.
  final int session;

  /// `null` until the server has started an outgoing call.
  final String? callId;
  final String? chatId;
  final CallType type;
  final bool isGroup;
  final bool outgoing;

  /// The other person, or the group.
  final User peer;
  final CallPhase phase;

  /// This phone has the call's key: what it sends and plays is end-to-end
  /// encrypted. No call connects without.
  final bool isEncrypted;

  /// Outgoing: the other phone is ringing.
  final bool remoteRinging;

  /// The connection dropped and is being restored.
  final bool reconnecting;
  final DateTime? connectedAt;
  final bool micOn;
  final bool cameraOn;
  final bool speakerOn;

  /// Android: where the call's audio can play and where it does, as
  /// Telecom sees it. `null` on iOS.
  final AudioRoutes? audioRoutes;

  /// Everyone on the call sees this phone's screen.
  final bool sharingScreen;

  /// How many other people are on the call.
  final int others;

  /// Answered from the system call UI while the app was locked: joins once
  /// the PIN is entered.
  final bool waitingForPin;

  /// [CallPhase.ended]: e.g. "No answer".
  final String? endReason;

  /// A group call ringing here, or joined from the chat: who started it.
  final User? caller;

  /// A group call ringing here: who is on it already, as far as the server
  /// last said.
  final List<User> inCall;

  /// This phone's hand is up, as WhatsApp's "Raise hand".
  final bool handRaised;

  /// The others whose hand is up, by user id.
  final Set<String> raisedHands;

  /// The phone has the call on hold for another one, as WhatsApp's does:
  /// e.g. the user answered a normal (SIM) call. Nothing goes out and the
  /// others aren't heard till it's back.
  final bool onHold;

  /// The others who have the call on hold, by user id.
  final Set<String> othersOnHold;

  const CallState({
    required this.session,
    required this.peer,
    required this.phase,
    this.callId,
    this.chatId,
    this.type = CallType.audio,
    this.isGroup = false,
    this.outgoing = false,
    this.isEncrypted = false,
    this.remoteRinging = false,
    this.reconnecting = false,
    this.connectedAt,
    this.micOn = true,
    this.cameraOn = false,
    this.speakerOn = false,
    this.audioRoutes,
    this.sharingScreen = false,
    this.others = 0,
    this.waitingForPin = false,
    this.endReason,
    this.caller,
    this.inCall = const [],
    this.handRaised = false,
    this.raisedHands = const {},
    this.onHold = false,
    this.othersOnHold = const {},
  });

  bool get isLive => phase != CallPhase.ended;

  /// Someone can be rung in: the call is running, and its id and key known.
  bool get canInvite =>
      callId != null &&
      isEncrypted &&
      (phase == CallPhase.connected || phase == CallPhase.calling);

  /// On hold here, or on the other phone of a 1:1 call: the call screen
  /// says so instead of how long the call has been going.
  bool get isHeld => onHold || (!isGroup && othersOnHold.isNotEmpty);

  /// What the call screen says under the name.
  String get status => switch (phase) {
    CallPhase.calling || CallPhase.connected when onHold => 'On hold',
    CallPhase.calling when callId == null => 'Calling…',
    CallPhase.calling => remoteRinging ? 'Ringing…' : 'Calling…',
    CallPhase.incoming =>
      'Incoming ${isGroup ? 'group ' : ''}${type.isVideo ? 'video' : 'voice'} call',
    CallPhase.connecting => waitingForPin ? 'Enter your PIN' : 'Connecting…',
    CallPhase.connected when reconnecting => 'Reconnecting…',
    // The other phone's, in a 1:1 call.
    CallPhase.connected when isHeld => 'On hold',
    CallPhase.connected when isGroup =>
      others == 0 ? 'Waiting for others…' : '${others + 1} people on the call',
    CallPhase.connected => 'Connected',
    CallPhase.ended => endReason ?? 'Call ended',
  };

  CallState copyWith({
    String? callId,
    bool? isGroup,
    CallPhase? phase,
    bool? isEncrypted,
    bool? remoteRinging,
    bool? reconnecting,
    DateTime? connectedAt,
    bool? micOn,
    bool? cameraOn,
    bool? speakerOn,
    AudioRoutes? audioRoutes,
    bool? sharingScreen,
    int? others,
    bool? waitingForPin,
    String? endReason,
    List<User>? inCall,
    bool? handRaised,
    Set<String>? raisedHands,
    bool? onHold,
    Set<String>? othersOnHold,
  }) => CallState(
    session: session,
    callId: callId ?? this.callId,
    chatId: chatId,
    type: type,
    isGroup: isGroup ?? this.isGroup,
    outgoing: outgoing,
    peer: peer,
    phase: phase ?? this.phase,
    isEncrypted: isEncrypted ?? this.isEncrypted,
    remoteRinging: remoteRinging ?? this.remoteRinging,
    reconnecting: reconnecting ?? this.reconnecting,
    connectedAt: connectedAt ?? this.connectedAt,
    micOn: micOn ?? this.micOn,
    cameraOn: cameraOn ?? this.cameraOn,
    speakerOn: speakerOn ?? this.speakerOn,
    audioRoutes: audioRoutes ?? this.audioRoutes,
    sharingScreen: sharingScreen ?? this.sharingScreen,
    others: others ?? this.others,
    waitingForPin: waitingForPin ?? this.waitingForPin,
    endReason: endReason ?? this.endReason,
    caller: caller,
    inCall: inCall ?? this.inCall,
    handRaised: handRaised ?? this.handRaised,
    raisedHands: raisedHands ?? this.raisedHands,
    onHold: onHold ?? this.onHold,
    othersOnHold: othersOnHold ?? this.othersOnHold,
  );
}

/// Someone on the call sent an emoji, as on WhatsApp: it floats up on
/// their tile for a moment.
class CallReaction {
  /// Their user id; this phone's own user's for its own.
  final String userId;
  final String emoji;

  const CallReaction(this.userId, this.emoji);
}

/// Places, answers and runs calls (MOBILE_INTEGRATION §11): the ChatWBee
/// API rings people and hands out room tokens, LiveKit carries the audio
/// and video, and the phone's own call UI rings and keeps the call going
/// in the background. One call at a time.
class CallController extends Notifier<CallState?> {
  /// An outgoing call nobody answers ends on the server after ~45 s; this
  /// is in case that never reaches the phone.
  static const noAnswerAfter = Duration(seconds: 60);

  /// How long the call screen shows that the call is over.
  static const showEndedFor = Duration(seconds: 2);

  static const _noKey = CallException(
    "The call couldn't be encrypted. Make sure everyone has the latest "
    'ChatWBee.',
  );

  CallsRepository get _calls => ref.read(callsRepositoryProvider);
  CallKeys get _keys => ref.read(callKeysProvider);
  late CallAlerts _alerts;
  late Ringback _ringback;

  int _session = 0;
  CallMedia? _media;
  StreamSubscription<CallMediaEvent>? _mediaEvents;
  final _others = <String>{};

  /// The call ringing here, or answered from the system UI.
  IncomingCall? _incoming;

  /// What the call's audio and video are encrypted with, for someone else
  /// rung into it.
  CallKey? _key;
  Timer? _noAnswer;
  Timer? _clear;

  /// Android: checks where the audio goes, e.g. after a headset connects.
  Timer? _routesCheck;

  /// While a call rings here: asks the server whether it still does.
  Timer? _ringCheck;

  /// The route chosen for this call, put back when it connects.
  AudioRoute? _wantedRoute;

  /// How often [CallState.audioRoutes] is checked during a call.
  static const routesEvery = Duration(seconds: 2);

  /// Done when the call is: until then the app doesn't lock in the
  /// background, so the call goes on.
  Completer<void>? _keepUnlocked;

  final _reactions = StreamController<CallReaction>.broadcast();

  /// Emojis sent on the call, this phone's own included, as they come.
  Stream<CallReaction> get reactions => _reactions.stream;

  /// The signed-in user's id, which is also who they are in the room.
  String? get myId => ref.read(authProvider).value?.user.id;

  @override
  CallState? build() {
    _alerts = ref.watch(callAlertsProvider);
    _ringback = ref.watch(ringbackProvider);
    final actions = _alerts.actions.listen(_onAction);
    ref.listen(authProvider.select((auth) => auth.value?.canUseApp ?? false), (
      _,
      canUseApp,
    ) {
      if (canUseApp) _answerAfterPin();
    });
    ref.listen(authProvider.select((auth) => auth.value?.user.id), (_, user) {
      if (user == null) _finish(_session, quiet: true);
    });
    final ringback = _ringback;
    ref.onDispose(() {
      actions.cancel();
      _reactions.close();
      _noAnswer?.cancel();
      _ringCheck?.cancel();
      _clear?.cancel();
      _routesCheck?.cancel();
      _mediaEvents?.cancel();
      _media?.disconnect();
      ringback.stop();
      _keepUnlocked?.complete();
    });
    Future.microtask(_pickUpSystemCalls);
    return null;
  }

  /// The LiveKit room, to show video.
  Room? get room => _media?.room;

  /// The call screen offers to share the screen.
  bool get canShareScreen => _media?.canShareScreen ?? false;

  /// Asking to share the screen, or to stop.
  bool _sharingChanging = false;

  bool get _busy => state?.isLive ?? false;

  bool get _canUseApp => ref.read(authProvider).value?.canUseApp ?? false;

  bool _isCurrent(int session) =>
      session == _session && (state?.isLive ?? false);

  int _begin() {
    _clear?.cancel();
    _noAnswer?.cancel();
    _routesCheck?.cancel();
    _wantedRoute = null;
    _key = null;
    _others.clear();
    return ++_session;
  }

  void _update(int session, CallState Function(CallState call) change) {
    final call = state;
    if (call != null && _isCurrent(session)) state = change(call);
  }

  /// Calls everyone else in a chat.
  Future<void> start({
    required String chatId,
    required User peer,
    required bool isGroup,
    required CallType type,
  }) async {
    if (_busy) throw const CallException("You're already on a call.");
    if (!(_chat(chatId)?.canSend ?? true)) {
      // The call's key couldn't be sent to the others.
      throw const CallException('Only admins can call in this group.');
    }
    final session = _begin();
    _incoming = null;
    state = CallState(
      session: session,
      chatId: chatId,
      peer: peer,
      isGroup: isGroup,
      type: type,
      outgoing: true,
      phase: CallPhase.calling,
      cameraOn: type.isVideo,
      speakerOn: type.isVideo,
    );
    _stayUnlocked();
    String? callId;
    try {
      final join = await _calls.start(chatId, type);
      callId = join.callId;
      if (!_isCurrent(session)) {
        // Hung up while it was starting.
        await _calls.end(join.callId).catchError((Object _) => false);
        return;
      }
      _update(
        session,
        (call) => call.copyWith(
          callId: join.callId,
          isGroup: join.isGroup || isGroup,
        ),
      );
      unawaited(
        _alerts.calling(
          join.callId,
          name: peer.name,
          handle: isGroup ? peer.name : peer.id,
          video: type.isVideo,
        ),
      );
      final CallKey? key;
      if (join.wasRunning) {
        key = await _findKey(session, join.callId, chatId);
        if (!_isCurrent(session)) return;
      } else {
        key = CallKey.create(join.callId);
        unawaited(_shareKey(session, chatId, key));
      }
      if (key == null) throw _noKey;
      await _connect(session, join, key);
      if (state?.phase == CallPhase.calling && _isCurrent(session)) {
        unawaited(_ringback.start());
        _noAnswer = Timer(noAnswerAfter, () {
          if (_isCurrent(session) && state?.phase == CallPhase.calling) {
            hangUp(reason: 'No answer');
          }
        });
      }
    } on Object catch (e) {
      if (!_isCurrent(session)) return;
      _finish(session, reason: _describe(e));
      if (callId != null) {
        await _calls.end(callId).catchError((Object _) => false);
      }
    }
  }

  Chat? _chat(String? chatId) => ref
      .read(chatsProvider)
      .value
      ?.where((chat) => chat.id == chatId)
      .firstOrNull;

  /// Sends the key of a call this phone started. If it can't be, nobody
  /// could hear anybody, so the call is over.
  Future<void> _shareKey(int session, String chatId, CallKey key) async {
    try {
      await _keys.share(chatId, key);
    } on Object catch (e) {
      debugPrint('Call key not sent: $e');
      if (!_isCurrent(session)) return;
      _finish(session, reason: _describe(e));
      await _calls.end(key.callId).catchError((Object _) => false);
    }
  }

  /// The key of a call someone else started. [chatId]: the call's chat, if
  /// known.
  Future<CallKey?> _findKey(int session, String callId, String? chatId) async {
    var callChat = chatId;
    if (callChat == null) {
      try {
        callChat = (await _calls.details(callId)).$1.chatId;
      } on Object catch (e) {
        debugPrint("Call $callId's chat not known: $e");
      }
    }
    return _keys.find(
      callId,
      chatId: callChat,
      isWanted: () => _isCurrent(session),
    );
  }

  /// Joins a group call that's already running, e.g. from the chat.
  Future<void> joinRunning({
    required String chatId,
    required User group,
    required CallInfo call,
  }) async {
    if (_busy) throw const CallException("You're already on a call.");
    final incoming = IncomingCall(
      callId: call.callId,
      chatId: chatId,
      type: call.type,
      isGroup: true,
      callerId: call.callerId ?? '',
      callerName: call.callerName ?? group.name,
      chatTitle: group.name,
      imageUrl: group.photoUrl,
    );
    _show(incoming, phase: CallPhase.connecting);
    unawaited(
      _alerts.calling(
        call.callId,
        name: group.name,
        handle: group.name,
        video: call.type.isVideo,
      ),
    );
    await _join(incoming);
  }

  /// A call rang this phone (push `call_incoming`, msg_type 20).
  Future<void> incoming(IncomingCall call, {bool ringing = false}) async {
    if (state?.callId == call.callId) return;
    // On another call: this one rings out.
    if (_busy) return;
    final session = _show(call, phase: CallPhase.incoming);
    if (!ringing) unawaited(_alerts.ring(call));
    _ringCheck = Timer.periodic(
      CallKitAlerts.checkEvery,
      (_) => _checkRinging(session, call.callId),
    );
    try {
      final live = await _calls.ringing(call.callId);
      if (!live && state?.phase == CallPhase.incoming) {
        _finish(session, quiet: true);
      }
    } on Object catch (e) {
      // E.g. while the app is locked.
      debugPrint('Could not say the phone is ringing: $e');
    }
  }

  /// The push saying the call is over may come late or not at all, e.g. to
  /// an app in the background: the server is asked too.
  Future<void> _checkRinging(int session, String callId) async {
    bool ringing() => _isCurrent(session) && state?.phase == CallPhase.incoming;
    if (!ringing()) {
      _ringCheck?.cancel();
      return;
    }
    try {
      final (call, people) = await _calls.details(callId);
      if (ringing() && !call.canAnswer) {
        _finish(session, quiet: true, missed: call.wasMissed);
      } else if (ringing()) {
        // For the faces on the "… is ringing you" card.
        _update(
          session,
          (c) => c.copyWith(
            inCall: [
              for (final person in people)
                if (person.isJoined) User(id: person.userId, name: person.name),
            ],
          ),
        );
      }
    } on ApiException catch (e) {
      // Gone, e.g. long over.
      if (e.statusCode == 404 && ringing()) {
        _finish(session, quiet: true, missed: true);
      } else {
        debugPrint('Call $callId not checked: $e');
      }
    } on Object catch (e) {
      debugPrint('Call $callId not checked: $e');
    }
  }

  int _show(IncomingCall call, {required CallPhase phase}) {
    final session = _begin();
    _incoming = call;
    state = CallState(
      session: session,
      callId: call.callId,
      chatId: call.chatId,
      peer: call.peer,
      isGroup: call.isGroup,
      type: call.type,
      phase: phase,
      cameraOn: call.type.isVideo,
      speakerOn: call.type.isVideo,
      caller: call.isGroup && call.callerId.isNotEmpty
          ? User(id: call.callerId, name: call.callerName)
          : null,
    );
    return session;
  }

  /// Answers the call ringing here, from the call screen.
  Future<void> answer() async {
    final call = _incoming;
    if (state?.phase != CallPhase.incoming || call == null) return;
    unawaited(_alerts.answeredInApp(call));
    await _join(call);
  }

  Future<void> _join(IncomingCall call) async {
    final session = _session;
    if (!_isCurrent(session)) return;
    _ringCheck?.cancel();
    _stayUnlocked();
    if (!_canUseApp) {
      // The server takes no calls from a locked app.
      _update(
        session,
        (c) => c.copyWith(phase: CallPhase.connecting, waitingForPin: true),
      );
      return;
    }
    _update(
      session,
      (c) => c.copyWith(phase: CallPhase.connecting, waitingForPin: false),
    );
    // Looked for while the server is told.
    final finding = _findKey(session, call.callId, call.chatId);
    try {
      final join = await _calls.join(call.callId);
      final key = _isCurrent(session) ? await finding : null;
      if (!_isCurrent(session)) {
        await _calls.end(call.callId).catchError((Object _) => false);
        return;
      }
      if (key == null) {
        _finish(session, reason: _noKey.message);
        await _calls.end(call.callId).catchError((Object _) => false);
        return;
      }
      _update(session, (c) => c.copyWith(isGroup: c.isGroup || join.isGroup));
      await _connect(session, join, key);
      _answered(session);
    } on Object catch (e) {
      if (!_isCurrent(session)) return;
      final over =
          e is ApiException && (e.statusCode == 410 || e.statusCode == 404);
      _finish(session, reason: over ? 'The call has ended' : _describe(e));
    }
  }

  void _answerAfterPin() {
    final call = _incoming;
    if ((state?.waitingForPin ?? false) && call != null) _join(call);
  }

  Future<void> _connect(int session, CallJoin join, CallKey key) async {
    _key = key;
    _update(session, (call) => call.copyWith(isEncrypted: true));
    final media = ref.read(callMediaFactoryProvider)();
    _media = media;
    _mediaEvents = media.events.listen((event) => _onMedia(session, event));
    final call = state;
    final camera = call?.cameraOn ?? false;
    await media.connect(
      join.livekitUrl,
      join.token,
      camera: camera,
      key: key.secret,
    );
    if (!_isCurrent(session)) return;
    // Changed before the call connected.
    if (call != null && camera != call.type.isVideo) {
      _report(join.callId, CallActivity.camera(on: camera));
    }
    await _startRoute(
      session,
      media,
      join.callId,
    ).catchError((Object e) => debugPrint('Call audio: $e'));
    final micOn = state?.micOn ?? true;
    if (!micOn) {
      await media.setMicrophone(false);
      _report(join.callId, CallActivity.micMuted);
    }
    // Held while it connected. Last, so the hold mutes only what's on; and
    // those already in the room are told (who joins later is, on joining).
    if ((state?.onHold ?? false) && _isCurrent(session)) {
      unawaited(_signal(const HoldSignal(held: true)));
      await media.setOnHold(true);
    }
  }

  void _onMedia(int session, CallMediaEvent event) {
    if (!_isCurrent(session)) return;
    switch (event) {
      case RemoteJoined(:final userId):
        _others.add(userId);
        _update(session, (call) => call.copyWith(others: _others.length));
        _answered(session);
        // Someone who joins late sees this phone's hand up too, and that
        // it has the call on hold.
        if (state?.handRaised ?? false) {
          unawaited(_signal(const HandSignal(raised: true)));
        }
        if (state?.onHold ?? false) {
          unawaited(_signal(const HoldSignal(held: true)));
        }
      case RemoteLeft(:final userId):
        _others.remove(userId);
        _update(
          session,
          (call) => call.copyWith(
            others: _others.length,
            raisedHands: {...call.raisedHands}..remove(userId),
            othersOnHold: {...call.othersOnHold}..remove(userId),
          ),
        );
        // A 1:1 call is over when the other person leaves.
        final call = state;
        if (call != null &&
            !call.isGroup &&
            call.phase == CallPhase.connected &&
            _others.isEmpty) {
          hangUp();
        }
      case RemoteNotEncrypted():
        // In a group call the others go on.
        final call = state;
        if (call != null && !call.isGroup) {
          hangUp(
            reason: '${call.peer.name} needs the latest ChatWBee for calls.',
          );
        }
      case MediaReconnecting(:final reconnecting):
        _update(session, (call) => call.copyWith(reconnecting: reconnecting));
      case MediaClosed():
        hangUp();
      case ScreenShareChanged(:final sharing):
        _update(session, (call) => call.copyWith(sharingScreen: sharing));
      case RemoteSignal(:final userId, signal: ReactionSignal(:final emoji)):
        if (!_reactions.isClosed) {
          _reactions.add(CallReaction(userId, emoji));
        }
      case RemoteSignal(:final userId, signal: HandSignal(:final raised)):
        _update(
          session,
          (call) => call.copyWith(
            raisedHands: raised
                ? {...call.raisedHands, userId}
                : ({...call.raisedHands}..remove(userId)),
          ),
        );
      case RemoteSignal(:final userId, signal: HoldSignal(:final held)):
        _update(
          session,
          (call) => call.copyWith(
            othersOnHold: held
                ? {...call.othersOnHold, userId}
                : ({...call.othersOnHold}..remove(userId)),
          ),
        );
    }
  }

  /// The phone held the call for another one, e.g. the user answered a
  /// normal call, or it's back: as on WhatsApp, nothing goes out and the
  /// others aren't heard meanwhile, and they're told.
  Future<void> _hold(bool held) async {
    final session = _session;
    final call = state;
    if (call == null ||
        !call.isLive ||
        call.phase == CallPhase.incoming ||
        call.onHold == held) {
      return;
    }
    state = call.copyWith(onHold: held);
    if (held) {
      unawaited(_ringback.stop());
    } else if (call.phase == CallPhase.calling) {
      unawaited(_ringback.start());
    }
    final media = _media;
    if (media == null) return; // Held once connected.
    // The others are told first, before the phone gives the audio away.
    unawaited(_signal(HoldSignal(held: held)));
    try {
      await media.setOnHold(held);
    } on Object catch (e) {
      debugPrint('Call hold failed: $e');
    }
    if (!_isCurrent(session)) return;
    final route = _wantedRoute;
    if (held || route == null) return;
    // The other call had the audio: back where it played.
    try {
      final routed = state?.audioRoutes != null;
      await _route(media, routed ? call.callId : null, route);
      await _checkRoutes(session);
    } on Object catch (e) {
      debugPrint('Call audio after the hold: $e');
    }
  }

  /// Sends everyone on the call [emoji], as WhatsApp's call reactions.
  Future<void> react(String emoji) async {
    final call = state, me = myId;
    if (call == null || call.phase != CallPhase.connected) return;
    if (me != null && !_reactions.isClosed) {
      _reactions.add(CallReaction(me, emoji));
    }
    await _signal(ReactionSignal(emoji));
  }

  /// WhatsApp's "Raise hand", or lowers it again.
  Future<void> setHandRaised(bool raised) async {
    final call = state;
    if (call == null ||
        call.phase != CallPhase.connected ||
        call.handRaised == raised) {
      return;
    }
    state = call.copyWith(handRaised: raised);
    await _signal(HandSignal(raised: raised));
  }

  /// Fire and forget: a lost reaction doesn't stop the call.
  Future<void> _signal(CallSignal signal) async {
    try {
      await _media?.send(signal);
    } on Object catch (e) {
      debugPrint('Call signal not sent: $e');
    }
  }

  void _answered(int session) {
    final call = state;
    if (call == null || !_isCurrent(session)) return;
    if (call.phase == CallPhase.connected) return;
    _noAnswer?.cancel();
    unawaited(_ringback.stop());
    state = call.copyWith(
      phase: CallPhase.connected,
      connectedAt: clock.now(),
      remoteRinging: false,
    );
    final callId = call.callId;
    if (callId != null) {
      // Telecom can move the audio when the call becomes active (Android).
      unawaited(
        _alerts.connected(callId).then((_) async {
          final route = _wantedRoute;
          // Only where the phone routes the call itself (Android).
          if (route == null || state?.audioRoutes == null) return;
          await _alerts.setAudioRoute(callId, route);
          await _checkRoutes(session);
        }),
      );
    }
  }

  /// Declines the call ringing here.
  Future<void> decline() async {
    final call = state;
    final callId = call?.callId;
    if (call?.phase != CallPhase.incoming || callId == null) return;
    _finish(_session, quiet: true);
    try {
      await _calls.decline(callId);
    } on Object catch (e) {
      debugPrint('Declining failed: $e');
    }
  }

  /// Leaves the call, or stops calling.
  Future<void> hangUp({String? reason}) async {
    final call = state;
    if (call == null || !call.isLive) return;
    if (call.phase == CallPhase.incoming) return decline();
    _finish(_session, reason: reason ?? 'Call ended');
    final callId = call.callId;
    if (callId == null || call.waitingForPin) return;
    try {
      await _calls.end(callId);
    } on Object catch (e) {
      debugPrint('Hanging up failed: $e');
    }
  }

  /// A call event pushed by the server (msg_type 20–27, MOBILE_INTEGRATION
  /// §12).
  void onPush(PushEvent event) {
    final data = event.data;
    final type = data['msg_type'];
    if (type == '20') {
      final call = IncomingCall.fromPush(data);
      if (call != null) incoming(call);
      return;
    }
    final callId = data['callId'];
    final call = state;
    if (call == null || !call.isLive || call.callId != callId) {
      // Not the app's call, but the phone may ring for it: the system UI
      // did, from a push while the app was in the background.
      if (callId != null && const {'22', '23', '25', '27'}.contains(type)) {
        unawaited(_alerts.end(callId, missed: type == '23' || type == '25'));
      }
      return;
    }
    final session = _session;
    switch (type) {
      case '21' when call.outgoing:
        _answered(session);
      case '22' when call.outgoing && !call.isGroup:
        _finish(session, reason: 'Call declined');
      case '23':
        // Ringing here, it's a missed call: the caller gave up.
        final ringing = call.phase == CallPhase.incoming;
        _finish(session, reason: 'Call ended', quiet: ringing, missed: ringing);
      case '25':
        _finish(
          session,
          reason: 'No answer',
          quiet: !call.outgoing,
          missed: !call.outgoing,
        );
      case '26' when call.outgoing && call.phase == CallPhase.calling:
        state = call.copyWith(remoteRinging: true);
      case '27' when call.phase == CallPhase.incoming:
        // Answered or declined on another of the user's phones.
        _finish(session, quiet: true);
    }
  }

  void _onAction(CallAction action) {
    final call = state;
    // iOS sends some ids in capitals.
    final ours =
        call != null &&
        call.isLive &&
        call.callId?.toLowerCase() == action.callId.toLowerCase();
    switch (action) {
      case CallAccepted(call: final details):
        if (ours && call.phase == CallPhase.incoming) {
          _join(_incoming!);
        } else if (!ours && !_busy && details != null) {
          // Answered before the app knew about it, e.g. it was closed.
          _show(details, phase: CallPhase.connecting);
          _join(details);
        }
      case CallDeclined():
        if (ours) decline();
      case CallHungUp():
        if (ours) hangUp();
      case CallRinging(call: final details):
        // E.g. iOS's VoIP push woke the app in the background.
        if (!ours && details != null) {
          unawaited(incoming(details, ringing: true));
        }
      case CallTimedOut():
        if (ours && call.phase == CallPhase.incoming) {
          _finish(_session, quiet: true);
        }
      case CallMuted(:final muted):
        if (ours && call.micOn == muted) setMicrophone(!muted);
      case CallHeld(:final held):
        if (ours) unawaited(_hold(held));
    }
  }

  /// Calls the system UI rang or answered while the app was closed.
  Future<void> _pickUpSystemCalls() async {
    for (final shown in await _alerts.active()) {
      final details = shown.call;
      if (details == null || _busy) continue;
      if (shown.accepted) {
        _show(details, phase: CallPhase.connecting);
        await _join(details);
      } else {
        await incoming(details, ringing: true);
      }
    }
  }

  void _finish(
    int session, {
    String? reason,
    bool quiet = false,
    bool missed = false,
  }) {
    final call = state;
    if (call == null || !_isCurrent(session)) return;
    _noAnswer?.cancel();
    _ringCheck?.cancel();
    _routesCheck?.cancel();
    unawaited(_ringback.stop());
    _mediaEvents?.cancel();
    _mediaEvents = null;
    final media = _media;
    _media = null;
    unawaited(media?.disconnect());
    final callId = call.callId;
    if (callId != null) unawaited(_alerts.end(callId, missed: missed));
    _incoming = null;
    _key = null;
    _others.clear();
    final keptUnlocked = _keepUnlocked;
    _keepUnlocked = null;
    keptUnlocked?.complete();

    if (quiet) {
      state = null;
      return;
    }
    state = call.copyWith(
      phase: CallPhase.ended,
      endReason: reason ?? 'Call ended',
      reconnecting: false,
      remoteRinging: false,
      sharingScreen: false,
      handRaised: false,
      raisedHands: const {},
      onHold: false,
      othersOnHold: const {},
    );
    _clear = Timer(showEndedFor, () {
      if (session == _session && state?.phase == CallPhase.ended) {
        state = null;
      }
    });
  }

  /// While a call is on, the app stays unlocked in the background; after
  /// it, it locks if it's still there.
  void _stayUnlocked() {
    if (_keepUnlocked != null) return;
    final done = _keepUnlocked = Completer<void>();
    final auth = ref.read(authProvider.notifier);
    unawaited(
      auth
          .keepUnlockedWhile(() => done.future)
          .then((_) => auth.lockIfAway())
          .catchError((Object e) => debugPrint('Locking after a call: $e')),
    );
  }

  /// Not while the call is on hold: it comes back as it was.
  bool get _held => state?.onHold ?? false;

  /// How long "Resume" waits for the phone to take the call off hold.
  static const resumeWait = Duration(seconds: 3);

  /// "Resume" on the call screen, as on WhatsApp: the phone takes the call
  /// off hold, and holds the other call if it's still going. `false` if
  /// it's still on hold after [resumeWait], e.g. the phone wouldn't.
  Future<bool> resume() async {
    final call = state, callId = call?.callId;
    if (call == null || !call.onHold || callId == null) return true;
    final session = _session;
    bool held() => _isCurrent(session) && _held;
    if (!await _alerts.resume(callId)) {
      // No system call holds it.
      await _hold(false);
      return true;
    }
    const step = Duration(milliseconds: 100);
    for (var waited = Duration.zero; waited < resumeWait && held();) {
      await Future<void>.delayed(step);
      waited += step;
    }
    return !held();
  }

  Future<void> setMicrophone(bool on) async {
    if (_held) return;
    await _toggle(
      (call) => call.copyWith(micOn: on),
      (media) => media.setMicrophone(on),
      report: state?.micOn == on ? null : CallActivity.mic(on: on),
    );
  }

  /// The speaker button without a Bluetooth headset: the loudspeaker, or
  /// back to the earpiece (or a wired headset).
  Future<void> setSpeaker(bool on) => setAudioRoute(
    on
        ? AudioRoute.speaker
        : state?.audioRoutes?.offSpeaker ?? AudioRoute.earpiece,
  );

  /// Plays the call on [route], picked from the list WhatsApp shows when
  /// a Bluetooth headset is there.
  Future<void> setAudioRoute(AudioRoute route) {
    final session = _session;
    return _toggle(
      (call) => call.copyWith(
        speakerOn: route == AudioRoute.speaker,
        audioRoutes: call.audioRoutes?.withCurrent(route),
      ),
      (media) async {
        await _route(media, state?.callId, route, picked: true);
        await _checkRoutes(session);
      },
    );
  }

  /// Where a call starts: a Bluetooth or wired headset if there is one,
  /// else the speaker for video and the earpiece for voice.
  Future<void> _startRoute(int session, CallMedia media, String callId) async {
    final routes = await _alerts.audioRoutes(callId);
    if (!_isCurrent(session)) return;
    final speaker = state?.speakerOn ?? false;
    final route = routes == null
        ? (speaker ? AudioRoute.speaker : AudioRoute.earpiece)
        : routes.hasBluetooth || routes.available.contains(AudioRoute.wired)
        ? routes.offSpeaker
        : (speaker ? AudioRoute.speaker : routes.offSpeaker);
    await _route(media, routes == null ? null : callId, route);
    if (routes == null || !_isCurrent(session)) return;
    _routesCheck?.cancel();
    _routesCheck = Timer.periodic(routesEvery, (_) => _checkRoutes(session));
    await _checkRoutes(session);
  }

  /// Plays the call's audio on [route]. LiveKit plays it; on Android
  /// Telecom hosts the call and puts back routes set around it, so it's
  /// told last. [picked] by the user: the speaker even over a headset.
  Future<void> _route(
    CallMedia media,
    String? callId,
    AudioRoute route, {
    bool picked = false,
  }) async {
    _wantedRoute = route;
    final speaker = route == AudioRoute.speaker;
    await media.setSpeaker(speaker, force: picked && speaker);
    if (callId != null) await _alerts.setAudioRoute(callId, route);
  }

  /// Where the audio goes now, e.g. a headset was plugged in.
  Future<void> _checkRoutes(int session) async {
    final callId = state?.callId;
    if (callId == null || !_isCurrent(session)) return;
    final routes = await _alerts.audioRoutes(callId);
    final call = state;
    if (routes == null || call == null || !_isCurrent(session)) return;
    if (routes == call.audioRoutes) return;
    final current = routes.current;
    state = call.copyWith(
      audioRoutes: routes,
      speakerOn: current == null ? null : current == AudioRoute.speaker,
    );
  }

  /// Turning the camera on in a voice call makes it a video call; the
  /// server logs that from the camera_on.
  Future<void> setCamera(bool on) async {
    if (_held) return;
    await _toggle(
      (call) => call.copyWith(cameraOn: on),
      (media) => media.setCamera(on),
      report: state?.cameraOn == on ? null : CallActivity.camera(on: on),
    );
  }

  /// Shows everyone this phone's screen, as WhatsApp does, or stops. The
  /// phone asks the user first; saying no changes nothing. On iOS the
  /// screen is shared once the broadcast starts (ScreenShareChanged).
  Future<void> setScreenShare(bool on) async {
    final session = _session;
    final call = state, media = _media;
    if (call == null ||
        media == null ||
        call.phase != CallPhase.connected ||
        call.sharingScreen == on ||
        _sharingChanging) {
      return;
    }
    _sharingChanging = true;
    try {
      final sharing = await media.setScreenShare(on);
      _update(session, (call) => call.copyWith(sharingScreen: sharing));
    } on Object catch (e) {
      debugPrint('Screen sharing failed: $e');
      _update(session, (call) => call.copyWith(sharingScreen: false));
      if (on) throw const CallException("Couldn't share your screen.");
    } finally {
      _sharingChanging = false;
    }
  }

  Future<void> switchCamera() async {
    if (_held) return;
    try {
      await _media?.switchCamera();
    } on Object catch (e) {
      debugPrint('Switching camera failed: $e');
    }
  }

  /// [report] is for the call log, once [apply] has worked.
  Future<void> _toggle(
    CallState Function(CallState call) change,
    Future<void> Function(CallMedia media) apply, {
    CallActivity? report,
  }) async {
    final session = _session;
    final before = state;
    if (before == null || !before.isLive) return;
    state = change(before);
    final media = _media;
    if (media == null) return; // Applied once connected.
    try {
      await apply(media);
      if (report != null && _isCurrent(session)) {
        _report(state?.callId, report);
      }
    } on Object catch (e) {
      debugPrint('Call setting failed: $e');
      _update(
        session,
        (call) => call.copyWith(
          micOn: before.micOn,
          cameraOn: before.cameraOn,
          speakerOn: before.speakerOn,
        ),
      );
    }
  }

  /// Mute and camera changes, which LiveKit doesn't show the server. Fire
  /// and forget: the call goes on without them.
  void _report(String? callId, CallActivity event) {
    if (callId == null) return;
    unawaited(
      _calls
          .activity(callId, event)
          .catchError((Object e) => debugPrint('Call activity not sent: $e')),
    );
  }

  /// Rings someone else into the call, which becomes a group call. If
  /// they're not in its chat they don't have its key yet.
  Future<void> invite(String userId) async {
    final call = state, key = _key;
    final callId = call?.callId;
    if (call == null || callId == null || key == null || !call.isLive) return;
    final members = _chat(call.chatId)?.members ?? const <ChatMember>[];
    if (!members.any((member) => member.user.id == userId)) {
      await _keys.shareWith(userId, key);
    }
    await _calls.invite(callId, userId);
    _update(_session, (call) => call.copyWith(isGroup: true));
  }

  static String _describe(Object error) => switch (error) {
    ApiException(:final message) => message,
    CallException(:final message) => message,
    E2eeException(:final message) => message,
    _ => "Couldn't connect the call. Check your internet connection.",
  };
}

final callProvider = NotifierProvider<CallController, CallState?>(
  CallController.new,
);
