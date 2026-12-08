import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/models.dart';
import '../../../shared/widgets/app_logo.dart';
import '../../../shared/widgets/community_badge.dart';
import '../providers/auth_provider.dart';
import '../widgets/auth_layout.dart';
import '../widgets/code_input.dart';

/// Unlocks the app with this device's PIN, on every app open and every
/// return from the background.
///
/// The server never says whether the PIN was right: a wrong PIN opens an
/// empty app. So this screen never shows "wrong PIN".
class PinLoginScreen extends ConsumerStatefulWidget {
  const PinLoginScreen({super.key});

  @override
  ConsumerState<PinLoginScreen> createState() => _PinLoginScreenState();
}

class _PinLoginScreenState extends ConsumerState<PinLoginScreen> {
  final _pin = TextEditingController();
  bool _checking = false;
  String? _error;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  void _onChanged(String pin) {
    if (_error != null) setState(() => _error = null);
    if (pin.length == pinLength && !_checking) _unlock(pin);
  }

  Future<void> _unlock(String pin) async {
    setState(() => _checking = true);
    try {
      // AuthGate then replaces this screen with the app.
      await ref.read(authProvider.notifier).unlock(pin);
    } on ApiException catch (e) {
      // A PIN pause, a missing PIN or a revoked session: AuthGate is
      // already changing screen.
      if (!e.changesAuthState) _failed(e.message);
    } catch (e) {
      _failed(e.toString());
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  void _failed(String message) {
    if (!mounted) return;
    _pin.clear();
    setState(() => _error = message);
  }

  Future<void> _forgotPin() async {
    final hasNewPin = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Forgot your PIN?'),
        content: const Text(
          'Ask an admin to reset your PIN. They will text you a one-time PIN, '
          'and you can then choose a new PIN.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('I have a one-time PIN'),
          ),
        ],
      ),
    );
    if (hasNewPin != true || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    setState(() => _checking = true);
    try {
      // Once an admin has reset the PIN, AuthGate shows the one-time PIN
      // screen.
      await ref.read(authProvider.notifier).refresh();
      final status = ref.read(authProvider).value?.device.pinStatus;
      if (status == PinStatus.locked) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text(
              "Your PIN hasn't been reset yet. Ask an admin to send you a "
              'one-time PIN.',
            ),
          ),
        );
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(authProvider).value;
    final user = account?.user;
    final community = account?.community;

    return AuthLayout(
      children: [
        const Center(child: AppLogo(markSize: 92, showName: true)),
        const SizedBox(height: 28),
        const AuthHeading(
          title: 'Welcome back 👋',
          message: 'Enter your $pinLength-digit PIN to log in',
        ),
        if (user != null) ...[
          const SizedBox(height: 4),
          Text(
            user.name == user.id ? user.id : '${user.name} · ${user.id}',
            textAlign: TextAlign.center,
            style: TextStyle(color: context.subtext, fontSize: 13),
          ),
        ],
        if (community != null) ...[
          const SizedBox(height: 12),
          Center(child: CommunityBadge(community, logoSize: 22)),
        ],
        const SizedBox(height: 36),
        CodeInput(
          controller: _pin,
          length: pinLength,
          obscure: true,
          autofocus: true,
          hasError: _error != null,
          onChanged: _onChanged,
        ),
        const SizedBox(height: 20),
        StatusLine(loading: _checking, error: _error),
        const SizedBox(height: 20),
        TextButton(
          onPressed: _checking ? null : _forgotPin,
          child: const Text('Forgot PIN?'),
        ),
        TextButton(
          onPressed: _checking ? null : () => confirmLogOut(context, ref),
          child: const Text('Use a different number'),
        ),
      ],
    );
  }
}
