import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

/// How the app looks (theme, colours, wallpaper, font size), kept on the
/// phone. Read once, before the app shows, so it never starts in another
/// look first.
class LookStore {
  LookStore._(this._folder, this._values, this._wallpaper);

  final Directory _folder;
  final Map<String, Object?> _values;
  Uint8List? _wallpaper;

  /// One write at a time, in order.
  Future<void> _writes = Future.value();

  /// `null` if the phone has no place for it: then it's as if nothing was
  /// chosen yet. What can't be read is left out.
  static Future<LookStore?> open({Directory? folder}) async {
    try {
      folder ??= Directory(
        '${(await getApplicationSupportDirectory()).path}/look',
      );
      var values = <String, Object?>{};
      Uint8List? wallpaper;
      try {
        final file = _settingsIn(folder);
        if (await file.exists()) {
          values = {...jsonDecode(await file.readAsString()) as Map};
        }
        final photo = _wallpaperIn(folder);
        if (await photo.exists()) wallpaper = await photo.readAsBytes();
      } on Object catch (e) {
        debugPrint('Saved look not read: $e');
      }
      return LookStore._(folder, values, wallpaper);
    } on Object catch (e) {
      debugPrint('No place for the look: $e');
      return null;
    }
  }

  static File _settingsIn(Directory folder) => File('${folder.path}/look.json');
  static File _wallpaperIn(Directory folder) =>
      File('${folder.path}/wallpaper');

  T? read<T>(String key) {
    final value = _values[key];
    return value is T ? value : null;
  }

  void write(String key, Object? value) {
    value == null ? _values.remove(key) : _values[key] = value;
    final json = jsonEncode(_values);
    _queue(() async {
      await _folder.create(recursive: true);
      // Whole or not at all, if the app is closed meanwhile.
      final part = File('${_folder.path}/look.part');
      await part.writeAsString(json, flush: true);
      await part.rename(_settingsIn(_folder).path);
    });
  }

  /// The user's own photo behind the chats.
  Uint8List? get wallpaper => _wallpaper;

  set wallpaper(Uint8List? bytes) {
    if (identical(bytes, _wallpaper)) return;
    _wallpaper = bytes;
    _queue(() async {
      final file = _wallpaperIn(_folder);
      if (bytes != null) {
        await _folder.create(recursive: true);
        await file.writeAsBytes(bytes, flush: true);
      } else if (await file.exists()) {
        await file.delete();
      }
    });
  }

  /// Forgets it all, e.g. as the phone is given away.
  Future<void> wipe() {
    _values.clear();
    _wallpaper = null;
    _queue(() async {
      if (await _folder.exists()) await _folder.delete(recursive: true);
    });
    return _writes;
  }

  /// Once all that was chosen is kept.
  @visibleForTesting
  Future<void> get saved => _writes;

  void _queue(Future<void> Function() write) {
    _writes = _writes.then((_) => write()).catchError((Object e) {
      debugPrint('Look not saved: $e');
    });
  }
}

/// Set in main(). Without it nothing is kept, e.g. in tests.
final lookStoreProvider = Provider<LookStore?>((_) => null);
