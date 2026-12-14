import 'dart:convert';

import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/data/repositories/attachment_repository.dart';
import 'package:chat_app/data/repositories/chat_repository.dart';
import 'package:chat_app/data/repositories/e2ee_repository.dart';
import 'package:chat_app/data/sources/session_storage.dart';
import 'package:chat_app/features/chats/providers/chats_provider.dart';
import 'package:chat_app/features/chats/widgets/mute_dialog.dart';
import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _me = '+94771234567';

final _account = Account(
  user: const User(id: _me, name: 'Me'),
  status: AccountStatus.approved,
  device: const DeviceStatus(
    signalDeviceId: 1,
    role: DeviceRole.primary,
    pinStatus: PinStatus.unlocked,
  ),
);

/// The API, answering [handle], and the requests it got.
ChatWBeeChatRepository _repository(
  Map<String, Object?> Function(http.Request request) handle,
  List<http.Request> asked,
) {
  final api = ApiClient(
    httpClient: MockClient((request) async {
      asked.add(request);
      return http.Response(
        jsonEncode({'success': true, ...handle(request)}),
        200,
      );
    }),
  )..token = 'session';
  return ChatWBeeChatRepository(
    api: api,
    e2ee: E2eeRepository(api: api, sessionStorage: SessionStorage()),
    attachments: AttachmentRepository(api),
    account: () => _account,
  );
}

Chat _chat(String id, {int unread = 0, bool muted = false, DateTime? until}) =>
    Chat(
      id: id,
      user: User(id: id, name: id),
      unreadCount: unread,
      muted: muted,
      mutedUntil: until,
    );

void main() {
  final now = DateTime(2026, 12, 14, 9);

  test('a mute lasts until its end, or until unmuted', () {
    withClock(Clock.fixed(now), () {
      expect(_chat('a').isMuted, isFalse);
      expect(_chat('a', muted: true).isMuted, isTrue); // always
      final later = now.add(const Duration(hours: 8));
      expect(_chat('a', muted: true, until: later).isMuted, isTrue);
      final ended = now.subtract(const Duration(minutes: 1));
      expect(_chat('a', muted: true, until: ended).isMuted, isFalse);
      expect(_chat('a', muted: true).withMute(muted: false).isMuted, isFalse);
      expect(_chat('a').withMute(muted: true, until: later).mutedUntil, later);
    });
    expect(
      [for (final d in MuteFor.values) d.id],
      ['8h', '1w', '1y', 'always'],
    );
    expect(MuteFor.always.endsAfter(now), isNull);
    expect(MuteFor.week.endsAfter(now), DateTime(2026, 12, 21, 9));
  });

  test('says until when, as WhatsApp does', () {
    String label(DateTime? until) =>
        muteLabel(_chat('a', muted: true, until: until), now: now);
    expect(label(DateTime(2026, 12, 14, 17, 30)), 'Muted until 5:30 PM');
    expect(label(DateTime(2026, 12, 15, 9)), 'Muted until tomorrow, 9:00 AM');
    expect(label(DateTime(2026, 12, 21, 9)), 'Muted until 21/12/26');
    expect(label(null), 'Muted until you unmute it');
  });

  group('the API', () {
    test('reads which chats are muted, and till when', () async {
      final asked = <http.Request>[];
      final chats = await _repository(
        (_) => {
          'chats': [
            {
              'chatId': 'c1',
              'isGroup': true,
              'groupName': 'Team',
              'isMuted': true,
              'mutedUntil': '2099-12-21T09:00:00Z',
            },
            {'chatId': 'c2', 'isGroup': true, 'groupName': 'Family'},
          ],
        },
        asked,
      ).fetchChats();
      expect(chats.first.isMuted, isTrue);
      expect(chats.first.mutedUntil!.toUtc(), DateTime.utc(2099, 12, 21, 9));
      expect(chats.last.isMuted, isFalse);
    });

    test(
      'mutes for the time chosen, taking the end the server gives',
      () async {
        final asked = <http.Request>[];
        final until = await _repository(
          (_) => {'isMuted': true, 'mutedUntil': '2099-12-21T09:00:00Z'},
          asked,
        ).mute('c1', MuteFor.week);
        expect(asked.single.url.path, '/api/chats/c1/mute');
        expect(jsonDecode(asked.single.body), {'duration': '1w'});
        expect(until!.toUtc(), DateTime.utc(2099, 12, 21, 9));
      },
    );

    test('counts the end itself if the server says nothing of it', () async {
      final asked = <http.Request>[];
      final repository = _repository((_) => {}, asked);
      final until = await withClock(
        Clock.fixed(now),
        () => repository.mute('c1', MuteFor.eightHours),
      );
      expect(until, DateTime(2026, 12, 14, 17));
      expect(await repository.mute('c1', MuteFor.always), isNull);

      await repository.unmute('c1');
      expect(asked.last.url.path, '/api/chats/c1/unmute');
    });
  });

  test("muted chats leave the badge and the Unread chip's count", () async {
    final container = ProviderContainer(
      overrides: [
        chatsProvider.overrideWith(
          () => _FixedChats([
            _chat('a', unread: 3),
            _chat('b', unread: 5, muted: true),
            _chat('c', unread: 1),
          ]),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(chatsProvider.future);
    expect(container.read(totalUnreadProvider), 4);
    expect(container.read(unreadChatsProvider), 2);
  });
}

class _FixedChats extends ChatsNotifier {
  _FixedChats(this.chats);

  final List<Chat> chats;

  @override
  Future<List<Chat>> build() async => chats;
}
