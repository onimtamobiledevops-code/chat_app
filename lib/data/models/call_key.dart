import 'dart:convert';
import 'dart:math';

import '../../core/utils/ids.dart';

final _random = Random.secure();

/// The key one call's audio and video are encrypted with (MOBILE_INTEGRATION
/// §11 "Encrypting call media"). Whoever starts the call makes it, and it
/// goes to the others as a normal encrypted chat message, which the app
/// doesn't show.
class CallKey {
  final String callId;

  /// 32 random bytes in base64. LiveKit's shared key is this text itself,
  /// not the bytes.
  final String secret;

  const CallKey({required this.callId, required this.secret});

  factory CallKey.create(String callId) => CallKey(
    callId: callId,
    secret: base64Encode(List.generate(32, (_) => _random.nextInt(256))),
  );

  /// What the message says where it isn't hidden: on ChatWBee Web, and in
  /// older versions of the app.
  static const text = '🔒 Encrypted call';

  /// What the chat list says while it's the last message.
  static const preview = '📞 Call';

  static const _field = 'callKey';

  /// The message's payload: `{"text": …, "callKey": {"callId", "key"}}`.
  Map<String, dynamic> toPayload() => {
    'text': text,
    _field: {'callId': callId, 'key': secret},
  };

  /// Also without a key the app can read, by its text alone, as ChatWBee
  /// Web tells: it isn't for the user either way.
  static bool isIn(Map<String, dynamic>? payload) =>
      fromPayload(payload) != null ||
      payload?['text'] == text && payload?['attachment'] == null;

  /// `null` for any other message.
  static CallKey? fromPayload(Map<String, dynamic>? payload) =>
      switch (payload?[_field]) {
        {'callId': final String callId, 'key': final String key}
            when callId.isNotEmpty && key.isNotEmpty =>
          CallKey(callId: callId, secret: key),
        _ => null,
      };

  /// The id of the message bringing the key of [callId] to [chatId], so
  /// that a phone joining the call can ask for that message.
  static String messageIdFor(String callId, String chatId) =>
      uuidOf('ChatWBee call key v1|$callId|$chatId');
}
