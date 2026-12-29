import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:libsignal_protocol_dart/libsignal_protocol_dart.dart';

import '../../core/crypto/background_crypto_lock.dart';
import '../../core/crypto/e2ee_store.dart';
import '../../core/crypto/history_crypto.dart';
import '../../core/crypto/push_keys.dart';
import '../../core/crypto/vault.dart';
import '../../core/network/api_client.dart';
import '../models/models.dart';
import '../sources/session_storage.dart';
import 'auth_repository.dart';

/// A problem to show the user, from the encryption or history steps.
class E2eeException implements Exception {
  final String message;

  /// The server's reason, e.g. `no_backup`.
  final String? code;

  /// `recovery_temporarily_blocked`: when the code can be tried again.
  final DateTime? retryAt;

  const E2eeException(this.message, {this.code, this.retryAt});

  @override
  String toString() => message;
}

/// What the app must do after unlocking, before the chat list
/// (MOBILE_INTEGRATION §5.9 "What to do after unlock").
sealed class E2eeState {
  const E2eeState();
}

/// Keys are uploaded and history is in order.
class E2eeReady extends E2eeState {
  /// A linked device whose keyring is out of date: new messages still
  /// arrive, but their history copies can't be read until it is linked
  /// again.
  final bool relinkNeeded;

  const E2eeReady({this.relinkNeeded = false});
}

/// The primary must show a new recovery code and set history up.
class E2eeNeedsRecoverySetup extends E2eeState {
  const E2eeNeedsRecoverySetup();
}

/// The primary has lost its keyring (e.g. reinstalled): the recovery code
/// opens the backup, or the user starts over.
class E2eeNeedsRecoveryCode extends E2eeState {
  const E2eeNeedsRecoveryCode();
}

/// `GET /history`.
class HistoryStatus {
  final bool setUp;
  final int? currentKeyVersion;
  final bool rotationNeeded;
  final bool backupExists;

  /// When the recovery backup last changed.
  final DateTime? backupUpdatedAt;
  final List<int> keyVersions;
  final bool keyringUpToDate;

  const HistoryStatus({
    required this.setUp,
    this.currentKeyVersion,
    this.rotationNeeded = false,
    this.backupExists = false,
    this.backupUpdatedAt,
    this.keyVersions = const [],
    this.keyringUpToDate = true,
  });

  factory HistoryStatus.fromJson(Map<String, dynamic> json) => HistoryStatus(
    setUp: json['setUp'] == true,
    currentKeyVersion: (json['currentKeyVersion'] as num?)?.toInt(),
    rotationNeeded: json['rotationNeeded'] == true,
    backupExists: (json['backup'] as Map?)?['exists'] == true,
    backupUpdatedAt: DateTime.tryParse(
      (json['backup'] as Map?)?['updatedAt'] as String? ?? '',
    ),
    keyVersions: [
      for (final key in json['keys'] as List? ?? const [])
        ((key as Map)['keyVersion'] as num).toInt(),
    ],
    keyringUpToDate: (json['device'] as Map?)?['keyringUpToDate'] != false,
  );

  int? get highestKeyVersion =>
      keyVersions.isEmpty ? null : keyVersions.reduce(max);

  /// Always the highest version so far + 1.
  int get nextKeyVersion => (highestKeyVersion ?? 0) + 1;
}

/// What the primary keeps through a logout, so logging in again on the
/// same phone needs no recovery code (MOBILE_INTEGRATION §3 "Keep the
/// history keyring on the primary").
class _KeptKeyring {
  final Map<int, Uint8List> keys;
  final Uint8List backupPublicKey;

  /// The backup's `updatedAt` just before logging out: if it changed since
  /// (e.g. another phone restored the account), the keyring is stale.
  final DateTime backupUpdatedAt;

  const _KeptKeyring(this.keys, this.backupPublicKey, this.backupUpdatedAt);

  static _KeptKeyring? fromJson(Object? json) {
    if (json is! Map) return null;
    try {
      return _KeptKeyring(
        {
          for (final entry in (json['keys'] as Map).entries)
            int.parse(entry.key as String): base64Decode(entry.value as String),
        },
        base64Decode(json['backupPublicKey'] as String),
        DateTime.parse(json['backupUpdatedAt'] as String),
      );
    } on Object {
      return null;
    }
  }

  Map<String, dynamic> toJson() => {
    'keys': {
      for (final entry in keys.entries)
        '${entry.key}': base64Encode(entry.value),
    },
    'backupPublicKey': base64Encode(backupPublicKey),
    'backupUpdatedAt': backupUpdatedAt.toUtc().toIso8601String(),
  };
}

/// A device a chat's messages are encrypted for.
class DeviceAddress {
  final String userId;
  final int signalDeviceId;
  final int? registrationId;

  const DeviceAddress(this.userId, this.signalDeviceId, [this.registrationId]);

  factory DeviceAddress.fromJson(Map<String, dynamic> json) => DeviceAddress(
    json['userId'] as String,
    (json['signalDeviceId'] as num).toInt(),
    (json['registrationId'] as num?)?.toInt(),
  );

  SignalProtocolAddress get address =>
      SignalProtocolAddress(userId, signalDeviceId);
}

class _ChatDevices {
  final List<DeviceAddress> devices;
  final List<HistoryKey> historyKeys;

  const _ChatDevices(this.devices, this.historyKeys);
}

/// The server's answer to a sent message.
class SentMessage {
  final String messageId;
  final int? cursor;
  final DateTime time;

  /// When it disappears, if the server said: see [saysExpiry].
  final DateTime? expiresAt;

  /// The server's answer had `expiresAt`, even `null`: it knows best
  /// whether the chat's disappearing messages are on.
  final bool saysExpiry;

  const SentMessage(
    this.messageId,
    this.cursor,
    this.time, {
    this.expiresAt,
    this.saysExpiry = false,
  });
}

/// End-to-end encryption (MOBILE_INTEGRATION §5): this device's Signal keys,
/// sessions with other devices, message history and the recovery code.
/// The server only ever sees public keys and ciphertext.
class E2eeRepository {
  E2eeRepository({
    required ApiClient api,
    required SessionStorage sessionStorage,
    JsonVault? storeVault,
    JsonVault? cacheVault,
    JsonVault? keptKeyringVault,
    JsonVault? pushVault,
    Future<void> Function()? waitForOtherIsolate,
  }) : _api = api,
       _sessionStorage = sessionStorage,
       _storeVault = storeVault ?? EncryptedFileVault('e2ee'),
       _cacheVault = cacheVault ?? EncryptedFileVault('messages'),
       _keptVault = keptKeyringVault ?? EncryptedFileVault('kept-keyring'),
       _pushVault = pushVault ?? pushKeysVault(),
       _waitForOtherIsolate = waitForOtherIsolate;

