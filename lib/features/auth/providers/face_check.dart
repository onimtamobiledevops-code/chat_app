import 'dart:async';
import 'dart:typed_data';

import 'package:camera/camera.dart' show CameraPreview, ResolutionPreset;
import 'package:flutter/material.dart';
import 'package:flutter_face_liveness/flutter_face_liveness.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A face liveness check for the sign-up photo: the camera, the challenges
/// the user follows, and the photo it takes once they're done.
abstract class FaceCheck extends ChangeNotifier {
  /// The camera is on.
  bool get started;

  /// Why the camera couldn't start.
  String? get error;

  DetectionStatus get status;

  /// The challenge to do now.
  LivenessAction? get currentAction;

  List<LivenessAction> get completedActions;

  /// What the camera sees.
  Widget preview();

  Future<void> start();

  /// Starts over from the first challenge.
  Future<void> restart();
}

typedef FaceCheckFactory =
    FaceCheck Function({
      required List<LivenessAction> actions,
      required void Function(Uint8List photo) onPhoto,
      required void Function(String reason) onFailed,
    });

/// [FaceCheck] with `flutter_face_liveness`: the photo is the most
/// front-facing frame it saw, as a JPEG.
class LivenessFaceCheck extends FaceCheck {
  LivenessFaceCheck({
    required List<LivenessAction> actions,
    required void Function(Uint8List photo) onPhoto,
    required void Function(String reason) onFailed,
  }) {
    _liveness = LivenessController(
      actions: actions,
      config: const LivenessConfig(
        cameraResolution: ResolutionPreset.medium,
        enableBestFrontalCapture: true,
        // Always in the order asked for.
        randomizeActions: false,
      ),
      onSuccess: (result) {
        final photo = result.bestFrontalImageBytes;
        if (photo == null) {
          onFailed("Couldn't take your photo.");
        } else {
          onPhoto(photo);
        }
      },
      onFailed: onFailed,
    )..addListener(notifyListeners);
  }

  late final LivenessController _liveness;

  @override
  bool get started => _liveness.isInitialized;

  @override
  String? get error => _liveness.error;

  @override
  DetectionStatus get status => _liveness.status;

  @override
  LivenessAction? get currentAction => _liveness.currentAction;

  @override
  List<LivenessAction> get completedActions => _liveness.completedActions;

  @override
  Widget preview() {
    final camera = _liveness.cameraController;
    final size = camera?.value.previewSize;
    if (camera == null || size == null) {
      return const ColoredBox(color: Colors.black);
    }
    return SizedBox.expand(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          width: size.height,
          height: size.width,
          child: CameraPreview(camera),
        ),
      ),
    );
  }

  @override
  Future<void> start() => _liveness.initialize();

  @override
  Future<void> restart() =>
      _liveness.isInitialized ? _liveness.reset() : _liveness.initialize();

  @override
  void dispose() {
    _liveness.removeListener(notifyListeners);
    unawaited(_liveness.dispose());
    super.dispose();
  }
}

/// Makes the check for each face verification. Tests put a fake here.
final faceCheckFactoryProvider = Provider<FaceCheckFactory>(
  (ref) => LivenessFaceCheck.new,
);
