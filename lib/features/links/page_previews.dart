import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;

import '../../data/models/models.dart';
import '../auth/providers/auth_provider.dart';

/// Reads a web page's preview on this phone, for a message about to be
/// sent, as WhatsApp does: the sender's phone asks the website, and the
/// preview goes inside the encrypted message, so whoever receives it asks
/// no one (MOBILE_INTEGRATION §6 "Link previews"). The server's
/// `GET /link-preview` could be asked instead, but that would tell it what
/// link an end-to-end encrypted message has.
class PagePreviews {
  PagePreviews({http.Client? client}) : _http = client ?? http.Client();

  final http.Client _http;

  static const _timeout = Duration(seconds: 8);

  /// A page's tags are near its top.
  static const _maxPage = 512 * 1024;
  static const _maxImage = 3 * 1024 * 1024;
  static const _maxKept = 30;

  /// The picture sent is at most this wide or high...
  static const thumbnailSide = 400;

  /// ...and this big: 32 KB as text, as the server's are, so any app takes
  /// it.
  static const maxThumbnail = 24 * 1000;

  final _previews = <Uri, Future<MessageLink?>>{};

  /// [url]'s preview, or `null` if it has none or can't be reached.
  Future<MessageLink?> of(Uri url) {
    final known = _previews.remove(url);
    if (known == null && _previews.length >= _maxKept) {
      _previews.remove(_previews.keys.first);
    }
    // The latest asked for last, so the oldest go first.
    return _previews[url] = known ?? _fetch(url);
  }

  void close() => _http.close();

  Future<MessageLink?> _fetch(Uri url) async {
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
      final imageAt = tag(['og:image', 'og:image:url', 'twitter:image']);
      final imageUrl = imageAt == null ? null : Uri.tryParse(imageAt);
      final picture = imageUrl == null
          ? null
          : await _get(url.resolveUri(imageUrl), _maxImage, type: 'image/');
      final thumbnail = picture == null
          ? null
          : await compute(shrinkThumbnail, picture);
      if (title == null && thumbnail == null) return null;
      return MessageLink(
        url: '$url',
        title: title,
        description: tag([
          'og:description',
          'twitter:description',
          'description',
        ]),
        siteName: tag(['og:site_name']),
        image: thumbnail,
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

/// [picture] as a small JPEG for a message, at most
/// [PagePreviews.thumbnailSide] wide or high and
/// [PagePreviews.maxThumbnail] bytes; `null` if it isn't a picture. Slow for
/// a big photo: run it with `compute`.
Uint8List? shrinkThumbnail(Uint8List picture) {
  final image = img.decodeImage(picture);
  if (image == null || image.width < 16 || image.height < 16) return null;
  // A busy photo may need to be smaller still.
  for (final side in [PagePreviews.thumbnailSide, 300, 200]) {
    final small = _flat(_within(image, side));
    for (final quality in [70, 50]) {
      final jpeg = img.encodeJpg(small, quality: quality);
      if (jpeg.length <= PagePreviews.maxThumbnail) return jpeg;
    }
  }
  return null;
}

/// [image], at most [side] wide or high.
img.Image _within(img.Image image, int side) {
  final scale = side / math.max(image.width, image.height);
  if (scale >= 1) return image;
  return img.copyResize(
    image,
    width: math.max(1, (image.width * scale).round()),
    height: math.max(1, (image.height * scale).round()),
    interpolation: img.Interpolation.average,
  );
}

/// JPEG has no transparency: a logo's clear parts go white, not black.
img.Image _flat(img.Image image) => !image.hasAlpha
    ? image
    : img.compositeImage(
        img.fill(
          img.Image(width: image.width, height: image.height),
          color: img.ColorRgb8(255, 255, 255),
        ),
        image,
      );

/// One for each user: what was looked up goes on logout.
final pagePreviewsProvider = Provider<PagePreviews>((ref) {
  ref.watch(authProvider.select((auth) => auth.value?.user.id));
  final previews = PagePreviews();
  ref.onDispose(previews.close);
  return previews;
});

/// The preview of a link being typed in a message.
final pagePreviewProvider = FutureProvider.autoDispose
    .family<MessageLink?, Uri>(
      (ref, url) => ref.watch(pagePreviewsProvider).of(url),
    );
