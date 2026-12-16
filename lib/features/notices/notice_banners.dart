import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/notice_models.dart';
import '../links/link_previews.dart';
import 'notices_provider.dart';

/// The notices an admin switched on, above the chat list. No close button:
/// they go when an admin switches them off.
///
/// While this is on screen it asks for them again as soon as an admin
/// changes one, when the app returns to the front, and every [every], in
/// case Firestore isn't connected.
class NoticeBanners extends ConsumerStatefulWidget {
  const NoticeBanners({super.key});

  static const every = Duration(minutes: 1);

  @override
  ConsumerState<NoticeBanners> createState() => _NoticeBannersState();
}

class _NoticeBannersState extends ConsumerState<NoticeBanners> {
  late final AppLifecycleListener _lifecycle;
  Timer? _again;

  @override
  void initState() {
    super.initState();
    _start();
    _lifecycle = AppLifecycleListener(
      onShow: _start,
      onHide: () => _again?.cancel(),
    );
  }

  @override
  void dispose() {
    _again?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  /// Asks now, and every [NoticeBanners.every] from now on.
  void _start() {
    _again?.cancel();
    _again = Timer.periodic(NoticeBanners.every, (_) => _refresh());
    _refresh();
  }

  void _refresh() => unawaited(ref.read(noticesProvider.notifier).refresh());

  @override
  Widget build(BuildContext context) {
    ref.listen(noticeChangesProvider, (_, changes) {
      if (!changes.isLoading && (changes.value ?? 0) > 0) _refresh();
    });
    final notices = ref.watch(noticesProvider);
    if (notices.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      child: Column(
        spacing: 8,
        children: [
          for (final notice in notices)
            _NoticeBanner(notice, key: ValueKey(notice.id)),
        ],
      ),
    );
  }
}

class _NoticeBanner extends ConsumerWidget {
  const _NoticeBanner(this.notice, {super.key});

  final AppNotice notice;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (light, dark, icon) = switch (notice.severity) {
      NoticeSeverity.info => (
        const Color(0xFF1D5FBF),
        const Color(0xFF8AB8FF),
        Icons.info_outline_rounded,
      ),
      NoticeSeverity.warning => (
        const Color(0xFF96580A),
        const Color(0xFFFFC55C),
        Icons.warning_amber_rounded,
      ),
      NoticeSeverity.critical => (
        const Color(0xFFBF2626),
        const Color(0xFFFF9B94),
        Icons.error_outline_rounded,
      ),
      NoticeSeverity.success => (
        const Color(0xFF15783A),
        const Color(0xFF7FDD9B),
        Icons.check_circle_outline_rounded,
      ),
    };
    final color = context.isDark ? dark : light;
    final text = Theme.of(context).textTheme;
    final link = notice.link;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          // The deeper shade in both: the dark theme's pale red would turn
          // brown.
          light.withValues(alpha: context.isDark ? 0.38 : 0.1),
          context.surface,
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (notice.title.isNotEmpty)
                  Text(
                    notice.title,
                    style: text.titleMedium?.copyWith(
                      fontSize: 15,
                      color: color,
                    ),
                  ),
                if (notice.message.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(top: notice.title.isEmpty ? 0 : 2),
                    child: Text(
                      notice.message,
                      style: text.bodyMedium?.copyWith(height: 1.35),
                    ),
                  ),
                if (link != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: FilledButton(
                      onPressed: () => openLink(context, ref, link),
                      style: FilledButton.styleFrom(
                        backgroundColor: color,
                        foregroundColor: context.isDark
                            ? Colors.black
                            : Colors.white,
                        minimumSize: const Size(0, 36),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                      ),
                      child: Text(notice.linkLabel),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
