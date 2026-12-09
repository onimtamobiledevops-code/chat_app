import 'dart:io';

import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/data/repositories/attachment_repository.dart';
import 'package:chat_app/features/conversation/widgets/message_bubble.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// No file is on this device, and none is downloaded.
class _Files extends AttachmentRepository {
  _Files() : super(ApiClient());

  @override
  Future<File?> existing(String messageId) async => null;
}

/// A 1×1 PNG.
const _picture =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAC'
    'hwGA60e6kgAAAABJRU5ErkJggg==';

Message _document(
  String fileName, {
  int? size,
  String? thumbnail,
  int? pages,
  String? mime,
}) => Message(
  id: 'd1',
  text: '',
  time: DateTime(2026, 12, 9, 11, 44),
  isMe: true,
  status: MessageStatus.sent,
  attachment: MessageAttachment(
    kind: AttachmentKind.file,
    fileName: fileName,
    mime: mime,
    size: size,
    thumbnail: thumbnail,
    pages: pages,
    url: 'https://files/d1',
    key: 'key',
    digest: 'digest',
  ),
);

Future<void> _pump(WidgetTester tester, Message message) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [attachmentRepositoryProvider.overrideWithValue(_Files())],
      child: MaterialApp(
        home: Scaffold(
          body: MessageBubble(message: message, onForward: () {}),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('a PDF shows its first page, then its name and details', (
    tester,
  ) async {
    await _pump(
      tester,
      _document(
        'Sinhala (1).pdf',
        size: 556000,
        thumbnail: _picture,
        pages: 1,
        mime: 'application/pdf',
      ),
    );
    expect(find.byKey(const ValueKey('document-picture')), findsOneWidget);
    expect(find.text('Sinhala (1).pdf'), findsOneWidget);
    expect(find.text('1 page • 543 KB • PDF'), findsOneWidget);
    expect(find.byIcon(Icons.picture_as_pdf_rounded), findsNothing);
    // The picture is above the name.
    expect(
      tester.getRect(find.byKey(const ValueKey('document-picture'))).bottom,
      lessThanOrEqualTo(tester.getTopLeft(find.text('Sinhala (1).pdf')).dy),
    );
  });

  testWidgets('the time sits under the card, on its right', (tester) async {
    await _pump(
      tester,
      _document('Sinhala (1).pdf', size: 556000, thumbnail: _picture, pages: 3),
    );
    expect(find.text('3 pages • 543 KB • PDF'), findsOneWidget);
    final card = tester.getRect(find.byType(InkWell).first);
    final time = tester.getRect(find.text('11:44 AM'));
    expect(time.top, greaterThanOrEqualTo(card.bottom));
    expect(time.right, greaterThan(card.center.dx));
  });

  testWidgets('a PDF from an app that sent no picture has an icon', (
    tester,
  ) async {
    await _pump(tester, _document('notes.PDF', size: 2 * 1024 * 1024));
    expect(find.byKey(const ValueKey('document-picture')), findsNothing);
    expect(find.byIcon(Icons.picture_as_pdf_rounded), findsOneWidget);
    expect(find.text('2.0 MB • PDF'), findsOneWidget);
  });

  testWidgets('other documents show their type', (tester) async {
    await _pump(tester, _document('report.docx', size: 12345));
    expect(find.byIcon(Icons.insert_drive_file_rounded), findsOneWidget);
    expect(find.text('12 KB • DOCX'), findsOneWidget);
  });

  test('the payload carries the picture and the page count', () {
    const sent = MessageAttachment(
      kind: AttachmentKind.file,
      fileName: 'a.pdf',
      thumbnail: _picture,
      pages: 12,
    );
    final read = MessageAttachment.fromPayload(sent.toPayload());
    expect(read.pages, 12);
    expect(read.thumbnail, _picture);
    expect(read.copyWith(id: 'x').pages, 12);
  });
}
