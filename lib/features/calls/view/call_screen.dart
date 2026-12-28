import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:livekit_client/livekit_client.dart';

import '../../../core/theme/theme_mode_provider.dart';
import '../../../core/utils/format.dart';
import '../../../data/models/call_models.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/profile_repository.dart';
import '../../../shared/widgets/avatar.dart';
import '../../auth/providers/auth_provider.dart';
import '../../chats/providers/chats_provider.dart';
import '../../conversation/widgets/chat_doodle_pattern.dart';
import '../../conversation/widgets/message_actions.dart'
    show pickEmoji, quickReactions;
import '../../groups/providers/groups_provider.dart';
import '../../groups/view/member_picker_screen.dart';
import '../../push/open_chat.dart';
import '../providers/call_provider.dart';
import 'call_parts.dart';
import 'floating_tile.dart';

/// The call on this phone, full screen, as on WhatsApp: the name and time
/// at the top, everyone's tile (or the photo of who's called) in the
/// middle, and a bar of buttons at the bottom. Closing it (the arrows, or
/// back) leaves the call running; the bar at the top of the app comes back
/// to it.
class CallScreen extends ConsumerStatefulWidget {
  const CallScreen({super.key});

  @override
  ConsumerState<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends ConsumerState<CallScreen> {
  Timer? _tick;

  /// 1:1 video: this phone's camera fills the screen and the other person
  /// is in the small picture. A tap on it swaps them, as on WhatsApp.
  bool _swapped = false;

  /// WhatsApp's ⋯ menu is open in place of the buttons.
  bool _more = false;

  /// Over full-screen video, a tap hides the name and the buttons.
  bool _controlsHidden = false;

  /// The emoji each person just sent, by user id, and what tells one from
  /// the next.
  final _reactions = <String, (String, int)>{};
  int _reactionCount = 0;
  StreamSubscription<CallReaction>? _reactionsSent;

  String? _toast;
  Timer? _toastTimer;

  CallController get _controller => ref.read(callProvider.notifier);

  /// The app's theme colours, for the sheets: they aren't under the
  /// screen's [CallTheme].
  CallColors get _colors => CallColors(ref.read(appThemePaletteProvider));

  @override
  void initState() {
    super.initState();
    // The length of the call.
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && ref.read(callProvider)?.phase == CallPhase.connected) {
        setState(() {});
      }
    });
    _reactionsSent = _controller.reactions.listen(_onReaction);
  }

  @override
  void dispose() {
    _tick?.cancel();
    _toastTimer?.cancel();
    _reactionsSent?.cancel();
    super.dispose();
  }

  void _onReaction(CallReaction reaction) {
    if (!mounted) return;
    final count = ++_reactionCount;
    setState(() => _reactions[reaction.userId] = (reaction.emoji, count));
    Timer(FloatingEmoji.duration, () {
      if (mounted && _reactions[reaction.userId]?.$2 == count) {
        setState(() => _reactions.remove(reaction.userId));
      }
    });
  }

  /// The emoji sent last, by anyone: shown where there are no tiles.
  (String, int)? get _lastReaction => _reactions.values.fold<(String, int)?>(
    null,
    (last, reaction) => last == null || reaction.$2 > last.$2 ? reaction : last,
  );

  void _showToast(String text) {
    _toastTimer?.cancel();
    setState(() => _toast = text);
    _toastTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  /// Everyone the app knows, by user id, for names and photos: the call's
  /// group (all its members, as its info screen has them), the other
  /// groups' members and the people the user chats with. Someone on the
  /// call it doesn't know, or knows without a photo, is looked up.
  Map<String, User> _known(CallState call) {
    final chats = ref.watch(chatsProvider).value ?? const <Chat>[];
    final known = <String, User>{};
    // A photo from one place isn't lost to another without one.
    void add(User user) {
      final had = known[user.id];
      known[user.id] = had?.photoUrl != null && user.photoUrl == null
          ? user.copyWith(photoUrl: had!.photoUrl)
          : user;
    }

    final chatId = call.chatId;
    final group = call.isGroup && chatId != null
        ? ref.watch(groupProvider(chatId)).value
        : null;
    // The call's own group last: its members are the ones on the call.
    for (final member in [
      for (final chat in chats)
        if (chat.isGroup && chat.id != chatId) ...chat.members,
      for (final chat in chats)
        if (chat.id == chatId) ...chat.members,
      ...?group?.members,
    ]) {
      add(member.user);
    }
    for (final chat in chats) {
      if (!chat.isGroup && !chat.isSystem) add(chat.user);
    }
    final myId = _controller.myId;
    for (final person
        in _controller.room?.remoteParticipants.values ??
            const <RemoteParticipant>[]) {
      final user = whoIs(person, known);
      if (user.photoUrl != null || user.id == myId || !_isPhone(user.id)) {
        continue;
      }
      if (ref.watch(_profileProvider(user.id)).value case final profile?) {
        add(profile);
      }
    }
    return known;
  }

  String _nameOf(String userId, Map<String, User> known) {
    if (known[userId] case final user?) return user.name;
    final person = _controller.room?.remoteParticipants.values
        .where((p) => p.identity == userId)
        .firstOrNull;
    return person == null ? userId : whoIs(person, known).name;
  }

  Future<void> _addPerson(CallState call, Map<String, User> known) async {
    final inCall = {
      call.peer.id,
      ...?_controller.room?.remoteParticipants.values.map(
        (person) => whoIs(person, known).id,
      ),
    };
    final picked = await Navigator.of(context).push<List<User>>(
      MaterialPageRoute(
        builder: (_) => MemberPickerScreen(
          title: 'Add to call',
          doneLabel: 'Ring',
          exclude: inCall,
        ),
      ),
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    for (final user in picked) {
      try {
        await _controller.invite(user.id);
        messenger.showSnackBar(
          SnackBar(content: Text('Ringing ${user.name}…')),
        );
      } on Object catch (e) {
        messenger.showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
  }

  /// WhatsApp's "share your screen?", then the phone's own question.
  Future<void> _shareScreen() async {
    final ok = await _confirmShareScreen(context, _colors);
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _controller.setScreenShare(true);
    } on CallException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _pickRoute(AudioRoutes routes) async {
    final route = await _pickAudioOutput(context, routes, _colors);
    if (route != null) await _controller.setAudioRoute(route);
  }

  /// The call's chat, with the call going on: back to it from the bar at
  /// the top.
  void _sendMessage(String chatId) {
    setState(() => _more = false);
    // First, or the chat list's "pop to the top" would close it too.
    Navigator.of(context).pop();
    ref.read(openChatRequestProvider.notifier).request(chatId);
  }

  Future<void> _moreEmojis() async {
    final emoji = await pickEmoji(context);
    if (emoji == null || !mounted) return;
    setState(() => _more = false);
    await _controller.react(emoji);
  }

  Future<void> _showParticipants(CallState call, Map<String, User> known) =>
      showModalBottomSheet<void>(
        context: context,
        backgroundColor: _colors.tile,
        barrierColor: Colors.transparent,
        isScrollControlled: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (sheet) => CallTheme(
          colors: _colors,
          child: _ParticipantsSheet(
            known: known,
            onAdd: call.canInvite
                ? () {
                    Navigator.of(sheet).pop();
                    _addPerson(call, known);
                  }
                : null,
          ),
        ),
      );

  void _tapStage({required bool fullScreen}) {
    if (_more) {
      setState(() => _more = false);
    } else if (fullScreen) {
      setState(() => _controlsHidden = !_controlsHidden);
    }
  }

  @override
  Widget build(BuildContext context) {
    final call = ref.watch(callProvider);
    final colors = CallColors(ref.watch(appThemePaletteProvider));
    if (call == null) return Scaffold(backgroundColor: colors.background);
    final known = _known(call);
    ref.listen(callProvider.select((call) => call?.raisedHands), (before, now) {
      for (final id in (now ?? const {}).difference(before ?? const {})) {
        _showToast('${_nameOf(id, known)} raised a hand');
      }
    });
    final me = ref.watch(authProvider.select((auth) => auth.value?.user));
    final room = _controller.room;
    final Widget body;
    if (call.phase == CallPhase.incoming) {
      body = _ringing(call, known);
    } else if (room != null && call.phase == CallPhase.connected) {
      body = _RoomView(
        room: room,
        builder: (context, room) => _onCall(
          call,
          known,
          room: room,
          people: _people(room, call, me, known),
        ),
      );
    } else {
      body = _onCall(call, known);
    }
    return CallTheme(
      colors: colors,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: PopScope(
          // Back closes the ⋯ menu first.
          canPop: !(_more && call.phase == CallPhase.connected && !call.onHold),
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) setState(() => _more = false);
          },
          child: Scaffold(
            backgroundColor: colors.background,
            body: Stack(
              fit: StackFit.expand,
              children: [const ChatDoodlePattern(), body],
            ),
          ),
        ),
      ),
    );
  }

  /// Everyone in the room, this phone's user last.
  List<CallPerson> _people(
    Room room,
    CallState call,
    User? me,
    Map<String, User> known,
  ) {
    final local = room.localParticipant;
    return [
      for (final person in room.remoteParticipants.values)
        CallPerson(
          id: person.identity,
          user: whoIs(person, known),
          micOn: person.isMicrophoneEnabled(),
          speaking: person.isSpeaking,
          audioLevel: person.audioLevel,
          camera: _cameraOf(person),
          screen: _screenOf(person),
          handRaised: call.raisedHands.contains(person.identity),
          onHold: call.othersOnHold.contains(person.identity),
        ),
      CallPerson(
        id: me?.id ?? local?.identity ?? '',
        user: me ?? const User(id: '', name: 'You'),
        isMe: true,
        micOn: call.micOn,
        speaking: call.micOn && (local?.isSpeaking ?? false),
        audioLevel: local?.audioLevel ?? 0,
        camera: local == null ? null : _cameraOf(local),
        handRaised: call.handRaised,
        onHold: call.onHold,
      ),
    ];
  }

  /// Ringing here: who, "Mute", and Ignore or Join.
  Widget _ringing(CallState call, Map<String, User> known) {
    final caller = switch (call.caller) {
      final caller? => known[caller.id] ?? caller,
      null => null,
    };
    final myId = _controller.myId;
    final faces = [
      ?caller,
      for (final person in call.inCall)
        if (person.id != caller?.id && person.id != myId)
          known[person.id] ?? person,
    ];
    return SafeArea(
      child: Column(
        children: [
          CallHeader(
            large: true,
            title: call.peer.name,
            subtitleIcon: call.type.isVideo
                ? Icons.videocam_outlined
                : Icons.call_outlined,
            subtitle: call.isGroup
                ? 'Group ${call.type.isVideo ? 'video ' : ''}call'
                : 'ChatWBee ${call.type.isVideo ? 'video' : 'voice'} call',
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) => Center(
                child: Avatar(
                  user: call.peer,
                  size: min(
                    box.maxWidth * 0.52,
                    box.maxHeight * 0.7,
                  ).clamp(96.0, 200.0).toDouble(),
                  showOnline: false,
                  group: call.isGroup,
                ),
              ),
            ),
          ),
          Wrap(
            spacing: 12,
            children: [
              CallPill(
                key: const ValueKey('mute-before-answering'),
                icon: Icons.mic_off_rounded,
                label: 'Mute',
                selected: !call.micOn,
                onPressed: () => _controller.setMicrophone(!call.micOn),
              ),
              if (call.type.isVideo)
                CallPill(
                  icon: Icons.videocam_off_rounded,
                  label: 'Camera off',
                  selected: !call.cameraOn,
                  onPressed: () => _controller.setCamera(!call.cameraOn),
                ),
            ],
          ),
          const SizedBox(height: 24),
          IncomingCallCard(
            text: call.isGroup
                ? caller == null
                      ? 'Incoming group call'
                      : '${caller.name} is ringing you'
                : call.status,
            faces: call.isGroup ? faces : const [],
            declineLabel: call.isGroup ? 'Ignore' : 'Decline',
            acceptLabel: call.isGroup ? 'Join' : 'Accept',
            onDecline: _controller.decline,
            onAccept: _controller.answer,
          ),
        ],
      ),
    );
  }

  /// Calling, connecting, on the call or just over. [people] are in the
  /// room, once connected.
  Widget _onCall(
    CallState call,
    Map<String, User> known, {
    Room? room,
    List<CallPerson> people = const [],
  }) {
    final connected = call.phase == CallPhase.connected;
    // On hold, End and Resume take the buttons' place.
    final more = _more && connected && !call.onHold;
    final status = connected && !call.reconnecting && !call.isHeld
        ? _elapsed(call)
        : call.status;
    // The other phone has this 1:1 call on hold: it says so in the middle
    // too, as on WhatsApp.
    final theyHold = connected && !call.isGroup && call.othersOnHold.isNotEmpty;
    final others = [
      for (final person in people)
        if (!person.isMe) person,
    ];
    final mine = people.where((person) => person.isMe).firstOrNull;
    final sharer = others.where((person) => person.screen != null).firstOrNull;
    (String, int)? reactionOf(CallPerson person) => _reactions[person.id];
    CallTile tile(
      CallPerson person, {
      bool compact = false,
      double radius = 12,
    }) => CallTile(
      person: person,
      compact: compact,
      radius: radius,
      reaction: reactionOf(person),
    );

    // What fills the middle: edge to edge under the name and the buttons
    // (video), or between them; and the small picture that floats over it.
    Widget? fullScreen, between, floating;
    VoidCallback? swap;
    if (sharer != null) {
      // Someone's shared screen takes the call, everyone else under it.
      between = _SharedStage(
        screen: sharer.screen!,
        people: [
          for (final person in people)
            if (person != sharer) tile(person, compact: true),
        ],
      );
    } else if (!call.isGroup || others.isEmpty) {
      final theirs = others.firstOrNull?.camera;
      final myCamera = mine?.camera;
      if (theirs != null) {
        final swapped = _swapped && myCamera != null;
        fullScreen = _Video(swapped ? myCamera : theirs);
        if (myCamera != null) {
          floating = _Video(swapped ? theirs : myCamera);
          swap = () => setState(() => _swapped = !swapped);
        }
      } else {
        between = _Portrait(
          user: call.peer,
          group: call.isGroup,
          encrypted: call.isEncrypted,
          onHold: theyHold,
          reaction: _lastReaction,
        );
        if (myCamera != null) floating = _Video(myCamera);
      }
    } else if (others.length == 1) {
      final them = others.single;
      if (them.camera != null) {
        fullScreen = tile(them, radius: 0);
      } else {
        between = tile(them);
      }
      if (mine != null) floating = tile(mine, compact: true, radius: 16);
    } else if (others.length == 2 &&
        mine?.camera != null &&
        others.any((person) => person.camera != null)) {
      // As on WhatsApp: the two others one over the other, and this
      // phone's camera small.
      fullScreen = Column(
        children: [
          Expanded(child: tile(others.first, radius: 0)),
          const SizedBox(height: 3),
          Expanded(child: tile(others.last, radius: 0)),
        ],
      );
      floating = tile(mine!, compact: true, radius: 16);
    } else {
      between = _Grid(people: [for (final person in people) tile(person)]);
    }

    final held = call.onHold && call.isLive;
    final showControls =
        fullScreen == null || !_controlsHidden || more || held || theyHold;
    Widget fade(Widget child) => IgnorePointer(
      ignoring: !showControls,
      child: AnimatedOpacity(
        opacity: showControls ? 1 : 0,
        duration: const Duration(milliseconds: 200),
        child: child,
      ),
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        if (fullScreen != null)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _tapStage(fullScreen: true),
            child: fullScreen,
          ),
        if (fullScreen != null) fade(const _Shade()),
        // Over their picture, which stops while they're away.
        if (fullScreen != null && theyHold)
          Center(child: OnHoldPill(label: call.peer.name)),
        // Over 1:1 video, where there are no tiles.
        if (fullScreen != null && !call.isGroup)
          if (_lastReaction case (final emoji, final count))
            FloatingEmoji(key: ValueKey(count), emoji: emoji, size: 56),
        SafeArea(
          child: Column(
            children: [
              fade(_header(call, status, known, room: room, more: more)),
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (between != null)
                      GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTap: () => _tapStage(fullScreen: false),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(8, 16, 8, 12),
                          child: between,
                        ),
                      ),
                    if (floating != null)
                      FloatingTile(
                        corner: Alignment.bottomRight,
                        onTap: swap,
                        child: floating,
                      ),
                    if (_toast case final toast?)
                      Align(
                        alignment: Alignment.topCenter,
                        child: CallToast(text: toast),
                      ),
                  ],
                ),
              ),
              fade(
                held
                    ? IncomingCallCard.onHold(
                        onEnd: _controller.hangUp,
                        onResume: _resume,
                      )
                    : more
                    ? _morePanel(call)
                    : _buttons(call),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _resume() async {
    final resumed = await _controller.resume();
    if (!resumed && mounted) {
      _showToast("Couldn't resume the call. Try again after the other call.");
    }
  }

  Widget _header(
    CallState call,
    String status,
    Map<String, User> known, {
    required bool more,
    Room? room,
  }) {
    final Widget? leading, trailing;
    if (more) {
      final quality =
          room?.localParticipant?.connectionQuality ??
          ConnectionQuality.unknown;
      final (label, colour) = switch (quality) {
        ConnectionQuality.excellent => ('Excellent', _colors.accent),
        ConnectionQuality.good => ('Good', _colors.accent),
        ConnectionQuality.poor => ('Poor', Colors.amber),
        ConnectionQuality.lost => ('Lost', CallColors.red),
        ConnectionQuality.unknown => ('Checking…', Colors.white70),
      };
      leading = CallCircleButton(
        icon: Icons.signal_cellular_alt_rounded,
        iconColor: colour,
        tooltip: 'Connection: $label',
        onPressed: () => _showToast('Connection: $label'),
      );
      trailing = call.isEncrypted
          ? CallCircleButton(
              icon: Icons.lock_rounded,
              tooltip: 'End-to-end encrypted',
              onPressed: () => _showToast(
                'End-to-end encrypted: only the people on this call can '
                'hear or see it',
              ),
            )
          : null;
    } else {
      leading = CallCircleButton(
        icon: Icons.close_fullscreen_rounded,
        tooltip: 'Back to chats',
        onPressed: () => Navigator.of(context).maybePop(),
      );
      trailing = call.isGroup && call.phase != CallPhase.ended
          ? CallCircleButton(
              icon: Icons.group_rounded,
              tooltip: 'Participants',
              onPressed: () => _showParticipants(call, known),
            )
          : call.canInvite
          ? CallCircleButton(
              icon: Icons.person_add_alt_1_rounded,
              tooltip: 'Add person',
              onPressed: () => _addPerson(call, known),
            )
          : null;
    }
    return CallHeader(
      title: call.peer.name,
      subtitle: status,
      leading: leading,
      trailing: trailing,
    );
  }

  Widget _buttons(CallState call) {
    final ended = call.phase == CallPhase.ended;
    VoidCallback? unlessEnded(VoidCallback action) => ended ? null : action;
    // On hold the microphone and camera wait for the call to come back.
    VoidCallback? unlessHeld(VoidCallback action) =>
        call.onHold ? null : unlessEnded(action);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (call.sharingScreen && call.phase == CallPhase.connected)
          _SharingBanner(onStop: () => _controller.setScreenShare(false)),
        CallControlBar(
          children: [
            CallBarButton(
              key: const ValueKey('call-more'),
              icon: Icons.more_horiz_rounded,
              tooltip: 'More options',
              onPressed: call.phase == CallPhase.connected
                  ? () => setState(() {
                      _more = true;
                      _controlsHidden = false;
                    })
                  : null,
            ),
            if (call.cameraOn)
              CallBarButton(
                icon: Icons.flip_camera_android_rounded,
                tooltip: 'Flip camera',
                onPressed: unlessHeld(_controller.switchCamera),
              )
            else if (call.audioRoutes case final routes?
                when routes.hasBluetooth)
              // A headset is there: pick where the audio goes.
              CallBarButton(
                key: const ValueKey('audio-output'),
                icon: _routeIcon(routes.current),
                tooltip: 'Audio output',
                selected: routes.current == AudioRoute.speaker,
                onPressed: unlessEnded(() => _pickRoute(routes)),
              )
            else
              CallBarButton(
                icon: Icons.volume_up_rounded,
                tooltip: call.speakerOn ? 'Speaker off' : 'Speaker on',
                selected: call.speakerOn,
                onPressed: unlessEnded(
                  () => _controller.setSpeaker(!call.speakerOn),
                ),
              ),
            CallBarButton(
              icon: Icons.videocam_rounded,
              tooltip: call.cameraOn ? 'Turn camera off' : 'Turn camera on',
              selected: call.cameraOn,
              onPressed: unlessHeld(
                () => _controller.setCamera(!call.cameraOn),
              ),
            ),
            CallBarButton(
              icon: Icons.mic_off_rounded,
              tooltip: call.micOn ? 'Mute' : 'Unmute',
              selected: !call.micOn,
              onPressed: unlessHeld(
                () => _controller.setMicrophone(!call.micOn),
              ),
            ),
            CallBarButton(
              icon: Icons.call_end_rounded,
              tooltip: ended ? 'Call ended' : 'End call',
              color: CallColors.red,
              onPressed: unlessEnded(_controller.hangUp),
            ),
          ],
        ),
      ],
    );
  }

  Widget _morePanel(CallState call) {
    void close() => setState(() => _more = false);
    final chatId = call.chatId;
    final routes = call.audioRoutes;
    return CallMorePanel(
      emojis: quickReactions,
      onReact: (emoji) {
        close();
        _controller.react(emoji);
      },
      onMoreEmojis: _moreEmojis,
      items: [
        CallMenuItem(
          key: const ValueKey('raise-hand'),
          icon: const Text('✋', style: TextStyle(fontSize: 22)),
          label: call.handRaised ? 'Lower hand' : 'Raise hand',
          onTap: () {
            close();
            _controller.setHandRaised(!call.handRaised);
          },
        ),
        if (_controller.canShareScreen)
          CallMenuItem(
            key: const ValueKey('share-screen'),
            icon: Icon(
              call.sharingScreen
                  ? Icons.cancel_presentation_rounded
                  : Icons.present_to_all_rounded,
              color: Colors.white,
            ),
            label: call.sharingScreen ? 'Stop sharing' : 'Share screen',
            onTap: () {
              close();
              if (call.sharingScreen) {
                _controller.setScreenShare(false);
              } else {
                _shareScreen();
              }
            },
          ),
        // With the camera on, its button takes the speaker's place.
        if (call.cameraOn)
          if (routes != null && routes.hasBluetooth)
            CallMenuItem(
              icon: Icon(_routeIcon(routes.current), color: Colors.white),
              label: 'Audio output',
              onTap: () {
                close();
                _pickRoute(routes);
              },
            )
          else
            CallMenuItem(
              icon: Icon(
                call.speakerOn
                    ? Icons.volume_off_rounded
                    : Icons.volume_up_rounded,
                color: Colors.white,
              ),
              label: call.speakerOn ? 'Turn speaker off' : 'Turn speaker on',
              onTap: () {
                close();
                _controller.setSpeaker(!call.speakerOn);
              },
            ),
        if (chatId != null)
          CallMenuItem(
            key: const ValueKey('send-message'),
            icon: const Icon(Icons.message_rounded, color: Colors.white),
            label: 'Send message',
            onTap: () => _sendMessage(chatId),
          ),
      ],
    );
  }

  static String _elapsed(CallState call) {
    final since = call.connectedAt;
    if (since == null) return 'Connected';
    return formatDuration(clock.now().difference(since));
  }
}

