import 'dart:async';

import 'package:chat_app/core/crypto/vault.dart';
import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/core/notifications/message_notifications.dart';
import 'package:chat_app/core/notifications/push_notification_service.dart';
import 'package:chat_app/core/realtime/realtime_source.dart';
import 'package:chat_app/data/models/call_key.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/data/repositories/e2ee_repository.dart';
import 'package:chat_app/data/sources/session_storage.dart';
import 'package:chat_app/features/push/message_push.dart';
import 'package:chat_app/features/push/push_relay.dart';
import 'package:chat_app/features/realtime/realtime.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_realtime.dart';

const _me = '+94771234567';
const _kasun = '+94771234568';

Realtime _realtime(FakeRealtimeSource source, {String? token}) =>
    Realtime(source, phone: _me, token: () async => token);

/// Decrypts every message to [payloads] by id.
class _Decrypting extends E2eeRepository {
  _Decrypting(this.payloads)
    : super(
        api: ApiClient(),
        sessionStorage: SessionStorage(),
        storeVault: MemoryVault(),
        cacheVault: MemoryVault(),
      );

  final Map<String, Map<String, dynamic>> payloads;
  final envelopes = <Map<String, dynamic>?>[];

  @override
  Future<Map<String, dynamic>?> decrypt(
    Account account, {
    required String chatId,
    required String messageId,
    required String senderId,
    int? senderSignalDeviceId,
    Map<String, dynamic>? envelope,
    Map<String, dynamic>? history,
    String? editedAt,
    bool anyVersion = false,
    Future<Map<String, dynamic>?> Function()? fetchHistory,
    bool remember = true,
  }) async {
    envelopes.add(envelope);
    return payloads[messageId];
  }
}

PushEvent _push(
  Map<String, String> details, {
  String msgType = '11',
}) => PushEvent.fromData({
  'msg_type': msgType,
  'Details':
      '{${details.entries.map((e) => '"${e.key}":"${e.value}"').join(',')}}',
});