  final ApiClient _api;
  final SessionStorage _sessionStorage;
  final JsonVault _storeVault;
  final JsonVault _cacheVault;

  /// The primary's keyring kept through a logout, by user id. Not wiped
  /// with the rest on logout.
  final JsonVault _keptVault;

  /// What notifications need, where an iPhone reads it from.
  final JsonVault? _pushVault;

  /// Before the first read: e.g. while FCM's isolate decrypts a push
  /// (BackgroundCryptoLock).
  final Future<void> Function()? _waitForOtherIsolate;

  final _codeChanged = StreamController<void>.broadcast();

  /// When each contact's security code changed, by user id: now, and after
  /// each change (MOBILE_INTEGRATION §5.7).
  Stream<Map<String, List<DateTime>>> codeChanges() => Stream.multi((out) {
    Future<void> tell() async {
      final changes = (await _openStore()).codeChanges;
      if (!out.isClosed) out.add(changes);
    }

    final changed = _codeChanged.stream.listen((_) => tell());
    out.onCancel = changed.cancel;
    unawaited(tell());
  });

  /// Signal sessions must never be used by two jobs at once.
  final _queue = SerialQueue();
  Future<E2eeStore>? _store;
  Future<MessageCache>? _cache;
  final _chatDevices = <String, _ChatDevices>{};

  /// The most a message's payload can be, in UTF-8 bytes: its envelopes
  /// and history copy, encrypted and in base64, must stay under the
  /// server's 256 KB (MOBILE_INTEGRATION §14).
  static const maxPayloadBytes = 180000;

  static const _preKeyBatch = 100;
  static const _refillBelow = 20;
  static const _signedPreKeyMaxAge = Duration(days: 7);
  static const _keepSignedPreKeys = 3;

  Future<E2eeStore> _openStore() => _store ??= () async {
    await _waitForOtherIsolate?.call();
    final store = await E2eeStore.open(_storeVault, pushVault: _pushVault);
    return store
      ..onCodeChanged = () {
        // The history keys remembered with them are signed by the old
        // identity, and wouldn't pass the check any more.
        _chatDevices.clear();
        _codeChanged.add(null);
      };
  }();

  Future<MessageCache> _openCache() => _cache ??= () async {
    await _waitForOtherIsolate?.call();
    return MessageCache.open(_cacheVault);
  }();

  /// Saves the decrypted messages now, e.g. before a push's isolate ends.
  Future<void> flush() => _queue.run(() async => (await _openCache()).flush());

  /// The store for [userId]'s account, wiping another account's.
  Future<E2eeStore> _storeFor(String userId) async {
    final store = await _openStore();
    if (store.ownerUserId != userId) {
      if (store.ownerUserId != null) {
        await store.wipe();
        await (await _openCache()).wipe();
      }
      store.ownerUserId = userId;
      await store.save();
    }
    return store;
  }

  /// Whether this phone already has keys on the server for [userId], so
  /// the app can open offline.
  Future<bool> isSetUp(String userId) async {
    final store = await _openStore();
    return store.ownerUserId == userId &&
        store.hasIdentity &&
        store.keysUploaded;
  }

  /// Forgets the history keyring and backup key after the account started
  /// over (`POST /history/reset`): old messages can't be read any more.
  Future<void> forgetHistory(String userId) => _queue.run(() async {
    final store = await _storeFor(userId);
    store.historyKeys.clear();
    store.backupPublicKey = null;
    store.linkedDevices.clear();
    await store.save();
    await _forgetKept(userId);
  });

  /// Forgets every key, session and decrypted message: on logout. The
  /// keyring the primary kept for logging in again stays (see
  /// [keepKeyringThroughLogout]).
  Future<void> wipe() => _queue.run(() async {
    _chatDevices.clear();
    await (await _openStore()).wipe();
    await (await _openCache()).wipe();
  });

  // ─────────────────────── Logging out and in again ───────────────────────

  /// Just before logging out (MOBILE_INTEGRATION §3 "Keep the history
  /// keyring on the primary"): the primary keeps its keyring, the backup's
  /// public key and when the backup last changed, so logging in again on
  /// this phone needs no recovery code. A linked device's keyring goes: it
  /// gets it again when it's linked again.
  Future<void> keepKeyringThroughLogout(Account account) =>
      _queue.run(() async {
        final userId = account.user.id;
        if (account.device.role == DeviceRole.linked) {
          await _forgetKept(userId);
          return;
        }
        if (account.device.role != DeviceRole.primary) return;
        final store = await _openStore();
        final backupKey = store.backupPublicKey;
        if (store.ownerUserId != userId ||
            store.historyKeys.isEmpty ||
            backupKey == null) {
          return;
        }
        final updatedAt = (await _historyStatus()).backupUpdatedAt;
        if (updatedAt == null) return;
        final kept = await _keptVault.read();
        kept[userId] = _KeptKeyring(
          Map.of(store.historyKeys),
          backupKey,
          updatedAt,
        ).toJson();
        await _keptVault.write(kept);
      });

  /// Forgets the keyring kept for logging in again: [userId]'s, or every
  /// account's ("Log out and erase this phone").
  Future<void> forgetKeptKeyrings({String? userId}) => _queue.run(
    () => userId == null ? _keptVault.delete() : _forgetKept(userId),
  );

  Future<void> _forgetKept(String userId) async {
    final kept = await _keptVault.read();
    if (kept.remove(userId) == null) return;
    await (kept.isEmpty ? _keptVault.delete() : _keptVault.write(kept));
  }

  /// Logging in again on the phone that logged out as the primary
  /// (MOBILE_INTEGRATION §5.9 "Signing in again with a saved keyring"):
  /// a kept keyring that's still current goes back into the store, and
  /// history carries on with a new key version, as after a restore.
  /// Otherwise it's forgotten, and the recovery code is needed.
  Future<void> _useKeptKeyring(
    E2eeStore store,
    String userId,
    HistoryStatus status,
  ) async {
    final kept = _KeptKeyring.fromJson((await _keptVault.read())[userId]);
    if (kept == null) return;
    final highest = status.highestKeyVersion;
    final updatedAt = status.backupUpdatedAt;
    final current =
        highest != null &&
        kept.keys.containsKey(highest) &&
        updatedAt != null &&
        updatedAt.isAtSameMomentAs(kept.backupUpdatedAt);
    if (current) {
      store.historyKeys.addAll(kept.keys);
      store.backupPublicKey = kept.backupPublicKey;
      // Devices linked before are linked again from here.
      store.linkedDevices.clear();
      await store.save();
    }
    await _forgetKept(userId);
  }

