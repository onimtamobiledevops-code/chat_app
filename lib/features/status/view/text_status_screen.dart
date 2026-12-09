import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/utils/links.dart';
import '../../../data/repositories/status_repository.dart';
import '../../conversation/widgets/formatted_text.dart';
import '../../links/link_widgets.dart';
import 'status_screen.dart';

/// A text status to post, on its background colour (0xAARRGGBB), in the
/// font the user chose.
typedef TextStatus = ({String text, int background, StatusFont font});

/// The backgrounds a text status can have, the first by default.
const statusBackgrounds = [
  0xFF1F8A70,
  0xFF128C7E,
  0xFF5B6EE1,
  0xFF1E88E5,
  0xFF8E44AD,
  0xFFB03A6E,
  0xFFC0392B,
  0xFFE67E22,
  0xFFC49A00,
  0xFF5D4037,
  0xFF2C3E50,
  0xFF7F8C8D,
];

/// The fonts a text status can be written in, as on WhatsApp. They're the
/// phone's own: Android's font names, else the iPhone fonts after them.
enum StatusFont {
  normal('normal', 'Normal', null, []),
  serif('serif', 'Serif', 'serif', ['Georgia', 'Times New Roman']),
  script('script', 'Script', 'cursive', ['Snell Roundhand', 'Noteworthy']),
  typewriter('typewriter', 'Typewriter', 'serif-monospace', [
    'Courier New',
    'Courier',
    'monospace',
  ]),
  bold('bold', 'Bold', 'sans-serif-condensed', [
    'Avenir Next Condensed',
    'Helvetica Neue',
  ], weight: FontWeight.w800);

  const StatusFont(
    this.id,
    this.label,
    this.family,
    this.fallback, {
    this.weight = FontWeight.w500,
  });

  /// As the server keeps it.
  final String id;
  final String label;
  final String? family;
  final List<String> fallback;
  final FontWeight weight;

  /// The one with [id]; [normal] for none, or one this app doesn't know.
  static StatusFont parse(Object? id) =>
      values.firstWhere((font) => font.id == id, orElse: () => normal);

  /// [base] in this font.
  TextStyle style(TextStyle base) => base.copyWith(
    fontFamily: family,
    fontFamilyFallback: fallback.isEmpty ? null : fallback,
    fontWeight: weight,
  );
}

/// The text's size: smaller the more there is, as on WhatsApp.
double statusTextSize(String text) => text.length > 300
    ? 20
    : text.length > 120
    ? 24
    : 30;

/// Writes a text status, in a font and on a colour the user picks. Pops
/// with it, or `null` if the user goes back.
class TextStatusScreen extends StatefulWidget {
  const TextStatusScreen({super.key});

  @override
  State<TextStatusScreen> createState() => _TextStatusScreenState();
}

class _TextStatusScreenState extends State<TextStatusScreen> {
  final _text = FormattingTextController();
  var _background = 0;

  var _font = StatusFont.normal;

  /// The first link, previewed as the others will see it once typing
  /// stops for a moment.
  Uri? _link;
  Timer? _linkDelay;
  static const _linkAfter = Duration(milliseconds: 700);

  @override
  void initState() {
    super.initState();
    _text.addListener(() {
      final link = findLinks(_text.text).firstOrNull?.uri;
      _linkDelay?.cancel();
      if (link == null) {
        _link = null;
      } else if (link != _link) {
        _linkDelay = Timer(_linkAfter, () {
          if (mounted) setState(() => _link = link);
        });
      }
      setState(() {});
    });
  }

  @override
  void dispose() {
    _linkDelay?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _send() {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    Navigator.of(context).pop<TextStatus>((
      text: text,
      background: statusBackgrounds[_background],
      font: _font,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final background = Color(statusBackgrounds[_background]);
    final hasText = _text.text.trim().isNotEmpty;
    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        leading: IconButton(
          tooltip: 'Close',
          icon: const Icon(Icons.close_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: TextField(
                    controller: _text,
                    autofocus: true,
                    textAlign: TextAlign.center,
                    minLines: 1,
                    maxLines: null,
                    keyboardType: TextInputType.multiline,
                    textCapitalization: TextCapitalization.sentences,
                    inputFormatters: [
                      LengthLimitingTextInputFormatter(
                        StatusRepository.maxText,
                      ),
                    ],
                    cursorColor: Colors.white,
                    style: _font.style(
                      TextStyle(
                        color: Colors.white,
                        fontSize: statusTextSize(_text.text),
                        height: 1.3,
                      ),
                    ),
                    decoration: const InputDecoration(
                      hintText: 'Type a status',
                      hintStyle: TextStyle(color: Colors.white60),
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                    ),
                  ),
                ),
              ),
            ),
            if (_link case final link?)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: LinkPreviewCard(url: link),
              ),
            _fonts(),
            _palette(),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 16, 12),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      statusNotice,
                      style: TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ),
                  const SizedBox(width: 12),
                  FloatingActionButton(
                    heroTag: null,
                    tooltip: 'Send',
                    onPressed: hasText ? _send : null,
                    backgroundColor: hasText ? Colors.white : Colors.white38,
                    foregroundColor: background,
                    child: const Icon(Icons.send_rounded),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// An "Aa" in each font; the one chosen is filled in.
  Widget _fonts() {
    return SizedBox(
      height: 48,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        itemCount: StatusFont.values.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final font = StatusFont.values[i];
          final selected = font == _font;
          return Semantics(
            button: true,
            selected: selected,
            label: '${font.label} font',
            child: GestureDetector(
              key: ValueKey('status-font-${font.id}'),
              onTap: () => setState(() => _font = font),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected ? Colors.white : Colors.transparent,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: Colors.white70, width: 1.5),
                ),
                child: ExcludeSemantics(
                  child: Text(
                    'Aa',
                    style: font.style(
                      TextStyle(
                        color: selected
                            ? Color(statusBackgrounds[_background])
                            : Colors.white,
                        fontSize: 18,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// The background colours; the one chosen is ringed and ticked.
  Widget _palette() {
    return SizedBox(
      height: 52,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        itemCount: statusBackgrounds.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (_, i) {
          final selected = i == _background;
          return Semantics(
            button: true,
            selected: selected,
            label: 'Background colour ${i + 1}',
            child: GestureDetector(
              key: ValueKey('status-colour-$i'),
              onTap: () => setState(() => _background = i),
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: Color(statusBackgrounds[i]),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected ? Colors.white : Colors.white38,
                    width: selected ? 3 : 1.5,
                  ),
                ),
                child: selected
                    ? const Icon(
                        Icons.check_rounded,
                        color: Colors.white,
                        size: 18,
                      )
                    : null,
              ),
            ),
          );
        },
      ),
    );
  }
}
