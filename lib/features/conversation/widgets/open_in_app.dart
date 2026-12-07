import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:open_filex/open_filex.dart';

import '../../auth/providers/auth_provider.dart';

/// Shows [file] in another app, e.g. a PDF reader. Coming back from it
/// doesn't ask for the PIN (see [AuthNotifier.keepUnlockedWhileAway]).
/// Returns why it couldn't be opened, or `null`.
Future<String?> openInAnotherApp(
  WidgetRef ref,
  File file, {
  String? mime,
}) async {
  final result = await ref
      .read(authProvider.notifier)
      .keepUnlockedWhileAway(() => OpenFilex.open(file.path, type: mime));
  return switch (result.type) {
    ResultType.done => null,
    ResultType.noAppToOpen => 'No app on this phone can open this file.',
    _ => result.message,
  };
}
