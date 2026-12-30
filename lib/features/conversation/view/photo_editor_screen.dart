import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;

/// A colour look for a photo, as WhatsApp's filters.
enum PhotoFilter {
  none('Original', null),
  pop('Pop', _pop),
  mono('B&W', _mono),
  cool('Cool', _cool),
  chrome('Chrome', _chrome),
  film('Film', _film),
  warm('Warm', _warm);

  const PhotoFilter(this.label, this.matrix);

  final String label;
  final List<double>? matrix;

  ColorFilter? get colorFilter => switch (matrix) {
    final matrix? => ColorFilter.matrix(matrix),
    null => null,
  };
}

// The colour matrices: rows for red, green, blue and alpha; the last of
// each row is added, from 0 to 255.
const _mono = <double>[
  0.2126, 0.7152, 0.0722, 0, 0, //
  0.2126, 0.7152, 0.0722, 0, 0,
  0.2126, 0.7152, 0.0722, 0, 0,
  0, 0, 0, 1, 0,
];

/// Half as colourful again.
const _pop = <double>[
  1.3937, -0.3576, -0.0361, 0, 0, //
  -0.1063, 1.1424, -0.0361, 0, 0,
  -0.1063, -0.3576, 1.4639, 0, 0,
  0, 0, 0, 1, 0,
];
const _cool = <double>[
  1, 0, 0, 0, -12, //
  0, 1, 0, 0, 4,
  0, 0, 1, 0, 28,
  0, 0, 0, 1, 0,
];

/// More contrast.
const _chrome = <double>[
  1.25, 0, 0, 0, -32, //
  0, 1.25, 0, 0, -32,
  0, 0, 1.25, 0, -32,
  0, 0, 0, 1, 0,
];

/// Faded and a little brown, as old film.
const _film = <double>[
  0.82, 0.16, 0.04, 0, 14, //
  0.10, 0.80, 0.06, 0, 12,
  0.08, 0.14, 0.64, 0, 16,
  0, 0, 0, 1, 0,
];
const _warm = <double>[
  1, 0, 0, 0, 28, //
  0, 1, 0, 0, 10,
  0, 0, 1, 0, -18,
  0, 0, 0, 1, 0,
];

/// A line drawn on a photo, in the photo's own pixels (as it came, before
/// it was turned or cropped), so it turns and crops with it.
@immutable
class PhotoStroke {
  final List<Offset> points;
  final Color color;
  final double width;

  const PhotoStroke({
    required this.points,
    required this.color,
    required this.width,
  });
}

/// Words or an emoji put on a photo: where its middle is and how big it is
/// in the photo's own pixels, and how far it's turned.
@immutable
class PhotoLabel {
  final String text;
  final bool emoji;
  final Color color;

  /// The words on a box of [color], as WhatsApp's second text style.
  final bool boxed;
  final Offset center;
  final double size;
  final double angle;

  /// Words wrap at this width.
  final double maxWidth;

  const PhotoLabel({
    required this.text,
    this.emoji = false,
    this.color = Colors.white,
    this.boxed = false,
    required this.center,
    required this.size,
    this.angle = 0,
    required this.maxWidth,
  });

  PhotoLabel copyWith({
    String? text,
    Color? color,
    bool? boxed,
    Offset? center,
    double? size,
    double? angle,
  }) => PhotoLabel(
    text: text ?? this.text,
    emoji: emoji,
    color: color ?? this.color,
    boxed: boxed ?? this.boxed,
    center: center ?? this.center,
    size: size ?? this.size,
    angle: angle ?? this.angle,
    maxWidth: maxWidth,
  );

  TextPainter _layout() {
    final ink = boxed ? _inkOn(color) : color;
    return TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: size,
          color: emoji ? null : ink,
          fontWeight: FontWeight.w700,
          height: 1.2,
          shadows: emoji || boxed
              ? null
              : [Shadow(blurRadius: size * 0.12, color: Colors.black54)],
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: emoji ? double.infinity : maxWidth);
  }

  /// Around the words, and their box, before it's turned.
  Rect _box(Size words) {
    final pad = boxed ? size * 0.3 : 0.0;
    return Rect.fromCenter(
      center: Offset.zero,
      width: words.width + 2 * pad,
      height: words.height + pad,
    );
  }

  /// Whether [point], in the photo's pixels, is on it, give or take [slop].
  bool covers(Offset point, double slop) {
    final painter = _layout();
    final box = _box(painter.size).inflate(slop);
    painter.dispose();
    return box.contains(_turn(point - center, -angle));
  }

  void _paint(Canvas canvas) {
    final painter = _layout();
    final words = painter.size;
    canvas
      ..save()
      ..translate(center.dx, center.dy)
      ..rotate(angle);
    if (boxed && !emoji) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(_box(words), Radius.circular(size * 0.3)),
        Paint()..color = color,
      );
    }
    painter.paint(canvas, Offset(-words.width / 2, -words.height / 2));
    canvas.restore();
    painter.dispose();
  }
}

/// Black or white, whichever reads better on [color].
Color _inkOn(Color color) =>
    color.computeLuminance() > 0.5 ? Colors.black : Colors.white;

