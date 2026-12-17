import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/notice_models.dart';
import '../links/link_previews.dart';
import 'notices_provider.dart';

/// The notices an admin switched on, as one icon in the chat list's app
/// bar: the most serious one's, blinking until they're opened. Tapping it
/// shows them all. No close button: they go when an admin switches them
/// off.
///
/// While this is on screen it asks for them again as soon as an admin
/// changes one, when the app returns to the front, and every [every], in
/// case Firestore isn't connected.
class NoticeButton extends ConsumerStatefulWidget {
  const NoticeButton({super.key});

  static const every = Duration(minutes: 1);

  /// From bright to faint, or back.
  static const blink = Duration(milliseconds: 800);

  @override
  ConsumerState<NoticeButton> createState() => _NoticeButtonState();
}

class _NoticeButtonState extends ConsumerState<NoticeButton> {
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

  /// Asks now, and every [NoticeButton.every] from now on.
  void _start() {
    _again?.cancel();
    _again = Timer.periodic(NoticeButton.every, (_) => _refresh());
    _refresh();
  }

  void _refresh() => unawaited(ref.read(noticesProvider.notifier).refresh());

  Future<void> _open() {
    ref.read(openedNoticesProvider.notifier).add(ref.read(noticesProvider));
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const _NoticeSheet(),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(noticeChangesProvider, (_, changes) {
      if (!changes.isLoading && (changes.value ?? 0) > 0) _refresh();
    });
    final notices = ref.watch(noticesProvider);
    final opened = ref.watch(openedNoticesProvider);
    if (notices.isEmpty) return const SizedBox.shrink();
    // Newest first among equals.
    final top = notices.reduce((a, b) => _rank(b) < _rank(a) ? b : a);
    final look = _Look.of(context, top.severity);
    return _Blink(
      on:
          !notices.every(opened.contains) &&
          !MediaQuery.disableAnimationsOf(context),
      child: IconButton(
        onPressed: _open,
        tooltip: notices.length == 1
            ? (top.title.isEmpty ? 'Notice' : top.title)
            : '${notices.length} notices',
        style: IconButton.styleFrom(backgroundColor: look.tint),
        icon: Badge(
          isLabelVisible: notices.length > 1,
          label: Text('${notices.length}'),
          backgroundColor: look.color,
          textColor: look.onColor,
          child: Icon(look.icon, color: look.color),
        ),
      ),
    );
  }

  static int _rank(AppNotice notice) => switch (notice.severity) {
    NoticeSeverity.critical => 0,
    NoticeSeverity.warning => 1,
    NoticeSeverity.info => 2,
    NoticeSeverity.success => 3,
  };
}

/// Fades [child] in and out while [on].
class _Blink extends StatefulWidget {
  const _Blink({required this.on, required this.child});

  final bool on;
  final Widget child;

  @override
  State<_Blink> createState() => _BlinkState();
}

class _BlinkState extends State<_Blink> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: NoticeButton.blink,
    value: 1,
  );

  @override
  void initState() {
    super.initState();
    _update();
  }

  @override
  void didUpdateWidget(_Blink old) {
    super.didUpdateWidget(old);
    if (old.on != widget.on) _update();
  }

  void _update() {
    if (widget.on) {
      _controller.repeat(min: 0.25, max: 1, reverse: true);
    } else {
      _controller
        ..stop()
        ..value = 1;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
    child: widget.child,
  );
}

/// The notices: one shown large, several as a list. It follows an admin's
/// changes, and closes when they switch the last one off. Closing it
/// leaves the notices as they are.
class _NoticeSheet extends ConsumerWidget {
  const _NoticeSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final route = ModalRoute.of(context);
    ref.listen(noticesProvider, (_, notices) {
      if (notices.isNotEmpty) {
        // Seen as they come.
        ref.read(openedNoticesProvider.notifier).add(notices);
      } else if (route != null && route.isCurrent) {
        Navigator.of(context).pop();
      }
    });
    final notices = ref.watch(noticesProvider);
    final linked = notices.any((notice) => notice.link != null);
    final close = Text(
      notices.length > 1
          ? 'Close'
          : linked
          ? 'Later'
          : 'OK',
    );
    void done() => Navigator.of(context).pop();
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (notices.length == 1)
              _OneNotice(notices.single, key: ValueKey(notices.single.id))
            else ...[
              Semantics(
                header: true,
                child: Text(
                  '${notices.length} notices',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              const SizedBox(height: 4),
              for (final (i, notice) in notices.indexed) ...[
                if (i > 0) const Divider(height: 1),
                _NoticeRow(notice, key: ValueKey(notice.id)),
              ],
            ],
            const SizedBox(height: 8),
            // The main button when there's nothing else to do.
            if (linked)
              TextButton(
                onPressed: done,
                style: TextButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                child: close,
              )
            else
              FilledButton.tonal(
                onPressed: done,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                child: close,
              ),
          ],
        ),
      ),
    );
  }
}

