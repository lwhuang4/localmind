import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';

/// A short, quiet two-tone chime (PerfTrack's wake chime): 880 Hz for 90 ms
/// then 1320 Hz for 110 ms, amplitude 0.2, 5 ms fades; 16-bit mono 22050 Hz.
Uint8List chimeWav() {
  const rate = 22050;
  final tones = [(880.0, 90), (1320.0, 110)];
  final samples = <int>[];
  for (final (hz, ms) in tones) {
    final n = rate * ms ~/ 1000;
    final fade = rate * 5 ~/ 1000;
    for (var i = 0; i < n; i++) {
      final env = math.min(1.0, math.min(i, n - 1 - i) / fade);
      samples.add(
        (0.2 * env * 32767 * math.sin(2 * math.pi * hz * i / rate)).round(),
      );
    }
  }
  final data = samples.length * 2;
  final b = ByteData(44 + data);
  void ascii(int at, String s) {
    for (var i = 0; i < s.length; i++) {
      b.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  ascii(0, 'RIFF');
  b.setUint32(4, 36 + data, Endian.little);
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  b.setUint32(16, 16, Endian.little);
  b.setUint16(20, 1, Endian.little);
  b.setUint16(22, 1, Endian.little);
  b.setUint32(24, rate, Endian.little);
  b.setUint32(28, rate * 2, Endian.little);
  b.setUint16(32, 2, Endian.little);
  b.setUint16(34, 16, Endian.little);
  ascii(36, 'data');
  b.setUint32(40, data, Endian.little);
  for (var i = 0; i < samples.length; i++) {
    b.setInt16(44 + i * 2, samples[i], Endian.little);
  }
  return b.buffer.asUint8List();
}

/// Plays [chimeWav] and waits for it to end (at most 1.5 s). Never leaves
/// an error behind: a `.first` on the player's events failed with "Bad state:
/// No element" when dispose closed them (the 20:58 wake-word crash), so the
/// end is awaited through a subscription that is cancelled first.
Future<void> playChime() async {
  final player = AudioPlayer();
  final done = Completer<void>();
  void finish([Object? _]) {
    if (!done.isCompleted) done.complete();
  }

  final sub = player.onPlayerComplete.listen(
    finish,
    onError: finish,
    onDone: finish,
  );
  try {
    await Future.any([
      player.play(BytesSource(chimeWav())).then((_) => done.future),
      Future<void>.delayed(const Duration(milliseconds: 1500)),
    ]);
  } finally {
    await sub.cancel();
    unawaited(player.dispose().catchError((Object _) {}));
  }
}
