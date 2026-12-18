import 'dart:convert';

import 'package:chat_app/core/crypto/vault.dart';
import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/data/repositories/attachment_repository.dart';
import 'package:chat_app/data/repositories/chat_repository.dart';
import 'package:chat_app/data/repositories/e2ee_repository.dart';
import 'package:chat_app/data/sources/favourites_store.dart';
import 'package:chat_app/data/sources/session_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _kasun = '+94771234567', _nimali = '+94770000002';

void main() {
  test(
    "each user's favourites are kept apart, and through a restart",
    () async {
      final vault = MemoryVault();
      final store = FavouritesStore(vault);
      expect(await store.read(_kasun), isEmpty);
      await store.write(_kasun, {'a', 'b'});
      await store.write(_nimali, {'b'});

      final restarted = FavouritesStore(vault);
      expect(await restarted.read(_kasun), {'a', 'b'});
      expect(await restarted.read(_nimali), {'b'});

      await restarted.write(_kasun, const {});
      expect(await restarted.read(_kasun), isEmpty);
      expect(vault.data.keys, [_nimali]);
    },
  );

  test('saves made at the same time all stay', () async {
    final store = FavouritesStore(MemoryVault());
    await Future.wait([
      store.write(_kasun, {'a'}),
      store.write(_nimali, {'b'}),
      store.write(_kasun, {'a', 'c'}),
    ]);
    expect(await store.read(_kasun), {'a', 'c'});
    expect(await store.read(_nimali), {'b'});
  });

  test('forgets one user, or everyone', () async {
    final vault = MemoryVault();
    final store = FavouritesStore(vault);
    await store.write(_kasun, {'a'});
    await store.write(_nimali, {'b'});
    await store.forget(userId: _kasun);
    expect(await store.read(_kasun), isEmpty);
    expect(await store.read(_nimali), {'b'});

    await store.forget();
    expect(await store.read(_nimali), isEmpty);
    expect(vault.data, isEmpty);
  });

  test('anything else in the file is passed over', () async {
    final vault = MemoryVault()
      ..data = {
        _kasun: ['a', 3, null],
        _nimali: 'b',
      };
    final store = FavouritesStore(vault);
    expect(await store.read(_kasun), {'a'});
    expect(await store.read(_nimali), isEmpty);
  });

  test('the file goes once nobody has any left', () async {
    final vault = _CountedVault();
    final store = FavouritesStore(vault);
    await store.write(_kasun, {'a'});
    await store.write(_nimali, {'b'});
    await store.write(_kasun, const {});
    expect(vault.deletes, 0);
    await store.write(_nimali, const {});
    expect(vault.deletes, 1);
    expect(vault.data, isEmpty);
  });

  group('the API', () {
    final asked = <http.Request>[];
    final account = Account(
      user: const User(id: _kasun, name: 'Kasun'),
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
        final path = request.url.path;
        return http.Response(
          jsonEncode({
            'success': true,
            if (path.endsWith('/chats') || path.endsWith('/hidden'))
              'chats': [
                {
                  'chatId': 'g1',
                  'isGroup': true,
                  'groupName': 'Team',
                  'isFavourite': true,
                },
                {'chatId': 'g2', 'isGroup': true, 'groupName': 'Family'},
              ],
          }),
          200,
        );
      }),
    )..token = 'session';
    final repository = ChatWBeeChatRepository(
      api: api,
      e2ee: E2eeRepository(api: api, sessionStorage: SessionStorage()),
      attachments: AttachmentRepository(api),
      account: () => account,
    );

    test('reads which chats are favourites, hidden ones too', () async {
      for (final chats in [
        await repository.fetchChats(),
        await repository.fetchHiddenChats(),
      ]) {
        expect([for (final chat in chats) chat.isFavourite], [true, false]);
      }
    });

    test('adds a chat and takes it off', () async {
      asked.clear();
      await repository.setFavourite('g 1', true);
      await repository.setFavourite('g 1', false);
      expect([for (final request in asked) request.method], ['POST', 'POST']);
      expect(
        [for (final request in asked) request.url.path],
        ['/api/chats/g%201/favourite', '/api/chats/g%201/unfavourite'],
      );
    });
  });

  test('a chat keeps its star through its other changes', () {
    const chat = Chat(
      id: 'c1',
      user: User(id: 'u', name: 'U'),
      isFavourite: true,
    );
    expect(chat.copyWith(unreadCount: 3).isFavourite, isTrue);
    expect(chat.withMute(muted: true).isFavourite, isTrue);
    expect(chat.copyWith(isFavourite: false).isFavourite, isFalse);
  });
}

class _CountedVault extends MemoryVault {
  int deletes = 0;

  @override
  Future<void> delete() async {
    deletes++;
    await super.delete();
  }
}
