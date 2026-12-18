import 'package:flutter/widgets.dart' show StringCharacters;

// The lint checks them without `unicode: true`, which `\p{…}` needs.
// ignore: valid_regexps
final _shownAsEmoji = RegExp(r'\p{Emoji_Presentation}', unicode: true);
// ignore: valid_regexps
final _emoji = RegExp(r'\p{Emoji}', unicode: true);

/// How many emoji [text] is, if it's only emoji (and spaces), as WhatsApp
/// shows those bigger; 0 if it has anything else. Each counts once, with
/// its skin tone or as a flag or a family. Not a bare "©" or digit: only
/// one shown as emoji (the "️" after it, as keyboards send them).
int emojiOnly(String text) {
  var count = 0;
  for (final character in text.characters) {
    if (character.trim().isEmpty) continue;
    final isEmoji =
        _shownAsEmoji.hasMatch(character) ||
        (character.contains('\u{FE0F}') && _emoji.hasMatch(character));
    if (!isEmoji) return 0;
    count++;
  }
  return count;
}

/// How much bigger than its text a message of [count] emoji alone is, as
/// on WhatsApp: one the biggest (and without its bubble), smaller with
/// more, and as usual past ten.
double emojiScale(int count) => switch (count) {
  1 => 2.5,
  2 => 1.7,
  3 => 1.5,
  >= 4 && <= 10 => 1.3,
  _ => 1,
};
