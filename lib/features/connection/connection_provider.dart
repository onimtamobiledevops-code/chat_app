import 'dart:async';
import 'dart:math' as math;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/utils/foreground.dart';
import '../calls/providers/call_history_provider.dart';
import '../chats/providers/chats_provider.dart';
import '../notices/notices_provider.dart';
import '../presence/presence_heartbeat.dart';
import '../status/providers/statuses_provider.dart';

/// What the calm notice says while ChatWBee can't be reached.
enum Disconnected {
  /// The phone has a network, but requests get no answer.
  reconnecting,

  /// The phone has no network.
  offline,
}

@immutable
class ServerConnection {
  /// What the notice says; null while it isn't shown.
  final Disconnected? notice;

  /// Goes up each time requests are answered again after some weren't:
  /// what couldn't be loaded meanwhile is loaded then.
  final int comebacks;

  const ServerConnection({this.notice, this.comebacks = 0});

  @override
  bool operator ==(Object other) =>
      other is ServerConnection &&
      other.notice == notice &&
      other.comebacks == comebacks;

  @override
  int get hashCode => Object.hash(notice, comebacks);
}

/// Whether ChatWBee can be reached (MOBILE_INTEGRATION §15 "Lost
/// connection"), as the web app does it: a request that gets no answer at
/// all isn't an error to show. After [showAfter] without answers a calm
/// notice says so, the app tries again by itself, and the notice goes once
/// a request is answered.
class ConnectionNotifier extends Notifier<ServerConnection> {
  static const showAfter = Duration(seconds: 4);

  /// Waits between tries, growing to the last.
  static const retryAfter = [
    Duration(seconds: 3),
    Duration(seconds: 5),
    Duration(seconds: 10),
    Duration(seconds: 20),
    Duration(seconds: 30),
  ];

  /// The last request got no answer.
  bool _lost = false;

  /// The phone says it has no network.
  bool _noNetwork = false;

  Timer? _show;
  Timer? _retry;
  int _tries = 0;

  @override
  ServerConnection build() {
    final reached = ref
        .watch(apiClientProvider)
        .reached
        .listen((answered) => answered ? _answered() : _unanswered());
    final network = ref
        .watch(networkChangesProvider)()
        .listen(_onNetwork, onError: (Object _) {});
    ref.onDispose(() {
      reached.cancel();
      network.cancel();
      _show?.cancel();
      _retry?.cancel();
    });
    return const ServerConnection();
  }

  Disconnected get _why =>
      _noNetwork ? Disconnected.offline : Disconnected.reconnecting;

  void _onNetwork(List<ConnectivityResult> results) {
    final none =
        results.isNotEmpty &&
        results.every((r) => r == ConnectivityResult.none);
    final hadNone = _noNetwork;
    _noNetwork = none;
    if (none) return _unanswered();
    // Back: no need to wait for the next try.
    if (hadNone && _lost) {
      if (state.notice != null) _say(_why);
      _tryAgain();
    }
  }

  void _say(Disconnected? notice) =>
      state = ServerConnection(notice: notice, comebacks: state.comebacks);

  void _unanswered() {
    if (_lost) {
      if (state.notice != null && state.notice != _why) _say(_why);
      return;
    }
    _lost = true;
    _tries = 0;
    _show = Timer(showAfter, () => _say(_why));
    _waitToTry();
  }

  void _answered() {
    if (!_lost) return;
    _lost = false;
    _show?.cancel();
    _retry?.cancel();
    state = ServerConnection(comebacks: state.comebacks + 1);
    _reload();
  }

  void _waitToTry() {
    _retry?.cancel();
    final wait = retryAfter[math.min(_tries, retryAfter.length - 1)];
    _retry = Timer(wait, () {
      _tries++;
      _tryAgain();
    });
  }

  /// Any answer will do: the notices are small, and needed most now. Only
  /// while [_lost]: [_answered] stops the tries.
  void _tryAgain() {
    if (isAppInForeground) {
      unawaited(ref.read(noticesProvider.notifier).refresh());
    }
    _waitToTry();
  }

  /// What may not have loaded while there were no answers.
  void _reload() {
    for (final refresh in [
      if (ref.exists(chatsProvider)) ref.read(chatsProvider.notifier).refresh,
      if (ref.exists(callHistoryProvider))
        ref.read(callHistoryProvider.notifier).refresh,
      if (ref.exists(statusesProvider))
        ref.read(statusesProvider.notifier).refresh,
    ]) {
      unawaited(
        refresh().catchError(
          (Object e) => debugPrint('Reloading after reconnecting failed: $e'),
        ),
      );
    }
  }
}

final connectionProvider =
    NotifierProvider<ConnectionNotifier, ServerConnection>(
      ConnectionNotifier.new,
    );

/// Whether [error] is a request that got no answer at all: it shows as the
/// calm notice, not as an error.
bool isUnanswered(Object? error) =>
    error is ApiException && error.isNetworkError;
