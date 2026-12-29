import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:libsignal_protocol_dart/libsignal_protocol_dart.dart';

import 'vault.dart';

/// This device's end-to-end encryption state, kept in a [JsonVault]:
/// - the Signal protocol store (identity, prekeys, sessions, other
///   devices' identity keys),
/// - the history keyring (every history private key version),
/// - on the primary: the recovery backup's public key and the devices it
///   linked, so it can re-seal the keyring when the history key changes.
///
/// It belongs to one account ([ownerUserId]) and is wiped on logout.
class E2eeStore extends SignalProtocolStore {
  E2eeStore._(this._vault, this._pushVault, Map<String, dynamic> json) {
    _load(json);
    // From a version of the app that left none there.
    if (ownerUserId != null) _savePushKeys();
  }

  /// [pushVault]: see [_savePushKeys].
  static Future<E2eeStore> open(
    JsonVault vault, {
    JsonVault? pushVault,
  }) async => E2eeStore._(vault, pushVault, await vault.read());

  final JsonVault _vault;
  final JsonVault? _pushVault;
  final _writes = SerialQueue();
  final _pushWrites = SerialQueue();
  bool _pushKeysWaiting = false;

  String? ownerUserId;
  IdentityKeyPair? _identityKeyPair;
  int? _registrationId;

  /// The local identity is on the server (`PUT /keys` succeeded).
  bool keysUploaded = false;

  final _preKeys = <int, Uint8List>{};
  final _signedPreKeys = <int, Uint8List>{};
  final _sessions = <String, Uint8List>{};
  final _identities = <String, Uint8List>{};
  int nextPreKeyId = 1;
  int nextSignedPreKeyId = 1;
  int? currentSignedPreKeyId;
  DateTime? signedPreKeyCreatedAt;

  /// The identity key of each contact's primary device, by user id: what
  /// their security code stands for. It's another one after they reinstall
  /// or change phones, but not when they link a browser.
  final _primaries = <String, Uint8List>{};

  /// When each contact's security code changed, oldest first, by user id.
  final _codeChanges = <String, List<DateTime>>{};

  static const _keepCodeChanges = 5;

  /// Chats where someone wrote from a device not seen before: their
  /// security codes are still to be looked at.
  final chatsToCheck = <String>{};

  /// Called when a contact's security code has changed.
  void Function()? onCodeChanged;

  /// The keyring: history private key by version.
  final historyKeys = <int, Uint8List>{};

  /// Primary only: the recovery-code backup key's public half (not secret).
  Uint8List? backupPublicKey;

  /// Primary only: devices it linked, by Signal device id, with their link
  /// public keys.
  final linkedDevices = <int, Uint8List>{};

  bool get hasIdentity => _identityKeyPair != null && _registrationId != null;

  IdentityKeyPair get identityKeyPair => _identityKeyPair!;

  int get registrationId => _registrationId!;

  void setIdentity(IdentityKeyPair keyPair, int registrationId) {
    _identityKeyPair = keyPair;
    _registrationId = registrationId;
    keysUploaded = false;
    _preKeys.clear();
    _signedPreKeys.clear();
    _sessions.clear();
    currentSignedPreKeyId = null;
    signedPreKeyCreatedAt = null;
  }

  Iterable<SignedPreKeyRecord> get signedPreKeyRecords =>
      _signedPreKeys.values.map(SignedPreKeyRecord.fromSerialized);

  /// When each contact's security code changed, by user id.
  Map<String, List<DateTime>> get codeChanges => {
    for (final entry in _codeChanges.entries) entry.key: [...entry.value],
  };

  /// [userId]'s primary device has [identityKey]. Notes a change if it was
  /// another one before.
  Future<void> savePrimary(String userId, IdentityKey identityKey) async {
    final serialized = identityKey.serialize();
    final known = _primaries[userId];
    if (known != null && _equal(known, serialized)) return;
    _primaries[userId] = serialized;
    if (known != null) _noteCodeChange(userId);
    await save();
  }

  /// Whether a message from [address] comes from a device not seen before,
  /// of someone whose primary device is known: it may be a new phone.
  bool mayBeNewPrimary(SignalProtocolAddress address) =>
      _primaries.containsKey(address.getName()) &&
      !_identities.containsKey(address.toString());

