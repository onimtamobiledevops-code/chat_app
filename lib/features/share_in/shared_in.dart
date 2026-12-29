import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/media/media_info.dart';
import '../../core/media/pdf_preview.dart';
import '../../core/network/api_client.dart';
import '../../data/models/models.dart';
import '../../data/repositories/attachment_repository.dart';
import '../conversation/view/media_preview_screen.dart';

/// A shared file, ready to send, and its MIME type.
typedef SharedPick = ({PickedAttachment picked, String mime});

/// A file another app shared with this one, copied where the app can read
/// it: Android's ShareInActivity puts it in the cache, iOS's share
/// extension in the app group.
typedef SharedInFile = ({String path, String name, String? mime, int size});

/// What another app shared with ChatWBee, as WhatsApp is in other apps'
/// share sheets: photos, videos, files and text, to send to chats.
class SharedInBatch {
  final List<SharedInFile> files;

  /// Words or a link, e.g. a page shared from a browser.
  final String text;

  /// How many were left out: over 25 MB, they can't be sent.
  final int tooBig;

  /// When it was shared.
  final DateTime at;

  const SharedInBatch({
    this.files = const [],
    this.text = '',
    this.tooBig = 0,
    required this.at,
  });

  factory SharedInBatch.fromMap(Map<Object?, Object?> map) {
    final files = <SharedInFile>[];
    for (final file in map['files'] as List<Object?>? ?? const []) {
      if (file is! Map<Object?, Object?>) continue;
      final path = file['path'];
      if (path is! String || path.isEmpty) continue;
      final name = file['name'];
      final mime = file['mime'];
      files.add((
        path: path,
        name: name is String && name.isNotEmpty ? name : path.split('/').last,
        mime: mime is String && mime.isNotEmpty ? mime : null,
        size: (file['size'] as num?)?.toInt() ?? 0,
      ));
    }
    final at = (map['at'] as num?)?.toInt();
    return SharedInBatch(
      files: files,
      text: map['text'] as String? ?? '',
      tooBig: (map['tooBig'] as num?)?.toInt() ?? 0,
      at: at == null ? clock.now() : DateTime.fromMillisecondsSinceEpoch(at),
    );
  }

  bool get isEmpty => files.isEmpty && text.trim().isEmpty && tooBig == 0;
}

/// Where other apps' shares come from: the phone (`chatwbee/shared_in`).
/// Overridden in tests.
class SharedInbox {
  SharedInbox([MethodChannel? channel])
    : _channel = channel ?? const MethodChannel('chatwbee/shared_in') {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'pending' && !_arrivals.isClosed) _arrivals.add(null);
    });
  }

  final MethodChannel _channel;
  final _arrivals = StreamController<void>.broadcast();

  /// Something was shared while the app runs: [take] it.
  Stream<void> get arrivals => _arrivals.stream;

  /// Older than this, a share isn't sent: the user meant it long ago, e.g.
  /// shared on iOS while the app couldn't be opened.
  static const maxAge = Duration(hours: 1);

  /// The newest share, which is then no longer pending; `null` if there's
  /// none, or it's too old.
  Future<SharedInBatch?> take() async {
    try {
      final map = await _channel.invokeMapMethod<Object?, Object?>('take');
      if (map == null) return null;
      final batch = SharedInBatch.fromMap(map);
      if (clock.now().difference(batch.at) > maxAge) {
        await discard(batch);
        return null;
      }
      return batch.isEmpty ? null : batch;
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      debugPrint('What was shared could not be read: $e');
      return null;
    }
  }

  /// [file], ready to send as if picked in a chat, with its type: a
  /// photo or video to see and caption first, or a file as it is. A photo
  /// that can't be shown goes as a file. Throws if it's over 25 MB.
  Future<SharedPick> pick(SharedInFile file) async {
    final mime = file.mime ?? mimeTypeOf(file.name);
    var kind = attachmentKindOf(mime);
    if (kind == AttachmentKind.video) {
      final size = await File(file.path).length();
      if (size > AttachmentRepository.maxBytes) throw tooBig;
      final video = await VideoFrames.details(file.path);
      return (
        picked: PickedAttachment(
          name: file.name,
          kind: kind,
          size: size,
          path: file.path,
          width: video.width,
          height: video.height,
          thumbnail: video.thumbnail,
          seconds: video.seconds,
        ),
        mime: mime,
      );
    }
    final bytes = await File(file.path).readAsBytes();
    if (bytes.length > AttachmentRepository.maxBytes) throw tooBig;
    var (width, height) = (null as int?, null as int?);
    if (kind == AttachmentKind.image) {
      (width, height) = await imageSizeOf(bytes);
      if (width == null || height == null) kind = AttachmentKind.file;
    }
    // As on WhatsApp: a PDF's bubble shows its first page.
    final pdf =
        kind == AttachmentKind.file && PdfPreviews.isPdf(file.name, mime: mime)
        ? await PdfPreviews.of(bytes)
        : null;
    return (
      picked: PickedAttachment(
        name: file.name,
        kind: kind,
        size: bytes.length,
        bytes: bytes,
        width: width,
        height: height,
        thumbnail: pdf?.thumbnail,
        pages: pdf?.pages,
      ),
      mime: mime,
    );
  }

  static const tooBig = ApiException('Files can be up to 25 MB.');

  /// Lets go of [batch]'s copies, once sent or not wanted.
  Future<void> discard(SharedInBatch batch) async {
    for (final file in batch.files) {
      try {
        await File(file.path).delete();
      } on Object catch (_) {
        // Gone already, or the phone clears it later.
      }
    }
  }

  void close() {
    _channel.setMethodCallHandler(null);
    _arrivals.close();
  }
}

final sharedInboxProvider = Provider<SharedInbox>((ref) {
  final inbox = SharedInbox();
  ref.onDispose(inbox.close);
  return inbox;
});

/// A share to send, once the chats are on screen (HomeScreen): maybe
/// while the app is locked or still starting.
class ShareRequest extends Notifier<SharedInBatch?> {
  @override
  SharedInBatch? build() => null;

  void request(SharedInBatch batch) {
    final before = state;
    // Only the newest is sent, as on WhatsApp.
    if (before != null && !identical(before, batch)) {
      unawaited(ref.read(sharedInboxProvider).discard(before));
    }
    state = batch;
  }

  /// The share to send now, which is then no longer asked for.
  SharedInBatch? take() {
    final batch = state;
    if (batch != null) state = null;
    return batch;
  }
}

final shareRequestProvider = NotifierProvider<ShareRequest, SharedInBatch?>(
  ShareRequest.new,
);

/// Takes what other apps share as it comes, for the chat list to ask
/// where to send it. Listened to by AuthGate for as long as the app runs.
///
/// It asks when the app starts (it wasn't listening yet when opened to
/// share) and whenever it comes back to the front: iOS may not have let
/// the share extension open it.
final shareIntakeProvider = Provider<void>((ref) {
  final inbox = ref.watch(sharedInboxProvider);
  Future<void> take() async {
    final batch = await inbox.take();
    if (batch != null && ref.mounted) {
      ref.read(shareRequestProvider.notifier).request(batch);
    }
  }

  final arrivals = inbox.arrivals.listen((_) => take());
  final lifecycle = AppLifecycleListener(onResume: take);
  unawaited(take());
  ref.onDispose(() {
    arrivals.cancel();
    lifecycle.dispose();
  });
});