/// A camera filling its box. This phone's own front camera is mirrored,
/// as in a mirror; its back camera (after Flip) and others' aren't.
class _Video extends StatelessWidget {
  final VideoTrack track;

  const _Video(this.track);

  @override
  Widget build(BuildContext context) => ColoredBox(
    // Not the screen's doodles while the video has no picture yet, as
    // before its first frame: black, as on WhatsApp.
    color: Colors.black,
    child: VideoTrackRenderer(
      track,
      key: ValueKey(track.sid ?? track.mediaStreamTrack.id),
      fit: VideoViewFit.cover,
    ),
  );
}

/// Someone's camera, if it's on.
VideoTrack? _cameraOf(Participant person) {
  for (final publication in person.videoTrackPublications) {
    final track = publication.track;
    if (publication.source == TrackSource.camera &&
        !publication.muted &&
        track is VideoTrack) {
      return track;
    }
  }
  return null;
}

/// The screen [person] shares, if they do.
VideoTrack? _screenOf(Participant person) {
  for (final publication in person.videoTrackPublications) {
    final track = publication.track;
    if (publication.source == TrackSource.screenShareVideo &&
        !publication.muted &&
        track is VideoTrack) {
      return track;
    }
  }
  return null;
}

/// Who's called, before anyone else's tile is there, or in a 1:1 voice
/// call: their photo, big.
class _Portrait extends StatelessWidget {
  final User user;
  final bool group;
  final bool encrypted;

