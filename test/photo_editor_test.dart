import 'dart:typed_data';

import 'package:chat_app/features/conversation/view/photo_editor_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

/// A 200 × 100 photo: red on the left, blue on the right.
final _photo = () {
  final image = img.Image(width: 200, height: 100);
  img.fillRect(
    image,
    x1: 0,
    y1: 0,
    x2: 99,
    y2: 99,
    color: img.ColorRgb8(255, 0, 0),
  );
  img.fillRect(
    image,
    x1: 100,
    y1: 0,
    x2: 199,
    y2: 99,
    color: img.ColorRgb8(0, 0, 255),
  );
  return Uint8List.fromList(img.encodePng(image));
}();

/// Waits for what the engine does for real: decoding and drawing photos.
Future<void> _until(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 150 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  expect(done(), isTrue);
}

bool _red(img.Pixel p) => p.r > 200 && p.g < 70 && p.b < 70;
bool _blue(img.Pixel p) => p.b > 200 && p.r < 70 && p.g < 70;

/// White, give or take JPEG blurring a thin line's colour.
bool _whitish(img.Pixel p) => p.r > 150 && p.g > 150 && p.b > 150;

/// Something other than the photo is there.
bool _covered(img.Pixel p) => !_red(p) && !_blue(p);

/// Whether any pixel within [reach] of ([x], [y]) is [what].
bool _near(
  img.Image image,
  int x,
  int y,
  bool Function(img.Pixel) what, {
  int reach = 3,
}) {
  for (var dy = -reach; dy <= reach; dy++) {
    for (var dx = -reach; dx <= reach; dx++) {
      final px = x + dx, py = y + dy;
      if (px < 0 || py < 0 || px >= image.width || py >= image.height) {
        continue;
      }
      if (what(image.getPixel(px, py))) return true;
    }
  }
  return false;
}

