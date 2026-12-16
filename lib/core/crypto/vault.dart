import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import 'history_crypto.dart';

/// Somewhere to keep one JSON object safe on the phone.
abstract class JsonVault {
  Future<Map<String, dynamic>> read();

  Future<void> write(Map<String, dynamic> json);

  Future<void> delete();
}

/// A JSON object in a file in the app's support directory, encrypted with
/// AES-256-GCM under a random key kept in the Keychain / Keystore. Signal
/// sessions and decrypted messages are too big and too busy for the
/// Keychain itself.
class EncryptedFileVault implements JsonVault {
  EncryptedFileVault(
    this.name, {
    FlutterSecureStorage? secureStorage,
    Future<Directory> Function()? folder,
  }) : _secureStorage = secureStorage ?? const FlutterSecureStorage(),
       _folder = folder ?? getApplicationSupportDirectory;

  final String name;
  final Future<Directory> Function() _folder;
  final FlutterSecureStorage _secureStorage;

  static final _aes = AesGcm.with256bits();

  String get _keyName => 'chatwbee.vault.$name';

  Future<File> get _file async => File('${(await _folder()).path}/$name.vault');

  Future<SecretKey> _key({required bool create}) async {
    final existing = await _secureStorage.read(key: _keyName);
    if (existing != null) return SecretKey(base64Decode(existing));
    if (!create) throw StateError('No vault key');
    final key = randomBytes(32);
    await _secureStorage.write(key: _keyName, value: base64Encode(key));
    return SecretKey(key);
  }

  @override
  Future<Map<String, dynamic>> read() async {
    final file = await _file;
    if (!await file.exists()) return {};
    try {
      final bytes = await file.readAsBytes();
      final plain = await _aes.decrypt(
        SecretBox.fromConcatenation(bytes, nonceLength: 12, macLength: 16),
        secretKey: await _key(create: false),
      );
      return jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
    } on Object {
      // The key is gone (e.g. restored onto another phone): start empty.
      return {};
    }
  }

  @override
  Future<void> write(Map<String, dynamic> json) async {
    final box = await _aes.encrypt(
      utf8.encode(jsonEncode(json)),
      secretKey: await _key(create: true),
    );
    final file = await _file;
    await file.parent.create(recursive: true);
    // Write then rename, so a crash never leaves half a file. A name of
    // its own, so a write from another isolate (a push that arrived while
    // the app was closed) can't mix into this one.
    final temp = File(
      '${file.path}.${base64Url.encode(randomBytes(6)).replaceAll('=', '')}.tmp',
    );
    await temp.writeAsBytes(box.concatenation(), flush: true);
    await temp.rename(file.path);
  }

  @override
  Future<void> delete() async {
    final file = await _file;
    if (await file.exists()) await file.delete();
    await _secureStorage.delete(key: _keyName);
  }
}

/// For tests.
class MemoryVault implements JsonVault {
  Map<String, dynamic> data = {};

  @override
  Future<Map<String, dynamic>> read() async =>
      jsonDecode(jsonEncode(data)) as Map<String, dynamic>;

  @override
  Future<void> write(Map<String, dynamic> json) async =>
      data = jsonDecode(jsonEncode(json)) as Map<String, dynamic>;

  @override
  Future<void> delete() async => data = {};
}

/// Runs async jobs one at a time, so two of them never interleave on the
/// same Signal session.
class SerialQueue {
  Future<void> _last = Future.value();

  Future<T> run<T>(Future<T> Function() job) {
    final result = _last.then((_) => job());
    _last = result.then<void>((_) {}, onError: (_) {});
    return result;
  }
}
