import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/stt/talk_over/talk_over_detector.dart';

/// A 20 ms frame at a constant amplitude (its level: 20·log10(amp + 1) dB).
Int16List frame(int amp) => Int16List.fromList(List.filled(320, amp));

/// Pushes [frames] frames; the ms of the first barge-in, or -1.
int feed(TalkOverDetector d, List<(int ms, int amp)> segments) {
  var t = 0;
  for (final (ms, amp) in segments) {
    for (var i = 0; i < ms ~/ 20; i++) {
      t += 20;
      if (d.push(frame(amp))) return t;
    }
  }
  return -1;
}

void main() {
  test('aec3: speech held 250 ms barges in, once', () {
    var p = 0.0;
    final d = TalkOverDetector(
      engine: TalkOverEngine.aec3,
      bluetooth: false,
      prob: (_) => p,
    );
    expect(feed(d, [(1000, 300)]), -1);
    p = 0.9;
    final at = feed(d, [(1000, 300)]);
    // p changes at the next 512-sample block (32 ms), then 250 ms held.
    expect(at, inInclusiveRange(260, 320));
    p = 0.9;
    expect(feed(d, [(1000, 300)]), -1);
  });

  test('aec3: short blips do not', () {
    var n = 0;
    final d = TalkOverDetector(
      engine: TalkOverEngine.aec3,
      bluetooth: false,
      prob: (_) => (n++ % 8) < 4 ? 0.9 : 0.1, // ~128 ms on, 128 ms off
    );
    expect(feed(d, [(3000, 300)]), -1);
  });

  test(
    'built-in: the echo level is learnt; the user 15 dB over it barges in',
    () {
      final d = TalkOverDetector(
        engine: TalkOverEngine.builtIn,
        bluetooth: true,
        prob: (_) => 1,
      );
      // ~70 dB echo for 2 s, then ~85 dB voice.
      final at = feed(d, [(2000, 3000), (600, 18000)]);
      expect(at, inInclusiveRange(2000 + 250, 2000 + 300));
    },
  );

  test('built-in: an echo as loud as the voice never does', () {
    final d = TalkOverDetector(
      engine: TalkOverEngine.builtIn,
      bluetooth: false,
      prob: (_) => 1,
    );
    expect(feed(d, [(3000, 3000), (1000, 3500)]), -1);
  });
}
