import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/theme_mode_provider.dart';
import '../../conversation/widgets/chat_doodle_pattern.dart';

/// How a chat looks with [color] and [wallpaper]. [small] on a card, with
/// bubbles only; else with words in them.
class ChatLookSample extends StatelessWidget {
  final Color? color;
  final ChatWallpaper wallpaper;
  final double fontSize;
  final bool small;

  const ChatLookSample({
    super.key,
    required this.color,
    required this.wallpaper,
    this.fontSize = 15,
    this.small = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = chatThemeData(Theme.of(context), color);
    final mine = theme.colorScheme.primary;
    return Theme(
      data: theme,
      child: DecoratedBox(
        decoration: wallpaper.decorationFor(theme.brightness),
        child: Stack(
          fit: StackFit.expand,
          children: [
            const ClipRect(child: ChatDoodlePattern()),
            if (small)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 14, 8, 8),
                child: Column(
                  children: [
                    _blank(Alignment.centerLeft, context.incomingBubble, 0.62),
                    const SizedBox(height: 6),
                    _blank(Alignment.centerRight, mine, 0.7),
                  ],
                ),
              )
            else
              SafeArea(
                top: false,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(12, 24, 12, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _bubble(
                        context,
                        'Hi! This is how messages you get will look.',
                        isMe: false,
                      ),
                      const SizedBox(height: 10),
                      _bubble(
                        context,
                        'And these are the ones you send 😊',
                        isMe: true,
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

  static Widget _blank(Alignment side, Color color, double width) => Align(
    alignment: side,
    child: FractionallySizedBox(
      widthFactor: width,
      child: Container(
        height: 18,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(9),
        ),
      ),
    ),
  );

  Widget _bubble(BuildContext context, String text, {required bool isMe}) {
    return Builder(
      builder: (context) {
        final colors = Theme.of(context).colorScheme;
        return Align(
          alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 280),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: isMe ? colors.primary : context.incomingBubble,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              text,
              style: TextStyle(
                color: isMe ? Colors.white : colors.onSurface,
                fontSize: fontSize,
                height: 1.3,
              ),
            ),
          ),
        );
      },
    );
  }
}
