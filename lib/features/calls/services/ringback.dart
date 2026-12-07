import 'dart:io';
import 'dart:math' as math;

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

/// The tone the caller hears until someone answers.
abstract class Ringback {
  Future<void> start();

  Future<void> stop();
}

/// A 425 Hz tone, one second on and three off, made on the phone and
/// played like call audio (the earpiece unless the speaker is on).
class ToneRingback implements Ringback {
  AudioPlayer? _player;
  bool _on = false;

  static const _sampleRate = 8000;

  @override
  Future<void> start() async {
    if (_on) return;
    _on = true;
    try {
      final file = await _tone();
      // LiveKit runs the call's audio session; don't take it over.
      final player = _player ??= AudioPlayer(
        handleAudioSessionActivation: false,
        handleInterruptions: false,
        androidApplyAudioAttributes: false,
      );
      if (Platform.isAndroid) {
        await player.setAndroidAudioAttributes(
          const AndroidAudioAttributes(
            contentType: AndroidAudioContentType.speech,
            usage: AndroidAudioUsage.voiceCommunicationSignalling,
          ),
        );
      }
      await player.setFilePath(file.path);
      await player.setLoopMode(LoopMode.one);
      if (!_on) return;
      await player.setVolume(0.6);
      // Not awaited: it completes when playback stops.
      player.play().catchError((Object e) => debugPrint('Ringback: $e'));
    } on Object catch (e) {
      debugPrint('No ringback tone: $e');
    }
  }

  @override
  Future<void> stop() async {
    _on = false;
    final player = _player;
    _player = null;
    if (player == null) return;
    try {
      await player.stop();
      await player.dispose();
    } on Object catch (e) {
      debugPrint('Stopping the ringback failed: $e');
    }
  }

  static Future<File> _tone() async {
    final file = File('${(await getTemporaryDirectory()).path}/ringback.wav');
    if (!await file.exists()) await file.writeAsBytes(ringbackWav());
    return file;
  }

  /// A 16-bit mono WAV: [on] of tone, then [off] of silence.
  @visibleForTesting
  static Uint8List ringbackWav({
    Duration on = const Duration(seconds: 1),
    Duration off = const Duration(seconds: 3),
    double hertz = 425,
  }) {
    final tone = _sampleRate * on.inMilliseconds ~/ 1000;
    final samples = tone + _sampleRate * off.inMilliseconds ~/ 1000;
    final data = ByteData(44 + samples * 2);
    void text(int offset, String value) {
      for (var i = 0; i < value.length; i++) {
        data.setUint8(offset + i, value.codeUnitAt(i));
      }
    }

    text(0, 'RIFF');
    data.setUint32(4, 36 + samples * 2, Endian.little);
    text(8, 'WAVE');
    text(12, 'fmt ');
    data.setUint32(16, 16, Endian.little);
    data.setUint16(20, 1, Endian.little); // PCM
    data.setUint16(22, 1, Endian.little); // mono
    data.setUint32(24, _sampleRate, Endian.little);
    data.setUint32(28, _sampleRate * 2, Endian.little);
    data.setUint16(32, 2, Endian.little);
    data.setUint16(34, 16, Endian.little);
    text(36, 'data');
    data.setUint32(40, samples * 2, Endian.little);
    // Fade in and out over 10 ms, so the tone doesn't click.
    const fade = _sampleRate ~/ 100;
    for (var i = 0; i < tone; i++) {
      final edge = math.min(1.0, math.min(i, tone - i) / fade);
      final value = math.sin(2 * math.pi * hertz * i / _sampleRate) * edge;
      data.setInt16(44 + i * 2, (value * 0.5 * 32767).round(), Endian.little);
    }
    return data.buffer.asUint8List();
  }
}

final ringbackProvider = Provider<Ringback>((ref) {
  final ringback = ToneRingback();
  ref.onDispose(ringback.stop);
  return ringback;
});
