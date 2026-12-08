import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../data/models/models.dart';
import '../../auth/providers/auth_provider.dart';
import '../providers/devices_provider.dart';
import 'scan_link_screen.dart';

/// Settings → Linked devices: every device signed in to this number, then
/// the ones that logged out. The primary can link new ones, sign others out
/// and take logged-out ones off the list (MOBILE_INTEGRATION §4).
class LinkedDevicesScreen extends ConsumerWidget {
  const LinkedDevicesScreen({super.key});

  Future<void> _link(BuildContext context, WidgetRef ref) async {
    // The camera permission prompt can take the app to the background on
    // Android: don't lock while scanning.
    final linked = await ref
        .read(authProvider.notifier)
        .keepUnlockedWhile(
          () => Navigator.of(context).push<bool>(
            MaterialPageRoute(builder: (_) => const ScanLinkScreen()),
          ),
        );
    if (linked == true && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Device linked')));
    }
  }

  Future<void> _remove(
    BuildContext context,
    WidgetRef ref,
    DeviceInfo device,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Log out ${device.label}?'),
        content: const Text(
          "It won't get new messages. To use ChatWBee on it again, link it "
          'from this phone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Log out'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ref.read(linkingControllerProvider).remove(device);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
  }

  Future<void> _forget(
    BuildContext context,
    WidgetRef ref,
    DeviceInfo device,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${device.label}?'),
        content: const Text(
          "It's already logged out. This takes it off the list.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ref.read(linkingControllerProvider).forget(device);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final devices = ref.watch(devicesProvider);
    final isPrimary =
        ref.watch(authProvider).value?.device.role == DeviceRole.primary;

    return Scaffold(
      appBar: AppBar(title: const Text('Linked devices')),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(devicesProvider.future),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            Text(
              'Use ChatWBee on other devices with the same number. Messages '
              'stay end-to-end encrypted on every device.',
              style: TextStyle(color: context.subtext, height: 1.4),
            ),
            const SizedBox(height: 20),
            if (isPrimary)
              FilledButton.icon(
                onPressed: () => _link(context, ref),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
                icon: const Icon(Icons.qr_code_scanner_rounded),
                label: const Text('Link a device'),
              )
            else
              Text(
                'Only your primary phone can link or log out other devices.',
                style: TextStyle(color: context.subtext),
              ),
            const SizedBox(height: 24),
            ...devices.when(
              data: (list) => [
                for (final device in list)
                  if (!device.signedOut)
                    _DeviceTile(
                      device: device,
                      onRemove: isPrimary && !device.isCurrent
                          ? () => _remove(context, ref, device)
                          : null,
                    ),
                if (list.any((device) => device.signedOut)) ...[
                  const SizedBox(height: 14),
                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 10),
                    child: Text(
                      'Logged out',
                      style: TextStyle(
                        color: context.subtext,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  for (final device in list)
                    if (device.signedOut)
                      _DeviceTile(
                        device: device,
                        onRemove: isPrimary
                            ? () => _forget(context, ref, device)
                            : null,
                      ),
                ],
              ],
              loading: () => const [
                Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                ),
              ],
              error: (e, _) => [
                Text(e.toString(), textAlign: TextAlign.center),
                TextButton(
                  onPressed: () => ref.invalidate(devicesProvider),
                  child: const Text('Try again'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _DeviceTile extends StatelessWidget {
  final DeviceInfo device;
  final VoidCallback? onRemove;

  const _DeviceTile({required this.device, this.onRemove});

  @override
  Widget build(BuildContext context) {
    final lastActive = device.lastActiveAt;
    final signedOutAt = device.signedOutAt;
    final details = device.signedOut
        ? [
            'Logged out',
            if (signedOutAt != null) formatChatTime(signedOutAt),
          ].join(' ')
        : [
            switch (device.role) {
              DeviceRole.primary => 'Primary',
              DeviceRole.linked => 'Linked',
              DeviceRole.pending => 'Waiting to be linked',
            },
            if (device.isCurrent)
              'This device'
            else if (lastActive != null)
              'Active ${formatChatTime(lastActive)}',
          ].join(' · ');
    final faded = device.signedOut ? context.subtext : null;

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        leading: Icon(switch (device.platform) {
          'android' => Icons.phone_android_rounded,
          'ios' => Icons.phone_iphone_rounded,
          'web' => Icons.language_rounded,
          _ => Icons.devices_other_rounded,
        }, color: faded),
        title: Text(device.label, style: TextStyle(color: faded)),
        subtitle: Text(details),
        trailing: onRemove == null
            ? null
            : device.signedOut
            ? IconButton(
                tooltip: 'Remove',
                onPressed: onRemove,
                icon: const Icon(Icons.delete_outline_rounded),
              )
            : IconButton(
                tooltip: 'Log out',
                onPressed: onRemove,
                icon: const Icon(Icons.logout_rounded),
              ),
      ),
    );
  }
}
