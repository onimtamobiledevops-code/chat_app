import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;

/// Where a new photo comes from: the camera, or the phone's photos.
enum PhotoSource { camera, gallery }

/// WhatsApp's sheet for a new profile photo: "Camera" or "Gallery".
Future<PhotoSource?> choosePhotoSource(
  BuildContext context, {
  String title = 'Profile photo',
}) => showModalBottomSheet<PhotoSource>(
  context: context,
  showDragHandle: true,
  builder: (context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 20),
          Row(
            children: [
              _SourceButton(
                key: const ValueKey('photo-camera'),
                icon: Icons.photo_camera_outlined,
                label: 'Camera',
                onTap: () => Navigator.of(context).pop(PhotoSource.camera),
              ),
              const SizedBox(width: 28),
              _SourceButton(
                key: const ValueKey('photo-gallery'),
                icon: Icons.photo_outlined,
                label: 'Gallery',
                onTap: () => Navigator.of(context).pop(PhotoSource.gallery),
              ),
            ],
          ),
        ],
      ),
    ),
  ),
);

class _SourceButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _SourceButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Column(
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: scheme.outlineVariant),
              ),
              child: Icon(icon, color: scheme.primary, size: 26),
            ),
            const SizedBox(height: 8),
            Text(label),
          ],
        ),
      ),
    );
  }
}

/// WhatsApp's crop for a profile photo: the photo under a round window,
/// moved with a finger, zoomed with two and turned a quarter at a time.
/// "Done" gives the square around the window as a JPEG of [size] pixels;
/// "Cancel" gives `null`.
class CropPhotoScreen extends StatefulWidget {
  final Uint8List bytes;
  final int size;

  const CropPhotoScreen({super.key, required this.bytes, this.size = 640});

  /// Opens it for [bytes]: the cropped JPEG, or `null` if cancelled.
  static Future<Uint8List?> open(BuildContext context, Uint8List bytes) =>
      Navigator.of(context).push<Uint8List>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => CropPhotoScreen(bytes: bytes),
        ),
      );

  @override
  State<CropPhotoScreen> createState() => _CropPhotoScreenState();
}

class _CropPhotoScreenState extends State<CropPhotoScreen> {
  /// Space between the window and the sides.
  static const _margin = 20.0;

  /// How much closer than filling the window it can zoom.
  static const _maxZoom = 6.0;

  ui.Image? _image;
  bool _failed = false;
  bool _cropping = false;

  /// Screen points for each pixel of the photo; 0 until it's laid out,
  /// when it fills the window.
  double _scale = 0;

  /// Where the photo's middle is, from the window's.
  Offset _offset = Offset.zero;

  /// Quarter turns clockwise.
  int _turns = 0;

  /// The space the photo is shown in, as last laid out.
  Size _area = Size.zero;

