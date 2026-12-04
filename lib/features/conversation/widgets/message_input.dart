import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../auth/providers/auth_provider.dart';

/// A recorded voice message, ready to send.
typedef VoiceNote = ({String path, int seconds});

class MessageInput extends ConsumerStatefulWidget {
  final ValueChanged<String> onSend;

  /// `true` when the user starts typing, `false` when the box is cleared.
  final ValueChanged<bool>? onTypingChanged;

  /// The attach button: photos, camera, files.
  final VoidCallback? onAttach;

  /// A recorded voice message. Without it the mic button is hidden.
  final ValueChanged<VoiceNote>? onVoice;

  /// Above the text box, e.g. the message being replied to or edited.
  final Widget? banner;

  /// While editing: the text being changed. The send button saves.
  final String? editingText;

  const MessageInput({
    super.key,
    required this.onSend,
    this.onTypingChanged,
    this.onAttach,
    this.onVoice,
    this.banner,
    this.editingText,
  });

  @override
  ConsumerState<MessageInput> createState() => _MessageInputState();
}

class _MessageInputState extends ConsumerState<MessageInput> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  bool _hasText = false;

  AudioRecorder? _recorder;
  bool _recording = false;
  Duration _recorded = Duration.zero;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() {
      final has = _controller.text.trim().isNotEmpty;
      if (has != _hasText) {
        setState(() => _hasText = has);
        if (widget.editingText == null) widget.onTypingChanged?.call(has);
      }
    });
  }

  @override
  void didUpdateWidget(MessageInput old) {
    super.didUpdateWidget(old);
    final editing = widget.editingText;
    if (editing != old.editingText) {
      _controller.text = editing ?? '';
      if (editing != null) {
        _controller.selection = TextSelection.collapsed(offset: editing.length);
      }
    }
    if ((editing != null && old.editingText == null) ||
        (widget.banner != null && old.banner == null)) {
      _focus.requestFocus();
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    if (_recording) _recorder?.cancel();
    _recorder?.dispose();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _send() {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    widget.onSend(text);
    _controller.clear();
  }

  Future<void> _startRecording() async {
    final recorder = _recorder ??= AudioRecorder();
    // The permission prompt can take the app to the background on Android.
    final allowed = await ref
        .read(authProvider.notifier)
        .keepUnlockedWhile(recorder.hasPermission);
    if (!mounted) return;
    if (!allowed) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Allow microphone access to record voice messages.'),
        ),
      );
      return;
    }
    final folder = await getTemporaryDirectory();
    final path =
        '${folder.path}/voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
    try {
      await recorder.start(
        const RecordConfig(encoder: AudioEncoder.aacLc),
        path: path,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text("Couldn't start recording: $e")));
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _recording = true;
      _recorded = Duration.zero;
    });
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _recorded += const Duration(seconds: 1));
    });
  }

  Future<void> _stopRecording({required bool send}) async {
    _ticker?.cancel();
    _ticker = null;
    final recorder = _recorder;
    final seconds = _recorded.inSeconds;
    setState(() => _recording = false);
    if (recorder == null) return;
    if (!send) {
      await recorder.cancel();
      return;
    }
    final path = await recorder.stop();
    if (path == null) return;
    if (seconds < 1) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Hold on a little longer to record.')),
        );
      }
      return;
    }
    widget.onVoice?.call((path: path, seconds: seconds));
  }

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final editing = widget.editingText != null;
    final showMic = !_hasText && !editing && widget.onVoice != null;

    return Container(
      color: context.surface,
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.banner != null && !_recording) widget.banner!,
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (_recording) ...[
                  IconButton(
                    tooltip: 'Cancel',
                    onPressed: () => _stopRecording(send: false),
                    icon: const Icon(Icons.delete_outline_rounded),
                    color: Theme.of(context).colorScheme.error,
                  ),
                  Expanded(
                    child: Container(
                      height: 48,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      decoration: BoxDecoration(
                        color: Theme.of(context).scaffoldBackgroundColor,
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.fiber_manual_record,
                            color: Colors.redAccent,
                            size: 14,
                          ),
                          const SizedBox(width: 8),
                          Text(formatDuration(_recorded)),
                          const SizedBox(width: 12),
                          Text(
                            'Recording…',
                            style: TextStyle(color: context.subtext),
                          ),
                        ],
                      ),
                    ),
                  ),
                ] else ...[
                  if (widget.onAttach != null && !editing)
                    IconButton(
                      tooltip: 'Attach',
                      onPressed: widget.onAttach,
                      icon: const Icon(Icons.add_circle_outline_rounded),
                      color: primary,
                    ),
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      focusNode: _focus,
                      minLines: 1,
                      maxLines: 5,
                      textCapitalization: TextCapitalization.sentences,
                      onSubmitted: (_) => _send(),
                      decoration: InputDecoration(
                        hintText: editing ? 'Edit message…' : 'Type a message…',
                        fillColor: Theme.of(context).scaffoldBackgroundColor,
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 8),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  transitionBuilder: (child, anim) =>
                      ScaleTransition(scale: anim, child: child),
                  child: _RoundButton(
                    key: ValueKey('$_recording$showMic$editing'),
                    tooltip: _recording
                        ? 'Send voice message'
                        : showMic
                        ? 'Record voice message'
                        : editing
                        ? 'Save'
                        : 'Send',
                    icon: _recording
                        ? Icons.send_rounded
                        : showMic
                        ? Icons.mic_rounded
                        : editing
                        ? Icons.check_rounded
                        : Icons.send_rounded,
                    onTap: _recording
                        ? () => _stopRecording(send: true)
                        : showMic
                        ? _startRecording
                        : _hasText
                        ? _send
                        : null,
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

class _RoundButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  const _RoundButton({
    super.key,
    required this.icon,
    required this.tooltip,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
              colors: [primary, Color.lerp(primary, Colors.black, 0.22)!],
            ),
          ),
          child: Icon(icon, color: Colors.white, size: 22),
        ),
      ),
    );
  }
}

/// Above the text box: the message being replied to or edited.
class InputBanner extends StatelessWidget {
  final IconData icon;
  final String title;
  final String text;
  final VoidCallback onClose;

  const InputBanner({
    super.key,
    required this.icon,
    required this.title,
    required this.text,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return Container(
      margin: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        borderRadius: BorderRadius.circular(14),
        border: Border(left: BorderSide(color: primary, width: 4)),
      ),
      child: Row(
        children: [
          Icon(icon, color: primary, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: primary,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
                Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: context.subtext),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Cancel',
            onPressed: onClose,
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
    );
  }
}
