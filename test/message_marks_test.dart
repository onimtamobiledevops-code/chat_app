import 'dart:convert';

import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/data/repositories/attachment_repository.dart';
import 'package:chat_app/data/repositories/chat_repository.dart';
import 'package:chat_app/data/repositories/e2ee_repository.dart';
import 'package:chat_app/data/sources/session_storage.dart';
import 'package:chat_app/features/conversation/widgets/message_actions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('marks', () {
    test('are read from the server, passing over anything else', () {
      final marks = MessageMarks.fromJson({
        'starred': ['a', 3, null, 'b'],
        'pinned': 'c',
      });
      expect(marks.starred, ['a', 'b']);
      expect(marks.pinned, isEmpty);
      expect(marks.isStarred('a'), isTrue);
      expect(marks.isPinned('a'), isFalse);
    });

    test('a new one is the newest; one marked already keeps its place', () {
      const marks = MessageMarks(starred: ['a', 'b'], pinned: ['a']);
      expect(marks.withStar('c', true).starred, ['a', 'b', 'c']);
      expect(marks.withStar('a', true).starred, ['a', 'b']);
      expect(marks.withStar('a', false).starred, ['b']);
      expect(marks.withPin('b', true).pinned, ['a', 'b']);
      expect(marks.withPin('a', false).pinned, isEmpty);
      final gone = marks.without('a');
      expect(gone.starred, ['b']);
      expect(gone.pinned, isEmpty);
    });
  });

  group('the API', () {
    final asked = <http.Request>[];
    Map<String, Object?> answer = {};
    final account = Account(
      user: const User(id: '+94771234567', name: 'Kasun'),
      status: AccountStatus.approved,
      device: const DeviceStatus(
        signalDeviceId: 1,
        role: DeviceRole.primary,
        pinStatus: PinStatus.unlocked,
      ),
    );
    final api = ApiClient(
      httpClient: MockClient((request) async {
        asked.add(request);
        return http.Response(jsonEncode({'success': true, ...answer}), 200);
      }),
    )..token = 'session';
    final repository = ChatWBeeChatRepository(
      api: api,
      e2ee: E2eeRepository(api: api, sessionStorage: SessionStorage()),
      attachments: AttachmentRepository(api),
      account: () => account,
    );
    setUp(asked.clear);

    test("reads a chat's marks, as they come or wrapped", () async {
      answer = {
        'starred': ['m1', 'm2'],
        'pinned': ['m2'],
      };
      var marks = await repository.fetchMarks('c 1');
      expect(asked.single.url.path, '/api/chats/c%201/marks');
      expect(marks.starred, ['m1', 'm2']);
      expect(marks.pinned, ['m2']);

      answer = {
        'marks': {
          'starred': ['m3'],
          'pinned': <String>[],
        },
      };
      marks = await repository.fetchMarks('c1');
      expect(marks.starred, ['m3']);
    });

    test('reads the starred messages of every chat', () async {
      answer = {
        'starred': [
          {'chatId': 'c1', 'messageId': 'm1'},
          {'chatId': 'c2'},
          {'chatId': 'c2', 'messageId': 'm9'},
        ],
        'pinned': [
          {'chatId': 'c1', 'messageId': 'm2'},
        ],
      };
      expect(await repository.fetchStarred(), [
        (chatId: 'c1', messageId: 'm1'),
        (chatId: 'c2', messageId: 'm9'),
      ]);
      expect(asked.single.url.path, '/api/marks');
    });

    test('stars, unstars, pins and unpins', () async {
      answer = {};
      await repository.setStarred('c1', 'm 1', true);
      await repository.setStarred('c1', 'm 1', false);
      await repository.setMessagePinned('c1', 'm 1', true);
      await repository.setMessagePinned('c1', 'm 1', false);
      expect(
        [for (final request in asked) request.method],
        [for (var i = 0; i < 4; i++) 'POST'],
      );
      expect(
        [for (final request in asked) request.url.path],
        [
          '/api/chats/c1/messages/m%201/star',
          '/api/chats/c1/messages/m%201/unstar',
          '/api/chats/c1/messages/m%201/pin',
          '/api/chats/c1/messages/m%201/unpin',
        ],
      );
    });
  });

  group('the message menu', () {
    Message message({
      bool isMe = true,
      MessageKind kind = MessageKind.text,
      ViewOnce? viewOnce,
      MessageStatus status = MessageStatus.read,
    }) => Message(
      id: 'm1',
      text: 'Hello',
      time: DateTime(2026, 12, 18),
      isMe: isMe,
      kind: kind,
      viewOnce: viewOnce,
      status: status,
    );

    test('stars and pins a message, or undoes it', () {
      expect(actionsFor(message()), [
        MessageAction.reply,
        MessageAction.copy,
        MessageAction.forward,
        MessageAction.share,
        MessageAction.star,
        MessageAction.pin,
        MessageAction.edit,
        MessageAction.info,
        MessageAction.deleteForEveryone,
        MessageAction.deleteForMe,
      ]);
      expect(
        actionsFor(message(isMe: false), starred: true, pinned: true),
        containsAllInOrder([MessageAction.unstar, MessageAction.unpin]),
      );
    });

    test("not view once messages, deleted ones or those not sent", () {
      const marks = [
        MessageAction.star,
        MessageAction.unstar,
        MessageAction.pin,
        MessageAction.unpin,
      ];
      for (final m in [
        message(viewOnce: const ViewOnce(kind: AttachmentKind.image)),
        message(kind: MessageKind.deleted),
        message(status: MessageStatus.sending),
        message(status: MessageStatus.failed),
      ]) {
        expect(actionsFor(m), isNot(anyElement(isIn(marks))));
      }
    });
  });
}
