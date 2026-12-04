import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/models.dart';
import '../providers/auth_provider.dart';
import '../widgets/auth_layout.dart';
import '../widgets/code_input.dart';

/// The first PIN step: the 4-digit one-time PIN an admin texts when the
/// account is approved (or sends again for a new phone or a forgotten
/// PIN). Next the user creates this device's own PIN.
class OneTimePinScreen extends ConsumerStatefulWidget {
  const OneTimePinScreen({super.key});

  @override
  ConsumerState<OneTimePinScreen> createState() => _OneTimePinScreenState();
}

class _OneTimePinScreenState extends ConsumerState<OneTimePinScreen> {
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
    if (pin.length == pinLength && !_checking) _submit(pin);
  }

  Future<void> _submit(String pin) async {
    setState(() => _checking = true);
    try {
      // On success AuthGate moves on to "Create your PIN".
      await ref.read(authProvider.notifier).enterOneTimePin(pin);
    } catch (e) {
      if (!mounted) return;
      _pin.clear();
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(authProvider).value;
    final pending = account?.device.role == DeviceRole.pending;

    return AuthLayout(
      children: [
        if (pending)
          Align(
            alignment: Alignment.centerLeft,
            child: IconButton(
              tooltip: 'Back to linking',
              onPressed: _checking
                  ? null
                  : () => ref.read(pendingChoiceProvider.notifier).cancel(),
              icon: const Icon(Icons.arrow_back_rounded),
            ),
          ),
        const AuthIcon(Icons.sms_outlined),
        const SizedBox(height: 24),
        AuthHeading(
          title: 'Enter your one-time PIN',
          message: pending
              ? 'Ask an admin to text a one-time PIN to '
                    '${account?.user.id ?? 'your number'}, then enter it here.'
              : 'We texted a $pinLength-digit PIN to '
                    '${account?.user.id ?? 'your number'} when your account '
                    'was approved.',
        ),
        const SizedBox(height: 36),
        CodeInput(
          controller: _pin,
          length: pinLength,
          autofocus: true,
          hasError: _error != null,
          onChanged: _onChanged,
        ),
        const SizedBox(height: 20),
        StatusLine(loading: _checking, error: _error),
        const SizedBox(height: 20),
        TextButton(
          onPressed: _checking ? null : _explainNewPin,
          child: const Text("Didn't get a PIN?"),
        ),
        TextButton(
          onPressed: _checking ? null : () => confirmLogOut(context, ref),
          child: const Text('Log out'),
        ),
      ],
    );
  }

  Future<void> _explainNewPin() => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Need a new PIN?'),
      content: const Text(
        'A one-time PIN works once and expires after a while. Ask an admin '
        'to send you a new one, then enter it here.',
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}
