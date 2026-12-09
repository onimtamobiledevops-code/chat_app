import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/utils/links.dart';
import '../../../data/repositories/status_repository.dart';
import '../../conversation/widgets/formatted_text.dart';
import '../../links/link_widgets.dart';
import 'status_screen.dart';

/// A text status to post, on its background colour (0xAARRGGBB).
typedef TextStatus = ({String text, int background});

/// The backgrounds a text status can have, the first by default.
const statusBackgrounds = [
  0xFF1F8A70,
  0xFF5B6EE1,
  0xFFC0392B,
  0xFF8E44AD,
  0xFFE67E22,
  0xFF2C3E50,
  0xFFB03A6E,
  0xFF7F8C8D,
];

/// The text's size: smaller the more there is, as on WhatsApp.
double statusTextSize(String text) => text.length > 300
    ? 20
    : text.length > 120
    ? 24
    : 30;

/// Writes a text status on a colour, which the palette button changes.
/// Pops with it, or `null` if the user goes back.
class TextStatusScreen extends StatefulWidget {
  const TextStatusScreen({super.key});

  @override
  State<TextStatusScreen> createState() => _TextStatusScreenState();
}

class _TextStatusScreenState extends State<TextStatusScreen> {
  final _text = FormattingTextController();
  var _background = 0;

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
    Navigator.of(
      context,
    ).pop<TextStatus>((text: text, background: statusBackgrounds[_background]));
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
        actions: [
          IconButton(
            tooltip: 'Background colour',
            icon: const Icon(Icons.palette_outlined),
            onPressed: () => setState(
              () => _background = (_background + 1) % statusBackgrounds.length,
            ),
          ),
        ],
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
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: statusTextSize(_text.text),
                      fontWeight: FontWeight.w500,
                      height: 1.3,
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
}
