import 'dart:convert';
import 'dart:io';

import 'package:chat_app/core/crypto/vault.dart';
import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/core/utils/tick_pacing.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/data/repositories/attachment_repository.dart';
import 'package:chat_app/data/repositories/chat_repository.dart';
import 'package:chat_app/data/repositories/e2ee_repository.dart';
import 'package:chat_app/data/sources/session_storage.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _me = '+94771234567', _nimal = '+94770000001';

final _account = Account(
  user: const User(id: _me, name: 'Me'),
  status: AccountStatus.approved,
  device: const DeviceStatus(
    signalDeviceId: 1,
    role: DeviceRole.primary,
    pinStatus: PinStatus.unlocked,
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<Uri> asked;
  late Map<String, Object?> answer;
  late ChatWBeeChatRepository repository;

  setUp(() {
    asked = [];
    answer = {};
    final api = ApiClient(
      httpClient: MockClient((request) async {
        asked.add(request.url);
        return http.Response(jsonEncode({'success': true, ...answer}), 200);
      }),
    )..token = 'session';
    repository = ChatWBeeChatRepository(
      api: api,
      e2ee: E2eeRepository(
        api: api,
        sessionStorage: SessionStorage(),
        storeVault: MemoryVault(),
        cacheVault: MemoryVault(),
      ),
      attachments: AttachmentRepository(api, root: () async => Directory('x')),
      account: () => _account,
    );
  });

  Map<String, Object?> message(String id, Map<String, Object?> ticks) => {
    'messageId': id,
    'senderId': _me,
    'type': 'text',
    'timestamp': '2026-12-16T10:00:00Z',
    'isDeleted': true, // so that there's nothing to decrypt
    'text': 'x',
    ...ticks,
  };
  final messages = [
    message('sent', {'delivered': false, 'read': false}),
    message('delivered', {'delivered': true, 'read': false}),
    message('read', {'delivered': true, 'read': true}),
    message('seen', {
      'delivered': true,
      'seenBy': [
        {'userId': _nimal, 'name': 'Nimal', 'readAt': '2026-12-16T10:01:00Z'},
      ],
    }),
    // From a server that doesn't say.
    message('old', {}),
  ];
  const statuses = {
    'sent': MessageStatus.sent,
    'delivered': MessageStatus.delivered,
    'read': MessageStatus.read,
    'seen': MessageStatus.read,
    'old': MessageStatus.sent,
  };

  test('messages say how far they got', () async {
    answer = {'messages': messages};
    final page = await repository.fetchMessages('c1');
    expect({for (final m in page.messages) m.id: m.status}, statuses);
  });

  test('asking only how far messages got reads them from one on', () async {
    answer = {'messages': messages};
    expect(await repository.fetchStatuses('c1', 41), statuses);
    expect(asked.single.path, '/api/chats/c1/messages');
    expect(asked.single.queryParameters['after'], '41');
  });

  test('the chat list says it in its own words', () async {
    Map<String, Object?> chat(String id, Map<String, Object?> ticks) => {
      'chatId': id,
      'isGroup': false,
      'participants': [
        {'userId': _me, 'name': 'Me'},
        {'userId': _nimal, 'name': 'Nimal'},
      ],
      'lastMessage': {...message('m-$id', ticks), 'id': 'm-$id'},
    };
    answer = {
      'chats': [
        chat('a', {'isDelivered': false, 'isRead': false}),
        chat('b', {'isDelivered': true, 'isRead': false}),
        chat('c', {'isDelivered': true, 'isRead': true}),
      ],
    };
    final chats = await repository.fetchChats();
    expect(
      [for (final chat in chats) chat.lastMessage!.status],
      [MessageStatus.sent, MessageStatus.delivered, MessageStatus.read],
    );
  });

  group('ticks', () {
    Message said(
      MessageStatus status, {
      bool isMe = true,
      MessageKind kind = MessageKind.text,
    }) => Message(
      id: 'm',
      text: 'Hi',
      time: DateTime(2026, 12, 16),
      isMe: isMe,
      status: status,
      kind: kind,
    );

    test('never go back when an older answer comes late', () {
      MessageStatus after(MessageStatus before, MessageStatus answer) =>
          said(before).reached(answer).status;
      const sending = MessageStatus.sending,
          sent = MessageStatus.sent,
          delivered = MessageStatus.delivered,
          read = MessageStatus.read,
          failed = MessageStatus.failed;
      expect(after(sending, sent), sent);
      expect(after(sent, delivered), delivered);
      expect(after(delivered, read), read);
      expect(after(read, delivered), read);
      expect(after(read, sent), read);
      expect(after(delivered, sent), delivered);
      // Tried again after failing.
      expect(after(failed, sending), sending);
      expect(after(sending, failed), failed);
      expect(after(failed, sent), sent);
    });

    test("are for the user's own messages, not deleted ones", () {
      const sent = MessageStatus.sent;
      expect(said(sent).hasTicks, isTrue);
      expect(said(sent, isMe: false).hasTicks, isFalse);
      expect(said(sent, kind: MessageKind.deleted).hasTicks, isFalse);
      expect(said(sent, kind: MessageKind.system).hasTicks, isFalse);
      expect(said(sent).isUndelivered, isTrue);
      expect(said(MessageStatus.delivered).isUndelivered, isFalse);
      expect(said(MessageStatus.sending).isUndelivered, isFalse);
    });

    test('are asked about each time for two minutes, then once a minute: '
        'one to someone who blocked the user never arrives', () {
      final start = DateTime(2026, 12, 17, 10);
      final sent = said(MessageStatus.sent).copyWith(time: start);
      final pacing = TickPacing();
      bool askAt(Duration after) => withClock(
        Clock.fixed(start.add(after)),
        () => pacing.shouldAsk([sent]),
      );
      Duration s(int seconds) => Duration(seconds: seconds);

      expect(pacing.shouldAsk(const []), isFalse);
      for (final at in [5, 10, 115]) {
        expect(askAt(s(at)), isTrue, reason: '$at s');
      }
      expect(askAt(s(125)), isFalse); // 10 s after the last
      expect(askAt(s(170)), isFalse);
      expect(askAt(s(175)), isTrue); // a minute after
      expect(askAt(s(180)), isFalse);
      expect(askAt(s(234)), isFalse);
      expect(askAt(s(235)), isTrue);

      // A new one is asked about straight away again.
      final next = said(MessageStatus.sent).copyWith(time: start.add(s(236)));
      expect(
        withClock(
          Clock.fixed(start.add(s(240))),
          () => pacing.shouldAsk([sent, next]),
        ),
        isTrue,
      );
    });
  });
}
