import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:html/dom.dart' as html_dom;
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;

import '../../core/utils/data_image.dart';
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
  static const _maxIconFile = 300 * 1024;
  static const _iconInline = 32 * 1024;
  static const _maxKept = 30;

  /// A website's icon may not hold up its preview for long.
  static const _iconTimeout = Duration(seconds: 4);

  /// The sharp picture is this wide, as the server's `large` is
  /// (MOBILE_INTEGRATION §6)...
  static const sharpWidth = 600;

  /// ...and under 100,000 characters as text.
  static const maxSharp = 74 * 1000;

  /// The small picture, for a chat of many devices, is at most this wide
  /// or high...
  static const thumbnailSide = 400;

  /// ...and this big: 32 KB as text, as the server's are, so any app takes
  /// it.
  static const maxThumbnail = 24 * 1000;

  /// The website's icon is at most this wide or high, and this big.
  static const iconSide = 64;
  static const maxIcon = 20 * 1000;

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
      // The picture and the icon at the same time.
      final pictures = imageUrl == null
          ? Future.value(null)
          : _get(url.resolveUri(imageUrl), _maxImage, type: 'image/').then(
              (picture) =>
                  picture == null ? null : compute(shrinkPicture, picture),
            );
      final icon = _icon(url, iconsIn(document)).timeout(
        _iconTimeout + const Duration(seconds: 1),
        onTimeout: () => null,
      );
      final shrunk = await pictures;
      if (title == null && shrunk == null) return null;
      return MessageLink(
        url: '$url',
        title: title,
        description: tag([
          'og:description',
          'twitter:description',
          'description',
        ]),
        siteName: tag(['og:site_name']),
        image: shrunk?.sharp ?? shrunk?.small,
        smallImage: shrunk?.small,
        icon: await icon,
      );
    } on Object catch (e) {
      debugPrint('Link preview failed: $e');
      return null;
    }
  }

  /// The website's icon, small: the first of [candidates] (from the page)
  /// that is a picture, else its `/favicon.ico`. `null` if there's none.
  Future<Uint8List?> _icon(Uri page, List<Uri> candidates) async {
    final tried = <Uri>{};
    for (final candidate in [...candidates, Uri.parse('/favicon.ico')]) {
      final at = page.resolveUri(candidate);
      if (tried.length == 3) break;
      if (!tried.add(at)) continue;
      try {
        final file = await _get(
          at,
          _maxIconFile,
          type: 'image/',
          timeout: _iconTimeout,
          // Some sites serve their .ico as anything at all.
          anyType: at.path.endsWith('.ico'),
        );
        if (file == null || !looksLikePicture(file)) continue;
        // Most are small: no need to wait for another isolate.
        final icon = file.length <= _iconInline
            ? shrinkIcon(file)
            : await compute(shrinkIcon, file);
        if (icon != null) return icon;
      } on Object catch (e) {
        debugPrint('Link preview icon failed: $e');
      }
    }
    return null;
  }

  /// [url]'s body, up to [max] bytes, if its type has [type] in it, or
  /// whatever its type with [anyType]. An image any bigger isn't wanted.
  Future<Uint8List?> _get(
    Uri url,
    int max, {
    required String type,
    Duration timeout = _timeout,
    bool anyType = false,
  }) async {
    if (url.scheme != 'https' && url.scheme != 'http') return null;
    final request = http.Request('GET', url)
      ..headers['User-Agent'] = 'Mozilla/5.0 (compatible; LinkPreview)'
      ..headers['Accept'] = type == 'html' ? 'text/html' : 'image/*';
    final response = await _http.send(request).timeout(timeout);
    final contentType = response.headers['content-type'] ?? '';
    if (response.statusCode != 200 ||
        !(anyType || contentType.contains(type))) {
      await response.stream.listen(null).cancel();
      return null;
    }
    final bytes = await _read(response.stream, max).timeout(timeout);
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

/// [picture] as JPEGs for a message: sharp, [PagePreviews.sharpWidth]
/// wide and under [PagePreviews.maxSharp] bytes, and small (see
/// [shrinkThumbnail]). `null` if it isn't a picture; no sharp one if even a
/// smaller one is too big. Slow for a big photo: run it with `compute`.
({Uint8List? sharp, Uint8List small})? shrinkPicture(Uint8List picture) {
  final image = _decode(picture);
  if (image == null || image.width < 16 || image.height < 16) return null;
  final small = _thumbnailOf(image);
  if (small == null) return null;
  Uint8List? sharp;
  // A busy photo may need to be narrower, or less sharp.
  sizes:
  for (final width in [PagePreviews.sharpWidth, 480, 400]) {
    // Not taller than the card shows (about 420 high on a 260 wide card).
    final resized = onWhite(_within(image, width, (width * 1.6).round()));
    for (final quality in [75, 60, 45]) {
      final jpeg = img.encodeJpg(resized, quality: quality);
      if (jpeg.length <= PagePreviews.maxSharp) {
        sharp = jpeg;
        break sizes;
      }
    }
  }
  return (sharp: sharp, small: small);
}

/// [picture] as a small JPEG for a message, at most
/// [PagePreviews.thumbnailSide] wide or high and
/// [PagePreviews.maxThumbnail] bytes; `null` if it isn't a picture. Slow for
/// a big photo: run it with `compute`.
Uint8List? shrinkThumbnail(Uint8List picture) {
  final image = _decode(picture);
  if (image == null || image.width < 16 || image.height < 16) return null;
  return _thumbnailOf(image);
}

/// [file] as a picture; `null` if it isn't one, or is damaged.
img.Image? _decode(Uint8List file) {
  try {
    return img.decodeImage(file);
  } on Object {
    return null;
  }
}

Uint8List? _thumbnailOf(img.Image image) {
  // A busy photo may need to be smaller still.
  for (final side in [PagePreviews.thumbnailSide, 300, 200]) {
    final small = onWhite(pictureWithin(image, side));
    for (final quality in [70, 50]) {
      final jpeg = img.encodeJpg(small, quality: quality);
      if (jpeg.length <= PagePreviews.maxThumbnail) return jpeg;
    }
  }
  return null;
}

/// [image], at most [width] wide and [height] high; never bigger.
img.Image _within(img.Image image, int width, int height) {
  final scale = [
    width / image.width,
    height / image.height,
    1.0,
  ].reduce((a, b) => a < b ? a : b);
  if (scale >= 1) return image;
  return img.copyResize(
    image,
    width: (image.width * scale).round().clamp(1, width),
    height: (image.height * scale).round().clamp(1, height),
    interpolation: img.Interpolation.average,
  );
}

/// A website's icon (PNG, ICO, GIF, WebP or JPEG), at most
/// [PagePreviews.iconSide] wide or high: a PNG, so its clear parts stay
/// clear, or a JPEG on white if that's too big. `null` if it isn't a
/// picture, or is too small to see.
Uint8List? shrinkIcon(Uint8List file) {
  final image = _decode(file);
  if (image == null || image.width < 8 || image.height < 8) return null;
  final small = pictureWithin(image, PagePreviews.iconSide);
  final png = img.encodePng(small);
  if (png.length <= PagePreviews.maxIcon) return png;
  final jpeg = img.encodeJpg(onWhite(small), quality: 80);
  return jpeg.length <= PagePreviews.maxIcon ? jpeg : null;
}

/// The icons a page names in its `<head>`, the likely sharpest first:
/// apple-touch-icon, then by their `sizes`. Not SVG, which can't be shown.
List<Uri> iconsIn(html_dom.Document document) {
  final icons = <({Uri url, int size})>[];
  for (final link in document.querySelectorAll('link[rel][href]')) {
    final rel = link.attributes['rel']!.toLowerCase().split(RegExp(r'\s+'));
    final href = link.attributes['href']!.trim();
    final type = link.attributes['type'] ?? '';
    final url = Uri.tryParse(href);
    if (url == null ||
        href.isEmpty ||
        type.contains('svg') ||
        url.path.toLowerCase().endsWith('.svg') ||
        !(rel.contains('icon') || rel.contains('apple-touch-icon'))) {
      continue;
    }
    final sizes = RegExp(
      r'(\d+)x\d+',
    ).allMatches(link.attributes['sizes'] ?? '').map((m) => int.parse(m[1]!));
    final size = rel.contains('apple-touch-icon')
        ? 1000
        : sizes.isEmpty
        ? 0
        : sizes.reduce((a, b) => a > b ? a : b);
    icons.add((url: url, size: size));
  }
  icons.sort((a, b) => b.size.compareTo(a.size));
  return [for (final icon in icons) icon.url];
}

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
