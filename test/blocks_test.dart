import 'dart:convert';
import 'dart:io';

import 'package:chat_app/core/crypto/vault.dart';
import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/data/repositories/attachment_repository.dart';
import 'package:chat_app/data/repositories/blocks_repository.dart';
import 'package:chat_app/data/repositories/chat_repository.dart';
import 'package:chat_app/data/repositories/e2ee_repository.dart';
import 'package:chat_app/data/sources/session_storage.dart';
import 'package:chat_app/shared/widgets/avatar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late List<http.Request> asked;
  late Map<String, Object?> answer;
  late ApiClient api;

  setUp(() {
    asked = [];
    answer = {};
    api = ApiClient(
      httpClient: MockClient((request) async {
        asked.add(request);
        return http.Response(jsonEncode({'success': true, ...answer}), 200);
      }),
    )..token = 'session';
  });

  test('people are blocked, listed and unblocked on the server', () async {
    final blocks = BlocksRepository(api);
    await blocks.block('+94770000001');
    expect(jsonDecode(asked.single.body), {'userId': '+94770000001'});

    answer = {
      'users': [
        {
          'userId': '+94770000001',
          'name': 'Nimal',
          'profileImageUrl': 'https://example.com/a.jpg',
          'blockedAt': '2026-12-15T04:00:00Z',
        },
        {'userId': '+94770000002', 'name': null, 'profileImageUrl': null},
      ],
    };
    final users = await blocks.blocked();
    expect([for (final u in users) u.name], ['Nimal', '+94770000002']);
    expect(users.first.photoUrl, 'https://example.com/a.jpg');

    await blocks.unblock('+94770000001');
    expect(
      [for (final r in asked) '${r.method} ${r.url}'.split('/api').last],
      ['/blocks', '/blocks', '/blocks/%2B94770000001'],
    );
    expect([for (final r in asked) r.method], ['POST', 'GET', 'DELETE']);
  });

  test('a one-to-one chat says when the user blocked the other person, and '
      'keeps saying so as it changes', () async {
    answer = {
      'chats': [
        {'chatId': 'c1', 'isGroup': false, 'isBlocked': true},
        {'chatId': 'c2', 'isGroup': false, 'isBlocked': false},
        {'chatId': 'c3', 'isGroup': false},
        {'chatId': 'g1', 'isGroup': true, 'isBlocked': true},
      ],
    };
    final chats = await ChatWBeeChatRepository(
      api: api,
      e2ee: E2eeRepository(
        api: api,
        sessionStorage: SessionStorage(),
        cacheVault: MemoryVault(),
      ),
      attachments: AttachmentRepository(api, root: () async => Directory('x')),
      account: () => Account(
        user: const User(id: '+94771234567', name: 'Me'),
        status: AccountStatus.approved,
        device: const DeviceStatus(
          signalDeviceId: 1,
          role: DeviceRole.primary,
          pinStatus: PinStatus.unlocked,
        ),
      ),
    ).fetchChats();
    expect([for (final c in chats) c.isBlocked], [true, false, false, false]);
    expect(chats.first.copyWith(unreadCount: 0).isBlocked, isTrue);
    expect(chats.first.withMute(muted: true).isBlocked, isTrue);
    expect(chats.first.copyWith(isBlocked: false).isBlocked, isFalse);
  });

  group('someone who blocked the user comes without a picture', () {
    test('"" or nothing is no picture', () async {
      for (final none in [null, '', '  ']) {
        expect(
          User.fromJson({
            'userId': '+94770000001',
            'profileImageUrl': none,
          }).photoUrl,
          isNull,
          reason: '$none',
        );
      }
      expect(
        User.fromJson({
          'userId': '+94770000001',
          'profileImageUrl': 'https://example.com/a.jpg',
        }).photoUrl,
        'https://example.com/a.jpg',
      );
      expect(
        GroupInfo.fromJson({'groupId': 'g1', 'groupAvatarUrl': ''}).avatarUrl,
        isNull,
      );

      answer = {
        'chats': [
          {
            'chatId': 'c1',
            'isGroup': false,
            'participants': [
              {'userId': '+94771234567', 'profileImageUrl': 'https://x/me'},
              {
                'userId': '+94770000001',
                'name': 'Nimal',
                'profileImageUrl': '',
              },
            ],
          },
          {'chatId': 'g1', 'isGroup': true, 'groupAvatarUrl': ''},
        ],
      };
      final chats = await ChatWBeeChatRepository(
        api: api,
        e2ee: E2eeRepository(
          api: api,
          sessionStorage: SessionStorage(),
          cacheVault: MemoryVault(),
        ),
        attachments: AttachmentRepository(
          api,
          root: () async => Directory('x'),
        ),
        account: () => Account(
          user: const User(id: '+94771234567', name: 'Me'),
          status: AccountStatus.approved,
          device: const DeviceStatus(
            signalDeviceId: 1,
            role: DeviceRole.primary,
            pinStatus: PinStatus.unlocked,
          ),
        ),
      ).fetchChats();
      expect(chats.first.user.name, 'Nimal');
      expect([for (final c in chats) c.user.photoUrl], [null, null]);
    });

    testWidgets('the placeholder shows, not a broken picture', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Avatar(
            user: User(id: '+94770000001', name: 'Nimal Perera', photoUrl: ''),
          ),
        ),
      );
      expect(find.text('NP'), findsOneWidget);
    });
  });
}
