import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/repositories/auth_repository.dart';
import '../providers/auth_provider.dart';
import '../widgets/auth_layout.dart';
import '../widgets/code_input.dart';

/// The user chooses this device's own PIN: after the one-time PIN, or
/// straight after the primary links this device. It must be done within
/// 15 minutes. The PIN is checked by the server on every app open.
class CreatePinScreen extends ConsumerStatefulWidget {
  const CreatePinScreen({super.key});

  @override
  ConsumerState<CreatePinScreen> createState() => _CreatePinScreenState();
}

class _CreatePinScreenState extends ConsumerState<CreatePinScreen> {
  final _pin = TextEditingController();

  /// The PIN from the first step, while the user types it again.
  String? _firstPin;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  void _onChanged(String pin) {
    if (_error != null) setState(() => _error = null);
    if (pin.length < pinLength || _saving) return;

    if (_firstPin == null) {
      _pin.clear();
      final problem = pinProblem(pin);
      setState(() {
        if (problem == null) {
          _firstPin = pin;
        } else {
          _error = problem;
        }
      });
    } else if (pin != _firstPin) {
      _pin.clear();
      setState(() {
        _firstPin = null;
        _error = 'PINs do not match. Please try again.';
      });
    } else {
      _save(pin);
    }
  }

  Future<void> _save(String pin) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _saving = true);
    try {
      // AuthGate then moves on to the app.
      await ref.read(authProvider.notifier).createPin(pin);
    } on AuthException catch (e) {
      if (e.code == 'one_time_pin_required' || e.code == 'pin_already_set') {
        // AuthGate is moving to another PIN screen: say why there.
        messenger.showSnackBar(SnackBar(content: Text(e.message)));
      }
      _failed(e.message);
    } catch (e) {
      _failed(e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _failed(String message) {
    if (!mounted) return;
    _pin.clear();
    setState(() {
      _firstPin = null;
      _error = message;
    });
  }

  void _startOver() {
    _pin.clear();
    setState(() {
      _firstPin = null;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final confirming = _firstPin != null;

    return PopScope(
      canPop: !confirming,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _startOver();
      },
      child: AuthLayout(
        children: [
          const AuthIcon(Icons.lock_outline_rounded),
          const SizedBox(height: 24),
          AuthHeading(
            title: confirming ? 'Confirm your PIN' : 'Create your PIN',
            message: confirming
                ? 'Enter the same PIN again.'
                : "Choose a $pinLength-digit PIN. You'll enter it every time "
                      'you open ChatWBee on this phone.',
          ),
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
          StatusLine(loading: _saving, error: _error),
          const SizedBox(height: 20),
          if (confirming)
            TextButton(
              onPressed: _saving ? null : _startOver,
              child: const Text('Start over'),
            ),
          TextButton(
            onPressed: _saving ? null : () => confirmLogOut(context, ref),
            child: const Text('Log out'),
          ),
        ],
      ),
    );
  }
}
