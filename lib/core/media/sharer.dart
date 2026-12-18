import 'dart:ui' show Rect;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

/// The phone's share sheet, as WhatsApp's "Share": a file to send with
/// another app, or a link. On an iPad the sheet points at [origin], on the
/// screen; it's needed there.
class Sharer {
  const Sharer();

  Future<void> shareFile(String path, {String? mime, Rect? origin}) =>
      SharePlus.instance.share(
        ShareParams(
          files: [XFile(path, mimeType: mime)],
          sharePositionOrigin: origin,
        ),
      );

  Future<void> shareText(String text, {Rect? origin}) => SharePlus.instance
      .share(ShareParams(text: text, sharePositionOrigin: origin));
}

final sharerProvider = Provider<Sharer>((ref) => const Sharer());
