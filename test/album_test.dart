import 'dart:io';

import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/data/repositories/attachment_repository.dart';
import 'package:chat_app/features/conversation/widgets/album_bubble.dart';
import 'package:chat_app/features/conversation/widgets/message_bubble.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Hands back a path for each file without downloading anything.
class _Files extends AttachmentRepository {
  _Files() : super(ApiClient());

  @override
  Future<File?> existing(String messageId) async => null;

  @override
  Future<File> open(String messageId, MessageAttachment attachment) async =>
      File('/attachments/$messageId.jpg');
}

Message _photo(
  String id, {
  String? album = 'a1',
  String caption = '',
  MessageStatus status = MessageStatus.sent,
  AttachmentKind kind = AttachmentKind.image,
  ReplyTo? replyTo,
  List<Reaction> reactions = const [],
}) => Message(
  id: id,
  text: caption,
  time: DateTime(2026, 12, 9, 10),
  isMe: true,
  status: status,
  albumId: album,
  replyTo: replyTo,
  reactions: reactions,
  attachment: MessageAttachment(
    kind: kind,
    id: 'a-$id',
    url: '/uploads/$id',
    key: 'key',
    digest: 'digest',
    fileName: '$id.jpg',
    size: 1000,
  ),
);

List<List<String>> _ids(List<List<Message>> rows) => [
  for (final row in rows) [for (final m in row) m.id],
];