  /// [user] has the call on hold.
  final bool onHold;
  final (String, int)? reaction;

  const _Portrait({
    required this.user,
    this.group = false,
    this.encrypted = false,
    this.onHold = false,
    this.reaction,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final size = min(
        box.maxWidth * 0.52,
        box.maxHeight * 0.6,
      ).clamp(96.0, 200.0).toDouble();
      return Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(
                dimension: size,
                child: Stack(
                  clipBehavior: Clip.none,
                  fit: StackFit.expand,
                  children: [
                    Avatar(
                      user: user,
                      size: size,
                      showOnline: false,
                      group: group,
                    ),
                    if (reaction case (final emoji, final count))
                      FloatingEmoji(key: ValueKey(count), emoji: emoji),
                  ],
                ),
              ),
              if (onHold) ...[
                const SizedBox(height: 20),
                OnHoldPill(label: user.name),
              ],
              if (encrypted) ...[
                const SizedBox(height: 20),
                const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.lock_rounded,
                      size: 13,
                      color: CallColors.subtext,
                    ),
                    SizedBox(width: 6),
                    Text(
                      'End-to-end encrypted',
                      style: TextStyle(color: CallColors.subtext, fontSize: 13),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      );
    },
  );
}

/// Group calls: everyone's tile, two side by side, filling the screen; a
/// last odd one on the left, as on WhatsApp. Scrolls when there are too
/// many to fit.
class _Grid extends StatelessWidget {
  final List<Widget> people;

