import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/media/voice_recorder.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/utils/links.dart';
import '../../../data/models/models.dart';
import '../../../shared/widgets/avatar.dart';
import '../../auth/providers/auth_provider.dart';
import '../../links/page_previews.dart';
import 'formatted_text.dart';
import 'link_preview_bubble.dart';
import 'view_once.dart';

/// A recorded voice message, ready to send: how loud it was every tenth
/// of a second (0–1) draws its waveform. [viewOnce]: it can be played
/// once (MOBILE_INTEGRATION §8 "View once").
typedef VoiceNote = ({
  String path,
  int seconds,
  List<double> levels,
  bool viewOnce,
});

/// The text to send, the group members "@"-mentioned in it, the preview
/// of a link in it, if one was made and not closed, and whether it can be
/// opened only once (MOBILE_INTEGRATION §8 "View once"; never while
/// editing, and then without a link preview).
typedef SendText =
    void Function(
      String text,
      List<Mention> mentions,
      MessageLink? link,
      bool viewOnce,
    );

class MessageInput extends ConsumerStatefulWidget {
  final SendText onSend;

  /// The text so far, each time it changes: shows the others "typing…".
  /// Not while editing a message.
  final ValueChanged<String>? onTextChanged;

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
    this.onTextChanged,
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

/// Recording a voice message, as on WhatsApp: holding the mic, or locked
/// by sliding up so the finger can let go.
enum _Recording { off, holding, locked }

class _MessageInputState extends ConsumerState<MessageInput>
    with SingleTickerProviderStateMixin {
  /// How far to slide left to cancel, and up to lock.
  static const _cancelAt = 120.0;
  static const _lockAt = 90.0;

  final _controller = FormattingTextController();
  FocusNode? _ownFocus;
  FocusNode get _focus => widget.focusNode ?? (_ownFocus ??= FocusNode());
  bool _hasText = false;

  /// The text when it last changed: moving the cursor isn't typing.
  String _lastText = '';

  /// Members picked from the "@" list; sent if their name is still there.
  final _picked = <Mention>[];

  /// While typing a name after "@": what's typed, and where the "@" is.
  String? _mentionQuery;
  int _mentionStart = 0;

  /// The first link typed, once typing stops for a moment: its preview
  /// shows above the text box, as on WhatsApp. Not while editing.
  Uri? _link;
  Timer? _linkDelay;
  static const _linkAfter = Duration(milliseconds: 700);

  /// Links whose preview the user closed: they go without one.
  final _closedLinks = <Uri>{};

  VoiceRecorder? _recorder;
  _Recording _recording = _Recording.off;
  bool _paused = false;

  /// Locked: the recording is to be played once.
  bool _viewOnce = false;

  /// The text being typed is to be opened once. Until it's sent.
  bool _textViewOnce = false;
  bool _starting = false;
  bool _fingerDown = false;

  /// How far the finger has moved since pressing the mic.
  Offset _drag = Offset.zero;
  Duration _recorded = Duration.zero;
  Timer? _ticker;

  /// How loud the recording is, every tenth of a second (0–1).
  final _levels = <double>[];
  StreamSubscription<double>? _amplitude;

  /// The red dot blinking while recording.
  late final AnimationController _blink;

  bool get _isRecording => _recording != _Recording.off;

  @override
  void initState() {
    super.initState();
    _blink = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );
    _controller.addListener(() {
      final text = _controller.text;
      final has = text.trim().isNotEmpty;
      if (has != _hasText) setState(() => _hasText = has);
      if (text != _lastText) {
        _lastText = text;
        if (widget.editingText == null) widget.onTextChanged?.call(text);
        _findLink(text);
      }
      _findMentionQuery();
    });
  }

  void _findLink(String text) {
    _linkDelay?.cancel();
    final link = widget.editingText != null
        ? null
        : findLinks(text).firstOrNull?.uri;
    if (link == null || _closedLinks.contains(link)) {
      if (_link != null) setState(() => _link = null);
      return;
    }
    if (link == _link) return;
    _linkDelay = Timer(_linkAfter, () {
      if (mounted) setState(() => _link = link);
    });
  }

