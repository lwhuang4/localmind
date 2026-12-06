// PerfTrack tests/android/VadTest.java (its speech-VAD cases), ported with
// the speech probability given directly.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/stt/whisper/utterance_vad.dart';

final _frame = Int16List(320);

/// [ms] of frames at probability [p] and level [db]; the clips sent.
List<Int16List> feed(UtteranceVad v, int ms, double p, [double db = 60]) => [
  for (var i = 0; i < ms ~/ 20; i++) ?v.push(_frame, p, db),
];

void main() {
  test('noise alone sends nothing', () {
    final v = UtteranceVad();
    expect(feed(v, 6000, 0.1), isEmpty);
    expect(v.speaking, isFalse);
  });

  test('speech with 0.9 s pauses: three clips, each with 500 ms before it', () {
    final v = UtteranceVad();
    final out = <Int16List>[];
    for (var rep = 0; rep < 3; rep++) {
      out
        ..addAll(feed(v, 2000, 0.9))
        ..addAll(feed(v, 900, 0.1));
    }
    expect(out, hasLength(3));
    expect(v.lastEnd, contains('pause'));
    // 2 s of speech + the 700 ms pause; the 80 ms that started it count.
    expect(out.first.length ~/ 16, inInclusiveRange(2700, 3300));
  });

  test('Stop while talking sends the words so far; in silence nothing', () {
    final v = UtteranceVad();
    feed(v, 500, 0.0);
    feed(v, 1500, 0.9);
    final last = v.flush();
    expect(last!.length ~/ 16, greaterThanOrEqualTo(1000));
    expect(v.lastEnd, 'Stop');
    expect(UtteranceVad().flush(), isNull);
  });

  test('a non-stop monologue is cut at 30 s at its quietest point', () {
    final v = UtteranceVad();
    feed(v, 500, 0.0);
    final out = <Int16List>[];
    for (var i = 0; i < 1550; i++) {
      final quiet = i >= 1400 && i < 1415; // a quieter 300 ms ~28 s in
      final clip = v.push(_frame, 0.9, quiet ? 40 : 70);
      if (clip != null) out.add(clip);
    }
    expect(out, hasLength(1));
    expect(v.speaking, isTrue);
    expect(v.lastEnd, contains('30 s'));
    expect(out.single.length ~/ 16, inInclusiveRange(28000, 29000));
  });

  test('a click or a cough is not sent', () {
    final v = UtteranceVad();
    expect(feed(v, 100, 0.9) + feed(v, 1000, 0.1), isEmpty);
    expect(v.lastDecision, 'not sent: too short');
  });

  test('the pause is clamped to 300 ms .. 10 s', () {
    expect(UtteranceVad(pauseMs: 100).pauseMs, 300);
    expect(UtteranceVad().pauseMs, 700);
  });
}
