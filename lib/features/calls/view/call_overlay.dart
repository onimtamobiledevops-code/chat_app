import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../data/models/call_models.dart';
import '../../../data/models/models.dart';
import '../../auth/providers/auth_provider.dart';
import '../providers/call_provider.dart';
import 'call_screen.dart';

/// The app's root navigator, so a call can come up over any screen.
final rootNavigatorKey = GlobalKey<NavigatorState>();

/// Calls [peer] (a person, or a group) in [chatId], and shows the call.
/// Says why in a snack bar if it can't.
Future<void> placeCall(
  BuildContext context,
  WidgetRef ref, {
  required String chatId,
  required User peer,
  required bool isGroup,
  required CallType type,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await ref
        .read(callProvider.notifier)
        .start(chatId: chatId, peer: peer, isGroup: isGroup, type: type);
  } on CallException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
  }
}

/// Wraps every screen (MaterialApp.builder): opens the call screen when a
/// call starts or rings, and shows a bar at the top to go back to a call
/// whose screen was closed. Never over the PIN screen: the bar asks for
/// the PIN instead.
class CallOverlay extends ConsumerStatefulWidget {
  final Widget child;

  const CallOverlay({super.key, required this.child});

  @override
  ConsumerState<CallOverlay> createState() => _CallOverlayState();
}

class _CallOverlayState extends ConsumerState<CallOverlay> {
  Route<void>? _screen;

  /// The call whose screen the user closed: it isn't opened again by
  /// itself.
  int? _closed;
  Timer? _tick;

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  bool get _canUseApp => ref.read(authProvider).value?.canUseApp ?? false;

  void _sync() {
    if (!mounted) return;
    final call = ref.read(callProvider);
    final screen = _screen;
    if (call == null) {
      if (screen != null) _close(screen);
      return;
    }
    if (screen == null &&
        call.isLive &&
        call.session != _closed &&
        _canUseApp &&
        !call.waitingForPin) {
      _open();
    }
  }

  void _open() {
    final navigator = rootNavigatorKey.currentState;
    final call = ref.read(callProvider);
    if (navigator == null || call == null || _screen != null) return;
    final route = MaterialPageRoute<void>(
      fullscreenDialog: true,
      settings: const RouteSettings(name: 'call'),
      builder: (_) => const CallScreen(),
    );
    setState(() => _screen = route);
    navigator.push(route).then((_) {
      if (!mounted || _screen != route) return;
      setState(() {
        _screen = null;
        _closed = ref.read(callProvider)?.session;
      });
    });
  }

  void _close(Route<void> route) {
    setState(() => _screen = null);
    final navigator = route.navigator;
    if (navigator == null || !route.isActive) return;
    if (route.isCurrent) {
      navigator.pop();
    } else {
      navigator.removeRoute(route);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(callProvider, (_, _) => Future.microtask(_sync));
    ref.listen(
      authProvider.select((auth) => auth.value?.canUseApp ?? false),
      (_, _) => Future.microtask(_sync),
    );
    final call = ref.watch(callProvider);
    final canUseApp = ref.watch(
      authProvider.select((auth) => auth.value?.canUseApp ?? false),
    );
    final showBar = call != null && call.isLive && _screen == null;

    final connected = call?.phase == CallPhase.connected;
    if (showBar && connected) {
      _tick ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else {
      _tick?.cancel();
      _tick = null;
    }
    if (!showBar) return widget.child;

    return Column(
      children: [
        _CallBar(
          call: call,
          canUseApp: canUseApp,
          onTap: canUseApp && !call.waitingForPin ? _open : null,
        ),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: widget.child,
          ),
        ),
      ],
    );
  }
}

class _CallBar extends StatelessWidget {
  final CallState call;
  final bool canUseApp;
  final VoidCallback? onTap;

  const _CallBar({required this.call, required this.canUseApp, this.onTap});

  String get _text {
    final name = call.peer.name;
    if (call.waitingForPin || !canUseApp) {
      return call.phase == CallPhase.incoming
          ? '$name is calling · enter your PIN to answer'
          : 'Enter your PIN to join the call with $name';
    }
    return switch (call.phase) {
      CallPhase.connected when call.connectedAt != null && !call.isHeld =>
        '$name · ${formatDuration(clock.now().difference(call.connectedAt!))}',
      CallPhase.incoming => '$name is calling · tap to answer',
      _ => '$name · ${call.status}',
    };
  }

  @override
  Widget build(BuildContext context) => Material(
    color: AppColors.accent,
    child: InkWell(
      key: const ValueKey('call-bar'),
      onTap: onTap,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Icon(
                call.type.isVideo ? Icons.videocam_rounded : Icons.call_rounded,
                color: Colors.white,
                size: 18,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              if (onTap != null)
                const Icon(
                  Icons.open_in_full_rounded,
                  color: Colors.white,
                  size: 16,
                ),
            ],
          ),
        ),
      ),
    ),
  );
}
