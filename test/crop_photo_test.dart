import 'dart:typed_data';

import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/data/repositories/profile_repository.dart';
import 'package:chat_app/features/auth/providers/auth_provider.dart';
import 'package:chat_app/features/groups/view/new_group_screen.dart';
import 'package:chat_app/features/profile/view/profile_screen.dart';
import 'package:chat_app/shared/widgets/crop_photo_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

/// A 200 × 100 photo: red on the left with a thin green stripe near the
/// middle, blue on the right.
final _photo = () {
  final image = img.Image(width: 200, height: 100);
  void fill(int from, int to, img.Color color) =>
      img.fillRect(image, x1: from, y1: 0, x2: to, y2: 99, color: color);
  fill(0, 99, img.ColorRgb8(255, 0, 0));
  fill(90, 95, img.ColorRgb8(0, 255, 0));
  fill(100, 199, img.ColorRgb8(0, 0, 255));
  return Uint8List.fromList(img.encodePng(image));
}();

/// Waits for what the engine does for real: decoding and drawing photos.
Future<void> _until(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  expect(done(), isTrue);
}

bool _red(img.Pixel p) => p.r > 200 && p.g < 60 && p.b < 60;
bool _blue(img.Pixel p) => p.b > 200 && p.r < 60 && p.g < 60;
bool _green(img.Pixel p) => p.g > 200 && p.r < 60 && p.b < 60;

class _StubAuthNotifier extends AuthNotifier {
  @override
  Future<Account?> build() async => const Account(
    user: User(id: '+94771234567', name: 'Tharindu'),
    status: AccountStatus.approved,
    device: DeviceStatus(
      signalDeviceId: 1,
      role: DeviceRole.primary,
      pinStatus: PinStatus.unlocked,
    ),
  );
}

class _FakePicker extends ImagePickerPlatform {
  final sources = <ImageSource>[];

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    sources.add(source);
    return XFile.fromData(_photo, name: 'photo.png', mimeType: 'image/png');
  }
}

class _FakeProfiles implements ProfileRepository {
  final uploaded = <Uint8List>[];

  @override
  Future<String?> uploadAvatar(Uint8List bytes, {String? fileName}) async {
    uploaded.add(bytes);
    return 'https://example.com/avatar.jpg';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('a photo is cropped as on WhatsApp', () {
    Uint8List? result;
    var closed = false;

    Future<void> open(WidgetTester tester) async {
      result = null;
      closed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await CropPhotoScreen.open(context, _photo);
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
        () => find.byKey(const ValueKey('crop-area')).evaluate().isNotEmpty,
      );
    }

    Future<img.Image> done(WidgetTester tester) async {
      await tester.tap(find.text('Done'));
      await _until(tester, () => closed);
      await tester.pumpAndSettle();
      final square = img.decodeJpg(result!)!;
      expect(square.width, 640);
      expect(square.height, 640);
      return square;
    }

    testWidgets('as it is: the middle, half red, half blue', (tester) async {
      await open(tester);
      final square = await done(tester);
      expect(_red(square.getPixel(160, 320)), isTrue);
      expect(_blue(square.getPixel(480, 320)), isTrue);
    });

    testWidgets('moved: the part in the window', (tester) async {
      await open(tester);
      // As far right as it goes: only blue under the window.
      await tester.drag(
        find.byKey(const ValueKey('crop-area')),
        const Offset(-600, 0),
      );
      await tester.pump();
      final square = await done(tester);
      expect(_blue(square.getPixel(40, 320)), isTrue);
      expect(_blue(square.getPixel(600, 320)), isTrue);
    });

    testWidgets('turned left: the right side is on top', (tester) async {
      await open(tester);
      await tester.tap(find.byTooltip('Rotate'));
      await tester.pump();
      final square = await done(tester);
      expect(_blue(square.getPixel(320, 160)), isTrue);
      expect(_red(square.getPixel(320, 480)), isTrue);
    });

    testWidgets('zoomed with two fingers, as far as it goes', (tester) async {
      await open(tester);
      final area = tester.getCenter(find.byKey(const ValueKey('crop-area')));
      final one = await tester.startGesture(area - const Offset(10, 0));
      final two = await tester.startGesture(area + const Offset(10, 0));
      // Apart together, about the middle, past the closest it goes.
      for (var i = 0; i < 28; i++) {
        await one.moveBy(const Offset(-5, 0));
        await two.moveBy(const Offset(5, 0));
      }
      await one.up();
      await two.up();
      await tester.pump();
      // Six times closer: the stripe beside the middle fills the left.
      final square = await done(tester);
      expect(_green(square.getPixel(64, 320)), isTrue);
      expect(_blue(square.getPixel(600, 320)), isTrue);
    });

    testWidgets('not zoomed, the stripe is too small to reach the left', (
      tester,
    ) async {
      await open(tester);
      final square = await done(tester);
      expect(_red(square.getPixel(64, 320)), isTrue);
    });

    testWidgets('"Cancel" gives nothing', (tester) async {
      await open(tester);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(closed, isTrue);
      expect(result, isNull);
    });
  });

  testWidgets('a new profile photo comes from the camera, cropped', (
    tester,
  ) async {
    final picker = _FakePicker();
    ImagePickerPlatform.instance = picker;
    final profiles = _FakeProfiles();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_StubAuthNotifier.new),
          profileRepositoryProvider.overrideWithValue(profiles),
        ],
        child: const MaterialApp(home: ProfileScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Change photo'));
    await tester.pumpAndSettle();
    expect(find.text('Profile photo'), findsOneWidget);
    expect(find.text('Gallery'), findsOneWidget);
    await tester.tap(find.text('Camera'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(picker.sources, [ImageSource.camera]);

    await _until(
      tester,
      () => find.byKey(const ValueKey('crop-area')).evaluate().isNotEmpty,
    );
    await tester.tap(find.text('Done'));
    await _until(tester, () => profiles.uploaded.isNotEmpty);
    await tester.pumpAndSettle();
    final sent = img.decodeJpg(profiles.uploaded.single)!;
    expect((sent.width, sent.height), (640, 640));
    expect(find.byType(CropPhotoScreen), findsNothing);
    expect(find.byType(ProfileScreen), findsOneWidget);
  });

  testWidgets("a new group's photo comes from the gallery, cropped", (
    tester,
  ) async {
    final picker = _FakePicker();
    ImagePickerPlatform.instance = picker;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authProvider.overrideWith(_StubAuthNotifier.new)],
        child: const MaterialApp(
          home: NewGroupScreen(
            members: [User(id: '+94770000001', name: 'Kasun')],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.add_a_photo_outlined));
    await tester.pumpAndSettle();
    expect(find.text('Group photo'), findsOneWidget);
    expect(find.text('Camera'), findsOneWidget);
    await tester.tap(find.text('Gallery'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(picker.sources, [ImageSource.gallery]);

    await _until(
      tester,
      () => find.byKey(const ValueKey('crop-area')).evaluate().isNotEmpty,
    );
    await tester.tap(find.text('Done'));
    Iterable<MemoryImage> shown() => tester
        .widgetList<CircleAvatar>(find.byType(CircleAvatar))
        .map((avatar) => avatar.backgroundImage)
        .whereType<MemoryImage>();
    await _until(tester, () => shown().isNotEmpty);
    await tester.pumpAndSettle();
    expect(find.byType(CropPhotoScreen), findsNothing);
    final photo = img.decodeJpg(shown().single.bytes)!;
    expect((photo.width, photo.height), (640, 640));
    expect(find.byIcon(Icons.add_a_photo_outlined), findsNothing);
  });
}
