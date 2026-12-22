import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/models.dart';

class Avatar extends StatelessWidget {
  final User user;
  final double size;
  final bool showOnline;
  final bool ring;
  final bool previewOnTap;
  final VoidCallback? onTap;

  /// [user] is a group: without a photo it shows a people icon, as on
  /// WhatsApp, in place of initials.
  final bool group;

  const Avatar({
    super.key,
    required this.user,
    this.size = 52,
    this.showOnline = true,
    this.ring = false,
    this.previewOnTap = false,
    this.onTap,
    this.group = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = AppColors
        .avatarPalette[user.id.hashCode % AppColors.avatarPalette.length];
    final dot = size * 0.28;
    final url = pictureUrl(user.photoUrl);
    final ImageProvider? photo = user.photoBytes != null
        ? MemoryImage(user.photoBytes!)
        : user.photoAsset != null
        ? AssetImage(user.photoAsset!)
        : url != null
        ? NetworkImage(url)
        : null;

    Widget circle = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        // The gradient also shows while a network photo loads.
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [color, Color.lerp(color, Colors.black, 0.25)!],
        ),
        image: photo == null
            ? null
            : DecorationImage(
                image: photo,
                fit: BoxFit.cover,
                onError: (_, _) {},
              ),
      ),
      child: photo == null
          ? group
                ? Icon(
                    Icons.group_rounded,
                    color: Colors.white,
                    size: size * 0.56,
                  )
                : Text(
                    user.initials,
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: size * 0.36,
                    ),
                  )
          : null,
    );

    if (ring) {
      circle = Container(
        padding: const EdgeInsets.all(2.5),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            colors: [
              Theme.of(context).colorScheme.secondary,
              Theme.of(context).colorScheme.primary,
            ],
          ),
        ),
        child: Container(
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Theme.of(context).scaffoldBackgroundColor,
          ),
          child: circle,
        ),
      );
    }

    final avatar = Stack(
      clipBehavior: Clip.none,
      children: [
        circle,
        if (showOnline && user.isOnline)
          Positioned(
            right: ring ? 4 : 0,
            bottom: ring ? 4 : 0,
            child: Container(
              width: dot,
              height: dot,
              decoration: BoxDecoration(
                color: AppColors.accent,
                shape: BoxShape.circle,
                border: Border.all(
                  color: Theme.of(context).scaffoldBackgroundColor,
                  width: 2.5,
                ),
              ),
            ),
          ),
      ],
    );

    final handleTap =
        onTap ??
        (previewOnTap
            ? () => showAvatarPopup(context, user, group: group)
            : null);
    if (handleTap == null) return avatar;
    return Semantics(
      button: true,
      label: 'View ${user.name} photo',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: handleTap,
        child: avatar,
      ),
    );
  }
}

/// Opens [user]'s profile photo (or an enlarged avatar if none is set) in a
/// zoomable popup dialog. [group] as on [Avatar].
Future<void> showAvatarPopup(
  BuildContext context,
  User user, {
  bool group = false,
}) {
  final fallback = Avatar(
    user: user,
    size: 240,
    showOnline: false,
    group: group,
  );
  final Widget content;
  if (user.photoBytes != null) {
    content = Image.memory(user.photoBytes!, fit: BoxFit.contain);
  } else if (user.photoAsset != null) {
    content = Image.asset(user.photoAsset!, fit: BoxFit.contain);
  } else if (pictureUrl(user.photoUrl) case final url?) {
    content = Image.network(
      url,
      fit: BoxFit.contain,
      loadingBuilder: (context, child, progress) => progress == null
          ? child
          : const SizedBox.square(
              dimension: 240,
              child: Center(
                child: CircularProgressIndicator(color: Colors.white),
              ),
            ),
      errorBuilder: (_, _, _) => fallback,
    );
  } else {
    content = fallback;
  }

  return showDialog<void>(
    context: context,
    barrierColor: Colors.black87,
    builder: (dialogContext) => Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  user.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.of(dialogContext).pop(),
                style: IconButton.styleFrom(
                  backgroundColor: Colors.black54,
                  foregroundColor: Colors.white,
                ),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Flexible(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: InteractiveViewer(
                minScale: 1,
                maxScale: 4,
                child: content,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