  /// The user's own devices don't count: the server says when those change.
  void _noteCodeChange(String userId) {
    if (userId == ownerUserId) return;
    final changes = _codeChanges[userId] ??= [];
    changes.add(clock.now());
    if (changes.length > _keepCodeChanges) changes.removeAt(0);
    onCodeChanged?.call();
  }

  /// Forgets everything, e.g. on logout or when another account signs in.
  Future<void> wipe() async {
    _load(const {});
    await _writes.run(_vault.delete);
    final pushVault = _pushVault;
    if (pushVault == null) return;
    await _pushWrites.run(() async {
      try {
        await pushVault.delete();
      } on Object catch (e) {
        debugPrint('Keys for notifications not deleted: $e');
      }
    });
  }

  Future<void> save() {
    final saved = _writes.run(() => _vault.write(_toJson()));
    _savePushKeys();
    return saved;
  }

  /// iOS: what its Notification Service Extension needs to read a push goes
  /// where it can, too (pushKeysVault): only to read, so the app's own
  /// sessions stay the only ones that move on. Many saves in a row are
  /// written as one. If it fails, notifications don't say what the message
  /// does.
  void _savePushKeys() {
    final vault = _pushVault;
    if (vault == null || _pushKeysWaiting) return;
    _pushKeysWaiting = true;
    _pushWrites.run(() async {
      _pushKeysWaiting = false;
      if (ownerUserId == null) return;
      try {
        await vault.write({
          if (_identityKeyPair != null)
            'identity': base64Encode(_identityKeyPair!.serialize()),
          'preKeys': _encodeMap(_preKeys),
          'signedPreKeys': _encodeMap(_signedPreKeys),
          'sessions': _encodeMap(_sessions),
        });
      } on Object catch (e) {
        debugPrint('Keys for notifications not saved: $e');
      }
    });
  }

  // ───────────────────────── IdentityKeyStore ─────────────────────────

  @override
  Future<IdentityKeyPair> getIdentityKeyPair() async {
    final pair = _identityKeyPair;
    if (pair == null) throw StateError('No identity key yet');
    return pair;
  }

  @override
  Future<int> getLocalRegistrationId() async => registrationId;

  @override
  Future<bool> saveIdentity(
    SignalProtocolAddress address,
    IdentityKey? identityKey,
  ) async {
    if (identityKey == null) return false;
    final key = address.toString();
    final serialized = identityKey.serialize();
    final existing = _identities[key];
    if (existing != null && _equal(existing, serialized)) return false;
    _identities[key] = serialized;
    if (existing != null) {
      // The same device with new keys: it was reset.
      final userId = address.getName();
      final primary = _primaries[userId];
      if (primary != null && _equal(primary, existing)) {
        _primaries[userId] = serialized;
      }
      _noteCodeChange(userId);
    }
    await save();
    return existing != null;
  }

  /// Trust on first use, and accept a contact's new identity key after a
  /// reinstall (as Signal does).
  @override
  Future<bool> isTrustedIdentity(
    SignalProtocolAddress address,
    IdentityKey? identityKey,
    Direction direction,
  ) async => identityKey != null;

  @override
  Future<IdentityKey?> getIdentity(SignalProtocolAddress address) async {
    final bytes = _identities[address.toString()];
    return bytes == null ? null : IdentityKey.fromBytes(bytes, 0);
  }

  // ───────────────────────── PreKeyStore ─────────────────────────

  @override
  Future<PreKeyRecord> loadPreKey(int preKeyId) async {
    final bytes = _preKeys[preKeyId];
    if (bytes == null) throw InvalidKeyIdException('No prekey $preKeyId');
    return PreKeyRecord.fromBuffer(bytes);
  }

  @override
  Future<void> storePreKey(int preKeyId, PreKeyRecord record) async {
    _preKeys[preKeyId] = record.serialize();
    await save();
  }

  @override
  Future<bool> containsPreKey(int preKeyId) async =>
      _preKeys.containsKey(preKeyId);

  @override
  Future<void> removePreKey(int preKeyId) async {
    _preKeys.remove(preKeyId);
    await save();
  }

  // ───────────────────────── SignedPreKeyStore ─────────────────────────

