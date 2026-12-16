import 'package:flutter/widgets.dart';

/// Whether the app is in front of the user. Not "resumed" alone: with the
/// notification shade pulled down it's still on screen.
bool get isAppInForeground => switch (WidgetsBinding.instance.lifecycleState) {
  AppLifecycleState.hidden ||
  AppLifecycleState.paused ||
  AppLifecycleState.detached => false,
  _ => true,
};
