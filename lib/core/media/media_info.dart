import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fc_native_video_thumbnail/fc_native_video_thumbnail.dart';
import 'package:flutter/foundation.dart';
import 'package:video_player/video_player.dart';

/// A photo's size without decoding it all, or `(null, null)`.
Future<(int?, int?)> imageSizeOf(Uint8List bytes) async {
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    final size = (descriptor.width, descriptor.height);
    descriptor.dispose();
    buffer.dispose();
    return size;
  } on Object {
    return (null, null);
  }
}

/// What a video message says about its video, inside the encrypted
/// payload (MOBILE_INTEGRATION §9: dimensions and thumbnail).
class VideoDetails {
  /// A small JPEG of the first frame.
  final Uint8List? thumbnail;
  final int? width;
  final int? height;
  final int? seconds;

  const VideoDetails({this.thumbnail, this.width, this.height, this.seconds});
}

abstract final class VideoFrames {
  static final _plugin = FcNativeVideoThumbnail();

  /// The payload is encrypted once for every device in the chat, so its
  /// thumbnail stays small.
  static const _maxThumbnailBytes = 40 * 1024;

  /// A JPEG of the video at [path], at most [size] px on its longer side
  /// and the right way up, or `null` if it can't be read.
  static Future<Uint8List?> first(
    String path, {
    int size = 720,
    int quality = 80,
  }) async {
    try {
      return await _plugin.saveThumbnailToBytes(
        srcFile: path,
        width: size,
        height: size,
        format: 'jpeg',
        quality: quality,
      );
    } on Object catch (e) {
      debugPrint('No frame from $path: $e');
      return null;
    }
  }

  /// The thumbnail, size and length of a video about to be sent.
  static Future<VideoDetails> details(String path) async {
    var thumbnail = await first(path, size: 320, quality: 60);
    if (thumbnail != null && thumbnail.length > _maxThumbnailBytes) {
      thumbnail = await first(path, size: 160, quality: 50);
    }
    if (thumbnail != null && thumbnail.length > _maxThumbnailBytes) {
      thumbnail = null;
    }
    var (width, height) = thumbnail == null
        ? (null, null)
        : await imageSizeOf(thumbnail);

    int? seconds;
    final player = VideoPlayerController.file(File(path));
    try {
      await player.initialize().timeout(const Duration(seconds: 10));
      final value = player.value;
      if (value.duration > Duration.zero) {
        seconds = (value.duration.inMilliseconds / 1000).round().clamp(
          1,
          86400,
        );
      }
      var w = value.size.width.round(), h = value.size.height.round();
      if (w > 0 && h > 0) {
        // The player may report a rotated (phone) video's stored size; the
        // thumbnail is the right way up.
        if (width != null &&
            height != null &&
            width != height &&
            (w > h) != (width > height)) {
          (w, h) = (h, w);
        }
        (width, height) = (w, h);
      }
    } on Object catch (e) {
      debugPrint('Could not read $path: $e');
    } finally {
      // Not awaited: it waits for a player that may never have started.
      unawaited(player.dispose().catchError((Object _) {}));
    }
    return VideoDetails(
      thumbnail: thumbnail,
      width: width,
      height: height,
      seconds: seconds,
    );
  }
}
