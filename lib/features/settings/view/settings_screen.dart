import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/theme_mode_provider.dart';
import '../../../data/models/models.dart';
import '../../../shared/widgets/app_logo.dart';
import '../../../shared/widgets/avatar.dart';
import '../../../shared/widgets/community_badge.dart';
import '../../auth/providers/auth_provider.dart';
import '../../auth/widgets/auth_layout.dart';
import '../../blocks/view/blocked_users_screen.dart';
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

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(authProvider).value;
    final user = account?.user;
    final community = account?.community;
    final isPrimary = account?.device.role == DeviceRole.primary;
    void open(Widget screen) => Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => screen));
    final themeMode = ref.watch(themeModeProvider);
    final followsDarkTheme =
        themeMode == ThemeMode.dark ||
        (themeMode == ThemeMode.system &&
            MediaQuery.platformBrightnessOf(context) == Brightness.dark);

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: [
          Row(
            children: [
              const AppLogo(markSize: 42),
              const SizedBox(width: 14),
              Text(
                'Settings',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
            ],
          ),
          const SizedBox(height: 24),
          if (user != null)
            _SettingsCard(
              child: ListTile(
                contentPadding: const EdgeInsets.all(16),
                leading: Avatar(user: user, size: 52, showOnline: false),
                title: Text(
                  user.name,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(user.id),
                      if (community != null) ...[
                        const SizedBox(height: 6),
                        CommunityBadge(community),
                      ],
                    ],
                  ),
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => open(const ProfileScreen()),
              ),
            ),
          const SizedBox(height: 24),
          const _SectionHeading('PRIVACY'),
          const SizedBox(height: 10),
          _SettingsCard(
            child: Column(
              children: [
                ListTile(
                  leading: Icon(
                    Icons.lock_outline_rounded,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  title: const Text('Privacy'),
                  subtitle: const Text('Last seen, typing and read receipts'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => open(const PrivacyScreen()),
                ),
                ListTile(
                  leading: Icon(
                    Icons.devices_rounded,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  title: const Text('Linked devices'),
                  subtitle: const Text('Use ChatWBee on other devices'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => open(const LinkedDevicesScreen()),
                ),
                ListTile(
                  leading: Icon(
                    Icons.block_rounded,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  title: const Text('Blocked users'),
                  subtitle: const Text("People who can't message or call you"),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => open(const BlockedUsersScreen()),
                ),
                if (isPrimary)
                  ListTile(
                    leading: Icon(
                      Icons.key_rounded,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    title: const Text('Change recovery code'),
                    subtitle: const Text(
                      'Needed to read your messages on a new phone',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () =>
                        open(const RecoveryCodeSetupScreen(changing: true)),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          const _SectionHeading('THEME'),
          const SizedBox(height: 10),
          _SettingsCard(
            child: ListTile(
              leading: Icon(
                Icons.palette_outlined,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: const Text('Theme'),
              subtitle: Text(
                '${ref.watch(appThemePaletteProvider).name} · '
                '${followsDarkTheme ? 'Dark' : 'Light'} mode',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const ThemeScreen()),
              ),
            ),
          ),
          const SizedBox(height: 24),
          const _SectionHeading('ACCOUNT'),
          const SizedBox(height: 10),
          _SettingsCard(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(
                    Icons.logout_rounded,
                    color: Colors.redAccent,
                  ),
                  title: const Text(
                    'Log out',
                    style: TextStyle(color: Colors.redAccent),
                  ),
                  subtitle: const Text('Sign out of this device'),
                  onTap: () => confirmLogOut(context, ref),
                ),
                // The primary keeps the key to its message history through
                // a logout: this keeps nothing, e.g. before selling it.
                if (isPrimary)
                  ListTile(
                    leading: const Icon(
                      Icons.phonelink_erase_rounded,
                      color: Colors.redAccent,
                    ),
                    title: const Text(
                      'Log out and erase this phone',
                      style: TextStyle(color: Colors.redAccent),
                    ),
                    subtitle: const Text(
                      'Before you sell this phone or give it away',
                    ),
                    onTap: () => confirmLogOut(context, ref, erase: true),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          const _SectionHeading('ABOUT'),
          const SizedBox(height: 10),
          _SettingsCard(
            child: ListTile(
              leading: const Icon(Icons.info_outline_rounded),
              title: const Text('ChatWBee'),
              subtitle: Text(
                'Version ${ref.watch(appVersionProvider).value ?? ''}',
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  final String title;

  const _SectionHeading(this.title);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        title,
        style: TextStyle(
          color: context.subtext,
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 1,
        ),
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  final Widget child;

  const _SettingsCard({required this.child});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.surface,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}