  // ─────────────────────────── After unlock ───────────────────────────

  /// Uploads or tops up this device's keys, then puts history in order
  /// (sets up, rotates or fetches the keyring), and says what the user
  /// must do next, if anything.
  Future<E2eeState> bootstrap(Account account) => _queue.run(() async {
    final store = await _storeFor(account.user.id);
    await _ensureKeys(store);
    return _checkHistory(store, account);
  });

  Future<void> _ensureKeys(E2eeStore store) async {
    if (!store.hasIdentity) {
      store.setIdentity(
        generateIdentityKeyPair(),
        generateRegistrationId(false),
      );
      await store.save();
    }

    final counts = await _api.get('/keys/count');
    // `device.hasKeys` only comes with sign-in, so ask the server.
    final onServer = counts['signedPreKeyId'] != null;
    if (!store.keysUploaded || !onServer) {
      final signed = await _newSignedPreKey(store);
      final preKeys = await _newPreKeys(store);
      await _api.put(
        '/keys',
        body: {
          'registrationId': store.registrationId,
          'identityKey': base64Encode(
            store.identityKeyPair.getPublicKey().serialize(),
          ),
          'signedPreKey': _signedPreKeyJson(signed),
          'preKeys': [for (final key in preKeys) _preKeyJson(key)],
        },
      );
      store.keysUploaded = true;
      await store.save();
      return;
    }

    if (((counts['preKeys'] as num?) ?? 0) < _refillBelow) {
      final preKeys = await _newPreKeys(store);
      await _api.put(
        '/keys',
        body: {
          'preKeys': [for (final key in preKeys) _preKeyJson(key)],
        },
      );
    }
    final created = store.signedPreKeyCreatedAt;
    if (created == null ||
        DateTime.now().difference(created) > _signedPreKeyMaxAge) {
      final signed = await _newSignedPreKey(store);
      await _api.put(
        '/keys',
        body: {'signedPreKey': _signedPreKeyJson(signed)},
      );
    }
  }

  Future<List<PreKeyRecord>> _newPreKeys(E2eeStore store) async {
    final records = generatePreKeys(store.nextPreKeyId, _preKeyBatch);
    for (final record in records) {
      await store.storePreKey(record.id, record);
    }
    store.nextPreKeyId = (records.last.id % (maxValue - 1)) + 1;
    await store.save();
    return records;
  }

  Future<SignedPreKeyRecord> _newSignedPreKey(E2eeStore store) async {
    final record = generateSignedPreKey(
      store.identityKeyPair,
      store.nextSignedPreKeyId,
    );
    await store.storeSignedPreKey(record.id, record);
    store
      ..currentSignedPreKeyId = record.id
      ..signedPreKeyCreatedAt = DateTime.now()
      ..nextSignedPreKeyId = (record.id % (maxValue - 1)) + 1;
    // Keep a few old ones for messages already on their way.
    final old = store.signedPreKeyRecords.toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    for (final stale in old.skip(_keepSignedPreKeys)) {
      await store.removeSignedPreKey(stale.id);
    }
    await store.save();
    return record;
  }

  static Map<String, dynamic> _preKeyJson(PreKeyRecord record) => {
    'keyId': record.id,
    'publicKey': base64Encode(record.getKeyPair().publicKey.serialize()),
  };

  static Map<String, dynamic> _signedPreKeyJson(SignedPreKeyRecord record) => {
    'keyId': record.id,
    'publicKey': base64Encode(record.getKeyPair().publicKey.serialize()),
    'signature': base64Encode(record.signature),
  };

  Future<HistoryStatus> _historyStatus() async =>
      HistoryStatus.fromJson(await _api.get('/history'));

  Future<E2eeState> _checkHistory(E2eeStore store, Account account) async {
    final status = await _historyStatus();
    final current = status.currentKeyVersion;

    if (account.device.role == DeviceRole.linked) {
      if (current != null && !store.historyKeys.containsKey(current)) {
        await _updateKeyring(store, account);
      }
      final missing =
          current != null && !store.historyKeys.containsKey(current);
      return E2eeReady(relinkNeeded: missing || !status.keyringUpToDate);
    }

    if (!status.setUp &&
        status.backupExists &&
        store.historyKeys.isEmpty &&
        account.device.role == DeviceRole.primary) {
      await _useKeptKeyring(store, account.user.id, status);
    }
    final hasKeyring = store.historyKeys.isNotEmpty;
    if (!status.setUp) {
      if (!status.backupExists) {
        // This phone made a backup before, so "no history at all" can't be
        // right (e.g. the empty app after a wrong PIN): never set up again
        // over real history. A linked device promoted to primary has a
        // keyring but never had a backup: it sets up, keeping old keys.
        return hasKeyring && store.backupPublicKey != null
            ? const E2eeReady()
            : const E2eeNeedsRecoverySetup();
      }
      if (hasKeyring && store.backupPublicKey != null) {
        // Just restored, or logged in again with the kept keyring: carry
        // on with a new key version. Without the `authKey`, so the
        // recovery code keeps working.
        await _createKeyVersion(store, account.user.id, status);
        return const E2eeReady();
      }
      return const E2eeNeedsRecoveryCode();
    }
    if (current != null && !store.historyKeys.containsKey(current)) {
      return const E2eeNeedsRecoveryCode();
    }
    if (status.rotationNeeded) {
      if (store.backupPublicKey == null) return const E2eeNeedsRecoveryCode();
      await _createKeyVersion(store, account.user.id, status);
    }
    return const E2eeReady();
  }

  /// A linked device fetches the keyring its primary sealed to its link key.
  Future<void> _updateKeyring(E2eeStore store, Account account) async {
    final signalDeviceId = account.device.signalDeviceId;
    final privateKey = await _sessionStorage.readLinkPrivateKey();
    if (signalDeviceId == null || privateKey == null) return;
    try {
      final body = await _api.get('/history/keyring');
      final sealed = body['keyring'] as Map<String, dynamic>?;
      if (sealed == null) return;
      final keyring = Keyring.decode(
        await openBox(
          box: base64Decode(sealed['box'] as String),
          privateKey: privateKey,
          context: SealContext.keyring(account.user.id, signalDeviceId),
        ),
      );
      if (keyring.userId != account.user.id) return;
      store.historyKeys.addAll(keyring.keys);
      await store.save();
    } on Object catch (e) {
      debugPrint('Could not update the history keyring: $e');
    }
  }

