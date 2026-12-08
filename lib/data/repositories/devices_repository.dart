import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../models/models.dart';

/// A link QR code read on the primary: `chatwbee://link?v=1&id=…&key=…`.
class LinkQrCode {
  final String linkId;

  /// The new device's X25519 link key (32 bytes), from the QR code itself.
  final Uint8List publicKey;

  const LinkQrCode(this.linkId, this.publicKey);

  /// `null` if [text] isn't a ChatWBee link code.
  static LinkQrCode? parse(String text) {
    final uri = Uri.tryParse(text.trim());
    if (uri == null || uri.scheme != 'chatwbee' || uri.host != 'link') {
      return null;
    }
    final id = uri.queryParameters['id'];
    final key = uri.queryParameters['key'];
    if (id == null || id.isEmpty || key == null) return null;
    try {
      final bytes = base64Url.decode(base64Url.normalize(key));
      return bytes.length == 32 ? LinkQrCode(id, bytes) : null;
    } on FormatException {
      return null;
    }
  }

  /// Whether the server's copy of the key is exactly the QR code's key.
  bool matches(String serverKey) {
    try {
      return listEquals(base64Decode(serverKey), publicKey);
    } on FormatException {
      return false;
    }
  }
}

/// The signed-in user's devices, linking and push tokens
/// (MOBILE_INTEGRATION §4).
class DevicesRepository {
  DevicesRepository(this._api);

  final ApiClient _api;

  /// Primary first. `isCurrent` marks this device. Devices that logged out
  /// are listed too, with `signedOut`.
  Future<List<DeviceInfo>> devices() async {
    final body = await _api.get('/devices');
    return [
      for (final device in body['devices'] as List? ?? const [])
        DeviceInfo.fromJson((device as Map).cast()),
    ];
  }

  /// Signs a device out; it stays listed as logged out. Called again for
  /// a device that's logged out, takes it off the list. Only the primary
  /// can remove other devices.
  Future<void> remove(String deviceId) =>
      _api.delete('/devices/${pathSegment(deviceId)}');

  /// The request behind a scanned QR code.
  Future<LinkRequest> linkRequest(String linkId) async => LinkRequest.fromJson(
    await _api.get('/devices/link/${pathSegment(linkId)}'),
  );

  /// Links the device. [keyring] is the history keyring sealed to the QR
  /// code's key, required once history is set up.
  Future<DeviceInfo?> approve(
    LinkQrCode code, {
    Map<String, dynamic>? keyring,
  }) async {
    final body = await _api.post(
      '/devices/link/${pathSegment(code.linkId)}/approve',
      body: {'publicKey': base64Encode(code.publicKey), 'keyring': ?keyring},
    );
    final device = body['device'] as Map?;
    return device == null
        ? null
        : DeviceInfo.fromJson({'deviceId': '', ...device.cast()});
  }

  Future<void> reject(String linkId) =>
      _api.post('/devices/link/${pathSegment(linkId)}/reject');

  /// Where the server sends this device's pushes.
  Future<void> setFcmToken(String token) =>
      _api.put('/devices/me/fcm-token', body: {'fcmToken': token});

  /// iOS: where the server sends this device's PushKit (CallKit) pushes.
  Future<void> setVoipToken(String token) =>
      _api.put('/devices/me/voip-token', body: {'voipToken': token});
}

final devicesRepositoryProvider = Provider<DevicesRepository>(
  (ref) => DevicesRepository(ref.watch(apiClientProvider)),
);
