import 'dart:io';

import 'package:chat_app/core/media/gallery_saver.dart';
import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/data/repositories/attachment_repository.dart';
import 'package:chat_app/features/conversation/view/photo_gallery_screen.dart';
import 'package:chat_app/features/conversation/widgets/attachment_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Hands back a path for each file without downloading anything.
class _Files extends AttachmentRepository {
  _Files() : super(ApiClient());

  final opened = <String>[];

  @override
  Future<File?> existing(String messageId) async => null;

  @override
  Future<File> open(String messageId, MessageAttachment attachment) async {
    opened.add(messageId);
    return File('/attachments/$messageId.jpg');
  }
}

/// Keeps what it was asked to save, or fails with [problem].
class _Saver extends GallerySaver {
  final saved = <String>[];
  String? problem;

  @override
  Future<void> save(File file, {required bool video}) async {
    final problem = this.problem;
    if (problem != null) throw GallerySaveException(problem);
    saved.add(file.path);
  }
}

MessageAttachment _file(AttachmentKind kind, String id) => MessageAttachment(
  kind: kind,
  id: 'a-$id',
  url: '/uploads/$id',
  key: 'key',
  digest: 'digest',
  fileName: '$id.jpg',
  mime: kind == AttachmentKind.image ? 'image/jpeg' : 'video/mp4',
  size: 1000,
  width: 800,
  height: 600,
);

Message _photo(
  String id, {
  required int hour,
  String caption = '',
  bool isMe = false,
}) => Message(
  id: id,
  text: caption,
  time: DateTime.now().copyWith(hour: hour, minute: 0),
  isMe: isMe,
  senderName: isMe ? null : 'Kasun Silva',
  attachment: _file(AttachmentKind.image, id),
);

void main() {
  final sunset = _photo('p1', hour: 9, caption: 'Sunset at Galle');
  final mine = _photo('p2', hour: 10, isMe: true);

  test("the gallery holds the chat's photos that can be shown", () {
    final messages = [
      sunset,
      Message(id: 't1', text: 'Nice!', time: DateTime.now(), isMe: true),
      mine,
      Message(
        id: 'v1',
        text: '',
        time: DateTime.now(),
        isMe: false,
        attachment: _file(AttachmentKind.video, 'v1'),
      ),
      _photo(
        'p3',
        hour: 11,
      ).copyWith(text: Message.deletedText, kind: MessageKind.deleted),
    ];
    expect(PhotoGalleryScreen.photosIn(messages), [sunset, mine]);
  });

  Future<_Files> pumpGallery(
    WidgetTester tester, {
    int initial = 1,
    _Saver? saver,
  }) async {
    final files = _Files();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          attachmentRepositoryProvider.overrideWithValue(files),
          gallerySaverProvider.overrideWithValue(saver ?? _Saver()),
        ],
        child: MaterialApp(
          home: PhotoGalleryScreen(
            photos: [sunset, mine],
            initial: initial,
            senderOf: (m) => m.isMe ? 'You' : m.senderName!,
          ),
        ),
      ),
    );
    await tester.pump();
    return files;
  }

  testWidgets('the photo on screen saves to the phone\'s gallery', (
    tester,
  ) async {
    final saver = _Saver();
    await pumpGallery(tester, saver: saver);
    await tester.tap(find.byTooltip('Save to gallery'));
    await tester.pumpAndSettle();
    expect(saver.saved, ['/attachments/p2.jpg']);
    expect(find.text('Photo saved to the gallery'), findsOneWidget);

    saver.problem = 'Allow access to Photos in Settings to save it.';
    await tester.tap(find.byTooltip('Save to gallery'));
    await tester.pumpAndSettle();
    expect(
      find.text('Allow access to Photos in Settings to save it.'),
      findsOneWidget,
    );
    expect(saver.saved, hasLength(1));
  });

  testWidgets('it opens at the photo tapped; a swipe goes to the one '
      'before, with its caption', (tester) async {
    final files = await pumpGallery(tester);
    expect(find.text('You'), findsOneWidget);
    expect(find.text('Today, 10:00 AM'), findsOneWidget);
    expect(find.text('Sunset at Galle'), findsNothing);
    // Each photo is fetched when it's shown.
    expect(files.opened, ['p2']);

    await tester.fling(find.byType(PageView), const Offset(400, 0), 1500);
    await tester.pumpAndSettle();
    expect(find.text('Kasun Silva'), findsOneWidget);
    expect(find.text('Today, 9:00 AM'), findsOneWidget);
    expect(find.text('Sunset at Galle'), findsOneWidget);
    expect(files.opened, ['p2', 'p1']);
  });

  testWidgets('a tap hides who sent it; a double tap zooms in, and then a '
      'drag stays on the photo', (tester) async {
    await pumpGallery(tester, initial: 0);
    double opacity() => tester
        .widget<AnimatedOpacity>(
          find.ancestor(
            of: find.text('Kasun Silva'),
            matching: find.byType(AnimatedOpacity),
          ),
        )
        .opacity;
    ScrollPhysics? physics() =>
        tester.widget<PageView>(find.byType(PageView)).physics;

    final middle = tester.getCenter(find.byType(PageView));
    await tester.tapAt(middle);
    // A tap counts once no second one follows.
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    expect(opacity(), 0);
    await tester.tapAt(middle);
    // A tap counts once no second one follows.
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    expect(opacity(), 1);

    Future<void> doubleTap() async {
      await tester.tapAt(middle);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(middle);
      await tester.pumpAndSettle();
    }

    await doubleTap();
    expect(physics(), isA<NeverScrollableScrollPhysics>());
    await doubleTap();
    expect(physics(), isNull);
    // The bars stayed: a double tap isn't a tap.
    expect(opacity(), 1);
  });

  testWidgets("a photo in a chat opens the chat's photos", (tester) async {
    var opened = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [attachmentRepositoryProvider.overrideWithValue(_Files())],
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: AttachmentView(
                message: sunset,
                textColor: Colors.black,
                metaColor: Colors.grey,
                onOpenPhoto: () => opened++,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byType(Image));
    expect(opened, 1);
  });
}
