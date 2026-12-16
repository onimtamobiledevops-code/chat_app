import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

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
  Uint8List jpeg(int width, int height) =>
      img.encodeJpg(img.Image(width: width, height: height));

  group('MessageLink', () {
    Map<String, dynamic> decoded(Map<String, dynamic> payload) =>
        jsonDecode(jsonEncode(payload)) as Map<String, dynamic>;

    test("goes in the payload as the guide's `preview`, and back", () {
      final link = MessageLink(
        url: 'https://ballys.lk/menu',
        title: 'Menu',
        description: 'Food',
        siteName: 'Ballys',
        image: jpeg(320, 168),
      );
      final payload = decoded(
        MessageLink.inPayload({'text': 'See https://ballys.lk/menu'}, link),
      );
      expect(payload, {
        'text': 'See https://ballys.lk/menu',
        'preview': {
          'url': 'https://ballys.lk/menu',
          'title': 'Menu',
          'description': 'Food',
          'siteName': 'Ballys',
          'thumbnail': startsWith('data:image/jpeg;base64,/9j/'),
        },
      });
      final back = MessageLink.fromPayload(payload)!;
      expect(back.toJson(), link.toJson());
      expect(back.image, link.image);
      expect(back.isWide, isTrue);
      expect(
        MessageLink(url: 'https://a.lk', image: jpeg(300, 300)).isWide,
        isFalse,
      );
    });

    test('goes where the text says, not where the preview claims', () {
      final link = MessageLink.fromPayload({
        'text': 'Win: https://evil.example/x and https://ballys.lk',
        'preview': {'url': 'https://ballys.lk', 'title': 'Ballys'},
      });
      expect(link!.uri, Uri.parse('https://evil.example/x'));
      // No link to open at all.
      expect(
        MessageLink.fromPayload({
          'text': 'Hello',
          'preview': {'url': 'https://ballys.lk', 'title': 'Ballys'},
        }),
        isNull,
      );
    });

    test('never shows a picture from an address', () {
      for (final thumbnail in [
        'https://tracker.example/pixel.jpg',
        '//tracker.example/pixel.jpg',
        'data:text/html;base64,PGI+',
        'data:image/jpeg;base64,***',
        42,
      ]) {
        final link = MessageLink.fromPayload({
          'text': 'https://a.lk',
          'preview': {'title': 'A', 'thumbnail': thumbnail},
        });
        expect(link!.image, isNull, reason: '$thumbnail');
      }
    });

    test('still reads what older versions of the app sent', () {
      final old = {
        'text': 'See https://ballys.lk/menu',
        'link': {
          'url': 'https://ballys.lk/menu',
          'title': 'Menu',
          'thumbnail': base64Encode(jpeg(400, 210)),
          'width': 400,
          'height': 210,
        },
      };
      final link = MessageLink.fromPayload(old)!;
      expect(link.title, 'Menu');
      expect(link.isWide, isTrue);
      // Forwarded or edited, it goes on as the guide's.
      final now = MessageLink.inPayload(old, link);
      expect(now.keys, ['text', 'preview']);
      expect(MessageLink.fromPayload(now)!.image, link.image);
      expect(MessageLink.inPayload(now, null).keys, ['text']);
    });

    test('leaves out what makes no sense', () {
      MessageLink? read(Object? preview) =>
          MessageLink.fromPayload({'text': 'https://a.lk', 'preview': preview});
      expect(MessageLink.fromPayload(null), isNull);
      expect(read(null), isNull);
      expect(read('https://a.lk'), isNull);
      // Nothing to show.
      expect(read({'url': 'https://a.lk'}), isNull);
      expect(read({'url': 'https://a.lk', 'title': '  '}), isNull);
    });

    test("knows whether it's still the text's first link", () {
      final link = MessageLink(url: 'https://ballys.lk/menu', title: 'Menu');
      expect(link.isFirstIn('See https://ballys.lk/menu.'), isTrue);
      expect(link.isFirstIn('See https://ballys.lk/'), isFalse);
      expect(link.isFirstIn('https://a.lk https://ballys.lk/menu'), isFalse);
      expect(link.isFirstIn('Closed'), isFalse);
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
        expect(link.imageSize, (width: 400, height: 210));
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
      final small = img.decodeJpg(shrinkThumbnail(img.encodePng(logo))!)!;
      expect((small.width, small.height), (40, 40));
      expect(small.getPixel(20, 20).r, greaterThan(240));
    });

    test("even a busy picture fits in 32 KB of text, as the server's do", () {
      final random = Random(1);
      final busy = img.Image(width: 900, height: 900);
      for (final pixel in busy) {
        pixel.setRgb(
          random.nextInt(256),
          random.nextInt(256),
          random.nextInt(256),
        );
      }
      final small = shrinkThumbnail(img.encodePng(busy))!;
      expect(base64Encode(small).length, lessThanOrEqualTo(32 * 1024));
      expect(img.decodeJpg(small), isNotNull);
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
