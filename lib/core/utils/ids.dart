import 'dart:convert';
import 'dart:math';

import 'package:cryptography/dart.dart';

final _random = Random.secure();

/// A random (version 4) UUID, e.g. for a new message's `messageId`.
String newUuid() => _uuid(List.generate(16, (_) => _random.nextInt(256)));

/// The UUID [name] stands for: the same on every phone.
String uuidOf(String name) =>
    _uuid(const DartSha256().hashSync(utf8.encode(name)).bytes.sublist(0, 16));

String _uuid(List<int> bytes) {
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
