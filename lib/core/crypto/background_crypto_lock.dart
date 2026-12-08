import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Android: a message that arrives while the app is closed is decrypted in
/// FCM's own isolate (MOBILE_INTEGRATION §12). While it is, a file says
/// so, and the app, if it starts meanwhile, waits before it reads the
/// Signal store: two isolates never use the store at once.
class BackgroundCryptoLock {
  /// A lock older than this was left by an isolate that was killed.
  static const staleAfter = Duration(seconds: 20);

  static Future<File> _file() async =>
      File('${(await getApplicationSupportDirectory()).path}/e2ee.busy');

  /// In FCM's isolate: runs [work] holding the lock.
  static Future<T> hold<T>(Future<T> Function() work) async {
    final file = await _file();
    await file.parent.create(recursive: true);
    await file.writeAsString(DateTime.now().toIso8601String(), flush: true);
    try {
      return await work();
    } finally {
      try {
        await file.delete();
      } on FileSystemException {
        // Already gone.
      }
    }
  }

  /// In the app: waits while FCM's isolate holds the lock.
  static Future<void> waitUntilFree() async {
    final file = await _file();
    while (await file.exists()) {
      final DateTime since;
      try {
        since = await file.lastModified();
      } on FileSystemException {
        return; // Just released.
      }
      if (DateTime.now().difference(since) > staleAfter) return;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }
}
