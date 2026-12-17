import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:livekit_client/livekit_client.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../data/models/call_models.dart';
import '../../../data/models/models.dart';
import '../../../shared/widgets/avatar.dart';
import '../../groups/view/member_picker_screen.dart';
import '../providers/call_provider.dart';
import 'floating_tile.dart';

const _background = Color(0xFF0B1B12);

/// The call on this phone, full screen: who, how long, and the buttons.
/// Closing it (the arrow, or back) leaves the call running; the bar at
/// the top of the app comes back to it.
class CallScreen extends ConsumerStatefulWidget {
  const CallScreen({super.key});

  @override
  ConsumerState<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends ConsumerState<CallScreen> {
  Timer? _tick;

  /// This phone's camera fills the screen and the other person is in the
  /// small picture: a tap on it swaps them, as on WhatsApp.
  bool _swapped = false;

  CallController get _controller => ref.read(callProvider.notifier);

  @override
  void initState() {
    super.initState();
    // The length of the call.
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && ref.read(callProvider)?.phase == CallPhase.connected) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _addPerson(CallState call) async {
    final picked = await Navigator.of(context).push<List<User>>(
      MaterialPageRoute(
        builder: (_) => MemberPickerScreen(
          title: 'Add to call',
          doneLabel: 'Ring',
          exclude: {call.peer.id},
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
    final ok = await _confirmShareScreen(context);
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _controller.setScreenShare(true);
    } on CallException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final call = ref.watch(callProvider);
    if (call == null) {
      return const Scaffold(backgroundColor: _background);
    }
    final room = _controller.room;
    final status = call.phase == CallPhase.connected && !call.reconnecting
        ? _elapsed(call)
        : call.status;
    _Header header({bool compact = false}) => _Header(
      call: call,
      status: status,
      compact: compact,
      onMinimize: () => Navigator.of(context).maybePop(),
      onAddPerson: call.canInvite ? () => _addPerson(call) : null,
    );
    final connected = call.phase == CallPhase.connected;
    VoidCallback? share;
    if (connected && _controller.canShareScreen) {
      share = call.sharingScreen
          ? () => _controller.setScreenShare(false)
          : _shareScreen;
    }
    Widget column({required Widget middle, bool compact = false}) => SafeArea(
      child: Column(
        children: [
          header(compact: compact),
          Expanded(child: middle),
          if (call.sharingScreen && connected)
            _SharingBanner(onStop: () => _controller.setScreenShare(false)),
          _Controls(
            call: call,
            controller: _controller,
            canShareScreen: _controller.canShareScreen,
            onShareScreen: share,
          ),
        ],
      ),
    );

    return Scaffold(
      backgroundColor: _background,
      body: room != null && call.phase == CallPhase.connected
          ? _RoomView(
              room: room,
              builder: (context, people, myCamera) {
                final videos = [
                  for (final person in people)
                    if (_cameraOf(person) case final track?) (person, track),
                ];
                // Someone's shared screen takes the whole call, as on
                // WhatsApp.
                final shared = [
                  for (final person in people)
                    if (_screenOf(person) case final track?)
                      _SharedScreen(
                        name: call.isGroup ? _nameOf(person) : call.peer.name,
                        track: track,
                      ),
                ].firstOrNull;
                final grid = call.isGroup && people.length > 1;
                final theirs = videos.firstOrNull?.$2;
                final canSwap =
                    shared == null &&
                    !grid &&
                    theirs != null &&
                    myCamera != null;
                final swapped = _swapped && canSwap;
                final big = swapped ? myCamera : theirs;
                final small = swapped ? theirs : myCamera;
                final stage = shared != null
                    ? null
                    : grid
                    ? _Grid(people: people)
                    : big != null
                    ? _Video(big)
                    : null;
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    ?stage,
                    if (stage != null) const _Shade(),
                    column(
                      compact: stage != null || shared != null,
                      // The small picture moves between the header and
                      // the buttons.
                      middle: Stack(
                        fit: StackFit.expand,
                        children: [
                          shared ??
                              (stage == null
                                  ? _Portrait(call: call, status: status)
                                  : const SizedBox.shrink()),
                          if (small != null)
                            FloatingTile(
                              onTap: canSwap
                                  ? () => setState(() => _swapped = !swapped)
                                  : null,
                              child: _Video(small),
                            ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            )
          : column(
              middle: _Portrait(call: call, status: status),
            ),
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
  Widget build(BuildContext context) => VideoTrackRenderer(
    track,
    key: ValueKey(track.sid ?? track.mediaStreamTrack.id),
    fit: VideoViewFit.cover,
  );
}

/// The other side's camera, if it's on.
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

String _nameOf(Participant person) =>
    person.name.isEmpty ? person.identity : person.name;

/// Someone else's screen: all of it, not cropped to fill the phone.
class _SharedScreen extends StatelessWidget {
  final String name;
  final VideoTrack track;

  const _SharedScreen({required this.name, required this.track});

  @override
  Widget build(BuildContext context) => Column(
    key: const ValueKey('shared-screen'),
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.screen_share_rounded,
              size: 16,
              color: Colors.white70,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                '$name is sharing their screen',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
            ),
          ],
        ),
      ),
      Expanded(child: VideoTrackRenderer(track, fit: VideoViewFit.contain)),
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
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    child: Material(
      color: Colors.white.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
        child: Row(
          children: [
            const Icon(
              Icons.screen_share_rounded,
              color: AppColors.accent,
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
              style: TextButton.styleFrom(
                foregroundColor: Colors.redAccent.shade100,
              ),
              child: const Text('Stop'),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Builds again whenever anything in the room changes.
class _RoomView extends StatefulWidget {
  final Room room;
  final Widget Function(
    BuildContext context,
    List<RemoteParticipant> people,
    VideoTrack? myCamera,
  )
  builder;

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
  Widget build(BuildContext context) {
    final room = widget.room;
    final me = room.localParticipant;
    return widget.builder(
      context,
      room.remoteParticipants.values.toList(),
      me == null ? null : _cameraOf(me),
    );
  }
}

/// Group calls: everyone else, with their camera or their name.
class _Grid extends StatelessWidget {
  final List<RemoteParticipant> people;

  const _Grid({required this.people});

  @override
  Widget build(BuildContext context) {
    final columns = people.length <= 2 ? 1 : 2;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 72, 8, 140),
        child: GridView.count(
          crossAxisCount: columns,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: columns == 1 ? 1.4 : 0.8,
          physics: const NeverScrollableScrollPhysics(),
          children: [
            for (final person in people)
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: ColoredBox(
                  color: Colors.white10,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (_cameraOf(person) case final track?)
                        VideoTrackRenderer(track, fit: VideoViewFit.cover)
                      else
                        Center(
                          child: Avatar(
                            user: User(
                              id: person.identity,
                              name: person.name.isEmpty
                                  ? person.identity
                                  : person.name,
                            ),
                            size: 64,
                            showOnline: false,
                          ),
                        ),
                      Positioned(
                        left: 10,
                        bottom: 8,
                        right: 10,
                        child: Row(
                          children: [
                            if (!person.isMicrophoneEnabled())
                              const Padding(
                                padding: EdgeInsets.only(right: 4),
                                child: Icon(
                                  Icons.mic_off_rounded,
                                  size: 16,
                                  color: Colors.white,
                                ),
                              ),
                            Expanded(
                              child: Text(
                                person.name.isEmpty
                                    ? person.identity
                                    : person.name,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Keeps the text and buttons readable over video.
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
          stops: [0, 0.35, 1],
        ),
      ),
    ),
  );
}

class _Header extends StatelessWidget {
  final CallState call;
  final String status;

  /// Over video: the name and time go up here.
  final bool compact;
  final VoidCallback onMinimize;
  final VoidCallback? onAddPerson;

  const _Header({
    required this.call,
    required this.status,
    required this.onMinimize,
    this.compact = false,
    this.onAddPerson,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
    child: Row(
      children: [
        IconButton(
          tooltip: 'Back to chats',
          onPressed: onMinimize,
          color: Colors.white,
          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
        ),
        Expanded(
          child: compact
              ? Column(
                  children: [
                    Text(
                      call.peer.name,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (call.isEncrypted) ...[
                          const Icon(
                            Icons.lock_rounded,
                            size: 13,
                            color: Colors.white70,
                            semanticLabel: 'End-to-end encrypted',
                          ),
                          const SizedBox(width: 4),
                        ],
                        Flexible(
                          child: Text(
                            status,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                )
              : Column(
                  children: [
                    _HeaderLine(
                      icon: call.type.isVideo
                          ? Icons.videocam_rounded
                          : Icons.call_rounded,
                      text:
                          'ChatWBee ${call.type.isVideo ? 'video' : 'voice'} '
                          'call',
                    ),
                    if (call.isEncrypted) ...[
                      const SizedBox(height: 3),
                      const _HeaderLine(
                        icon: Icons.lock_rounded,
                        text: 'End-to-end encrypted',
                      ),
                    ],
                  ],
                ),
        ),
        if (onAddPerson != null)
          IconButton(
            tooltip: 'Add person',
            onPressed: onAddPerson,
            color: Colors.white,
            icon: const Icon(Icons.person_add_alt_1_rounded),
          )
        else
          const SizedBox(width: 48),
      ],
    ),
  );
}

class _HeaderLine extends StatelessWidget {
  final IconData icon;
  final String text;

  const _HeaderLine({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      Icon(icon, size: 14, color: Colors.white60),
      const SizedBox(width: 6),
      Flexible(
        child: Text(
          text,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white60, fontSize: 12),
        ),
      ),
    ],
  );
}

/// Who the call is with: photo, name and how it's going.
class _Portrait extends StatelessWidget {
  final CallState call;
  final String status;

  const _Portrait({required this.call, required this.status});

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Avatar(user: call.peer, size: 128, showOnline: false),
          const SizedBox(height: 24),
          Text(
            call.peer.name,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              color: Colors.white,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            status,
            key: const ValueKey('call-status'),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: call.phase == CallPhase.ended
                  ? Colors.redAccent.shade100
                  : Colors.white70,
              fontSize: 16,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (call.phase == CallPhase.connected &&
              !call.reconnecting &&
              call.isGroup) ...[
            const SizedBox(height: 4),
            Text(
              call.status,
              style: const TextStyle(color: Colors.white54, fontSize: 13),
            ),
          ],
        ],
      ),
    ),
  );
}

class _Controls extends StatelessWidget {
  final CallState call;
  final CallController controller;

  /// The phone can share its screen: the button is there.
  final bool canShareScreen;

  /// Starts or stops sharing; `null` until the call is connected.
  final VoidCallback? onShareScreen;

  const _Controls({
    required this.call,
    required this.controller,
    this.canShareScreen = false,
    this.onShareScreen,
  });

  @override
  Widget build(BuildContext context) {
    if (call.phase == CallPhase.incoming) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(40, 16, 40, 40),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _RoundButton(
              icon: Icons.call_end_rounded,
              label: 'Decline',
              color: Colors.red,
              size: 72,
              onPressed: controller.decline,
            ),
            _RoundButton(
              icon: call.type.isVideo
                  ? Icons.videocam_rounded
                  : Icons.call_rounded,
              label: 'Answer',
              color: AppColors.accent,
              size: 72,
              onPressed: controller.answer,
            ),
          ],
        ),
      );
    }
    final ended = call.phase == CallPhase.ended;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ButtonRow(
            children: [
              if (call.audioRoutes case final routes? when routes.hasBluetooth)
                // A headset is there: pick where the audio goes.
                _RoundButton(
                  key: const ValueKey('audio-output'),
                  icon: _routeIcon(routes.current),
                  label: 'Audio',
                  selected: routes.current == AudioRoute.speaker,
                  onPressed: ended
                      ? null
                      : () async {
                          final route = await _pickAudioOutput(context, routes);
                          if (route != null) controller.setAudioRoute(route);
                        },
                )
              else
                _RoundButton(
                  icon: call.speakerOn
                      ? Icons.volume_up_rounded
                      : Icons.volume_down_rounded,
                  label: 'Speaker',
                  selected: call.speakerOn,
                  onPressed: ended
                      ? null
                      : () => controller.setSpeaker(!call.speakerOn),
                ),
              _RoundButton(
                icon: call.cameraOn
                    ? Icons.videocam_rounded
                    : Icons.videocam_off_rounded,
                label: 'Camera',
                selected: call.cameraOn,
                onPressed: ended
                    ? null
                    : () => controller.setCamera(!call.cameraOn),
              ),
              if (call.cameraOn)
                _RoundButton(
                  icon: Icons.cameraswitch_rounded,
                  label: 'Flip',
                  onPressed: ended ? null : controller.switchCamera,
                ),
              _RoundButton(
                icon: call.micOn ? Icons.mic_rounded : Icons.mic_off_rounded,
                label: call.micOn ? 'Mute' : 'Unmute',
                selected: !call.micOn,
                onPressed: ended
                    ? null
                    : () => controller.setMicrophone(!call.micOn),
              ),
              if (canShareScreen)
                _RoundButton(
                  key: const ValueKey('share-screen'),
                  icon: call.sharingScreen
                      ? Icons.stop_screen_share_rounded
                      : Icons.screen_share_rounded,
                  label: call.sharingScreen ? 'Sharing' : 'Share',
                  selected: call.sharingScreen,
                  onPressed: ended ? null : onShareScreen,
                ),
            ],
          ),
          const SizedBox(height: 28),
          _RoundButton(
            icon: Icons.call_end_rounded,
            label: ended ? 'Ended' : 'End call',
            color: Colors.red,
            size: 68,
            onPressed: ended ? null : controller.hangUp,
          ),
        ],
      ),
    );
  }
}

/// The call's buttons side by side, each with the same room, so they
/// still fit a small phone.
class _ButtonRow extends StatelessWidget {
  final List<Widget> children;

  const _ButtonRow({required this.children});

  @override
  Widget build(BuildContext context) =>
      Row(children: [for (final child in children) Expanded(child: child)]);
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
) => showModalBottomSheet<AudioRoute>(
  context: context,
  backgroundColor: const Color(0xFF16261D),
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
                  ? const Icon(Icons.check_rounded, color: AppColors.accent)
                  : null,
              onTap: () => Navigator.of(context).pop(route),
            ),
      ],
    ),
  ),
);

/// Asked before the phone's own question, as WhatsApp does.
Future<bool?> _confirmShareScreen(BuildContext context) =>
    showModalBottomSheet<bool>(
      context: context,
      backgroundColor: const Color(0xFF16261D),
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.screen_share_rounded,
                color: AppColors.accent,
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
                    backgroundColor: AppColors.accent,
                    foregroundColor: Colors.white,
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

class _RoundButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color? color;
  final double size;
  final bool selected;
  final VoidCallback? onPressed;

  const _RoundButton({
    super.key,
    required this.icon,
    required this.label,
    this.color,
    this.size = 56,
    this.selected = false,
    this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final fill =
        color ??
        (selected ? Colors.white : Colors.white.withValues(alpha: 0.14));
    final iconColor = color != null
        ? Colors.white
        : selected
        ? _background
        : Colors.white;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: onPressed == null ? fill.withValues(alpha: 0.4) : fill,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: SizedBox(
              width: size,
              height: size,
              child: Icon(
                icon,
                color: iconColor,
                size: size * 0.45,
                semanticLabel: label,
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white70, fontSize: 12),
        ),
      ],
    );
  }
}
