import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/privacy_repository.dart';
import '../../auth/providers/auth_provider.dart';
import '../../auth/widgets/auth_layout.dart';
import '../providers/privacy_provider.dart';

/// Settings > Privacy (MOBILE_INTEGRATION §7 "Privacy settings"): what the
/// user shares, and so sees of others, like WhatsApp. On means shared. Also erases the phone.
class PrivacyScreen extends ConsumerWidget {
  const PrivacyScreen({super.key});

  static const _switches = [
    (
      which: PrivacySwitch.lastSeen,
      icon: Icons.access_time_rounded,
      title: 'Last seen and online',
      subtitle: "Others see when you're online",
    ),
    (
      which: PrivacySwitch.typing,
      icon: Icons.keyboard_rounded,
      title: 'Typing',
      subtitle: "Others see when you're typing",
    ),
    (
      which: PrivacySwitch.readReceipts,
      icon: Icons.done_all_rounded,
      title: 'Read receipts',
      subtitle: 'Blue ticks for read messages, also in groups',
    ),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final privacy = ref.watch(privacyProvider);
    final settings = privacy.value;
    final colors = Theme.of(context).colorScheme;
    final isPrimary =
        ref.watch(authProvider).value?.device.role == DeviceRole.primary;

    Future<void> change(PrivacySwitch which, bool share) async {
      final messenger = ScaffoldMessenger.of(context);
      try {
        await ref.read(privacyProvider.notifier).change(which, hide: !share);
      } on Object catch (e) {
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                e is ApiException
                    ? e.message
                    : "Couldn't change it. Please try again.",
              ),
            ),
          );
      }
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Privacy')),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            if (settings == null && privacy.hasError)
              _Problem(onRetry: () => ref.invalidate(privacyProvider))
            else ...[
              Material(
                color: context.surface,
                borderRadius: BorderRadius.circular(20),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (final item in _switches)
                      SwitchListTile(
                        key: ValueKey('privacy-${item.which.name}'),
                        secondary: Icon(item.icon, color: colors.primary),
                        title: Text(item.title),
                        subtitle: Text(item.subtitle),
                        value: !(settings?.hides(item.which) ?? false),
                        // Not before they're known.
                        onChanged: settings == null
                            ? null
                            : (share) => change(item.which, share),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  "If you turn one off, you won't see it from others either. "
                  'These apply on all your devices.',
                  style: TextStyle(color: context.subtext, fontSize: 13),
                ),
              ),
            ],
            // The primary keeps the key to its message history through a
            // logout: this keeps nothing, e.g. before selling the phone.
            if (isPrimary) ...[
              const SizedBox(height: 24),
              Material(
                color: context.surface,
                borderRadius: BorderRadius.circular(20),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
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
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// They couldn't be loaded.
class _Problem extends StatelessWidget {
  final VoidCallback onRetry;

  const _Problem({required this.onRetry});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 48),
    child: Column(
      children: [
        Text(
          "Your privacy settings couldn't be loaded.",
          textAlign: TextAlign.center,
          style: TextStyle(color: context.subtext),
        ),
        const SizedBox(height: 12),
        FilledButton.tonal(onPressed: onRetry, child: const Text('Try again')),
      ],
    ),
  );
}
