import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../auth/providers/auth_provider.dart';

/// What a web page says about itself, for a small preview of a link: its
/// Open Graph tags, else its `<title>` and description.
class LinkPreview {
  final Uri url;
  final String? title;
  final String? description;
  final Uint8List? image;

  const LinkPreview({
    required this.url,
    this.title,
    this.description,
    this.image,
  });
}

/// The site a link goes to, e.g. `ballys.lk` for `https://www.ballys.lk/x`.
String linkHost(Uri url) =>
    url.host.startsWith('www.') ? url.host.substring(4) : url.host;

/// Looks up link previews, each once, from the page itself: the phone asks
/// the website, as the API has nowhere to keep a preview.
class LinkPreviews {
  LinkPreviews({http.Client? client}) : _http = client ?? http.Client();

  final http.Client _http;

  static const _timeout = Duration(seconds: 8);

  /// A page's tags are near its top.
  static const _maxPage = 512 * 1024;
  static const _maxImage = 1024 * 1024;
  static const _maxKept = 50;

  final _previews = <Uri, Future<LinkPreview?>>{};

  /// [url]'s preview, or `null` if it has none or can't be reached.
  Future<LinkPreview?> of(Uri url) {
    final known = _previews.remove(url);
    if (known == null && _previews.length >= _maxKept) {
      _previews.remove(_previews.keys.first);
    }
    // The latest asked for last, so the oldest go first.
    return _previews[url] = known ?? _fetch(url);
  }

  void close() => _http.close();

  Future<LinkPreview?> _fetch(Uri url) async {
    if (url.scheme != 'https' && url.scheme != 'http') return null;
    try {
      final page = await _get(url, _maxPage, type: 'html');
      if (page == null) return null;
      var text = utf8.decode(page, allowMalformed: true);
      final head = text.toLowerCase().indexOf('</head>');
      if (head > 0) text = text.substring(0, head);
      final document = html.parse(text);

      String? tag(List<String> names) {
        for (final name in names) {
          final content = document
              .querySelector('meta[property="$name"], meta[name="$name"]')
              ?.attributes['content'];
          final cleaned = _clean(content);
          if (cleaned != null) return cleaned;
        }
        return null;
      }

      final title =
          tag(['og:title', 'twitter:title']) ??
          _clean(document.querySelector('title')?.text);
      final description = tag([
        'og:description',
        'twitter:description',
        'description',
      ]);
      final imageAt = tag(['og:image', 'og:image:url', 'twitter:image']);
      final imageUrl = imageAt == null ? null : Uri.tryParse(imageAt);
      final image = imageUrl == null
          ? null
          : await _get(url.resolveUri(imageUrl), _maxImage, type: 'image/');
      if (title == null && image == null) return null;
      return LinkPreview(
        url: url,
        title: title,
        description: description,
        image: image,
      );
    } on Object catch (e) {
      debugPrint('Link preview failed: $e');
      return null;
    }
  }

  /// [url]'s body, up to [max] bytes, if its type has [type] in it. An
  /// image any bigger isn't wanted.
  Future<Uint8List?> _get(Uri url, int max, {required String type}) async {
    if (url.scheme != 'https' && url.scheme != 'http') return null;
    final request = http.Request('GET', url)
      ..headers['User-Agent'] = 'Mozilla/5.0 (compatible; LinkPreview)'
      ..headers['Accept'] = type == 'html' ? 'text/html' : 'image/*';
    final response = await _http.send(request).timeout(_timeout);
    final contentType = response.headers['content-type'] ?? '';
    if (response.statusCode != 200 || !contentType.contains(type)) {
      await response.stream.listen(null).cancel();
      return null;
    }
    final bytes = await _read(response.stream, max).timeout(_timeout);
    if (type != 'html' && bytes.length >= max) return null;
    return bytes;
  }

  /// Up to [max] bytes of [body]. Leaving the loop early stops the
  /// download.
  static Future<Uint8List> _read(Stream<List<int>> body, int max) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in body) {
      bytes.add(chunk);
      if (bytes.length >= max) break;
    }
    return bytes.takeBytes();
  }

  /// One line, not too long; `null` if there's nothing.
  static String? _clean(String? text) {
    final line = text?.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
    if (line.isEmpty) return null;
    return line.length > 300 ? '${line.substring(0, 300)}…' : line;
  }
}

/// One for each user: what was looked up goes on logout.
final linkPreviewsProvider = Provider<LinkPreviews>((ref) {
  ref.watch(authProvider.select((auth) => auth.value?.user.id));
  final previews = LinkPreviews();
  ref.onDispose(previews.close);
  return previews;
});

final linkPreviewProvider = FutureProvider.autoDispose
    .family<LinkPreview?, Uri>(
      (ref, url) => ref.watch(linkPreviewsProvider).of(url),
    );

/// Opens a link in another app, the browser by default. `false` if none
/// could.
typedef LinkOpener = Future<bool> Function(Uri url);

final linkOpenerProvider = Provider<LinkOpener>(
  (ref) =>
      (url) => launchUrl(url, mode: LaunchMode.externalApplication),
);

/// Opens [url] in the browser. Coming back soon after doesn't ask for the
/// PIN, as for a file opened in another app. `false` if it couldn't.
Future<bool> openLink(BuildContext context, WidgetRef ref, Uri url) async {
  final messenger = ScaffoldMessenger.of(context);
  final open = ref.read(linkOpenerProvider);
  bool opened;
  try {
    opened = await ref
        .read(authProvider.notifier)
        .keepUnlockedWhileAway(() => open(url));
  } on Object catch (e) {
    debugPrint('Opening a link failed: $e');
    opened = false;
  }
  if (!opened) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text("Couldn't open ${linkHost(url)}.")),
      );
  }
  return opened;
}
