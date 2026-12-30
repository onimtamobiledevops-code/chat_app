import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/theme_mode_provider.dart';
import '../../../data/models/models.dart';
import '../../../shared/widgets/avatar.dart';
import '../../../shared/widgets/community_badge.dart';
import '../../auth/providers/auth_provider.dart';
import '../../auth/widgets/auth_layout.dart';
import '../../blocks/view/blocked_users_screen.dart';
import '../../conversation/widgets/chat_doodle_pattern.dart';
import '../../devices/view/linked_devices_screen.dart';
import '../../encryption/view/recovery_code_setup_screen.dart';
import '../../privacy/view/privacy_screen.dart';
import '../../profile/view/profile_screen.dart';
import 'theme_screen.dart';

/// The installed app's version, as built from pubspec.yaml's `version`:
/// "1.3.2 (23)" for 1.3.2+23.
final appVersionProvider = FutureProvider<String>((ref) async {
  final info = await PackageInfo.fromPlatform();
  return info.buildNumber.isEmpty
      ? info.version
      : '${info.version} (${info.buildNumber})';
});

/// Laid out as on WhatsApp: the user's photo and name on top, then one plain
/// list.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(authProvider).value;
    final user = account?.user;
    final isPrimary = account?.device.role == DeviceRole.primary;
    void open(Widget screen) => Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => screen));
    final background = Theme.of(context).scaffoldBackgroundColor;

    return Scaffold(
      // The pattern goes up behind the buttons, which stay as the rest
      // scrolls under them.
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.scrolledUnder)
              ? background
              : background.withValues(alpha: 0),
        ),
        systemOverlayStyle: context.isDark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
        actions: [
          IconButton(
            tooltip: 'Edit profile',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => open(const ProfileScreen()),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.only(
          bottom: 24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          if (user != null)
            _ProfileHeader(
              user: user,
              community: account?.community,
              onEdit: () => open(const ProfileScreen()),
            ),
          const SizedBox(height: 12),
          _SettingsTile(
            icon: Icons.devices_rounded,
            title: 'Linked devices',
            subtitle: 'Use ChatWBee on other devices',
            onTap: () => open(const LinkedDevicesScreen()),
          ),
          if (isPrimary)
            _SettingsTile(
              icon: Icons.key_rounded,
              title: 'Change recovery code',
              subtitle: 'For your messages on a new phone',
              onTap: () => open(const RecoveryCodeSetupScreen(changing: true)),
            ),
          _SettingsTile(
            icon: Icons.lock_outline_rounded,
            title: 'Privacy',
            subtitle: 'Last seen, typing and read receipts',
            onTap: () => open(const PrivacyScreen()),
          ),
          _SettingsTile(
            icon: Icons.block_rounded,
            title: 'Blocked users',
            subtitle: "People who can't message or call you",
            onTap: () => open(const BlockedUsersScreen()),
          ),
          _SettingsTile(
            icon: Icons.palette_outlined,
            title: 'Theme',
            subtitle:
                '${ref.watch(appThemePaletteProvider).name} · '
                '${context.isDark ? 'Dark' : 'Light'} mode',
            onTap: () => open(const ThemeScreen()),
          ),
          _SettingsTile(
            icon: Icons.logout_rounded,
            title: 'Log out',
            subtitle: 'Sign out of this device',
            color: Colors.redAccent,
            onTap: () => confirmLogOut(context, ref),
          ),
          _SettingsTile(
            icon: Icons.info_outline_rounded,
            title: 'ChatWBee',
            subtitle: 'Version ${ref.watch(appVersionProvider).value ?? ''}',
          ),
        ],
      ),
    );
  }
}

/// The user's photo over the edge of a patterned band, with their about text
/// in a bubble above it, and their name and number below.
class _ProfileHeader extends StatelessWidget {
  final User user;
  final Community? community;
  final VoidCallback onEdit;

  const _ProfileHeader({
    required this.user,
    required this.community,
    required this.onEdit,
  });

  static const _photo = 128.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final about = user.about?.trim() ?? '';
    final photoTop =
        MediaQuery.viewPaddingOf(context).top + (about.isEmpty ? 56 : 88);
    return Stack(
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: photoTop + _photo * 0.55,
          child: ColoredBox(
            color: Color.alphaBlend(
              theme.colorScheme.primary.withValues(alpha: 0.08),
              context.surface,
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                const ClipRect(child: ChatDoodlePattern()),
                Align(
                  alignment: Alignment.bottomCenter,
                  child: Container(
                    height: 20,
                    decoration: BoxDecoration(
                      color: theme.scaffoldBackgroundColor,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(20),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(24, photoTop, 24, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Avatar(
                  user: user,
                  size: _photo,
                  showOnline: false,
                  previewOnTap: true,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                user.name,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
              // Without a name, the number is shown as one.
              if (user.name != user.id) ...[
                const SizedBox(height: 4),
                Text(
                  user.id,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: context.subtext, fontSize: 15),
                ),
              ],
              if (community case final community?) ...[
                const SizedBox(height: 8),
                Center(child: CommunityBadge(community)),
              ],
            ],
          ),
        ),
        if (about.isNotEmpty)
          Positioned(
            // Up from the photo, a little over it.
            top: photoTop - 32,
            left: 24,
            right: 24,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 240),
                child: Material(
                  color: context.incomingBubble,
                  elevation: 1,
                  shape: const StadiumBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: onEdit,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 9,
                      ),
                      child: Text(
                        about,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _SettingsTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Color? color;
  final VoidCallback? onTap;

  const _SettingsTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.color,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 6),
      horizontalTitleGap: 24,
      leading: Icon(icon, color: color ?? context.subtext),
      title: Text(title, style: TextStyle(color: color, fontSize: 17)),
      subtitle: Text(
        subtitle,
        style: TextStyle(color: context.subtext, fontSize: 14),
      ),
      onTap: onTap,
    );
  }
}
