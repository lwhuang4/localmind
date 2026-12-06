// A port of PerfTrack tests/android/BargeInTest.java: the same field profiles
// and expectations.
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/stt/talk_over/barge_in.dart';

/// Frames of (ms, p, dB) segments; the ms of the first barge-in, or -1.
int run(BargeIn b, List<List<num>> seg, [double floor = double.nan]) {
  var t = 0;
  for (final s in seg) {
    for (var i = 0; i < s[0] / BargeIn.frameMs; i++) {
      t += BargeIn.frameMs;
      if (b.frame(s[1].toDouble(), s[2].toDouble(), 0.5, floor)) return t;
    }
  }
  return -1;
}

BargeIn bt() => BargeIn(bluetooth: true);
BargeIn speaker() => BargeIn(bluetooth: false);

void main() {
  const car = [
    [500.0, 1, 61],
    [500.0, 1, 65],
    [500.0, 1, 69],
    [1000.0, 1, 71],
    [1000.0, 1, 67],
  ];
  test("the car's echo rising from 61 to 71 dB doesn't stop the reading", () {
    expect(run(bt(), car), -1);
    expect(run(speaker(), car), -1);
  });

  test("the user's voice 15 dB over the car's echo stops it within 250 ms", () {
    const user = [
      [500.0, 1, 61],
      [1500.0, 1, 70],
      [400.0, 1, 85],
    ];
    final at = run(bt(), user);
    expect(
      at,
      inInclusiveRange(
        2000 + BargeIn.holdMs,
        2000 + BargeIn.holdMs + BargeIn.frameMs,
      ),
    );
  });

  test(
    '9 dB over the echo: not on Bluetooth (12 dB), yes on the loudspeaker (6 dB)',
    () {
      const close = [
        [500.0, 1, 70],
        [1500.0, 1, 70],
        [600.0, 1, 79],
      ];
      expect(run(bt(), close), -1);
      expect(run(speaker(), close), greaterThan(2000));
    },
  );

  test('spikes, the first 500 ms and short blips do not', () {
    expect(
      run(bt(), const [
        [500.0, 1, 61],
        [1500.0, 1, 70],
        [100.0, 1, 90],
        [500.0, 1, 70],
      ]),
      -1,
    );
    expect(
      run(bt(), const [
        [400.0, 1, 90],
      ]),
      -1,
    );
    expect(
      run(bt(), const [
        [500.0, 1, 60],
        [1000.0, 0.1, 60],
        [200.0, 1, 90],
        [500.0, 0.1, 60],
      ]),
      -1,
    );
  });

  test(
    't270: two short "o-kay"s over the car are both heard; the voice never raises the bar',
    () {
      const okays = [
        [500.0, 0, 60],
        [2500.0, 0.02, 65],
        [160.0, 1, 82],
        [60.0, 1, 70],
        [160.0, 1, 82],
        [1000.0, 0.02, 62],
        [160.0, 1, 82],
        [60.0, 1, 70],
        [160.0, 1, 82],
        [600.0, 0.02, 60],
      ];
      final b = bt();
      var n = 0, t = 0, first = -1, second = -1;
      for (final s in okays) {
        for (var i = 0; i < s[0] / BargeIn.frameMs; i++) {
          t += BargeIn.frameMs;
          if (b.frame(s[1].toDouble(), s[2].toDouble(), 0.5)) {
            n++;
            if (first < 0) {
              first = t;
            } else if (second < 0) {
              second = t;
            }
          }
        }
      }
      expect(n, 2);
      expect(first, inInclusiveRange(3001, 3380));
      expect(second, greaterThan(4380));
      expect(b.echoDb, lessThanOrEqualTo(65));
    },
  );

  test('t270: "Stop" at 85 dB over a 71 dB echo is heard both times', () {
    const stop = [
      [500.0, 0.1, 60],
      [1000.0, 0.36, 71],
      [1500.0, 0.2, 66],
      [360.0, 1, 85],
      [800.0, 0.2, 64],
      [360.0, 1, 86],
    ];
    final b = bt();
    var ns = 0, t = 0, s1 = -1;
    for (final sg in stop) {
      for (var i = 0; i < sg[0] / BargeIn.frameMs; i++) {
        t += BargeIn.frameMs;
        if (b.frame(sg[1].toDouble(), sg[2].toDouble(), 0.5)) {
          ns++;
          if (s1 < 0) s1 = t;
        }
      }
    }
    expect(ns, 2);
    expect(s1, inInclusiveRange(3001, 3300));
    expect(b.echoDb, lessThanOrEqualTo(71));
  });

  final t260 = <List<double>>[
    [500, 0.1, 52],
    [500, 0.2, 50],
    [920, 0.94, 60],
    [1000, 0.2, 50],
  ];
  final syl = <List<double>>[
    [500, 0.9, 60],
    for (var k = 0; k < 12; k++) ...[
      [160, 0.9, 73],
      [60, 0.9, 62],
    ],
  ];

  test(
    "#527 review: the reading's own speech-like echo doesn't set it off",
    () {
      expect(
        run(bt(), const [
          [500.0, 1, 61],
          [1500.0, 1, 71],
          [400.0, 1, 79],
        ]),
        -1,
      );
      expect(run(bt(), t260), -1);
      expect(
        run(bt(), const [
          [500.0, 0.2, 60],
          [1000.0, 0.3, 64],
          [300.0, 0.9, 71],
          [1000.0, 0.3, 62],
        ]),
        -1,
      );
      expect(run(bt(), syl), -1);
      expect(
        run(bt(), [
          ...syl,
          [600, 0.9, 74],
        ]),
        -1,
      );
      final early17 = <List<double>>[
        [500, 0.9, 60],
        for (var k = 0; k < 9; k++) ...[
          [160, 0.9, 77],
          [60, 0.9, 62],
        ],
      ];
      expect(run(bt(), early17), -1);
    },
  );

  test(
    "t290: over an echo that never sounded like speech, the user's speech barges in",
    () {
      final f15 = <List<double>>[
        [500, 0.0, 82],
        for (var k = 0; k < 15; k++)
          [
            1000,
            0.0,
            k % 3 == 0
                ? 82
                : k % 3 == 1
                ? 66
                : 45,
          ],
        [3000, 1.0, 82],
      ];
      final b = bt();
      final at = run(b, f15, 71);
      expect(at, inInclusiveRange(15501, 16100));
      expect(b.bySpeech, isTrue);
      expect(run(bt(), f15), -1);
      expect(run(bt(), t260, 30), -1);
      expect(
        run(bt(), const [
          [500.0, 0.2, 60],
          [5000.0, 0.1, 60],
          [300.0, 0.9, 71],
          [1000.0, 0.1, 60],
        ], 40),
        -1,
      );
      expect(run(bt(), syl, 40), -1);
      expect(
        run(bt(), const [
          [500.0, 0.1, 60],
          [3000.0, 0.1, 62],
          [400.0, 0.9, 64],
          [3000.0, 0.1, 60],
          [800.0, 1.0, 66],
        ], 40),
        -1,
      );
    },
  );
}
