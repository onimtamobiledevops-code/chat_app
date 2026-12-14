import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/repositories/e2ee_repository.dart';
import '../../auth/widgets/auth_layout.dart';
import '../../chats/view/home_screen.dart';
import '../../contacts/providers/contacts_provider.dart';
import '../providers/e2ee_provider.dart';
import 'recovery_code_entry_screen.dart';
import 'recovery_code_setup_screen.dart';

/// Between the PIN and the chats: makes sure this device's encryption keys
/// are on the server and message history is set up (MOBILE_INTEGRATION
/// §5.9 "What to do after unlock"), asking for the recovery code when
/// needed.
class E2eeGate extends ConsumerStatefulWidget {
  const E2eeGate({super.key});

  @override
  ConsumerState<E2eeGate> createState() => _E2eeGateState();
}

class _E2eeGateState extends ConsumerState<E2eeGate> {
  bool _toldRelink = false;

  @override
  void initState() {
    super.initState();
    // Shown after every unlock: check again each time. After the first
    // frame, as providers can't change while widgets build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(e2eeProvider.notifier).check();
    });
    // Once the chats show, the server gets the address book: only the
    // user's contacts see their statuses (MOBILE_INTEGRATION §6).
    ref.listenManual(e2eeProvider.select((e2ee) => e2ee.value is E2eeReady), (
      _,
      ready,
    ) {
      if (ready) unawaited(ref.read(contactsSyncProvider).start());
    }, fireImmediately: true);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(e2eeProvider, (_, next) {
      final state = next.value;
      if (state is E2eeReady && state.relinkNeeded && !_toldRelink) {
        _toldRelink = true;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            duration: Duration(seconds: 8),
            content: Text(
              'Link this phone again from your primary phone to see the '
              'history of new messages on it.',
            ),
          ),
        );
      }
    });

    final e2ee = ref.watch(e2eeProvider);
    final Widget screen = switch (e2ee) {
      AsyncData(value: E2eeReady()) => const HomeScreen(key: ValueKey('home')),
      AsyncData(value: E2eeNeedsRecoverySetup()) =>
        const RecoveryCodeSetupScreen(key: ValueKey('recovery-setup')),
      AsyncData(value: E2eeNeedsRecoveryCode()) =>
        const RecoveryCodeEntryScreen(
          key: ValueKey('recovery-entry'),
          mode: RecoveryMode.download,
        ),
      AsyncError(:final error) => _EncryptionError(
        key: const ValueKey('e2ee-error'),
        message: error.toString(),
      ),
      _ => const _Securing(key: ValueKey('e2ee-loading')),
    };
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      child: screen,
    );
  }
}

class _Securing extends StatelessWidget {
  const _Securing({super.key});

  @override
  Widget build(BuildContext context) => const AuthLayout(
    children: [
      AuthIcon(Icons.enhanced_encryption_outlined),
      SizedBox(height: 24),
      AuthHeading(
        title: 'Securing your chats',
        message: 'Setting up end-to-end encryption on this phone.',
      ),
      SizedBox(height: 28),
      StatusLine(loading: true, error: null),
    ],
  );
}

class _EncryptionError extends ConsumerWidget {
  final String message;

  const _EncryptionError({super.key, required this.message});

  @override
  Widget build(BuildContext context, WidgetRef ref) => AuthLayout(
    children: [
      AuthIcon(
        Icons.error_outline_rounded,
        color: Theme.of(context).colorScheme.error,
      ),
      const SizedBox(height: 24),
      const AuthHeading(
        title: "Couldn't secure your chats",
        message: 'End-to-end encryption must be set up before you can chat.',
      ),
      const SizedBox(height: 20),
      StatusLine(loading: false, error: message),
      const SizedBox(height: 20),
      FilledButton.icon(
        onPressed: () => ref.read(e2eeProvider.notifier).check(),
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        icon: const Icon(Icons.refresh_rounded),
        label: const Text('Try again'),
      ),
      const SizedBox(height: 8),
      TextButton(
        onPressed: () => confirmLogOut(context, ref),
        child: const Text('Log out'),
      ),
    ],
  );
}
