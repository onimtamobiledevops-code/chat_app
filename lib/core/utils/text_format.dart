/// WhatsApp's text formatting (MOBILE_INTEGRATION §8): `*bold*`,
/// `_italic_`, `~strikethrough~`, `` `code` `` and a ```` ```block``` ````
/// of it, and any of the first three inside another, e.g.
/// `*_bold italic_*`.
///
/// A marker only counts at the edge of a word: it opens after anything but
/// a letter or digit, before something that isn't a space, and closes after
/// something that isn't a space, before anything but a letter or digit, on
/// the same line. So `2*3*4` and `snake_case` stay as they are. A block
/// may go over several lines, wherever it starts. Nothing is formatted
/// inside code or a web address.
///
/// ChatWBee Web reads text the same way, so a message looks the same on
/// both: change them together.
library;

/// A web address, to the end of what could belong to it: the sentence's
/// punctuation too.
final webAddress = RegExp(
  r'(?:https?://|www\.)[^\s<>"]+',
  caseSensitive: false,
);

/// A piece of [parseFormatting]'s text and how it looks.
class FormatRun {
  /// Where it is in the text.
  final int start;
  final int end;

  final bool bold;
  final bool italic;
  final bool strike;

  /// In monospace: some code in a line, or a [block] of it.
  final bool code;
  final bool block;

  /// One of the `*`, `_`, `~`, `` ` `` or ```` ``` ```` around formatted
  /// text: hidden in a bubble, faded in the composer.
  final bool marker;

  const FormatRun(
    this.start,
    this.end, {
    this.bold = false,
    this.italic = false,
    this.strike = false,
    this.code = false,
    this.block = false,
    this.marker = false,
  });

  bool get isFormatted => bold || italic || strike || code || block;

  @override
  String toString() =>
      '$start-$end${bold ? ' bold' : ''}${italic ? ' italic' : ''}'
      '${strike ? ' strike' : ''}${code ? ' code' : ''}'
      '${block ? ' block' : ''}${marker ? ' marker' : ''}';
}

const _markers = {'*', '_', '~', '`'};
const _fence = '```';

final _wordChar = RegExp(r'[\p{L}\p{N}\p{M}]', unicode: true);
final _space = RegExp(r'\s');

bool _isWord(String char) => _wordChar.hasMatch(char);
bool _isSpace(String char) => _space.hasMatch(char);

/// [text] cut into runs, in order and covering all of it.
List<FormatRun> parseFormatting(String text) {
  final runs = <FormatRun>[];
  _Parser(text).parse(0, text.length, const FormatRun(0, 0), runs);
  return runs;
}

/// Whether [text] has any formatting in it.
bool hasFormatting(String text) =>
    parseFormatting(text).any((run) => run.marker);

/// [text] as it reads once formatted: without its markers. For where no
/// styles show, e.g. reply quotes and notifications.
String plainText(String text) {
  final runs = parseFormatting(text);
  if (!runs.any((run) => run.marker)) return text;
  return [
    for (final run in runs)
      if (!run.marker) text.substring(run.start, run.end),
  ].join();
}

class _Parser {
  _Parser(this.text) {
    for (final match in webAddress.allMatches(text)) {
      // A marker at its very end may close one from before it, as in
      // `_https://x.com_`.
      var end = match.end;
      while (_addressTail.contains(text[end - 1])) {
        end--;
      }
      _addressStarts.add(match.start);
      _addressEnds.add(end);
    }
    for (var i = 0; i < text.length; i++) {
      final char = text[i];
      if (char == '\n') _lineEnds.add(i);
      if (_markers.contains(char) && _closes(i)) {
        (_closings[char] ??= []).add(i);
      }
    }
  }

  static const _addressTail = '*_~`.,;:!?)]}';

  final String text;

  // Found once, in order, as looking through the rest of a long message
  // again for each marker in it would take minutes.
  final _addressStarts = <int>[];
  final _addressEnds = <int>[];
  final _lineEnds = <int>[];