  /// Creates history key version `highest + 1`, signs it with this
  /// device's identity key, and seals the new keyring to the recovery
  /// backup and to every device this phone linked that is still linked.
  Future<void> _createKeyVersion(
    E2eeStore store,
    String userId,
    HistoryStatus status, {
    Uint8List? backupPublicKey,
    Uint8List? authKey,
  }) async {
    final backupKey = backupPublicKey ?? store.backupPublicKey;
    if (backupKey == null) {
      throw const E2eeException('Enter your recovery code to continue.');
    }
    final version = status.nextKeyVersion;
    final key = await X25519Keys.generate();
    final signature = Curve.calculateSignature(
      store.identityKeyPair.getPrivateKey(),
      historyKeySignatureMessage(userId, version, key.publicKey),
    );
    final keyring = Keyring(userId, {
      ...store.historyKeys,
      version: key.privateKey,
    }).encode();

    final linkedNow = await _linkedDeviceIds();
    final keyrings = [
      for (final device in store.linkedDevices.entries)
        if (linkedNow.contains(device.key))
          {
            'signalDeviceId': device.key,
            'keyringVersion': version,
            'box': base64Encode(
              await sealBox(
                plaintext: keyring,
                recipientPublicKey: device.value,
                context: SealContext.keyring(userId, device.key),
              ),
            ),
          },
    ];

    await _api.post(
      '/history/keys',
      body: {
        'keyVersion': version,
        'publicKey': base64Encode(key.publicKey),
        'signature': base64Encode(signature),
        'backup': {
          'box': base64Encode(
            await sealBox(
              plaintext: keyring,
              recipientPublicKey: backupKey,
              context: SealContext.backup(userId),
            ),
          ),
          if (authKey != null) 'authKey': base64Encode(authKey),
        },
        'keyrings': keyrings,
      },
    );
    store.historyKeys[version] = key.privateKey;
    store.backupPublicKey = backupKey;
    store.linkedDevices.removeWhere((id, _) => !linkedNow.contains(id));
    await store.save();
  }

  /// Linked devices still signed in. One that logged out stays listed,
  /// but never gets a new keyring.
  Future<Set<int>> _linkedDeviceIds() async {
    final body = await _api.get('/devices');
    return {
      for (final device in body['devices'] as List? ?? const [])
        if ((device as Map)['role'] == 'linked' &&
            device['signedOut'] != true &&
            device['signalDeviceId'] is num)
          (device['signalDeviceId'] as num).toInt(),
    };
  }

  // ─────────────────────────── Recovery code ───────────────────────────

  /// First setup on a primary (or after starting over): [code] is the new
  /// recovery code the user has written down.
  Future<void> setUpHistory(Account account, String code) =>
      _queue.run(() async {
        final store = await _storeFor(account.user.id);
        final keys = await RecoveryCode.derive(code, account.user.id);
        await _createKeyVersion(
          store,
          account.user.id,
          await _historyStatus(),
          backupPublicKey: keys.backup.publicKey,
          authKey: keys.authKey,
        );
      });

  /// Opens the history backup with the recovery code the user typed.
  ///
  /// [becomePrimary]: a pending device restoring the account; every other
  /// device is signed out. Otherwise a primary that lost its keyring, which
  /// then creates a new key version straight away.
  Future<void> restore(
    Account account,
    String typedCode, {
    required bool becomePrimary,
  }) => _queue.run(() async {
    final code = RecoveryCode.normalize(typedCode);
    if (code == null) {
      throw const E2eeException(
        'A recovery code has 30 letters and numbers. Check it and try again.',
      );
    }
    final userId = account.user.id;
    final store = await _storeFor(userId);
    final keys = await RecoveryCode.derive(code, userId);

    final Map<String, dynamic> body;
    try {
      body = await _api.post(
        becomePrimary ? '/history/restore' : '/history/backup/download',
        body: {'authKey': base64Encode(keys.authKey)},
      );
    } on ApiException catch (e) {
      throw _recoveryError(e);
    }

    final box = (body['backup'] as Map?)?['box'] as String?;
    if (box == null) {
      throw const E2eeException(
        "There's no message backup for this account.",
        code: 'no_backup',
      );
    }
    final Keyring keyring;
    try {
      keyring = Keyring.decode(
        await openBox(
          box: base64Decode(box),
          privateKey: keys.backup.privateKey,
          context: SealContext.backup(userId),
        ),
      );
    } on Object {
      throw const E2eeException("Your message backup couldn't be opened.");
    }
    store.historyKeys.addAll(keyring.keys);
    store.backupPublicKey = keys.backup.publicKey;
    await store.save();
    // Whatever was kept from before is out of date now.
    await _forgetKept(userId);

    if (!becomePrimary) {
      await _createKeyVersion(store, userId, await _historyStatus());
    }
  });

  /// Starts over without the code: old messages can't be read on any
  /// device after this. This device becomes the primary.
  Future<void> resetHistory(Account account) async {
    await _api.post('/history/reset', body: {'confirm': true});
    await forgetHistory(account.user.id);
  }

  /// Replaces the recovery code (primary only). The old code stops working.
  Future<void> changeRecoveryCode(Account account, String code) =>
      _queue.run(() async {
        final userId = account.user.id;
        final store = await _storeFor(userId);
        if (store.historyKeys.isEmpty) {
          throw const E2eeException(
            "Message history isn't set up on this phone yet.",
          );
        }
        final keys = await RecoveryCode.derive(code, userId);
        await _api.put(
          '/history/backup',
          body: {
            'box': base64Encode(
              await sealBox(
                plaintext: Keyring(userId, store.historyKeys).encode(),
                recipientPublicKey: keys.backup.publicKey,
                context: SealContext.backup(userId),
              ),
            ),
            'authKey': base64Encode(keys.authKey),
          },
        );
        store.backupPublicKey = keys.backup.publicKey;
        await store.save();
      });

