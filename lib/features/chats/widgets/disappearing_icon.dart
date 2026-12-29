import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';

/// The small timer by a chat's name while its new messages disappear
/// (MOBILE_INTEGRATION §7 "Disappearing messages").
class DisappearingIcon extends StatelessWidget {
  const DisappearingIcon({super.key, this.size = 15});

  final double size;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.only(start: 4),
    child: Icon(
      Icons.timer_outlined,
      key: const ValueKey('disappearing-timer'),
      size: size,
      color: context.subtext,
      semanticLabel: 'Disappearing messages',
    ),
  );
}
