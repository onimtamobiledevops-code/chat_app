import 'package:chat_app/features/calls/view/floating_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const area = Size(360, 600);
  final tile = find.byKey(const ValueKey('floating-tile'));

  Future<List<String>> pumpTile(WidgetTester tester) async {
    final taps = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox.fromSize(
            size: area,
            child: FloatingTile(
              onTap: () => taps.add('tap'),
              // LiveKit wraps this phone's own camera in pinch-to-zoom and
              // tap-to-focus, which must not take the tile's gestures.
              child: GestureDetector(
                onScaleStart: (_) {},
                onScaleUpdate: (_) {},
                onTapDown: (_) {},
                child: const ColoredBox(color: Colors.teal),
              ),
            ),
          ),
        ),
      ),
    );
    return taps;
  }

  const margin = FloatingTile.margin;
  const size = FloatingTile.size;
  const topRight = Offset(360 - margin - 112, margin);
  const bottomLeft = Offset(margin, 600 - margin - 160);
  const bottomRight = Offset(360 - margin - 112, 600 - margin - 160);

  testWidgets('the small picture starts top right and a tap swaps', (
    tester,
  ) async {
    final taps = await pumpTile(tester);
    expect(tester.getTopLeft(tile), topRight);
    expect(tester.getSize(tile), size);

    await tester.tap(tile);
    expect(taps, ['tap']);
    expect(tester.getTopLeft(tile), topRight);
  });

  testWidgets('dragged, it follows the finger and settles in the nearest '
      'corner', (tester) async {
    final taps = await pumpTile(tester);

    final drag = await tester.startGesture(tester.getCenter(tile));
    await drag.moveBy(const Offset(-40, 0));
    await drag.moveBy(const Offset(-160, 300));
    await tester.pump();
    expect(tester.getTopLeft(tile), topRight + const Offset(-200, 300));
    await drag.up();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(tile), bottomLeft);

    // Only a little way: back to its corner.
    await tester.drag(tile, const Offset(60, -80));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(tile), bottomLeft);

    // It stays on screen however far it is pulled.
    final far = await tester.startGesture(tester.getCenter(tile));
    await far.moveBy(const Offset(40, 0));
    await far.moveBy(const Offset(2000, 2000));
    await tester.pump();
    expect(tester.getTopLeft(tile), const Offset(360 - 112, 600 - 160));
    await far.up();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(tile), bottomRight);
    expect(taps, isEmpty);
  });

  testWidgets('flicked, it goes to the corner it was thrown at', (
    tester,
  ) async {
    await pumpTile(tester);
    // A short, fast flick down.
    await tester.fling(tile, const Offset(0, 120), 2000);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(tile), bottomRight);
  });
}
