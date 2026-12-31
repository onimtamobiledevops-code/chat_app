import 'dart:async';
import 'dart:convert';

import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/core/notifications/push_notification_service.dart';
import 'package:chat_app/data/models/call_key.dart';
import 'package:chat_app/data/models/call_models.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/data/repositories/calls_repository.dart';
import 'package:chat_app/data/repositories/chat_repository.dart';
import 'package:chat_app/data/repositories/e2ee_repository.dart';
import 'package:chat_app/features/auth/providers/auth_provider.dart';
import 'package:chat_app/features/calls/providers/call_provider.dart';
import 'package:chat_app/features/calls/services/call_alerts.dart';
import 'package:chat_app/features/calls/services/call_media.dart';
import 'package:chat_app/features/calls/services/ringback.dart';
import 'package:chat_app/features/chats/providers/chats_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'call_fakes.dart';

const _kasun = User(id: '+94771234568', name: 'Kasun Silva');

/// Signed in; unlocked unless [unlocked] is false.
class _SignedIn extends AuthNotifier {
  _SignedIn({this.unlocked = true});

  final bool unlocked;
  int locks = 0;

  @override
  Future<Account?> build() async => Account(
    user: const User(id: '+94771234567', name: 'Demo User'),
    status: AccountStatus.approved,
    device: DeviceStatus(
      pinStatus: unlocked ? PinStatus.unlocked : PinStatus.locked,
    ),
  );

  @override
  Future<void> lock() async => locks++;

  void enterPin() {
    final account = state.value!;
    state = AsyncData(
      account.copyWith(
        device: account.device.copyWith(pinStatus: PinStatus.unlocked),
      ),
    );
  }
}

class _Phone {
  final calls = FakeCallsRepository();
  final chats = FakeCallChats();
  final alerts = FakeCallAlerts();
  final ringback = FakeRingback();
  final media = <FakeCallMedia>[];
  final _SignedIn auth;
  late final ProviderContainer container;

  _Phone({bool unlocked = true}) : auth = _SignedIn(unlocked: unlocked) {
    container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(() => auth),
        callsRepositoryProvider.overrideWithValue(calls),
        chatRepositoryProvider.overrideWithValue(chats),
        callAlertsProvider.overrideWithValue(alerts),
        ringbackProvider.overrideWithValue(ringback),
        callMediaFactoryProvider.overrideWithValue(() {
          final room = FakeCallMedia();
          media.add(room);
          return room;
        }),
      ],
    );
    addTearDown(container.dispose);
    container.listen(callProvider, (_, _) {});
  }

  Future<CallController> ready() async {
    await container.read(authProvider.future);
    return container.read(callProvider.notifier);
  }

  CallState? get call => container.read(callProvider);

  void push(String msgType, Map<String, String> data) {
    container
        .read(callProvider.notifier)
        .onPush(PushEvent(null, {'msg_type': msgType, ...data}));
  }

  /// An incoming 1:1 voice call from Nimal, with its key unless [withKey]
  /// is false.
  void ring([String callId = 'c2', bool withKey = true]) {
    if (withKey) chats.callKeyCame('chat-2', callId);
    push('20', {
      'action': 'call_incoming',
      'callId': callId,
      'chatId': 'chat-2',
      'callType': 'audio',
      'isGroupCall': 'false',
      'callerId': '+94771234569',
      'callerName': 'Nimal',
    });
  }
}

