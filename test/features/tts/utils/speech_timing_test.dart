import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/tts/utils/speech_timing.dart';

void main() {
  test('Chinese is read about 3x slower per character than English', () {
    // 7 CJK characters (with the full-width 。) and 12 Latin ones.
    expect(
      SpeechTiming.duration('今天天气很好。').inMilliseconds,
      closeTo(7 / 4.5 * 1000, 2),
    );
    expect(SpeechTiming.duration('Hello world.').inMilliseconds, 1000);
    expect(SpeechTiming.duration('Hello world.', speed: 2).inMilliseconds, 500);
  });

  test('the offset follows the pace of each character in mixed text', () {
    const text = 'OK 今天天气很好';
    // 'OK ' takes 0.25 s; then one Chinese character per 0.22 s.
    expect(SpeechTiming.offsetAt(text, const Duration(milliseconds: 200)), 2);
    expect(SpeechTiming.offsetAt(text, const Duration(milliseconds: 600)), 4);
    expect(SpeechTiming.offsetAt(text, const Duration(seconds: 30)), 8);
    expect(SpeechTiming.offsetAt('', const Duration(seconds: 1)), 0);
  });
}