  const _Grid({required this.people});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const gap = 8.0;
      final columns = people.length <= 2 ? 1 : 2;
      final rows = (people.length / columns).ceil();
      final width = (box.maxWidth - gap * (columns - 1)) / columns;
      final fits = (box.maxHeight - gap * (rows - 1)) / rows;
      final scrolls = fits < 160;
      final height = scrolls ? width * 1.2 : fits;
      final grid = Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final person in people)
            SizedBox(width: width, height: height, child: person),
        ],
      );
      return scrolls ? SingleChildScrollView(child: grid) : grid;
    },
  );
}

/// Someone else's screen: all of it, not cropped to fill the phone. The
/// others in a row under it.
class _SharedStage extends StatelessWidget {
  final VideoTrack screen;
  final List<Widget> people;

  const _SharedStage({required this.screen, required this.people});

  @override
  Widget build(BuildContext context) => Column(
    key: const ValueKey('shared-screen'),
    children: [
      Expanded(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: ColoredBox(
            color: Colors.black,
            child: VideoTrackRenderer(screen, fit: VideoViewFit.contain),
          ),
        ),
      ),
      if (people.isNotEmpty) ...[
        const SizedBox(height: 8),
        SizedBox(
          height: 132,
          child: LayoutBuilder(
            builder: (context, box) {
              const gap = 6.0;
              final width = (box.maxWidth - gap * 2) / 3;
              return ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: people.length,
                separatorBuilder: (_, _) => const SizedBox(width: gap),
                itemBuilder: (_, i) => SizedBox(width: width, child: people[i]),
              );
            },
          ),
        ),
      ],
    ],
  );
}

