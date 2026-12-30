import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/theme_mode_provider.dart';
import 'chat_theme_screen.dart';

/// How the app and the chats look.
class ThemeScreen extends ConsumerWidget {
  const ThemeScreen({super.key});

  static const _modes = {
    ThemeMode.system: 'System default',
    ThemeMode.light: 'Light',
    ThemeMode.dark: 'Dark',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = ref.watch(appThemePaletteProvider);
    final fontSize = ref.watch(messageFontSizeProvider);
    final mode = ref.watch(themeModeProvider);
    final chatLook = ChatLook.of(
      ref.watch(chatColorProvider),
      ref.watch(chatWallpaperProvider),
    );
    const sides = EdgeInsets.symmetric(horizontal: 24);

    return Scaffold(
      appBar: AppBar(title: const Text('Theme')),
      body: ListView(
        padding: EdgeInsets.only(
          bottom: 24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          const LookHeading('App'),
          ListTile(
            contentPadding: sides,
            leading: const Icon(Icons.brightness_6_outlined),
            title: const Text('App theme'),
            subtitle: Text(
              _modes[mode]!,
              style: TextStyle(color: context.subtext),
            ),
            onTap: () async {
              final chosen = await _chooseMode(context, mode);
              if (chosen != null) {
                ref.read(themeModeProvider.notifier).setThemeMode(chosen);
              }
            },
          ),
          ListTile(
            contentPadding: sides,
            leading: const Icon(Icons.palette_outlined),
            title: const Text('App colour'),
            subtitle: Text(
              palette.name,
              style: TextStyle(color: context.subtext),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: _palettes(ref, palette),
          ),
          const LookHeading('Chats'),
          ListTile(
            contentPadding: sides,
            leading: const Icon(Icons.wallpaper_rounded),
            title: const Text('Default chat theme'),
            subtitle: Text(
              chatLook?.name ?? 'Custom',
              style: TextStyle(color: context.subtext),
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const ChatThemeScreen()),
            ),
          ),
          ListTile(
            contentPadding: sides,
            leading: const Icon(Icons.text_fields_rounded),
            title: const Text('Font size'),
            trailing: Text(
              '${fontSize.round()} px',
              style: TextStyle(color: context.subtext, fontSize: 13),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Slider(
              min: MessageFontSizeNotifier.min,
              max: MessageFontSizeNotifier.max,
              divisions: 9,
              value: fontSize,
              onChanged: ref.read(messageFontSizeProvider.notifier).setFontSize,
            ),
          ),
        ],
      ),
    );
  }

  Future<ThemeMode?> _chooseMode(BuildContext context, ThemeMode now) =>
      showDialog<ThemeMode>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('App theme'),
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
          content: RadioGroup<ThemeMode>(
            groupValue: now,
            onChanged: (mode) => Navigator.of(context).pop(mode),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final MapEntry(key: mode, value: name) in _modes.entries)
                  RadioListTile<ThemeMode>(value: mode, title: Text(name)),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
          ],
        ),
      );

  Widget _palettes(WidgetRef ref, AppThemePalette selected) => LayoutBuilder(
    builder: (context, constraints) {
      const spacing = 10.0;
      final cardWidth = (constraints.maxWidth - spacing * 3) / 4;
      final customPalette = selected.id == 'custom'
          ? selected
          : AppThemePalette.custom(const Color(0xFF178F9B));
      final palettes = [...AppThemePalette.values, customPalette];

      return Wrap(
        spacing: spacing,
        runSpacing: 12,
        children: [
          for (final palette in palettes)
            SizedBox(
              width: cardWidth,
              child: _PaletteTile(
                palette: palette,
                selected: selected.id == palette.id,
                onTap: () async {
                  if (palette.id == 'custom') {
                    final color = await _chooseCustomColor(context);
                    if (color != null) {
                      ref
                          .read(appThemePaletteProvider.notifier)
                          .setPalette(AppThemePalette.custom(color));
                    }
                    return;
                  }
                  ref
                      .read(appThemePaletteProvider.notifier)
                      .setPalette(palette);
                },
              ),
            ),
        ],
      );
    },
  );

  Future<Color?> _chooseCustomColor(BuildContext context) {
    const colors = [
      Color(0xFF178F9B),
      Color(0xFFDB4777),
      Color(0xFF6650C8),
      Color(0xFF23834C),
      Color(0xFFC16622),
      Color(0xFF3369C6),
      Color(0xFF4F5968),
      Color(0xFFAD3F3F),
    ];

    return showDialog<Color>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Choose a color'),
        content: Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final color in colors)
              InkWell(
                onTap: () => Navigator.of(context).pop(color),
                borderRadius: BorderRadius.circular(24),
                child: CircleAvatar(
                  backgroundColor: color,
                  child: const Icon(Icons.check, color: Colors.white),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PaletteTile extends StatelessWidget {
  final AppThemePalette palette;
  final bool selected;
  final VoidCallback onTap;

  const _PaletteTile({
    required this.palette,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final borderColor = selected
        ? Theme.of(context).colorScheme.primary
        : Theme.of(context).colorScheme.outlineVariant;

    return Semantics(
      button: true,
      selected: selected,
      label: palette.name,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Column(
          children: [
            Container(
              height: 64,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    palette.primary,
                    palette.accent,
                    palette.darkBackground,
                  ],
                ),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: borderColor, width: selected ? 2 : 1),
              ),
              child: Center(
                child: selected
                    ? const Icon(Icons.check_circle, color: Colors.white)
                    : const Icon(
                        Icons.chat_bubble_rounded,
                        color: Colors.white,
                        size: 22,
                      ),
              ),
            ),
            const SizedBox(height: 5),
            Text(
              palette.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 10,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
