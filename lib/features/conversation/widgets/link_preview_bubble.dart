import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/models.dart';
import '../../links/link_previews.dart';
import '../../links/page_previews.dart';

/// How wide a message with a link preview is, as wide as a photo's.
const linkCardWidth = 260.0;

/// A link's preview at the top of a message, as MOBILE_INTEGRATION §6
/// lays it out: the page's picture across the card at its own shape (no
/// higher than [maxPictureHeight]), its title, two lines of its
/// description, and a row with a link icon, the site of the link written
/// in the text and the site's own icon. Tapping it opens the link.
///
/// [compact]: the picture small beside the title, e.g. in a list of a
/// chat's links.
class MessageLinkCard extends StatelessWidget {
  final MessageLink link;
  final bool isMe;
  final VoidCallback? onTap;
  final bool compact;

  /// About 420 pt, as the guide says.
  static const maxPictureHeight = 420.0;

  const MessageLinkCard({
    super.key,
    required this.link,
    required this.isMe,
    this.onTap,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final background = isMe
        ? Colors.black.withValues(alpha: 0.16)
        : context.isDark
        ? Colors.white.withValues(alpha: 0.07)
        : Colors.black.withValues(alpha: 0.05);
    final titleColor = isMe
        ? Colors.white
        : Theme.of(context).colorScheme.onSurface;
    final subColor = isMe ? Colors.white70 : context.subtext;
    final image = link.image;
    final icon = link.icon;
    final texts = Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (link.title case final title?)
            Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: titleColor,
                fontWeight: FontWeight.w600,
                fontSize: 14,
                height: 1.25,
              ),
            ),
          if (link.description case final description?)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: subColor, fontSize: 12.5, height: 1.25),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              key: const ValueKey('link-site'),
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.link_rounded, size: 14, color: subColor),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    linkHost(link.uri),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: subColor, fontSize: 11.5),
                  ),
                ),
                if (icon != null) ...[
                  const SizedBox(width: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: Image.memory(
                      icon,
                      key: const ValueKey('link-icon'),
                      width: 16,
                      height: 16,
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );

    Widget picture(double? width, double? height) => Image.memory(
      image!,
      key: const ValueKey('link-picture'),
      width: width,
      height: height,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => SizedBox(width: width, height: height),
    );

    final size = link.imageSize;
    final Widget body;
    if (image != null && size != null && !compact) {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Across the card at its own shape; a tall one is cut to the
          // highest it may be.
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: maxPictureHeight),
            child: AspectRatio(
              aspectRatio: size.width / size.height,
              child: picture(null, null),
            ),
          ),
          texts,
        ],
      );
    } else if (image != null) {
      body = Row(
        children: [
          picture(84, 84),
          Expanded(child: texts),
        ],
      );
    } else {
      body = texts;
    }
    return Material(
      color: background,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const ValueKey('link-card'),
        onTap: onTap,
        child: body,
      ),
    );
  }
}

/// The preview of the first link in the text being typed, above the text
/// box, as on WhatsApp. It goes with the message unless [onClose]d; none
/// shows if the page has nothing to show.
class ComposerLinkPreview extends ConsumerWidget {
  final Uri url;
  final VoidCallback onClose;

  const ComposerLinkPreview({
    super.key,
    required this.url,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preview = ref.watch(pagePreviewProvider(url));
    final link = preview.value;
    if (!preview.isLoading && link == null) return const SizedBox.shrink();
    final subColor = context.subtext;
    final image = link?.image;
    return Container(
      key: const ValueKey('composer-link-preview'),
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 6),
      decoration: BoxDecoration(
        color: context.isDark
            ? Colors.white.withValues(alpha: 0.07)
            : Colors.black.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          SizedBox.square(
            dimension: 64,
            child: image != null
                ? Image.memory(image, fit: BoxFit.cover, gaplessPlayback: true)
                : link == null
                ? const Center(
                    child: SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : Icon(Icons.link_rounded, color: subColor),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  link?.title ?? 'Loading preview…',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13.5,
                  ),
                ),
                if (link?.description case final description?)
                  Text(
                    description,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: subColor, fontSize: 12),
                  ),
                Text(
                  linkHost(url),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: subColor, fontSize: 11.5),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Remove preview',
            icon: const Icon(Icons.close_rounded, size: 20),
            onPressed: onClose,
          ),
        ],
      ),
    );
  }
}
