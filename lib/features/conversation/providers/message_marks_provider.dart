import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/foreground.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/chat_repository.dart';
import '../../auth/providers/auth_provider.dart';

enum _Mark { star, pin }

/// The user's starred and pinned messages in an open chat
/// (MOBILE_INTEGRATION §7 "Starred and pinned messages"): read when it
/// opens, and every few seconds while it's open, for changes made on
/// another device. Starring or pinning shows at once, and goes back if the
/// server says no.
class MessageMarksNotifier extends AsyncNotifier<MessageMarks> {
  MessageMarksNotifier(this.chatId);

  final String chatId;

  static const refreshEvery = Duration(seconds: 5);

  ChatRepository get _repository => ref.read(chatRepositoryProvider);

  /// Changes on their way to the server, by mark and message: what they
  /// make it, and which ask it was. Only the last ask counts.
  final _asking = <(_Mark, String), (bool, int)>{};
  var _asks = 0;

  /// Bumped as each change starts and ends: marks read meanwhile may be
  /// from before it, so they wait for the next read.
  var _changes = 0;
  var _refreshing = false;

  @override
  Future<MessageMarks> build() async {
    // Read again after unlocking: after a wrong PIN there are none.
    ref.watch(appSessionProvider);
    final timer = Timer.periodic(refreshEvery, (_) => refresh());
    ref.onDispose(timer.cancel);
    try {
      return _withAsked(await _repository.fetchMarks(chatId));
    } on Object catch (e) {
      // The chat shows without them; the next read tries again.
      debugPrint('Marks of $chatId not read: $e');
      return const MessageMarks();
    }
  }

  /// Reads them again, keeping the changes still on their way. Not while
  /// the app is in the background or locked.
  Future<void> refresh() async {
    if (_refreshing || !ref.mounted || !isAppInForeground) return;
    if (!(ref.read(authProvider).value?.canUseApp ?? false)) return;
    _refreshing = true;
    final changes = _changes;
    try {
      final marks = await _repository.fetchMarks(chatId);
      if (ref.mounted && changes == _changes) {
        state = AsyncData(_withAsked(marks));
      }
    } on Object catch (e) {
      debugPrint('Reading the marks of $chatId failed: $e');
    } finally {
      _refreshing = false;
    }
  }

  Future<void> star(String messageId, bool on) =>
      _set(_Mark.star, messageId, on);

  Future<void> pin(String messageId, bool on) => _set(_Mark.pin, messageId, on);

  /// [messageId] was deleted: the server drops its marks too.
  void forget(String messageId) {
    final marks = state.value;
    if (marks != null && ref.mounted) {
      state = AsyncData(marks.without(messageId));
    }
  }

  Future<void> _set(_Mark mark, String messageId, bool on) async {
    final key = (mark, messageId);
    final ask = ++_asks;
    bool isLast() => _asking[key]?.$2 == ask;
    _asking[key] = (on, ask);
    _changes++;
    _show(mark, messageId, on);
    try {
      await (mark == _Mark.star
          ? _repository.setStarred(chatId, messageId, on)
          : _repository.setMessagePinned(chatId, messageId, on));
    } catch (_) {
      if (isLast()) {
        _asking.remove(key);
        _show(mark, messageId, !on);
      }
      rethrow;
    } finally {
      _changes++;
    }
    if (isLast()) _asking.remove(key);
  }

  void _show(_Mark mark, String messageId, bool on) {
    if (!ref.mounted) return;
    final marks = state.value ?? const MessageMarks();
    state = AsyncData(
      mark == _Mark.star
          ? marks.withStar(messageId, on)
          : marks.withPin(messageId, on),
    );
  }

  MessageMarks _withAsked(MessageMarks marks) {
    var shown = marks;
    for (final MapEntry(key: (mark, id), value: (on, _)) in _asking.entries) {
      shown = mark == _Mark.star
          ? shown.withStar(id, on)
          : shown.withPin(id, on);
    }
    return shown;
  }
}

final messageMarksProvider = AsyncNotifierProvider.autoDispose
    .family<MessageMarksNotifier, MessageMarks, String>(
      MessageMarksNotifier.new,
    );

/// Stars or unstars a message from outside its chat, e.g. the Starred
/// messages screen: through the chat's marks if it's open, so it shows
/// there too.
Future<void> setStarredIn(
  WidgetRef ref,
  String chatId,
  String messageId,
  bool on,
) => ref.exists(messageMarksProvider(chatId))
    ? ref.read(messageMarksProvider(chatId).notifier).star(messageId, on)
    : ref.read(chatRepositoryProvider).setStarred(chatId, messageId, on);
