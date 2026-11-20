import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/models.dart';
import '../providers/auth_provider.dart';

/// Shown after sign-in while the account is pending, rejected or suspended.
/// Re-checks the status whenever the app comes back to the foreground.
class AccountStatusScreen extends ConsumerStatefulWidget {
  const AccountStatusScreen({super.key});

  @override
  ConsumerState<AccountStatusScreen> createState() =>
      _AccountStatusScreenState();
}

class _AccountStatusScreenState extends ConsumerState<AccountStatusScreen> {
  late final AppLifecycleListener _lifecycle;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => _checkAgain());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _checkAgain({bool showErrors = false}) async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      // Once approved, AuthGate replaces this screen with HomeScreen.
      await ref.read(authProvider.notifier).refresh();
    } catch (e) {
      if (showErrors && mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _signOut() async {
    try {
      await ref.read(authProvider.notifier).signOut();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(authProvider).value;
    if (account == null) return const Scaffold();

    final scheme = Theme.of(context).colorScheme;
    final (icon, color, title, message) = switch (account.status) {
      AccountStatus.rejected => (
        Icons.block_rounded,
        scheme.error,
        'Sign-up request rejected',
        'Your sign-up request was rejected.',
      ),
      AccountStatus.suspended => (
        Icons.pause_circle_outline_rounded,
        scheme.error,
        'Account suspended',
        'Your account has been suspended.',
      ),
      _ => (
        Icons.hourglass_top_rounded,
        scheme.primary,
        'Waiting for approval',
        'Your request is waiting for approval. '
            "You can use ChatWBee as soon as it's approved.",
      ),
    };
    final reason = account.statusReason?.trim();

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 96,
                      height: 96,
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(icon, size: 48, color: color),
                    ),
                  ),
                  const SizedBox(height: 28),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: context.subtext, fontSize: 15),
                  ),
                  if (reason != null && reason.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: context.surface,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        'Reason: $reason',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Text(
                    account.user.id,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: context.subtext,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 32),
                  FilledButton.icon(
                    onPressed: _checking
                        ? null
                        : () => _checkAgain(showErrors: true),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                    ),
                    icon: _checking
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded),
                    label: const Text('Check again'),
                  ),
                  const SizedBox(height: 8),
                  TextButton(onPressed: _signOut, child: const Text('Log out')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
