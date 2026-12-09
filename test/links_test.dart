import 'dart:typed_data';

import 'package:chat_app/core/utils/links.dart';
import 'package:chat_app/features/links/link_previews.dart';
import 'package:chat_app/features/links/link_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('findLinks', () {
    List<String> links(String text) => [
      for (final link in findLinks(text)) '${link.uri}',
    ];
    List<String> written(String text) => [
      for (final link in findLinks(text)) text.substring(link.start, link.end),
    ];

    test('finds http, https and www links', () {
      expect(
        links('See https://ballys.lk/menu and http://x.co and www.ab.lk/a?b=1'),
        ['https://ballys.lk/menu', 'http://x.co', 'https://www.ab.lk/a?b=1'],
      );
      expect(links('no links: 2.5, a.b, mail@site.lk, ftp://x.lk'), isEmpty);
      expect(links('https://localhost'), isEmpty);
    });

    test("leaves out the sentence's punctuation and formatting", () {
      expect(written('Go to https://ballys.lk.'), ['https://ballys.lk']);
      expect(written('(see https://ballys.lk/a)'), ['https://ballys.lk/a']);
      expect(written('*https://ballys.lk*'), ['https://ballys.lk']);
      expect(written('"https://ballys.lk/?q=1",'), ['https://ballys.lk/?q=1']);
      // Brackets that belong to it stay.
      expect(written('(https://en.wikipedia.org/wiki/Up_(film))'), [
        'https://en.wikipedia.org/wiki/Up_(film)',
      ]);
    });
  });

  group('LinkPreviews', () {
    final png = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2]);

    test('reads Open Graph tags and the picture', () async {
      final asked = <String>[];
      final previews = LinkPreviews(
        client: MockClient((request) async {
          asked.add('${request.url}');
          if (request.url.path.endsWith('.png')) {
            return http.Response.bytes(
              png,
              200,
              headers: {'content-type': 'image/png'},
            );
          }
          return http.Response(
            '<html><head>'
            '<meta property="og:title" content="  Ballys\n menu ">'
            '<meta name="description" content="Food &amp; drinks">'
            '<meta property="og:image" content="/img/cover.png">'
            '</head><body>${'x' * 1000}</body></html>',
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        }),
      );
      final url = Uri.parse('https://ballys.lk/menu');
      final preview = await previews.of(url);
      expect(preview!.title, 'Ballys menu');
      expect(preview.description, 'Food & drinks');
      expect(preview.image, png);
      expect(asked, [
        'https://ballys.lk/menu',
        'https://ballys.lk/img/cover.png', // relative to the page
      ]);

      // Once each.
      expect(await previews.of(url), same(preview));
      expect(asked, hasLength(2));
    });

    test('falls back to the title, and skips what is no page', () async {
      final previews = LinkPreviews(
        client: MockClient((request) async {
          return switch (request.url.path) {
            '/page' => http.Response(
              '<title>Just a title</title>',
              200,
              headers: {'content-type': 'text/html'},
            ),
            '/file.pdf' => http.Response(
              '%PDF',
              200,
              headers: {'content-type': 'application/pdf'},
            ),
            _ => http.Response('gone', 404),
          };
        }),
      );
      final page = await previews.of(Uri.parse('https://a.lk/page'));
      expect(page!.title, 'Just a title');
      expect(page.image, isNull);
      expect(await previews.of(Uri.parse('https://a.lk/file.pdf')), isNull);
      expect(await previews.of(Uri.parse('https://a.lk/missing')), isNull);
    });

    test('leaves out a picture that is too big', () async {
      final previews = LinkPreviews(
        client: MockClient((request) async {
          if (request.url.path == '/big.jpg') {
            return http.Response.bytes(
              Uint8List(1024 * 1024 + 1),
              200,
              headers: {'content-type': 'image/jpeg'},
            );
          }
          return http.Response(
            '<meta property="og:title" content="Big">'
            '<meta property="og:image" content="https://a.lk/big.jpg">',
            200,
            headers: {'content-type': 'text/html'},
          );
        }),
      );
      final preview = await previews.of(Uri.parse('https://a.lk/'));
      expect(preview!.title, 'Big');
      expect(preview.image, isNull);
    });
  });

  testWidgets('a tapped link opens; the rest stays formatted', (tester) async {
    final opened = <Uri>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LinkText(
            '*Menu:* https://ballys.lk/a_b_c and _more_',
            onOpen: opened.add,
          ),
        ),
      ),
    );
    final text = tester.widget<Text>(find.byType(Text));
    expect(
      text.textSpan!.toPlainText(),
      'Menu: https://ballys.lk/a_b_c and more',
    );
    final spans = <TextSpan>[];
    text.textSpan!.visitChildren((span) {
      if (span is TextSpan && span.text != null) spans.add(span);
      return true;
    });
    final link = spans.singleWhere((span) => span.recognizer != null);
    expect(link.text, 'https://ballys.lk/a_b_c');
    expect(link.style!.decoration, TextDecoration.underline);
    expect(spans.first.style!.fontWeight, FontWeight.w700);
    expect(spans.last.style!.fontStyle, FontStyle.italic);

    await tester.tapOnText(find.textRange.ofSubstring('ballys.lk'));
    expect(opened, [Uri.parse('https://ballys.lk/a_b_c')]);
  });
}
