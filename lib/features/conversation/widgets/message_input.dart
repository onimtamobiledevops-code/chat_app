import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../data/models/models.dart';
import '../../../shared/widgets/avatar.dart';
import '../../auth/providers/auth_provider.dart';

/// A recorded voice message, ready to send: how loud it was every tenth
/// of a second (0–1) draws its waveform.
typedef VoiceNote = ({String path, int seconds, List<double> levels});

/// The text to send, and the group members "@"-mentioned in it.
typedef SendText = void Function(String text, List<Mention> mentions);

class MessageInput extends ConsumerStatefulWidget {
  final SendText onSend;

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

  /// Groups: who typing "@" offers to mention (not the user).
  final List<ChatMember> mentionable;

  /// The text box's focus, e.g. to start typing a reply after a swipe.
  final FocusNode? focusNode;

  const MessageInput({
    super.key,
    required this.onSend,
    this.onTypingChanged,
    this.onAttach,
    this.onVoice,
    this.banner,
    this.editingText,
    this.mentionable = const [],
    this.focusNode,
  });

  @override
  ConsumerState<MessageInput> createState() => _MessageInputState();
}

class _MessageInputState extends ConsumerState<MessageInput> {
  final _controller = TextEditingController();
  FocusNode? _ownFocus;
  FocusNode get _focus => widget.focusNode ?? (_ownFocus ??= FocusNode());
  bool _hasText = false;

  /// Members picked from the "@" list; sent if their name is still there.
  final _picked = <Mention>[];

  /// While typing a name after "@": what's typed, and where the "@" is.
  String? _mentionQuery;
  int _mentionStart = 0;

  AudioRecorder? _recorder;
  bool _recording = false;
  Duration _recorded = Duration.zero;
  Timer? _ticker;

