/// A web link found in some text: where it is, and where it goes.
typedef FoundLink = ({int start, int end, Uri uri});

final _link = RegExp(r'(?:https?://|www\.)[^\s<>"]+', caseSensitive: false);

/// Left off the end of a link: the sentence's punctuation, quotes and
/// WhatsApp's formatting markers, as in `(see *https://x.com*).`
const _trailing = '.,;:!?\'"*_~';

/// The web links in [text], as WhatsApp spots them: those starting with
/// `http://`, `https://` or `www.`.
List<FoundLink> findLinks(String text) {
  final links = <FoundLink>[];
  for (final match in _link.allMatches(text)) {
    var end = match.end;
    while (end > match.start) {
      final last = text[end - 1];
      final unbalanced =
          (last == ')' && !_balanced(text, match.start, end, '(', ')')) ||
          (last == ']' && !_balanced(text, match.start, end, '[', ']'));
      if (!_trailing.contains(last) && !unbalanced) break;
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
