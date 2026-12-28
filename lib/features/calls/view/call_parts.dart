import 'dart:math';

import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/models.dart';
import '../../../shared/widgets/avatar.dart';

/// The call screen's colours: the app's own (Settings > Theme), always
/// dark, as WhatsApp's call screen is.
class CallColors {
  /// Where they come from.
  final AppThemePalette palette;

  const CallColors(this.palette);

  Color get background => palette.darkBackground;

  /// Someone's tile, and the sheets.
  Color get tile => palette.darkSurface;

  /// The button bar, and the ⋯ menu.
  Color get panel => palette.darkIncoming;
  Color get button => Color.lerp(palette.darkIncoming, Colors.white, 0.08)!;
  Color get outline => Color.lerp(palette.darkIncoming, Colors.white, 0.12)!;

  /// Join, Answer, Start sharing.
  Color get primary => palette.primary;

  /// "You", and what's on: the ringing dot, a good connection.
  Color get accent => palette.accent;

  static const subtext = AppColors.darkSubtext;
  static const red = Colors.red;

  /// Someone's name and speaking border: their avatar's colour, a little
  /// lighter to read on the dark tile.
  Color nameOf(CallPerson person) => person.isMe
      ? accent
      : Color.lerp(
          AppColors.avatarPalette[person.user.id.hashCode %
              AppColors.avatarPalette.length],
          Colors.white,
          0.2,
        )!;

  /// The colours of the call screen [context] is in; the app's green
  /// elsewhere.
  static CallColors of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CallTheme>()?.colors ??
      const CallColors(AppThemePalette.green);
}

/// Gives the call screen, and its sheets, [colors].
class CallTheme extends InheritedWidget {
  final CallColors colors;

  const CallTheme({super.key, required this.colors, required super.child});

  @override
  bool updateShouldNotify(CallTheme old) =>
      old.colors.palette != colors.palette;
}

/// Someone on the call, this phone's user included, as their tile shows
/// them.
class CallPerson {
  /// Their user id, which is who they are in the room.
  final String id;
  final User user;
  final bool isMe;
  final bool micOn;
  final bool speaking;

  /// 0 to 1.
  final double audioLevel;
  final VideoTrack? camera;
  final VideoTrack? screen;
  final bool handRaised;

  /// Their phone has the call on hold, e.g. for a normal call.
  final bool onHold;

  const CallPerson({
    required this.id,
    required this.user,
    this.isMe = false,
    this.micOn = true,
    this.speaking = false,
    this.audioLevel = 0,
    this.camera,
    this.screen,
    this.handRaised = false,
    this.onHold = false,
  });

  String get label => isMe ? 'You' : user.name;
}

/// A round button: in the header, the bar and the ⋯ menu.
class CallCircleButton extends StatelessWidget {
  final IconData? icon;

  /// Instead of [icon], e.g. an emoji.
  final Widget? child;
  final String tooltip;
  final VoidCallback? onPressed;

  /// The bar's, unless given.
  final Color? color;
  final Color iconColor;
  final double size;

  const CallCircleButton({
    super.key,
    this.icon,
    this.child,
    required this.tooltip,
    this.onPressed,
    this.color,
    this.iconColor = Colors.white,
    this.size = 48,
  });

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Material(
      color: _fill(context),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: SizedBox.square(
          dimension: size,
          child: Center(
            child:
                child ??
                Icon(
                  icon,
                  size: size * 0.46,
                  color: onPressed == null
                      ? iconColor.withValues(alpha: 0.5)
                      : iconColor,
                ),
          ),
        ),
      ),
    ),
  );

  Color _fill(BuildContext context) {
    final fill = color ?? CallColors.of(context).panel;
    return onPressed == null ? fill.withValues(alpha: 0.5) : fill;
  }
}

