import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/links.dart';
import '../../core/utils/text_format.dart';
import '../conversation/widgets/formatted_text.dart';
import 'link_previews.dart';

/// [text] formatted as WhatsApp shows it, with its links underlined and
/// opened by [onOpen] when tapped. A link is left as written: a `_` in it
/// isn't formatting.
class LinkText extends StatefulWidget {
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
  State<LinkText> createState() => _LinkTextState();
}

class _LinkTextState extends State<LinkText> {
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
    final text = widget.text;
    final links = findLinks(text);
    if (links.isEmpty) {
      return formattedText(
        text,
        style: widget.style,
        textAlign: widget.textAlign,
      );
    }
    bool inLink(int at) => links.any((l) => at >= l.start && at < l.end);

    // The text as shown, and where each written character went in it.
    final shown = StringBuffer();
    final styles = <StyledRange>[];
    final shownAt = List.filled(text.length + 1, 0);
    for (final run in parseFormatting(text)) {
      final linked = inLink(run.start);
      if (run.marker && !linked) {
        shownAt[run.start] = shown.length;
        continue;
      }
      final start = shown.length;
      for (var i = run.start; i < run.end; i++) {
        shownAt[i] = start + i - run.start;
      }
      shown.write(text.substring(run.start, run.end));
      if (run.isFormatted && !run.marker && !linked) {
        styles.add((
          start: start,
          end: shown.length,
          style: TextStyle(
            fontWeight: run.bold ? FontWeight.w700 : null,
            fontStyle: run.italic ? FontStyle.italic : null,
            decoration: run.strike ? TextDecoration.lineThrough : null,
          ),
        ));
      }
    }
    shownAt[text.length] = shown.length;

    _forgetTaps();
    var spans = styleSpans([TextSpan(text: shown.toString())], styles);
    for (final link in links) {
      final tap = TapGestureRecognizer()..onTap = () => widget.onOpen(link.uri);
      _taps.add(tap);
      spans = _linkSpans(spans, shownAt[link.start], shownAt[link.end], tap);
    }
    return Text.rich(
      TextSpan(children: spans),
      style: widget.style,
      textAlign: widget.textAlign,
    );
  }

  /// [spans] with the part from [start] to [end] underlined and tappable.
  static List<InlineSpan> _linkSpans(
    List<InlineSpan> spans,
    int start,
    int end,
    TapGestureRecognizer tap,
  ) {
    const underline = TextStyle(decoration: TextDecoration.underline);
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
      if (a > 0) {
        out.add(TextSpan(text: piece.substring(0, a), style: span.style));
      }
      out.add(
        TextSpan(
          text: piece.substring(a, b),
          style: span.style?.merge(underline) ?? underline,
          recognizer: tap,
        ),
      );
      if (b < piece.length) {
        out.add(TextSpan(text: piece.substring(b), style: span.style));
      }
    }
    return out;
  }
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
                            : linkHost(url),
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