  void _closeLink() => setState(() {
    final link = _link;
    if (link != null) _closedLinks.add(link);
    _link = null;
  });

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
      _textViewOnce = false;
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
    _linkDelay?.cancel();
    _ticker?.cancel();
    _amplitude?.cancel();
    _blink.dispose();
    final recorder = _recorder;
    if (recorder != null) {
      unawaited(
        (_isRecording ? recorder.cancel() : Future<void>.value())
            .whenComplete(recorder.dispose)
            .catchError((Object e) => debugPrint('Recorder: $e')),
      );
    }
    _controller.dispose();
    _ownFocus?.dispose();
    super.dispose();
  }

  void _send() {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    if (!Message.fits(text)) {
      // Kept, to shorten or split.
      return _tell('This message is too long. Send it in parts.');
    }
    final viewOnce = _textViewOnce && widget.editingText == null;
    // The preview, if it's ready: the message doesn't wait for it.
    final url = _link;
    final link = url == null || widget.editingText != null || viewOnce
        ? null
        : ref.read(pagePreviewProvider(url)).value;
    widget.onSend(text, Mention.stillIn(text, _picked), link, viewOnce);
    _picked.clear();
    _closedLinks.clear();
    _controller.clear();
    if (_textViewOnce) setState(() => _textViewOnce = false);
  }

  void _tell(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  /// A tap on the mic, or too short a press: say how it works.
  void _hint() => _tell('Hold to record, release to send.');

  void _micDown(PointerDownEvent event) {
    if (_isRecording || _starting) return;
    _fingerDown = true;
    _drag = Offset.zero;
    _startRecording();
  }

  void _micMove(PointerMoveEvent event) {
    if (_recording != _Recording.holding) return;
    setState(() => _drag += event.delta);
    if (-_drag.dx > _cancelAt && -_drag.dx > -_drag.dy) {
      HapticFeedback.mediumImpact();
      _stopRecording(send: false);
    } else if (-_drag.dy > _lockAt && -_drag.dy > -_drag.dx) {
      HapticFeedback.mediumImpact();
      setState(() {
        _recording = _Recording.locked;
        _drag = Offset.zero;
      });
    }
  }

  void _micUp(PointerEvent event) {
    _fingerDown = false;
    if (_recording == _Recording.holding) {
      _stopRecording(send: event is PointerUpEvent);
    }
  }

  Future<void> _startRecording() async {
    _starting = true;
    final recorder = _recorder ??= ref.read(voiceRecorderProvider)();
    try {
      // The permission prompt can take the app to the background on Android.
      final allowed = await ref
          .read(authProvider.notifier)
          .keepUnlockedWhile(recorder.hasPermission);
      if (!mounted) return;
      if (!allowed) {
        _tell('Allow microphone access to record voice messages.');
        return;
      }
      // Let go already, e.g. while the permission prompt was up.
      if (!_fingerDown) return _hint();
      await recorder.start();
    } catch (e) {
      _tell("Couldn't start recording: $e");
      return;
    } finally {
      _starting = false;
    }
    if (!mounted) return;
    if (!_fingerDown) {
      await recorder.cancel();
      return _hint();
    }
    HapticFeedback.lightImpact();
    setState(() {
      _recording = _Recording.holding;
      _paused = false;
      _recorded = Duration.zero;
      _levels.clear();
    });
    _blink.repeat(reverse: true);
    _ticker = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (mounted && !_paused) {
        setState(() => _recorded += const Duration(milliseconds: 100));
      }
    });
    _amplitude = recorder.levels().listen((level) {
      if (mounted && _isRecording && !_paused) {
        setState(() => _levels.add(level));
      }
    });
  }

  Future<void> _togglePause() async {
    final recorder = _recorder;
    if (recorder == null || _recording != _Recording.locked) return;
    try {
      _paused ? await recorder.resume() : await recorder.pause();
    } catch (e) {
      return _tell("Couldn't ${_paused ? 'resume' : 'pause'}: $e");
    }
    if (!mounted) return;
    setState(() => _paused = !_paused);
    _paused ? _blink.stop() : _blink.repeat(reverse: true);
  }

  Future<void> _stopRecording({required bool send}) async {
    if (!_isRecording) return;
    _ticker?.cancel();
    _ticker = null;
    _blink
      ..stop()
      ..value = 0;
    final amplitude = _amplitude;
    _amplitude = null;
    final recorder = _recorder!;
    final recorded = _recorded;
    final levels = List<double>.of(_levels);
    final viewOnce = _viewOnce;
    setState(() {
      _recording = _Recording.off;
      _paused = false;
      _drag = Offset.zero;
      _viewOnce = false;
    });
    unawaited(amplitude?.cancel());
    try {
      if (!send || recorded < const Duration(seconds: 1)) {
        await recorder.cancel();
        if (send) _hint();
        return;
      }
      final path = await recorder.stop();
      if (path == null) return;
      widget.onVoice?.call((
        path: path,
        seconds: (recorded.inMilliseconds / 1000).round(),
        levels: levels,
        viewOnce: viewOnce,
      ));
    } catch (e) {
      _tell("Couldn't record: $e");
    }
  }

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final editing = widget.editingText != null;
    final showMic = !_hasText && !editing && widget.onVoice != null;
    final holding = _recording == _Recording.holding;
    final suggestions = _isRecording ? const <ChatMember>[] : _suggestions;
    // Once something is typed, as WhatsApp shows the camera until then.
    final canViewOnce = _hasText && !editing && !_isRecording;
    final viewOnce = canViewOnce && _textViewOnce;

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
            if (widget.banner != null && !_isRecording) widget.banner!,
            if (viewOnce)
              Padding(
                key: const ValueKey('view-once-notice'),
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: ViewOnceNotice(color: context.subtext),
              ),
            // A view once text goes without one.
            if (_link case final link?
                when widget.editingText == null && !_isRecording && !viewOnce)
              ComposerLinkPreview(
                key: ValueKey(link),
                url: link,
                onClose: _closeLink,
              ),
            if (_recording == _Recording.locked)
              _LockedRecording(
                recorded: _recorded,
                levels: _levels,
                paused: _paused,
                blink: _blink,
                onDelete: () => _stopRecording(send: false),
                onPause: _togglePause,
                onSend: () => _stopRecording(send: true),
                viewOnce: _viewOnce,
                onViewOnce: (on) => setState(() => _viewOnce = on),
              )
            else
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (holding)
                        Expanded(
                          child: _HoldingBar(
                            recorded: _recorded,
                            slid: -_drag.dx.clamp(-_cancelAt, 0.0),
                            cancelAt: _cancelAt,
                            blink: _blink,
                          ),
                        )
                      else ...[
                        if (widget.onAttach != null && !editing)
                          IconButton(
                            tooltip: 'Attach',
                            onPressed: widget.onAttach,
                            icon: const Icon(Icons.attach_file_rounded),
                            color: context.subtext,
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
                              hintText: editing
                                  ? 'Edit message…'
                                  : 'Type a message…',
                              fillColor: Theme.of(
                                context,
                              ).scaffoldBackgroundColor,
                              suffixIcon: canViewOnce
                                  ? ViewOnceToggle(
                                      on: _textViewOnce,
                                      onChanged: (on) =>
                                          setState(() => _textViewOnce = on),
                                    )
                                  : null,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(width: 8),
                      _actionButton(showMic: showMic, editing: editing),
                    ],
                  ),
                  if (holding)
                    Positioned(
                      right: 2,
                      bottom: 64,
                      child: _LockHint(
                        lifted: (-_drag.dy / _lockAt).clamp(0.0, 1.0),
                        color: primary,
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  /// Send, save, or the mic to hold. The mic follows the finger while
  /// recording, a little bigger, as on WhatsApp.
  Widget _actionButton({required bool showMic, required bool editing}) {
    final holding = _recording == _Recording.holding;
    final mic = showMic || holding;
    final follow = -_drag.dx > -_drag.dy
        ? Offset(_drag.dx.clamp(-_cancelAt, 0.0), 0)
        : Offset(0, _drag.dy.clamp(-_lockAt, 0.0));
    final (icon, label, onTap) = mic
        ? (Icons.mic_rounded, 'Record voice message', null)
        : editing
        ? (Icons.check_rounded, 'Save', _hasText ? _send : null)
        : (Icons.send_rounded, 'Send', _hasText ? _send : null);
    return Listener(
      key: const ValueKey('mic-button'),
      onPointerDown: mic ? _micDown : null,
      onPointerMove: _micMove,
      onPointerUp: _micUp,
      onPointerCancel: _micUp,
      child: Transform.translate(
        offset: holding ? follow : Offset.zero,
        child: AnimatedScale(
          scale: holding ? 1.45 : 1,
          duration: const Duration(milliseconds: 150),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            transitionBuilder: (child, anim) =>
                ScaleTransition(scale: anim, child: child),
            child: _RoundButton(
              key: ValueKey(icon),
              tooltip: label,
              // A tooltip would pop up while the mic is held.
              showTooltip: !mic,
              icon: icon,
              onTap: onTap,
            ),
          ),
        ),
      ),
    );
  }
}

