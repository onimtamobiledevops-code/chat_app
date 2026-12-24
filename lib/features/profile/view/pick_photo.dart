import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../shared/widgets/crop_photo_screen.dart';
import '../../auth/providers/auth_provider.dart';

/// A new profile or group photo, as on WhatsApp: "Camera" or "Gallery"
/// under [title], then cropped to the round window. A 640-pixel square
/// JPEG, or `null` if the user changed their mind. What goes wrong on the
/// way is shown here.
Future<Uint8List?> pickCroppedPhoto(
  BuildContext context,
  WidgetRef ref, {
  required String title,
}) async {
  void show(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  final source = await choosePhotoSource(context, title: title);
  if (source == null || !context.mounted) return null;
  final XFile? picked;
  try {
    // The camera and the photo picker take the app to the background:
    // don't lock.
    picked = await ref
        .read(authProvider.notifier)
        .keepUnlockedWhile(
          () => ImagePicker().pickImage(
            source: source == PhotoSource.camera
                ? ImageSource.camera
                : ImageSource.gallery,
            preferredCameraDevice: CameraDevice.front,
            // Room to zoom in on, before it's cropped down.
            maxWidth: 2048,
            maxHeight: 2048,
            imageQuality: 95,
          ),
        );
  } on PlatformException catch (e) {
    if (context.mounted) {
      show(
        e.code == 'camera_access_denied'
            ? "Allow ChatWBee to use the camera in your phone's Settings."
            : e.code == 'photo_access_denied'
            ? "Allow ChatWBee to see your photos in your phone's Settings."
            : e.message ?? "The photo couldn't be taken.",
      );
    }
    return null;
  }
  if (picked == null || !context.mounted) return null;
  final Uint8List bytes;
  try {
    bytes = await picked.readAsBytes();
  } on Object catch (e) {
    if (context.mounted) show(e.toString());
    return null;
  }
  if (!context.mounted) return null;
  return CropPhotoScreen.open(context, bytes);
}
