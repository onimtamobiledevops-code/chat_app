import 'dart:async';

import 'package:flutter/foundation.dart';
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

/// A call's audio and video, sent and received through LiveKit.
abstract class CallMedia {
  Stream<CallMediaEvent> get events;

  /// The LiveKit room, for showing video; `null` in tests.
  Room? get room;

  /// Joins the room with the microphone on, and the camera if [camera].
  Future<void> connect(String url, String token, {required bool camera});

  /// How many other people are in the room.
  int get remoteCount;

  Future<void> setMicrophone(bool on);

  Future<void> setCamera(bool on);

  /// Front to back camera, or back to front.
  Future<void> switchCamera();

  /// Loudspeaker, or the earpiece. A headset still wins unless [force].
  Future<void> setSpeaker(bool on, {bool force = false});

  /// Leaves the room. Safe to call more than once.
  Future<void> disconnect();
}

class LiveKitCallMedia implements CallMedia {
  final _events = StreamController<CallMediaEvent>.broadcast();
  Room? _room;
  EventsListener<RoomEvent>? _listener;
  bool _leaving = false;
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
  Future<void> connect(String url, String token, {required bool camera}) async {
    final room = Room(
      roomOptions: const RoomOptions(
        adaptiveStream: true,
        dynacast: true,
        defaultCameraCaptureOptions: CameraCaptureOptions(
          cameraPosition: CameraPosition.front,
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
    await _room?.localParticipant?.setMicrophoneEnabled(on);
  }

  @override
  Future<void> setCamera(bool on) async {
    await _room?.localParticipant?.setCameraEnabled(
      on,
      cameraCaptureOptions: CameraCaptureOptions(cameraPosition: _camera),
    );
  }

  @override
  Future<void> switchCamera() async {
    final publications = _room?.localParticipant?.videoTrackPublications;
    final track = publications == null || publications.isEmpty
        ? null
        : publications.first.track;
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
  Future<void> disconnect() async {
    if (_leaving) return;
    _leaving = true;
    final room = _room, listener = _listener;
    _room = null;
    _listener = null;
    try {
      await listener?.dispose();
      await room?.disconnect();
      await room?.dispose();
    } on Object catch (e) {
      debugPrint('Leaving the call room failed: $e');
    }
    await _events.close();
  }
}

/// Makes the media for each call. Tests put a fake here.
final callMediaFactoryProvider = Provider<CallMedia Function()>(
  (ref) => LiveKitCallMedia.new,
);
