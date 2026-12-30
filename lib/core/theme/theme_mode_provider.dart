import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_theme.dart';
import 'look_store.dart';

class ThemeModeNotifier extends Notifier<ThemeMode> {
  static const _key = 'mode';

  @override
  ThemeMode build() {
    final saved = ref.watch(lookStoreProvider)?.read<String>(_key);
    return ThemeMode.values.asNameMap()[saved] ?? ThemeMode.system;
  }

  void setThemeMode(ThemeMode themeMode) {
    state = themeMode;
    ref.read(lookStoreProvider)?.write(_key, themeMode.name);
  }
}

final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(
  ThemeModeNotifier.new,
);

class AppThemePaletteNotifier extends Notifier<AppThemePalette> {
  static const _key = 'palette';
  static const _customKey = 'paletteColor';

  @override
  AppThemePalette build() {
    final store = ref.watch(lookStoreProvider);
    final id = store?.read<String>(_key);
    final custom = store?.read<int>(_customKey);
    if (id == 'custom' && custom != null) {
      return AppThemePalette.custom(Color(custom));
    }
    return AppThemePalette.values.where((p) => p.id == id).firstOrNull ??
        AppThemePalette.green;
  }

  void setPalette(AppThemePalette palette) {
    state = palette;
    ref.read(lookStoreProvider)
      ?..write(_customKey, palette.primary.toARGB32())
      ..write(_key, palette.id);
  }
}

final appThemePaletteProvider =
    NotifierProvider<AppThemePaletteNotifier, AppThemePalette>(
      AppThemePaletteNotifier.new,
    );

/// What's behind the messages: soft colours, light or dark with the app, or
/// the user's own photo.
class ChatWallpaper {
  final String id;
  final String name;

  /// From one corner to the other.
  final List<Color> light;
  final List<Color> dark;
  final Uint8List? imageBytes;

  const ChatWallpaper({
    required this.id,
    required this.name,
    required this.light,
    required this.dark,
    this.imageBytes,
  });

  static const defaults = ChatWallpaper(
    id: 'default',
    name: 'Default',
    light: [Color(0xFFEAF3EC), Color(0xFFDDEBE1)],
    dark: [Color(0xFF10201A), Color(0xFF1C382A)],
  );

  static const mist = ChatWallpaper(
    id: 'mist',
    name: 'Morning',
    light: [Color(0xFFF4F1EA), Color(0xFFE9E3D6)],
    dark: [Color(0xFF1B1C1A), Color(0xFF2B2C28)],
  );

  static const ocean = ChatWallpaper(
    id: 'ocean',
    name: 'Ocean',
    light: [Color(0xFFDCECF7), Color(0xFFC3DDEF)],
    dark: [Color(0xFF0B2536), Color(0xFF174459)],
  );

  static const dusk = ChatWallpaper(
    id: 'dusk',
    name: 'Dusk',
    light: [Color(0xFFEDE6F7), Color(0xFFDDD0EF)],
    dark: [Color(0xFF22182E), Color(0xFF44304F)],
  );

  static const forest = ChatWallpaper(
    id: 'forest',
    name: 'Forest',
    light: [Color(0xFFDDEFE3), Color(0xFFC2E0CD)],
    dark: [Color(0xFF10291F), Color(0xFF22503A)],
  );

  static const rose = ChatWallpaper(
    id: 'rose',
    name: 'Rose',
    light: [Color(0xFFFBE8EE), Color(0xFFF3D2DE)],
    dark: [Color(0xFF2B1720), Color(0xFF4B2937)],
  );

  static const sunset = ChatWallpaper(
    id: 'sunset',
    name: 'Sunset',
    light: [Color(0xFFFDEEDD), Color(0xFFF8D9BC)],
    dark: [Color(0xFF2A1B10), Color(0xFF4D301B)],
  );

  static const night = ChatWallpaper(
    id: 'night',
    name: 'Night',
    light: [Color(0xFFE6E9F3), Color(0xFFD0D6E8)],
    dark: [Color(0xFF0E1119), Color(0xFF1F2536)],
  );

  static const values = [
    defaults,
    mist,
    ocean,
    dusk,
    forest,
    rose,
    sunset,
    night,
  ];

  factory ChatWallpaper.customImage(Uint8List imageBytes) => ChatWallpaper(
    id: 'custom',
    name: 'My photo',
    light: defaults.light,
    dark: defaults.dark,
    imageBytes: imageBytes,
  );

  BoxDecoration decorationFor(Brightness brightness) {
    final bytes = imageBytes;
    return bytes == null
        ? BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: brightness == Brightness.dark ? dark : light,
            ),
          )
        : BoxDecoration(
            image: DecorationImage(
              image: MemoryImage(bytes),
              fit: BoxFit.cover,
            ),
          );
  }
}

