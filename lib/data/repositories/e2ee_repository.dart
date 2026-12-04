import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:libsignal_protocol_dart/libsignal_protocol_dart.dart';

import '../../core/crypto/e2ee_store.dart';
import '../../core/crypto/history_crypto.dart';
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

  const E2eeException(this.message, {this.code});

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
  final List<int> keyVersions;
  final bool keyringUpToDate;

  const HistoryStatus({
    required this.setUp,
    this.currentKeyVersion,
    this.rotationNeeded = false,
    this.backupExists = false,
    this.keyVersions = const [],
    this.keyringUpToDate = true,
  });

  factory HistoryStatus.fromJson(Map<String, dynamic> json) => HistoryStatus(
    setUp: json['setUp'] == true,
    currentKeyVersion: (json['currentKeyVersion'] as num?)?.toInt(),
    rotationNeeded: json['rotationNeeded'] == true,
    backupExists: (json['backup'] as Map?)?['exists'] == true,
    keyVersions: [
      for (final key in json['keys'] as List? ?? const [])
        ((key as Map)['keyVersion'] as num).toInt(),
    ],
    keyringUpToDate: (json['device'] as Map?)?['keyringUpToDate'] != false,
  );

  /// Always the highest version so far + 1.
  int get nextKeyVersion =>
      keyVersions.isEmpty ? 1 : keyVersions.reduce(max) + 1;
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

  const SentMessage(this.messageId, this.cursor, this.time);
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
  }) : _api = api,
       _sessionStorage = sessionStorage,
       _storeVault = storeVault ?? EncryptedFileVault('e2ee'),
       _cacheVault = cacheVault ?? EncryptedFileVault('messages');

  final ApiClient _api;
  final SessionStorage _sessionStorage;
  final JsonVault _storeVault;
  final JsonVault _cacheVault;

  /// Signal sessions must never be used by two jobs at once.
  final _queue = SerialQueue();
  Future<E2eeStore>? _store;
  Future<MessageCache>? _cache;
  final _chatDevices = <String, _ChatDevices>{};

  static const _preKeyBatch = 100;
  static const _refillBelow = 20;
  static const _signedPreKeyMaxAge = Duration(days: 7);
  static const _keepSignedPreKeys = 3;

  Future<E2eeStore> _openStore() => _store ??= E2eeStore.open(_storeVault);

  Future<MessageCache> _openCache() =>
      _cache ??= MessageCache.open(_cacheVault);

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
  });

  /// Forgets every key, session and decrypted message: on logout.
  Future<void> wipe() => _queue.run(() async {
    _chatDevices.clear();
    await (await _openStore()).wipe();
    await (await _openCache()).wipe();
  });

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
        // Just restored: carry on with a new key version.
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

  Future<Set<int>> _linkedDeviceIds() async {
    final body = await _api.get('/devices');
    return {
      for (final device in body['devices'] as List? ?? const [])
        if ((device as Map)['role'] == 'linked')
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
  }) => _queue.run(() async {
    print('send: chatId=$chatId, messageId=$messageId, payload=$payload, type=$type');
    final store = await _storeFor(account.user.id);
    final bytes = utf8.encode(jsonEncode(payload));
    var devices = _chatDevices[chatId] ?? await _fetchChatDevices(chatId);

    for (var attempt = 0; ; attempt++) {
      final envelopes = await _encryptFor(store, devices.devices, bytes);
      final historyKeys = devices.historyKeys.isEmpty
          ? const <HistoryKey>[]
          : await _verified(store, account, devices.historyKeys);
      try {
        final body = await _api.post(
          '/chats/$chatId/messages',
          body: {
            'messageId': messageId,
            'type': type,
            'envelopes': envelopes,
            if (historyKeys.isNotEmpty)
              'history': await encryptHistoryCopy(
                chatId: chatId,
                messageId: messageId,
                payload: bytes,
                keys: historyKeys,
              ),
          },
        );
        (await _openCache())[messageId] = payload;
        return SentMessage(
          body['messageId'] as String? ?? messageId,
          (body['id'] as num?)?.toInt(),
          DateTime.tryParse(body['timestamp'] as String? ?? '')?.toLocal() ??
              DateTime.now(),
        );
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
        for (final stale in e.body['staleDevices'] as List? ?? const []) {
          await store.deleteSession(
            DeviceAddress.fromJson((stale as Map).cast()).address,
          );
        }
        devices = await _fetchChatDevices(chatId);
      }
    }
  });

  Future<_ChatDevices> _fetchChatDevices(String chatId) async {
    final body = await _api.get('/chats/$chatId/devices');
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
            key.signature,
          );
      if (!valid) {
        throw E2eeException(
          "Couldn't check ${key.userId}'s security key, so the message wasn't "
          'sent. Their safety number may have changed.',
        );
      }
      verified.add(key);
    }
    return verified;
  }

  /// The payload of a message from the server, or `null` if it can't be
  /// read on this device. Uses this device's envelope, else the history
  /// copy, and remembers the result (an envelope opens only once).
  Future<Map<String, dynamic>?> decrypt(
    Account account, {
    required String chatId,
    required String messageId,
    required String senderId,
    int? senderSignalDeviceId,
    Map<String, dynamic>? envelope,
    Map<String, dynamic>? history,
  }) => _queue.run(() async {
    final cache = await _openCache();
    final cached = cache[messageId];
    if (cached != null) return cached;
    final store = await _storeFor(account.user.id);

    Uint8List? plain;
    if (envelope != null && senderSignalDeviceId != null) {
      try {
        plain = await _openEnvelope(
          store,
          SignalProtocolAddress(senderId, senderSignalDeviceId),
          envelope,
        );
      } on Object catch (e) {
        debugPrint('Envelope $messageId could not be opened: $e');
      }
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
    if (plain == null) return null;
    try {
      final payload = jsonDecode(utf8.decode(plain));
      if (payload is! Map<String, dynamic>) return null;
      cache[messageId] = payload;
      return payload;
    } on FormatException {
      return null;
    }
  });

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
  ),
);
