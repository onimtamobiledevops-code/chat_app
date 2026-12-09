import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/media/gallery_saver.dart';

/// Saves [file], a photo or a [video], to the phone's gallery and says how
/// it went. Asking for access is a dialog over the app, which doesn't hide
/// it, so the app doesn't lock meanwhile.
Future<void> saveToGallery(
  WidgetRef ref,
  BuildContext context,
  Future<File> file, {
  required bool video,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final saver = ref.read(gallerySaverProvider);
  String said;
  try {
    await saver.save(await file, video: video);
    said = video ? 'Video saved to the gallery' : 'Photo saved to the gallery';
  } on Object catch (e) {
    said = e.toString();
  }
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(said)));
}

/// The "Save to gallery" button of the photo and video viewers.
class SaveToGalleryButton extends ConsumerStatefulWidget {
  /// The file to save, opened when the button is pressed.
  final Future<File> Function(WidgetRef ref) file;
  final bool video;

  const SaveToGalleryButton({
    super.key,
    required this.file,
    required this.video,
  });

  @override
  ConsumerState<SaveToGalleryButton> createState() =>
      _SaveToGalleryButtonState();
}

class _SaveToGalleryButtonState extends ConsumerState<SaveToGalleryButton> {
  bool _saving = false;

  Future<void> _save() async {
    setState(() => _saving = true);
    await saveToGallery(ref, context, widget.file(ref), video: widget.video);
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Save to gallery',
    color: Colors.white,
    onPressed: _saving ? null : _save,
    icon: _saving
        ? const SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: Colors.white,
            ),
          )
        : const Icon(Icons.download_rounded),
  );
}