void main() {
  group('Firestore', () {
    testWidgets('someone is online only within the 3-minute lease, looked at '
        'again every minute', (tester) async {
      final source = FakeRealtimeSource(signedInAs: _me);
      final users = <User>[];
      final listening = _realtime(source).user(_kasun).listen(users.add);

      source.setDocument('users/$_kasun', {
        'name': 'Kasun',
        'isOnline': true,
        'lastSeen': clock.now().subtract(const Duration(minutes: 2)),
        'profileImageUrl': 'https://example.com/kasun.jpg',
      });
      await tester.pump();
      expect(users.last.name, 'Kasun');
      expect(users.last.isOnline, isTrue);
      // The same for everyone, also those Kasun blocked: pictures come from
      // the API only (MOBILE_INTEGRATION §6 "Blocking").
      expect(users.last.photoUrl, isNull);

      // The lease runs out without the document changing.
      await tester.pump(const Duration(minutes: 1));
      expect(users.last.isOnline, isFalse);
      expect(users.last.lastSeen, isNotNull);

      source.setDocument('users/$_kasun', {
        'name': 'Kasun',
        'isOnline': true,
        'onlineOn': ['web'],
        'lastSeen': clock.now(),
      });
      await tester.pump();
      expect(users.last.isOnline, isTrue);
      expect(users.last.onlineOn, [OnlineOn.web]);
      // Not awaited: in a widget test that waits on fake time.
      unawaited(listening.cancel());
      await tester.pump();
    });

    testWidgets('typing shows for about 6 seconds after each update, and not '
        'for the user', (tester) async {
      final source = FakeRealtimeSource(signedInAs: _me);
      const path = 'chats/c1/typing';
      source.setCollection(path, [
        // Left over from a while ago.
        {
          'userId': '+94770000001',
          'userName': 'Old',
          'updatedAt': clock.now().subtract(const Duration(minutes: 5)),
        },
      ]);
      final seen = <List<Typist>>[];
      final listening = _realtime(source).typing('c1').listen(seen.add);
      await tester.pump();
      expect(seen.last, isEmpty);

      source.setCollection(path, [
        {'userId': _me, 'userName': 'Me', 'updatedAt': clock.now()},
        {'userId': _kasun, 'userName': 'Kasun', 'updatedAt': clock.now()},
      ]);
      await tester.pump();
      expect(seen.last, [(id: _kasun, name: 'Kasun')]);

      // Still typing: the entry is updated every 3–4 s.
      await tester.pump(const Duration(seconds: 4));
      source.setCollection(path, [
        {
          'userId': _kasun,
          'userName': 'Kasun',
          'updatedAt': clock.now().add(const Duration(seconds: 1)),
        },
      ]);
      await tester.pump(const Duration(seconds: 4));
      expect(seen.last, [(id: _kasun, name: 'Kasun')]);

      // Stopped.
      await tester.pump(const Duration(seconds: 3));
      expect(seen.last, isEmpty);
      // Not awaited: in a widget test that waits on fake time.
      unawaited(listening.cancel());
      await tester.pump();
    });

    testWidgets('only fresh call signals count', (tester) async {
      final source = FakeRealtimeSource(signedInAs: _me);
      final events = <PushEvent>[];
      final listening = _realtime(source).callSignals().listen(events.add);
      source.setDocument('callSignals/$_me', {
        'msg_type': 20,
        'action': 'call_incoming',
        'callId': 'old',
        'sentAt': clock
            .now()
            .subtract(const Duration(minutes: 2))
            .millisecondsSinceEpoch,
      });
      await tester.pump();
      source.setDocument('callSignals/$_me', {
        'msg_type': 20,
        'action': 'call_incoming',
        'callId': 'c9',
        'isGroupCall': false,
        'sentAt': clock.now().millisecondsSinceEpoch,
      });
      await tester.pump();
      expect([for (final e in events) e.data['callId']], ['c9']);
      expect(events.single.data['msg_type'], '20');
      expect(events.single.data['isGroupCall'], 'false');
      // Not awaited: in a widget test that waits on fake time.
      unawaited(listening.cancel());
      await tester.pump();
    });

    testWidgets('turned away by the rules, it signs in again once and '
        'listens again', (tester) async {
      final source = FakeRealtimeSource()
        ..denyNext.addAll(['users/$_kasun', 'users/+94770000009']);
      final realtime = _realtime(source, token: 'custom-1');
      expect(await realtime.start(), isTrue);
      expect(source.tokens, ['custom-1']);

      source.setDocument('users/$_kasun', {'name': 'Kasun'});
      final users = <User>[];
      final listening = realtime.user(_kasun).listen(users.add);
      await tester.pump();
      expect(source.signOuts, 1);
      expect(source.tokens, ['custom-1', 'custom-1']);
      expect(users.single.name, 'Kasun');

      // Once per session: denied again, the listener gives up.
      source.denyNext.add('users/$_kasun');
      Object? error;
      final again = realtime
          .user(_kasun)
          .listen((_) {}, onError: (Object e) => error = e);
      await tester.pump();
      expect(error, isA<RealtimeDenied>());
      expect(source.signOuts, 1);
      // Not awaited: in a widget test that waits on fake time.
      unawaited(listening.cancel());
      await tester.pump();
      unawaited(again.cancel());
      await tester.pump();
    });

    testWidgets('no token from the server (the empty app after a wrong PIN): '
        'no realtime', (tester) async {
      final source = FakeRealtimeSource();
      expect(await _realtime(source).start(), isFalse);
      expect(source.signedInAs, isNull);
    });
  });

  group('message notifications', () {
    final account = Account(
      user: const User(id: _me, name: 'Demo User'),
      status: AccountStatus.approved,
      device: const DeviceStatus(pinStatus: PinStatus.locked),
    );

    test('a new message is decrypted for its notification', () async {
      final push = MessagePush.from(
        _push({
          'action': 'new_message',
          'chatId': 'c1',
          'messageId': 'm1',
          'senderId': _kasun,
          'senderName': 'Kasun',
          'messageType': 'image',
          'senderSignalDeviceId': '2',
          'isGroup': 'true',
          'timestamp': '1763380000000',
          'envelopeType': 'whisper',
          'envelope': 'AAEC',
        }),
      )!;
      final e2ee = _Decrypting({
        'm1': {'text': 'Look!'},
      });
      final notice = (await push.notice(e2ee, account, chatTitle: 'Team'))!;
      expect(e2ee.envelopes.single, {'type': 'whisper', 'content': 'AAEC'});
      expect(notice.text, '📷 Look!');
      expect(notice.senderName, 'Kasun');
      expect(notice.chatTitle, 'Team');
      expect(notice.isGroup, isTrue);
      expect(push.senderSignalDeviceId, 2);
      expect(notice.time, DateTime.fromMillisecondsSinceEpoch(1763380000000));
    });

    test('a view once message says only what it is, and nothing is '
        'decrypted', () async {
      final push = MessagePush.from(
        _push({
          'action': 'new_message',
          'chatId': 'c1',
          'messageId': 'v1',
          'senderId': _kasun,
          'senderName': 'Kasun',
          'messageType': 'image',
          'viewOnce': 'true',
        }),
      )!;
      expect(push.viewOnce, isTrue);
      final e2ee = _Decrypting({
        'v1': {'text': 'Secret'},
      });
      final notice = (await push.notice(e2ee, account))!;
      expect(notice.text, '📷 View once photo');
      expect(e2ee.envelopes, isEmpty);
      final text = MessagePush.from(
        _push({
          'action': 'new_message',
          'chatId': 'c1',
          'messageId': 'v2',
          'senderId': _kasun,
          'messageType': 'text',
          'viewOnce': 'true',
        }),
      )!;
      expect((await text.notice(e2ee, account))!.text, 'View once message');
    });

    test("a call's key makes none: the call rings", () async {
      final push = MessagePush.from(
        _push({
          'action': 'new_message',
          'chatId': 'c1',
          'messageId': 'k1',
          'senderId': _kasun,
          'envelopeType': 'whisper',
          'envelope': 'AAEC',
        }),
      )!;
      final e2ee = _Decrypting({'k1': CallKey.create('call-1').toPayload()});
      expect(await push.notice(e2ee, account), isNull);
    });

    test('one that can\'t be read still says who it\'s from', () async {
      final push = MessagePush.from(
        _push({
          'action': 'mention',
          'chatId': 'c1',
          'messageId': 'm2',
          'senderId': _kasun,
          'senderName': '',
        }),
      )!;
      expect(push.envelope, isNull); // Too big for the push.
      final notice = (await push.notice(_Decrypting({}), account))!;
      expect(notice.text, 'New message');
      expect(notice.senderName, _kasun);
    });

    test('silent copies, edits and call pushes make no notification', () {
      final base = {'chatId': 'c1', 'messageId': 'm1', 'senderId': _kasun};
      expect(
        MessagePush.from(
          _push({...base, 'action': 'new_message', 'silent': 'true'}),
        ),
        isNull,
      );
      expect(
        MessagePush.from(_push({...base, 'action': 'message_edited'})),
        isNull,
      );
      expect(
        MessagePush.from(
          _push({...base, 'action': 'new_message'}, msgType: '20'),
        ),
        isNull,
      );
    });

    test('an alert from ChatWBee shows as it came, its silent copy not at '
        'all', () {
      AnnouncementPush? from(
        Map<String, String> details, {
        String? title = 'Team Ballys',
        String? body = '📢 Closed on Friday',
        String msgType = '11',
      }) {
        final data = _push({'chatId': 'c6', ...details}, msgType: msgType).data;
        return AnnouncementPush.from(
          PushEvent.fromData(data, title: title, body: body),
        );
      }

      for (final action in ['group_announcement', 'group_welcome']) {
        final alert = from({'action': action})!;
        expect(alert.chatId, 'c6');
        expect(alert.title, 'Team Ballys');
        expect(alert.body, '📢 Closed on Friday');
        expect(from({'action': action, 'silent': 'true'}), isNull);
        // Not marked silent, but with nothing to show.
        expect(from({'action': action}, title: null, body: ' '), isNull);
      }
      expect(from({'action': 'group_welcome'}, title: null)!.title, 'ChatWBee');
      expect(from({'action': 'group_member_added'}), isNull);
      expect(from({'action': 'new_message'}), isNull);
      expect(from({'action': 'group_welcome'}, msgType: '20'), isNull);
    });

    test('a chat keeps its notification id in every isolate', () {
      expect(MessageNotifications.idFor('chat-1'), 1847519737);
      expect(
        MessageNotifications.idFor('chat-2'),
        isNot(MessageNotifications.idFor('chat-1')),
      );
      expect(MessageNotifications.idFor('x'), greaterThanOrEqualTo(0));
      // Apart from its messages, so neither replaces the other.
      expect(
        MessageNotifications.announcementIdFor('chat-1'),
        isNot(MessageNotifications.idFor('chat-1')),
      );
    });

    test(
      'FCM\'s isolate passes new messages to the app\'s while it runs',
      () async {
        PushRelay.listen();
        final relayed = PushRelay.events.first;
        final taken = await PushRelay.forward({
          'msg_type': '11',
          'action': 'new_message',
          'chatId': 'c1',
        });
        expect(taken, isTrue);
        expect((await relayed).chatId, 'c1');
      },
    );
  });
}