/// A button in the bar at the bottom: white while [selected], e.g. the
/// speaker while it's on.
class CallBarButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final bool selected;
  final Color? color;
  final VoidCallback? onPressed;

  const CallBarButton({
    super.key,
    required this.icon,
    required this.tooltip,
    this.selected = false,
    this.color,
    this.onPressed,
  });

  @override
  Widget build(BuildContext context) => CallCircleButton(
    icon: icon,
    tooltip: tooltip,
    size: 54,
    onPressed: onPressed,
    color: color ?? (selected ? Colors.white : CallColors.of(context).button),
    iconColor: color == null && selected
        ? CallColors.of(context).background
        : Colors.white,
  );
}

/// WhatsApp's bar of call buttons, in a pill.
class CallControlBar extends StatelessWidget {
  final List<Widget> children;

  const CallControlBar({super.key, required this.children});

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
    decoration: BoxDecoration(
      color: CallColors.of(context).panel,
      borderRadius: BorderRadius.circular(48),
      border: Border.all(color: CallColors.of(context).outline),
    ),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: children,
    ),
  );
}

/// The name and the time at the top, between two round buttons.
class CallHeader extends StatelessWidget {
  final String title;
  final String subtitle;

  /// Before the subtitle, e.g. while it rings.
  final IconData? subtitleIcon;
  final Widget? leading;
  final Widget? trailing;

  /// While the call rings here: bigger, lower and without buttons.
  final bool large;

  const CallHeader({
    super.key,
    required this.title,
    required this.subtitle,
    this.subtitleIcon,
    this.leading,
    this.trailing,
    this.large = false,
  });

  @override
  Widget build(BuildContext context) {
    final texts = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.white,
            fontSize: large ? 28 : 18,
            fontWeight: FontWeight.w700,
          ),
        ),
        SizedBox(height: large ? 6 : 2),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (subtitleIcon != null) ...[
              Icon(
                subtitleIcon,
                size: large ? 18 : 14,
                color: CallColors.subtext,
              ),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(
                subtitle,
                key: const ValueKey('call-status'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: CallColors.subtext,
                  fontSize: large ? 17 : 15,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ],
    );
    if (large) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(24, 48, 24, 0),
        child: texts,
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Row(
        children: [
          SizedBox(width: 48, child: leading),
          const SizedBox(width: 8),
          Expanded(child: texts),
          const SizedBox(width: 8),
          SizedBox(width: 48, child: trailing),
        ],
      ),
    );
  }
}

/// Someone on the call: their camera, or their photo and name. A coloured
/// border while they speak, as on WhatsApp.
class CallTile extends StatelessWidget {
  final CallPerson person;

  /// Small: the floating "You", or the row under a shared screen. No name.
  final bool compact;
  final double radius;

  /// An emoji they just sent, and what tells one from the next.
  final (String, int)? reaction;

