import 'package:chat_app/core/media/photo_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

void main() {
  test("Android's Gallery opens the photo picker, not the Files app", () {
    final android = ImagePickerAndroid();
    ImagePickerPlatform.instance = android;
    expect(android.useAndroidPhotoPicker, isFalse); // image_picker's default
    useSystemPhotoPicker();
    expect(android.useAndroidPhotoPicker, isTrue);
  });
}