  static E2eeException _recoveryError(ApiException e) {
    final reason =
        e.code ?? (e.statusCode == 404 ? 'no_backup' : e.body['error']);
    switch (reason) {
      case 'recovery_code_incorrect':
        final left = e.attemptsLeft;
        return E2eeException(
          left == null
              ? "That recovery code isn't right."
              : "That recovery code isn't right. $left "
                    '${left == 1 ? 'try' : 'tries'} left.',
          code: e.code,
        );
      case 'recovery_temporarily_blocked':
        final until = e.blockedUntil;
        final minutes = until == null
            ? 60
            : max(1, until.difference(DateTime.now()).inMinutes);
        return E2eeException(
          'Too many tries. Try again in $minutes '
          '${minutes == 1 ? 'minute' : 'minutes'}.',
          code: 'recovery_temporarily_blocked',
          retryAt: until ?? DateTime.now().add(Duration(minutes: minutes)),
        );
      case 'no_backup':
        return const E2eeException(
          "There's no message backup for this account.",
          code: 'no_backup',
        );
    }
    return E2eeException(e.message, code: e.code);
  }

  // ─────────────────────────── Linking ───────────────────────────

  /// The keyring sealed to a device the primary is linking, or `null`
  /// before history is set up.
  Future<Map<String, dynamic>?> keyringForLink(
    Account account, {
    required int signalDeviceId,
    required Uint8List linkPublicKey,
  }) => _queue.run(() async {
    final status = await _historyStatus();
    final current = status.currentKeyVersion;
    if (!status.setUp || current == null) return null;
    final store = await _storeFor(account.user.id);
    if (!store.historyKeys.containsKey(current)) {
      throw const E2eeException(
        "This phone can't share your message history yet. Open ChatWBee "
        'again and enter your recovery code if asked.',
      );
    }
    return {
      'keyringVersion': current,
      'box': base64Encode(
        await sealBox(
          plaintext: Keyring(account.user.id, store.historyKeys).encode(),
          recipientPublicKey: linkPublicKey,
          context: SealContext.keyring(account.user.id, signalDeviceId),
        ),
      ),
    };
  });

  /// Remembers a device this primary linked, to send it new keyrings.
  Future<void> rememberLinkedDevice(
    Account account, {
    required int signalDeviceId,
    required Uint8List linkPublicKey,
  }) => _queue.run(() async {
    final store = await _storeFor(account.user.id);
    store.linkedDevices[signalDeviceId] = linkPublicKey;
    await store.save();
  });

  // ─────────────────────────── Messages ───────────────────────────

  /// Encrypts [payload] for every device in the chat (and a history copy
  /// for every member) and sends it. Retries with the same [messageId]
  /// after a `409`, as the server asks.
  Future<SentMessage> send(
    Account account, {
    required String chatId,
    required String messageId,
    required Map<String, dynamic> payload,
    String type = 'text',
    String? replyToMessageId,
    List<String> attachmentIds = const [],
    List<String> mentions = const [],
    bool viewOnce = false,
  }) => _queue.run(() async {
    final body = await _sealAndPost(
      account,
      chatId: chatId,
      messageId: messageId,
      payload: payload,
      post: (sealed) => _api.post(
        '/chats/${pathSegment(chatId)}/messages',
        body: {
          'messageId': messageId,
          'type': type,
          'replyToMessageId': ?replyToMessageId,
          if (attachmentIds.isNotEmpty) 'attachmentIds': attachmentIds,
          // In the clear, so the server can push "mentioned you".
          if (mentions.isNotEmpty) 'mentions': mentions,
          if (viewOnce) 'viewOnce': true,
          ...sealed,
        },
      ),
    );
    // The sender never sees a view once message again
    // (MOBILE_INTEGRATION §8 "View once").
    if (!viewOnce) {
      (await _openCache())[messageId] = {...payload, _chatKey: chatId};
    }
    final said = body['message'] is Map
        ? (body['message'] as Map).cast<String, dynamic>()
        : body;
    return SentMessage(
      body['messageId'] as String? ?? messageId,
      (body['id'] as num?)?.toInt(),
      DateTime.tryParse(body['timestamp'] as String? ?? '')?.toLocal() ??
          DateTime.now(),
      expiresAt: DateTime.tryParse(
        said['expiresAt'] as String? ?? '',
      )?.toLocal(),
      saysExpiry: said.containsKey('expiresAt'),
    );
  });

  /// Replaces the sender's own message with [payload], encrypted again for
  /// every device and member (MOBILE_INTEGRATION §8).
  Future<void> edit(
    Account account, {
    required String chatId,
    required String messageId,
    required Map<String, dynamic> payload,
  }) => _queue.run(() async {
    await _sealAndPost(
      account,
      chatId: chatId,
      messageId: messageId,
      payload: payload,
      post: (sealed) => _api.patch(
        '/chats/${pathSegment(chatId)}/messages/${pathSegment(messageId)}/edit',
        body: sealed,
      ),
    );
    // The server's copy has a new `editedAt`: until it's read back, this
    // is the newest text. It still disappears when it would have.
    final cache = await _openCache();
    cache[messageId] = {
      ...payload,
      _editedAtKey: _editedHere,
      _chatKey: chatId,
      _expiresKey: ?cache[messageId]?[_expiresKey],
    };
  });

  /// Sends the message [messageId] of [chatId], whose decrypted [payload]
  /// this device has, to each chat of [targets] (chat id → new message
  /// id). The server can't re-encrypt, so each target gets its own
  /// envelopes and history copy. Returns the targets it couldn't reach,
  /// with the reason.
  Future<Map<String, String>> forward(
    Account account, {
    required String chatId,
    required String messageId,
    required Map<String, dynamic> payload,
    required Map<String, String> targets,
  }) => _queue.run(() async {
    final store = await _storeFor(account.user.id);
    final cache = await _openCache();
    final bytes = utf8.encode(jsonEncode(payload));
    final failed = <String, String>{};
    var pending = {...targets};

    for (var attempt = 0; pending.isNotEmpty; attempt++) {
      final order = pending.keys.toList();
      final entries = <Map<String, dynamic>>[];
      for (final target in order) {
        final newId = pending[target]!;
        final devices = _chatDevices[target] ?? await _fetchChatDevices(target);
        entries.add({
          'chatId': target,
          'messageId': newId,
          ...await _seal(store, account, target, newId, bytes, devices),
        });
      }
      final body = await _api.post(
        '/chats/${pathSegment(chatId)}/messages/${pathSegment(messageId)}'
        '/forward',
        body: {'targets': entries},
      );
      final results = body['results'] as List? ?? const [];
      final retry = <String, String>{};
      for (var i = 0; i < order.length; i++) {
        final target = order[i];
        final result = _resultFor(results, target, i);
        if (result == null) {
          failed[target] = "The server didn't answer for this chat.";
          continue;
        }
        if (result['success'] == true) {
          cache[pending[target]!] = {...payload, _chatKey: target};
          continue;
        }
        final reason = result['error'];
        final retryable =
            result['status'] == 409 &&
            attempt < 3 &&
            (reason == 'device_mismatch' || reason == 'history_key_mismatch');
        if (!retryable) {
          failed[target] =
              result['message'] as String? ??
              reason as String? ??
              "The message couldn't be forwarded.";
          continue;
        }
        await _forgetStaleSessions(store, result);
        await _fetchChatDevices(target);
        retry[target] = pending[target]!;
      }
      pending = retry;
    }
    return failed;
  });