class ChatWallpaperNotifier extends Notifier<ChatWallpaper> {
  static const _key = 'wallpaper';

  @override
  ChatWallpaper build() {
    final store = ref.watch(lookStoreProvider);
    final id = store?.read<String>(_key);
    final photo = store?.wallpaper;
    if (id == 'custom' && photo != null) {
      return ChatWallpaper.customImage(photo);
    }
    return ChatWallpaper.values.where((w) => w.id == id).firstOrNull ??
        ChatWallpaper.defaults;
  }

  void setWallpaper(ChatWallpaper wallpaper) {
    state = wallpaper;
    ref.read(lookStoreProvider)
      ?..wallpaper = wallpaper.imageBytes
      ..write(_key, wallpaper.id);
  }
}

final chatWallpaperProvider =
    NotifierProvider<ChatWallpaperNotifier, ChatWallpaper>(
      ChatWallpaperNotifier.new,
    );

/// The colour of the user's own messages; `null` for the app's.
class ChatColorNotifier extends Notifier<Color?> {
  static const _key = 'chatColor';

  /// All dark enough for white text.
  static const choices = [
    Color(0xFF168343),
    Color(0xFF26745C),
    Color(0xFF137A85),
    Color(0xFF2169B2),
    Color(0xFF5265A9),
    Color(0xFF7048B8),
    Color(0xFFB54B74),
    Color(0xFFAD3F3F),
    Color(0xFFB85B18),
    Color(0xFF5B6470),
  ];

  @override
  Color? build() {
    final saved = ref.watch(lookStoreProvider)?.read<int>(_key);
    return saved == null ? null : Color(saved);
  }

  void setColor(Color? color) {
    state = color;
    ref.read(lookStoreProvider)?.write(_key, color?.toARGB32());
  }
}

final chatColorProvider = NotifierProvider<ChatColorNotifier, Color?>(
  ChatColorNotifier.new,
);

/// A colour and a wallpaper that go together, to choose in one tap.
class ChatLook {
  final String name;
  final Color? color;
  final ChatWallpaper wallpaper;

  const ChatLook(this.name, this.color, this.wallpaper);

  static const values = [
    ChatLook('Default', null, ChatWallpaper.defaults),
    ChatLook('Forest', Color(0xFF26745C), ChatWallpaper.forest),
    ChatLook('Ocean', Color(0xFF2169B2), ChatWallpaper.ocean),
    ChatLook('Dusk', Color(0xFF7048B8), ChatWallpaper.dusk),
    ChatLook('Rose', Color(0xFFB54B74), ChatWallpaper.rose),
    ChatLook('Sunset', Color(0xFFB85B18), ChatWallpaper.sunset),
    ChatLook('Night', Color(0xFF5265A9), ChatWallpaper.night),
    ChatLook('Morning', Color(0xFF5B6470), ChatWallpaper.mist),
    ChatLook('Lagoon', Color(0xFF137A85), ChatWallpaper.ocean),
  ];

  /// The one with this [color] and [wallpaper], if any.
  static ChatLook? of(Color? color, ChatWallpaper wallpaper) => values
      .where((l) => l.color == color && l.wallpaper.id == wallpaper.id)
      .firstOrNull;
}

/// [theme] with [color] in place of the app's, for what's in a chat.
ThemeData chatThemeData(ThemeData theme, Color? color) => color == null
    ? theme
    : theme.copyWith(
        colorScheme: theme.colorScheme.copyWith(
          primary: color,
          secondary: Color.lerp(color, Colors.white, 0.5),
        ),
      );

class MessageFontSizeNotifier extends Notifier<double> {
  static const _key = 'fontSize';
  static const min = 13.0;
  static const max = 22.0;

  @override
  double build() =>
      (ref.watch(lookStoreProvider)?.read<num>(_key)?.toDouble() ?? 15).clamp(
        min,
        max,
      );

  void setFontSize(double fontSize) {
    state = fontSize;
    ref.read(lookStoreProvider)?.write(_key, fontSize);
  }
}

final messageFontSizeProvider =
    NotifierProvider<MessageFontSizeNotifier, double>(
      MessageFontSizeNotifier.new,
    );

/// Back to how the app comes, e.g. as the phone is given away.
Future<void> resetLook(Ref ref) async {
  await ref.read(lookStoreProvider)?.wipe();
  ref
    ..invalidate(themeModeProvider)
    ..invalidate(appThemePaletteProvider)
    ..invalidate(chatWallpaperProvider)
    ..invalidate(chatColorProvider)
    ..invalidate(messageFontSizeProvider);
}
