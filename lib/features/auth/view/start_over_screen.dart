import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../widgets/auth_layout.dart';

/// The last step for a pending device that can't be linked: once it has a
/// PIN, it becomes the primary. Every other device is signed out and old
/// messages can't be shown on any device.
class StartOverScreen extends ConsumerStatefulWidget {
  const StartOverScreen({super.key});

  @override
  ConsumerState<StartOverScreen> createState() => _StartOverScreenState();
}

class _StartOverScreenState extends ConsumerState<StartOverScreen> {
  bool _working = false;
  String? _error;

  Future<void> _startOver() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Start over?'),
        content: const Text(
          "Your old messages can't be shown on any device after this. Your "
          'other devices will be signed out.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Start over'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _working = true;
      _error = null;
    });
    try {
      // This phone is now the primary: AuthGate opens the app.
      await ref.read(authProvider.notifier).startOver();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return AuthLayout(
      children: [
        AuthIcon(Icons.restart_alt_rounded, color: scheme.error),
        const SizedBox(height: 24),
        const AuthHeading(
          title: 'Start over on this phone',
          message:
              'This phone becomes your primary phone. Your other devices will '
              "be signed out, and your old messages can't be shown on any "
              'device.',
        ),
        const SizedBox(height: 32),
        FilledButton(
          onPressed: _working ? null : _startOver,
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
            backgroundColor: scheme.error,
            foregroundColor: scheme.onError,
          ),
          child: const Text('Start over'),
        ),
        const SizedBox(height: 16),
        StatusLine(loading: _working, error: _error),
        const SizedBox(height: 8),
        TextButton(
          onPressed: _working
              ? null
              : () => ref.read(pendingChoiceProvider.notifier).cancel(),
          child: const Text('Link this phone instead'),
        ),
        TextButton(
          onPressed: _working ? null : () => confirmLogOut(context, ref),
          child: const Text('Log out'),
        ),
      ],
    );
  }
}