  static Map<String, dynamic>? _resultFor(
    List<Object?> results,
    String chatId,
    int index,
  ) {
    for (final result in results) {
      if (result is Map && result['chatId'] == chatId) return result.cast();
    }
    final byIndex = index < results.length ? results[index] : null;
    return byIndex is Map ? byIndex.cast() : null;
  }

  /// Seals [payload] for the chat's devices and posts it with [post],
  /// again with fresh envelopes after a `409` that names other devices or
  /// history keys (MOBILE_INTEGRATION §5.5), at most 3 times.
  Future<Map<String, dynamic>> _sealAndPost(
    Account account, {
    required String chatId,
    required String messageId,
    required Map<String, dynamic> payload,
    required Future<Map<String, dynamic>> Function(Map<String, dynamic>) post,
  }) async {
    final bytes = utf8.encode(jsonEncode(payload));
    if (bytes.length > maxPayloadBytes) {
      throw const E2eeException(
        'This message is too long. Send it in parts.',
        code: 'message_too_long',
      );
    }
    final store = await _storeFor(account.user.id);
    var devices = _chatDevices[chatId] ?? await _fetchChatDevices(chatId);

    for (var attempt = 0; ; attempt++) {
      final sealed = await _seal(
        store,
        account,
        chatId,
        messageId,
        bytes,
        devices,
      );
      try {
        return await post(sealed);
      } on ApiException catch (e) {
        final reason = e.body['error'];
        if (e.statusCode != 409) rethrow;
        if (reason == 'recipients_not_ready') {
          throw const E2eeException(
            "This person can't get messages yet. Try again later.",
            code: 'recipients_not_ready',
          );
        }
        if (attempt >= 3 ||
            (reason != 'device_mismatch' && reason != 'history_key_mismatch')) {
          throw E2eeException(
            e.body['message'] as String? ??
                "The message couldn't be sent. Please try again.",
            code: reason as String?,
          );
        }
        // Reset devices start new sessions; then encrypt for the chat's
        // current devices and history keys.
        await _forgetStaleSessions(store, e.body);
        devices = await _fetchChatDevices(chatId);
      }
    }
  }

  /// `envelopes` for every device of the chat, and the `history` copy.
  Future<Map<String, dynamic>> _seal(
    E2eeStore store,
    Account account,
    String chatId,
    String messageId,
    Uint8List bytes,
    _ChatDevices devices,
  ) async {
    final envelopes = await _encryptFor(store, devices.devices, bytes);
    final historyKeys = devices.historyKeys.isEmpty
        ? const <HistoryKey>[]
        : await _verified(store, account, devices.historyKeys);
    return {
      'envelopes': envelopes,
      if (historyKeys.isNotEmpty)
        'history': await encryptHistoryCopy(
          chatId: chatId,
          messageId: messageId,
          payload: bytes,
          keys: historyKeys,
        ),
    };
  }

  Future<void> _forgetStaleSessions(
    E2eeStore store,
    Map<String, dynamic> conflict,
  ) async {
    for (final stale in conflict['staleDevices'] as List? ?? const []) {
      await store.deleteSession(
        DeviceAddress.fromJson((stale as Map).cast()).address,
      );
    }
  }

  Future<_ChatDevices> _fetchChatDevices(String chatId) async {
    final body = await _api.get('/chats/${pathSegment(chatId)}/devices');
    return _chatDevices[chatId] = _ChatDevices(
      [
        for (final device in body['devices'] as List? ?? const [])
          DeviceAddress.fromJson((device as Map).cast()),
      ],
      [
        for (final key in body['historyKeys'] as List? ?? const [])
          HistoryKey.fromJson((key as Map).cast()),
      ],
    );
  }

  /// Forgets cached device lists, e.g. after a device or member change.
  void forgetChatDevices() => _chatDevices.clear();

  /// How many devices a message to [chatId] is encrypted for
  /// (`GET /chats/{chatId}/devices`, kept for the send that follows).
  Future<int> deviceCount(String chatId) async =>
      (_chatDevices[chatId] ?? await _fetchChatDevices(chatId)).devices.length;

  Future<List<Map<String, dynamic>>> _encryptFor(
    E2eeStore store,
    List<DeviceAddress> devices,
    Uint8List bytes,
  ) async {
    final envelopes = <Map<String, dynamic>>[];
    for (final device in devices) {
      final address = device.address;
      if (await store.containsSession(address)) {
        final session = await store.loadSession(address);
        final known = session.sessionState.remoteRegistrationId;
        if (device.registrationId != null &&
            known != 0 &&
            known != device.registrationId) {
          await store.deleteSession(address);
        }
      }
      if (!await store.containsSession(address) &&
          !await _startSession(store, address)) {
        continue; // No keys for it: the server will say what to do.
      }
      final message = await SessionCipher.fromStore(
        store,
        address,
      ).encrypt(bytes);
      envelopes.add({
        'userId': device.userId,
        'signalDeviceId': device.signalDeviceId,
        'registrationId': ?device.registrationId,
        'type': message.getType() == CiphertextMessage.prekeyType
            ? 'prekey'
            : 'whisper',
        'content': base64Encode(message.serialize()),
      });
    }
    return envelopes;
  }

  /// Fetches the device's prekey bundle and starts a Signal session.
  Future<bool> _startSession(
    E2eeStore store,
    SignalProtocolAddress address,
  ) async {
    final body = await _api.get(
      '/keys/${pathSegment(address.getName())}'
      '?signalDeviceId=${address.getDeviceId()}',
    );
    final bundles = body['devices'] as List? ?? const [];
    if (bundles.isEmpty) return false;
    await SessionBuilder.fromSignalStore(
      store,
      address,
    ).processPreKeyBundle(_bundle((bundles.first as Map).cast()));
    return true;
  }

