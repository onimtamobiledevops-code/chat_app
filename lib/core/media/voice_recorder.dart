import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

/// Records a voice message to an .m4a file.
abstract class VoiceRecorder {
  /// Asks for the microphone the first time.
  Future<bool> hasPermission();

  /// Starts a new recording.
  Future<void> start();

  /// How loud it is, 0–1, every tenth of a second while recording.
  Stream<double> levels();

  Future<void> pause();
  Future<void> resume();

  /// Ends the recording: the file it's in.
  Future<String?> stop();

  /// Ends the recording and deletes it.
  Future<void> cancel();

  Future<void> dispose();
}

/// The `record` plugin, in AAC like WhatsApp's voice notes.
class PluginVoiceRecorder implements VoiceRecorder {
  final _recorder = AudioRecorder();

  @override
  Future<bool> hasPermission() => _recorder.hasPermission();

  @override
  Future<void> start() async {
    final folder = await getTemporaryDirectory();
    await _recorder.start(
      const RecordConfig(encoder: AudioEncoder.aacLc),
      path: '${folder.path}/voice_${DateTime.now().millisecondsSinceEpoch}.m4a',
    );
  }

  @override
  Stream<double> levels() => _recorder
      .onAmplitudeChanged(const Duration(milliseconds: 100))
      .map((amplitude) {
        // dBFS: about -45 is a quiet room, 0 as loud as it gets.
        final level = (amplitude.current + 45) / 45;
        return level.isNaN ? 0.05 : level.clamp(0.05, 1.0);
      });

  @override
  Future<void> pause() => _recorder.pause();

  @override
  Future<void> resume() => _recorder.resume();

  @override
  Future<String?> stop() => _recorder.stop();

  @override
  Future<void> cancel() => _recorder.cancel();

  @override
  Future<void> dispose() => _recorder.dispose();
}

/// Makes a recorder for each message box; tests swap in a fake.
final voiceRecorderProvider = Provider<VoiceRecorder Function()>(
  (ref) => PluginVoiceRecorder.new,
);