/// While this phone's screen is shared: says so and stops it, as
/// WhatsApp's bar does.
class _SharingBanner extends StatelessWidget {
  final VoidCallback onStop;

  const _SharingBanner({required this.onStop});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
    child: Material(
      color: CallColors.of(context).panel,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
        child: Row(
          children: [
            Icon(
              Icons.present_to_all_rounded,
              color: CallColors.of(context).accent,
              size: 20,
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                "You're sharing your screen",
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            TextButton(
              key: const ValueKey('stop-sharing'),
              onPressed: onStop,
              style: TextButton.styleFrom(foregroundColor: CallColors.red),
              child: const Text('Stop'),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Builds again whenever anything in the room changes, e.g. who speaks.
class _RoomView extends StatefulWidget {
  final Room room;
  final Widget Function(BuildContext context, Room room) builder;

  const _RoomView({required this.room, required this.builder});

  @override
  State<_RoomView> createState() => _RoomViewState();
}

class _RoomViewState extends State<_RoomView> {
  late EventsListener<RoomEvent> _listener;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  void _listen() {
    _listener = widget.room.createListener()
      ..listen((_) {
        if (mounted) setState(() {});
      });
  }

  @override
  void didUpdateWidget(_RoomView old) {
    super.didUpdateWidget(old);
    if (old.room != widget.room) {
      _listener.dispose();
      _listen();
    }
  }

  @override
  void dispose() {
    _listener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, widget.room);
}

/// Keeps the name and buttons readable over video.
class _Shade extends StatelessWidget {
  const _Shade();

  @override
  Widget build(BuildContext context) => const IgnorePointer(
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.black54, Colors.transparent, Colors.black54],
          stops: [0, 0.3, 1],
        ),
      ),
    ),
  );
}

/// WhatsApp's "N connected": who's on the call, and adding someone.
class _ParticipantsSheet extends ConsumerWidget {
  final Map<String, User> known;
  final VoidCallback? onAdd;

  const _ParticipantsSheet({required this.known, this.onAdd});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Gone with the call.
    ref.listen(callProvider.select((call) => call?.isLive ?? false), (_, live) {
      if (!live) Navigator.of(context).maybePop();
    });
    final room = ref.read(callProvider.notifier).room;
    Widget sheet(List<User> people) => SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.6,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Close',
                    color: Colors.white70,
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  Expanded(
                    child: Text(
                      '${people.length} connected',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 48),
                ],
              ),
            ),
            if (onAdd != null)
              ListTile(
                key: const ValueKey('add-to-call'),
                onTap: onAdd,
                leading: CircleAvatar(
                  radius: 22,
                  backgroundColor: CallColors.of(context).primary,
                  child: Icon(
                    Icons.person_add_alt_1_rounded,
                    color: Colors.white,
                  ),
                ),
                title: const Text(
                  'Add participant',
                  style: TextStyle(color: Colors.white, fontSize: 17),
                ),
              ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.only(bottom: 12),
                children: [
                  for (final person in people)
                    ListTile(
                      leading: Avatar(
                        user: person,
                        size: 44,
                        showOnline: false,
                      ),
                      title: Text(
                        person.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (room == null) return sheet(const []);
    return _RoomView(
      room: room,
      builder: (context, room) => sheet([
        for (final person in room.remoteParticipants.values)
          whoIs(person, known),
      ]),
    );
  }
}

/// Someone on a call the app's chats don't give a photo for: their profile
/// (`GET /users/{userId}`). `null` if it can't be read.
final _profileProvider = FutureProvider.autoDispose.family<User?, String>((
  ref,
  userId,
) async {
  try {
    return await ref.watch(profileRepositoryProvider).user(userId);
  } on Object catch (e) {
    debugPrint('Profile of $userId on the call not read: $e');
    return null;
  }
});

final _phone = RegExp(r'^\+\d{7,15}$');
final _phoneIn = RegExp(r'\+?\d{7,15}');

bool _isPhone(String id) => _phone.hasMatch(id);

/// Who [person] in a call's room is, from [known] (by user id): the server
/// may name them by their user id, add a device to it ("+9477…:2"), or say
/// it in the room's metadata. Else whoever has their name, or just the name
/// LiveKit gives.
User whoIs(Participant person, Map<String, User> known) => identify(
  identity: person.identity,
  name: person.name,
  metadata: person.metadata,
  attributes: person.attributes,
  known: known,
);

/// [whoIs], from what LiveKit says of someone.
@visibleForTesting
User identify({
  required String identity,
  required String name,
  required Map<String, User> known,
  String? metadata,
  Map<String, String> attributes = const {},
}) {
  final details = <String, Object?>{...attributes};
  try {
    if (jsonDecode(metadata ?? '') case final Map<String, Object?> map) {
      details.addAll(map);
    }
  } on FormatException {
    // Not JSON: nothing in it.
  }
  String? detail(List<String> keys) {
    for (final key in keys) {
      if (details[key] case final String value when value.trim().isNotEmpty) {
        return value.trim();
      }
    }
    return null;
  }

  final photo = pictureUrl(
    detail(['profileImageUrl', 'avatarUrl', 'avatar', 'photoUrl', 'imageUrl']),
  );
  final number = _phoneIn.firstMatch(identity)?[0];
  final ids = [
    identity,
    ?detail(['userId', 'phoneNumber', 'phone']),
    if (number != null) number.startsWith('+') ? number : '+$number',
  ];
  User withPhoto(User user) => user.photoUrl == null && photo != null
      ? user.copyWith(photoUrl: photo)
      : user;
  for (final id in ids) {
    if (known[id] case final user?) return withPhoto(user);
  }
  final shownName = name.trim();
  if (shownName.isNotEmpty) {
    final named = [
      for (final user in known.values)
        if (user.name == shownName) user,
    ];
    if (named.length == 1) return withPhoto(named.single);
  }
  final id = ids.firstWhere(_isPhone, orElse: () => identity);
  return User(
    id: id,
    name: shownName.isEmpty ? id : shownName,
    photoUrl: photo,
  );
}

IconData _routeIcon(AudioRoute? route) => switch (route) {
  AudioRoute.bluetooth => Icons.bluetooth_audio_rounded,
  AudioRoute.speaker => Icons.volume_up_rounded,
  AudioRoute.wired => Icons.headset_rounded,
  AudioRoute.earpiece || null => Icons.phone_in_talk_rounded,
};

/// WhatsApp's audio output list: the headset, the speaker or the phone.
Future<AudioRoute?> _pickAudioOutput(
  BuildContext context,
  AudioRoutes routes,
  CallColors colors,
) => showModalBottomSheet<AudioRoute>(
  context: context,
  backgroundColor: colors.tile,
  showDragHandle: true,
  builder: (context) => SafeArea(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Text(
            'Audio output',
            style: TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        for (final route in [
          AudioRoute.bluetooth,
          AudioRoute.speaker,
          AudioRoute.wired,
          AudioRoute.earpiece,
        ])
          if (routes.available.contains(route))
            ListTile(
              key: ValueKey('route-${route.name}'),
              leading: Icon(_routeIcon(route), color: Colors.white),
              title: Text(switch (route) {
                AudioRoute.bluetooth => routes.bluetoothName ?? 'Bluetooth',
                AudioRoute.speaker => 'Speaker',
                AudioRoute.wired => 'Wired headset',
                AudioRoute.earpiece => 'Phone',
              }, style: const TextStyle(color: Colors.white)),
              trailing: routes.current == route
                  ? Icon(Icons.check_rounded, color: colors.accent)
                  : null,
              onTap: () => Navigator.of(context).pop(route),
            ),
      ],
    ),
  ),
);

/// Asked before the phone's own question, as WhatsApp does.
Future<bool?> _confirmShareScreen(BuildContext context, CallColors colors) =>
    showModalBottomSheet<bool>(
      context: context,
      backgroundColor: colors.tile,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.present_to_all_rounded,
                color: colors.accent,
                size: 44,
              ),
              const SizedBox(height: 16),
              const Text(
                'Share your screen?',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Everyone on the call will see everything on your screen, '
                'including notifications, until you stop sharing.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  key: const ValueKey('start-sharing'),
                  style: FilledButton.styleFrom(
                    backgroundColor: colors.primary,
                    foregroundColor: Colors.white,
                    shape: const StadiumBorder(),
                  ),
                  onPressed: () => Navigator.of(context).pop(true),
                  child: const Text('Start sharing'),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(foregroundColor: Colors.white70),
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
            ],
          ),
        ),
      ),
    );
