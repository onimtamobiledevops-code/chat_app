import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/repositories/e2ee_repository.dart';
import '../../auth/providers/auth_provider.dart';
import '../../auth/widgets/auth_layout.dart';
import '../providers/e2ee_provider.dart';

enum RecoveryMode {
  /// A primary that lost its history keyring (e.g. reinstalled) opens the
  /// backup.
  download,

  /// A pending device restores the account and becomes the primary; every
  /// other device is signed out.
  restore,
}

/// Asks for the recovery code, to read old messages again
/// (MOBILE_INTEGRATION §5.9 "Restoring on a new phone"). Without it, the
/// user can only start over.
class RecoveryCodeEntryScreen extends ConsumerStatefulWidget {
  final RecoveryMode mode;

  const RecoveryCodeEntryScreen({super.key, required this.mode});

  @override
  ConsumerState<RecoveryCodeEntryScreen> createState() =>
      _RecoveryCodeEntryScreenState();
}

class _RecoveryCodeEntryScreenState
    extends ConsumerState<RecoveryCodeEntryScreen> {
  final _code = TextEditingController();
  bool _working = false;
  String? _error;
  bool _noBackup = false;

  /// Too many wrong codes: none can be tried until then
  /// (MOBILE_INTEGRATION §15, `recovery_temporarily_blocked`).
  DateTime? _blockedUntil;
  Timer? _countdown;

  bool get _restoring => widget.mode == RecoveryMode.restore;

  @override
  void dispose() {
    _countdown?.cancel();
    _code.dispose();
    super.dispose();
  }

  void _block(DateTime until) {
    _blockedUntil = until;
    _countdown?.cancel();
    _countdown = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (!clock.now().isBefore(until)) {
        _countdown?.cancel();
        setState(() {
          _blockedUntil = null;
          _error = null;
        });
      } else {
        setState(() {});
      }
    });
  }

  /// "Too many tries. Try again in 4:59."
  String? get _blockedText {
    final until = _blockedUntil;
    if (until == null) return null;
    final left = until.difference(clock.now());
    final seconds = left.inSeconds < 0 ? 0 : left.inSeconds;
    final clockText =
        '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
    return 'Too many tries. Try again in $clockText.';
  }

  Future<void> _submit() async {
    if (_working) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      if (_restoring) {
        final account = ref.read(authProvider).value;
        if (account == null) return;
        await ref
            .read(e2eeRepositoryProvider)
            .restore(account, _code.text, becomePrimary: true);
        // Now the primary: AuthGate moves on to the chats.
        await ref.read(authProvider.notifier).refresh();
      } else {
        await ref.read(e2eeProvider.notifier).restore(_code.text);
      }
    } on E2eeException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _noBackup = e.code == 'no_backup';
          final retryAt = e.retryAt;
          if (retryAt != null) _block(retryAt);
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _startOver() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Start over without the code?'),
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
      if (_restoring) {
        await ref.read(authProvider.notifier).startOver();
      } else {
        // AuthGate then shows a new recovery code to write down.
        await ref.read(e2eeProvider.notifier).startOver();
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AuthLayout(
      children: [
        if (_restoring)
          Align(
            alignment: Alignment.centerLeft,
            child: IconButton(
              tooltip: 'Back to linking',
              onPressed: _working
                  ? null
                  : () => ref.read(pendingChoiceProvider.notifier).cancel(),
              icon: const Icon(Icons.arrow_back_rounded),
            ),
          ),
        const AuthIcon(Icons.key_rounded),
        const SizedBox(height: 24),
        AuthHeading(
          title: 'Enter your recovery code',
          message: _restoring
              ? 'This phone becomes your primary phone and your old messages '
                    'come back. Your other devices will be signed out.'
              : 'Your messages are end-to-end encrypted. Enter the 30-character '
                    'recovery code you wrote down to read them on this phone.',
        ),
        const SizedBox(height: 28),
        TextField(
          controller: _code,
          enabled: !_working,
          autofocus: true,
          minLines: 2,
          maxLines: 2,
          textCapitalization: TextCapitalization.characters,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: TextInputType.visiblePassword,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
          style: const TextStyle(
            fontFamily: 'monospace',
            fontSize: 18,
            letterSpacing: 2,
          ),
          decoration: const InputDecoration(
            hintText: 'XXXXX-XXXXX-XXXXX-XXXXX-XXXXX-XXXXX',
          ),
        ),
        const SizedBox(height: 16),
        StatusLine(loading: _working, error: _blockedText ?? _error),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _working || _blockedUntil != null ? null : _submit,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          child: Text(_restoring ? 'Restore' : 'Continue'),
        ),
        const SizedBox(height: 12),
        TextButton(
          onPressed: _working ? null : _startOver,
          style: _noBackup
              ? TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.error,
                )
              : null,
          child: const Text("I don't have my recovery code"),
        ),
        TextButton(
          onPressed: _working ? null : () => confirmLogOut(context, ref),
          child: const Text('Log out'),
        ),
      ],
    );
  }
}
