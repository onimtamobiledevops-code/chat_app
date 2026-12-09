import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

/// Android: the "Gallery" pickers open the phone's photo picker, a grid of
/// its photos and videos. Without this image_picker opens the Files app,
/// which lists every file the phone has.
///
/// Before any image_picker call.
void useSystemPhotoPicker() {
  final picker = ImagePickerPlatform.instance;
  if (picker is ImagePickerAndroid) picker.useAndroidPhotoPicker = true;
}
