import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:livekit_client/livekit_client.dart';

/// What happens in a call's media room.
sealed class CallMediaEvent {
  const CallMediaEvent();
}

/// Someone else is in the room: they answered, or joined a group call.
class RemoteJoined extends CallMediaEvent {
  final String userId;

  const RemoteJoined(this.userId);
}

class RemoteLeft extends CallMediaEvent {
  final String userId;

  const RemoteLeft(this.userId);
}

/// Someone's audio or video came without the call's encryption, so it isn't
/// played: their app is too old to have the key, and can't hear this phone.
class RemoteNotEncrypted extends CallMediaEvent {
  const RemoteNotEncrypted();
}

/// The connection dropped and is being restored, or is back.
class MediaReconnecting extends CallMediaEvent {
  final bool reconnecting;

  const MediaReconnecting(this.reconnecting);
}

/// The room closed without being asked to: the call ended on the server,
/// or the connection was lost for good.
class MediaClosed extends CallMediaEvent {
  const MediaClosed();
}

/// This phone started or stopped sharing its screen away from the call
/// screen: iOS's broadcast started, or was stopped from the status bar or
/// Android's notification.
class ScreenShareChanged extends CallMediaEvent {
  final bool sharing;

  const ScreenShareChanged(this.sharing);
}

/// Someone else on the call sent [signal].
class RemoteSignal extends CallMediaEvent {
  final String userId;
  final CallSignal signal;

  const RemoteSignal(this.userId, this.signal);
}

/// What one phone on a call tells the others besides its audio and video:
/// WhatsApp's call reactions, raised hands and "on hold". Sent as LiveKit
/// data, which the call's key encrypts like its audio and video.
sealed class CallSignal {
  const CallSignal();

  /// The LiveKit data topic.
  static const topic = 'chatwbee.call';

  /// The longest emoji taken, in UTF-16 units: a family or a flag fits.
  static const maxEmoji = 16;

  Map<String, Object?> toJson();

  List<int> encode() => utf8.encode(jsonEncode(toJson()));

  /// `null` for anything else, e.g. from a newer app.
  static CallSignal? decode(List<int> data) {
    try {
      final json = jsonDecode(utf8.decode(data));
      if (json is! Map) return null;
      return switch (json['type']) {
        'reaction' => switch (json['emoji']) {
          final String emoji
              when emoji.isNotEmpty && emoji.length <= maxEmoji =>
            ReactionSignal(emoji),
          _ => null,
        },
        'hand' => HandSignal(raised: json['raised'] == true),
        'hold' => HoldSignal(held: json['held'] == true),
        _ => null,
      };
    } on FormatException {
      return null;
    }
  }
}

/// An emoji for everyone on the call.
class ReactionSignal extends CallSignal {
  final String emoji;

  const ReactionSignal(this.emoji);

  @override
  Map<String, Object?> toJson() => {'type': 'reaction', 'emoji': emoji};
}

/// A hand raised, or lowered.
class HandSignal extends CallSignal {
  final bool raised;

  const HandSignal({required this.raised});

  @override
  Map<String, Object?> toJson() => {'type': 'hand', 'raised': raised};
}

/// The call is on hold on the sender's phone, e.g. they answered a normal
/// call, or it's back.
class HoldSignal extends CallSignal {
  final bool held;

  const HoldSignal({required this.held});

  @override
  Map<String, Object?> toJson() => {'type': 'hold', 'held': held};
}

/// A call's audio and video, sent and received through LiveKit.
abstract class CallMedia {
  Stream<CallMediaEvent> get events;

  /// The LiveKit room, for showing video; `null` in tests.
  Room? get room;

  /// Joins the room with the microphone on, and the camera if [camera].
  /// Audio, video and the shared screen are end-to-end encrypted with [key],
  /// everyone's on the call (MOBILE_INTEGRATION §11).
  Future<void> connect(
    String url,
    String token, {
    required bool camera,
    required String key,
  });

  /// How many other people are in the room.
  int get remoteCount;

  Future<void> setMicrophone(bool on);

  Future<void> setCamera(bool on);

  /// Front to back camera, or back to front.
  Future<void> switchCamera();

  /// Loudspeaker, or the earpiece. A headset still wins unless [force].
  Future<void> setSpeaker(bool on, {bool force = false});

  /// This phone can show the call its screen.
  bool get canShareScreen;

  /// Shows everyone on the call this phone's screen, or stops: whether
  /// it's shared now. `false` too when the user said no to sharing.
  Future<bool> setScreenShare(bool on);

  /// The phone has the call on hold for another one, or it's back: what
  /// this phone sends stops, and nothing of the others' is heard, someone
  /// who joins meanwhile included. The microphone and camera are muted,
  /// not stopped, so they come back without being asked for again, which
  /// an app in the background may not be let do.
  Future<void> setOnHold(bool held);

  /// Tells everyone else on the call [signal].
  Future<void> send(CallSignal signal);

