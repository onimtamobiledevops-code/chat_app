import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/models.dart';
import '../../links/link_previews.dart';
import '../../links/page_previews.dart';

/// How wide a message with a link preview is, as wide as a photo's.
const linkCardWidth = 260.0;

/// A link's preview at the top of a message, as on WhatsApp: the page's
/// picture (across the top if it's wide, else beside the title), its title,
/// two lines of its description and its site. Tapping it opens the link.
class MessageLinkCard extends StatelessWidget {
  final MessageLink link;
  final bool isMe;
  final VoidCallback? onTap;

  const MessageLinkCard({
    super.key,
    required this.link,
    required this.isMe,
    this.onTap,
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
            child: Text(
              linkHost(link.uri),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: subColor, fontSize: 11.5),
            ),
          ),
        ],
      ),
    );

    Widget picture(double? width, double? height) => Image.memory(
      image!,
      width: width,
      height: height,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => SizedBox(width: width, height: height),
    );

    final Widget body;
    if (image != null && link.isWide) {
      final (:width, :height) = link.imageSize!;
      final ratio = (width / height).clamp(1.3, 2.4);
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AspectRatio(aspectRatio: ratio, child: picture(null, null)),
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
