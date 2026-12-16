import 'text_format.dart';

/// A web link found in some text: where it is, and where it goes.
typedef FoundLink = ({int start, int end, Uri uri});

/// Left off the end of a link: the sentence's punctuation and quotes.
const _trailing = '.,;:!?\'"';

/// The web links in [text], as WhatsApp spots them: those starting with
/// `http://`, `https://` or `www.`.
///
/// Formatting around one isn't part of it, as in `(see *https://x.com*).`,
/// but a `_` of its own is, as in `https://x.com/_a_`. In [shown] text the
/// formatting is gone already, so what's left is the link's own.
List<FoundLink> findLinks(String text, {bool shown = false}) {
  final links = <FoundLink>[];
  late final formatting = {
    if (!shown)
      for (final run in parseFormatting(text))
        if (run.marker)
          for (var at = run.start; at < run.end; at++) at,
  };
  for (final match in webAddress.allMatches(text)) {
    var end = match.end;
    while (end > match.start) {
      final last = text[end - 1];
      final unbalanced =
          (last == ')' && !_balanced(text, match.start, end, '(', ')')) ||
          (last == ']' && !_balanced(text, match.start, end, '[', ']'));
      if (!_trailing.contains(last) &&
          !unbalanced &&
          !formatting.contains(end - 1)) {
        break;
      }
      end--;
    }
    final found = text.substring(match.start, end);
    final uri = Uri.tryParse(
      found.toLowerCase().startsWith('www.') ? 'https://$found' : found,
    );
    if (uri == null || !uri.host.contains('.') || uri.host.endsWith('.')) {
      continue;
    }
    links.add((start: match.start, end: end, uri: uri));
  }
  return links;
}

/// Whether [text] from [start] to [end] closes as many [open]s as it
/// opens, e.g. a Wikipedia link's `(film)`.
bool _balanced(String text, int start, int end, String open, String close) {
  final part = text.substring(start, end);
  return open.allMatches(part).length >= close.allMatches(part).length;
}
