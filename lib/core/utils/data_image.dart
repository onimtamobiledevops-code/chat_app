import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

final _dataImage = RegExp(r'^data:image/[\w.+-]+;base64,');

/// The picture inside a `data:image/…;base64,…` address, or `null`. Any
/// other address is nothing: loading it would tell its site who looks.
/// One longer than [maxLength] characters is nothing too.
Uint8List? dataImage(Object? uri, {int? maxLength}) {
  if (uri is! String) return null;
  if (maxLength != null && uri.length > maxLength) return null;
  final prefix = _dataImage.matchAsPrefix(uri);
  return prefix == null ? null : decodeBase64(uri.substring(prefix.end));
}

/// [jpeg] as an address with the picture inside it.
String jpegDataUri(Uint8List jpeg) =>
    'data:image/jpeg;base64,${base64Encode(jpeg)}';

bool _starts(Uint8List bytes, List<int> magic, [int at = 0]) {
  if (bytes.length < at + magic.length) return false;
  for (var i = 0; i < magic.length; i++) {
    if (bytes[at + i] != magic[i]) return false;
  }
  return true;
}

/// [picture] as an address with it inside, of the type its bytes say:
/// PNG, GIF or WebP, else JPEG.
String pictureDataUri(Uint8List picture) {
  final type = _starts(picture, [0x89, 0x50, 0x4E, 0x47])
      ? 'png'
      : _starts(picture, [0x47, 0x49, 0x46])
      ? 'gif'
      : _starts(picture, [0x57, 0x45, 0x42, 0x50], 8)
      ? 'webp'
      : 'jpeg';
  return 'data:image/$type;base64,${base64Encode(picture)}';
}

/// Whether [bytes] start as a PNG, JPEG, GIF, WebP, ICO or BMP does: not,
/// say, a web page sent in place of a site's icon.
bool looksLikePicture(Uint8List bytes) =>
    _starts(bytes, [0x89, 0x50, 0x4E, 0x47]) ||
    _starts(bytes, [0xFF, 0xD8, 0xFF]) ||
    _starts(bytes, [0x47, 0x49, 0x46]) ||
    _starts(bytes, [0x57, 0x45, 0x42, 0x50], 8) ||
    _starts(bytes, [0x00, 0x00, 0x01, 0x00]) ||
    _starts(bytes, [0x42, 0x4D]);

/// How long [bytes] are as a `data:image/jpeg;base64,` address.
int dataUriLength(int bytes) => 23 + (bytes + 2) ~/ 3 * 4;

/// `null` if [text] isn't base64, or is empty.
Uint8List? decodeBase64(String text) {
  try {
    final bytes = base64Decode(base64.normalize(text.trim()));
    return bytes.isEmpty ? null : bytes;
  } on FormatException {
    return null;
  }
}

/// How big a picture is, without decoding it all; `null` if it isn't one.
({int width, int height})? pictureSize(Uint8List picture) {
  try {
    final info = img.findDecoderForData(picture)?.startDecode(picture);
    return info == null || info.width <= 0 || info.height <= 0
        ? null
        : (width: info.width, height: info.height);
  } on Object {
    return null;
  }
}

/// [image], at most [side] wide or high.
img.Image pictureWithin(img.Image image, int side) {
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
img.Image onWhite(img.Image image) => !image.hasAlpha
    ? image
    : img.compositeImage(
        img.fill(
          img.Image(width: image.width, height: image.height),
          color: img.ColorRgb8(255, 255, 255),
        ),
        image,
      );
