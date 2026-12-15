import 'package:flutter/material.dart';

import '../../../core/utils/text_format.dart';
import '../../../data/models/models.dart';

/// Where [query] is in [text], ignoring case.
Iterable<Match> searchMatches(String text, String query) {
  final wanted = query.trim();
  if (wanted.isEmpty || text.isEmpty) return const [];
  return RegExp(RegExp.escape(wanted), caseSensitive: false).allMatches(text);
}

/// A message the user can find: its text, or a file's name.
/// Messages that can't be shown (deleted, locked) and the server's own
/// lines never match.
bool messageMatches(Message message, String query) {
  if (!message.isReadable && !message.isFromTeam) return false;
  if (query.trim().isEmpty) return false;
  if (searchMatches(plainText(message.shownText), query).isNotEmpty) {
    return true;
  }
  final file = message.attachment;
  return file != null &&
      (file.kind == AttachmentKind.file || file.kind == AttachmentKind.audio) &&
      searchMatches(file.fileName ?? '', query).isNotEmpty;
}

/// The ids of [messages] (oldest first) that match [query], newest first.
List<String> searchMessages(List<Message> messages, String query) => [
  for (final message in messages.reversed)
    if (messageMatches(message, query)) message.id,
];

/// [spans] (flat [TextSpan]s that together read [text]) with every
/// [query] in it marked in [style], as WhatsApp marks search results.
List<InlineSpan> highlightSpans(
  List<InlineSpan> spans,
  String text,
  String query,
  TextStyle style,
) {
  final found = searchMatches(text, query).toList();
  if (found.isEmpty) return spans;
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
    for (final match in found) {
      if (match.end <= at || match.start >= end) continue;
      final from = match.start < at ? at : match.start;
      final to = match.end > end ? end : match.end;
      if (from > at) {
        out.add(TextSpan(text: text.substring(at, from), style: span.style));
      }
      out.add(
        TextSpan(
          text: text.substring(from, to),
          style: span.style?.merge(style) ?? style,
        ),
      );
      at = to;
    }
    if (at < end) {
      out.add(TextSpan(text: text.substring(at, end), style: span.style));
    }
  }
  return out;
}