Offset _turn(Offset v, double angle) {
  final c = math.cos(angle), s = math.sin(angle);
  return Offset(v.dx * c - v.dy * s, v.dx * s + v.dy * c);
}

const _whole = Rect.fromLTWH(0, 0, 1, 1);

/// How a photo was edited, kept so that it can be edited again from the
/// photo as it came: the lines and words stay where they can be moved.
@immutable
class PhotoEdits {
  /// Quarter turns to the left.
  final int turns;

  /// What's kept of the turned photo, from 0 to 1 each way.
  final Rect crop;
  final PhotoFilter filter;
  final List<PhotoStroke> strokes;
  final List<PhotoLabel> labels;

  const PhotoEdits({
    this.turns = 0,
    this.crop = _whole,
    this.filter = PhotoFilter.none,
    this.strokes = const [],
    this.labels = const [],
  });

  static const none = PhotoEdits();

  bool get isEmpty =>
      turns == 0 &&
      crop == _whole &&
      filter == PhotoFilter.none &&
      strokes.isEmpty &&
      labels.isEmpty;

  PhotoEdits copyWith({
    int? turns,
    Rect? crop,
    PhotoFilter? filter,
    List<PhotoStroke>? strokes,
    List<PhotoLabel>? labels,
  }) => PhotoEdits(
    turns: turns ?? this.turns,
    crop: crop ?? this.crop,
    filter: filter ?? this.filter,
    strokes: strokes ?? this.strokes,
    labels: labels ?? this.labels,
  );
}

/// Where a photo's pixels go once it's turned [turns] quarters to the left
/// and [crop]ped: into the crop's own pixels, (0, 0) at its top left.
class _Frame {
  _Frame(this.size, this.turns, this.crop);

  final Size size;
  final int turns;
  final Rect crop;

  Size get turned => turns.isOdd ? Size(size.height, size.width) : size;

  Rect get cropPixels {
    final t = turned;
    return Rect.fromLTRB(
      crop.left * t.width,
      crop.top * t.height,
      crop.right * t.width,
      crop.bottom * t.height,
    );
  }

  /// Draws in the photo's own pixels from here on.
  void apply(Canvas canvas) {
    final t = turned;
    canvas
      ..translate(-cropPixels.left, -cropPixels.top)
      ..translate(t.width / 2, t.height / 2)
      ..rotate(-turns * math.pi / 2)
      ..translate(-size.width / 2, -size.height / 2);
  }

  /// A point of the crop, back in the photo's own pixels.
  Offset toPhoto(Offset inCrop) {
    final t = turned;
    final v = inCrop + cropPixels.topLeft - Offset(t.width / 2, t.height / 2);
    return _turn(v, turns * math.pi / 2) +
        Offset(size.width / 2, size.height / 2);
  }

  /// A point of the photo as it came, in the crop.
  Offset fromPhoto(Offset onPhoto) {
    final t = turned;
    final v = onPhoto - Offset(size.width / 2, size.height / 2);
    return _turn(v, -turns * math.pi / 2) +
        Offset(t.width / 2, t.height / 2) -
        cropPixels.topLeft;
  }

  /// A move on the crop, as a move on the photo.
  Offset moveOnPhoto(Offset inCrop) => _turn(inCrop, turns * math.pi / 2);
}

/// Paints [image] as [edits] make it, the kept part filling [target]; with
/// [whole], all of the turned photo, for cropping it.
void paintEditedPhoto(
  Canvas canvas,
  ui.Image image,
  PhotoEdits edits,
  Rect target, {
  bool whole = false,
  PhotoStroke? drawing,
  FilterQuality quality = FilterQuality.medium,
}) {
  final frame = _Frame(
    Size(image.width.toDouble(), image.height.toDouble()),
    edits.turns,
    whole ? _whole : edits.crop,
  );
  final scale = target.width / frame.cropPixels.width;
  canvas
    ..save()
    ..clipRect(target)
    ..translate(target.left, target.top)
    ..scale(scale);
  frame.apply(canvas);
  canvas.drawImage(
    image,
    Offset.zero,
    Paint()
      ..filterQuality = quality
      ..colorFilter = edits.filter.colorFilter,
  );
  for (final stroke in [...edits.strokes, ?drawing]) {
    _paintStroke(canvas, stroke);
  }
  for (final label in edits.labels) {
    label._paint(canvas);
  }
  canvas.restore();
}

void _paintStroke(Canvas canvas, PhotoStroke stroke) {
  final points = stroke.points;
  if (points.isEmpty) return;
  final paint = Paint()
    ..color = stroke.color
    ..strokeWidth = stroke.width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..style = PaintingStyle.stroke;
  if (points.length == 1) {
    canvas.drawCircle(
      points.single,
      stroke.width / 2,
      paint..style = PaintingStyle.fill,
    );
    return;
  }
  final path = Path()..moveTo(points.first.dx, points.first.dy);
  for (final point in points.skip(1)) {
    path.lineTo(point.dx, point.dy);
  }
  canvas.drawPath(path, paint);
}

