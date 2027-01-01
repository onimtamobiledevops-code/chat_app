import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_face_liveness/flutter_face_liveness.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../providers/face_check.dart';

/// Face verification for the sign-up photo: the user fits their face in
/// the circle, blinks, then turns their head left. The photo it took opens by
/// itself for review; they apply it (the screen pops with the JPEG bytes) or retake it.
class SelfieVerificationScreen extends ConsumerStatefulWidget {
  const SelfieVerificationScreen({super.key});

  /// Only these two, in this order.
  static const actions = [LivenessAction.blink, LivenessAction.turnLeft];

  @override
  ConsumerState<SelfieVerificationScreen> createState() =>
      _SelfieVerificationScreenState();
}

class _SelfieVerificationScreenState
    extends ConsumerState<SelfieVerificationScreen> {
  static const _green = Color(0xFF22C55E);
  static const _panel = Color(0xFF1B1C22);

  late final FaceCheck _check;
  Uint8List? _photo;
  String? _failure;

  @override
  void initState() {
    super.initState();
    _check = ref.read(faceCheckFactoryProvider)(
      actions: SelfieVerificationScreen.actions,
      onPhoto: (photo) {
        if (!mounted) return;
        setState(() => _photo = photo);
        _review();
      },
      onFailed: (reason) {
        if (!mounted) return;
        setState(() {
          _photo = null;
          _failure = reason;
        });
      },
    );
    _check.start();
  }

  @override
  void dispose() {
    _check.dispose();
    super.dispose();
  }

  Future<void> _retake() async {
    setState(() {
      _photo = null;
      _failure = null;
    });
    await _check.restart();
  }

  /// Opens by itself once the photo is taken; the button opens it again if
  /// it was closed without a choice.
  Future<void> _review() async {
    final photo = _photo;
    if (photo == null) return;
    // Not over the tips (they open it once closed), nor after Cancel.
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final choice = await showModalBottomSheet<_Review>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => _ReviewSheet(photo),
    );
    if (!mounted) return;
    switch (choice) {
      case _Review.apply:
        Navigator.of(context).pop(photo);
      case _Review.retake:
        await _retake();
      case null:
        break;
    }
  }

  Future<void> _showTips() async {
    final hadPhoto = _photo != null;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => const _TipsSheet(),
    );
    // The photo was taken while the tips were open.
    if (mounted && !hadPhoto) await _review();
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: ListenableBuilder(
          listenable: _check,
          builder: (context, _) => Stack(
            fit: StackFit.expand,
            children: [
              if (_check.started) _check.preview(),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment(0, -0.55),
                    colors: [Color(0x99000000), Colors.transparent],
                  ),
                ),
              ),
              Column(
                children: [
                  SafeArea(bottom: false, child: _header()),
                  Expanded(child: _ring()),
                  _bottomPanel(),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
      child: Row(
        children: [
          TextButton(
            onPressed: () => Navigator.of(context).maybePop(),
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            child: const Text('Cancel', style: TextStyle(fontSize: 17)),
          ),
          const Expanded(
            child: Text(
              'Face Verification',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          IconButton(
            tooltip: 'How it works',
            onPressed: _showTips,
            color: Colors.white,
            icon: const Icon(Icons.info_rounded),
          ),
        ],
      ),
    );
  }

  /// How far along the challenges are, 0 to 1.
  double get _progress {
    if (_photo != null) return 1;
    if (_failure != null) return 0;
    final total = SelfieVerificationScreen.actions.length;
    return _check.completedActions.length.clamp(0, total) / total;
  }

  Widget _ring() {
    final done = _photo != null;
    final failed = _failure != null || _check.error != null;
    final warning = !done && !failed && _check.status.isError;
    return LayoutBuilder(
      builder: (context, constraints) {
        final diameter = math.min(
          constraints.maxWidth - 24,
          constraints.maxHeight - 32,
        );
        return Stack(
          alignment: Alignment.center,
          children: [
            TweenAnimationBuilder<double>(
              tween: Tween(end: _progress),
              duration: const Duration(milliseconds: 450),
              curve: Curves.easeOutCubic,
              builder: (context, progress, _) => CustomPaint(
                size: Size.square(diameter),
                painter: _RingPainter(
                  progress: progress,
                  base: failed
                      ? const Color(0xFFF87171)
                      : warning
                      ? const Color(0xFFF59E0B)
                      : Colors.white.withValues(alpha: 0.55),
                  fill: _green,
                ),
              ),
            ),
            AnimatedScale(
              scale: done ? 1 : 0,
              duration: const Duration(milliseconds: 350),
              curve: Curves.easeOutBack,
              child: Container(
                width: diameter * 0.17,
                height: diameter * 0.17,
                decoration: const BoxDecoration(
                  color: _green,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.check_rounded,
                  color: Colors.white,
                  size: diameter * 0.1,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _bottomPanel() {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(24, 12, 24, 20 + bottom),
      decoration: const BoxDecoration(
        color: _panel,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.white24,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 20),
          ..._panelContent(),
        ],
      ),
    );
  }

  List<Widget> _panelContent() {
    final cameraError = _check.error;
    if (cameraError != null) {
      return [
        _message(
          icon: _failedIcon(),
          title: "Couldn't open the camera",
          subtitle: cameraError,
        ),
        _action(Icons.refresh_rounded, 'Try again', _retake),
      ];
    }
    if (_failure case final reason?) {
      // The library's reasons, e.g. "Session timed out", have no full stop.
      final sentence = reason.endsWith('.') ? reason : '$reason.';
      return [
        _message(
          icon: _failedIcon(),
          title: 'Verification failed',
          subtitle:
              '$sentence Use good light and keep only your face in the '
              'circle.',
        ),
        _action(Icons.refresh_rounded, 'Try again', _retake),
      ];
    }
    if (_photo != null) {
      return [
        _message(
          icon: _capturedIcon(),
          title: 'Photo captured!',
          subtitle: 'Looks great — apply it or try again for a better shot.',
        ),
        _action(Icons.image_rounded, 'Review photo', _review),
      ];
    }
    if (_check.status == DetectionStatus.completed) {
      return [
        _message(
          icon: const _IconDisc(
            color: Colors.white12,
            child: SizedBox.square(
              dimension: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: Colors.white,
              ),
            ),
          ),
          title: 'Taking your photo…',
          subtitle: 'Hold still for a moment.',
        ),
        const SizedBox(height: 52),
      ];
    }

    final action = _check.currentAction;
    final doing =
        action != null &&
        (_check.status == DetectionStatus.ready ||
            _check.status == DetectionStatus.actionInProgress);
    return [
      _message(
        icon: _IconDisc(
          color: Colors.white12,
          child: Icon(
            doing ? _iconFor(action) : Icons.face_rounded,
            color: Colors.white,
            size: 28,
          ),
        ),
        title: doing ? _instructionFor(action) : _hintFor(_check.status),
        subtitle: doing
            ? 'Step ${_check.completedActions.length + 1} of '
                  '${SelfieVerificationScreen.actions.length}'
            : 'Then blink, and turn your head left.',
      ),
      SizedBox(
        height: 52,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (final (i, step)
                in SelfieVerificationScreen.actions.indexed) ...[
              if (i > 0) const SizedBox(width: 10),
              _StepChip(
                label: _labelFor(step),
                icon: _iconFor(step),
                done: _check.completedActions.contains(step),
                current: doing && step == action,
              ),
            ],
          ],
        ),
      ),
    ];
  }

  Widget _message({
    required Widget icon,
    required String title,
    required String subtitle,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Row(
        children: [
          icon,
          const SizedBox(width: 18),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 21,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: const TextStyle(
                    color: Colors.white60,
                    fontSize: 15,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _action(IconData icon, String label, VoidCallback onPressed) {
    return SizedBox(
      height: 52,
      child: FilledButton.icon(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 28),
          textStyle: Theme.of(
            context,
          ).textTheme.labelLarge?.copyWith(fontSize: 17),
        ),
        icon: Icon(icon),
        label: Text(label),
      ),
    );
  }

  Widget _capturedIcon() => _IconDisc(
    color: const Color(0xFFDCFCE7),
    child: Container(
      width: 30,
      height: 30,
      decoration: const BoxDecoration(color: _green, shape: BoxShape.circle),
      child: const Icon(Icons.check_rounded, color: Colors.white, size: 20),
    ),
  );

  Widget _failedIcon() => const _IconDisc(
    color: Color(0x33EF4444),
    child: Icon(
      Icons.error_outline_rounded,
      color: Color(0xFFF87171),
      size: 30,
    ),
  );

  static IconData _iconFor(LivenessAction action) => switch (action) {
    LivenessAction.blink => Icons.visibility_rounded,
    LivenessAction.turnLeft => Icons.arrow_back_rounded,
    _ => Icons.face_rounded,
  };

  static String _labelFor(LivenessAction action) => switch (action) {
    LivenessAction.blink => 'Blink',
    LivenessAction.turnLeft => 'Turn left',
    _ => action.shortLabel,
  };

  static String _instructionFor(LivenessAction action) => switch (action) {
    LivenessAction.blink => 'Blink your eyes',
    LivenessAction.turnLeft => 'Slowly turn your head left',
    _ => action.instruction,
  };

  static String _hintFor(DetectionStatus status) => switch (status) {
    DetectionStatus.multipleFaces => 'Only one face, please',
    DetectionStatus.faceTooFar => 'Move a little closer',
    DetectionStatus.faceTooClose => 'Move back a little',
    DetectionStatus.lowLight => 'Find some better light',
    DetectionStatus.overExposed => 'Too bright behind you',
    DetectionStatus.blurry => 'Hold your phone steady',
    DetectionStatus.fakeDetected => 'Use your real face',
    _ => 'Fit your face in the circle',
  };
}

enum _Review { apply, retake }

/// The circle the face goes in: a faint outer ring, then a thick ring that
/// fills green as the challenges are done.
class _RingPainter extends CustomPainter {
  final double progress;
  final Color base;
  final Color fill;

  const _RingPainter({
    required this.progress,
    required this.base,
    required this.fill,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - 14;
    canvas.drawCircle(
      center,
      radius + 10,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = Colors.white.withValues(alpha: 0.3),
    );
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6;
    canvas.drawCircle(center, radius, ring..color = base);
    if (progress > 0) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        2 * math.pi * progress,
        false,
        ring
          ..color = fill
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.progress != progress || old.base != base || old.fill != fill;
}

class _IconDisc extends StatelessWidget {
  final Color color;
  final Widget child;

  const _IconDisc({required this.color, required this.child});

  @override
  Widget build(BuildContext context) => Container(
    width: 60,
    height: 60,
    alignment: Alignment.center,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    child: child,
  );
}

/// One challenge: done, being done, or still to come.
class _StepChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool done;
  final bool current;

  const _StepChip({
    required this.label,
    required this.icon,
    required this.done,
    required this.current,
  });

  @override
  Widget build(BuildContext context) {
    const green = Color(0xFF22C55E);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: BoxDecoration(
        color: done ? green.withValues(alpha: 0.18) : Colors.white10,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: current
              ? Colors.white70
              : done
              ? green.withValues(alpha: 0.6)
              : Colors.transparent,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            done ? Icons.check_circle_rounded : icon,
            size: 18,
            color: done ? green : Colors.white70,
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              color: done ? green : Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// The photo it took, to apply or retake.
class _ReviewSheet extends StatelessWidget {
  final Uint8List photo;

  const _ReviewSheet(this.photo);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(
                    color: Color(0xFFDCFCE7),
                    shape: BoxShape.circle,
                  ),
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: const BoxDecoration(
                      color: Color(0xFF22C55E),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.check_rounded,
                      color: Colors.white,
                      size: 16,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                const Expanded(
                  child: Text(
                    'Photo captured',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(),
                  style: IconButton.styleFrom(
                    backgroundColor: scheme.surfaceContainerHighest,
                  ),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 18),
            ClipRRect(
              borderRadius: BorderRadius.circular(28),
              child: AspectRatio(
                aspectRatio: 1,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.memory(
                      photo,
                      fit: BoxFit.cover,
                      semanticLabel: 'Your photo',
                    ),
                    const Positioned(
                      right: 14,
                      bottom: 14,
                      child: _VerifiedChip(),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Make sure your face is clearly visible and well-lit before '
              'applying.',
              style: TextStyle(color: context.subtext, fontSize: 14),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: SizedBox(
                    height: 56,
                    child: FilledButton.icon(
                      onPressed: () =>
                          Navigator.of(context).pop(_Review.retake),
                      style: FilledButton.styleFrom(
                        backgroundColor: scheme.surfaceContainerHighest,
                        foregroundColor: scheme.onSurface,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(18),
                        ),
                      ),
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Retake'),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 3,
                  child: SizedBox(
                    height: 56,
                    child: FilledButton.icon(
                      onPressed: () => Navigator.of(context).pop(_Review.apply),
                      style: FilledButton.styleFrom(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(18),
                        ),
                      ),
                      icon: const Icon(Icons.check_rounded),
                      label: const Text('Apply photo'),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _VerifiedChip extends StatelessWidget {
  const _VerifiedChip();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 6)],
    ),
    child: const Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.verified_user_rounded, color: Color(0xFF22C55E), size: 18),
        SizedBox(width: 6),
        Text(
          'Liveness verified',
          style: TextStyle(
            color: Color(0xFF1A1C29),
            fontSize: 14,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    ),
  );
}

/// What to do, from the ⓘ button.
class _TipsSheet extends StatelessWidget {
  const _TipsSheet();

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    Widget step(int number, String text) => Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        children: [
          CircleAvatar(
            radius: 14,
            backgroundColor: primary.withValues(alpha: 0.12),
            child: Text(
              '$number',
              style: TextStyle(color: primary, fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 16))),
        ],
      ),
    );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'How it works',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 18),
            step(1, 'Fit your face inside the circle'),
            step(2, 'Blink your eyes'),
            step(3, 'Slowly turn your head left'),
            const SizedBox(height: 4),
            Text(
              'Use good light. No sunglasses or hat.',
              style: TextStyle(color: context.subtext),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
              ),
              child: const Text('Got it'),
            ),
          ],
        ),
      ),
    );
  }
}
