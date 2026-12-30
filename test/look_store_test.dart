import 'dart:io';
import 'dart:typed_data';

import 'package:chat_app/core/theme/app_theme.dart';
import 'package:chat_app/core/theme/look_store.dart';
import 'package:chat_app/core/theme/theme_mode_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final _reset = Provider(
  (ref) =>
      () => resetLook(ref),
);

void main() {
  late Directory folder;
  setUp(() async => folder = await Directory.systemTemp.createTemp('look'));
  tearDown(() async {
    if (await folder.exists()) await folder.delete(recursive: true);
  });

  /// The app started: what it reads, and how it looks.
  Future<(LookStore, ProviderContainer)> start() async {
    final store = (await LookStore.open(folder: folder))!;
    final container = ProviderContainer(
      overrides: [lookStoreProvider.overrideWithValue(store)],
    );
    addTearDown(container.dispose);
    return (store, container);
  }

  test('what was chosen is there the next time the app starts', () async {
    final photo = Uint8List.fromList([1, 2, 3]);
    var (store, app) = await start();
    expect(app.read(themeModeProvider), ThemeMode.system);
    app.read(themeModeProvider.notifier).setThemeMode(ThemeMode.dark);
    app
        .read(appThemePaletteProvider.notifier)
        .setPalette(AppThemePalette.custom(const Color(0xFFDB4777)));
    app.read(chatColorProvider.notifier).setColor(const Color(0xFF2169B2));
    app
        .read(chatWallpaperProvider.notifier)
        .setWallpaper(ChatWallpaper.customImage(photo));
    app.read(messageFontSizeProvider.notifier).setFontSize(18);
    await store.saved;

    (store, app) = await start();
    expect(app.read(themeModeProvider), ThemeMode.dark);
    expect(app.read(appThemePaletteProvider).id, 'custom');
    expect(app.read(appThemePaletteProvider).primary, const Color(0xFFDB4777));
    expect(app.read(chatColorProvider), const Color(0xFF2169B2));
    expect(app.read(chatWallpaperProvider).imageBytes, photo);
    expect(app.read(messageFontSizeProvider), 18);

    // Back to the app's colour, and another wallpaper: the photo goes.
    app.read(chatColorProvider.notifier).setColor(null);
    app.read(chatWallpaperProvider.notifier).setWallpaper(ChatWallpaper.ocean);
    await store.saved;
    expect(File('${folder.path}/wallpaper').existsSync(), isFalse);
    (_, app) = await start();
    expect(app.read(chatColorProvider), isNull);
    expect(app.read(chatWallpaperProvider), ChatWallpaper.ocean);
  });

  test('erasing the phone forgets it all, the photo too', () async {
    final (_, app) = await start();
    app.read(themeModeProvider.notifier).setThemeMode(ThemeMode.dark);
    app
        .read(chatWallpaperProvider.notifier)
        .setWallpaper(ChatWallpaper.customImage(Uint8List.fromList([1])));
    await app.read(_reset)();
    expect(folder.existsSync(), isFalse);
    expect(app.read(themeModeProvider), ThemeMode.system);
    expect(app.read(chatWallpaperProvider), ChatWallpaper.defaults);
  });

  test('a file that got damaged is as if nothing was chosen', () async {
    await File('${folder.path}/look.json').writeAsString('{"mode": "da');
    final (_, app) = await start();
    expect(app.read(themeModeProvider), ThemeMode.system);
  });

  test('white text can be read on every chat colour', () {
    for (final color in [
      ...ChatColorNotifier.choices,
      for (final look in ChatLook.values) ?look.color,
    ]) {
      final contrast = 1.05 / (color.computeLuminance() + 0.05);
      expect(contrast, greaterThan(4.5), reason: '$color');
    }
  });
}
