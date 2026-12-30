import 'dart:typed_data';

import 'package:chat_app/features/conversation/view/photo_editor_screen.dart';
import 'package:image/image.dart' as img;

import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/features/conversation/view/media_preview_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

PickedAttachment _photo(String name) => PickedAttachment(
  name: name,
  kind: AttachmentKind.image,
  size: 3,
  bytes: Uint8List.fromList([1, 2, 3]),
);

/// Opens the preview from a page, and keeps what it pops with.
class _Opened {
  List<MediaToSend>? sent;
  bool closed = false;
}

Future<_Opened> _open(
  WidgetTester tester,
  List<PickedAttachment> items, {
  Future<List<PickedAttachment>> Function(int room)? addMore,
  int maxItems = 30,
  bool canViewOnce = false,
}) async {
  final opened = _Opened();
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            opened.sent = await Navigator.of(context).push<List<MediaToSend>>(
              MaterialPageRoute(
                builder: (_) => MediaPreviewScreen(
                  items: items,
                  addMore: addMore,
                  maxItems: maxItems,
                  canViewOnce: canViewOnce,
                ),
              ),
            );
            opened.closed = true;
          },
          child: const Text('Open'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  return opened;
}

Finder _thumb(int i) => find.byKey(ValueKey('strip-$i'));

