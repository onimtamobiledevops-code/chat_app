import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The plain colours a text status can have, the first by default.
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

/// The text's size: smaller the more there is, as on WhatsApp.
double statusTextSize(String text) => text.length > 300
    ? 20
    : text.length > 120
    ? 24
    : 30;

/// The fonts a text status can be written in (MOBILE_INTEGRATION §6, sent
/// as `font`). The server keeps only the name; each app draws it.
///
/// Most are the phone's own: Android's font names, else the iPhone fonts
/// after them. "Friendly" is bundled, as phones have no rounded font.
enum StatusFont {
  modern('modern', 'Modern', null, []),
  friendly('friendly', 'Friendly', 'VarelaRound', [], weight: FontWeight.w400),
  classic('classic', 'Classic', 'serif', ['Georgia', 'Times New Roman']),
  cursive('cursive', 'Cursive', 'cursive', ['Snell Roundhand', 'Savoye LET']),
  handwritten('handwritten', 'Handwritten', 'casual', [
    'Noteworthy',
    'Chalkboard SE',
    'Marker Felt',
  ]),
  bold('bold', 'Bold', 'sans-serif-condensed', [
    'Avenir Next Condensed',
    'Helvetica Neue',
  ], weight: FontWeight.w800),
  typewriter('typewriter', 'Typewriter', 'serif-monospace', [
    'American Typewriter',
    'Courier New',
    'Courier',
    'monospace',
  ]);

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

  /// The one with [id]; [modern] for none, or one this app doesn't know.
  static StatusFont parse(Object? id) =>
      values.firstWhere((font) => font.id == id, orElse: () => modern);

  /// [base] in this font.
  TextStyle style(TextStyle base) => base.copyWith(
    fontFamily: family,
    fontFamilyFallback: fallback.isEmpty ? null : fallback,
    fontWeight: weight,
  );
}

/// What a [StatusLook] has drawn on its gradient.
enum _Decor {
  none,
  bunting,
  streamers,
  hearts,
  night(vertical: true),
  flowers,
  hills(vertical: true),
  mountains(vertical: true),
  waves(vertical: true),
  northern(vertical: true),
  fireworks(vertical: true),
  balloons(vertical: true),
  bokeh,
  confetti;

  const _Decor({this.vertical = false});

  /// A scene, with the sky at the top: its gradient runs downwards.
  final bool vertical;
}

/// The looks a text status can have instead of a plain colour
/// (MOBILE_INTEGRATION §6, sent as `background`). The server keeps only
/// the name; this app draws each one, with no pictures to download.
enum StatusLook {
  sunset('sunset', 'Sunset', [0xFFFFA45B, 0xFFE8505B, 0xFF6A2C70]),
  ocean('ocean', 'Ocean', [0xFF2BB5D8, 0xFF1A73C8, 0xFF0B2F6B]),
  forest('forest', 'Forest', [0xFF5FA55A, 0xFF2D6A3E, 0xFF12301C]),
  aurora('aurora', 'Aurora', [0xFF00A896, 0xFF3F51B5, 0xFF8E24AA]),
  berry('berry', 'Berry', [0xFFD63384, 0xFF8E2463, 0xFF4A148C]),
  midnight('midnight', 'Midnight', [0xFF2C3E7A, 0xFF141E46, 0xFF05060F]),
  birthday('birthday', 'Birthday', [
    0xFFFF7EB3,
    0xFFE0457B,
    0xFF8E24AA,
  ], _Decor.bunting),
  party('party', 'Party', [
    0xFF7F00FF,
    0xFF3F0D8C,
    0xFF1A0640,
  ], _Decor.streamers),
  love('love', 'Love', [0xFFFF5E7E, 0xFFD81B60, 0xFF880E4F], _Decor.hearts),
  night('night', 'Night', [0xFF1B2A55, 0xFF0B1330, 0xFF03060F], _Decor.night),
  spring('spring', 'Spring', [
    0xFF8BC34A,
    0xFF4E9A3A,
    0xFF2E6B2F,
  ], _Decor.flowers),
  hills('hills', 'Hills', [0xFF4A90C8, 0xFF3A7FC0, 0xFF2F6FB0], _Decor.hills),
  mountains('mountains', 'Mountains', [
    0xFFFFA26B,
    0xFFB0627A,
    0xFF3B3561,
  ], _Decor.mountains),
  waves('waves', 'Waves', [0xFF29A3DB, 0xFF1E78D0, 0xFF0D47A1], _Decor.waves),
  northern('northern', 'Northern lights', [
    0xFF0B1A2E,
    0xFF07111F,
    0xFF02060C,
  ], _Decor.northern),
  fireworks('fireworks', 'Fireworks', [
    0xFF1A1036,
    0xFF0D0820,
    0xFF04020A,
  ], _Decor.fireworks),
  balloons('balloons', 'Balloons', [
    0xFF3D95D6,
    0xFF2D7FC1,
    0xFF1F5E99,
  ], _Decor.balloons),
  bokeh('bokeh', 'Bokeh', [0xFF3A2A4D, 0xFF201733, 0xFF0E0A17], _Decor.bokeh),
  confetti('confetti', 'Confetti', [
    0xFF26A69A,
    0xFF00796B,
    0xFF004D40,
  ], _Decor.confetti);