/// The photo as edited, as a JPEG at most [maxSide] pixels on a side.
typedef EditedPhoto = ({
  Uint8List bytes,
  int width,
  int height,
  PhotoEdits edits,
});

/// What the editor opens with: a tool, or none.
enum PhotoTool { none, crop, sticker, text, draw, filter }

/// WhatsApp's photo editor, for a photo about to be sent or put on a
/// status: crop and turn it, put emoji and words on it (moved with a
/// finger, sized and turned with two, dropped on the bin to take off),
/// draw on it, and give it a filter. "Done" gives the photo as a JPEG, with
/// the [PhotoEdits] to edit it again from the photo as it came; the close
/// button, `null`.
class PhotoEditorScreen extends StatefulWidget {
  /// The photo as it came.
  final Uint8List bytes;
  final PhotoEdits edits;
  final PhotoTool tool;

  const PhotoEditorScreen({
    super.key,
    required this.bytes,
    this.edits = PhotoEdits.none,
    this.tool = PhotoTool.none,
  });

  static const maxSide = 2560;

  static Future<EditedPhoto?> open(
    BuildContext context, {
    required Uint8List bytes,
    PhotoEdits edits = PhotoEdits.none,
    PhotoTool tool = PhotoTool.none,
  }) => Navigator.of(context).push<EditedPhoto>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => PhotoEditorScreen(bytes: bytes, edits: edits, tool: tool),
    ),
  );

  /// The colours to draw and write with.
  static const colors = [
    Colors.white,
    Colors.black,
    Color(0xFFE53935),
    Color(0xFFFB8C00),
    Color(0xFFFDD835),
    Color(0xFF43A047),
    Color(0xFF00ACC1),
    Color(0xFF1E88E5),
    Color(0xFF8E24AA),
    Color(0xFFEC407A),
  ];

  @override
  State<PhotoEditorScreen> createState() => _PhotoEditorScreenState();
}

/// Which crop sides a finger moves; all four move it whole.
typedef _Grab = ({bool left, bool top, bool right, bool bottom});

class _PhotoEditorScreenState extends State<PhotoEditorScreen> {
  ui.Image? _image;
  bool _failed = false;
  bool _saving = false;
  late PhotoEdits _edits = widget.edits;
  PhotoTool _mode = PhotoTool.none;
  Color _pen = PhotoEditorScreen.colors[2];

  /// The line being drawn.
  List<Offset>? _drawing;

  /// Where the last finger went down: a gesture only starts once it has
  /// moved a little, and it's from here that it moves.
  Offset? _downAt;
  int _fingers = 0;

  /// The label being moved, and where it and the fingers started.
  int? _moving;
  PhotoLabel? _movedFrom;
  Offset _startFocal = Offset.zero;
  bool _overBin = false;

  /// Where the photo is shown, as last laid out.
  Rect _photo = Rect.zero;
  Rect _area = Rect.zero;

  _Grab? _grab;
  Rect _cropFrom = _whole;
  Offset _cropStart = Offset.zero;

  static const _margin = 24.0;
  static const _binSize = 56.0;

  @override
  void initState() {
    super.initState();
    _decode();
  }