void main() {
  testWidgets('one photo can be sent view once; several, or a status, '
      "can't", (tester) async {
    final toggle = find.byKey(const ValueKey('view-once-toggle'));
    var opened = await _open(tester, [_photo('a.jpg')], canViewOnce: true);
    expect(toggle, findsOneWidget);
    expect(find.byTooltip('View once'), findsOneWidget);
    await tester.tap(toggle);
    await tester.pump();
    expect(find.byTooltip('View once: on'), findsOneWidget);
    expect(find.textContaining('it can be opened once'), findsOneWidget);
    await tester.tap(toggle);
    await tester.pump();
    expect(find.textContaining('it can be opened once'), findsNothing);
    await tester.tap(toggle);
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    expect(opened.sent!.single.viewOnce, isTrue);

    // Off by default.
    opened = await _open(tester, [_photo('a.jpg')], canViewOnce: true);
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    expect(opened.sent!.single.viewOnce, isFalse);

    // Switched on, then more added: an album never goes view once.
    opened = await _open(
      tester,
      [_photo('a.jpg')],
      canViewOnce: true,
      addMore: (_) async => [_photo('b.jpg')],
    );
    await tester.tap(toggle);
    await tester.pump();
    await tester.tap(find.byTooltip('Add more'));
    await tester.pumpAndSettle();
    expect(toggle, findsNothing);
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    expect([for (final s in opened.sent!) s.viewOnce], [false, false]);

    // Not offered where it isn't asked for, e.g. statuses.
    opened = await _open(tester, [_photo('a.jpg')]);
    expect(toggle, findsNothing);
  });

  testWidgets('photos picked together each get a caption, and go in order', (
    tester,
  ) async {
    final opened = await _open(tester, [
      _photo('a.jpg'),
      _photo('b.jpg'),
      _photo('c.jpg'),
    ]);
    expect(find.text('1 of 3'), findsOneWidget);
    expect(_thumb(2), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'first');
    await tester.tap(_thumb(2));
    await tester.pumpAndSettle();
    expect(find.text('3 of 3'), findsOneWidget);
    expect(find.text('first'), findsNothing);
    await tester.enterText(find.byType(TextField), 'third');

    // Back to the first: its caption is still there.
    await tester.tap(_thumb(0));
    await tester.pumpAndSettle();
    expect(find.text('first'), findsOneWidget);

    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    expect(opened.sent, isNotNull);
    expect(
      [for (final s in opened.sent!) s.media.name],
      ['a.jpg', 'b.jpg', 'c.jpg'],
    );
    expect([for (final s in opened.sent!) s.caption], ['first', '', 'third']);
  });

  testWidgets('swiping shows the next one', (tester) async {
    await _open(tester, [_photo('a.jpg'), _photo('b.jpg')]);
    await tester.fling(find.byType(PageView), const Offset(-600, 0), 2000);
    await tester.pumpAndSettle();
    expect(find.text('2 of 2'), findsOneWidget);
  });

  testWidgets('taking one out shows the next; taking the last out goes back', (
    tester,
  ) async {
    final opened = await _open(tester, [
      _photo('a.jpg'),
      _photo('b.jpg'),
      _photo('c.jpg'),
    ]);
    await tester.enterText(find.byType(TextField), 'for a');
    await tester.tap(_thumb(1));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'for b');

    await tester.tap(find.byTooltip('Remove'));
    await tester.pumpAndSettle();
    expect(find.text('2 of 2'), findsOneWidget);
    expect(find.text('for b'), findsNothing);

    // The last one out: the one before it shows, with its caption.
    await tester.tap(find.byTooltip('Remove'));
    await tester.pumpAndSettle();
    expect(find.text('2 of 2'), findsNothing);
    expect(_thumb(0), findsNothing);
    expect(find.text('for a'), findsOneWidget);

    await tester.tap(find.byTooltip('Remove'));
    await tester.pumpAndSettle();
    expect(find.byType(MediaPreviewScreen), findsNothing);
    expect(opened.closed, isTrue);
    expect(opened.sent, isNull);
  });

  testWidgets('more can be added, up to the most sent at once', (tester) async {
    final asked = <int>[];
    final opened = await _open(
      tester,
      [_photo('a.jpg')],
      maxItems: 3,
      addMore: (room) async {
        asked.add(room);
        return [_photo('b.jpg'), _photo('c.jpg'), _photo('d.jpg')];
      },
    );
    expect(find.text('Photo'), findsOneWidget);

    await tester.tap(find.byTooltip('Add more'));
    await tester.pumpAndSettle();
    expect(asked, [2]);
    // Only as many as there's room for; the first one added shows.
    expect(find.text('2 of 3'), findsOneWidget);
    expect(_thumb(3), findsNothing);
    final add = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.add_photo_alternate_outlined),
    );
    expect(add.onPressed, isNull);

    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    expect(
      [for (final s in opened.sent!) s.media.name],
      ['a.jpg', 'b.jpg', 'c.jpg'],
    );
  });

  testWidgets('adding more that fails says why', (tester) async {
    await _open(
      tester,
      [_photo('a.jpg')],
      addMore: (_) async =>
          throw const ApiException('Files can be up to 25 MB.'),
    );
    await tester.tap(find.byTooltip('Add more'));
    await tester.pumpAndSettle();
    expect(find.text('Files can be up to 25 MB.'), findsOneWidget);
    expect(find.text('Photo'), findsOneWidget);
  });

  group('photos are edited first, as on WhatsApp', () {
    /// A real 40 × 20 PNG, which the editor can open.
    PickedAttachment real(String name) {
      final image = img.Image(width: 40, height: 20);
      img.fill(image, color: img.ColorRgb8(255, 0, 0));
      final bytes = Uint8List.fromList(img.encodePng(image));
      return PickedAttachment(
        name: name,
        kind: AttachmentKind.image,
        size: bytes.length,
        bytes: bytes,
        width: 40,
        height: 20,
      );
    }

    Future<void> until(WidgetTester tester, Finder what) async {
      for (var i = 0; i < 150 && what.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(what, findsWidgets);
      await tester.pumpAndSettle();
    }

    Future<void> editorDone(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('photo-done')));
      await until(tester, find.byType(MediaPreviewScreen));
      for (var i = 0; i < 50; i++) {
        if (find.byType(PhotoEditorScreen).evaluate().isEmpty) break;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.byType(PhotoEditorScreen), findsNothing);
    }

    testWidgets('an edited photo is sent as edited; edited again, it opens '
        'as it was left, and undone, it is the photo as it came', (
      tester,
    ) async {
      final photo = real('beach.png');
      final opened = await _open(tester, [photo, real('two.png')]);
      for (final tool in ['crop', 'sticker', 'text', 'draw', 'filter']) {
        expect(find.byKey(ValueKey('edit-$tool')), findsOneWidget);
      }
      await tester.tap(find.byKey(const ValueKey('edit-crop')));
      await until(tester, find.byKey(const ValueKey('photo-rotate')));
      await tester.tap(find.byKey(const ValueKey('photo-rotate')));
      await tester.pumpAndSettle();
      await editorDone(tester);

      // Edited again: from the photo as it came, turned once.
      await tester.tap(find.byKey(const ValueKey('edit-filter')));
      await until(tester, find.byKey(const ValueKey('filter-mono')));
      await tester.tap(find.byKey(const ValueKey('filter-mono')));
      await tester.pumpAndSettle();
      await editorDone(tester);

      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
      final sent = opened.sent!;
      final edited = sent.first.media;
      expect(edited.name, 'beach.jpg');
      expect((edited.width, edited.height), (20, 40));
      expect(img.decodeJpg(edited.bytes!)!.width, 20);
      // The other one as it came.
      expect(sent.last.media.name, 'two.png');

      // Undone: as it came.
      final again = await _open(tester, [photo]);
      await tester.tap(find.byKey(const ValueKey('edit-crop')));
      await until(tester, find.byKey(const ValueKey('photo-rotate')));
      await tester.tap(find.byKey(const ValueKey('photo-rotate')));
      await tester.pumpAndSettle();
      await editorDone(tester);
      await tester.tap(find.byKey(const ValueKey('edit-crop')));
      await until(tester, find.byKey(const ValueKey('photo-reset')));
      await tester.tap(find.byKey(const ValueKey('photo-reset')));
      await tester.pumpAndSettle();
      await editorDone(tester);
      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
      expect(again.sent!.single.media, same(photo));
    });

    testWidgets('videos and GIFs are not edited, nor any photo where it '
        "isn't offered", (tester) async {
      final gif = PickedAttachment(
        name: 'moving.gif',
        kind: AttachmentKind.image,
        size: 6,
        bytes: Uint8List.fromList('GIF89a'.codeUnits),
      );
      const video = PickedAttachment(
        name: 'clip.mp4',
        kind: AttachmentKind.video,
        size: 10,
        path: '/videos/clip.mp4',
      );
      await _open(tester, [gif, video]);
      expect(find.byKey(const ValueKey('edit-crop')), findsNothing);
      expect(find.byKey(const ValueKey('edit-filter')), findsNothing);
      await tester.tap(_thumb(1));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edit-draw')), findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          home: MediaPreviewScreen(items: [real('a.png')], canEdit: false),
        ),
      );
      expect(find.byKey(const ValueKey('edit-crop')), findsNothing);
    });
  });
}
