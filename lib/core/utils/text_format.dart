/// WhatsApp's text formatting: `*bold*`, `_italic_`, `~strikethrough~`, and
/// any of them inside another, e.g. `*_bold italic_*`.
///
/// As on WhatsApp, a marker only counts at the edge of a word: it opens
/// after a space, punctuation or the start, before something that isn't a
/// space, and closes after something that isn't a space, before a space,
/// punctuation or the end, on the same line. So `2*3*4` and `snake_case`
/// stay as they are.
library;

/// A piece of [parseFormatting]'s text and how it looks.
class FormatRun {
  /// Where it is in the text.
  final int start;
  final int end;

  final bool bold;
  final bool italic;
  final bool strike;

  /// One of the `*`, `_` or `~` around formatted text: hidden in a bubble,
  /// faded in the composer.
  final bool marker;

  const FormatRun(
    this.start,
    this.end, {
    this.bold = false,
    this.italic = false,
    this.strike = false,
    this.marker = false,
  });

  bool get isFormatted => bold || italic || strike;

  @override
  String toString() =>
      '$start-$end${bold ? ' bold' : ''}${italic ? ' italic' : ''}'
      '${strike ? ' strike' : ''}${marker ? ' marker' : ''}';
}

const _markers = {'*', '_', '~'};

final _wordChar = RegExp(r'[\p{L}\p{N}\p{M}]', unicode: true);
final _space = RegExp(r'\s');

bool _isWord(String char) => _wordChar.hasMatch(char);
bool _isSpace(String char) => _space.hasMatch(char);

/// [text] cut into runs, in order and covering all of it.
List<FormatRun> parseFormatting(String text) {
  final runs = <FormatRun>[];
  _parse(text, 0, text.length, const FormatRun(0, 0), runs);
  return runs;
}

/// Whether [text] has any formatting in it.
bool hasFormatting(String text) =>
    parseFormatting(text).any((run) => run.marker);

/// [text] as it reads once formatted: without its markers. For one-line
/// previews, e.g. the chat list and notifications.
String plainText(String text) {
  final runs = parseFormatting(text);
  if (!runs.any((run) => run.marker)) return text;
  return [
    for (final run in runs)
      if (!run.marker) text.substring(run.start, run.end),
  ].join();
}

void _parse(
  String text,
  int from,
  int to,
  FormatRun style,
  List<FormatRun> out,
) {
  var plainFrom = from;
  var i = from;
  while (i < to) {
    final char = text[i];
    final close = _markers.contains(char) && _opens(text, i, to)
        ? _closing(text, i, to)
        : -1;
    if (close == -1) {
      i++;
      continue;
    }
    if (plainFrom < i) out.add(_run(plainFrom, i, style));
    final inner = FormatRun(
      0,
      0,
      bold: style.bold || char == '*',
      italic: style.italic || char == '_',
      strike: style.strike || char == '~',
    );
    out.add(_run(i, i + 1, inner, marker: true));
    _parse(text, i + 1, close, inner, out);
    out.add(_run(close, close + 1, inner, marker: true));
    i = close + 1;
    plainFrom = i;
  }
  if (plainFrom < to) out.add(_run(plainFrom, to, style));
}

FormatRun _run(int start, int end, FormatRun style, {bool marker = false}) =>
    FormatRun(
      start,
      end,
      bold: style.bold,
      italic: style.italic,
      strike: style.strike,
      marker: marker,
    );

/// A marker at [i] can open: at the start of a word, before text.
bool _opens(String text, int i, int to) =>
    (i == 0 || !_isWord(text[i - 1])) &&
    i + 1 < to &&
    !_isSpace(text[i + 1]) &&
    text[i + 1] != text[i];

/// Where the marker opened at [open] closes, before [to], or -1.
int _closing(String text, int open, int to) {
  final marker = text[open];
  for (var j = open + 2; j < to; j++) {
    final char = text[j];
    if (char == '\n') return -1;
    if (char == marker &&
        !_isSpace(text[j - 1]) &&
        (j + 1 == text.length || !_isWord(text[j + 1]))) {
      return j;
    }
  }
  return -1;
}