  @override
  Future<SignedPreKeyRecord> loadSignedPreKey(int signedPreKeyId) async {
    final bytes = _signedPreKeys[signedPreKeyId];
    if (bytes == null) {
      throw InvalidKeyIdException('No signed prekey $signedPreKeyId');
    }
    return SignedPreKeyRecord.fromSerialized(bytes);
  }

  @override
  Future<List<SignedPreKeyRecord>> loadSignedPreKeys() async =>
      signedPreKeyRecords.toList();

  @override
  Future<void> storeSignedPreKey(
    int signedPreKeyId,
    SignedPreKeyRecord record,
  ) async {
    _signedPreKeys[signedPreKeyId] = record.serialize();
    await save();
  }

  @override
  Future<bool> containsSignedPreKey(int signedPreKeyId) async =>
      _signedPreKeys.containsKey(signedPreKeyId);

  @override
  Future<void> removeSignedPreKey(int signedPreKeyId) async {
    _signedPreKeys.remove(signedPreKeyId);
    await save();
  }

  // ───────────────────────── SessionStore ─────────────────────────

  @override
  Future<SessionRecord> loadSession(SignalProtocolAddress address) async {
    final bytes = _sessions[address.toString()];
    return bytes == null
        ? SessionRecord()
        : SessionRecord.fromSerialized(bytes);
  }

  @override
  Future<List<int>> getSubDeviceSessions(String name) async => [
    for (final key in _sessions.keys)
      if (_nameOf(key) == name && _deviceOf(key) != 1) _deviceOf(key),
  ];

  @override
  Future<void> storeSession(
    SignalProtocolAddress address,
    SessionRecord record,
  ) async {
    _sessions[address.toString()] = record.serialize();
    await save();
  }

  @override
  Future<bool> containsSession(SignalProtocolAddress address) async {
    final bytes = _sessions[address.toString()];
    if (bytes == null) return false;
    return SessionRecord.fromSerialized(bytes).sessionState.hasSenderChain();
  }

  @override
  Future<void> deleteSession(SignalProtocolAddress address) async {
    _sessions.remove(address.toString());
    await save();
  }

  @override
  Future<void> deleteAllSessions(String name) async {
    _sessions.removeWhere((key, _) => _nameOf(key) == name);
    await save();
  }

  // ───────────────────────── Persistence ─────────────────────────

  /// Addresses are `name:deviceId`; names are phone numbers (no colons).
  static String _nameOf(String key) => key.substring(0, key.lastIndexOf(':'));

  static int _deviceOf(String key) =>
      int.parse(key.substring(key.lastIndexOf(':') + 1));

