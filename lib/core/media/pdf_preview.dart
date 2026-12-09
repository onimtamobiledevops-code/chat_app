import 'dart:math' as math;
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';
import 'package:pdfx/pdfx.dart';

/// What a PDF message says about its PDF, inside the encrypted payload, so
/// its bubble looks as on WhatsApp before it's downloaded: the top of the
/// first page, and how many pages there are.
typedef PdfDetails = ({Uint8List? thumbnail, int? pages});

abstract final class PdfPreviews {
  /// Width over height of the top of the first page that a bubble shows.
  static const aspectRatio = 2.4;

  /// The payload is encrypted once for every device in the chat, so the
  /// thumbnail stays small.
  static const _maxThumbnailBytes = 40 * 1024;

  static bool isPdf(String? fileName, {String? mime}) =>
      mime == 'application/pdf' ||
      (fileName?.toLowerCase().endsWith('.pdf') ?? false);

  /// The PDF in [bytes], about to be sent.
  static Future<PdfDetails> of(Uint8List bytes) =>
      _read(() => PdfDocument.openData(bytes));

  /// A PDF already on this device, sent by someone whose app didn't say.
  static Future<PdfDetails> ofFile(String path) =>
      _read(() => PdfDocument.openFile(path));

  static Future<PdfDetails> _read(Future<PdfDocument> Function() open) async {
    PdfDocument? document;
    try {
      document = await open();
      Uint8List? thumbnail;
      for (final (width, quality) in [(480, 70), (320, 55)]) {
        thumbnail = await _top(document, width, quality);
        if (thumbnail == null || thumbnail.length <= _maxThumbnailBytes) break;
      }
      if (thumbnail != null && thumbnail.length > _maxThumbnailBytes) {
        thumbnail = null;
      }
      return (thumbnail: thumbnail, pages: document.pagesCount);
    } on Object catch (e) {
      // E.g. a locked PDF: it's sent without a picture.
      debugPrint('Could not read the PDF: $e');
      return (thumbnail: null, pages: null);
    } finally {
      try {
        await document?.close();
      } on Object catch (_) {}
    }
  }

  /// A JPEG of the top of the first page, [width] px wide.
  static Future<Uint8List?> _top(
    PdfDocument document,
    int width,
    int quality,
  ) async {
    final page = await document.getPage(1);
    try {
      if (page.width <= 0 || page.height <= 0) return null;
      final height = (width * page.height / page.width).roundToDouble();
      final image = await page.render(
        width: width.toDouble(),
        height: height,
        format: PdfPageImageFormat.jpeg,
        backgroundColor: '#FFFFFF',
        quality: quality,
        cropRect: Rect.fromLTWH(
          0,
          0,
          width.toDouble(),
          math.min(height, (width / aspectRatio).roundToDouble()),
        ),
      );
      return image?.bytes;
    } finally {
      await page.close();
    }
  }
}
