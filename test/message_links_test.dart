import 'dart:convert';

import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/features/conversation/widgets/formatted_text.dart';
import 'package:chat_app/features/conversation/widgets/message_bubble.dart';
import 'package:chat_app/features/links/page_previews.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;

void main() {
  group('MessageLink', () {
    test('goes in the payload and back', () {
      final link = MessageLink(
        url: 'https://ballys.lk/menu',
        title: 'Menu',
        description: 'Food',
        siteName: 'Ballys',
        thumbnail: base64Encode([1, 2, 3]),
        width: 400,
        height: 210,
      );
      final back = MessageLink.fromPayload(
        jsonDecode(jsonEncode(link.toPayload())),
      );
      expect(back!.toPayload(), link.toPayload());
      expect(back.image, [1, 2, 3]);
      expect(back.isWide, isTrue);
      final square = MessageLink(
        url: 'https://a.lk',
        title: 'A',
        thumbnail: base64Encode([1]),
        width: 300,
        height: 300,
      );
      expect(square.isWide, isFalse);
    });

    test('leaves out what makes no sense', () {
      expect(MessageLink.fromPayload(null), isNull);
      expect(
        MessageLink.fromPayload({'url': 'javascript:alert(1)', 'title': 'x'}),
        isNull,
      );
      // Nothing to show.
      expect(MessageLink.fromPayload({'url': 'https://a.lk'}), isNull);
      expect(
        MessageLink.fromPayload({'url': 'https://a.lk', 'title': '  '}),
        isNull,
      );
    });

    test('knows whether the text still has it', () {
      final link = MessageLink(url: 'https://ballys.lk/menu', title: 'Menu');
      expect(link.isIn('See https://ballys.lk/menu.'), isTrue);
      expect(link.isIn('See https://ballys.lk/'), isFalse);
    });
  });

  test('formatting markers inside a link stay part of it', () {
    const text = '_see_ https://a.lk/_x_/menu *now*';
    final (:shown, :styles) = formatForBubble(text);
    expect(shown, 'see https://a.lk/_x_/menu now');
    expect(styles, hasLength(2)); // "see" and "now", not the link
  });

  group('PagePreviews', () {
    test(
      "reads the page's tags and keeps a small JPEG of its picture",
      () async {
        final cover = img.encodePng(
          img.fill(
            img.Image(width: 1200, height: 630),
            color: img.ColorRgb8(200, 30, 30),
          ),
        );
        final asked = <String>[];
        final previews = PagePreviews(
          client: MockClient((request) async {
            asked.add('${request.url}');
            if (request.url.path == '/cover.png') {
              return http.Response.bytes(
                cover,
                200,
                headers: {'content-type': 'image/png'},
              );
            }
            return http.Response(
              '<html><head>'
              '<meta property="og:title" content="Ballys menu">'
              '<meta property="og:description" content="Food &amp; drinks">'
              '<meta property="og:site_name" content="Ballys">'
              '<meta property="og:image" content="/cover.png">'
              '</head><body></body></html>',
              200,
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }),
        );
        final url = Uri.parse('https://ballys.lk/menu');
        final link = await previews.of(url);
        expect(link!.url, 'https://ballys.lk/menu');
        expect(link.title, 'Ballys menu');
        expect(link.description, 'Food & drinks');
        expect(link.siteName, 'Ballys');
        expect((link.width, link.height), (400, 210));
        expect(link.image!.sublist(0, 2), [0xFF, 0xD8]); // a JPEG
        expect(link.isWide, isTrue);
        expect(asked, [
          'https://ballys.lk/menu',
          'https://ballys.lk/cover.png',
        ]);

        // Once each.
        expect(await previews.of(url), same(link));
        expect(asked, hasLength(2));
      },
    );

    test('nothing for a missing page, or one with nothing to show', () async {
      final previews = PagePreviews(
        client: MockClient(
          (request) async => request.url.path == '/empty'
              ? http.Response(
                  '<html><head></head></html>',
                  200,
                  headers: {'content-type': 'text/html'},
                )
              : http.Response('gone', 404),
        ),
      );
      expect(await previews.of(Uri.parse('https://a.lk/gone')), isNull);
      expect(await previews.of(Uri.parse('https://a.lk/empty')), isNull);
      expect(await previews.of(Uri.parse('mailto:a@a.lk')), isNull);
    });

    test("a logo's clear parts turn white, not black", () {
      final logo = img.Image(width: 40, height: 40, numChannels: 4);
      final small = shrinkThumbnail(img.encodePng(logo))!;
      expect((small.width, small.height), (40, 40));
      final pixel = img.decodeJpg(small.jpeg)!.getPixel(20, 20);
      expect(pixel.r, greaterThan(240));
    });
  });

  testWidgets("a message's link opens when tapped, under its preview, as on "
      'WhatsApp', (tester) async {
    final opened = <Uri>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MessageBubble(
            message: Message(
              id: 'm1',
              text: 'Menu: https://ballys.lk/menu_2026 today',
              time: DateTime(2026, 12, 14, 9),
              isMe: false,
              link: MessageLink(
                url: 'https://ballys.lk/menu_2026',
                title: 'Ballys menu',
                description: 'Food & drinks',
              ),
            ),
            onOpenLink: opened.add,
          ),
        ),
      ),
    );
    expect(find.text('Ballys menu'), findsOneWidget);
    expect(find.text('Food & drinks'), findsOneWidget);
    expect(find.text('ballys.lk'), findsOneWidget); // the preview's site

    // The "_" in the link is part of it, not formatting.
    await tester.tapOnText(find.textRange.ofSubstring('ballys.lk/menu_2026'));
    expect(opened, [Uri.parse('https://ballys.lk/menu_2026')]);

    await tester.tap(find.byKey(const ValueKey('link-card')));
    expect(opened, hasLength(2));
  });
}