  /// Leaves the room. Safe to call more than once.
  Future<void> disconnect();
}

class LiveKitCallMedia implements CallMedia {
  /// Android: the foreground service screen capture runs in
  /// (android/…/ScreenShareService.kt). iOS: asks the Broadcast Upload
  /// Extension (ios/ScreenShare) to stop.
  static const _screenService = MethodChannel('chatwbee/screen_share');

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  static bool get _isIOS =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  final _events = StreamController<CallMediaEvent>.broadcast();
  Room? _room;
  BaseKeyProvider? _keys;
  EventsListener<RoomEvent>? _listener;
  bool _leaving = false;
  bool _sharing = false;
  bool _held = false;

  /// What the hold muted, to unmute when it ends.
  final _heldTracks = <LocalTrackPublication>{};

  /// The last hold or resume: the next waits for it, or a quick resume
  /// could find the tracks not muted yet, and they'd stay muted.
  Future<void> _holdChange = Future.value();
  CameraPosition _camera = CameraPosition.front;

  @override
  Stream<CallMediaEvent> get events => _events.stream;

  @override
  Room? get room => _room;

  @override
  int get remoteCount => _room?.remoteParticipants.length ?? 0;

  void _add(CallMediaEvent event) {
    if (!_events.isClosed && !_leaving) _events.add(event);
  }

  @override
  Future<void> connect(
    String url,
    String token, {
    required bool camera,
    required String key,
  }) async {
    final keys = await BaseKeyProvider.create(
      // Nothing goes out, or is played, before its encryption is ready.
      discardFrameWhenCryptorNotReady: true,
    );
    await keys.setSharedKey(key);
    if (_leaving) return keys.keyProvider.dispose();
    _keys = keys;
    final room = Room(
      roomOptions: RoomOptions(
        adaptiveStream: true,
        dynacast: true,
        encryption: E2EEOptions(keyProvider: keys),
        defaultCameraCaptureOptions: const CameraCaptureOptions(
          cameraPosition: CameraPosition.front,
        ),
        // iOS: the whole screen, through the Broadcast Upload Extension.
        defaultScreenShareCaptureOptions: const ScreenShareCaptureOptions(
          useiOSBroadcastExtension: true,
        ),
      ),
    );
    _room = room;
    _listener = room.createListener()
      ..on<ParticipantConnectedEvent>(
        (event) => _add(RemoteJoined(event.participant.identity)),
      )
      ..on<ParticipantDisconnectedEvent>(
        (event) => _add(RemoteLeft(event.participant.identity)),
      )
      ..on<TrackSubscribedEvent>((event) {
        if (event.publication.encryptionType == EncryptionType.kNone) {
          unawaited(event.publication.unsubscribe());
          _add(const RemoteNotEncrypted());
        } else if (_held && event.track is RemoteAudioTrack) {
          // Came while the call is on hold.
          unawaited(_play(event.publication, false));
        }
      })
      ..on<LocalTrackPublishedEvent>((event) {
        if (event.publication.source == TrackSource.screenShareVideo) {
          _add(const ScreenShareChanged(true));
        }
      })
      ..on<LocalTrackUnpublishedEvent>((event) {
        if (event.publication.source == TrackSource.screenShareVideo) {
          _add(const ScreenShareChanged(false));
        }
      })
      ..on<DataReceivedEvent>((event) {
        if (event.topic != CallSignal.topic) return;
        final from = event.participant?.identity ?? event.participantIdentity;
        final signal = CallSignal.decode(event.data);
        if (from.isNotEmpty && signal != null) _add(RemoteSignal(from, signal));
      })
      ..on<RoomReconnectingEvent>((_) => _add(const MediaReconnecting(true)))
      ..on<RoomReconnectedEvent>((_) => _add(const MediaReconnecting(false)))
      ..on<RoomDisconnectedEvent>((event) {
        debugPrint('Call media closed: ${event.reason}');
        _add(const MediaClosed());
      });

    await room.connect(url, token);
    final me = room.localParticipant;
    await me?.setMicrophoneEnabled(true);
    if (camera) {
      try {
        await me?.setCameraEnabled(true);
      } on Object catch (e) {
        debugPrint('No camera: $e');
      }
    }
    // Already there, e.g. joining a group call that's running.
    for (final participant in room.remoteParticipants.values) {
      _add(RemoteJoined(participant.identity));
    }
  }

  @override
  Future<void> setMicrophone(bool on) async {
    // Turned off while held: it stays off when the hold ends.
    if (!on) _unhold(TrackSource.microphone);
    await _room?.localParticipant?.setMicrophoneEnabled(on);
  }

  @override
  Future<void> setCamera(bool on) async {
    if (!on) _unhold(TrackSource.camera);
    await _room?.localParticipant?.setCameraEnabled(
      on,
      cameraCaptureOptions: CameraCaptureOptions(cameraPosition: _camera),
    );
  }

