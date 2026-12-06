import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/stt/utils/wake_phrase.dart';
import 'package:localmind/features/stt/wake_word.dart';

class _FakeEngine implements KeywordEngine {
  _FakeEngine(this.hits);
  final Set<int> hits;
  int n = 0;
  @override
  String? accept(Float32List samples) => hits.contains(n++) ? 'hey_mind' : null;
  @override
  void dispose() {}
}

/// A 16 kHz mono PCM16 WAV as floats (the 44-byte header skipped).
Float32List wavFloats(String path) {
  final bytes = File(path).readAsBytesSync();
  final view = ByteData.sublistView(bytes, 44);
  return Float32List.fromList([
    for (var i = 0; i + 1 < view.lengthInBytes; i += 2)
      view.getInt16(i, Endian.little) / 32768.0,
  ]);
}

void main() {
  test('a hit wakes once; the cooldown ignores repeats', () {
    var now = DateTime(2026, 12, 5);
    final spotter = WakeWordSpotter(_FakeEngine({3, 4, 10}), clock: () => now);
    final frame = Float32List(320);
    final woke = <int>[];
    for (var i = 0; i < 12; i++) {
      if (i == 10) now = now.add(const Duration(seconds: 2));
      if (spotter.accept(frame)) woke.add(i);
    }
    expect(woke, [3, 10]);
  });

  // The real spotter on the Mac: sherpa_onnx_macos's library from the pub
  // cache (initBindings takes the folder above sherpa_onnx_macos/).
  final pubCache =
      Platform.environment['PUB_CACHE'] ??
      '${Platform.environment['HOME']}/.pub-cache';
  final sherpaDir = '$pubCache/hosted/pub.dev/sherpa_onnx_macos-1.13.8/macos';
  final sherpaLib =
      '$sherpaDir/sherpa_onnx_macos/sherpa-onnx.xcframework/'
      'macos-arm64_x86_64/libsherpa-onnx-c-api.dylib';
  test(
    '"hey mind" wakes the real spotter; other speech does not',
    () {
      final vocab = BpeVocab.parse(
        File('assets/models/kws/bpe.vocab').readAsStringSync(),
      );
      final check = checkWakePhrase('Hey Mind', vocab);
      expect(check.ok, isTrue);
      int hits(String wav) {
        final engine = SherpaKeywordEngine.create(
          modelDir: 'assets/models/kws',
          keywordLine: wakeKeywordLine(check),
          threshold: wakeThreshold('normal'),
          libraryPath: sherpaDir,
        );
        final audio = wavFloats(wav);
        var n = 0;
        for (var i = 0; i < audio.length + 16000; i += 320) {
          final chunk = i < audio.length
              ? Float32List.sublistView(
                  audio,
                  i,
                  (i + 320).clamp(0, audio.length),
                )
              : Float32List(320);
          if (engine.accept(chunk) != null) n++;
        }
        engine.dispose();
        return n;
      }

      expect(hits('test/fixtures/voice/hey_mind_16k.wav'), 1);
      expect(hits('test/fixtures/voice/speech_16k.wav'), 0);
    },
    skip: Platform.isMacOS && File(sherpaLib).existsSync()
        ? false
        : 'sherpa-onnx for macOS not found',
  );
}
