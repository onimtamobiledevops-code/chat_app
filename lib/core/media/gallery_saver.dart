import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gal/gal.dart';

/// Why a photo or video couldn't be saved, in words for the user.
class GallerySaveException implements Exception {
  final String message;

  const GallerySaveException(this.message);

  @override
  String toString() => message;
}

/// Saves photos and videos from chats to the phone's gallery, as
/// WhatsApp's "Save" does. On Android they go in a "ChatWBee" album; on
/// iOS straight into the library, which only needs leave to add photos.
class GallerySaver {
  const GallerySaver();

  static const album = 'ChatWBee';

  /// Saves [file], a photo or a [video]. Asks for access the first time
  /// it's needed. Throws a [GallerySaveException] to show if it can't.
  Future<void> save(File file, {required bool video}) async {
    final album = Platform.isAndroid ? GallerySaver.album : null;
    final toAlbum = album != null;
    try {
      if (!await Gal.hasAccess(toAlbum: toAlbum) &&
          !await Gal.requestAccess(toAlbum: toAlbum)) {
        throw const GallerySaveException(
          'Allow access to Photos in Settings to save it.',
        );
      }
      if (video) {
        await Gal.putVideo(file.path, album: album);
      } else {
        await Gal.putImage(file.path, album: album);
      }
    } on GalException catch (e) {
      throw GallerySaveException(switch (e.type) {
        GalExceptionType.accessDenied =>
          'Allow access to Photos in Settings to save it.',
        GalExceptionType.notEnoughSpace =>
          "There isn't enough space on this phone.",
        GalExceptionType.notSupportedFormat =>
          "This file can't go in the gallery.",
        GalExceptionType.unexpected => "It couldn't be saved.",
      });
    }
  }
}

final gallerySaverProvider = Provider<GallerySaver>(
  (ref) => const GallerySaver(),
);