  @override
  Future<void> switchCamera() async {
    // The camera's, not the shared screen's.
    final track = _room?.localParticipant?.videoTrackPublications
        .where((publication) => publication.source == TrackSource.camera)
        .firstOrNull
        ?.track;
    if (track == null) return;
    final next = _camera == CameraPosition.front
        ? CameraPosition.back
        : CameraPosition.front;
    await track.setCameraPosition(next);
    _camera = next;
  }

  @override
  Future<void> setSpeaker(bool on, {bool force = false}) =>
      AudioManager.instance.setSpeakerOutputPreferred(on, force: force);

  @override
  bool get canShareScreen => _isAndroid || _isIOS;

  @override
  Future<bool> setScreenShare(bool on) async {
    final me = _room?.localParticipant;
    if (me == null || !canShareScreen) return false;
    if (!on) {
      _sharing = false;
      try {
        await me.setScreenShareEnabled(false);
      } finally {
        await _stopScreenService();
      }
      return false;
    }
    if (_isIOS) {
      // iOS's broadcast sheet. The screen is shared once the user starts
      // the broadcast there, which ScreenShareChanged tells.
      _sharing = true;
      await me.setScreenShareEnabled(true);
      return me.isScreenShareEnabled();
    }
    // Android's own "start recording or casting?" first; then the capture
    // needs the foreground service, started after the user agreed.
    if (!await Hardware.instance.requestCapturePermission()) return false;
    final started = await _screenService
        .invokeMethod<bool>('start')
        .timeout(const Duration(seconds: 5), onTimeout: () => false);
    if (started != true) {
      throw StateError("The screen sharing service didn't start.");
    }
    try {
      await me.setScreenShareEnabled(true);
    } on Object {
      await _stopScreenService();
      rethrow;
    }
    _sharing = true;
    _screenService.setMethodCallHandler(_onScreenService);
    return true;
  }

  @override
  Future<void> setOnHold(bool held) {
    final change = _holdChange.then((_) => _setOnHold(held));
    _holdChange = change.catchError((Object _) {});
    return change;
  }

  /// Holding again mutes what came on since, e.g. while it connected.
  Future<void> _setOnHold(bool held) async {
    _held = held;
    final room = _room;
    if (room == null) return;
    if (held) {
      final sending = [
        for (final publication
            in room.localParticipant?.trackPublications.values ??
                const <LocalTrackPublication>[])
          if (!publication.muted) publication,
      ];
      _heldTracks.addAll(sending);
      await Future.wait([
        for (final publication in sending) publication.mute(stopOnMute: false),
      ]);
    } else {
      final muted = [..._heldTracks];
      _heldTracks.clear();
      await Future.wait([
        for (final publication in muted) publication.unmute(stopOnMute: false),
      ]);
    }
    await Future.wait([
      for (final person in room.remoteParticipants.values)
        for (final publication in person.audioTrackPublications)
          _play(publication, !held),
    ]);
  }

  /// The hold's end leaves [source] as it is.
  void _unhold(TrackSource source) =>
      _heldTracks.removeWhere((publication) => publication.source == source);

  /// Plays [publication]'s audio, or stops: at once on this phone, and the
  /// server stops sending it meanwhile.
  static Future<void> _play(RemoteTrackPublication publication, bool on) async {
    final track = publication.track;
    if (on) {
      await publication.enable();
      await track?.enable();
    } else {
      await track?.disable();
      await publication.disable();
    }
  }

  @override
  Future<void> send(CallSignal signal) async {
    await _room?.localParticipant?.publishData(
      signal.encode(),
      reliable: true,
      topic: CallSignal.topic,
    );
  }

  /// The notification's "Stop sharing".
  Future<void> _onScreenService(MethodCall call) async {
    if (call.method != 'stopAsked' || !_sharing) return;
    try {
      await setScreenShare(false);
    } on Object catch (e) {
      debugPrint('Stopping screen sharing failed: $e');
    }
    _add(const ScreenShareChanged(false));
  }

  /// Android: stops the service. iOS: ends the broadcast.
  Future<void> _stopScreenService() async {
    if (_isAndroid) _screenService.setMethodCallHandler(null);
    try {
      await _screenService.invokeMethod<void>('stop');
    } on Object catch (e) {
      debugPrint('Stopping the screen sharing service failed: $e');
    }
  }

  @override
  Future<void> disconnect() async {
    if (_leaving) return;
    _leaving = true;
    final room = _room, listener = _listener, keys = _keys;
    _room = null;
    _listener = null;
    _keys = null;
    try {
      await listener?.dispose();
      await room?.disconnect();
      await room?.dispose();
      await keys?.keyProvider.dispose();
    } on Object catch (e) {
      debugPrint('Leaving the call room failed: $e');
    }
    if (_sharing) {
      _sharing = false;
      await _stopScreenService();
    }
    await _events.close();
  }
}

/// Makes the media for each call. Tests put a fake here.
final callMediaFactoryProvider = Provider<CallMedia Function()>(
  (ref) => LiveKitCallMedia.new,
);