/// While holding the mic: the time, and "< Slide to cancel" moving with
/// the finger.
class _HoldingBar extends StatelessWidget {
  final Duration recorded;

  /// How far the finger has slid left.
  final double slid;
  final double cancelAt;
  final Animation<double> blink;

  const _HoldingBar({
    required this.recorded,
    required this.slid,
    required this.cancelAt,
    required this.blink,
  });

  @override
  Widget build(BuildContext context) => Container(
    height: 48,
    padding: const EdgeInsets.symmetric(horizontal: 12),
    child: Row(
      children: [
        FadeTransition(
          opacity: Tween(begin: 1.0, end: 0.15).animate(blink),
          child: const Icon(Icons.mic_rounded, color: Colors.redAccent),
        ),
        const SizedBox(width: 8),
        Text(
          formatDuration(recorded),
          style: const TextStyle(
            fontSize: 16,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        Expanded(
          child: Transform.translate(
            offset: Offset(-slid * 0.6, 0),
            child: Opacity(
              opacity: (1 - slid / cancelAt).clamp(0.0, 1.0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.chevron_left_rounded, color: context.subtext),
                  Text(
                    'Slide to cancel',
                    style: TextStyle(color: context.subtext, fontSize: 15),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

/// Above the mic while holding: slide up to the lock to let go.
class _LockHint extends StatelessWidget {
  /// 0–1: how far up the finger is.
  final double lifted;
  final Color color;

  const _LockHint({required this.lifted, required this.color});

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('record-lock'),
    width: 44,
    height: 104 - 40 * lifted,
    decoration: BoxDecoration(
      color: context.surface,
      borderRadius: BorderRadius.circular(22),
      boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 6)],
    ),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        Icon(
          lifted > 0.9 ? Icons.lock_rounded : Icons.lock_open_rounded,
          size: 20,
          color: Color.lerp(context.subtext, color, lifted),
        ),
        Opacity(
          opacity: 1 - lifted,
          child: Icon(
            Icons.keyboard_arrow_up_rounded,
            size: 20,
            color: context.subtext,
          ),
        ),
      ],
    ),
  );
}

/// Locked: recording on without holding. The time and waveform, then
/// delete, pause or resume, and send.
class _LockedRecording extends StatelessWidget {
  final Duration recorded;
  final List<double> levels;
  final bool paused;
  final Animation<double> blink;
  final VoidCallback onDelete;
  final VoidCallback onPause;
  final VoidCallback onSend;
  final bool viewOnce;
  final ValueChanged<bool> onViewOnce;

  const _LockedRecording({
    required this.recorded,
    required this.levels,
    required this.paused,
    required this.blink,
    required this.onDelete,
    required this.onPause,
    required this.onSend,
    required this.viewOnce,
    required this.onViewOnce,
  });

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return Column(
      key: const ValueKey('recording-locked'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: Row(
            children: [
              FadeTransition(
                opacity: Tween(begin: 1.0, end: 0.15).animate(blink),
                child: const Icon(
                  Icons.fiber_manual_record,
                  color: Colors.redAccent,
                  size: 14,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                formatDuration(recorded),
                style: const TextStyle(
                  fontSize: 16,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: levels.isEmpty
                    ? const SizedBox(height: 28)
                    : _LiveBars(levels: levels, color: primary),
              ),
            ],
          ),
        ),
        Row(
          children: [
            IconButton(
              tooltip: 'Delete',
              onPressed: onDelete,
              icon: const Icon(Icons.delete_outline_rounded),
              color: context.subtext,
              iconSize: 28,
            ),
            const Spacer(),
            IconButton(
              tooltip: paused ? 'Resume' : 'Pause',
              onPressed: onPause,
              icon: Icon(
                paused ? Icons.mic_none_rounded : Icons.pause_circle_outline,
              ),
              color: Colors.redAccent,
              iconSize: 32,
            ),
            const Spacer(),
            ViewOnceToggle(on: viewOnce, onChanged: onViewOnce),
            const SizedBox(width: 4),
            _RoundButton(
              tooltip: 'Send voice message',
              icon: Icons.send_rounded,
              onTap: onSend,
            ),
          ],
        ),
      ],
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
  final bool showTooltip;
  final VoidCallback? onTap;

  const _RoundButton({
    super.key,
    required this.icon,
    required this.tooltip,
    this.showTooltip = true,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final button = Semantics(
      button: true,
      label: tooltip,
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
    return showTooltip ? Tooltip(message: tooltip, child: button) : button;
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: ColoredBox(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(width: 4, color: primary),
                const SizedBox(width: 10),
                Icon(icon, color: primary, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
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
                ),
                IconButton(
                  tooltip: 'Cancel',
                  onPressed: onClose,
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
