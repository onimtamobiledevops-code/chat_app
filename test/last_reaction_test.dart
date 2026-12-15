import 'dart:convert';
import 'dart:io';

import 'package:chat_app/core/crypto/vault.dart';
import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/data/repositories/attachment_repository.dart';
import 'package:chat_app/data/repositories/chat_repository.dart';
import 'package:chat_app/data/repositories/e2ee_repository.dart';
import 'package:chat_app/data/sources/session_storage.dart';
import 'package:chat_app/features/chats/widgets/chat_tile.dart';
import 'package:chat_app/features/realtime/realtime.dart';
import 'package:chat_app/shared/widgets/status_ticks.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A reaction newer than the last message, in the chat list
/// (MOBILE_INTEGRATION §7 `lastReaction`).
void main() {
  const me = '+94771234567';

  test('comes with the chat, the message it is to decrypted', () async {
    Map<String, Object?> chat(String id, Object? reaction) => {
      'chatId': id,
      'isGroup': false,
      'lastMessage': {
        'id': '$id-last',
        'type': 'text',
        'senderId': me,
        'preview': '🔒 Message',
      },
      'lastReaction': ?reaction,
    };
    Map<String, Object?> reaction(String messageId, {Object? userName}) => {
      'userId': '+94770000001',
      'userName': userName,
      'emoji': '👍',
      'timestamp': '2026-12-15T10:12:00Z',
      'message': {
        'id': messageId,
        'senderId': me,
        'senderSignalDeviceId': 1,
        'preview': '📷 Photo',
        'envelope': null,
        'history': null,
      },
    };
    final api = ApiClient(
      httpClient: MockClient(
        (_) async => http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'success': true,
              'chats': [
                chat('c1', reaction('m1', userName: 'Nimal')),
                chat('c2', reaction('m2', userName: ' ')),
                chat('c3', null),
                chat('c4', {'emoji': '👍'}), // whose?
                chat('c5', {'userId': me, 'emoji': '👍'}),
              ],
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        ),
      ),
    )..token = 'session';
    final chats = await ChatWBeeChatRepository(
      api: api,
      e2ee: E2eeRepository(
        api: api,
        sessionStorage: SessionStorage(),
        storeVault: MemoryVault(),
        // Sent from this phone, so it knows what it says.
        cacheVault: MemoryVault()
          ..data = {
            'm1': {'text': 'See you *tomorrow*'},
          },
      ),
      attachments: AttachmentRepository(api, root: () async => Directory('x')),
      account: () => Account(
        user: const User(id: me, name: 'Me'),
        status: AccountStatus.approved,
        device: const DeviceStatus(
          signalDeviceId: 1,
          role: DeviceRole.primary,
          pinStatus: PinStatus.unlocked,
        ),
      ),
    ).fetchChats();

    final [read, unread, none, broken, bare] = [
      for (final chat in chats) chat.lastReaction,
    ];
    expect((read!.userId, read.userName), ('+94770000001', 'Nimal'));
    expect(read.emoji, '👍');
    expect(read.message!.preview, 'See you tomorrow');
    // One this phone can't read shows the server's label.
    expect(unread!.userName, isNull);
    expect(unread.message!.preview, '📷 Photo');
    expect(none, isNull);
    expect(broken, isNull);
    expect(bare!.message, isNull);
  });

  group('on a chat', () {
    Message said(String id, {MessageKind kind = MessageKind.text}) => Message(
      id: id,
      text: 'Hello',
      time: DateTime(2026, 12, 15, 9),
      isMe: true,
      kind: kind,
    );

    Chat chat({
      String userId = '2',
      String? userName = 'Kasun',
      bool isGroup = false,
      Message? to,
    }) => Chat(
      id: 'c1',
      user: const User(id: '2', name: 'Kasun Silva'),
      isGroup: isGroup,
      members: const [ChatMember(User(id: '2', name: 'Kasun Silva'))],
      lastMessage: said('m2'),
      lastReaction: LastReaction(
        userId: userId,
        userName: userName,
        emoji: '❤️',
        message: to,
      ),
    );

    test('stays until a newer message', () {
      final before = chat(to: said('m1'));
      expect(before.copyWith(unreadCount: 0).lastReaction, isNotNull);
      expect(before.withMute(muted: true).lastReaction, isNotNull);
      // The same message, e.g. edited or now read.
      expect(before.copyWith(lastMessage: said('m2')).lastReaction, isNotNull);
      expect(before.copyWith(lastMessage: said('m3')).lastReaction, isNull);
    });

    testWidgets('says who reacted, with what and to what', (tester) async {
      Future<void> show(Chat chat) => tester.pumpWidget(
        ProviderScope(
          overrides: [
            typingProvider.overrideWith((_, _) => Stream.value(const [])),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: ChatTile(chat: chat, myId: me, onTap: () {}),
            ),
          ),
        ),
      );
      final to = said('m1');
      for (final (chat, line) in [
        (chat(to: to), 'Reacted ❤️ to "Hello"'),
        (chat(to: to, userId: me), 'You reacted ❤️ to "Hello"'),
        (chat(to: to, isGroup: true), 'Kasun reacted ❤️ to "Hello"'),
        (
          chat(to: to, isGroup: true, userName: null),
          'Kasun Silva reacted ❤️ to "Hello"',
        ),
        (chat(), 'Reacted ❤️ to a message'),
        (
          chat(to: said('m1', kind: MessageKind.locked)),
          'Reacted ❤️ to a message',
        ),
      ]) {
        await show(chat);
        expect(find.text(line), findsOneWidget);
        // Those are for the last message, which isn't what's shown.
        expect(find.byType(StatusTicks), findsNothing);
      }
      await show(
        Chat(
          id: 'c1',
          user: const User(id: '2', name: 'Kasun Silva'),
          lastMessage: to,
        ),
      );
      expect(find.text('Hello'), findsOneWidget);
      expect(find.byType(StatusTicks), findsOneWidget);
    });
  });
}
