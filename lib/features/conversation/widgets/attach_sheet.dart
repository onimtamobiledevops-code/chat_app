import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';

/// Where to attach from.
enum AttachFrom {
  document('Document', Icons.insert_drive_file_rounded, Color(0xFF7F66FF)),
  camera('Camera', Icons.photo_camera_rounded, Color(0xFFFE2E74)),
  gallery('Gallery', Icons.photo_library_rounded, Color(0xFFC861FA)),
  audio('Audio', Icons.headphones_rounded, Color(0xFFF96533));

  const AttachFrom(this.label, this.icon, this.color);

  final String label;
  final IconData icon;
  final Color color;
}

/// The attach menu, as on WhatsApp: a card floating over the message box
/// with round colored buttons that pop in one after another.
Future<AttachFrom?> showAttachSheet(BuildContext context) =>
    showModalBottomSheet<AttachFrom>(
      context: context,
      backgroundColor: Colors.transparent,
      elevation: 0,
      barrierColor: Colors.black26,
      builder: (_) => const _AttachSheet(),
    );

class _AttachSheet extends StatefulWidget {
  const _AttachSheet();

  @override
  State<_AttachSheet> createState() => _AttachSheetState();
}

class _AttachSheetState extends State<_AttachSheet>
    with SingleTickerProviderStateMixin {
  late final AnimationController _in;

  @override
  void initState() {
    super.initState();
    _in = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    )..forward();
  }

  @override
  void dispose() {
    _in.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const options = AttachFrom.values;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 72),
        child: Material(
          color: context.surface,
          elevation: 6,
          shadowColor: Colors.black38,
          borderRadius: BorderRadius.circular(24),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 24, 8, 20),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                for (var i = 0; i < options.length; i++)
                  ScaleTransition(
                    scale: CurvedAnimation(
                      parent: _in,
                      curve: Interval(
                        i * 0.12,
                        0.64 + i * 0.12,
                        curve: Curves.easeOutBack,
                      ),
                    ),
                    child: _Option(options[i]),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Option extends StatelessWidget {
  final AttachFrom from;

  const _Option(this.from);

  @override
  Widget build(BuildContext context) => InkWell(
    key: ValueKey('attach-${from.name}'),
    borderRadius: BorderRadius.circular(16),
    onTap: () => Navigator.of(context).pop(from),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Two tones, the top a little lighter, as on WhatsApp.
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0.5, 0.5],
                colors: [
                  Color.lerp(from.color, Colors.white, 0.12)!,
                  from.color,
                ],
              ),
            ),
            child: Icon(from.icon, color: Colors.white, size: 26),
          ),
          const SizedBox(height: 8),
          Text(
            from.label,
            style: TextStyle(fontSize: 12.5, color: context.subtext),
          ),
        ],
      ),
    ),
  );
}