  double _startScale = 1;
  Offset _startOffset = Offset.zero;
  Offset _startFocal = Offset.zero;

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
    } on Object catch (e) {
      debugPrint('The photo to crop could not be opened: $e');
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  /// The photo's size as turned.
  Size get _turned {
    final image = _image!;
    final w = image.width.toDouble(), h = image.height.toDouble();
    return _turns.isOdd ? Size(h, w) : Size(w, h);
  }

  double get _window =>
      math.max(1, math.min(_area.width, _area.height) - 2 * _margin);

  /// Just filling the window.
  double get _fillScale => _window / math.min(_turned.width, _turned.height);

  /// [offset] kept so that the photo covers the window.
  Offset _within(Offset offset, double scale) {
    final turned = _turned;
    final x = math.max(0.0, (turned.width * scale - _window) / 2);
    final y = math.max(0.0, (turned.height * scale - _window) / 2);
    return Offset(offset.dx.clamp(-x, x), offset.dy.clamp(-y, y));
  }

  /// Laid out in [area]: the photo fills the window at least.
  void _layOut(Size area) {
    if (area == _area && _scale > 0) return;
    _area = area;
    _scale = math.max(_scale, _fillScale);
    _offset = _within(_offset, _scale);
  }

  void _onScaleStart(ScaleStartDetails details) {
    _startScale = _scale;
    _startOffset = _offset;
    _startFocal = details.localFocalPoint;
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    final fill = _fillScale;
    final scale = (_startScale * details.scale).clamp(fill, fill * _maxZoom);
    final middle = _area.center(Offset.zero);
    // The bit of the photo first under the fingers stays under them.
    final held = _startFocal - (middle + _startOffset);
    final offset =
        details.localFocalPoint - middle - held * (scale / _startScale);
    setState(() {
      _scale = scale;
      _offset = _within(offset, scale);
    });
  }

  /// A quarter turn to the left, as on WhatsApp, from the start again.
  void _turn() => setState(() {
    _turns = (_turns + 3) % 4;
    _scale = _fillScale;
    _offset = Offset.zero;
  });

  Future<void> _done() async {
    final image = _image;
    if (image == null || _cropping) return;
    setState(() => _cropping = true);
    try {
      final size = widget.size;
      final perPoint = size / _window;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)..drawColor(Colors.white, BlendMode.src);
      _paintPhoto(
        canvas,
        image,
        middle: Offset(size / 2, size / 2) + _offset * perPoint,
        scale: _scale * perPoint,
        turns: _turns,
        quality: FilterQuality.high,
      );
      final picture = recorder.endRecording();
      final square = await picture.toImage(size, size);
      picture.dispose();
      final pixels = await square.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      square.dispose();
      if (pixels == null) throw StateError('No pixels');
      // Away from the screen's thread, with only what it needs.
      final jpeg = await compute(_encode, (pixels, size));
      if (mounted) Navigator.of(context).pop(jpeg);
    } on Object catch (e) {
      debugPrint('Cropping the photo failed: $e');
      if (!mounted) return;
      setState(() => _cropping = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("This photo couldn't be cropped.")),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    const light = TextStyle(color: Colors.white, fontSize: 16);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: image != null
                    ? LayoutBuilder(
                        builder: (context, constraints) {
                          _layOut(constraints.biggest);
                          return GestureDetector(
                            key: const ValueKey('crop-area'),
                            behavior: HitTestBehavior.opaque,
                            onScaleStart: _onScaleStart,
                            onScaleUpdate: _onScaleUpdate,
                            child: CustomPaint(
                              size: Size.infinite,
                              painter: _PhotoPainter(
                                image,
                                offset: _offset,
                                scale: _scale,
                                turns: _turns,
                              ),
                              foregroundPainter: _WindowPainter(_window),
                            ),
                          );
                        },
                      )
                    : _failed
                    ? const Center(
                        child: Text(
                          "This photo can't be opened.",
                          style: light,
                        ),
                      )
                    : const Center(child: CircularProgressIndicator()),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                child: Row(
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Cancel', style: light),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: 'Rotate',
                      onPressed: image == null || _cropping ? null : _turn,
                      color: Colors.white,
                      icon: const Icon(Icons.rotate_left_rounded),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: image == null || _cropping ? null : _done,
                      child: _cropping
                          ? const SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Text('Done', style: light),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Draws [image] with its middle at [middle], [scale] points a pixel and
/// turned [turns] quarters clockwise: on screen, and into the square.
void _paintPhoto(
  Canvas canvas,
  ui.Image image, {
  required Offset middle,
  required double scale,
  required int turns,
  FilterQuality quality = FilterQuality.medium,
}) {
  canvas
    ..save()
    ..translate(middle.dx, middle.dy)
    ..rotate(turns * math.pi / 2)
    ..scale(scale);
  canvas
    ..drawImage(
      image,
      Offset(-image.width / 2, -image.height / 2),
      Paint()..filterQuality = quality,
    )
    ..restore();
}

class _PhotoPainter extends CustomPainter {
  final ui.Image image;
  final Offset offset;
  final double scale;
  final int turns;

  _PhotoPainter(
    this.image, {
    required this.offset,
    required this.scale,
    required this.turns,
  });

  @override
  void paint(Canvas canvas, Size size) => _paintPhoto(
    canvas,
    image,
    middle: size.center(Offset.zero) + offset,
    scale: scale,
    turns: turns,
  );

  @override
  bool shouldRepaint(_PhotoPainter old) =>
      old.image != image ||
      old.offset != offset ||
      old.scale != scale ||
      old.turns != turns;
}

/// Darkens all but the round window, and rings it.
class _WindowPainter extends CustomPainter {
  final double diameter;

  _WindowPainter(this.diameter);

  @override
  void paint(Canvas canvas, Size size) {
    final window = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: diameter / 2,
    );
    canvas
      ..drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(Offset.zero & size)
          ..addOval(window),
        Paint()..color = Colors.black.withValues(alpha: 0.6),
      )
      ..drawOval(
        window,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = Colors.white70,
      );
  }

  @override
  bool shouldRepaint(_WindowPainter old) => old.diameter != diameter;
}

Uint8List _encode((ByteData, int) square) =>
    encodeSquareJpeg(square.$1, square.$2);

/// A [size]-pixel square of RGBA [pixels] as a JPEG, for a photo the
/// server takes (MOBILE_INTEGRATION §14).
Uint8List encodeSquareJpeg(ByteData pixels, int size) => img.encodeJpg(
  img.Image.fromBytes(
    width: size,
    height: size,
    bytes: pixels.buffer,
    bytesOffset: pixels.offsetInBytes,
    numChannels: 4,
    order: img.ChannelOrder.rgba,
  ),
  quality: 88,
);