  static PreKeyBundle _bundle(Map<String, dynamic> json) {
    final signed = (json['signedPreKey'] as Map).cast<String, dynamic>();
    final preKey = (json['preKey'] as Map?)?.cast<String, dynamic>();
    return PreKeyBundle(
      (json['registrationId'] as num).toInt(),
      (json['signalDeviceId'] as num).toInt(),
      (preKey?['keyId'] as num?)?.toInt(),
      preKey == null ? null : _publicKey(preKey['publicKey']),
      (signed['keyId'] as num).toInt(),
      _publicKey(signed['publicKey']),
      base64Decode(signed['signature'] as String),
      IdentityKey(_publicKey(json['identityKey'])),
    );
  }

  /// libsignal keys carry a type byte; accept bare 32-byte keys too.
  static ECPublicKey _publicKey(Object? base64) {
    var bytes = base64Decode(base64 as String);
    if (bytes.length == 32) {
      bytes = Uint8List.fromList([Curve.djbType, ...bytes]);
    }
    return Curve.decodePoint(bytes, 0);
  }

  /// Checks each history key's signature with its signer's identity key
  /// from this device's own Signal store, never one the server just sent.
  Future<List<HistoryKey>> _verified(
    E2eeStore store,
    Account account,
    List<HistoryKey> keys,
  ) async {
    final verified = <HistoryKey>[];
    for (final key in keys) {
      final IdentityKey? identity;
      if (key.userId == account.user.id &&
          key.signerSignalDeviceId == account.device.signalDeviceId) {
        identity = store.identityKeyPair.getPublicKey();
      } else {
        final signer = SignalProtocolAddress(
          key.userId,
          key.signerSignalDeviceId,
        );
        if (await store.getIdentity(signer) == null) {
          await _startSession(store, signer);
        }
        identity = await store.getIdentity(signer);
      }
      final valid =
          identity != null &&
          Curve.verifySignature(
            identity.publicKey,
            historyKeySignatureMessage(
              key.userId,
              key.keyVersion,
              key.publicKey,
            ),
            // A copy: libsignal clears a bit of the signature it checks,
            // so checking the same (cached) key again would fail.
            Uint8List.fromList(key.signature),
          );
      if (!valid) {
        throw E2eeException(
          "Couldn't check ${key.userId}'s security key, so the message wasn't "
          'sent. Their security code may have changed.',
        );
      }
      // Only the primary signs history keys.
      await store.savePrimary(key.userId, identity);
      verified.add(key);
    }
    return verified;
  }

  /// The payload of a message from the server, or `null` if it can't be
  /// read on this device (MOBILE_INTEGRATION §5.6). Uses this device's
  /// envelope, else the history copy, and remembers the result: an
  /// envelope opens only once, so the next time the remembered payload is
  /// used instead.
  ///
  /// The server leaves the history copy out when there's an envelope. If
  /// the envelope can't be opened (e.g. a broken Signal session),
  /// [fetchHistory] asks for it, and that is read instead.
  ///
  /// [editedAt] is the server's `editedAt` of an edited message: an edit
  /// brings new envelopes, so a payload remembered from before it is read
  /// again. If the new one can't be opened, the remembered one is kept.
  /// With [anyVersion] (chat list previews, which have no `editedAt`), any
  /// remembered payload will do.
  ///
  /// Every message is read on one queue, so no two ever use a Signal
  /// session (or the store it's saved in) at the same time.
  ///
  /// Without [remember] (a view once message, MOBILE_INTEGRATION §8) the
  /// payload is only returned, and kept nowhere.
  Future<Map<String, dynamic>?> decrypt(
    Account account, {
    required String chatId,
    required String messageId,
    required String senderId,
    int? senderSignalDeviceId,
    Map<String, dynamic>? envelope,
    Map<String, dynamic>? history,
    String? editedAt,
    bool anyVersion = false,
    Future<Map<String, dynamic>?> Function()? fetchHistory,
    bool remember = true,
  }) async {
    Future<_Opened> open(
      Map<String, dynamic>? envelope,
      Map<String, dynamic>? history,
    ) => _queue.run(
      () => _open(
        account,
        chatId: chatId,
        messageId: messageId,
        senderId: senderId,
        senderSignalDeviceId: senderSignalDeviceId,
        envelope: envelope,
        history: history,
        editedAt: editedAt,
        anyVersion: anyVersion,
        remember: remember,
      ),
    );

    final opened = await open(envelope, history);
    if (opened.payload != null ||
        !opened.envelopeFailed ||
        history != null ||
        fetchHistory == null) {
      return opened.payload ?? opened.fallback;
    }
    // Off the queue: the other messages needn't wait for the network.
    Map<String, dynamic>? copy;
    try {
      copy = await fetchHistory();
    } on Object catch (e) {
      debugPrint('History copy of $messageId could not be fetched: $e');
    }
    if (copy == null) return opened.fallback;
    final again = await open(null, copy);
    return again.payload ?? again.fallback;
  }

  Future<_Opened> _open(
    Account account, {
    required String chatId,
    required String messageId,
    required String senderId,
    required int? senderSignalDeviceId,
    required Map<String, dynamic>? envelope,
    required Map<String, dynamic>? history,
    required String? editedAt,
    required bool anyVersion,
    required bool remember,
  }) async {
    final cache = await _openCache();
    final cached = remember ? cache[messageId] : null;
    if (cached != null && (anyVersion || cached[_editedAtKey] == editedAt)) {
      return (
        payload: _withoutVersion(cached),
        fallback: null,
        envelopeFailed: false,
      );
    }
    final fallback = cached == null ? null : _withoutVersion(cached);
    final store = await _storeFor(account.user.id);

    Uint8List? plain;
    var envelopeFailed = false;
    if (envelope != null && senderSignalDeviceId != null) {
      final sender = SignalProtocolAddress(senderId, senderSignalDeviceId);
      if (store.mayBeNewPrimary(sender)) store.chatsToCheck.add(chatId);
      try {
        plain = await _openEnvelope(store, sender, envelope);
      } on Object catch (e) {
        debugPrint('Envelope $messageId could not be opened: $e');
      }
      envelopeFailed = plain == null;
    }
    if (plain == null && history != null) {
      try {
        final version = (history['keyVersion'] as num).toInt();
        final privateKey = store.historyKeys[version];
        if (privateKey != null) {
          plain = await decryptHistoryCopy(
            chatId: chatId,
            messageId: messageId,
            userId: account.user.id,
            keyVersion: version,
            historyPrivateKey: privateKey,
            wrappedKey: base64Decode(history['wrappedKey'] as String),
            ciphertext: base64Decode(history['ciphertext'] as String),
          );
        }
      } on Object catch (e) {
        debugPrint('History copy $messageId could not be opened: $e');
      }
    }
    Map<String, dynamic>? payload;
    if (plain != null) {
      try {
        final json = jsonDecode(utf8.decode(plain));
        if (json is Map<String, dynamic>) {
          payload = json;
          if (remember) {
            cache[messageId] = {
              ...json,
              _editedAtKey: ?editedAt,
              _chatKey: chatId,
              _expiresKey: ?cached?[_expiresKey],
            };
          }
        }
      } on FormatException {
        // Not a payload this app wrote.
      }
    }
    return (
      payload: payload,
      fallback: fallback,
      envelopeFailed: envelopeFailed && payload == null,
    );
  }