void main() {
  testWidgets('a call rings the other phone, connects when answered and '
      'hangs up', (tester) async {
    final phone = _Phone();
    final calls = await phone.ready();

    final starting = calls.start(
      chatId: 'chat-1',
      peer: _kasun,
      isGroup: false,
      type: CallType.audio,
    );
    expect(phone.call!.status, 'Calling…');
    await starting;

    expect(phone.calls.log, ['start chat-1 audio']);
    expect(phone.alerts.log, ['calling call-1 Kasun Silva']);
    final room = phone.media.single;
    expect(room.token, 'token-call-1');
    expect(room.camera, isFalse);
    expect(room.log, ['speaker false']); // the earpiece
    expect(phone.ringback.playing, isTrue);

    phone.push('26', {'action': 'call_ringing', 'callId': 'call-1'});
    expect(phone.call!.status, 'Ringing…');

    room.emit(const RemoteJoined('+94771234568'));
    await tester.pump();
    expect(phone.call!.phase, CallPhase.connected);
    expect(phone.ringback.playing, isFalse);
    expect(phone.alerts.log.last, 'connected call-1');

    // Picked, the speaker wins even over a headset.
    await calls.setSpeaker(true);
    expect(room.log.last, 'speaker true forced');
    expect(phone.call!.speakerOn, isTrue);
    await calls.setSpeaker(false);
    expect(room.log.last, 'speaker false');

    // Answered calls aren't given up on.
    await tester.pump(const Duration(seconds: 65));
    expect(phone.call!.phase, CallPhase.connected);

    await calls.setMicrophone(false);
    expect(room.log.last, 'mic false');
    expect(phone.call!.micOn, isFalse);

    await calls.hangUp();
    expect(phone.calls.log.last, 'end call-1');
    expect(room.left, isTrue);
    expect(phone.alerts.log.last, 'end call-1');
    expect(phone.call!.status, 'Call ended');
    await tester.pump(CallController.showEndedFor);
    expect(phone.call, isNull);
  });

  testWidgets('mute and camera changes go to the call log', (tester) async {
    final phone = _Phone();
    final calls = await phone.ready();
    await calls.start(
      chatId: 'chat-1',
      peer: _kasun,
      isGroup: false,
      type: CallType.audio,
    );
    final room = phone.media.single;
    room.emit(const RemoteJoined('+94771234568'));
    await tester.pump();
    List<String> reported() => [
      for (final entry in phone.calls.log)
        if (entry.startsWith('activity ')) entry,
    ];
    expect(reported(), isEmpty);

    await calls.setMicrophone(false);
    await calls.setMicrophone(false); // No change: nothing to say.
    await calls.setMicrophone(true);
    // An audio call becomes a video call.
    await calls.setCamera(true);
    await calls.setCamera(false);
    expect(reported(), [
      'activity call-1 mic_muted',
      'activity call-1 mic_unmuted',
      'activity call-1 camera_on',
      'activity call-1 camera_off',
    ]);

    // Screen sharing is seen in LiveKit: not reported.
    await calls.setScreenShare(true);
    expect(reported(), hasLength(4));
  });

  testWidgets('muted before answering is reported once connected', (
    tester,
  ) async {
    final phone = _Phone();
    final calls = await phone.ready();
    phone.ring();
    await tester.pump();
    await calls.setMicrophone(false);
    await calls.setCamera(true);
    expect(phone.calls.log, ['ringing c2']); // Not on the call yet.

    await calls.answer();
    await tester.pump();
    expect(phone.calls.log, [
      'ringing c2',
      'join c2',
      'activity c2 camera_on',
      'activity c2 mic_muted',
    ]);
  });

  testWidgets('Android: Telecom routes the call, and a Bluetooth headset '
      'gives a choice of outputs', (tester) async {
    final phone = _Phone();
    phone.alerts.routes = const AudioRoutes(
      available: [AudioRoute.earpiece, AudioRoute.speaker],
      current: AudioRoute.earpiece,
    );
    final calls = await phone.ready();
    await calls.start(
      chatId: 'chat-1',
      peer: _kasun,
      isGroup: false,
      type: CallType.video,
    );
    // Video starts on the speaker, in LiveKit and in Telecom.
    final room = phone.media.single;
    expect(room.log, ['speaker true']);
    expect(phone.alerts.log.last, 'route call-1 speaker');
    expect(phone.call!.audioRoutes!.current, AudioRoute.speaker);

    // Telecom can move the audio when the call is answered: put it back.
    room.emit(const RemoteJoined('+94771234568'));
    await tester.pump();
    expect(phone.alerts.log.sublist(phone.alerts.log.length - 2), [
      'connected call-1',
      'route call-1 speaker',
    ]);

    // A headset connects and Telecom moves the call to it.
    phone.alerts.routes = const AudioRoutes(
      available: [
        AudioRoute.bluetooth,
        AudioRoute.earpiece,
        AudioRoute.speaker,
      ],
      current: AudioRoute.bluetooth,
      bluetoothName: 'Galaxy Buds',
    );
    await tester.pump(CallController.routesEvery);
    expect(phone.call!.audioRoutes!.hasBluetooth, isTrue);
    expect(phone.call!.speakerOn, isFalse);

    await calls.setAudioRoute(AudioRoute.speaker);
    expect(room.log.last, 'speaker true forced');
    expect(phone.alerts.log.last, 'route call-1 speaker');
    expect(phone.call!.audioRoutes!.current, AudioRoute.speaker);

    // Off the speaker: back to the headset, not the earpiece.
    await calls.setSpeaker(false);
    expect(phone.alerts.log.last, 'route call-1 bluetooth');

    await calls.setAudioRoute(AudioRoute.earpiece);
    expect(phone.alerts.log.last, 'route call-1 earpiece');
    expect(phone.call!.audioRoutes!.current, AudioRoute.earpiece);

    await calls.hangUp();
    await tester.pump(CallController.showEndedFor);
  });

  testWidgets('sharing the screen during a call, and stopping', (tester) async {
    final phone = _Phone();
    final calls = await phone.ready();
    await calls.start(
      chatId: 'chat-1',
      peer: _kasun,
      isGroup: false,
      type: CallType.video,
    );
    final room = phone.media.single;
    expect(calls.canShareScreen, isTrue);

    // Not before anyone answers.
    await calls.setScreenShare(true);
    expect(room.log, isNot(contains('screen true')));

    room.emit(const RemoteJoined('+94771234568'));
    await tester.pump();

    // The user says no when the phone asks: nothing changes.
    room.shareAllowed = false;
    await calls.setScreenShare(true);
    expect(room.log.last, 'screen true');
    expect(phone.call!.sharingScreen, isFalse);

    room.shareAllowed = true;
    await calls.setScreenShare(true);
    expect(phone.call!.sharingScreen, isTrue);
    await calls.setScreenShare(false);
    expect(room.log.last, 'screen false');
    expect(phone.call!.sharingScreen, isFalse);

    // Stopped from the notification.
    await calls.setScreenShare(true);
    room.emit(const ScreenShareChanged(false));
    await tester.pump();
    expect(phone.call!.sharingScreen, isFalse);

    // iOS: shared once the user starts the broadcast in iOS's sheet.
    room.shareAllowed = false;
    await calls.setScreenShare(true);
    expect(phone.call!.sharingScreen, isFalse);
    room.emit(const ScreenShareChanged(true));
    await tester.pump();
    expect(phone.call!.sharingScreen, isTrue);
    await calls.setScreenShare(false);
    room.shareAllowed = true;

    // It can fail, e.g. the service doesn't start.
    room.shareError = StateError('no service');
    await expectLater(
      calls.setScreenShare(true),
      throwsA(isA<CallException>()),
    );
    expect(phone.call!.sharingScreen, isFalse);
    room.shareError = null;

    // Hanging up stops it with the rest of the call.
    await calls.setScreenShare(true);
    await calls.hangUp();
    expect(room.left, isTrue);
    expect(phone.call!.sharingScreen, isFalse);
    await tester.pump(CallController.showEndedFor);
  });

  testWidgets('nobody answers: the call stops after a minute', (tester) async {
    final phone = _Phone();
    final calls = await phone.ready();
    await calls.start(
      chatId: 'chat-1',
      peer: _kasun,
      isGroup: false,
      type: CallType.video,
    );
    expect(phone.media.single.camera, isTrue);
    expect(phone.media.single.log, ['speaker true']); // video: loudspeaker

    await tester.pump(CallController.noAnswerAfter);
    expect(phone.call!.status, 'No answer');
    expect(phone.calls.log.last, 'end call-1');
    expect(phone.ringback.playing, isFalse);
    await tester.pump(CallController.showEndedFor);
  });

  testWidgets('declined, or missed, the server has already ended it', (
    tester,
  ) async {
    final phone = _Phone();
    final calls = await phone.ready();
    await calls.start(
      chatId: 'chat-1',
      peer: _kasun,
      isGroup: false,
      type: CallType.audio,
    );
    phone.push('22', {'action': 'call_declined', 'callId': 'call-1'});
    expect(phone.call!.status, 'Call declined');
    expect(phone.media.single.left, isTrue);
    expect(phone.calls.log, ['start chat-1 audio']);
    await tester.pump(CallController.showEndedFor);
    expect(phone.call, isNull);

    await calls.start(
      chatId: 'chat-1',
      peer: _kasun,
      isGroup: false,
      type: CallType.audio,
    );
    phone.push('25', {'action': 'call_missed', 'callId': 'call-1'});
    expect(phone.call!.status, 'No answer');
    await tester.pump(CallController.showEndedFor);
  });

  testWidgets('one call at a time', (tester) async {
    final phone = _Phone();
    final calls = await phone.ready();
    await calls.start(
      chatId: 'chat-1',
      peer: _kasun,
      isGroup: false,
      type: CallType.audio,
    );
    expect(
      () => calls.start(
        chatId: 'chat-3',
        peer: _kasun,
        isGroup: false,
        type: CallType.audio,
      ),
      throwsA(isA<CallException>()),
    );
    // Another call ringing in meanwhile rings out.
    phone.ring('c9');
    expect(phone.call!.callId, 'call-1');
    expect(phone.alerts.log, isNot(contains('ring c9')));

    await calls.hangUp();
    await tester.pump(CallController.showEndedFor);
  });

  testWidgets('an incoming call rings, and is answered in the app', (
    tester,
  ) async {
    final phone = _Phone();
    final calls = await phone.ready();
    phone.ring();
    await tester.pump();
    expect(phone.call!.phase, CallPhase.incoming);
    expect(phone.call!.peer.name, 'Nimal');
    expect(phone.call!.status, 'Incoming voice call');
    expect(phone.alerts.log, ['ring c2']);
    expect(phone.calls.log, ['ringing c2']);

    // The same push again changes nothing.
    phone.ring();
    expect(phone.alerts.log, ['ring c2']);

    await calls.answer();
    expect(phone.alerts.log, contains('answered in app c2'));
    expect(phone.calls.log.last, 'join c2');
    expect(phone.media.single.token, 'token-c2');
    expect(phone.call!.phase, CallPhase.connected);

    phone.push('23', {'action': 'call_ended', 'callId': 'c2'});
    expect(phone.call!.status, 'Call ended');
    expect(phone.media.single.left, isTrue);
    await tester.pump(CallController.showEndedFor);
  });

  testWidgets('answered on another phone, this one stops ringing', (
    tester,
  ) async {
    final phone = _Phone();
    await phone.ready();
    phone.ring();
    await tester.pump();
    phone.push('27', {'action': 'call_answered_elsewhere', 'callId': 'c2'});
    expect(phone.call, isNull);
    expect(phone.alerts.log.last, 'end c2');
    expect(phone.calls.log, ['ringing c2']);
  });

  testWidgets('declined in the system UI tells the server', (tester) async {
    final phone = _Phone();
    await phone.ready();
    phone.ring();
    await tester.pump();
    phone.alerts.act(const CallDeclined('c2'));
    await tester.pump();
    expect(phone.call, isNull);
    expect(phone.calls.log, ['ringing c2', 'decline c2']);
  });

  testWidgets('missed: a missed call notification is left behind', (
    tester,
  ) async {
    final phone = _Phone();
    await phone.ready();
    phone.ring();
    await tester.pump();
    phone.push('25', {'action': 'call_missed', 'callId': 'c2'});
    expect(phone.call, isNull);
    expect(phone.alerts.log.last, 'missed c2');
  });

  group('the caller hangs up before it is answered', () {
    final fromKasun = IncomingCall.fromPush({
      'callId': 'c4',
      'chatId': 'chat-2',
      'callType': 'audio',
      'isGroupCall': false,
      'callerId': '+94771234568',
      'callerName': 'Kasun Silva',
    });

    testWidgets('rung by the phone in the background, it stops with the '
        'push', (tester) async {
      final phone = _Phone(unlocked: false);
      await phone.ready();
      // iOS's VoIP push, or Android's FCM isolate, rang it.
      phone.alerts.act(CallRinging('c4', call: fromKasun));
      await tester.pump();
      expect(phone.call!.phase, CallPhase.incoming);
      expect(phone.calls.log, ['ringing c4']);
      expect(phone.alerts.log, isEmpty); // It rings already.

      phone.push('23', {'action': 'call_ended', 'callId': 'c4'});
      expect(phone.call, isNull);
      expect(phone.alerts.log, ['missed c4']);
    });

    testWidgets("a call the app never heard of still stops ringing", (
      tester,
    ) async {
      final phone = _Phone();
      await phone.ready();
      phone.push('23', {'action': 'call_ended', 'callId': 'c5'});
      phone.push('27', {'action': 'call_answered_elsewhere', 'callId': 'c6'});
      phone.push('24', {'action': 'call_participant_left', 'callId': 'c7'});
      await tester.pump();
      expect(phone.alerts.log, ['missed c5', 'end c6']);
    });

    testWidgets('without the push, the server says so within seconds', (
      tester,
    ) async {
      final phone = _Phone(unlocked: false);
      await phone.ready();
      phone.alerts.act(CallRinging('c4', call: fromKasun));
      await tester.pump(CallKitAlerts.checkEvery);
      expect(phone.call!.phase, CallPhase.incoming);

      phone.calls.callInfo['c4'] = const CallInfo(
        callId: 'c4',
        status: 'ended',
      );
      await tester.pump(CallKitAlerts.checkEvery);
      expect(phone.call, isNull);
      expect(phone.alerts.log, ['missed c4']);
    });

    testWidgets('answered on another phone and no push: no missed call', (
      tester,
    ) async {
      final phone = _Phone(unlocked: false);
      await phone.ready();
      phone.alerts.act(CallRinging('c4', call: fromKasun));
      phone.calls.callInfo['c4'] = CallInfo(
        callId: 'c4',
        status: 'ongoing',
        answeredAt: DateTime(2026, 12, 8, 9),
      );
      await tester.pump(CallKitAlerts.checkEvery);
      expect(phone.call, isNull);
      expect(phone.alerts.log, ['end c4']);
    });

    testWidgets('a group call others answered rings on', (tester) async {
      final phone = _Phone();
      await phone.ready();
      phone.push('20', {
        'action': 'call_incoming',
        'callId': 'g1',
        'chatId': 'group-1',
        'callType': 'audio',
        'isGroupCall': 'true',
        'callerId': '+94771234568',
        'callerName': 'Kasun Silva',
      });
      phone.calls.callInfo['g1'] = const CallInfo(
        callId: 'g1',
        isGroup: true,
        status: 'ongoing',
      );
      await tester.pump(CallKitAlerts.checkEvery * 2);
      expect(phone.call!.phase, CallPhase.incoming);
      phone.push('23', {'action': 'call_ended', 'callId': 'g1'});
      expect(phone.call, isNull);
    });
  });

  testWidgets('answered from the lock screen, it joins after the PIN', (
    tester,
  ) async {
    final phone = _Phone(unlocked: false);
    await phone.ready();
    phone.chats.callKeyCame('chat-3', 'c3');
    phone.alerts.act(
      CallAccepted(
        'c3',
        call: IncomingCall.fromPush({
          'callId': 'c3',
          'chatId': 'chat-3',
          'callType': 'video',
          'isGroupCall': false,
          'callerId': '+94771234568',
          'callerName': 'Kasun Silva',
        }),
      ),
    );
    await tester.pump();
    expect(phone.call!.waitingForPin, isTrue);
    expect(phone.call!.status, 'Enter your PIN');
    expect(phone.calls.log, isEmpty); // A locked app can't join.

    phone.auth.enterPin();
    await tester.pump();
    expect(phone.calls.log, ['join c3']);
    expect(phone.call!.phase, CallPhase.connected);
    expect(phone.media.single.camera, isTrue);
  });

  testWidgets('a call that ended before it was joined says so', (tester) async {
    final phone = _Phone();
    final calls = await phone.ready();
    phone.calls.joinError = const ApiException('Gone', statusCode: 410);
    phone.ring();
    await tester.pump();
    await calls.answer();
    expect(phone.call!.status, 'The call has ended');
    await tester.pump(CallController.showEndedFor);
  });

  testWidgets('a running group call can be joined; it goes on when one '
      'person leaves', (tester) async {
    final phone = _Phone();
    final calls = await phone.ready();
    phone.chats.callKeyCame('g1', 'g-call');
    await calls.joinRunning(
      chatId: 'g1',
      group: const User(id: 'g1', name: 'Team Ballys'),
      call: const CallInfo(
        callId: 'g-call',
        chatId: 'g1',
        isGroup: true,
        status: 'ongoing',
        callerName: 'Kasun Silva',
      ),
    );
    expect(phone.alerts.log.first, 'calling g-call Team Ballys');
    expect(phone.calls.log, ['join g-call']);
    expect(phone.call!.phase, CallPhase.connected);
    expect(phone.call!.status, 'Waiting for others…');

    final room = phone.media.single;
    room.emit(const RemoteJoined('+94771234568'));
    room.emit(const RemoteJoined('+94771234569'));
    await tester.pump();
    expect(phone.call!.status, '3 people on the call');

    room.emit(const RemoteLeft('+94771234568'));
    await tester.pump();
    expect(phone.call!.phase, CallPhase.connected);
    expect(phone.call!.others, 1);

    await calls.invite('+94771234570');
    expect(phone.calls.log.last, 'invite g-call +94771234570');
  });

  testWidgets('a 1:1 call ends when the other person leaves', (tester) async {
    final phone = _Phone();
    final calls = await phone.ready();
    await calls.start(
      chatId: 'chat-1',
      peer: _kasun,
      isGroup: false,
      type: CallType.audio,
    );
    final room = phone.media.single;
    room.emit(const RemoteJoined('+94771234568'));
    await tester.pump();
    room.emit(const RemoteLeft('+94771234568'));
    await tester.pump();
    expect(phone.call!.status, 'Call ended');
    expect(phone.calls.log.last, 'end call-1');
    await tester.pump(CallController.showEndedFor);
  });

  group('a normal call answered during a call puts it on hold, as on '
      'WhatsApp', () {
    Future<(_Phone, CallController, FakeCallMedia)> onCall(
      WidgetTester tester, {
      bool isGroup = false,
    }) async {
      final phone = _Phone();
      final calls = await phone.ready();
      await calls.start(
        chatId: 'chat-1',
        peer: _kasun,
        isGroup: isGroup,
        type: CallType.video,
      );
      final room = phone.media.single;
      room.emit(const RemoteJoined('+94771234568'));
      await tester.pump();
      return (phone, calls, room);
    }

    List<String> reported(_Phone phone) => [
      for (final entry in phone.calls.log)
        if (entry.startsWith('activity ')) entry,
    ];

    testWidgets('nothing goes out or is heard; then it comes back as it was', (
      tester,
    ) async {
      final (phone, calls, room) = await onCall(tester);
      await calls.setSpeaker(false); // The earpiece, picked.
      room.log.clear();

      phone.alerts.act(const CallHeld('call-1', true));
      await tester.pump();
      expect(phone.call!.onHold, isTrue);
      expect(phone.call!.isHeld, isTrue);
      expect(phone.call!.status, 'On hold');
      // The others are told first.
      expect(room.log, ['signal {"type":"hold","held":true}', 'hold true']);

      // The microphone and camera wait for the call to come back.
      await calls.setMicrophone(false);
      await calls.setCamera(false);
      await calls.switchCamera();
      expect(room.log, hasLength(2));
      expect(phone.call!.micOn, isTrue);
      expect(phone.call!.cameraOn, isTrue);
      // Held twice, e.g. a second event: nothing more.
      phone.alerts.act(const CallHeld('call-1', true));
      await tester.pump();
      expect(room.log, hasLength(2));

      // Answered calls aren't given up on while held.
      await tester.pump(const Duration(seconds: 65));
      expect(phone.call!.phase, CallPhase.connected);

      // iOS gives the id in capitals.
      phone.alerts.act(const CallHeld('CALL-1', false));
      await tester.pump();
      expect(phone.call!.onHold, isFalse);
      expect(phone.call!.status, 'Connected');
      expect(room.log, [
        'signal {"type":"hold","held":true}',
        'hold true',
        'signal {"type":"hold","held":false}',
        'hold false',
        // Back where the audio played before the other call took it.
        'speaker false',
      ]);
      // A hold isn't a mute: the call log isn't told.
      expect(reported(phone), isEmpty);

      await calls.setMicrophone(false);
      expect(room.log.last, 'mic false');
    });

    testWidgets('"Resume" asks the phone, which takes it off hold', (
      tester,
    ) async {
      final (phone, calls, room) = await onCall(tester);
      phone.alerts.act(const CallHeld('call-1', true));
      await tester.pump();

      var resumed = false;
      unawaited(calls.resume().then((done) => resumed = done));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 100));
      expect(phone.alerts.log, contains('resume call-1'));
      expect(resumed, isTrue);
      expect(phone.call!.onHold, isFalse);
      expect(room.log, contains('hold false'));
      // Not on hold: nothing to ask.
      phone.alerts.log.clear();
      expect(await calls.resume(), isTrue);
      expect(phone.alerts.log, isEmpty);
    });

    testWidgets("a phone that won't resume it: still on hold, and says so", (
      tester,
    ) async {
      final (phone, calls, _) = await onCall(tester);
      phone.alerts.act(const CallHeld('call-1', true));
      await tester.pump();
      phone.alerts.resumes = false;

      bool? resumed;
      unawaited(calls.resume().then((done) => resumed = done));
      await tester.pump(CallController.resumeWait);
      await tester.pump(const Duration(milliseconds: 100));
      expect(resumed, isFalse);
      expect(phone.call!.onHold, isTrue);
    });

    testWidgets('no system call holds it: the app resumes it itself', (
      tester,
    ) async {
      final (phone, calls, room) = await onCall(tester);
      phone.alerts.act(const CallHeld('call-1', true));
      await tester.pump();
      phone.alerts.hostsCalls = false;
      expect(await calls.resume(), isTrue);
      expect(phone.call!.onHold, isFalse);
      expect(room.log.where((entry) => entry.startsWith('hold')), [
        'hold true',
        'hold false',
      ]);
    });

    testWidgets("someone who joins while it's held is told", (tester) async {
      final (phone, _, room) = await onCall(tester, isGroup: true);
      phone.alerts.act(const CallHeld('call-1', true));
      await tester.pump();
      room.emit(const RemoteJoined('+94771234569'));
      await tester.pump();
      expect(room.log.last, 'signal {"type":"hold","held":true}');
    });

    testWidgets('held while it connects: who is in the room already is told', (
      tester,
    ) async {
      final phone = _Phone();
      final calls = await phone.ready();
      phone.ring();
      await tester.pump();
      unawaited(calls.answer());
      phone.alerts.act(const CallHeld('c2', true));
      await tester.pump();
      await tester.pump();
      expect(phone.call!.onHold, isTrue);
      final log = phone.media.single.log;
      expect(log.skip(log.length - 2), [
        'signal {"type":"hold","held":true}',
        'hold true',
      ]);
      await calls.hangUp();
      await tester.pump(CallController.showEndedFor);
    });

    testWidgets('held while it still rings the other phone: the ringback '
        'stops, and starts again', (tester) async {
      final phone = _Phone();
      final calls = await phone.ready();
      await calls.start(
        chatId: 'chat-1',
        peer: _kasun,
        isGroup: false,
        type: CallType.audio,
      );
      expect(phone.ringback.playing, isTrue);
      phone.alerts.act(const CallHeld('call-1', true));
      await tester.pump();
      expect(phone.ringback.playing, isFalse);
      expect(phone.call!.status, 'On hold');
      phone.alerts.act(const CallHeld('call-1', false));
      await tester.pump();
      expect(phone.ringback.playing, isTrue);
      expect(phone.call!.status, 'Calling…');
      await calls.hangUp();
      await tester.pump(CallController.showEndedFor);
    });

    testWidgets("another call's hold, or one ringing here, changes nothing", (
      tester,
    ) async {
      final phone = _Phone();
      final calls = await phone.ready();
      phone.ring();
      await tester.pump();
      phone.alerts.act(const CallHeld('c2', true));
      phone.alerts.act(const CallHeld('other', true));
      await tester.pump();
      expect(phone.call!.onHold, isFalse);
      expect(phone.call!.phase, CallPhase.incoming);
      await calls.decline();
    });

    testWidgets('the other phone holds the call: it says so, and goes on '
        'after', (tester) async {
      final (phone, _, room) = await onCall(tester);
      room.emit(const RemoteSignal('+94771234568', HoldSignal(held: true)));
      await tester.pump();
      expect(phone.call!.onHold, isFalse);
      expect(phone.call!.isHeld, isTrue);
      expect(phone.call!.status, 'On hold');
      room.emit(const RemoteSignal('+94771234568', HoldSignal(held: false)));
      await tester.pump();
      expect(phone.call!.isHeld, isFalse);
      expect(phone.call!.status, 'Connected');
    });

    testWidgets('in a group, whose hold it is: forgotten when they leave', (
      tester,
    ) async {
      final (phone, _, room) = await onCall(tester, isGroup: true);
      room.emit(const RemoteJoined('+94771234569'));
      room.emit(const RemoteSignal('+94771234569', HoldSignal(held: true)));
      await tester.pump();
      expect(phone.call!.othersOnHold, {'+94771234569'});
      // The group call goes on: the time, not "on hold".
      expect(phone.call!.isHeld, isFalse);
      room.emit(const RemoteLeft('+94771234569'));
      await tester.pump();
      expect(phone.call!.othersOnHold, isEmpty);
    });

    testWidgets('hung up while held, the next call starts off hold', (
      tester,
    ) async {
      final (phone, calls, _) = await onCall(tester);
      phone.alerts.act(const CallHeld('call-1', true));
      await tester.pump();
      await calls.hangUp();
      expect(phone.call!.onHold, isFalse);
      expect(phone.call!.status, 'Call ended');
      await tester.pump(CallController.showEndedFor);
    });

    test('"on hold" goes to the others as call data', () {
      final signal = CallSignal.decode(
        utf8.encode('{"type":"hold","held":true}'),
      );
      expect(signal, isA<HoldSignal>().having((s) => s.held, 'held', isTrue));
      expect(
        CallSignal.decode(const HoldSignal(held: false).encode()),
        isA<HoldSignal>().having((s) => s.held, 'held', isFalse),
      );
    });
  });

  testWidgets('calls rung while the app was closed are picked up', (
    tester,
  ) async {
    final phone = _Phone();
    phone.alerts.shown = [
      SystemCall(
        'c5',
        call: IncomingCall.fromPush({
          'callId': 'c5',
          'callerId': '+94771234569',
          'callerName': 'Nimal',
        }),
      ),
    ];
    await phone.ready();
    await tester.pump();
    expect(phone.call!.phase, CallPhase.incoming);
    expect(phone.calls.log, ['ringing c5']);
    // Already ringing in the system UI: not rung again.
    expect(phone.alerts.log, isEmpty);
    phone.push('25', {'action': 'call_missed', 'callId': 'c5'});
    expect(phone.call, isNull);
  });

  group('end-to-end encryption', () {
    Future<void> callKasun(CallController calls) => calls.start(
      chatId: 'chat-1',
      peer: _kasun,
      isGroup: false,
      type: CallType.audio,
    );
    const noKey =
        "The call couldn't be encrypted. Make sure everyone has the latest "
        'ChatWBee.';

    testWidgets('who starts a call makes its key and sends it to the chat', (
      tester,
    ) async {
      final phone = _Phone();
      final calls = await phone.ready();
      for (var i = 0; i < 2; i++) {
        final starting = callKasun(calls);
        expect(phone.call!.isEncrypted, isFalse);
        expect(phone.call!.canInvite, isFalse);
        await starting;
        expect(phone.call!.isEncrypted, isTrue);
        await calls.hangUp();
        await tester.pump(CallController.showEndedFor);
      }
      final [(chatId, first), (_, second)] = phone.chats.callKeysSent;
      expect(chatId, 'chat-1');
      expect(first.callId, 'call-1');
      expect(base64Decode(first.secret), hasLength(32));
      expect(second.secret, isNot(first.secret)); // a key per call
      expect(phone.media.map((room) => room.key), [
        first.secret,
        second.secret,
      ]);
    });

    testWidgets('who answers uses the key that came, and it is not unread', (
      tester,
    ) async {
      final phone = _Phone();
      final calls = await phone.ready();
      phone.ring();
      await tester.pump();
      expect(phone.call!.isEncrypted, isFalse);
      await calls.answer();
      expect(phone.media.single.key, 'their-key');
      expect(phone.call!.isEncrypted, isTrue);
      expect(phone.chats.callKeysSent, isEmpty);
      expect(phone.chats.read, {
        'chat-2': [CallKey.messageIdFor('c2', 'chat-2')],
      });
      await calls.hangUp();
      await tester.pump(CallController.showEndedFor);
    });

    testWidgets('a key that comes late is waited for', (tester) async {
      final phone = _Phone();
      final calls = await phone.ready();
      phone.ring('c2', false);
      await tester.pump();
      calls.answer();
      await tester.pump(const Duration(seconds: 3));
      expect(phone.call!.status, 'Connecting…');
      expect(phone.media, isEmpty);
      phone.chats.callKeyCame('chat-2', 'c2');
      await tester.pump(const Duration(seconds: 1));
      expect(phone.call!.phase, CallPhase.connected);
      expect(phone.media.single.key, 'their-key');
      await calls.hangUp();
      await tester.pump(CallController.showEndedFor);
    });

    testWidgets('without its key a call never connects', (tester) async {
      final phone = _Phone();
      final calls = await phone.ready();
      phone.chats.callKeyCame('chat-2', 'another call');
      phone.ring('c2', false);
      await tester.pump();
      calls.answer();
      for (var i = 0; i < 12 && phone.call!.isLive; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(phone.call!.status, noKey);
      expect(phone.media, isEmpty);
      expect(phone.calls.log.last, 'end c2');
      await tester.pump(CallController.showEndedFor);
    });

    testWidgets('hung up while waiting for the key, it stops looking', (
      tester,
    ) async {
      final phone = _Phone();
      final calls = await phone.ready();
      phone.ring('c2', false);
      await tester.pump();
      calls.answer();
      await tester.pump(const Duration(seconds: 1));
      await calls.hangUp();
      phone.chats.callKeyCame('chat-2', 'c2');
      await tester.pump(const Duration(seconds: 3));
      expect(phone.media, isEmpty);
      expect(phone.call, isNull);
    });

    testWidgets('both calling at once use the key of the first', (
      tester,
    ) async {
      final phone = _Phone();
      final calls = await phone.ready();
      phone.calls.startedByOther = true;
      phone.chats.callKeyCame('chat-1', 'call-1');
      await callKasun(calls);
      expect(phone.media.single.key, 'their-key');
      expect(phone.chats.callKeysSent, isEmpty);
      await calls.hangUp();
      await tester.pump(CallController.showEndedFor);
    });

    testWidgets('someone rung in gets the key first, unless they are in the '
        "call's chat", (tester) async {
      final phone = _Phone();
      phone.chats.listed = const [
        Chat(
          id: 'g1',
          user: User(id: 'g1', name: 'Team'),
          isGroup: true,
          members: [ChatMember(_kasun)],
        ),
      ];
      final calls = await phone.ready();
      await phone.container.read(chatsProvider.future);
      await calls.start(
        chatId: 'g1',
        peer: const User(id: 'g1', name: 'Team'),
        isGroup: true,
        type: CallType.audio,
      );
      await calls.invite(_kasun.id);
      expect(phone.chats.callKeysSent.map((sent) => sent.$1), ['g1']);

      await calls.invite('+94771234570');
      expect(phone.chats.callKeysSent.map((sent) => sent.$1), [
        'g1',
        'chat-+94771234570',
      ]);
      expect(phone.chats.callKeysSent.last.$2.secret, phone.media.single.key);
      expect(phone.calls.log.last, 'invite call-1 +94771234570');

      // It can't be sent: they aren't rung.
      phone.chats.callKeyError = () =>
          const ApiException('You blocked them.', statusCode: 403);
      await expectLater(
        calls.invite('+94771234571'),
        throwsA(isA<ApiException>()),
      );
      expect(phone.calls.log.last, 'invite call-1 +94771234570');
      await calls.hangUp();
      await tester.pump(CallController.showEndedFor);
    });

    testWidgets("rung into a call of a chat that isn't the user's, the key is "
        'in the chat with who rang them', (tester) async {
      final phone = _Phone();
      phone.chats.notMine.add('chat-2');
      final message = FakeCallChats().callKeyCame('chat-9', 'c2');
      phone.chats.listed = [
        const Chat(id: 'chat-8', user: _kasun),
        Chat(
          id: 'chat-9',
          user: const User(id: '9', name: 'Amila'),
          lastMessage: message,
        ),
      ];
      final calls = await phone.ready();
      phone.ring('c2', false);
      await tester.pump();
      await calls.answer();
      expect(phone.media.single.key, 'their-key');
      expect(phone.chats.read.keys, ['chat-9']);
      await calls.hangUp();
      await tester.pump(CallController.showEndedFor);
    });

    testWidgets('a key that fails to go is sent again', (tester) async {
      final phone = _Phone();
      final calls = await phone.ready();
      var failures = 2;
      phone.chats.callKeyError = () =>
          failures-- > 0 ? const ApiException('No internet') : null;
      await callKasun(calls);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(phone.chats.callKeysSent.single.$2.secret, phone.media.single.key);
      expect(phone.call!.phase, CallPhase.calling);
      await calls.hangUp();
      await tester.pump(CallController.showEndedFor);
    });

    testWidgets("a key that can't be sent ends the call, and says why", (
      tester,
    ) async {
      for (final (error, reason) in [
        (
          const E2eeException("This person can't get messages yet."),
          "This person can't get messages yet.",
        ),
        (
          const ApiException('You blocked this person.', statusCode: 403),
          'You blocked this person.',
        ),
      ]) {
        final phone = _Phone();
        final calls = await phone.ready();
        phone.chats.callKeyError = () => error;
        await callKasun(calls);
        await tester.pump();
        expect(phone.call!.status, reason);
        expect(phone.calls.log.last, 'end call-1');
        expect(phone.media.every((room) => room.left), isTrue);
        await tester.pump(CallController.showEndedFor);
      }
    });

    testWidgets("an app too old for encryption isn't heard: a 1:1 call ends, "
        'a group call goes on', (tester) async {
      for (final isGroup in [false, true]) {
        final phone = _Phone();
        final calls = await phone.ready();
        await calls.start(
          chatId: 'chat-1',
          peer: _kasun,
          isGroup: isGroup,
          type: CallType.audio,
        );
        phone.media.single.emit(const RemoteJoined('+94771234568'));
        phone.media.single.emit(const RemoteNotEncrypted());
        await tester.pump();
        await tester.pump();
        expect(phone.call!.isLive, isGroup);
        if (!isGroup) {
          expect(
            phone.call!.status,
            'Kasun Silva needs the latest ChatWBee for calls.',
          );
          expect(phone.calls.log.last, 'end call-1');
        }
        await calls.hangUp();
        await tester.pump(CallController.showEndedFor);
      }
    });

    testWidgets('a group only admins write in is only for admins to call', (
      tester,
    ) async {
      final phone = _Phone();
      phone.chats.listed = const [
        Chat(
          id: 'chat-1',
          user: User(id: 'g1', name: 'News'),
          isGroup: true,
          adminOnlyMessaging: true,
        ),
      ];
      final calls = await phone.ready();
      await phone.container.read(chatsProvider.future);
      await expectLater(callKasun(calls), throwsA(isA<CallException>()));
      expect(phone.call, isNull);
      expect(phone.calls.log, isEmpty);
    });

    test('the message with a key', () {
      final key = CallKey.create('call-1');
      final payload =
          jsonDecode(jsonEncode(key.toPayload())) as Map<String, dynamic>;
      expect(payload, {
        'text': '🔒 Encrypted call',
        'callKey': {'callId': 'call-1', 'key': key.secret},
      });
      expect(CallKey.fromPayload(payload)!.secret, key.secret);
      for (final other in [
        null,
        {'text': 'Hi'},
        {'callKey': 'x'},
        {
          'callKey': {'callId': 'call-1'},
        },
        {
          'callKey': {'callId': 'call-1', 'key': ''},
        },
      ]) {
        expect(CallKey.fromPayload(other), isNull, reason: '$other');
        expect(CallKey.isIn(other), isFalse, reason: '$other');
      }
      // Its text alone is enough to hide it, but only exactly that.
      expect(CallKey.isIn({'text': CallKey.text}), isTrue);
      expect(CallKey.isIn({'text': '${CallKey.text}!'}), isFalse);
      // The same on every phone, and a UUID like any message's.
      final id = CallKey.messageIdFor('call-1', 'chat-1');
      expect(id, CallKey.messageIdFor('call-1', 'chat-1'));
      expect(id, isNot(CallKey.messageIdFor('call-1', 'chat-2')));
      expect(
        id,
        matches(
          RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-'
            r'[0-9a-f]{12}$',
          ),
        ),
      );
    });
  });

  group('CallsRepository', () {
    CallsRepository repository(
      Future<http.Response> Function(http.Request request) handler,
    ) => CallsRepository(ApiClient(httpClient: MockClient(handler)));

    http.Response json(Object body, [int status = 200]) =>
        http.Response(jsonEncode(body), status);

    test('a call already running in the chat is joined instead', () async {
      final requests = <String>[];
      final calls = repository((request) async {
        requests.add('${request.method} ${request.url.path}');
        if (request.url.path.endsWith('/calls/start')) {
          return json({
            'success': false,
            'error': 'A call is already active',
            'callId': 'running',
          }, 409);
        }
        return json({
          'success': true,
          'callId': 'running',
          'roomName': 'call-running',
          'livekitUrl': 'wss://lk',
          'token': 'jwt',
          'callType': 'video',
          'isGroupCall': true,
        });
      });
      final join = await calls.start('chat-1', CallType.audio);
      expect(join.callId, 'running');
      expect(join.type, CallType.video);
      expect(join.isGroup, isTrue);
      expect(join.wasRunning, isTrue); // so the key is someone else's
      expect(requests, [
        'POST /api/calls/start',
        'POST /api/calls/running/join',
      ]);
    });

    test('mute and camera changes are posted as call activity', () async {
      final requests = <String>[];
      final calls = repository((request) async {
        requests.add('${request.method} ${request.url.path} ${request.body}');
        return json({'success': true});
      });
      for (final event in CallActivity.values) {
        await calls.activity('c 1', event);
      }
      expect(requests, [
        'POST /api/calls/c%201/activity {"event":"mic_muted"}',
        'POST /api/calls/c%201/activity {"event":"mic_unmuted"}',
        'POST /api/calls/c%201/activity {"event":"camera_on"}',
        'POST /api/calls/c%201/activity {"event":"camera_off"}',
      ]);
    });

    test('calls switched off on the server say so', () async {
      final calls = repository(
        (_) async => json({'success': false, 'error': 'disabled'}, 503),
      );
      await expectLater(
        calls.start('chat-1', CallType.audio),
        throwsA(
          isA<ApiException>().having(
            (e) => e.message,
            'message',
            contains("aren't available"),
          ),
        ),
      );
    });

    test('a 503 hides call buttons until calling works again', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      var status = 503;
      final calls = CallsRepository(
        ApiClient(
          httpClient: MockClient(
            (_) async => status == 503
                ? json({'success': false, 'error': 'disabled'}, 503)
                : json({'success': true}),
          ),
        ),
        onAvailability: (available) =>
            container.read(callingAvailableProvider.notifier).report(available),
      );
      expect(container.read(callingAvailableProvider), isTrue);

      await expectLater(calls.decline('c1'), throwsA(isA<ApiException>()));
      expect(container.read(callingAvailableProvider), isFalse);

      status = 200;
      await calls.decline('c1');
      expect(container.read(callingAvailableProvider), isTrue);
    });

    testWidgets('hidden call buttons come back to try again later', (
      tester,
    ) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(callingAvailableProvider.notifier).report(false);
      await tester.pump(
        CallingAvailable.checkAgainAfter - const Duration(seconds: 1),
      );
      expect(container.read(callingAvailableProvider), isFalse);
      await tester.pump(const Duration(seconds: 1));
      expect(container.read(callingAvailableProvider), isTrue);
    });

    test('history reads a page and its cursor', () async {
      late Uri asked;
      final calls = repository((request) async {
        asked = request.url;
        return json({
          'success': true,
          'hasMore': true,
          'nextCursor': 1763380000000,
          'calls': [
            {
              'callId': 'c1',
              'chatId': 'chat-1',
              'callType': 'audio',
              'isGroupCall': false,
              'direction': 'incoming',
              'status': 'missed',
              'createdAt': '2026-12-07T10:00:00Z',
              'otherParticipants': [
                {'userId': '+94771234568', 'name': 'Kasun Silva'},
              ],
            },
            {
              'callId': 'c2',
              'chatId': 'g1',
              'callType': 'video',
              'isGroupCall': true,
              'direction': 'outgoing',
              'status': 'completed',
              'createdAt': '2026-12-07T09:00:00Z',
              'answeredAt': '2026-12-07T09:00:05Z',
              'endedAt': '2026-12-07T09:05:37Z',
              'groupName': 'Team Ballys',
            },
          ],
        });
      });
      final page = await calls.history(limit: 20, before: 99);
      expect(asked.queryParameters, {'limit': '20', 'before': '99'});
      expect(page.nextCursor, 1763380000000);
      final [missed, group] = page.calls;
      expect(missed.isMissed, isTrue);
      expect(missed.peer.name, 'Kasun Silva');
      expect(group.peer.name, 'Team Ballys');
      expect(group.duration, const Duration(minutes: 5, seconds: 32));
      expect(group.isMissed, isFalse);
    });

    test("calls are taken off the user's Recents in one request", () async {
      final requests = <String>[];
      final calls = repository((request) async {
        requests.add('${request.method} ${request.url.path} ${request.body}');
        return json({'success': true, 'deleted': 2});
      });
      expect(await calls.deleteHistory(['c1', 'c 2']), 2);
      expect(requests, [
        'POST /api/calls/history/delete {"callIds":["c1","c 2"]}',
      ]);
    });

    test("a chat's running call", () async {
      final calls = repository(
        (_) async => json({
          'success': true,
          'active': true,
          'call': {
            'callId': 'c1',
            'chatId': 'g1',
            'callType': 'audio',
            'isGroupCall': true,
            'status': 'ongoing',
            'callerName': 'Kasun Silva',
          },
        }),
      );
      final call = await calls.activeCall('g1');
      expect(call!.isLive, isTrue);
      expect(call.callerName, 'Kasun Silva');
    });
  });

  test('a group call push shows the group, and keeps what answering '
      'needs', () {
    final call = IncomingCall.fromPush({
      'msg_type': '20',
      'callId': 'c1',
      'chatId': 'g1',
      'callType': 'video',
      'isGroupCall': 'true',
      'callerId': '+94771234568',
      'callerName': 'Kasun Silva',
      'chatTitle': 'Team Ballys',
      'callerImageUrl': 'https://example.com/g.png',
    })!;
    expect(call.isGroup, isTrue);
    expect(call.type, CallType.video);
    expect(call.peer.name, 'Team Ballys');
    expect(call.peer.photoUrl, 'https://example.com/g.png');

    final again = IncomingCall.fromPush(call.toExtra())!;
    expect(again.chatId, 'g1');
    expect(again.isGroup, isTrue);
    expect(again.callerName, 'Kasun Silva');
    expect(again.peer.photoUrl, 'https://example.com/g.png');
    expect(IncomingCall.fromPush({'callerName': 'x'}), isNull);

    // A group without a photo: never the caller's, which the push has even
    // for members the caller blocked (MOBILE_INTEGRATION §6 "Blocking").
    final noPhoto = IncomingCall.fromPush({
      'callId': 'c2',
      'chatId': 'g1',
      'isGroupCall': 'true',
      'callerId': '+94771234568',
      'callerName': 'Kasun Silva',
      'chatTitle': 'Team Ballys',
      'callerImageUrl': '',
      'callerProfileImageUrl': 'https://example.com/kasun.png',
    })!;
    expect(noPhoto.peer.photoUrl, isNull);
    expect(IncomingCall.fromPush(noPhoto.toExtra())!.peer.photoUrl, isNull);
    // One to one, the caller's own: blocked people can't call.
    final kasun = IncomingCall.fromPush({
      'callId': 'c3',
      'chatId': 'k1',
      'isGroupCall': 'false',
      'callerId': '+94771234568',
      'callerName': 'Kasun Silva',
      'callerProfileImageUrl': 'https://example.com/kasun.png',
    })!;
    expect(kasun.peer.photoUrl, 'https://example.com/kasun.png');
  });

  test('the ringback tone is a valid WAV file', () {
    final wav = ToneRingback.ringbackWav();
    expect(ascii.decode(wav.sublist(0, 4)), 'RIFF');
    expect(ascii.decode(wav.sublist(8, 12)), 'WAVE');
    expect(wav.length, 44 + 8000 * 4 * 2);
  });
}