void main() {
  EditedPhoto? result;
  var closed = false;

  Future<void> open(
    WidgetTester tester, {
    PhotoEdits edits = PhotoEdits.none,
    PhotoTool tool = PhotoTool.none,
  }) async {
    result = null;
    closed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await PhotoEditorScreen.open(
                context,
                bytes: _photo,
                edits: edits,
                tool: tool,
              );
              closed = true;
            },
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await _until(
      tester,
      () => find.byKey(const ValueKey('photo-area')).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
  }

  Future<img.Image> done(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('photo-done')));
    await _until(tester, () => closed);
    await tester.pumpAndSettle();
    return img.decodeImage(result!.bytes)!;
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
  }

  Rect area(WidgetTester tester) =>
      tester.getRect(find.byKey(const ValueKey('photo-area')));

  Offset labelAt(WidgetTester tester, int i) =>
      tester.getCenter(find.byKey(ValueKey('photo-label-$i')));

  testWidgets('"Done" with no edits gives the photo as it came; the close '
      'button, nothing', (tester) async {
    await open(tester);
    await done(tester);
    expect(result!.bytes, same(_photo));
    expect(result!.edits.isEmpty, isTrue);
    expect((result!.width, result!.height), (200, 100));

    await open(tester);
    await tester.tap(find.byTooltip('Cancel'));
    await tester.pumpAndSettle();
    expect(closed, isTrue);
    expect(result, isNull);
  });

  testWidgets('cropped, only what is in the frame is kept', (tester) async {
    await open(tester, tool: PhotoTool.crop);
    final frame = tester.getRect(find.byKey(const ValueKey('crop-frame')));
    // Its right side, to the middle.
    await tester.dragFrom(
      frame.centerRight - const Offset(2, 0),
      Offset(-frame.width / 2, 0),
    );
    await tester.pumpAndSettle();
    final kept = await done(tester);
    expect(kept.width, closeTo(100, 2));
    expect(kept.height, 100);
    for (final (x, y) in [(2, 2), (kept.width - 3, 50), (50, 97)]) {
      expect(_red(kept.getPixel(x, y)), isTrue, reason: '($x, $y)');
    }
    expect(result!.edits.crop.right, closeTo(0.5, 0.01));
  });

  testWidgets('turned left, the right side goes up; "Reset" undoes it', (
    tester,
  ) async {
    await open(tester, tool: PhotoTool.crop);
    await tap(tester, 'photo-rotate');
    final turned = await done(tester);
    expect((turned.width, turned.height), (100, 200));
    expect(_blue(turned.getPixel(50, 10)), isTrue);
    expect(_red(turned.getPixel(50, 190)), isTrue);
    expect(result!.edits.turns, 1);

    await open(tester, edits: result!.edits, tool: PhotoTool.crop);
    await tap(tester, 'photo-reset');
    await done(tester);
    expect(result!.edits.isEmpty, isTrue);
    expect(result!.bytes, same(_photo));
  });

  testWidgets('a filter changes its colours: B&W makes it grey', (
    tester,
  ) async {
    await open(tester, tool: PhotoTool.filter);
    for (final filter in PhotoFilter.values) {
      expect(find.byKey(ValueKey('filter-${filter.name}')), findsOneWidget);
    }
    await tap(tester, 'filter-mono');
    final grey = await done(tester);
    for (final (x, y) in [(50, 50), (150, 50)]) {
      final p = grey.getPixel(x, y);
      expect((p.r - p.g).abs(), lessThan(12), reason: '($x, $y)');
      expect((p.g - p.b).abs(), lessThan(12), reason: '($x, $y)');
    }
    expect(result!.edits.filter, PhotoFilter.mono);
  });

  testWidgets('a line drawn is on it, in the colour picked; undo takes it '
      'off', (tester) async {
    await open(tester, tool: PhotoTool.draw);
    await tap(tester, 'pen-colour-0');
    final middle = area(tester).center;
    await tester.dragFrom(middle - const Offset(100, 0), const Offset(200, 0));
    await tester.pumpAndSettle();
    final drawn = await done(tester);
    expect(_near(drawn, 90, 50, _whitish), isTrue);
    // Away from the line, as it was.
    expect(_red(drawn.getPixel(20, 20)), isTrue);
    expect(result!.edits.strokes, hasLength(1));

    await open(tester, edits: result!.edits, tool: PhotoTool.draw);
    await tap(tester, 'photo-undo');
    await done(tester);
    expect(result!.edits.isEmpty, isTrue);
  });

  testWidgets('words are written in the middle, changed with a tap, and '
      'taken off on the bin', (tester) async {
    await open(tester, tool: PhotoTool.text);
    expect(find.byKey(const ValueKey('words-field')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('words-field')), 'Hi');
    await tap(tester, 'words-done');
    expect(find.bySemanticsLabel('Hi'), findsOneWidget);
    expect((labelAt(tester, 0) - area(tester).center).distance, lessThan(2));

    // A tap changes them.
    await tester.tapAt(labelAt(tester, 0));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('words-field')), 'Yo');
    await tap(tester, 'words-boxed');
    await tap(tester, 'words-done');
    expect(find.bySemanticsLabel('Yo'), findsOneWidget);
    final written = await done(tester);
    expect(_near(written, 100, 50, _covered), isTrue);
    expect(_red(written.getPixel(20, 20)), isTrue);
    final label = result!.edits.labels.single;
    expect((label.text, label.boxed), ('Yo', true));

    // Dropped on the bin, they're gone.
    await open(tester, edits: result!.edits);
    final gesture = await tester.startGesture(labelAt(tester, 0));
    await gesture.moveBy(const Offset(0, 30));
    await tester.pump();
    final bin = find.byKey(const ValueKey('photo-bin'));
    expect(bin, findsOneWidget);
    await gesture.moveTo(tester.getCenter(bin));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(bin, findsNothing);
    expect(find.bySemanticsLabel('Yo'), findsNothing);
    await done(tester);
    expect(result!.edits.isEmpty, isTrue);
  });

  testWidgets('an emoji is put on it, and moved with a finger', (tester) async {
    await open(tester, tool: PhotoTool.sticker);
    await tap(tester, 'sticker-😎');
    expect(find.bySemanticsLabel('😎'), findsOneWidget);
    final from = labelAt(tester, 0);
    await tester.dragFrom(from, const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(labelAt(tester, 0).dx, closeTo(from.dx - 120, 2));
    // Two fingers make it bigger, the second anywhere: it stays held as
    // the second comes.
    final before = labelAt(tester, 0);
    final one = await tester.startGesture(before);
    await one.moveBy(const Offset(-20, 0));
    await tester.pump();
    final two = await tester.startGesture(
      before + const Offset(200, 0),
      pointer: 7,
    );
    await tester.pump();
    for (var i = 0; i < 4; i++) {
      await one.moveBy(const Offset(-25, 0));
      await two.moveBy(const Offset(25, 0));
      await tester.pump();
    }
    await two.up();
    await one.up();
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('😎'), findsOneWidget);
    await done(tester);
    final emoji = result!.edits.labels.single;
    expect(emoji.emoji, isTrue);
    // Further left on the photo, in its own pixels.
    expect(emoji.center.dx, lessThan(100));
    // 84 points high on a photo shown 4 times its size, and bigger now.
    expect(emoji.size, greaterThan(84 / 4 * 1.5));
  });
}
