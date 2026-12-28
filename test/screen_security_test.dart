import 'package:chat_app/core/utils/screen_security.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('chatwbee/screen_security');
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    test('${platform.name}: the screen is secured, then not', () async {
      debugDefaultTargetPlatformOverride = platform;
      final security = ScreenSecurity();
      await security.secure(true);
      await security.secure(false);
      expect(calls.map((c) => '${c.method} ${c.arguments}'), [
        'secure true',
        'secure false',
      ]);
    });
  }

  test('elsewhere there is nothing to secure', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await ScreenSecurity().secure(true);
    expect(calls, isEmpty);
  });
}
