import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/models.dart';

/// The account's community, e.g. "Colombo Club": its logo and name, shown
/// as the app's branding once an admin has approved the account into it.
class CommunityBadge extends StatelessWidget {
  final Community community;
  final double logoSize;
  final TextStyle? style;

  const CommunityBadge(
    this.community, {
    super.key,
    this.logoSize = 18,
    this.style,
  });

  @override
  Widget build(BuildContext context) => Row(
    key: const ValueKey('community'),
    mainAxisSize: MainAxisSize.min,
    children: [
      CommunityLogo(community, size: logoSize),
      SizedBox(width: logoSize * 0.4),
      Flexible(
        child: Text(
          community.displayName,
          overflow: TextOverflow.ellipsis,
          style:
              style ??
              TextStyle(
                color: context.subtext,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
        ),
      ),
    ],
  );
}

/// The community's logo, or a group icon while it has none (or it can't
/// be loaded).
class CommunityLogo extends StatelessWidget {
  final Community community;
  final double size;

  const CommunityLogo(this.community, {super.key, this.size = 18});

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final placeholder = ColoredBox(
      color: primary.withValues(alpha: 0.12),
      child: Icon(Icons.groups_rounded, size: size * 0.62, color: primary),
    );
    final logo = community.logoUrl;
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.28),
      child: SizedBox.square(
        dimension: size,
        child: logo == null
            ? placeholder
            : Image.network(
                logo,
                fit: BoxFit.cover,
                semanticLabel: '${community.displayName} logo',
                errorBuilder: (_, _, _) => placeholder,
              ),
      ),
    );
  }
}
