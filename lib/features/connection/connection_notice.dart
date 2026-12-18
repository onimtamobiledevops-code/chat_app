import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import 'connection_provider.dart';

/// The calm notice above a list while ChatWBee can't be reached
/// (MOBILE_INTEGRATION §15 "Lost connection"). Not an error: the app tries
/// again by itself, and the notice goes once it gets through.
class ConnectionNotice extends ConsumerWidget {
  final EdgeInsets margin;

  const ConnectionNotice({
    super.key,
    this.margin = const EdgeInsets.fromLTRB(16, 0, 16, 8),
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notice = ref.watch(connectionProvider.select((c) => c.notice));
    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      alignment: Alignment.topCenter,
      child: notice == null
          ? const SizedBox(width: double.infinity)
          : Container(
              key: const ValueKey('connection-notice'),
              width: double.infinity,
              margin: margin,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: context.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: context.subtext.withValues(alpha: 0.2),
                ),
              ),
              child: Row(
                children: [
                  if (notice == Disconnected.offline)
                    Icon(
                      Icons.wifi_off_rounded,
                      size: 20,
                      color: context.subtext,
                    )
                  else
                    SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: context.subtext,
                      ),
                    ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          notice == Disconnected.offline
                              ? "You're offline"
                              : 'Trying to reconnect…',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'It will update by itself when the connection is '
                          'back',
                          style: TextStyle(
                            fontSize: 13,
                            color: context.subtext,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