  Future<void> _decode() async {
    try {
      final codec = await ui.instantiateImageCodec(widget.bytes);
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      setState(() => _image = frame.image);
      switch (widget.tool) {
        case PhotoTool.text:
          WidgetsBinding.instance.addPostFrameCallback((_) => _addText());
        case PhotoTool.sticker:
          WidgetsBinding.instance.addPostFrameCallback((_) => _addSticker());
        case PhotoTool.crop || PhotoTool.draw || PhotoTool.filter:
          setState(() => _mode = widget.tool);
        case PhotoTool.none:
      }
    } on Object catch (e) {
      debugPrint('The photo to edit could not be opened: $e');
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  _Frame _frame({bool whole = false}) {
    final image = _image!;
    return _Frame(
      Size(image.width.toDouble(), image.height.toDouble()),
      _edits.turns,
      whole ? _whole : _edits.crop,
    );
  }

  /// Screen points for each of the photo's pixels, as shown.
  double get _scale => _photo.width / _frame().cropPixels.width;

  /// [screen], a point in the area, as a point of the photo as it came.
  Offset _onPhoto(Offset screen) =>
      _frame().toPhoto((screen - _photo.topLeft) / _scale);

  /// [onPhoto], a point of the photo as it came, on screen.
  Offset _onScreen(Offset onPhoto) =>
      _photo.topLeft + _frame().fromPhoto(onPhoto) * _scale;

  /// The rect [size] takes, as big as fits in [area], in its middle.
  static Rect _fit(Size size, Rect area) {
    final scale = math.min(area.width / size.width, area.height / size.height);
    return Rect.fromCenter(
      center: area.center,
      width: size.width * scale,
      height: size.height * scale,
    );
  }

  void _setMode(PhotoTool mode) =>
      setState(() => _mode = _mode == mode ? PhotoTool.none : mode);

  // ───────────────────────── Words and emoji ─────────────────────────

  Future<void> _addText([int? editing]) async {
    if (_image == null) return;
    final before = editing == null ? null : _edits.labels[editing];
    final words = await Navigator.of(context).push<_Words>(
      PageRouteBuilder(
        opaque: false,
        pageBuilder: (_, _, _) => _WordsEntry(
          text: before?.text ?? '',
          color: before?.color ?? Colors.white,
          boxed: before?.boxed ?? false,
        ),
      ),
    );
    if (!mounted || words == null) return;
    final labels = [..._edits.labels];
    if (editing != null) {
      if (words.text.trim().isEmpty) {
        labels.removeAt(editing);
      } else {
        labels[editing] = before!.copyWith(
          text: words.text,
          color: words.color,
          boxed: words.boxed,
        );
      }
    } else if (words.text.trim().isNotEmpty) {
      labels.add(
        _newLabel(
          words.text,
          color: words.color,
          boxed: words.boxed,
          points: 30,
        ),
      );
    }
    setState(() {
      _mode = PhotoTool.none;
      _edits = _edits.copyWith(labels: labels);
    });
  }

  Future<void> _addSticker() async {
    if (_image == null) return;
    final emoji = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      backgroundColor: const Color(0xFF1F1F1F),
      builder: (context) => const _StickerSheet(),
    );
    if (!mounted || emoji == null) return;
    setState(() {
      _mode = PhotoTool.none;
      _edits = _edits.copyWith(
        labels: [..._edits.labels, _newLabel(emoji, emoji: true, points: 84)],
      );
    });
  }

  /// In the middle of what's shown, [points] high on screen, upright.
  PhotoLabel _newLabel(
    String text, {
    bool emoji = false,
    Color color = Colors.white,
    bool boxed = false,
    required double points,
  }) => PhotoLabel(
    text: text,
    emoji: emoji,
    color: color,
    boxed: boxed,
    center: _onPhoto(_photo.center),
    size: points / _scale,
    angle: _edits.turns * math.pi / 2,
    maxWidth: _photo.width * 0.85 / _scale,
  );

  int? _labelAt(Offset screen) {
    final point = _onPhoto(screen);
    final slop = 12 / _scale;
    for (var i = _edits.labels.length - 1; i >= 0; i--) {
      if (_edits.labels[i].covers(point, slop)) return i;
    }
    return null;
  }

  Rect get _bin => Rect.fromCenter(
    center: Offset(_area.center.dx, _area.bottom - _binSize / 2 - 16),
    width: _binSize,
    height: _binSize,
  );

  // ───────────────────────────── Fingers ─────────────────────────────

  void _onTapUp(TapUpDetails details) {
    if (_mode == PhotoTool.draw) return;
    final at = _labelAt(details.localPosition);
    if (at != null && !_edits.labels[at].emoji) _addText(at);
  }

  void _onScaleStart(ScaleStartDetails details) {
    // A finger more or less on the label being moved: it goes on, sized
    // and turned with two.
    if (_moving case final moving?) {
      _movedFrom = _edits.labels[moving];
      _startFocal = details.localFocalPoint;
      return;
    }
    final focal = details.pointerCount == 1
        ? _downAt ?? details.localFocalPoint
        : details.localFocalPoint;
    if (_mode != PhotoTool.draw) {
      final at = _labelAt(focal);
      if (at == null) return;
      setState(() {
        _moving = at;
        _movedFrom = _edits.labels[at];
        _startFocal = focal;
      });
      return;
    }
    if (details.pointerCount == 1) {
      setState(() => _drawing = [_onPhoto(focal)]);
    }
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    final focal = details.localFocalPoint;
    final moving = _moving, from = _movedFrom;
    if (moving != null && from != null) {
      final moved = _frame().moveOnPhoto((focal - _startFocal) / _scale);
      final labels = [..._edits.labels];
      labels[moving] = from.copyWith(
        center: from.center + moved,
        size: (from.size * details.scale).clamp(
          8 / _scale,
          _photo.longestSide * 2 / _scale,
        ),
        angle: from.angle + details.rotation,
      );
      setState(() {
        _edits = _edits.copyWith(labels: labels);
        _overBin = _bin.inflate(12).contains(focal);
      });
      return;
    }
    final drawing = _drawing;
    if (drawing != null && details.pointerCount == 1) {
      setState(() => drawing.add(_onPhoto(focal)));
    }
  }

  void _onScaleEnd(ScaleEndDetails details) {
    final moving = _moving;
    if (moving != null) {
      // Not the last finger: see _onScaleStart.
      if (_fingers > 0) return;
      setState(() {
        if (_overBin) {
          _edits = _edits.copyWith(
            labels: [..._edits.labels]..removeAt(moving),
          );
        }
        _moving = null;
        _movedFrom = null;
        _overBin = false;
      });
      return;
    }
    final drawing = _drawing;
    if (drawing == null) return;
    setState(() {
      _edits = _edits.copyWith(strokes: [..._edits.strokes, _stroke(drawing)]);
      _drawing = null;
    });
  }

  PhotoStroke _stroke(List<Offset> points) =>
      PhotoStroke(points: [...points], color: _pen, width: 6 / _scale);

  void _undoStroke() {
    if (_edits.strokes.isEmpty) return;
    setState(
      () =>
          _edits = _edits.copyWith(strokes: [..._edits.strokes]..removeLast()),
    );
  }

  // ───────────────────────────── Crop ─────────────────────────────

  Rect _cropOnScreen(Rect whole) => Rect.fromLTRB(
    whole.left + _edits.crop.left * whole.width,
    whole.top + _edits.crop.top * whole.height,
    whole.left + _edits.crop.right * whole.width,
    whole.top + _edits.crop.bottom * whole.height,
  );

  void _onCropStart(DragStartDetails details) {
    final p = details.localPosition;
    final r = _cropOnScreen(_photo);
    const reach = 28.0;
    bool near(double a, double b) => (a - b).abs() <= reach;
    final alongY = p.dy >= r.top - reach && p.dy <= r.bottom + reach;
    final alongX = p.dx >= r.left - reach && p.dx <= r.right + reach;
    var left = alongY && near(p.dx, r.left);
    var right = alongY && near(p.dx, r.right);
    var top = alongX && near(p.dy, r.top);
    var bottom = alongX && near(p.dy, r.bottom);
    // A small crop: the nearer side.
    if (left && right) {
      (p.dx - r.left).abs() < (p.dx - r.right).abs()
          ? right = false
          : left = false;
    }
    if (top && bottom) {
      (p.dy - r.top).abs() < (p.dy - r.bottom).abs()
          ? bottom = false
          : top = false;
    }
    final any = left || right || top || bottom;
    _grab = any
        ? (left: left, top: top, right: right, bottom: bottom)
        : r.contains(p)
        ? (left: true, top: true, right: true, bottom: true)
        : null;
    _cropFrom = _edits.crop;
    _cropStart = p;
  }

  void _onCropUpdate(DragUpdateDetails details) {
    final grab = _grab;
    if (grab == null) return;
    final moved = details.localPosition - _cropStart;
    final dx = moved.dx / _photo.width, dy = moved.dy / _photo.height;
    final from = _cropFrom;
    final Rect crop;
    if (grab.left && grab.right && grab.top && grab.bottom) {
      final x = dx.clamp(-from.left, 1 - from.right);
      final y = dy.clamp(-from.top, 1 - from.bottom);
      crop = from.shift(Offset(x, y));
    } else {
      final minW = math.min(1.0, 60 / _photo.width);
      final minH = math.min(1.0, 60 / _photo.height);
      crop = Rect.fromLTRB(
        grab.left ? (from.left + dx).clamp(0, from.right - minW) : from.left,
        grab.top ? (from.top + dy).clamp(0, from.bottom - minH) : from.top,
        grab.right ? (from.right + dx).clamp(from.left + minW, 1) : from.right,
        grab.bottom
            ? (from.bottom + dy).clamp(from.top + minH, 1)
            : from.bottom,
      );
    }
    setState(() => _edits = _edits.copyWith(crop: crop));
  }

  /// A quarter turn to the left, as on WhatsApp: what's kept turns too.
  void _turnLeft() {
    final c = _edits.crop;
    setState(
      () => _edits = _edits.copyWith(
        turns: (_edits.turns + 1) % 4,
        crop: Rect.fromLTRB(c.top, 1 - c.right, c.bottom, 1 - c.left),
      ),
    );
  }

  void _resetCrop() =>
      setState(() => _edits = _edits.copyWith(turns: 0, crop: _whole));

  // ───────────────────────────── Done ─────────────────────────────

  Future<void> _done() async {
    final image = _image;
    if (image == null || _saving) return;
    if (_edits.isEmpty) {
      final (width, height) = (image.width, image.height);
      Navigator.of(context).pop<EditedPhoto>((
        bytes: widget.bytes,
        width: width,
        height: height,
        edits: _edits,
      ));
      return;
    }
    setState(() => _saving = true);
    try {
      final crop = _frame().cropPixels;
      final fit = math.min(
        1.0,
        PhotoEditorScreen.maxSide / math.max(crop.width, crop.height),
      );
      final width = math.max(1, (crop.width * fit).round());
      final height = math.max(1, (crop.height * fit).round());
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)..drawColor(Colors.white, BlendMode.src);
      paintEditedPhoto(
        canvas,
        image,
        _edits,
        Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
        quality: FilterQuality.high,
      );
      final picture = recorder.endRecording();
      final edited = await picture.toImage(width, height);
      picture.dispose();
      final pixels = await edited.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      edited.dispose();
      if (pixels == null) throw StateError('No pixels');
      // Away from the screen's thread.
      final jpeg = await compute(_encode, (pixels, width, height));
      if (!mounted) return;
      Navigator.of(context).pop<EditedPhoto>((
        bytes: jpeg,
        width: width,
        height: height,
        edits: _edits,
      ));
    } on Object catch (e) {
      debugPrint('Editing the photo failed: $e');
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("This photo couldn't be edited.")),
      );
    }
  }

  // ───────────────────────────── Layout ─────────────────────────────

  @override
  Widget build(BuildContext context) {
    final image = _image;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Column(
            children: [
              _tools(image != null && !_saving),
              Expanded(
                child: image != null
                    ? LayoutBuilder(
                        builder: (context, constraints) =>
                            _photoArea(image, constraints.biggest),
                      )
                    : _failed
                    ? const Center(
                        child: Text(
                          "This photo can't be opened.",
                          style: TextStyle(color: Colors.white),
                        ),
                      )
                    : const Center(child: CircularProgressIndicator()),
              ),
              if (image != null) _bottom(image),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tools(bool ready) {
    Widget tool(PhotoTool tool, IconData icon, String tip, VoidCallback on) {
      final active = _mode == tool;
      return IconButton(
        key: ValueKey('photo-tool-${tool.name}'),
        tooltip: tip,
        visualDensity: VisualDensity.compact,
        isSelected: active,
        style: IconButton.styleFrom(
          backgroundColor: active ? Colors.white : null,
          foregroundColor: active ? Colors.black : Colors.white,
        ),
        onPressed: ready ? on : null,
        icon: Icon(icon),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Cancel',
            color: Colors.white,
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded),
          ),
          const Spacer(),
          tool(
            PhotoTool.crop,
            Icons.crop_rotate_rounded,
            'Crop and rotate',
            () => _setMode(PhotoTool.crop),
          ),
          tool(
            PhotoTool.sticker,
            Icons.emoji_emotions_outlined,
            'Stickers',
            _addSticker,
          ),
          tool(PhotoTool.text, Icons.title_rounded, 'Text', _addText),
          tool(
            PhotoTool.draw,
            Icons.edit_outlined,
            'Draw',
            () => _setMode(PhotoTool.draw),
          ),
          tool(
            PhotoTool.filter,
            Icons.auto_awesome_outlined,
            'Filters',
            () => _setMode(PhotoTool.filter),
          ),
          const SizedBox(width: 4),
          IconButton.filled(
            key: const ValueKey('photo-done'),
            tooltip: 'Done',
            onPressed: ready ? _done : null,
            icon: _saving
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.check_rounded),
          ),
        ],
      ),
    );
  }

  Widget _photoArea(ui.Image image, Size size) {
    final area = Offset.zero & size;
    _area = area;
    final cropping = _mode == PhotoTool.crop;
    final whole = _frame(whole: true);
    _photo = cropping
        ? _fit(whole.turned, area.deflate(_margin))
        : _fit(_frame().cropPixels.size, area);
    final points = _drawing;
    final painter = CustomPaint(
      size: size,
      painter: _EditPainter(
        image: image,
        edits: _edits,
        photo: _photo,
        whole: cropping,
        drawing: points == null ? null : _stroke(points),
      ),
      foregroundPainter: cropping
          ? _CropPainter(_cropOnScreen(_photo), _photo)
          : null,
    );
    if (cropping) {
      final crop = _cropOnScreen(_photo);
      return GestureDetector(
        key: const ValueKey('photo-area'),
        behavior: HitTestBehavior.opaque,
        // From where the finger went down: a corner, say.
        dragStartBehavior: DragStartBehavior.down,
        onPanStart: _onCropStart,
        onPanUpdate: _onCropUpdate,
        onPanEnd: (_) => _grab = null,
        child: Stack(
          children: [
            painter,
            // Where the crop is, for tests and screen readers.
            Positioned.fromRect(
              rect: crop,
              child: IgnorePointer(
                child: Semantics(
                  key: const ValueKey('crop-frame'),
                  label: 'Crop',
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ],
        ),
      );
    }
    return Listener(
      onPointerDown: (event) {
        _fingers++;
        if (_fingers == 1) _downAt = event.localPosition;
      },
      onPointerUp: (_) => _fingers = math.max(0, _fingers - 1),
      onPointerCancel: (_) => _fingers = math.max(0, _fingers - 1),
      child: GestureDetector(
        key: const ValueKey('photo-area'),
        behavior: HitTestBehavior.opaque,
        onTapUp: _onTapUp,
        onScaleStart: _onScaleStart,
        onScaleUpdate: _onScaleUpdate,
        onScaleEnd: _onScaleEnd,
        child: Stack(
          children: [
            painter,
            // Labels, where their middles are, for tests and screen readers.
            for (final (i, label) in _edits.labels.indexed)
              if (_onScreen(label.center) case final at)
                Positioned(
                  left: at.dx - 1,
                  top: at.dy - 1,
                  width: 2,
                  height: 2,
                  child: IgnorePointer(
                    child: Semantics(
                      key: ValueKey('photo-label-$i'),
                      label: label.text,
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
            if (_moving != null)
              Positioned.fromRect(
                rect: _bin,
                child: IgnorePointer(
                  child: AnimatedScale(
                    scale: _overBin ? 1.25 : 1,
                    duration: const Duration(milliseconds: 120),
                    child: DecoratedBox(
                      key: const ValueKey('photo-bin'),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _overBin
                            ? const Color(0xFFE53935)
                            : Colors.black.withValues(alpha: 0.55),
                        border: Border.all(color: Colors.white70),
                      ),
                      child: const Icon(
                        Icons.delete_outline_rounded,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _bottom(ui.Image image) => switch (_mode) {
    PhotoTool.draw => _DrawBar(
      pen: _pen,
      canUndo: _edits.strokes.isNotEmpty,
      onPen: (color) => setState(() => _pen = color),
      onUndo: _undoStroke,
    ),
    PhotoTool.crop => Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          TextButton.icon(
            key: const ValueKey('photo-rotate'),
            onPressed: _turnLeft,
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            icon: const Icon(Icons.rotate_left_rounded),
            label: const Text('Rotate'),
          ),
          TextButton.icon(
            key: const ValueKey('photo-reset'),
            onPressed: _edits.turns == 0 && _edits.crop == _whole
                ? null
                : _resetCrop,
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              disabledForegroundColor: Colors.white38,
            ),
            icon: const Icon(Icons.restart_alt_rounded),
            label: const Text('Reset'),
          ),
        ],
      ),
    ),
    PhotoTool.filter => _FilterStrip(
      image: image,
      chosen: _edits.filter,
      onChosen: (filter) =>
          setState(() => _edits = _edits.copyWith(filter: filter)),
    ),
    _ => const SizedBox(height: 8),
  };
}

Uint8List _encode((ByteData, int, int) rgba) => img.encodeJpg(
  img.Image.fromBytes(
    width: rgba.$2,
    height: rgba.$3,
    bytes: rgba.$1.buffer,
    bytesOffset: rgba.$1.offsetInBytes,
    numChannels: 4,
    order: img.ChannelOrder.rgba,
  ),
  quality: 88,
);

class _EditPainter extends CustomPainter {
  final ui.Image image;
  final PhotoEdits edits;
  final Rect photo;
  final bool whole;
  final PhotoStroke? drawing;

  _EditPainter({
    required this.image,
    required this.edits,
    required this.photo,
    required this.whole,
    this.drawing,
  });

  @override
  void paint(Canvas canvas, Size size) => paintEditedPhoto(
    canvas,
    image,
    edits,
    photo,
    whole: whole,
    drawing: drawing,
  );

  @override
  bool shouldRepaint(_EditPainter old) =>
      old.image != image ||
      old.edits != edits ||
      old.photo != photo ||
      old.whole != whole ||
      old.drawing != drawing;
}

/// Darkens what's cropped off, and frames what's kept, with its thirds and
/// corners.
class _CropPainter extends CustomPainter {
  final Rect crop;
  final Rect photo;

  _CropPainter(this.crop, this.photo);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(photo)
        ..addRect(crop),
      Paint()..color = Colors.black.withValues(alpha: 0.6),
    );
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..color = Colors.white54
      ..strokeWidth = 1;
    for (var i = 1; i < 3; i++) {
      final x = crop.left + crop.width * i / 3;
      final y = crop.top + crop.height * i / 3;
      canvas
        ..drawLine(Offset(x, crop.top), Offset(x, crop.bottom), line)
        ..drawLine(Offset(crop.left, y), Offset(crop.right, y), line);
    }
    canvas.drawRect(
      crop,
      line
        ..color = Colors.white
        ..strokeWidth = 1.5,
    );
    final corner = Paint()
      ..color = Colors.white
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.square
      ..style = PaintingStyle.stroke;
    const arm = 18.0;
    for (final (x, y, sx, sy) in [
      (crop.left, crop.top, 1.0, 1.0),
      (crop.right, crop.top, -1.0, 1.0),
      (crop.left, crop.bottom, 1.0, -1.0),
      (crop.right, crop.bottom, -1.0, -1.0),
    ]) {
      canvas
        ..drawLine(Offset(x, y), Offset(x + arm * sx, y), corner)
        ..drawLine(Offset(x, y), Offset(x, y + arm * sy), corner);
    }
  }

  @override
  bool shouldRepaint(_CropPainter old) =>
      old.crop != crop || old.photo != photo;
}

/// The pen's colours, and undo.
class _DrawBar extends StatelessWidget {
  final Color pen;
  final bool canUndo;
  final ValueChanged<Color> onPen;
  final VoidCallback onUndo;

  const _DrawBar({
    required this.pen,
    required this.canUndo,
    required this.onPen,
    required this.onUndo,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 4, 8, 8),
    child: Row(
      children: [
        IconButton(
          key: const ValueKey('photo-undo'),
          tooltip: 'Undo',
          color: Colors.white,
          disabledColor: Colors.white30,
          onPressed: canUndo ? onUndo : null,
          icon: const Icon(Icons.undo_rounded),
        ),
        Expanded(
          child: _Colours(chosen: pen, onChosen: onPen, keyPrefix: 'pen'),
        ),
      ],
    ),
  );
}

/// A row of colours to pick from.
class _Colours extends StatelessWidget {
  final Color chosen;
  final ValueChanged<Color> onChosen;
  final String keyPrefix;

  const _Colours({
    required this.chosen,
    required this.onChosen,
    required this.keyPrefix,
  });

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 40,
    child: ListView(
      scrollDirection: Axis.horizontal,
      children: [
        for (final (i, color) in PhotoEditorScreen.colors.indexed)
          GestureDetector(
            key: ValueKey('$keyPrefix-colour-$i'),
            onTap: () => onChosen(color),
            child: Container(
              width: 28,
              height: 28,
              margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(
                  color: color == chosen ? Colors.white : Colors.white38,
                  width: color == chosen ? 3 : 1,
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

/// The filters, each on a small copy of the photo.
class _FilterStrip extends StatelessWidget {
  final ui.Image image;
  final PhotoFilter chosen;
  final ValueChanged<PhotoFilter> onChosen;

  const _FilterStrip({
    required this.image,
    required this.chosen,
    required this.onChosen,
  });

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return SizedBox(
      height: 104,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        children: [
          for (final filter in PhotoFilter.values)
            GestureDetector(
              key: ValueKey('filter-${filter.name}'),
              onTap: () => onChosen(filter),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                child: Column(
                  children: [
                    Container(
                      width: 60,
                      height: 60,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: filter == chosen ? accent : Colors.transparent,
                          width: 2,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: switch (filter.colorFilter) {
                        final look? => ColorFiltered(
                          colorFilter: look,
                          child: RawImage(image: image, fit: BoxFit.cover),
                        ),
                        null => RawImage(image: image, fit: BoxFit.cover),
                      },
                    ),
                    const SizedBox(height: 4),
                    Text(
                      filter.label,
                      style: TextStyle(
                        color: filter == chosen ? Colors.white : Colors.white70,
                        fontSize: 12,
                        fontWeight: filter == chosen
                            ? FontWeight.w700
                            : FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Emoji to put on a photo.
const photoStickers = [
  '😀', '😂', '🥰', '😍', '😎', '🤩', '😘', '😜', //
  '🤔', '😴', '😭', '😡', '🥳', '🤗', '🙈', '😇',
  '🙏', '👍', '👏', '🙌', '💪', '✌️', '👌', '👀',
  '❤️', '🧡', '💛', '💚', '💙', '💜', '🖤', '💔',
  '💯', '🔥', '✨', '⭐', '🌟', '🎉', '🎂', '🎁',
  '🌹', '🌸', '🌈', '☀️', '🌙', '⚡', '❄️', '🌴',
  '☕', '🍕', '🍰', '🍻', '⚽', '🏏', '🎵', '📸',
  '✈️', '🏖️', '🚗', '🏠', '💼', '📍', '✅', '❌',
];

class _StickerSheet extends StatelessWidget {
  const _StickerSheet();

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SizedBox(
      height: 320,
      child: GridView.count(
        crossAxisCount: 8,
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        children: [
          for (final emoji in photoStickers)
            InkWell(
              key: ValueKey('sticker-$emoji'),
              borderRadius: BorderRadius.circular(8),
              onTap: () => Navigator.of(context).pop(emoji),
              child: Center(
                child: Text(emoji, style: const TextStyle(fontSize: 28)),
              ),
            ),
        ],
      ),
    ),
  );
}

/// Words typed for a photo, with their colour and style.
typedef _Words = ({String text, Color color, bool boxed});

/// Typing words for a photo, over it, as on WhatsApp.
class _WordsEntry extends StatefulWidget {
  final String text;
  final Color color;
  final bool boxed;

  const _WordsEntry({
    required this.text,
    required this.color,
    required this.boxed,
  });

  @override
  State<_WordsEntry> createState() => _WordsEntryState();
}

class _WordsEntryState extends State<_WordsEntry> {
  late final _controller = TextEditingController(text: widget.text);
  late Color _color = widget.color;
  late bool _boxed = widget.boxed;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _done() => Navigator.of(
    context,
  ).pop<_Words>((text: _controller.text, color: _color, boxed: _boxed));

  @override
  Widget build(BuildContext context) {
    final ink = _boxed ? _inkOn(_color) : _color;
    return Scaffold(
      backgroundColor: Colors.black.withValues(alpha: 0.65),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Cancel',
                    color: Colors.white,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                  const Spacer(),
                  IconButton(
                    key: const ValueKey('words-boxed'),
                    tooltip: _boxed ? 'Plain text' : 'Text on a box',
                    color: Colors.white,
                    isSelected: _boxed,
                    onPressed: () => setState(() => _boxed = !_boxed),
                    icon: const Icon(Icons.format_color_fill_rounded),
                  ),
                  TextButton(
                    key: const ValueKey('words-done'),
                    onPressed: _done,
                    style: TextButton.styleFrom(foregroundColor: Colors.white),
                    child: const Text('Done'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: _boxed ? _color : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      child: IntrinsicWidth(
                        child: TextField(
                          key: const ValueKey('words-field'),
                          controller: _controller,
                          autofocus: true,
                          maxLines: null,
                          textAlign: TextAlign.center,
                          textCapitalization: TextCapitalization.sentences,
                          cursorColor: ink,
                          style: TextStyle(
                            color: ink,
                            fontSize: 30,
                            fontWeight: FontWeight.w700,
                          ),
                          decoration: const InputDecoration(
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            filled: false,
                            hintText: 'Type here',
                            hintStyle: TextStyle(color: Colors.white38),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: _Colours(
                chosen: _color,
                onChosen: (color) => setState(() => _color = color),
                keyPrefix: 'words',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