  /// Where each marker could close.
  final _closings = <String, List<int>>{};

  /// The first of [places], which are in order, after [at], or -1.
  static int _after(List<int> places, int at) {
    final i = _indexAfter(places, at);
    return i < places.length ? places[i] : -1;
  }

  static int _indexAfter(List<int> places, int at) {
    var low = 0, high = places.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      places[middle] > at ? high = middle : low = middle + 1;
    }
    return low;
  }

  /// Where the web address around [at] ends, or `null`.
  int? _addressEnd(int at) {
    final i = _indexAfter(_addressEnds, at);
    return i < _addressEnds.length && _addressStarts[i] <= at
        ? _addressEnds[i]
        : null;
  }

  void parse(int from, int to, FormatRun style, List<FormatRun> out) {
    var plainFrom = from;
    var i = from;

    /// Adds what's from [i] to [end]: a marker [marker] long on each side,
    /// and between them what [add] adds.
    void formatted(int marker, int end, FormatRun look, void Function() add) {
      if (plainFrom < i) out.add(_run(plainFrom, i, style));
      out.add(_run(i, i + marker, look, marker: true));
      add();
      out.add(_run(end - marker, end, look, marker: true));
      plainFrom = i = end;
    }

    while (i < to) {
      final char = text[i];
      if (!_markers.contains(char)) {
        i++;
        continue;
      }
      if (_addressEnd(i) case final end?) {
        i = end;
        continue;
      }
      if (text.startsWith(_fence, i)) {
        final inside = i + _fence.length;
        final close = inside < text.length ? text.indexOf(_fence, inside) : -1;
        if (close > inside && close + _fence.length <= to) {
          final look = _with(style, block: true);
          formatted(
            _fence.length,
            close + _fence.length,
            look,
            () => out.add(_run(inside, close, look)),
          );
        } else {
          i = inside;
        }
        continue;
      }
      final close = _opens(i) ? _closing(i, to) : -1;
      if (close == -1) {
        i++;
        continue;
      }
      final inside = i + 1;
      final look = _with(
        style,
        bold: char == '*',
        italic: char == '_',
        strike: char == '~',
        code: char == '`',
      );
      formatted(
        1,
        close + 1,
        look,
        () => look.code
            ? out.add(_run(inside, close, look))
            : parse(inside, close, look, out),
      );
    }
    if (plainFrom < to) out.add(_run(plainFrom, to, style));
  }

  /// A marker at [i] can open: at the start of a word, before text.
  bool _opens(int i) =>
      (i == 0 || !_isWord(text[i - 1])) &&
      i + 1 < text.length &&
      !_isSpace(text[i + 1]);

  /// A marker at [i] can close: at the end of a word, after text.
  bool _closes(int i) =>
      i > 0 &&
      !_isSpace(text[i - 1]) &&
      (i + 1 == text.length || !_isWord(text[i + 1])) &&
      _addressEnd(i) == null;

  /// Where the marker opened at [open] closes, before [to] and on the same
  /// line, or -1.
  int _closing(int open, int to) {
    final close = _after(_closings[text[open]] ?? const [], open + 1);
    if (close == -1 || close >= to) return -1;
    final lineEnd = _after(_lineEnds, open);
    return lineEnd == -1 || close < lineEnd ? close : -1;
  }
}

/// [style] and these.
FormatRun _with(
  FormatRun style, {
  bool bold = false,
  bool italic = false,
  bool strike = false,
  bool code = false,
  bool block = false,
}) => FormatRun(
  0,
  0,
  bold: style.bold || bold,
  italic: style.italic || italic,
  strike: style.strike || strike,
  code: code,
  block: block,
);

FormatRun _run(int start, int end, FormatRun style, {bool marker = false}) =>
    FormatRun(
      start,
      end,
      bold: style.bold,
      italic: style.italic,
      strike: style.strike,
      code: style.code,
      block: style.block,
      marker: marker,
    );
