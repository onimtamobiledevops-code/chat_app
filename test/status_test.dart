import 'dart:convert';
import 'dart:typed_data';

import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/core/utils/format.dart';
import 'package:chat_app/data/models/status_models.dart';
import 'package:chat_app/data/repositories/status_repository.dart';
import 'package:chat_app/features/status/view/status_style.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fake_statuses.dart';

void main() {
  StatusRepository repository(http.Client client) =>
      StatusRepository(ApiClient(httpClient: client)..token = 'session');

  test('reads the feed, and keeps only the live ones', () async {
    final server = FakeStatusServer(
      mine: [FakeStatusServer.text('m1', 'Mine', viewCount: 3)],
      people: [
        FakeStatusServer.person('+94770000001', 'Ann', [
          FakeStatusServer.text(
            'a1',
            'Hi',
            userId: '+94770000001',
            backgroundColor: '#1F8A70',
          ),
          FakeStatusServer.text(
            'a2',
            'Soon gone',
            userId: '+94770000001',
            left: const Duration(minutes: 5),
            viewed: true,
          ),
        ]),
      ],
    );
    final feed = await repository(server.client).fetch();
    expect(feed.mine.single.viewCount, 3);
    final ann = feed.people.single;
    expect(ann.user.name, 'Ann');
    expect([for (final u in ann.updates) u.text], ['Hi', 'Soon gone']);
    expect(ann.updates.first.background, 0xFF1F8A70);
    expect(ann.hasUnviewed, isTrue);
    expect(ann.firstUnviewed, 0);
    expect(feed.nextExpiry, ann.updates.last.expiresAt);

    final later = feed.liveAt(DateTime.now().add(const Duration(minutes: 6)));
    expect([for (final u in later.people.single.updates) u.id], ['a1']);
    final none = feed.liveAt(DateTime.now().add(const Duration(days: 1)));
    expect(none.mine, isEmpty);
    expect(none.people, isEmpty); // nobody with none left
    expect(feed.without('a1').people.single.hasUnviewed, isFalse);
  });

  test('posts a text status with its colour', () async {
    final server = FakeStatusServer();
    final posted = await repository(
      server.client,
    ).postText('Merry Christmas!', background: 0xFF1F8A70);
    expect(jsonDecode(server.posted.single), {
      'text': 'Merry Christmas!',
      'backgroundColor': '#1F8A70',
    });
    expect(posted!.text, 'Merry Christmas!');
    expect(hexColor(0xFF05000A), '#05000A');
    expect(parseHexColor('#ZZZZZZ'), isNull);
  });

  test('sends the font and look by name, with the colour as fallback, and '
      'leaves them out for a server that refuses them', () async {
    final server = FakeStatusServer();
    final posted = await repository(server.client).postText(
      'Fancy',
      background: StatusLook.sunset.fallback,
      look: 'sunset',
      font: 'classic',
    );
    expect(jsonDecode(server.posted.single), {
      'text': 'Fancy',
      'backgroundColor': '#E8505B',
      'font': 'classic',
      'background': 'sunset',
    });
    expect(posted!.font, 'classic');
    expect(posted.look, 'sunset');
    expect(posted.background, 0xFFE8505B);

    server.rejectStyle = true;
    final plain = await repository(server.client).postText(
      'Fancy again',
      background: StatusLook.sunset.fallback,
      look: 'sunset',
      font: 'classic',
    );
    expect(server.posted, hasLength(3)); // refused, then sent without them
    expect(jsonDecode(server.posted.last), {
      'text': 'Fancy again',
      'backgroundColor': '#E8505B',
    });
    expect(plain!.font, isNull);
    expect(plain.look, isNull);
  });

  test("reads the server's font and look names", () {
    expect(
      [for (final f in StatusFont.values) f.id],
      [
        'modern',
        'friendly',
        'classic',
        'cursive',
        'handwritten',
        'bold',
        'typewriter',
      ],
    );
    expect(StatusLook.values.map((l) => l.id), [
      'sunset', 'ocean', 'forest', 'aurora', 'berry', 'midnight', //
      'birthday', 'party', 'love', 'night', 'spring', 'hills', 'mountains',
      'waves', 'northern', 'fireworks', 'balloons', 'bokeh', 'confetti',
    ]);
    // One this app doesn't know: the modern font, on the plain colour.
    expect(StatusFont.parse('comic'), StatusFont.modern);
    expect(StatusFont.parse(null), StatusFont.modern);
    expect(StatusFont.parse('typewriter'), StatusFont.typewriter);
    expect(StatusLook.parse('glitter'), isNull);
    expect(StatusLook.parse(null), isNull);
    expect(StatusLook.parse('fireworks'), StatusLook.fireworks);

    final status = StatusUpdate.fromJson({
      ...FakeStatusServer.text(
        's1',
        'Hi',
        backgroundColor: '#1F8A70',
        background: 'ocean',
        font: 'handwritten',
      ),
    });
    expect(status.look, 'ocean');
    expect(status.font, 'handwritten');
    expect(status.background, 0xFF1F8A70);
  });

  testWidgets('draws every look, at any size', (tester) async {
    for (final size in const [Size(36, 36), Size(390, 844)]) {
      for (final look in StatusLook.values) {
        await tester.pumpWidget(
          Center(
            child: SizedBox.fromSize(
              size: size,
              child: StatusBackground(look: look),
            ),
          ),
        );
        expect(tester.takeException(), isNull, reason: look.id);
      }
    }
    // A plain colour without a look.
    await tester.pumpWidget(const StatusBackground(color: 0xFF5B6EE1));
    expect(
      tester.widget<ColoredBox>(find.byType(ColoredBox)).color,
      const Color(0xFF5B6EE1),
    );
  });

  test('posts a photo as it is, with its caption', () async {
    final server = FakeStatusServer();
    final png = Uint8List.fromList([
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, //
    ]);
    final posted = await repository(
      server.client,
    ).postPhoto(png, caption: 'Beach day');
    final body = server.posted.single;
    expect(body, contains('name="file"; filename="status.png"'));
    expect(body, contains('content-type: image/png'));
    expect(body, contains('name="caption"'));
    expect(body, contains('Beach day'));
    expect(posted!.isPhoto, isTrue);

    // Not one the server takes, e.g. HEIC, or too big: not sent at all.
    final heic = Uint8List.fromList(utf8.encode('....ftypheic'));
    await expectLater(
      repository(server.client).postPhoto(heic),
      throwsA(
        isA<ApiException>().having(
          (e) => e.message,
          'message',
          contains('JPEG, PNG, GIF or WebP'),
        ),
      ),
    );
    await expectLater(
      repository(
        server.client,
      ).postPhoto(Uint8List(StatusRepository.maxPhotoBytes + 1)),
      throwsA(isA<ApiException>()),
    );
    expect(server.posted, hasLength(1));
  });

  test('says so when there are already 30', () async {
    final client = MockClient(
      (_) async =>
          http.Response(jsonEncode({'success': false, 'error': 'limit'}), 409),
    );
    await expectLater(
      repository(client).postText('One more'),
      throwsA(
        isA<ApiException>().having(
          (e) => e.message,
          'message',
          startsWith('You can have up to 30 statuses'),
        ),
      ),
    );
  });

  test('downloads a photo with the session token', () async {
    final server = FakeStatusServer();
    final bytes = await repository(server.client).photo('s1');
    expect(bytes, server.photo);
    expect(server.requests, ['GET /statuses/s1/image']);
    expect(server.photoHeaders.single['Authorization'], 'Bearer session');
  });

  test('reads who has seen a status, flat or nested', () async {
    final client = MockClient(
      (_) async => http.Response(
        jsonEncode({
          'success': true,
          'viewers': [
            {
              'userId': '+94770000001',
              'name': 'Ann',
              'viewedAt': '2026-12-09T04:00:00Z',
            },
            {
              'user': {'userId': '+94770000002', 'name': 'Ben'},
            },
          ],
          'count': 2,
        }),
        200,
      ),
    );
    final seen = await repository(client).viewers('s1');
    expect(seen.count, 2);
    expect([for (final v in seen.viewers) v.user.name], ['Ann', 'Ben']);
    expect(seen.viewers.first.viewedAt, DateTime.utc(2026, 12, 9, 4).toLocal());
    expect(seen.viewers.last.viewedAt, isNull);
  });

  test('status times read as on WhatsApp', () {
    final now = DateTime(2026, 12, 9, 15, 30);
    expect(formatStatusTime(now, now: now), 'Just now');
    expect(
      formatStatusTime(now.subtract(const Duration(minutes: 1)), now: now),
      '1 minute ago',
    );
    expect(
      formatStatusTime(now.subtract(const Duration(minutes: 59)), now: now),
      '59 minutes ago',
    );
    expect(
      formatStatusTime(DateTime(2026, 12, 9, 9, 5), now: now),
      'Today, 9:05 AM',
    );
    expect(
      formatStatusTime(DateTime(2026, 12, 8, 21, 41), now: now),
      'Yesterday, 9:41 PM',
    );
  });
}
