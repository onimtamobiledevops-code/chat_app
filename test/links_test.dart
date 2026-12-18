import 'dart:convert';
import 'dart:typed_data';

import 'package:chat_app/core/network/api_client.dart';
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

  test("a link keeps its own '_' at the end, but not the formatting's", () {
    String? link(String text, {bool shown = false}) =>
        switch (findLinks(text, shown: shown)) {
          [final link] => '${link.uri}',
          _ => null,
        };
    expect(link('https://a.lk/_x_'), 'https://a.lk/_x_');
    expect(link('_hi_ https://a.lk/_x_.'), 'https://a.lk/_x_');
    expect(link('_https://a.lk/x_'), 'https://a.lk/x');
    expect(link('(see *https://a.lk/x*).'), 'https://a.lk/x');
    expect(link('`https://a.lk/x`'), 'https://a.lk/x');
    expect(link('```https://a.lk/x```'), 'https://a.lk/x');
    // The formatting is gone already: what's left is the link's.
    expect(link('_hi https://a.lk/x_', shown: true), 'https://a.lk/x_');
  });

  group('LinkPreviews', () {
    final png = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2]);

    /// The API's `GET /link-preview`, answering with [preview], and the
    /// requests it got.
    ApiClient api(Map<String, Object?>? preview, List<http.Request> asked) =>
        ApiClient(
          httpClient: MockClient((request) async {
            asked.add(request);
            if (request.url.path == '/api/files/cover.png') {
              return http.Response.bytes(png, 200);
            }
            return http.Response(
              jsonEncode({'success': true, 'preview': preview}),
              200,
            );
          }),
        )..token = 'session';

    test('asks the server, not the website, and fetches the picture', () async {
      final asked = <http.Request>[];
      final pictures = <String>[];
      final previews = LinkPreviews(
        api: api({
          'url': 'https://ballys.lk/menu',
          'title': '  Ballys\n menu ',
          'description': 'Food & drinks',
          'image': '/img/cover.png',
          'siteName': 'Ballys',
        }, asked),
        client: MockClient((request) async {
          pictures.add('${request.url}');
          return http.Response.bytes(
            png,
            200,
            headers: {'content-type': 'image/png'},
          );
        }),
      );
      final url = Uri.parse('https://ballys.lk/menu?a=1&b=2');
      final preview = await previews.of(url);
      expect(preview!.title, 'Ballys menu');
      expect(preview.description, 'Food & drinks');
      expect(preview.siteName, 'Ballys');
      expect(preview.image, png);
      final request = asked.single;
      expect(request.url.path, '/api/link-preview');
      expect(request.url.queryParameters, {'url': '$url'});
      expect(request.headers['Authorization'], 'Bearer session');
      // A picture link relative to the page.
      expect(pictures, ['https://ballys.lk/img/cover.png']);

      // Once each.
      expect(await previews.of(url), same(preview));
      expect(asked, hasLength(1));
    });

    test("shows the server's own copy of the picture, and asks again after "
        'a failure', () async {
      final asked = <http.Request>[];
      var offline = true;
      final previews = LinkPreviews(
        api: ApiClient(
          httpClient: MockClient((request) async {
            asked.add(request);
            if (offline) throw http.ClientException('offline');
            return http.Response(
              jsonEncode({
                'success': true,
                'preview': {
                  'title': 'News',
                  'image': 'https://a.lk/big.jpg',
                  'thumbnail': 'data:image/jpeg;base64,${base64Encode(png)}',
                },
              }),
              200,
            );
          }),
        )..token = 'session',
        client: MockClient((_) async => fail('not the website')),
      );
      final url = Uri.parse('https://a.lk/news');
      expect(await previews.of(url), isNull);
      expect(previews.known(url), isNull);
      offline = false;
      final preview = await previews.of(url);
      expect(preview!.image, png);
      expect(previews.known(url), same(preview));
      expect(asked, hasLength(2));
    });

    test(
      "prefers the server's sharp copy, and takes the site's icon",
      () async {
        final small = Uint8List.fromList([1, 2, 3]);
        final sharp = Uint8List.fromList([4, 5, 6]);
        final icon = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 7]);
        String uri(Uint8List bytes) =>
            'data:image/jpeg;base64,${base64Encode(bytes)}';
        final previews = LinkPreviews(
          api: api({
            'title': 'News',
            'image': 'https://a.lk/big.jpg',
            'thumbnail': uri(small),
            'large': uri(sharp),
            'icon': uri(icon),
          }, []),
          client: MockClient((_) async => fail('not the website')),
        );
        final preview = await previews.of(Uri.parse('https://a.lk/news'));
        expect(preview!.image, sharp);
        expect(preview.icon, icon);

        // A sharp one too big to show: the small one.
        final tooBig = LinkPreviews(
          api: api({
            'title': 'News',
            'thumbnail': uri(small),
            'large': 'data:image/jpeg;base64,${'A' * 100000}',
            'icon': 'https://a.lk/favicon.ico',
          }, []),
          client: MockClient((_) async => fail('not the website')),
        );
        final other = await tooBig.of(Uri.parse('https://a.lk/news'));
        expect(other!.image, small);
        expect(other.icon, isNull); // never from an address
      },
    );

    test("a picture on the API goes with the session token", () async {
      final asked = <http.Request>[];
      final previews = LinkPreviews(
        api: api({
          'title': 'Cover',
          'image':
              '${Uri.parse(chatWBeeApiBaseUrl).origin}/api/files/cover.png',
        }, asked),
        client: MockClient((_) async => fail('not the website')),
      );
      final preview = await previews.of(Uri.parse('https://a.lk/'));
      expect(preview!.image, png);
      expect(asked.last.headers['Authorization'], 'Bearer session');
    });

    test('nothing to show, no page, or a picture that is too big', () async {
      final asked = <http.Request>[];
      expect(
        await LinkPreviews(api: api(null, asked)).of(Uri.parse('https://a.lk')),
        isNull,
      );
      // Not a web link: the server isn't asked.
      expect(
        await LinkPreviews(
          api: api(null, asked),
        ).of(Uri.parse('mailto:a@b.lk')),
        isNull,
      );
      expect(asked, hasLength(1));

      final big = LinkPreviews(
        api: api({'title': 'Big', 'image': 'https://a.lk/big.jpg'}, asked),
        client: MockClient(
          (_) async => http.Response.bytes(
            Uint8List(1024 * 1024 + 1),
            200,
            headers: {'content-type': 'image/jpeg'},
          ),
        ),
      );
      final preview = await big.of(Uri.parse('https://a.lk/'));
      expect(preview!.title, 'Big');
      expect(preview.image, isNull);

      final failing = LinkPreviews(
        api: ApiClient(
          httpClient: MockClient(
            (_) async => http.Response(
              jsonEncode({'success': false, 'error': 'Not public'}),
              400,
            ),
          ),
        )..token = 'session',
      );
      expect(await failing.of(Uri.parse('https://10.0.0.1/')), isNull);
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

  testWidgets("a link ending in '_' shows and opens whole", (tester) async {
    final opened = <Uri>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LinkText('See https://a.lk/_x_ *now*', onOpen: opened.add),
        ),
      ),
    );
    expect(
      tester.widget<Text>(find.byType(Text)).textSpan!.toPlainText(),
      'See https://a.lk/_x_ now',
    );
    await tester.tapOnText(find.textRange.ofSubstring('a.lk'));
    expect(opened, [Uri.parse('https://a.lk/_x_')]);
  });
}
