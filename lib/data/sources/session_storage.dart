import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../models/models.dart';

/// A signed-in device session, as saved on this device.
class StoredSession {
  final String token;
  final DateTime? expiresAt;
  final int? signalDeviceId;

  /// The last account fetched from the server, shown while offline.
  final Account? account;

  const StoredSession({
    required this.token,
    this.expiresAt,
    this.signalDeviceId,
    this.account,
  });

  bool get isExpired =>
      expiresAt != null && expiresAt!.isBefore(DateTime.now());
}

/// Keeps the session token and the device link key in the Keychain /
/// Keystore, and the per-installation `deviceId` the server identifies this
/// device by. The App PIN lives on the server, never on the phone.
class SessionStorage {
  SessionStorage([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static const _deviceIdKey = 'chatwbee.deviceId';
  static const _tokenKey = 'chatwbee.token';
  static const _expiresAtKey = 'chatwbee.expiresAt';
  static const _signalDeviceIdKey = 'chatwbee.signalDeviceId';
  static const _accountKey = 'chatwbee.account';
  static const _linkKeyKey = 'chatwbee.linkKey';

  /// Left by app versions that kept the PIN on the phone. Deleted with the
  /// session.
  static const _legacyPinKeys = [
    'chatwbee.pinHash',
    'chatwbee.pinSalt',
    'chatwbee.pinFailures',
  ];

  static const _installMarker = '.chatwbee_installed';
  static const _pendingAvatarFile = 'pending_avatar.jpg';

  /// The stable id for this installation. Generated once, then reused on
  /// every sign-in.
  Future<String> deviceId() async {
    final existing = await _storage.read(key: _deviceIdKey);
    if (existing != null) return existing;

    final id = _randomHex(16);
    await _storage.write(key: _deviceIdKey, value: id);
    return id;
  }

  /// iOS keeps Keychain items after the app is deleted. Forget a session
  /// left over from a previous install, so a reinstall signs in again.
  /// [deviceId] is kept, so the server replaces the old device's session
  /// instead of listing a second device.
  Future<void> forgetPreviousInstall() async {
    final marker = File('${(await _supportDir()).path}/$_installMarker');
    if (await marker.exists()) return;
    await clearSession();
    await forgetLinkKey();
    await marker.create(recursive: true);
  }

  Future<StoredSession?> readSession() async {
    final token = await _storage.read(key: _tokenKey);
    if (token == null) return null;

    final expiresAt = await _storage.read(key: _expiresAtKey);
    final signalDeviceId = await _storage.read(key: _signalDeviceIdKey);
    return StoredSession(
      token: token,
      expiresAt: expiresAt == null ? null : DateTime.tryParse(expiresAt),
      signalDeviceId: signalDeviceId == null
          ? null
          : int.tryParse(signalDeviceId),
      account: await _readAccount(),
    );
  }

  Future<void> saveSession(StoredSession session) async {
    await _storage.write(key: _tokenKey, value: session.token);
    await _write(_expiresAtKey, session.expiresAt?.toIso8601String());
    await _write(_signalDeviceIdKey, session.signalDeviceId?.toString());
    if (session.account != null) await saveAccount(session.account!);
  }

  Future<void> saveAccount(Account account) =>
      _storage.write(key: _accountKey, value: jsonEncode(account.toJson()));

  /// Removes the session, but keeps [deviceId] and the link key: after an
  /// expired session the device signs in again as the same device. Logging
  /// out also calls [forgetLinkKey], as the server unlinks the device.
  Future<void> clearSession() async {
    for (final key in [
      _tokenKey,
      _expiresAtKey,
      _signalDeviceIdKey,
      _accountKey,
      ..._legacyPinKeys,
    ]) {
      await _storage.delete(key: key);
    }
    await clearPendingAvatar();
  }

  /// The X25519 private key (32 bytes) this device last asked to be linked
  /// with. The primary seals the history keyring to it, now and whenever
  /// the history key changes, so it is kept until logout.
  Future<Uint8List?> readLinkPrivateKey() async {
    final value = await _storage.read(key: _linkKeyKey);
    return value == null ? null : base64Decode(value);
  }

  Future<void> saveLinkPrivateKey(List<int> privateKey) =>
      _storage.write(key: _linkKeyKey, value: base64Encode(privateKey));

  Future<void> forgetLinkKey() => _storage.delete(key: _linkKeyKey);

  /// A sign-up selfie waiting to be uploaded. The API only accepts profile
  /// photos from approved accounts.
  Future<Uint8List?> readPendingAvatar() async {
    final file = await _pendingAvatar();
    return await file.exists() ? file.readAsBytes() : null;
  }

  Future<void> savePendingAvatar(Uint8List bytes) async {
    final file = await _pendingAvatar();
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
  }

  Future<void> clearPendingAvatar() async {
    final file = await _pendingAvatar();
    if (await file.exists()) await file.delete();
  }

  Future<Account?> _readAccount() async {
    final json = await _storage.read(key: _accountKey);
    if (json == null) return null;
    try {
      return Account.fromJson(jsonDecode(json) as Map<String, dynamic>);
    } on Object {
      return null;
    }
  }

  Future<void> _write(String key, String? value) => value == null
      ? _storage.delete(key: key)
      : _storage.write(key: key, value: value);

  Future<File> _pendingAvatar() async =>
      File('${(await _supportDir()).path}/$_pendingAvatarFile');

  Future<Directory> _supportDir() => getApplicationSupportDirectory();

  static String _randomHex(int bytes) {
    final random = Random.secure();
    return List.generate(
      bytes,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }
}
