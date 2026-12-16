import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/links.dart';
import '../conversation/widgets/formatted_text.dart';
import 'link_previews.dart';

/// [text] formatted as WhatsApp shows it, with its links underlined and
/// opened by [onOpen] when tapped. A link is left as written: a `_` in it
/// isn't formatting.
class LinkText extends StatelessWidget {
  final String text;
  final TextStyle? style;
  final TextAlign? textAlign;
  final ValueChanged<Uri> onOpen;

  const LinkText(
    this.text, {
    super.key,
    this.style,
    this.textAlign,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final (:shown, :styles) = formatForBubble(text);
    return TappableLinks(
      text: shown,
      spans: styleSpans([TextSpan(text: shown)], styles),
      style: style,
      textAlign: textAlign,
      onOpen: onOpen,
    );
  }
}

/// [spans], which together read [text] (formatted already, so without
/// markers), with the web links in it underlined (in [linkStyle], if given)
/// and opened by [onOpen] when tapped, as on WhatsApp.
class TappableLinks extends StatefulWidget {
  final String text;
  final List<InlineSpan> spans;
  final TextStyle? style;
  final TextStyle? linkStyle;
  final TextAlign? textAlign;
  final ValueChanged<Uri> onOpen;

  const TappableLinks({
    super.key,
    required this.text,
    required this.spans,
    this.style,
    this.linkStyle,
    this.textAlign,
    required this.onOpen,
  });

  @override
  State<TappableLinks> createState() => _TappableLinksState();
}

class _TappableLinksState extends State<TappableLinks> {
  final _taps = <TapGestureRecognizer>[];

  @override
  void dispose() {
    _forgetTaps();
    super.dispose();
  }

  void _forgetTaps() {
    for (final tap in _taps) {
      tap.dispose();
    }
    _taps.clear();
  }

  @override
  Widget build(BuildContext context) {
    _forgetTaps();
    var spans = widget.spans;
    for (final link in findLinks(widget.text, shown: true)) {
      final tap = TapGestureRecognizer()..onTap = () => widget.onOpen(link.uri);
      _taps.add(tap);
      spans = linkSpans(spans, link.start, link.end, tap, widget.linkStyle);
    }
    return Text.rich(
      TextSpan(children: spans),
      style: widget.style,
      textAlign: widget.textAlign,
    );
  }
}

/// [spans] with the part from [start] to [end] underlined, in [style] if
/// given, and tapped with [tap].
List<InlineSpan> linkSpans(
  List<InlineSpan> spans,
  int start,
  int end,
  GestureRecognizer tap, [
  TextStyle? style,
]) {
  final link = const TextStyle(
    decoration: TextDecoration.underline,
  ).merge(style);
  final out = <InlineSpan>[];
  var offset = 0;
  for (final span in spans) {
    final piece = span is TextSpan ? span.text : null;
    if (piece == null || piece.isEmpty) {
      out.add(span);
      continue;
    }
    final from = offset;
    final to = offset + piece.length;
    offset = to;
    if (end <= from || start >= to) {
      out.add(span);
      continue;
    }
    final a = (start < from ? from : start) - from;
    final b = (end > to ? to : end) - from;
    final own = span as TextSpan;
    if (a > 0) {
      out.add(
        TextSpan(
          text: piece.substring(0, a),
          style: own.style,
          recognizer: own.recognizer,
        ),
      );
    }
    out.add(
      TextSpan(
        text: piece.substring(a, b),
        style: own.style?.merge(link) ?? link,
        recognizer: tap,
      ),
    );
    if (b < piece.length) {
      out.add(
        TextSpan(
          text: piece.substring(b),
          style: own.style,
          recognizer: own.recognizer,
        ),
      );
    }
  }
  return out;
}

/// A small card for a link, as WhatsApp shows one under a status or
/// message: the page's picture, title and description, and its site.
/// Just the site until those come, or if there are none. For a dark or
/// coloured background.
class LinkPreviewCard extends ConsumerWidget {
  final Uri url;

  /// Opens the link; none in a composer.
  final VoidCallback? onTap;

  const LinkPreviewCard({super.key, required this.url, this.onTap});

  static const _imageSize = 72.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preview = ref.watch(linkPreviewProvider(url)).value;
    final image = preview?.image;
    final title = preview?.title;
    final description = preview?.description;

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 380),
      child: Material(
        color: Colors.black.withValues(alpha: 0.28),
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('link-preview'),
          onTap: onTap,
          child: Row(
            children: [
              if (image != null)
                Image.memory(
                  image,
                  width: _imageSize,
                  height: _imageSize,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => const SizedBox.square(
                    dimension: _imageSize,
                    child: Icon(Icons.link_rounded, color: Colors.white70),
                  ),
                )
              else
                const SizedBox.square(
                  dimension: _imageSize,
                  child: Icon(Icons.link_rounded, color: Colors.white70),
                ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title ?? linkHost(url),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                        ),
                      ),
                      if (description != null)
                        Text(
                          description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 12,
                          ),
                        ),
                      const SizedBox(height: 2),
                      Text(
                        title == null
                            ? url.toString().replaceFirst(
                                RegExp('^https?://'),
                                '',
                              )
                            : preview?.siteName ?? linkHost(url),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 11,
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
    );
  }
}
