import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

final _dataImage = RegExp(r'^data:image/[\w.+-]+;base64,');

/// The picture inside a `data:image/…;base64,…` address, or `null`. Any
/// other address is nothing: loading it would tell its site who looks.
Uint8List? dataImage(Object? uri) {
  if (uri is! String) return null;
  final prefix = _dataImage.matchAsPrefix(uri);
  return prefix == null ? null : decodeBase64(uri.substring(prefix.end));
}

/// [jpeg] as an address with the picture inside it.
String jpegDataUri(Uint8List jpeg) =>
    'data:image/jpeg;base64,${base64Encode(jpeg)}';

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
