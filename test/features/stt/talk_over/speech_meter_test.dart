import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/stt/talk_over/speech_meter.dart';

void main() {
  test('level and floor: warm-up skipped, median of the next 300 ms', () {
    final m = SpeechMeter((_) => 0.1);
    Int16List tone(int amp) => Int16List.fromList(List.filled(320, amp));
    for (var i = 0; i < 5; i++) {
      m.push(tone(10000)); // warm-up: ignored
    }
    expect(m.calibrated, isFalse);
    for (var i = 0; i < 15; i++) {
      m.push(tone(i < 7 ? 100 : 1000));
    }
    expect(m.calibrated, isTrue);
    expect(m.floor, closeTo(60.0, 0.1)); // 20·log10(1001)
    m.push(tone(0));
    expect(m.level, 0);
    expect(m.p, 0.1);
  });

  test('pcm16 reads little-endian samples', () {
    expect(pcm16(Uint8List.fromList([0x01, 0x00, 0xff, 0xff, 0x00, 0x80])), [
      1,
      -1,
      -32768,
    ]);
  });

  // Runs only where an ONNX Runtime dylib is (LOCALMIND_ORT_DYLIB, or the
  // wake-word bench venv on the Mac).
  final ortLibrary =
      Platform.environment['LOCALMIND_ORT_DYLIB'] ??
      '/Volumes/MacEnter/local/wakeword-bench/.venv/lib/python3.12/site-packages/'
          'onnxruntime/capi/libonnxruntime.1.32.0.dylib';
  test(
    'Silero hears the speech, not the noise before it',
    () {
      final vad = SileroVad.fromBytes(
        File('assets/models/vad/silero_vad.onnx').readAsBytesSync(),
        libraryPath: ortLibrary,
      );
      final wav = File('test/fixtures/voice/speech_16k.wav').readAsBytesSync();
      final pcm = pcm16(Uint8List.sublistView(wav, 44));
      final m = SpeechMeter(vad.prob);
      var noiseMax = 0.0, speechMax = 0.0, speechMs = 0;
      for (var i = 0; i + 320 <= pcm.length; i += 320) {
        m.push(Int16List.sublistView(pcm, i, i + 320));
        if (i < 16000 - 1024) {
          if (m.p > noiseMax) noiseMax = m.p;
        } else if (m.p > speechMax) {
          speechMax = m.p;
        }
        if (i >= 16000 && m.p >= 0.5) speechMs += 20;
      }
      vad.close();
      expect(noiseMax, lessThan(0.2));
      expect(speechMax, greaterThan(0.9));
      expect(speechMs, greaterThan(1000));
      expect(m.calibrated, isTrue);
    },
    skip: File(ortLibrary).existsSync() ? false : 'ONNX Runtime not found',
  );
}
