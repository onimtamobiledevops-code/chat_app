import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../data/models/call_key.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/chat_repository.dart';

/// Sends calls' media keys to the people on them, and finds the key of a
/// call to join, in the chats' encrypted messages.
class CallKeys {
  CallKeys(this._chats);

  final ChatRepository _chats;

  static const askEvery = Duration(seconds: 1);

  /// The key is sent as the call starts ringing: by now it won't come, e.g.
  /// as the caller's app is too old to send one.
  static const giveUpAfter = Duration(seconds: 10);

  static const _tries = 3;

  /// Sends [key] to everyone in [chatId], again if the connection fails.
  Future<void> share(String chatId, CallKey key) async {
    for (var attempt = 1; ; attempt++) {
      try {
        return await _chats.sendCallKey(chatId, key);
      } on ApiException catch (e) {
        final status = e.statusCode;
        final refused = status != null && status < 500;
        if (refused || attempt == _tries) rethrow;
        debugPrint('Call key not sent yet: $e');
      }
      await Future<void>.delayed(askEvery);
    }
  }

  /// Sends [key] to [userId], who isn't in the call's chat.
  Future<void> shareWith(String userId, CallKey key) async =>
      share(await _chats.openChat(userId), key);

  /// The key of [callId], waiting for it if it isn't here yet; `null` if it
  /// doesn't come, or once [isWanted] says no. [chatId]: the call's chat.
  Future<CallKey?> find(
    String callId, {
    required String? chatId,
    required bool Function() isWanted,
  }) async {
    final until = clock.now().add(giveUpAfter);
    while (isWanted()) {
      try {
        final key = await _ask(callId, chatId);
        if (key != null) return key;
      } on Object catch (e) {
        debugPrint('Call key not found yet: $e');
      }
      if (!clock.now().isBefore(until)) return null;
      await Future<void>.delayed(askEvery);
    }
    return null;
  }

  Future<CallKey?> _ask(String callId, String? chatId) async {
    if (chatId != null) {
      Message? message;
      try {
        message = await _chats.fetchMessage(
          chatId,
          CallKey.messageIdFor(callId, chatId),
        );
      } on ApiException catch (e) {
        // Not the user's chat: someone rang them into the call.
        if (e.changesAuthState || e.statusCode != 403) rethrow;
      }
      final key = _keyIn(message, callId, chatId);
      if (key != null) return key;
    }
    // Then that person sent it to their own chat with the user.
    for (final chat in await _chats.fetchChats()) {
      final key = _keyIn(chat.lastMessage, callId, chat.id);
      if (key != null) return key;
    }
    return null;
  }

  CallKey? _keyIn(Message? message, String callId, String chatId) {
    final key = message?.callKey;
    if (message == null || key == null || key.callId != callId) return null;
    if (!message.isMe) unawaited(seen(chatId, message.id));
    return key;
  }

  /// A key isn't a message to the user: it doesn't count as unread.
  Future<void> seen(String chatId, String messageId) async {
    try {
      await _chats.markRead(chatId, [messageId]);
    } on Object catch (e) {
      debugPrint('Call key not marked read: $e');
    }
  }
}

final callKeysProvider = Provider<CallKeys>(
  (ref) => CallKeys(ref.watch(chatRepositoryProvider)),
);
