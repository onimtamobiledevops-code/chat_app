import 'dart:convert';
import 'dart:typed_data';

import 'package:chat_app/core/theme/app_theme.dart';
import 'package:chat_app/core/utils/data_image.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/features/conversation/widgets/message_bubble.dart';
import 'package:chat_app/features/status/providers/statuses_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  Uint8List jpeg(int width, int height) =>
      img.encodeJpg(img.Image(width: width, height: height));

  Map<String, dynamic> decoded(Map<String, dynamic> payload) =>
      jsonDecode(jsonEncode(payload)) as Map<String, dynamic>;

  group('in the payload', () {
    test("goes as the guide's `statusReply`, and back", () {
      final photo = StatusReply(
        statusId: 's1',
        ownerId: '+94770000001',
        isPhoto: true,
        text: 'Beach day',
        thumbnail: jpeg(120, 90),
      );
      final json = decoded(photo.toJson());
      expect(json, {
        'statusId': 's1',
        'ownerId': '+94770000001',
        'type': 'image',
        'text': 'Beach day',
        'thumbnail': startsWith('data:image/jpeg;base64,/9j/'),
      });
      final back = StatusReply.fromPayload({
        'text': 'Lovely!',
        'statusReply': json,
      })!;
      expect(back.toJson(), photo.toJson());
      expect(back.preview, '📷 Beach day');

      // No picture with words, and no words with a plain picture.
      expect(
        StatusReply(statusId: 's2', ownerId: 'a', text: 'Hello').toJson(),
        {'statusId': 's2', 'ownerId': 'a', 'type': 'text', 'text': 'Hello'},
      );
      expect(
        StatusReply(statusId: 's3', ownerId: 'a', isPhoto: true).toJson(),
        {'statusId': 's3', 'ownerId': 'a', 'type': 'image'},
      );
    });

    test('reads as the status showed, without the markers', () {
      String preview(String text, {bool isPhoto = false}) => StatusReply(
        statusId: 's',
        ownerId: 'a',
        isPhoto: isPhoto,
        text: text,
      ).preview;
      expect(preview('*Big* `news`'), 'Big news');
      expect(preview('_Beach_', isPhoto: true), '📷 Beach');
    });

    test('has at most 200 characters, and no half emoji', () {
      String cut(String text) =>
          StatusReply(statusId: 's', ownerId: 'a', text: text).text;
      expect(cut('a' * 200), hasLength(200));
      expect(cut('a' * 700), hasLength(200));
      expect(cut('${'a' * 199}😊 and more'), 'a' * 199);
      expect(cut('${'a' * 198}😊 and more'), '${'a' * 198}😊');
    });

    test('shows only a small picture that came inside the message', () {
      Uint8List? picture(Object? thumbnail, {String type = 'image'}) =>
          StatusReply.fromPayload({
            'statusReply': {
              'ownerId': 'a',
              'type': type,
              'thumbnail': thumbnail,
            },
          })!.thumbnail;
      final small = jpeg(120, 90);
      expect(picture(jpegDataUri(small)), small);
      expect(picture(jpegDataUri(small), type: 'text'), isNull);
      for (final bad in [
        null,
        7,
        '',
        'https://tracker.example/pixel.jpg',
        '//tracker.example/pixel.jpg',
        'data:text/html;base64,PGI+',
        'data:image/jpeg;base64,***',
        // Not a picture after all, too long, and too many pixels.
        'data:image/png;base64,AQID',
        '${jpegDataUri(small)}${'A' * StatusReply.maxThumbnail}',
        jpegDataUri(jpeg(1200, 20)),
      ]) {
        final text = '$bad';
        expect(
          picture(bad),
          isNull,
          reason: text.length > 60 ? text.substring(0, 60) : text,
        );
      }
    });

    test('is nothing without whose status it was', () {
      StatusReply? read(Object? json) =>
          StatusReply.fromPayload({'text': 'Hi', 'statusReply': json});
      expect(StatusReply.fromPayload(null), isNull);
      for (final json in [
        null,
        'x',
        <String, Object?>{},
        const {'ownerId': 4},
      ]) {
        expect(read(json), isNull);
      }
      expect(read({'ownerId': 'a'})!.preview, '');
    });
  });

  group("a photo's thumbnail", () {
    test('is at most 120 px, the right way up, and says nothing else', () {
      final photo = img.Image(width: 1600, height: 1200)
        ..exif.imageIfd.orientation = 6
        ..exif.gpsIfd['GPSLatitudeRef'] = img.IfdValueAscii('N');
      final small = statusThumbnail(img.encodeJpg(photo))!;
      expect(pictureSize(small), (width: 90, height: 120));
      expect(img.decodeJpg(small)!.exif.isEmpty, isTrue);
      expect(jpegDataUri(small).length, lessThan(StatusReply.maxThumbnail));
      // Already small: as it is.
      expect(pictureSize(statusThumbnail(jpeg(40, 30))!), (
        width: 40,
        height: 30,
      ));
    });

    test('is nothing for what is not a picture', () {
      expect(statusThumbnail(Uint8List.fromList([1, 2, 3])), isNull);
      expect(statusThumbnail(Uint8List(0)), isNull);
    });
  });

  group('in the chat', () {
    Future<void> show(
      WidgetTester tester,
      StatusReply status, {
      bool isMe = true,
      MessageKind kind = MessageKind.text,
      String text = 'Lovely!',
    }) => tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: MessageBubble(
            message: Message(
              id: 'm1',
              text: text,
              time: DateTime(2026, 12, 16, 9, 41),
              isMe: isMe,
              kind: kind,
              statusReply: status,
            ),
            myId: 'me',
            nameOf: (id) => switch (id) {
              'me' => 'You',
              'kasun' => 'Kasun Silva',
              _ => '',
            },
          ),
        ),
      ),
    );

    final quote = find.byKey(const ValueKey('status-quote'));

    testWidgets('shows whose status it answers, above the words', (
      tester,
    ) async {
      await show(
        tester,
        StatusReply(statusId: 's1', ownerId: 'kasun', text: 'Morning run'),
      );
      expect(find.text('Kasun Silva · Status'), findsOneWidget);
      expect(find.text('Morning run'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      expect(
        tester.getBottomLeft(quote).dy,
        lessThanOrEqualTo(tester.getTopLeft(find.text('Lovely!')).dy),
      );

      await show(
        tester,
        isMe: false,
        StatusReply(statusId: 's1', ownerId: 'me', text: 'Morning run'),
      );
      expect(find.text('Your status'), findsOneWidget);

      await show(tester, StatusReply(statusId: 's1', ownerId: 'someone'));
      expect(find.text('Status'), findsNWidgets(2));
    });

    testWidgets('shows a photo status small, whatever its shape', (
      tester,
    ) async {
      for (final (width, height) in [(120, 20), (20, 120), (120, 120)]) {
        await show(
          tester,
          StatusReply(
            statusId: 's1',
            ownerId: 'kasun',
            isPhoto: true,
            thumbnail: jpeg(width, height),
          ),
        );
        expect(find.text('📷 Photo'), findsOneWidget);
        expect(tester.getSize(find.byType(Image)).width, 54);
        expect(tester.getSize(find.byType(Image)).height, lessThan(70));
        expect(tester.takeException(), isNull);
      }
      // A long caption and reply.
      await show(
        tester,
        text: 'So good ' * 30,
        StatusReply(
          statusId: 's1',
          ownerId: 'kasun',
          isPhoto: true,
          text: 'Beach day ' * 20,
          thumbnail: jpeg(90, 120),
        ),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('a deleted reply says nothing of the status', (tester) async {
      await show(
        tester,
        kind: MessageKind.deleted,
        text: Message.deletedText,
        StatusReply(statusId: 's1', ownerId: 'kasun', text: 'Morning run'),
      );
      expect(quote, findsNothing);
      expect(find.text('Morning run'), findsNothing);
    });
  });
}