  const StatusLook(
    this.id,
    this.label,
    this.colors, [
    this._decor = _Decor.none,
  ]);

  /// As the server keeps it.
  final String id;
  final String label;

  /// The gradient, as 0xAARRGGBB.
  final List<int> colors;
  final _Decor _decor;

  /// Sent as `backgroundColor` too, for an app that doesn't know this look.
  int get fallback => colors[1];

  /// The one with [id], or `null` for none or one this app doesn't know.
  static StatusLook? parse(Object? id) {
    for (final look in values) {
      if (look.id == id) return look;
    }
    return null;
  }
}

/// White text that stays readable on a [StatusLook]'s pictures.
const statusTextShadows = [
  Shadow(color: Color(0x73000000), blurRadius: 8, offset: Offset(0, 1)),
];

/// A text status's background: its [look] if it has one this app knows,
/// else its plain [color] (0xAARRGGBB).
class StatusBackground extends StatelessWidget {
  final int? color;
  final StatusLook? look;
  final Widget? child;

  const StatusBackground({super.key, this.color, this.look, this.child});

  @override
  Widget build(BuildContext context) {
    final child = this.child ?? const SizedBox.expand();
    final look = this.look;
    if (look == null) {
      return ColoredBox(
        color: Color(color ?? statusBackgrounds.first),
        child: child,
      );
    }
    return CustomPaint(
      painter: _LookPainter(look),
      child: RepaintBoundary(child: child),
    );
  }
}

class _LookPainter extends CustomPainter {
  _LookPainter(this.look);

  final StatusLook look;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final area = Offset.zero & size;
    final decor = look._decor;
    canvas.drawRect(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: decor.vertical ? Alignment.topCenter : Alignment.topLeft,
          end: decor.vertical ? Alignment.bottomCenter : Alignment.bottomRight,
          colors: [for (final c in look.colors) Color(c)],
        ).createShader(area),
    );
    canvas.save();
    canvas.clipRect(area);
    // The same picture every time, at any size.
    _Scene(canvas, size, math.Random(look.index + 7)).draw(decor);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LookPainter old) => old.look != look;
}

/// Draws one [_Decor] in sizes relative to the screen.
class _Scene {
  _Scene(this.canvas, this.size, this.random)
    : u = size.shortestSide / 100,
      w = size.width,
      h = size.height;

  final Canvas canvas;
  final Size size;
  final math.Random random;

  /// A hundredth of the shorter side.
  final double u;
  final double w;
  final double h;

  static const _bright = [
    Color(0xFFFFD54F),
    Color(0xFFFF8A80),
    Color(0xFF80D8FF),
    Color(0xFFB9F6CA),
    Color(0xFFEA80FC),
    Color(0xFFFFFFFF),
  ];

  void draw(_Decor decor) {
    switch (decor) {
      case _Decor.none:
        break;
      case _Decor.bunting:
        _confettiPieces(36);
        _stars(8, const Color(0xFFFFE082), big: true);
        _bunting();
      case _Decor.streamers:
        _streamers();
        _confettiPieces(44);
      case _Decor.hearts:
        _hearts();
      case _Decor.night:
        _starField(90);
        _moon();
      case _Decor.flowers:
        _flowers();
      case _Decor.hills:
        _sun(Offset(w * 0.22, h * 0.16));
        _hills();
      case _Decor.mountains:
        _sun(Offset(w * 0.7, h * 0.55));
        _mountains();
      case _Decor.waves:
        _waves();
      case _Decor.northern:
        _starField(70);
        _northernLights();
      case _Decor.fireworks:
        _starField(40);
        _fireworks();
      case _Decor.balloons:
        _balloons();
      case _Decor.bokeh:
        _bokeh();
      case _Decor.confetti:
        _confettiPieces(110);
    }
  }

