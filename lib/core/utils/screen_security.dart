import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// While a view once message is open (MOBILE_INTEGRATION §8 "View once"):
/// a secure screen, which screenshots and recordings show black; on
/// iPhone also word of the screen being recorded, mirrored or shared, to
/// hide it meanwhile.
class ScreenSecurity {
  static const _channel = MethodChannel('chatwbee/screen_security');

  final _changes = StreamController<bool>.broadcast();
  bool _listening = false;

  /// Android and iPhone: turns the secure screen on or off.
  Future<void> secure(bool on) async {
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('secure', on);
    } on Object catch (e) {
      debugPrint('The secure window was not ${on ? 'set' : 'cleared'}: $e');
    }
  }

  /// iPhone: whether the screen is being recorded or shared, now and each
  /// time that changes. Elsewhere: nothing.
  Stream<bool> captured() async* {
    if (defaultTargetPlatform != TargetPlatform.iOS) return;
    if (!_listening) {
      _listening = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'capturedChanged') {
          _changes.add(call.arguments == true);
        }
      });
    }
    var now = false;
    try {
      now = await _channel.invokeMethod<bool>('isCaptured') ?? false;
    } on Object catch (e) {
      debugPrint('Screen recording not known: $e');
    }
    yield now;
    yield* _changes.stream;
  }
}

final screenSecurityProvider = Provider<ScreenSecurity>(
  (ref) => ScreenSecurity(),
);
