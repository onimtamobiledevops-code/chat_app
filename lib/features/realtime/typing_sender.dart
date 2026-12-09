import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/repositories/chat_repository.dart';

/// Tells a chat's other members that this user is typing, as
/// MOBILE_INTEGRATION §13 asks: `true` at most every [every] while keys are
/// pressed, and `false` once the message is sent, the box is emptied,
/// nothing has been typed for [idle], the chat is left, or the app goes to
/// the background (before it locks).
class TypingSender {
  TypingSender(this._send);

  final Future<void> Function(String chatId, bool isTyping) _send;

  static const every = Duration(seconds: 3);
  static const idle = Duration(seconds: 4);

  /// The chat shown as typing in, and when `true` was last sent there.
  String? _chatId;
  DateTime? _lastSent;
  Timer? _idle;

  /// The text in [chatId]'s box changed.
  void onTextChanged(String chatId, String text) {
    if (_chatId != null && _chatId != chatId) unawaited(stop());
    if (text.trim().isEmpty) {
      unawaited(stop());
      return;
    }
    _chatId = chatId;
    final now = clock.now();
    final last = _lastSent;
    if (last == null || now.difference(last) >= every) {
      _lastSent = now;
      unawaited(_tell(chatId, true));
    }
    _idle?.cancel();
    _idle = Timer(idle, () => unawaited(stop()));
  }

  /// Sends `false` if the user is shown as typing. Done once it's sent.
  Future<void> stop() async {
    _idle?.cancel();
    _idle = null;
    final chatId = _chatId;
    final wasTyping = _lastSent != null;
    _chatId = null;
    _lastSent = null;
    if (chatId != null && wasTyping) await _tell(chatId, false);
  }

  Future<void> _tell(String chatId, bool isTyping) async {
    try {
      await _send(chatId, isTyping);
    } on Object catch (e) {
      // Not worth showing or trying again.
      debugPrint('Typing update failed: $e');
    }
  }

  void dispose() => _idle?.cancel();
}

/// One for the app: only the open chat's box is typed in.
final typingSenderProvider = Provider<TypingSender>((ref) {
  final sender = TypingSender(
    (chatId, isTyping) =>
        ref.read(chatRepositoryProvider).setTyping(chatId, isTyping),
  );
  ref.onDispose(sender.dispose);
  return sender;
});