  /// If someone in [chatId] wrote from a device not seen before: it may be
  /// their primary now, e.g. a new phone, and then their security code has
  /// changed. The user should know before they answer, and not only once
  /// they have (see [_verified]).
  Future<void> checkSecurityCodes(Account account, String chatId) async {
    try {
      if (!(await _openStore()).chatsToCheck.contains(chatId)) return;
      await _queue.run(() async {
        final store = await _storeFor(account.user.id);
        if (!store.chatsToCheck.contains(chatId)) return;
        final devices = await _fetchChatDevices(chatId);
        await _verified(store, account, devices.historyKeys);
        store.chatsToCheck.remove(chatId);
        await store.save();
      });
    } on Object catch (e) {
      debugPrint('Checking the security codes in $chatId failed: $e');
    }
  }

  /// The decrypted payload this device has for [messageId], e.g. to
  /// forward it.
  Future<Map<String, dynamic>?> payloadOf(String messageId) =>
      _queue.run(() async {
        final cached = (await _openCache())[messageId];
        return cached == null ? null : _withoutVersion(cached);
      });

  /// Forgets a message deleted for good, or deleted "for me".
  Future<void> forgetMessage(String messageId) =>
      _queue.run(() async => (await _openCache()).remove(messageId));

  /// Forgets every message of [chatId] this device remembers, and
  /// [messageIds] too, e.g. ones read before messages said their chat.
  /// Returns the ids forgotten, for their files to go as well.
  Future<List<String>> forgetChat(
    String chatId, {
    Iterable<String> messageIds = const [],
  }) => _queue.run(() async {
    final known = messageIds.toSet();
    return (await _openCache()).removeWhere(
      (id, payload) => payload[_chatKey] == chatId || known.contains(id),
    );
  });

  /// Notes when a remembered message disappears (MOBILE_INTEGRATION §7
  /// "Disappearing messages"), for [forgetExpired] to forget it then, even
  /// if its chat is never opened again; `null` if it stays after all.
  /// Nothing for one this device doesn't remember.
  Future<void> noteExpiry(String messageId, DateTime? at) =>
      _queue.run(() async {
        final cache = await _openCache();
        final cached = cache[messageId];
        final when = at?.toUtc().toIso8601String();
        if (cached == null || cached[_expiresKey] == when) return;
        cache[messageId] = {...cached}
          ..remove(_expiresKey)
          ..addAll({_expiresKey: ?when});
        if (at != null) _expiriesNoted.add(at);
      });

  /// The times [noteExpiry] notes, for whoever forgets them then.
  Stream<DateTime> get expiriesNoted => _expiriesNoted.stream;
  final _expiriesNoted = StreamController<DateTime>.broadcast();

  /// Forgets the remembered messages whose time to disappear has come.
  /// Returns them with their chats, for their files and notifications to
  /// go as well.
  Future<List<({String messageId, String? chatId})>> forgetExpired() =>
      _queue.run(() async {
        final now = clock.now();
        final chats = <String, String?>{};
        final gone = (await _openCache()).removeWhere((id, payload) {
          final at = _expiryOf(payload);
          if (at == null || at.isAfter(now)) return false;
          chats[id] = payload[_chatKey] as String?;
          return true;
        });
        return [for (final id in gone) (messageId: id, chatId: chats[id])];
      });

  /// When the next remembered message disappears, if any does.
  Future<DateTime?> nextExpiry() => _queue.run(() async {
    DateTime? next;
    for (final payload in (await _openCache()).payloads) {
      final at = _expiryOf(payload);
      if (at != null && (next == null || at.isBefore(next))) next = at;
    }
    return next;
  });

  static DateTime? _expiryOf(Map<String, dynamic> cached) =>
      DateTime.tryParse(cached[_expiresKey] as String? ?? '');

  /// When a remembered message disappears.
  static const _expiresKey = r'$expires';

  /// Which edit a remembered payload is from.
  static const _editedAtKey = r'$editedAt';

  /// Which chat a remembered payload is in.
  static const _chatKey = r'$chat';

  /// An edit made on this device, before the server's `editedAt` is known.
  static const _editedHere = 'here';

  static Map<String, dynamic> _withoutVersion(Map<String, dynamic> cached) =>
      {...cached}
        ..remove(_editedAtKey)
        ..remove(_chatKey)
        ..remove(_expiresKey);

  static Future<Uint8List?> _openEnvelope(
    E2eeStore store,
    SignalProtocolAddress sender,
    Map<String, dynamic> envelope,
  ) async {
    final bytes = base64Decode(envelope['content'] as String);
    final cipher = SessionCipher.fromStore(store, sender);
    return switch (envelope['type']) {
      'prekey' => cipher.decrypt(PreKeySignalMessage(bytes)),
      'whisper' => cipher.decryptFromSignal(
        SignalMessage.fromSerialized(bytes),
      ),
      _ => null,
    };
  }
}

final e2eeRepositoryProvider = Provider<E2eeRepository>(
  (ref) => E2eeRepository(
    api: ref.watch(apiClientProvider),
    sessionStorage: ref.watch(sessionStorageProvider),
    waitForOtherIsolate: BackgroundCryptoLock.waitUntilFree,
  ),
);

/// One try at reading a message: its payload, else the one remembered from
/// before an edit, and whether this device's envelope couldn't be opened.
typedef _Opened = ({
  Map<String, dynamic>? payload,
  Map<String, dynamic>? fallback,
  bool envelopeFailed,
});
