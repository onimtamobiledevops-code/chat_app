import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:chat_app/core/utils/data_image.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/features/conversation/widgets/formatted_text.dart';
import 'package:chat_app/features/conversation/widgets/link_preview_bubble.dart';
import 'package:chat_app/features/conversation/widgets/message_bubble.dart';
import 'package:chat_app/features/links/page_previews.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;

void main() {
  Uint8List jpeg(int width, int height) =>
      img.encodeJpg(img.Image(width: width, height: height));

  group('MessageLink', () {
    Map<String, dynamic> decoded(Map<String, dynamic> payload) =>
        jsonDecode(jsonEncode(payload)) as Map<String, dynamic>;

    test("goes in the payload as the guide's `preview`, with the site's "
        'icon, and back', () {
      final link = MessageLink(
        url: 'https://ballys.lk/menu',
        title: 'Menu',
        description: 'Food',
        siteName: 'Ballys',
        image: jpeg(600, 315),
        smallImage: jpeg(400, 210),
        icon: img.encodePng(img.Image(width: 32, height: 32)),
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
          // The sharp picture; the small one stays on this phone.
          'thumbnail': startsWith('data:image/jpeg;base64,/9j/'),
          // A PNG, so its clear parts stay clear.
          'icon': startsWith('data:image/png;base64,iVBOR'),
        },
      });
      final back = MessageLink.fromPayload(payload)!;
      expect(back.toJson(), link.toJson());
      expect(back.image, link.image);
      expect(back.imageSize, (width: 600, height: 315));
      expect(back.icon, link.icon);
      expect(back.smallImage, isNull);
    });

    test('a chat of more than 40 devices gets the small picture, as each '
        'device gets its own copy', () {
      final sharp = jpeg(600, 315), small = jpeg(400, 210);
      final icon = img.encodePng(img.Image(width: 16, height: 16));
      final link = MessageLink(
        url: 'https://a.lk',
        title: 'A',
        image: sharp,
        smallImage: small,
        icon: icon,
      );
      expect(link.forDevices(1), same(link));
      expect(link.forDevices(40), same(link));
      final many = link.forDevices(41);
      expect(many.image, small);
      expect(many.smallImage, isNull);
      expect(many.icon, icon);
      expect(many.title, 'A');
      // Without a small one (e.g. received), it stays as it is.
      final received = MessageLink(url: 'https://a.lk', image: sharp);
      expect(received.forDevices(100), same(received));
      // Too big even so: no picture, but still the icon.
      expect(link.withoutImage().image, isNull);
      expect(link.withoutImage().icon, icon);
      expect(
        link.pictureLength,
        greaterThan(base64Encode(sharp).length + base64Encode(icon).length),
      );
    });

    test('a long message gets the small picture, or none, to fit', () {
      final sharp = Uint8List(60000), small = Uint8List(20000);
      final icon = Uint8List(3000);
      final link = MessageLink(
        url: 'https://a.lk',
        title: 'A',
        image: sharp,
        smallImage: small,
        icon: icon,
      );
      expect(link.fitting(1000, 172000), same(link));
      final smaller = link.fitting(100000, 172000);
      expect(smaller.image, small);
      expect(smaller.icon, icon);
      final none = link.fitting(160000, 172000);
      expect(none.image, isNull);
      expect(none.icon, icon);
      final bare = link.fitting(170000, 172000);
      expect(bare.image, isNull);
      expect(bare.icon, isNull);
      expect(bare.title, 'A');
      // Without a small one, straight to none.
      expect(
        MessageLink(
          url: 'https://a.lk',
          image: sharp,
        ).fitting(100000, 172000).image,
        isNull,
      );
    });

    test('shows no picture or icon over 100,000 characters', () {
      String uri(int length) => 'data:image/jpeg;base64,${'A' * (length - 23)}';
      MessageLink read(String picture) => MessageLink.fromPayload({
        'text': 'https://a.lk',
        'preview': {'title': 'A', 'thumbnail': picture, 'icon': picture},
      })!;
      // Base64 comes in fours: 23 + 99,976 is the most that fits.
      final fits = read(uri(99999));
      expect(fits.image, isNotNull);
      expect(fits.icon, isNotNull);
      final tooBig = read(uri(100003));
      expect(tooBig.image, isNull);
      expect(tooBig.icon, isNull);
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
          'preview': {'title': 'A', 'thumbnail': thumbnail, 'icon': thumbnail},
        });
        expect(link!.image, isNull, reason: '$thumbnail');
        expect(link.icon, isNull, reason: '$thumbnail');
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
      expect(link.imageSize, (width: 400, height: 210));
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
    test("reads the page's tags, keeps its picture sharp (600 px wide) "
        "and small, and the site's icon", () async {
      final cover = img.encodePng(
        img.fill(
          img.Image(width: 1200, height: 630),
          color: img.ColorRgb8(200, 30, 30),
        ),
      );
      final icon = img.encodePng(
        img.Image(width: 180, height: 180, numChannels: 4),
      );
      final asked = <String>[];
      final previews = PagePreviews(
        client: MockClient((request) async {
          asked.add('${request.url}');
          if (request.url.path case '/cover.png' || '/touch.png') {
            return http.Response.bytes(
              request.url.path == '/cover.png' ? cover : icon,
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
            '<link rel="icon" href="/logo.svg" type="image/svg+xml">'
            '<link rel="icon" href="/favicon-32.png" sizes="32x32">'
            '<link rel="apple-touch-icon" href="/touch.png">'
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
      expect(link.imageSize, (width: 600, height: 315));
      expect(link.image!.sublist(0, 2), [0xFF, 0xD8]); // a JPEG
      expect(pictureSize(link.smallImage!), (width: 400, height: 210));
      // The sharpest icon the page names, small, still a PNG.
      expect(pictureSize(link.icon!), (width: 64, height: 64));
      expect(link.icon!.sublist(1, 4), utf8.encode('PNG'));
      expect(asked, {
        'https://ballys.lk/menu',
        'https://ballys.lk/cover.png',
        'https://ballys.lk/touch.png',
      });

      // Once each.
      expect(await previews.of(url), same(link));
      expect(asked, hasLength(3));
    });

    test("a site that names no icon has its /favicon.ico, whatever it's "
        'served as; a missing icon leaves the preview as it is', () async {
      final favicon = img.encodeIco(img.Image(width: 32, height: 32));
      var hasFavicon = true;
      final previews = PagePreviews(
        client: MockClient((request) async {
          if (request.url.path == '/favicon.ico') {
            return hasFavicon
                ? http.Response.bytes(
                    favicon,
                    200,
                    headers: {'content-type': 'application/octet-stream'},
                  )
                : http.Response('gone', 404);
          }
          return http.Response(
            '<html><head><title>Ballys</title></head></html>',
            200,
            headers: {'content-type': 'text/html'},
          );
        }),
      );
      final link = await previews.of(Uri.parse('https://ballys.lk/'));
      expect(link!.title, 'Ballys');
      expect(link.image, isNull);
      expect(pictureSize(link.icon!), (width: 32, height: 32));

      hasFavicon = false;
      final other = await previews.of(Uri.parse('https://ballys.lk/x'));
      expect(other!.title, 'Ballys');
      expect(other.icon, isNull);
    });

    test('the icons a page names, sharpest first, never SVG', () {
      final document = html.parse(
        '<head>'
        '<link rel="stylesheet" href="/a.css">'
        '<link rel="shortcut icon" href="/favicon.ico">'
        '<link rel="icon" href="/i.svg">'
        '<link rel="icon" type="image/svg+xml" href="/i">'
        '<link rel="icon" href="/192.png" sizes="192x192">'
        '<link rel="icon" href="/16.png" sizes="16x16 32x32">'
        '<link rel="apple-touch-icon" href="https://cdn.lk/t.png">'
        '</head>',
      );
      expect(iconsIn(document).map((url) => '$url'), [
        'https://cdn.lk/t.png',
        '/192.png',
        '/16.png',
        '/favicon.ico',
      ]);
    });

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

    test('even a busy picture is sharp in under 100,000 characters, and '
        'small in 32 KB', () {
      final random = Random(2);
      final busy = img.Image(width: 1200, height: 900);
      for (final pixel in busy) {
        pixel.setRgb(
          random.nextInt(256),
          random.nextInt(256),
          random.nextInt(256),
        );
      }
      final shrunk = shrinkPicture(img.encodePng(busy))!;
      expect(
        jpegDataUri(shrunk.sharp!).length,
        lessThanOrEqualTo(MessageLink.maxDataUri),
      );
      expect(base64Encode(shrunk.small).length, lessThanOrEqualTo(32 * 1024));
      // A tall one is no taller than the card shows.
      final tall = shrinkPicture(jpeg(600, 2400))!;
      expect(pictureSize(tall.sharp!), (width: 240, height: 960));
      // Never made bigger.
      expect(pictureSize(shrinkPicture(jpeg(300, 200))!.sharp!), (
        width: 300,
        height: 200,
      ));
      // Not a picture, or a damaged one.
      expect(shrinkPicture(Uint8List.fromList([1, 2, 3])), isNull);
      expect(shrinkPicture(jpeg(600, 315).sublist(0, 200)), isNull);
    });

    test("an icon is 64 px at most, and nothing if it isn't a picture", () {
      final big = shrinkIcon(img.encodePng(img.Image(width: 512, height: 256)));
      expect(pictureSize(big!), (width: 64, height: 32));
      expect(shrinkIcon(Uint8List.fromList(utf8.encode('<svg/>'))), isNull);
      expect(shrinkIcon(img.encodePng(img.Image(width: 4, height: 4))), isNull);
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

  group("a link's card, as the guide lays it out", () {
    Future<void> show(
      WidgetTester tester,
      MessageLink link, {
      bool compact = false,
    }) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 260,
              child: MessageLinkCard(link: link, isMe: false, compact: compact),
            ),
          ),
        ),
      ),
    );
    final picture = find.byKey(const ValueKey('link-picture'));

    testWidgets('the picture across the card at its own shape, then the '
        "title, description, and the link's site with its icon", (
      tester,
    ) async {
      await show(
        tester,
        MessageLink(
          url: 'https://www.ballys.lk/menu',
          title: 'Ballys menu',
          description: 'Food & drinks',
          siteName: 'Ballys Colombo',
          image: jpeg(600, 315),
          icon: img.encodePng(img.Image(width: 64, height: 64)),
        ),
      );
      expect(tester.getSize(picture), const Size(260, 136.5));
      expect(
        tester.getTopLeft(find.text('Ballys menu')).dy,
        greaterThan(tester.getBottomLeft(picture).dy),
      );
      final site = find.byKey(const ValueKey('link-site'));
      expect(
        find.descendant(of: site, matching: find.byIcon(Icons.link_rounded)),
        findsOneWidget,
      );
      // The written link's site, not what the preview calls itself.
      expect(
        find.descendant(of: site, matching: find.text('ballys.lk')),
        findsOneWidget,
      );
      expect(find.text('Ballys Colombo'), findsNothing);
      final icon = find.descendant(
        of: site,
        matching: find.byKey(const ValueKey('link-icon')),
      );
      expect(tester.getSize(icon), const Size(16, 16));
      expect(
        tester.getTopLeft(icon).dx,
        greaterThan(tester.getTopRight(find.text('ballys.lk')).dx),
      );
    });

    testWidgets('a square picture is as high as the card is wide; a tall one '
        'no higher than 420', (tester) async {
      await show(
        tester,
        MessageLink(url: 'https://a.lk', title: 'A', image: jpeg(300, 300)),
      );
      expect(tester.getSize(picture), const Size(260, 260));
      await show(
        tester,
        MessageLink(url: 'https://a.lk', title: 'A', image: jpeg(240, 960)),
      );
      expect(tester.getSize(picture), const Size(260, 420));
      // No icon: just the link icon and the site.
      expect(find.byKey(const ValueKey('link-icon')), findsNothing);
      expect(find.byIcon(Icons.link_rounded), findsOneWidget);
    });

    testWidgets('compact, the picture is small beside the title', (
      tester,
    ) async {
      await show(
        tester,
        MessageLink(url: 'https://a.lk', title: 'A', image: jpeg(600, 315)),
        compact: true,
      );
      expect(tester.getSize(picture), const Size(84, 84));
      expect(
        tester.getTopLeft(find.text('A')).dx,
        greaterThan(tester.getTopRight(picture).dx),
      );
    });
  });
}