void main() {
  group('albums', () {
    test('two or more sent together are one row; one goes alone', () {
      final four = [for (var i = 1; i <= 4; i++) _photo('p$i')];
      expect(_ids(albumRows(four)), [
        ['p1', 'p2', 'p3', 'p4'],
      ]);
      expect(_ids(albumRows(four.take(2).toList())), [
        ['p1', 'p2'],
      ]);
      expect(_ids(albumRows([_photo('p1'), _photo('p2', album: 'a2')])), [
        ['p1'],
        ['p2'],
      ]);
    });

    test('photos of different albums, or none, stay apart', () {
      final rows = albumRows([
        for (var i = 1; i <= 4; i++) _photo('a$i'),
        for (var i = 1; i <= 4; i++) _photo('b$i', album: 'a2'),
        _photo('loose', album: null),
      ]);
      expect(_ids(rows), [
        ['a1', 'a2', 'a3', 'a4'],
        ['b1', 'b2', 'b3', 'b4'],
        ['loose'],
      ]);
    });

    test('a quote or a failed send shows on its own; captions stay in', () {
      final rows = albumRows([
        _photo('quoting', replyTo: const ReplyTo(messageId: 'm1')),
        for (var i = 1; i <= 3; i++) _photo('p$i'),
        _photo('captioned', caption: 'Look!'),
        _photo('failed', status: MessageStatus.failed),
      ]);
      expect(_ids(rows), [
        ['quoting'],
        ['p1', 'p2', 'p3', 'captioned'],
        ['failed'],
      ]);
    });

    test('videos go in albums too', () {
      final rows = albumRows([
        _photo('p1'),
        _photo('v1', kind: AttachmentKind.video),
        _photo('p2'),
        _photo('v2', kind: AttachmentKind.video),
      ]);
      expect(rows.single, hasLength(4));
    });

    test('ticks show how far the least of them got', () {
      expect(
        AlbumBubble.statusOf([
          _photo('p1', status: MessageStatus.read),
          _photo('p2', status: MessageStatus.sending),
          _photo('p3'),
        ]),
        MessageStatus.sending,
      );
      expect(
        AlbumBubble.statusOf([
          _photo('p1', status: MessageStatus.read),
          _photo('p2', status: MessageStatus.delivered),
        ]),
        MessageStatus.delivered,
      );
    });
  });

  testWidgets('an album shows four, how many more, and opens each photo', (
    tester,
  ) async {
    final photos = [
      for (var i = 1; i <= 6; i++)
        _photo(
          'p$i',
          reactions: i == 2 ? const [Reaction('u1', '❤️')] : const [],
        ),
    ];
    final opened = <String>[];
    final pressed = <String>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [attachmentRepositoryProvider.overrideWithValue(_Files())],
        child: MaterialApp(
          home: Scaffold(
            body: AlbumBubble(
              messages: photos,
              onOpenPhoto: (m) => opened.add(m.id),
              onLongPress: (m, _) => pressed.add(m.id),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    for (final id in ['p1', 'p2', 'p3', 'p4']) {
      expect(find.byKey(ValueKey('album-$id')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('album-p5')), findsNothing);
    expect(find.text('+3'), findsOneWidget);
    expect(find.text('❤️'), findsOneWidget);
    expect(find.text('10:00 AM'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('album-p3')));
    expect(opened, ['p3']);
    await tester.longPress(find.byKey(const ValueKey('album-p2')));
    expect(pressed, ['p2']);
  });

  testWidgets('photos still being sent show a spinner', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [attachmentRepositoryProvider.overrideWithValue(_Files())],
        child: MaterialApp(
          home: Scaffold(
            body: AlbumBubble(
              messages: [
                for (var i = 1; i <= 4; i++)
                  _photo(
                    'p$i',
                    status: i == 4 ? MessageStatus.sending : MessageStatus.sent,
                  ),
              ],
              onOpenPhoto: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('album-p4')),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.schedule_rounded), findsOneWidget);
  });

  testWidgets('two photos go side by side, with the caption underneath', (
    tester,
  ) async {
    await _pumpAlbum(tester, [_photo('p1'), _photo('p2', caption: 'Test')]);
    final left = tester.getRect(find.byKey(const ValueKey('album-p1')));
    final right = tester.getRect(find.byKey(const ValueKey('album-p2')));
    expect(left.top, right.top);
    expect(left.right, lessThan(right.left));
    expect(find.text('Test'), findsOneWidget);
    expect(tester.getRect(find.text('Test')).top, greaterThan(left.bottom));
    expect(find.text('10:00 AM'), findsOneWidget);
  });

  testWidgets('three photos: one wide, two below', (tester) async {
    await _pumpAlbum(tester, [_photo('p1'), _photo('p2'), _photo('p3')]);
    final wide = tester.getRect(find.byKey(const ValueKey('album-p1')));
    final below = tester.getRect(find.byKey(const ValueKey('album-p2')));
    expect(wide.width, greaterThan(below.width * 1.9));
    expect(below.top, greaterThan(wide.bottom));
    expect(find.textContaining('+'), findsNothing);
  });

  testWidgets('the forward button sits beside the album, on the empty side', (
    tester,
  ) async {
    var forwarded = 0;
    await _pumpAlbum(tester, [
      _photo('p1'),
      _photo('p2'),
    ], onForward: () => forwarded++);
    final button = tester.getRect(find.byTooltip('Forward'));
    final album = tester.getRect(find.byKey(const ValueKey('album-p1')));
    // The user's own: on the left.
    expect(button.right, lessThan(album.left));
    await tester.tap(find.byTooltip('Forward'));
    expect(forwarded, 1);
  });

  testWidgets("someone else's photo has it on the right", (tester) async {
    final photo = Message(
      id: 'p1',
      text: '',
      time: DateTime(2026, 12, 9, 10),
      isMe: false,
      attachment: _photo('p1').attachment,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [attachmentRepositoryProvider.overrideWithValue(_Files())],
        child: MaterialApp(
          home: Scaffold(
            body: MessageBubble(message: photo, onForward: () {}),
          ),
        ),
      ),
    );
    await tester.pump();
    final button = tester.getRect(find.byTooltip('Forward'));
    final bubble = tester.getRect(find.byKey(const ValueKey('file-p1')));
    expect(button.left, greaterThan(bubble.right));
  });
}

Future<void> _pumpAlbum(
  WidgetTester tester,
  List<Message> photos, {
  VoidCallback? onForward,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [attachmentRepositoryProvider.overrideWithValue(_Files())],
      child: MaterialApp(
        home: Scaffold(
          body: AlbumBubble(
            messages: photos,
            onOpenPhoto: (_) {},
            onForward: onForward,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}
