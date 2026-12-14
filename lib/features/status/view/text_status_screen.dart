import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/utils/links.dart';
import '../../../data/repositories/status_repository.dart';
import '../../conversation/widgets/formatted_text.dart';
import '../../links/link_widgets.dart';
import 'status_screen.dart';
import 'status_style.dart';

/// A text status to post: on a plain colour (0xAARRGGBB), or on a [look]
/// with that colour as its fallback, in the font the user chose.
typedef TextStatus = ({
  String text,
  int background,
  StatusLook? look,
  StatusFont font,
});

/// Writes a text status, in a font and on a colour or look the user picks.
/// Pops with it, or `null` if the user goes back.
class TextStatusScreen extends StatefulWidget {
  const TextStatusScreen({super.key});

  @override
  State<TextStatusScreen> createState() => _TextStatusScreenState();
}

class _TextStatusScreenState extends State<TextStatusScreen> {
  final _text = FormattingTextController();
  var _background = 0;

  /// Chosen over the plain colour, if any.
  StatusLook? _look;

  var _font = StatusFont.modern;

  /// The plain colour, or the look's fallback: for the buttons on it.
  int get _colour => _look?.fallback ?? statusBackgrounds[_background];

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
      background: _colour,
      look: _look,
      font: _font,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final background = Color(_colour);
    final hasText = _text.text.trim().isNotEmpty;
    return Scaffold(
      backgroundColor: background,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        leading: IconButton(
          tooltip: 'Close',
          icon: const Icon(Icons.close_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: StatusBackground(
        color: statusBackgrounds[_background],
        look: _look,
        child: SafeArea(child: _composer(background, hasText: hasText)),
      ),
    );
  }

  Widget _composer(Color background, {required bool hasText}) {
    return Padding(
      padding: const EdgeInsets.only(top: kToolbarHeight),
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
                    LengthLimitingTextInputFormatter(StatusRepository.maxText),
                  ],
                  cursorColor: Colors.white,
                  style: _font.style(
                    TextStyle(
                      color: Colors.white,
                      fontSize: statusTextSize(_text.text),
                      height: 1.3,
                      shadows: _look == null ? null : statusTextShadows,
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
                        color: selected ? Color(_colour) : Colors.white,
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

  /// The plain colours, then the looks; the one chosen is ringed and
  /// ticked.
  Widget _palette() {
    final colours = statusBackgrounds.length;
    return SizedBox(
      height: 52,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        itemCount: colours + StatusLook.values.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (_, i) {
          if (i < colours) {
            return _swatch(
              key: ValueKey('status-colour-$i'),
              label: 'Background colour ${i + 1}',
              selected: _look == null && i == _background,
              onTap: () => setState(() {
                _background = i;
                _look = null;
              }),
              child: StatusBackground(color: statusBackgrounds[i]),
            );
          }
          final look = StatusLook.values[i - colours];
          return _swatch(
            key: ValueKey('status-look-${look.id}'),
            label: '${look.label} background',
            selected: look == _look,
            onTap: () => setState(() => _look = look),
            child: StatusBackground(look: look),
          );
        },
      ),
    );
  }

  Widget _swatch({
    required Key key,
    required String label,
    required bool selected,
    required VoidCallback onTap,
    required Widget child,
  }) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: GestureDetector(
        key: key,
        onTap: onTap,
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: selected ? Colors.white : Colors.white38,
              width: selected ? 3 : 1.5,
            ),
          ),
          child: ClipOval(
            child: Stack(
              fit: StackFit.expand,
              children: [
                child,
                if (selected)
                  const Icon(
                    Icons.check_rounded,
                    color: Colors.white,
                    size: 18,
                    shadows: statusTextShadows,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
