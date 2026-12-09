import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/devices_repository.dart';
import '../providers/auth_provider.dart';

/// The centred, scrollable column the PIN and linking screens share.
class AuthLayout extends StatelessWidget {
  final List<Widget> children;

  const AuthLayout({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A large icon in a tinted circle, at the top of an auth screen.
class AuthIcon extends StatelessWidget {
  final IconData icon;
  final Color? color;

  const AuthIcon(this.icon, {super.key, this.color});

  @override
  Widget build(BuildContext context) {
    final color = this.color ?? Theme.of(context).colorScheme.primary;
    return Center(
      child: Container(
        width: 84,
        height: 84,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: Icon(icon, size: 40, color: color),
      ),
    );
  }
}

/// A screen's title and the line under it.
class AuthHeading extends StatelessWidget {
  final String title;
  final String message;

  const AuthHeading({super.key, required this.title, required this.message});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        const SizedBox(height: 8),
        Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(color: context.subtext, fontSize: 15),
        ),
      ],
    );
  }
}

/// A spinner while working, otherwise the error (if any).
class StatusLine extends StatelessWidget {
  final bool loading;
  final String? error;

  const StatusLine({super.key, required this.loading, required this.error});

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 24),
      child: loading
          ? const Center(
              child: SizedBox.square(
                dimension: 22,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
            )
          : error != null
          ? Text(
              error!,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontWeight: FontWeight.w500,
              ),
            )
          : null,
    );
  }
}

/// How the user chose to log out.
enum _LogOut { only, withLinkedDevices }

/// Asks before logging out (MOBILE_INTEGRATION §3 "Logout"). Logging out
/// deletes this device's PIN and link on the server, so getting back in
/// takes more than the SMS code.
///
/// The primary keeps the key to its message history, so logging in again
/// here needs no recovery code. Not while linked devices are signed in,
/// though: the phone comes back as one more device to link, with no
/// primary to link it. So it offers to sign them out too.
///
/// [erase]: "Log out and erase this phone", which keeps nothing.
Future<void> confirmLogOut(
  BuildContext context,
  WidgetRef ref, {
  bool erase = false,
}) async {
  final account = ref.read(authProvider).value;
  final primary = account?.device.role == DeviceRole.primary;
  final linked = !erase && primary && account!.canUseApp
      ? await _signedInLinkedDevices(ref)
      : const <DeviceInfo>[];
  if (!context.mounted) return;
  final error = Theme.of(context).colorScheme.error;
  final choice = await showDialog<_LogOut>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(erase ? 'Log out and erase this phone?' : 'Log out?'),
      content: Text(
        erase
            ? 'Use this before you sell this phone or give it to someone. '
                  'Your messages and the key to your message history are '
                  'removed from this phone, so reading your old messages '
                  'after logging in again needs your recovery code.'
            : !primary
            ? 'Your messages are removed from this phone. To use ChatWBee '
                  'here again, verify your mobile number by SMS, then link '
                  'this phone from your primary phone, or use your recovery '
                  'code with a new one-time PIN from an admin.'
            : linked.isEmpty
            ? 'Your messages are removed from this phone, but it keeps the '
                  'key to your message history: log in here again and your '
                  'messages come back, without your recovery code.'
            : 'Your messages are removed from this phone. Your linked '
                  'devices are still signed in '
                  '(${linked.map((device) => device.label).join(', ')}), so '
                  "this phone can't come back as your primary phone, and "
                  "you'd need your recovery code to read your messages here "
                  'again. Sign them out too? You can link them again '
                  'afterwards.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        if (linked.isNotEmpty) ...[
          TextButton(
            onPressed: () => Navigator.of(context).pop(_LogOut.only),
            child: const Text('Just log out'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(context).pop(_LogOut.withLinkedDevices),
            child: const Text('Sign them out too'),
          ),
        ] else
          FilledButton(
            style: erase
                ? FilledButton.styleFrom(backgroundColor: error)
                : null,
            onPressed: () => Navigator.of(context).pop(_LogOut.only),
            child: Text(erase ? 'Erase and log out' : 'Log out'),
          ),
      ],
    ),
  );
  if (choice == null || !context.mounted) return;
  try {
    if (choice == _LogOut.withLinkedDevices) {
      final devices = ref.read(devicesRepositoryProvider);
      for (final device in linked) {
        await devices.remove(device.deviceId);
      }
    }
    await ref.read(authProvider.notifier).signOut(erasePhone: erase);
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }
}

/// The primary's linked devices that are still signed in; none if they
/// can't be listed now.
Future<List<DeviceInfo>> _signedInLinkedDevices(WidgetRef ref) async {
  try {
    return [
      for (final device in await ref.read(devicesRepositoryProvider).devices())
        if (device.role == DeviceRole.linked &&
            !device.signedOut &&
            !device.isCurrent)
          device,
    ];
  } on Object catch (e) {
    debugPrint('Could not list linked devices: $e');
    return const [];
  }
}
