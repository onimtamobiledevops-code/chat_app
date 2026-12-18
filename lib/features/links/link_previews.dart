import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../../core/network/api_client.dart';
import '../../core/utils/data_image.dart';
import '../../data/models/models.dart';
import '../auth/providers/auth_provider.dart';

/// What a web page says about itself, for a small preview of a link.
class LinkPreview {
  final Uri url;
  final String? title;
  final String? description;

  /// The website's own name, e.g. "Ballys".
  final String? siteName;
  final Uint8List? image;

  /// The website's small icon.
  final Uint8List? icon;

  const LinkPreview({
    required this.url,
    this.title,
    this.description,
    this.siteName,
    this.image,
    this.icon,
  });
}

/// The site a link goes to, e.g. `ballys.lk` for `https://www.ballys.lk/x`.
String linkHost(Uri url) =>
    url.host.startsWith('www.') ? url.host.substring(4) : url.host;

/// Looks up link previews, each once, through the server's
/// `GET /link-preview` (MOBILE_INTEGRATION §6): the server reads the page,
/// so the website doesn't learn who is looking.
///
/// Only for what the server can already read: statuses, announcements and
/// the ChatWBee chat. Not for a link in people's messages, which are
/// end-to-end encrypted: see [MessageLink].
class LinkPreviews {
  LinkPreviews({required ApiClient api, http.Client? client})
    : _api = api,
      _http = client ?? http.Client();

  final ApiClient _api;

  /// For the picture, which the preview gives as a link.
  final http.Client _http;

  static const _timeout = Duration(seconds: 8);
  static const _maxImage = 1024 * 1024;
  static const _maxKept = 50;

  final _previews = <Uri, Future<LinkPreview?>>{};
  final _known = <Uri, LinkPreview>{};

  /// [url]'s preview, or `null` if it has none or can't be reached.
  Future<LinkPreview?> of(Uri url) {
    final known = _previews.remove(url);
    if (known == null && _previews.length >= _maxKept) {
      final oldest = _previews.keys.first;
      _previews.remove(oldest);
      _known.remove(oldest);
    }
    // The latest asked for last, so the oldest go first.
    return _previews[url] = known ?? _fetch(url);
  }

  /// [url]'s preview if it has come already, to show at once.
  LinkPreview? known(Uri url) => _known[url];

  void close() => _http.close();

  Future<LinkPreview?> _fetch(Uri url) async {
    if (url.scheme != 'https' && url.scheme != 'http') return null;
    try {
      final body = await _api.get(
        '/link-preview?url=${Uri.encodeQueryComponent('$url')}',
      );
      final preview = body['preview'];
      // `null` when the page has nothing to show.
      if (preview is! Map) return null;
      final title = _clean(preview['title']);
      // The server's own copy, sharp if it could make one; else the
      // website's.
      var image =
          dataImage(preview['large'], maxLength: MessageLink.maxDataUri) ??
          dataImage(preview['thumbnail'], maxLength: MessageLink.maxDataUri);
      final imageAt = _clean(preview['image']);
      final imageUrl = imageAt == null ? null : Uri.tryParse(imageAt);
      if (image == null && imageUrl != null) {
        image = await _picture(url.resolveUri(imageUrl));
      }
      if (title == null && image == null) return null;
      return _known[url] = LinkPreview(
        url: url,
        title: title,
        description: _clean(preview['description']),
        siteName: _clean(preview['siteName']),
        image: image,
        icon: dataImage(preview['icon'], maxLength: MessageLink.maxDataUri),
      );
    } on Object catch (e) {
      debugPrint('Link preview failed: $e');
      // Offline, maybe: asked again the next time it shows.
      _previews.remove(url);
      return null;
    }
  }

  /// The preview's picture, if it is one and not too big. One on the API
  /// itself goes with the session token.
  Future<Uint8List?> _picture(Uri url) async {
    if (url.scheme != 'https' && url.scheme != 'http') return null;
    try {
      if (url.host == Uri.parse(_api.baseUrl).host) {
        final bytes = await _api.download('$url').timeout(_timeout);
        return bytes.length > _maxImage ? null : bytes;
      }
      final request = http.Request('GET', url)..headers['Accept'] = 'image/*';
      final response = await _http.send(request).timeout(_timeout);
      final type = response.headers['content-type'] ?? '';
      if (response.statusCode != 200 || !type.startsWith('image/')) {
        await response.stream.listen(null).cancel();
        return null;
      }
      final bytes = await _read(response.stream, _maxImage).timeout(_timeout);
      return bytes.length >= _maxImage ? null : bytes;
    } on Object catch (e) {
      debugPrint('Link preview picture failed: $e');
      return null;
    }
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
  static String? _clean(Object? text) {
    final line = text is String
        ? text.replaceAll(RegExp(r'\s+'), ' ').trim()
        : '';
    if (line.isEmpty) return null;
    return line.length > 300 ? '${line.substring(0, 300)}…' : line;
  }
}

/// One for each user: what was looked up goes on logout.
final linkPreviewsProvider = Provider<LinkPreviews>((ref) {
  ref.watch(authProvider.select((auth) => auth.value?.user.id));
  final previews = LinkPreviews(api: ref.watch(apiClientProvider));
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