  static bool _equal(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static Map<String, String> _encodeMap<K>(Map<K, Uint8List> map) => {
    for (final entry in map.entries) '${entry.key}': base64Encode(entry.value),
  };

  static Map<String, Uint8List> _decodeMap(Object? json) => {
    if (json is Map)
      for (final entry in json.entries)
        entry.key as String: base64Decode(entry.value as String),
  };

  void _load(Map<String, dynamic> json) {
    ownerUserId = json['owner'] as String?;
    final identity = json['identity'] as String?;
    _identityKeyPair = identity == null
        ? null
        : IdentityKeyPair.fromSerialized(base64Decode(identity));
    _registrationId = (json['registrationId'] as num?)?.toInt();
    keysUploaded = json['keysUploaded'] == true;
    nextPreKeyId = (json['nextPreKeyId'] as num?)?.toInt() ?? 1;
    nextSignedPreKeyId = (json['nextSignedPreKeyId'] as num?)?.toInt() ?? 1;
    currentSignedPreKeyId = (json['signedPreKeyId'] as num?)?.toInt();
    signedPreKeyCreatedAt = DateTime.tryParse(
      json['signedPreKeyCreatedAt'] as String? ?? '',
    );
    final backup = json['backupPublicKey'] as String?;
    backupPublicKey = backup == null ? null : base64Decode(backup);

    _preKeys
      ..clear()
      ..addAll(_decodeMap(json['preKeys']).map(_intKey));
    _signedPreKeys
      ..clear()
      ..addAll(_decodeMap(json['signedPreKeys']).map(_intKey));
    _sessions
      ..clear()
      ..addAll(_decodeMap(json['sessions']));
    _identities
      ..clear()
      ..addAll(_decodeMap(json['identities']));
    _primaries
      ..clear()
      ..addAll(_decodeMap(json['primaries']));
    chatsToCheck
      ..clear()
      ..addAll((json['chatsToCheck'] as List? ?? const []).cast());
    _codeChanges
      ..clear()
      ..addAll({
        if (json['codeChanges'] case final Map changes)
          for (final entry in changes.entries)
            entry.key as String: [
              for (final time in entry.value as List)
                DateTime.parse(time as String).toLocal(),
            ],
      });
    historyKeys
      ..clear()
      ..addAll(_decodeMap(json['historyKeys']).map(_intKey));
    linkedDevices
      ..clear()
      ..addAll(_decodeMap(json['linkedDevices']).map(_intKey));
  }

  static MapEntry<int, Uint8List> _intKey(String key, Uint8List value) =>
      MapEntry(int.parse(key), value);

  Map<String, dynamic> _toJson() => {
    'owner': ownerUserId,
    if (_identityKeyPair != null)
      'identity': base64Encode(_identityKeyPair!.serialize()),
    'registrationId': _registrationId,
    'keysUploaded': keysUploaded,
    'nextPreKeyId': nextPreKeyId,
    'nextSignedPreKeyId': nextSignedPreKeyId,
    'signedPreKeyId': currentSignedPreKeyId,
    'signedPreKeyCreatedAt': signedPreKeyCreatedAt?.toIso8601String(),
    if (backupPublicKey != null)
      'backupPublicKey': base64Encode(backupPublicKey!),
    'preKeys': _encodeMap(_preKeys),
    'signedPreKeys': _encodeMap(_signedPreKeys),
    'sessions': _encodeMap(_sessions),
    'identities': _encodeMap(_identities),
    'primaries': _encodeMap(_primaries),
    'chatsToCheck': [...chatsToCheck],
    'codeChanges': {
      for (final entry in _codeChanges.entries)
        entry.key: [
          for (final time in entry.value) time.toUtc().toIso8601String(),
        ],
    },
    'historyKeys': _encodeMap(historyKeys),
    'linkedDevices': _encodeMap(linkedDevices),
  };
}

/// Decrypted message payloads, by message id. A Signal envelope can be
/// decrypted only once, so what this device has read (and what it sent) is
/// kept here, encrypted on disk. Only shown for messages the server
/// returns, so an empty app (after a wrong PIN) shows nothing from it.
class MessageCache {
  MessageCache._(this._vault, Map<String, dynamic> json)
    : _payloads = {
        for (final entry in json.entries)
          entry.key: (entry.value as Map).cast<String, dynamic>(),
      };

  static Future<MessageCache> open(JsonVault vault) async =>
      MessageCache._(vault, await vault.read());

  final JsonVault _vault;
  final Map<String, Map<String, dynamic>> _payloads;
  final _writes = SerialQueue();
  bool _saveScheduled = false;

  Map<String, dynamic>? operator [](String messageId) => _payloads[messageId];

  /// Everything remembered, e.g. to find what disappears next.
  Iterable<Map<String, dynamic>> get payloads => _payloads.values;

  void operator []=(String messageId, Map<String, dynamic> payload) {
    _payloads[messageId] = payload;
    _scheduleSave();
  }

  /// Forgets a message deleted for good, or hidden.
  void remove(String messageId) {
    if (_payloads.remove(messageId) != null) _scheduleSave();
  }

  /// Forgets the messages [test] picks, e.g. a deleted chat's. Returns
  /// their ids.
  List<String> removeWhere(
    bool Function(String messageId, Map<String, dynamic> payload) test,
  ) {
    final gone = [
      for (final entry in _payloads.entries)
        if (test(entry.key, entry.value)) entry.key,
    ];
    gone.forEach(_payloads.remove);
    if (gone.isNotEmpty) _scheduleSave();
    return gone;
  }

  Future<void> wipe() async {
    _payloads.clear();
    await _writes.run(_vault.delete);
  }

  /// Saves now, e.g. before a push's isolate ends.
  Future<void> flush() => _writes.run(() => _vault.write(_payloads));

  /// Batches the many writes of loading a chat into one.
  void _scheduleSave() {
    if (_saveScheduled) return;
    _saveScheduled = true;
    Future.delayed(const Duration(milliseconds: 300), () {
      _saveScheduled = false;
      _writes.run(() => _vault.write(_payloads));
    });
  }
}
