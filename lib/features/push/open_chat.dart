import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A chat to open once the chats are on screen: the user tapped its
/// notification, maybe while the app was locked or closed.
class OpenChatRequest extends Notifier<String?> {
  @override
  String? build() => null;

  void request(String chatId) => state = chatId;

  /// The chat to open now, which is then no longer asked for.
  String? take() {
    final chatId = state;
    if (chatId != null) state = null;
    return chatId;
  }
}

final openChatRequestProvider = NotifierProvider<OpenChatRequest, String?>(
  OpenChatRequest.new,
);
