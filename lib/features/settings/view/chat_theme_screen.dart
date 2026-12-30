import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/theme_mode_provider.dart';
import '../../auth/providers/auth_provider.dart';
import 'chat_look_sample.dart';

/// How all chats look, as on WhatsApp: ready-made themes, or a colour and a
/// wallpaper of the user's choice. Each is shown full screen before it's
/// set.
class ChatThemeScreen extends ConsumerWidget {
  const ChatThemeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final color = ref.watch(chatColorProvider);
    final wallpaper = ref.watch(chatWallpaperProvider);
    final chosen = ChatLook.of(color, wallpaper);
    final shownColor = color ?? Theme.of(context).colorScheme.primary;

    return Scaffold(
      appBar: AppBar(title: const Text('Default chat theme')),
      body: ListView(
        padding: EdgeInsets.only(
          bottom: 24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          const LookHeading('Themes'),
          _Cards(
            children: [
              for (final look in ChatLook.values)
                LookCard(
                  name: look.name,
                  color: look.color,
                  wallpaper: look.wallpaper,
                  selected: look == chosen,
                  onTap: () => _preview(context, look.color, look.wallpaper),
                ),
            ],
          ),
          const SizedBox(height: 12),
          const LookHeading('Customise'),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            leading: const Icon(Icons.palette_outlined),
            title: const Text('Chat colour'),
            trailing: CircleAvatar(radius: 13, backgroundColor: shownColor),
            onTap: () async {
              final choice = await _chooseColor(context, color);
              if (choice != null && context.mounted) {
                await _preview(context, choice.color, wallpaper);
              }
            },
          ),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            leading: const Icon(Icons.wallpaper_rounded),
            title: const Text('Wallpaper'),
            trailing: Text(
              wallpaper.name,
              style: TextStyle(color: context.subtext, fontSize: 14),
            ),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const WallpaperScreen()),
            ),
          ),
        ],
      ),
    );
  }

  Future<({Color? color})?> _chooseColor(
    BuildContext context,
    Color? now,
  ) => showDialog<({Color? color})>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Chat colour'),
      content: Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final color in <Color?>[null, ...ChatColorNotifier.choices])
            Semantics(
              button: true,
              selected: color == now,
              label: color == null
                  ? 'App colour'
                  : 'Colour ${ChatColorNotifier.choices.indexOf(color) + 1}',
              child: InkWell(
                onTap: () => Navigator.of(context).pop((color: color)),
                customBorder: const CircleBorder(),
                child: CircleAvatar(
                  radius: 24,
                  backgroundColor:
                      color ?? Theme.of(context).colorScheme.primary,
                  child: color == now
                      ? const Icon(Icons.check, color: Colors.white)
                      : color == null
                      ? const Text(
                          'App',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        )
                      : null,
                ),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    ),
  );
}

/// The wallpapers, and the user's own photo.
class WallpaperScreen extends ConsumerWidget {
  const WallpaperScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final color = ref.watch(chatColorProvider);
    final now = ref.watch(chatWallpaperProvider);

    Future<void> choose(ChatWallpaper wallpaper) async {
      final set = await _preview(context, color, wallpaper);
      if (set && context.mounted) Navigator.of(context).pop();
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Wallpaper')),
      body: ListView(
        padding: EdgeInsets.only(
          bottom: 24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            leading: const Icon(Icons.add_photo_alternate_outlined),
            title: const Text('Choose from gallery'),
            onTap: () async {
              final photo = await _pickPhoto(context, ref);
              if (photo != null && context.mounted) await choose(photo);
            },
          ),
          const SizedBox(height: 8),
          _Cards(
            children: [
              for (final wallpaper in [
                if (now.imageBytes != null) now,
                ...ChatWallpaper.values,
              ])
                LookCard(
                  name: wallpaper.name,
                  color: color,
                  wallpaper: wallpaper,
                  selected: wallpaper.id == now.id,
                  onTap: () => choose(wallpaper),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<ChatWallpaper?> _pickPhoto(BuildContext context, WidgetRef ref) async {
    try {
      // The gallery takes the app to the background on Android; don't lock
      // the app (and lose the picked photo) for that.
      final image = await ref
          .read(authProvider.notifier)
          .keepUnlockedWhile(
            () => ImagePicker().pickImage(
              source: ImageSource.gallery,
              maxWidth: 2400,
              maxHeight: 2400,
              imageQuality: 88,
            ),
          );
      return image == null
          ? null
          : ChatWallpaper.customImage(await image.readAsBytes());
    } on PlatformException catch (error) {
      if (!context.mounted) return null;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error.message ?? 'Could not open your photo gallery.'),
        ),
      );
      return null;
    }
  }
}

/// Whether the user set it.
Future<bool> _preview(
  BuildContext context,
  Color? color,
  ChatWallpaper wallpaper,
) async =>
    await Navigator.of(context).push(
      MaterialPageRoute<bool>(
        builder: (_) => _PreviewScreen(color: color, wallpaper: wallpaper),
      ),
    ) ??
    false;

/// A sample chat in the new look, to set it or go back.
class _PreviewScreen extends ConsumerWidget {
  final Color? color;
  final ChatWallpaper wallpaper;

  const _PreviewScreen({required this.color, required this.wallpaper});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(title: const Text('Preview')),
      body: ChatLookSample(
        color: color,
        wallpaper: wallpaper,
        fontSize: ref.watch(messageFontSizeProvider),
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.all(16),
        child: FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
          onPressed: () {
            ref.read(chatColorProvider.notifier).setColor(color);
            ref.read(chatWallpaperProvider.notifier).setWallpaper(wallpaper);
            Navigator.of(context).pop(true);
          },
          child: const Text('Set for all chats'),
        ),
      ),
    );
  }
}

/// A small sample to choose, with its [name] under it.
class LookCard extends StatelessWidget {
  final String name;
  final Color? color;
  final ChatWallpaper wallpaper;
  final bool selected;
  final VoidCallback onTap;

  const LookCard({
    super.key,
    required this.name,
    required this.color,
    required this.wallpaper,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Column(
          children: [
            AspectRatio(
              aspectRatio: 0.72,
              child: Container(
                foregroundDecoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: selected ? colors.primary : colors.outlineVariant,
                    width: selected ? 3 : 1,
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ChatLookSample(
                        color: color,
                        wallpaper: wallpaper,
                        small: true,
                      ),
                      if (selected)
                        Positioned(
                          right: 8,
                          bottom: 8,
                          child: CircleAvatar(
                            radius: 12,
                            backgroundColor: colors.primary,
                            child: const Icon(
                              Icons.check_rounded,
                              size: 17,
                              color: Colors.white,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// [children] three to a row, more on a wide screen.
class _Cards extends StatelessWidget {
  final List<Widget> children;

  const _Cards({required this.children});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: LayoutBuilder(
        builder: (context, constraints) {
          const gap = 12.0;
          final perRow = math.max(3, constraints.maxWidth ~/ 150);
          final width = ((constraints.maxWidth - gap * (perRow - 1)) / perRow)
              .floorToDouble();
          return Wrap(
            spacing: gap,
            runSpacing: 14,
            children: [
              for (final child in children)
                SizedBox(width: width, child: child),
            ],
          );
        },
      ),
    );
  }
}

class LookHeading extends StatelessWidget {
  final String text;

  const LookHeading(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 16, 24, 10),
    child: Text(
      text,
      style: TextStyle(
        color: context.subtext,
        fontSize: 14,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}
