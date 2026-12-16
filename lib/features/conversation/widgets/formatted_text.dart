import 'package:flutter/material.dart';

import '../../../core/utils/text_format.dart';

/// A style over part of some text: from [start] to [end].
typedef StyledRange = ({int start, int end, TextStyle style});

TextStyle? _styleOf(FormatRun run) => run.isFormatted
    ? TextStyle(
        fontWeight: run.bold ? FontWeight.w700 : null,
        fontStyle: run.italic ? FontStyle.italic : null,
        decoration: run.strike ? TextDecoration.lineThrough : null,
        fontFamily: run.code || run.block ? 'monospace' : null,
        // iPhones have no font of that name.
        fontFamilyFallback: run.code || run.block
            ? const ['Menlo', 'Courier New', 'Courier']
            : null,
        // Shows on both sides' bubbles.
        backgroundColor: run.code ? const Color(0x2E7F7F7F) : null,
      )
    : null;

/// [text] as a bubble shows it, as on WhatsApp: the markers gone, and
/// where bold, italic, strikethrough and monospace go in what's left.
({String shown, List<StyledRange> styles}) formatForBubble(String text) {
  final runs = parseFormatting(text);
  if (!runs.any((run) => run.marker)) return (shown: text, styles: const []);
  final shown = StringBuffer();
  final styles = <StyledRange>[];
  for (final run in runs) {
    if (run.marker) continue;
    final start = shown.length;
    shown.write(text.substring(run.start, run.end));
    final style = _styleOf(run);
    if (style != null) {
      styles.add((start: start, end: shown.length, style: style));
    }
  }
  return (shown: shown.toString(), styles: styles);
}

/// [spans] (flat [TextSpan]s that together read some text) with [styles]
/// (in order, not overlapping) merged into the parts they cover.
List<InlineSpan> styleSpans(List<InlineSpan> spans, List<StyledRange> styles) {
  if (styles.isEmpty) return spans;
  final out = <InlineSpan>[];
  var offset = 0;
  for (final span in spans) {
    final piece = span is TextSpan ? span.text : null;
    if (piece == null || piece.isEmpty) {
      out.add(span);
      continue;
    }
    final start = offset;
    final end = offset + piece.length;
    offset = end;
    var at = start;
    for (final range in styles) {
      if (range.end <= at || range.start >= end) continue;
      final from = range.start < at ? at : range.start;
      final to = range.end > end ? end : range.end;
      if (from > at) {
        out.add(
          TextSpan(
            text: piece.substring(at - start, from - start),
            style: span.style,
          ),
        );
      }
      out.add(
        TextSpan(
          text: piece.substring(from - start, to - start),
          style: span.style?.merge(range.style) ?? range.style,
        ),
      );
      at = to;
    }
    if (at < end) {
      out.add(TextSpan(text: piece.substring(at - start), style: span.style));
    }
  }
  return out;
}

/// [text] formatted as WhatsApp shows it, e.g. a photo's caption.
Widget formattedText(String text, {TextStyle? style, TextAlign? textAlign}) {
  final (:shown, :styles) = formatForBubble(text);
  if (styles.isEmpty) return Text(shown, style: style, textAlign: textAlign);
  return Text.rich(
    TextSpan(children: styleSpans([TextSpan(text: shown)], styles)),
    style: style,
    textAlign: textAlign,
  );
}

/// The composer's text, formatted as it's typed, as on WhatsApp: `*bold*`
/// shows bold, with its markers faded but there to edit.
class FormattingTextController extends TextEditingController {
  FormattingTextController({super.text});

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final runs = parseFormatting(text);
    if (!runs.any((run) => run.marker)) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final faded = TextStyle(
      color: (style?.color ?? DefaultTextStyle.of(context).style.color)
          ?.withValues(alpha: 0.45),
    );
    var spans = <InlineSpan>[TextSpan(text: text)];
    spans = styleSpans(spans, [
      for (final run in runs)
        if (run.marker)
          (start: run.start, end: run.end, style: faded)
        else if (_styleOf(run) case final runStyle?)
          (start: run.start, end: run.end, style: runStyle),
    ]);
    // The word being typed keeps its underline.
    final composing = value.composing;
    if (withComposing && value.isComposingRangeValid) {
      spans = styleSpans(spans, [
        (
          start: composing.start,
          end: composing.end,
          style: const TextStyle(decoration: TextDecoration.underline),
        ),
      ]);
    }
    return TextSpan(style: style, children: spans);
  }
}
