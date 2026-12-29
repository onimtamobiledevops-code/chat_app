import 'dart:ui' show Rect;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

/// A file to share, with what kind it is, e.g. `image/jpeg`.
typedef SharedFile = ({String path, String? mime});

/// The phone's share sheet, as WhatsApp's "Share": files to send with
/// another app, or words. On an iPad the sheet points at [origin], on the
/// screen; it's needed there.
class Sharer {
  const Sharer();

  Future<void> shareFile(String path, {String? mime, Rect? origin}) =>
      shareAll([(path: path, mime: mime)], origin: origin);

  Future<void> shareText(String text, {Rect? origin}) => SharePlus.instance
      .share(ShareParams(text: text, sharePositionOrigin: origin));

  /// Several at once, e.g. photos chosen together, and [text] with them.
  Future<void> shareAll(List<SharedFile> files, {String? text, Rect? origin}) {
    if (files.isEmpty) return shareText(text ?? '', origin: origin);
    return SharePlus.instance.share(
      ShareParams(
        files: [
          for (final file in files) XFile(file.path, mimeType: file.mime),
        ],
        text: text,
        sharePositionOrigin: origin,
      ),
    );
  }
}

final sharerProvider = Provider<Sharer>((ref) => const Sharer());
