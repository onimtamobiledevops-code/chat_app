import 'dart:typed_data';

import '../network/api_client.dart';

/// Profile and group photos: up to 5 MB, as JPEG, PNG, GIF or WebP
/// (MOBILE_INTEGRATION §14).
const maxPhotoBytes = 5 * 1024 * 1024;

/// What [bytes] are, from how they start: `jpeg`, `png`, `gif` or `webp`;
/// `null` for anything else, e.g. HEIC.
String? photoTypeOf(Uint8List bytes) {
  bool startsWith(List<int> magic, [int at = 0]) {
    if (bytes.length < at + magic.length) return false;
    for (var i = 0; i < magic.length; i++) {
      if (bytes[at + i] != magic[i]) return false;
    }
    return true;
  }

  if (startsWith([0xFF, 0xD8, 0xFF])) return 'jpeg';
  if (startsWith([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) {
    return 'png';
  }
  if (startsWith('GIF8'.codeUnits)) return 'gif';
  if (startsWith('RIFF'.codeUnits) && startsWith('WEBP'.codeUnits, 8)) {
    return 'webp';
  }
  return null;
}

/// The type of a photo the server takes, as [photoTypeOf] says, or why
/// it won't.
String checkPhoto(Uint8List bytes) {
  if (bytes.length > maxPhotoBytes) {
    throw const ApiException('Photos can be up to 5 MB.');
  }
  return photoTypeOf(bytes) ??
      (throw const ApiException('Choose a JPEG, PNG, GIF or WebP photo.'));
}

/// A file name for a photo of [type], e.g. `avatar.jpg`.
String photoFileName(String base, String type) =>
    '$base.${type == 'jpeg' ? 'jpg' : type}';