  const CallTile({
    super.key,
    required this.person,
    this.compact = false,
    this.radius = 12,
    this.reaction,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final camera = person.camera;
      final shortest = box.biggest.shortestSide;
      final avatar = (shortest * (compact ? 0.44 : 0.36)).clamp(28.0, 84.0);
      final borderRadius = BorderRadius.circular(radius);
      return ClipRRect(
        borderRadius: borderRadius,
        child: ColoredBox(
          color: CallColors.of(context).tile,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (camera != null)
                // Black till the first frame, and wherever the picture
                // doesn't reach.
                ColoredBox(
                  color: Colors.black,
                  child: VideoTrackRenderer(
                    camera,
                    key: ValueKey(camera.sid ?? camera.mediaStreamTrack.id),
                    fit: VideoViewFit.cover,
                  ),
                )
              else
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Stack(
                        clipBehavior: Clip.none,
                        alignment: Alignment.bottomCenter,
                        children: [
                          Avatar(
                            user: person.user,
                            size: avatar,
                            showOnline: false,
                          ),
                          if (person.micOn)
                            Positioned(
                              bottom: -5,
                              child: VoiceDots(
                                speaking: person.speaking,
                                level: person.audioLevel,
                                color: CallColors.of(context).nameOf(person),
                              ),
                            ),
                        ],
                      ),
                      if (!compact) ...[
                        const SizedBox(height: 14),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Text(
                            person.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: CallColors.of(context).nameOf(person),
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              if (!person.micOn)
                Positioned(
                  left: compact ? 6 : 10,
                  top: compact ? 6 : 10,
                  child: _Badge(
                    size: compact ? 24 : 30,
                    child: Icon(
                      Icons.mic_off_rounded,
                      size: compact ? 14 : 17,
                      color: Colors.white,
                      semanticLabel: '${person.label} muted',
                    ),
                  ),
                ),
              if (person.handRaised)
                Positioned(
                  right: compact ? 6 : 10,
                  top: compact ? 6 : 10,
                  child: _Badge(
                    size: compact ? 24 : 30,
                    child: Text(
                      '✋',
                      semanticsLabel: '${person.label} raised a hand',
                      style: TextStyle(fontSize: compact ? 13 : 16),
                    ),
                  ),
                ),
              if (person.onHold)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: compact ? 6 : 12,
                  child: Center(
                    child: OnHoldPill(label: person.label, compact: compact),
                  ),
                ),
              if (reaction case (final emoji, final serial))
                FloatingEmoji(
                  key: ValueKey(serial),
                  emoji: emoji,
                  size: compact ? 28 : 40,
                ),
              if (person.speaking && person.micOn)
                IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: borderRadius,
                      border: Border.all(
                        color: CallColors.of(context).nameOf(person),
                        width: 3,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

/// "On hold" over someone's picture; a pause sign on a small tile.
class OnHoldPill extends StatelessWidget {
  /// Who has the call on hold, for screen readers.
  final String label;
  final bool compact;

  const OnHoldPill({super.key, required this.label, this.compact = false});

  @override
  Widget build(BuildContext context) => Semantics(
    label: '$label on hold',
    excludeSemantics: true,
    child: Container(
      key: const ValueKey('on-hold'),
      padding: compact
          ? const EdgeInsets.all(4)
          : const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.pause_rounded,
            size: compact ? 14 : 16,
            color: Colors.white,
          ),
          if (!compact) ...[
            const SizedBox(width: 4),
            const Text(
              'On hold',
              style: TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
    ),
  );
}

class _Badge extends StatelessWidget {
  final double size;
  final Widget child;

  const _Badge({required this.size, required this.child});

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.35),
      shape: BoxShape.circle,
    ),
    child: child,
  );
}

/// The dots under someone's photo, which move while they speak.
class VoiceDots extends StatefulWidget {
  final bool speaking;

  /// 0 to 1: how loud.
  final double level;
  final Color color;

  const VoiceDots({
    super.key,
    required this.speaking,
    required this.color,
    this.level = 0,
  });

  @override
  State<VoiceDots> createState() => _VoiceDotsState();
}

class _VoiceDotsState extends State<VoiceDots>
    with SingleTickerProviderStateMixin {
  static const _shape = [0.35, 0.6, 0.85, 1.0, 0.85, 0.6, 0.35];

  late final _wave = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void initState() {
    super.initState();
    if (widget.speaking) _wave.repeat();
  }

  @override
  void didUpdateWidget(VoiceDots old) {
    super.didUpdateWidget(old);
    if (widget.speaking && !_wave.isAnimating) {
      _wave.repeat();
    } else if (!widget.speaking && _wave.isAnimating) {
      _wave.stop();
    }
  }

  @override
  void dispose() {
    _wave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox(
      height: 14,
      child: AnimatedBuilder(
        animation: _wave,
        builder: (context, _) {
          final loud = 0.55 + 0.45 * widget.level.clamp(0.0, 1.0);
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < _shape.length; i++)
                Container(
                  width: 4,
                  height: widget.speaking
                      ? 4 +
                            10 *
                                _shape[i] *
                                loud *
                                (0.5 +
                                    0.5 *
                                        sin(
                                          _wave.value * 2 * pi + i * 0.9,
                                        ).abs())
                      : 4,
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  decoration: BoxDecoration(
                    color: widget.color,
                    borderRadius: BorderRadius.circular(2),
                    // To stand out on the photo they overlap.
                    border: Border.all(
                      color: Colors.black.withValues(alpha: 0.75),
                      width: 1,
                      strokeAlign: BorderSide.strokeAlignOutside,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    ),
  );
}

/// An emoji sent on the call: rises and fades, once.
class FloatingEmoji extends StatefulWidget {
  final String emoji;
  final double size;

  const FloatingEmoji({super.key, required this.emoji, this.size = 40});

  static const duration = Duration(milliseconds: 2400);

  @override
  State<FloatingEmoji> createState() => _FloatingEmojiState();
}

class _FloatingEmojiState extends State<FloatingEmoji>
    with SingleTickerProviderStateMixin {
  late final _rise = AnimationController(
    vsync: this,
    duration: FloatingEmoji.duration,
  )..forward();

  @override
  void dispose() {
    _rise.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: AnimatedBuilder(
      animation: _rise,
      builder: (context, child) {
        final t = _rise.value;
        final up = Curves.easeOutCubic.transform(t);
        return Align(
          alignment: Alignment(0, 0.75 - up * 1.1),
          child: Opacity(
            opacity: t < 0.7 ? 1 : (1 - t) / 0.3,
            child: Transform.scale(
              scale: t < 0.12 ? t / 0.12 : 1,
              child: child,
            ),
          ),
        );
      },
      child: Text(widget.emoji, style: TextStyle(fontSize: widget.size)),
    ),
  );
}

/// A few faces, one over the other, e.g. who's on a call ringing here.
class FacePile extends StatelessWidget {
  final List<User> people;
  final double size;

  const FacePile({super.key, required this.people, this.size = 30});

  @override
  Widget build(BuildContext context) {
    final shown = people.take(3).toList();
    final step = size * 0.62;
    return SizedBox(
      width: size + step * (shown.length - 1) + 4,
      height: size + 4,
      child: Stack(
        children: [
          for (final (i, person) in shown.indexed)
            Positioned(
              left: step * i,
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: CallColors.of(context).background,
                  shape: BoxShape.circle,
                ),
                child: Avatar(user: person, size: size, showOnline: false),
              ),
            ),
        ],
      ),
    );
  }
}

/// While a call rings here: who's ringing, and Ignore or Join, as on
/// WhatsApp.
class IncomingCallCard extends StatelessWidget {
  final String text;
  final List<User> faces;
  final String declineLabel;
  final String acceptLabel;
  final VoidCallback onDecline;
  final VoidCallback onAccept;

  /// The bar's grey, unless given: e.g. red for "End".
  final Color? declineColor;
  final IconData? declineIcon;
  final IconData? acceptIcon;
  final Key declineKey;
  final Key acceptKey;

  const IncomingCallCard({
    super.key,
    required this.text,
    required this.declineLabel,
    required this.acceptLabel,
    required this.onDecline,
    required this.onAccept,
    this.faces = const [],
    this.declineColor,
    this.declineIcon,
    this.acceptIcon,
    this.declineKey = const ValueKey('decline-call'),
    this.acceptKey = const ValueKey('answer-call'),
  });

  /// While the call is on hold, as on WhatsApp: End, or Resume.
  const IncomingCallCard.onHold({
    super.key,
    required VoidCallback onEnd,
    required VoidCallback onResume,
  }) : text = 'Call on hold',
       faces = const [],
       declineLabel = 'End',
       acceptLabel = 'Resume',
       onDecline = onEnd,
       onAccept = onResume,
       declineColor = CallColors.red,
       declineIcon = Icons.call_end_rounded,
       acceptIcon = Icons.play_arrow_rounded,
       declineKey = const ValueKey('end-held-call'),
       acceptKey = const ValueKey('resume-call');

  @override
  Widget build(BuildContext context) {
    ButtonStyle style(Color color) => FilledButton.styleFrom(
      backgroundColor: color,
      foregroundColor: Colors.white,
      minimumSize: const Size.fromHeight(50),
      shape: const StadiumBorder(),
      textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
        fontSize: 16,
        fontWeight: FontWeight.w700,
      ),
    );
    Widget button(
      Key key,
      Color color,
      IconData? icon,
      String label,
      VoidCallback onPressed,
    ) => icon == null
        ? FilledButton(
            key: key,
            style: style(color),
            onPressed: onPressed,
            child: Text(label),
          )
        : FilledButton.icon(
            key: key,
            style: style(color),
            onPressed: onPressed,
            icon: Icon(icon),
            label: Text(label),
          );
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      decoration: BoxDecoration(
        color: CallColors.of(context).background,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: CallColors.of(context).outline),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 14, 14),
            child: Row(
              children: [
                Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: CallColors.of(context).accent,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    text,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 17),
                  ),
                ),
                if (faces.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  FacePile(people: faces),
                ],
              ],
            ),
          ),
          Divider(
            height: 1,
            thickness: 1,
            color: CallColors.of(context).outline,
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: button(
                    declineKey,
                    declineColor ?? CallColors.of(context).button,
                    declineIcon,
                    declineLabel,
                    onDecline,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: button(
                    acceptKey,
                    CallColors.of(context).primary,
                    acceptIcon,
                    acceptLabel,
                    onAccept,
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

/// A pill to set something before answering, e.g. "Mute".
class CallPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onPressed;

  const CallPill({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.selected = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = selected ? CallColors.of(context).background : Colors.white;
    return Material(
      color: selected ? Colors.white : CallColors.of(context).panel,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: color),
              const SizedBox(width: 10),
              Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A line of the ⋯ menu.
class CallMenuItem {
  final Key? key;
  final Widget icon;
  final String label;
  final VoidCallback? onTap;

  const CallMenuItem({
    this.key,
    required this.icon,
    required this.label,
    this.onTap,
  });
}

/// WhatsApp's ⋯ on a call: emojis for everyone, then "Raise hand", "Share
/// screen" and the like.
class CallMorePanel extends StatelessWidget {
  final List<String> emojis;
  final ValueChanged<String> onReact;
  final VoidCallback onMoreEmojis;
  final List<CallMenuItem> items;

  const CallMorePanel({
    super.key,
    required this.emojis,
    required this.onReact,
    required this.onMoreEmojis,
    required this.items,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          decoration: BoxDecoration(
            color: CallColors.of(context).panel,
            borderRadius: BorderRadius.circular(40),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              for (final emoji in emojis)
                Flexible(
                  child: InkResponse(
                    key: ValueKey('react-$emoji'),
                    onTap: () => onReact(emoji),
                    radius: 26,
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Text(emoji, style: const TextStyle(fontSize: 28)),
                    ),
                  ),
                ),
              CallCircleButton(
                icon: Icons.add_rounded,
                tooltip: 'More reactions',
                color: CallColors.of(context).button,
                size: 42,
                onPressed: onMoreEmojis,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Material(
          color: CallColors.of(context).panel,
          borderRadius: BorderRadius.circular(28),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final item in items)
                  InkWell(
                    key: item.key,
                    onTap: item.onTap,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 46,
                            height: 46,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: CallColors.of(context).button,
                              shape: BoxShape.circle,
                            ),
                            child: item.icon,
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Text(
                              item.label,
                              style: TextStyle(
                                color: item.onTap == null
                                    ? Colors.white38
                                    : Colors.white,
                                fontSize: 17,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

/// A short line at the top, e.g. "Nimal raised a hand".
class CallToast extends StatelessWidget {
  final String text;

  const CallToast({super.key, required this.text});

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(top: 8),
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
    decoration: BoxDecoration(
      color: CallColors.of(context).panel.withValues(alpha: 0.95),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: const TextStyle(color: Colors.white, fontSize: 14),
    ),
  );
}