  /// How loud the recording is, every tenth of a second (0–1).
  final _levels = <double>[];
  StreamSubscription<Amplitude>? _amplitude;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() {
      final has = _controller.text.trim().isNotEmpty;
      if (has != _hasText) {
        setState(() => _hasText = has);
        if (widget.editingText == null) widget.onTypingChanged?.call(has);
      }
      _findMentionQuery();
    });
  }

  /// "@" at the start or after a space, then the start of a name, right
  /// before the cursor.
  static final _typingMention = RegExp(r'(^|\s)@([^\s@]*)$');

  void _findMentionQuery() {
    String? query;
    final selection = _controller.selection;
    if (widget.mentionable.isNotEmpty &&
        selection.isValid &&
        selection.isCollapsed) {
      final before = _controller.text.substring(0, selection.baseOffset);
      final match = _typingMention.firstMatch(before);
      if (match != null) {
        query = match.group(2)!;
        _mentionStart = before.length - query.length - 1;
      }
    }
    if (query != _mentionQuery) setState(() => _mentionQuery = query);
  }

  List<ChatMember> get _suggestions {
    final query = _mentionQuery?.toLowerCase();
    if (query == null) return const [];
    return [
      for (final member in widget.mentionable)
        if (member.user.name.toLowerCase().contains(query) ||
            member.user.id.contains(query))
          member,
    ];
  }

  /// Puts "@Name " in place of what was typed after the "@".
  void _mention(ChatMember member) {
    final name = member.user.name;
    final text = _controller.text;
    final end = _controller.selection.baseOffset.clamp(
      _mentionStart,
      text.length,
    );
    final inserted = '@$name ';
    _picked.add(Mention(member.user.id, name));
    _controller.value = TextEditingValue(
      text: text.replaceRange(_mentionStart, end, inserted),
      selection: TextSelection.collapsed(
        offset: _mentionStart + inserted.length,
      ),
    );
    _focus.requestFocus();
  }

  @override
  void didUpdateWidget(MessageInput old) {
    super.didUpdateWidget(old);
    final editing = widget.editingText;
    if (editing != old.editingText) {
      _picked.clear();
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
    _amplitude?.cancel();
    if (_recording) _recorder?.cancel();
    _recorder?.dispose();
    _controller.dispose();
    _ownFocus?.dispose();
    super.dispose();
  }

  void _send() {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    widget.onSend(text, Mention.stillIn(text, _picked));
    _picked.clear();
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
      _levels.clear();
    });
    _amplitude = recorder
        .onAmplitudeChanged(const Duration(milliseconds: 100))
        .listen((a) {
          if (!mounted || !_recording) return;
          // dBFS: about -45 is a quiet room, 0 is as loud as it gets.
          final level = ((a.current + 45) / 45).clamp(0.05, 1.0);
          setState(() => _levels.add(level.isNaN ? 0.05 : level));
        });
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _recorded += const Duration(seconds: 1));
    });
  }

  Future<void> _stopRecording({required bool send}) async {
    _ticker?.cancel();
    _ticker = null;
    await _amplitude?.cancel();
    _amplitude = null;
    final recorder = _recorder;
    final seconds = _recorded.inSeconds;
    final levels = List<double>.of(_levels);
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
    widget.onVoice?.call((path: path, seconds: seconds, levels: levels));
  }

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final editing = widget.editingText != null;
    final showMic = !_hasText && !editing && widget.onVoice != null;
    final suggestions = _recording ? const <ChatMember>[] : _suggestions;

    return Container(
      color: context.surface,
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (suggestions.isNotEmpty)
              _MentionList(members: suggestions, onPick: _mention),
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
                          Expanded(
                            child: _levels.isEmpty
                                ? Text(
                                    'Recording…',
                                    style: TextStyle(color: context.subtext),
                                  )
                                : _LiveBars(levels: _levels, color: primary),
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

/// The recording's loudness so far, newest on the right, as on WhatsApp.
class _LiveBars extends StatelessWidget {
  final List<double> levels;
  final Color color;

  const _LiveBars({required this.levels, required this.color});

  @override
  Widget build(BuildContext context) => SizedBox(
    key: const ValueKey('recording-bars'),
    height: 28,
    child: CustomPaint(
      painter: _LiveBarsPainter(List.of(levels), color),
      size: Size.infinite,
    ),
  );
}

class _LiveBarsPainter extends CustomPainter {
  final List<double> levels;
  final Color color;

  _LiveBarsPainter(this.levels, this.color);

  static const _bar = 3.0;
  static const _gap = 2.0;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = _bar
      ..strokeCap = StrokeCap.round;
    final fits = (size.width / (_bar + _gap)).floor();
    final shown = levels.length > fits
        ? levels.sublist(levels.length - fits)
        : levels;
    final middle = size.height / 2;
    for (var i = 0; i < shown.length; i++) {
      final x = size.width - (shown.length - i) * (_bar + _gap) + _bar / 2;
      final half = math.max(1.5, shown[i] * (size.height / 2 - 1));
      canvas.drawLine(
        Offset(x, middle - half),
        Offset(x, middle + half),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_LiveBarsPainter old) =>
      old.levels.length != levels.length || old.color != color;
}

/// Group members matching what's typed after "@".
class _MentionList extends StatelessWidget {
  final List<ChatMember> members;
  final ValueChanged<ChatMember> onPick;

  const _MentionList({required this.members, required this.onPick});

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(maxHeight: 220),
    margin: const EdgeInsets.only(bottom: 8),
    decoration: BoxDecoration(
      color: Theme.of(context).scaffoldBackgroundColor,
      borderRadius: BorderRadius.circular(16),
    ),
    clipBehavior: Clip.antiAlias,
    child: ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.symmetric(vertical: 4),
      children: [
        for (final member in members)
          ListTile(
            dense: true,
            leading: Avatar(user: member.user, size: 34, showOnline: false),
            title: Text(member.user.name),
            subtitle: member.user.name == member.user.id
                ? null
                : Text(
                    member.user.id,
                    style: TextStyle(color: context.subtext, fontSize: 12),
                  ),
            onTap: () => onPick(member),
          ),
      ],
    ),
  );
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