/// A severity's colour and icon: blue, amber, red and green.
class _Look {
  _Look._(BuildContext context, Color light, Color dark, this.icon)
    : color = context.isDark ? dark : light,
      onColor = context.isDark ? Colors.black : Colors.white,
      tint = Color.alphaBlend(
        // The deeper shade in both: the dark theme's pale red would turn
        // brown.
        light.withValues(alpha: context.isDark ? 0.38 : 0.1),
        context.surface,
      );

  factory _Look.of(BuildContext context, NoticeSeverity severity) =>
      switch (severity) {
        NoticeSeverity.info => _Look._(
          context,
          const Color(0xFF1D5FBF),
          const Color(0xFF8AB8FF),
          Icons.info_outline_rounded,
        ),
        NoticeSeverity.warning => _Look._(
          context,
          const Color(0xFF96580A),
          const Color(0xFFFFC55C),
          Icons.warning_amber_rounded,
        ),
        NoticeSeverity.critical => _Look._(
          context,
          const Color(0xFFBF2626),
          const Color(0xFFFF9B94),
          Icons.error_outline_rounded,
        ),
        NoticeSeverity.success => _Look._(
          context,
          const Color(0xFF15783A),
          const Color(0xFF7FDD9B),
          Icons.check_circle_outline_rounded,
        ),
      };

  final IconData icon;

  /// For the icon and the link's button.
  final Color color;

  /// On [color].
  final Color onColor;

  /// Behind the icon.
  final Color tint;
}

/// A severity's icon on a tinted circle.
class _Badge extends StatelessWidget {
  const _Badge(this.look, {required this.size});

  final _Look look;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: look.tint, shape: BoxShape.circle),
    child: Icon(look.icon, color: look.color, size: size / 2),
  );
}

/// Opens [link], closing the sheet once it's open.
Future<void> _follow(BuildContext context, WidgetRef ref, Uri link) async {
  final navigator = Navigator.of(context);
  if (await openLink(context, ref, link) && context.mounted) navigator.pop();
}

/// The only notice: large and centred, its link a button across the sheet.
class _OneNotice extends ConsumerWidget {
  const _OneNotice(this.notice, {super.key});

  final AppNotice notice;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final look = _Look.of(context, notice.severity);
    final text = Theme.of(context).textTheme;
    final link = notice.link;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(child: _Badge(look, size: 72)),
        const SizedBox(height: 16),
        if (notice.title.isNotEmpty)
          Text(
            notice.title,
            textAlign: TextAlign.center,
            style: text.titleLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
        if (notice.message.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(top: notice.title.isEmpty ? 0 : 8),
            child: Text(
              notice.message,
              textAlign: TextAlign.center,
              style: text.bodyLarge?.copyWith(
                color: context.subtext,
                height: 1.4,
              ),
            ),
          ),
        if (link != null)
          Padding(
            padding: const EdgeInsets.only(top: 24),
            child: FilledButton(
              onPressed: () => _follow(context, ref, link),
              style: FilledButton.styleFrom(
                backgroundColor: look.color,
                foregroundColor: look.onColor,
                minimumSize: const Size.fromHeight(48),
              ),
              child: Text(notice.linkLabel),
            ),
          ),
        const SizedBox(height: 8),
      ],
    );
  }
}

/// One of several notices.
class _NoticeRow extends ConsumerWidget {
  const _NoticeRow(this.notice, {super.key});

  final AppNotice notice;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final look = _Look.of(context, notice.severity);
    final text = Theme.of(context).textTheme;
    final link = notice.link;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Badge(look, size: 44),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (notice.title.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(notice.title, style: text.titleMedium),
                  ),
                if (notice.message.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(top: notice.title.isEmpty ? 2 : 4),
                    child: Text(
                      notice.message,
                      style: text.bodyMedium?.copyWith(
                        color: context.subtext,
                        height: 1.35,
                      ),
                    ),
                  ),
                if (link != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: FilledButton(
                      onPressed: () => _follow(context, ref, link),
                      style: FilledButton.styleFrom(
                        backgroundColor: look.color,
                        foregroundColor: look.onColor,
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
