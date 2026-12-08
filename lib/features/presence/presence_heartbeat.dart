import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/repositories/profile_repository.dart';

/// Shows this user online while the app is open on this phone
/// (MOBILE_INTEGRATION §6).
///
/// Presence is a lease: the server counts a device online only while it
/// has said so in the last 3 minutes. Once [start]ed, this says it again
/// every [every], and straight away when the network comes back, so an
/// app that is killed or crashes shows offline by itself.
class PresenceHeartbeat {
  PresenceHeartbeat({
    required Future<void> Function(bool online) send,
    required Stream<List<ConnectivityResult>> Function() networkChanges,
  }) : _send = send,
       _networkChanges = networkChanges;

  static const every = Duration(seconds: 60);

  final Future<void> Function(bool online) _send;
  final Stream<List<ConnectivityResult>> Function() _networkChanges;

  Timer? _beat;
  StreamSubscription<List<ConnectivityResult>>? _network;
  bool _connected = true;

  /// One update at a time, so the server gets them in order.
  Future<void> _sent = Future.value();

  bool get isRunning => _beat != null;

  /// The app is open and unlocked: online now and every [every], until
  /// [stop] or [cancel]. Not in the background (push handlers, a call
  /// answered from the lock screen): that would show the user online
  /// while they aren't.
  void start() {
    if (_beat != null || !_inForeground) return;
    _beat = Timer.periodic(every, (_) => unawaited(_say(true)));
    _connected = true;
    _network = _networkChanges().listen(
      _onNetwork,
      onError: (Object e) => debugPrint('Network changes: $e'),
    );
    unawaited(_say(true));
  }

  /// The app went to the background: offline. Completes once the server
  /// has it (or it failed), so `POST /auth/lock` can follow: a locked
  /// device can't say it.
  Future<void> stop() {
    if (_beat == null) return _sent;
    cancel();
    return _say(false);
  }

  /// Stops without a word, e.g. on logout, where the server drops the
  /// device anyway.
  void cancel() {
    _beat?.cancel();
    _beat = null;
    unawaited(_network?.cancel());
    _network = null;
  }

  void _onNetwork(List<ConnectivityResult> results) {
    final connected = results.any((r) => r != ConnectivityResult.none);
    final cameBack = connected && !_connected;
    _connected = connected;
    if (cameBack && _beat != null) unawaited(_say(true));
  }

  Future<void> _say(bool online) => _sent = _sent.then((_) async {
    try {
      await _send(online);
    } on Object catch (e) {
      // The next beat says it again.
      debugPrint('Presence update failed: $e');
    }
  });

  static bool get _inForeground =>
      switch (WidgetsBinding.instance.lifecycleState) {
        AppLifecycleState.hidden ||
        AppLifecycleState.paused ||
        AppLifecycleState.detached => false,
        _ => true,
      };
}

/// The phone's network changing, e.g. Wi-Fi coming back. Tests put a
/// stream of their own here.
final networkChangesProvider =
    Provider<Stream<List<ConnectivityResult>> Function()>(
      (ref) =>
          () => Connectivity().onConnectivityChanged,
    );

/// AuthGate starts it once the app is unlocked and stops it when the app
/// goes to the background.
final presenceHeartbeatProvider = Provider<PresenceHeartbeat>((ref) {
  final heartbeat = PresenceHeartbeat(
    send: (online) => ref.read(profileRepositoryProvider).setOnline(online),
    networkChanges: ref.watch(networkChangesProvider),
  );
  ref.onDispose(heartbeat.cancel);
  return heartbeat;
});