  double _between(double a, double b) => a + random.nextDouble() * (b - a);

  /// A random spot, mostly away from the middle, where the text goes.
  Offset _spot() {
    for (var i = 0; i < 3; i++) {
      final spot = Offset(random.nextDouble() * w, random.nextDouble() * h);
      final middle =
          spot.dx > w * 0.15 &&
          spot.dx < w * 0.85 &&
          spot.dy > h * 0.3 &&
          spot.dy < h * 0.7;
      if (!middle) return spot;
    }
    return Offset(random.nextDouble() * w, random.nextDouble() * h);
  }

  Color _brightOne([double alpha = 0.85]) =>
      _bright[random.nextInt(_bright.length)].withValues(alpha: alpha);

  void _confettiPieces(int count) {
    for (var i = 0; i < count; i++) {
      final spot = _spot();
      canvas
        ..save()
        ..translate(spot.dx, spot.dy)
        ..rotate(random.nextDouble() * math.pi)
        ..drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: Offset.zero,
              width: _between(1.6, 2.8) * u,
              height: _between(0.8, 1.2) * u,
            ),
            Radius.circular(0.3 * u),
          ),
          Paint()..color = _brightOne(),
        )
        ..restore();
    }
  }

  Path _star(Offset at, double radius) {
    final path = Path();
    for (var i = 0; i < 10; i++) {
      final r = i.isEven ? radius : radius * 0.45;
      final angle = -math.pi / 2 + i * math.pi / 5;
      final point = at + Offset(math.cos(angle), math.sin(angle)) * r;
      i == 0
          ? path.moveTo(point.dx, point.dy)
          : path.lineTo(point.dx, point.dy);
    }
    return path..close();
  }

  void _stars(int count, Color color, {bool big = false}) {
    for (var i = 0; i < count; i++) {
      canvas.drawPath(
        _star(_spot(), (big ? _between(1.8, 3.2) : _between(0.8, 1.6)) * u),
        Paint()..color = color.withValues(alpha: _between(0.6, 0.95)),
      );
    }
  }

  /// Tiny dots of light across a night sky.
  void _starField(int count) {
    for (var i = 0; i < count; i++) {
      canvas.drawCircle(
        Offset(random.nextDouble() * w, random.nextDouble() * h * 0.85),
        _between(0.15, 0.55) * u,
        Paint()..color = Colors.white.withValues(alpha: _between(0.3, 0.9)),
      );
    }
  }

  /// Triangle flags on a string across the top.
  void _bunting() {
    final top = h * 0.06;
    final sag = h * 0.05;
    double y(double x) => top + sag * math.sin(math.pi * x / w);
    final string = Path()..moveTo(0, y(0));
    for (var x = 0.0; x <= w; x += w / 40) {
      string.lineTo(x, y(x));
    }
    canvas.drawPath(
      string,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.35 * u
        ..color = Colors.white.withValues(alpha: 0.8),
    );
    final flag = 7 * u;
    var i = 0;
    for (var x = flag * 0.4; x < w; x += flag * 1.15) {
      final left = Offset(x, y(x));
      final right = Offset(x + flag, y(x + flag));
      final tip = Offset(x + flag / 2, (left.dy + right.dy) / 2 + flag * 1.1);
      canvas.drawPath(
        Path()
          ..moveTo(left.dx, left.dy)
          ..lineTo(right.dx, right.dy)
          ..lineTo(tip.dx, tip.dy)
          ..close(),
        Paint()..color = _bright[i++ % 5].withValues(alpha: 0.95),
      );
    }
  }

  /// Wavy ribbons hanging from the top.
  void _streamers() {
    for (var i = 0; i < 7; i++) {
      final x0 = (i + 0.5) * w / 7 + _between(-4, 4) * u;
      final length = _between(0.18, 0.32) * h;
      final wave = _between(2, 4) * u;
      final path = Path()..moveTo(x0, -u);
      for (var t = 0.0; t <= 1; t += 0.02) {
        path.lineTo(x0 + wave * math.sin(t * 4 * math.pi + i), t * length);
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 0.9 * u
          ..color = _brightOne(0.9),
      );
    }
  }

  Path _heart(Offset at, double width) {
    final s = width;
    return Path()
      ..moveTo(at.dx, at.dy + s * 0.35)
      ..cubicTo(
        at.dx - s * 0.6,
        at.dy - s * 0.05,
        at.dx - s * 0.35,
        at.dy - s * 0.55,
        at.dx,
        at.dy - s * 0.2,
      )
      ..cubicTo(
        at.dx + s * 0.35,
        at.dy - s * 0.55,
        at.dx + s * 0.6,
        at.dy - s * 0.05,
        at.dx,
        at.dy + s * 0.35,
      )
      ..close();
  }

  void _hearts() {
    for (var i = 0; i < 22; i++) {
      final spot = _spot();
      canvas
        ..save()
        ..translate(spot.dx, spot.dy)
        ..rotate(_between(-0.4, 0.4))
        ..drawPath(
          _heart(Offset.zero, _between(4, 11) * u),
          Paint()
            ..color = (i.isEven ? Colors.white : const Color(0xFFFFB3C6))
                .withValues(alpha: _between(0.25, 0.55)),
        )
        ..restore();
    }
  }

  void _moon() {
    final at = Offset(w * 0.78, h * 0.13);
    final r = 7 * u;
    final moon = Path.combine(
      PathOperation.difference,
      Path()..addOval(Rect.fromCircle(center: at, radius: r)),
      Path()..addOval(
        Rect.fromCircle(center: at + Offset(r * 0.45, -r * 0.3), radius: r),
      ),
    );
    canvas
      ..drawCircle(
        at,
        r * 1.8,
        Paint()
          ..color = const Color(0x22FFF3C4)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.6),
      )
      ..drawPath(moon, Paint()..color = const Color(0xFFFFF3C4));
  }

  void _flowers() {
    const petals = [
      Color(0xFFFFFFFF),
      Color(0xFFF8BBD0),
      Color(0xFFFFF59D),
      Color(0xFFE1BEE7),
    ];
    for (var i = 0; i < 16; i++) {
      final at = _spot();
      final r = _between(1.6, 3.2) * u;
      final petal = Paint()
        ..color = petals[random.nextInt(petals.length)].withValues(alpha: 0.9);
      final turn = random.nextDouble();
      for (var p = 0; p < 5; p++) {
        final angle = (p / 5 + turn) * 2 * math.pi;
        canvas.drawCircle(
          at + Offset(math.cos(angle), math.sin(angle)) * r,
          r * 0.75,
          petal,
        );
      }
      canvas.drawCircle(at, r * 0.55, Paint()..color = const Color(0xFFFFB300));
    }
  }

  void _sun(Offset at) {
    canvas
      ..drawCircle(
        at,
        16 * u,
        Paint()
          ..color = const Color(0x33FFF59D)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 6 * u),
      )
      ..drawCircle(at, 8 * u, Paint()..color = const Color(0xCCFFF59D));
  }

  /// Rolling hills along the bottom, darker in front.
  void _hills() {
    const greens = [Color(0xFF7CB342), Color(0xFF558B2F), Color(0xFF33691E)];
    for (var i = 0; i < greens.length; i++) {
      final base = h * (0.7 + i * 0.09);
      final rise = _between(5, 9) * u;
      final path = Path()..moveTo(0, h);
      for (var x = 0.0; x <= w + 1; x += w / 60) {
        path.lineTo(
          x,
          base - rise * math.sin(x / w * math.pi * (1.2 + i * 0.4) + i * 1.3),
        );
      }
      path
        ..lineTo(w, h)
        ..close();
      canvas.drawPath(path, Paint()..color = greens[i]);
    }
  }

  /// Ranges of peaks along the bottom, darker in front.
  void _mountains() {
    const ranges = [Color(0xFF6D4C7D), Color(0xFF4A3A63), Color(0xFF2A2342)];
    for (var i = 0; i < ranges.length; i++) {
      final base = h * (0.68 + i * 0.09);
      final path = Path()..moveTo(0, h);
      var x = -_between(0, 10) * u;
      path.lineTo(x, base);
      while (x < w) {
        final width = _between(14, 26) * u;
        path
          ..lineTo(x + width / 2, base - _between(8, 18) * u)
          ..lineTo(x + width, base);
        x += width;
      }
      path
        ..lineTo(w, h)
        ..close();
      canvas.drawPath(path, Paint()..color = ranges[i]);
    }
  }

  void _waves() {
    for (var i = 0; i < 4; i++) {
      final base = h * (0.66 + i * 0.08);
      final height = (2.5 + i) * u;
      final length = w / (1.5 + i * 0.3);
      final phase = i * 1.7;
      final path = Path()..moveTo(0, h);
      for (var x = 0.0; x <= w + 1; x += w / 80) {
        path.lineTo(
          x,
          base + height * math.sin(x / length * 2 * math.pi + phase),
        );
      }
      path
        ..lineTo(w, h)
        ..close();
      canvas.drawPath(
        path,
        Paint()..color = Colors.white.withValues(alpha: 0.08 + i * 0.04),
      );
    }
  }

  /// Soft bands of green and violet light across the sky.
  void _northernLights() {
    const lights = [Color(0x8800E5A0), Color(0x6600B8D4), Color(0x55B388FF)];
    for (var i = 0; i < lights.length; i++) {
      final base = h * (0.18 + i * 0.1);
      final path = Path()..moveTo(-5 * u, base);
      for (var x = 0.0; x <= w + 5 * u; x += w / 40) {
        path.lineTo(
          x,
          base + 6 * u * math.sin(x / w * 2.2 * math.pi + i * 1.1),
        );
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = (10 - i * 2) * u
          ..color = lights[i]
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 4 * u),
      );
    }
  }

  void _fireworks() {
    for (var i = 0; i < 5; i++) {
      final at = Offset(
        _between(0.1, 0.9) * w,
        i < 3 ? _between(0.08, 0.28) * h : _between(0.72, 0.9) * h,
      );
      final r = _between(8, 15) * u;
      final color = _bright[i % 5];
      final rays = 16 + random.nextInt(6);
      for (var ray = 0; ray < rays; ray++) {
        final angle = ray * 2 * math.pi / rays;
        final direction = Offset(math.cos(angle), math.sin(angle));
        canvas
          ..drawLine(
            at + direction * r * 0.35,
            at + direction * r * 0.9,
            Paint()
              ..strokeWidth = 0.35 * u
              ..strokeCap = StrokeCap.round
              ..color = color.withValues(alpha: 0.85),
          )
          ..drawCircle(at + direction * r, 0.45 * u, Paint()..color = color);
      }
    }
  }

  void _balloons() {
    const colours = [
      Color(0xFFFF5252),
      Color(0xFFFFD740),
      Color(0xFF69F0AE),
      Color(0xFFE040FB),
      Color(0xFFFF6E40),
      Color(0xFF40C4FF),
    ];
    for (var i = 0; i < 8; i++) {
      final at = _spot();
      final width = _between(6, 10) * u;
      final body = Rect.fromCenter(
        center: at,
        width: width,
        height: width * 1.25,
      );
      final string = Path()
        ..moveTo(at.dx, body.bottom)
        ..quadraticBezierTo(
          at.dx + width * 0.4,
          body.bottom + width * 0.8,
          at.dx - width * 0.1,
          body.bottom + width * 1.8,
        );
      canvas
        ..drawPath(
          string,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.25 * u
            ..color = Colors.white.withValues(alpha: 0.7),
        )
        ..drawOval(body, Paint()..color = colours[i % colours.length])
        ..drawOval(
          Rect.fromCenter(
            center: at + Offset(-width * 0.18, -width * 0.25),
            width: width * 0.22,
            height: width * 0.32,
          ),
          Paint()..color = Colors.white.withValues(alpha: 0.45),
        );
    }
  }

  /// Out-of-focus spots of light.
  void _bokeh() {
    const lights = [
      Color(0xFFFFC107),
      Color(0xFFFF80AB),
      Color(0xFF80DEEA),
      Color(0xFFFFE0B2),
    ];
    for (var i = 0; i < 30; i++) {
      final r = _between(3, 13) * u;
      canvas.drawCircle(
        Offset(random.nextDouble() * w, random.nextDouble() * h),
        r,
        Paint()
          ..color = lights[random.nextInt(lights.length)].withValues(
            alpha: _between(0.12, 0.32),
          )
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.15),
      );
    }
  }
}
