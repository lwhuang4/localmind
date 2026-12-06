/// How long a phone voice takes to read text, for the reading highlight when
/// the engine reports no word positions (t93). Chinese, Japanese and Korean
/// are read about one character every 0.22 s, other text about 12
/// characters a second; [speed] is the engine rate (1.0 = normal).
class SpeechTiming {
  static const cjkPerSecond = 4.5;
  static const otherPerSecond = 12.0;

  static bool isCjk(int unit) =>
      (unit >= 0x4E00 && unit <= 0x9FFF) || // CJK ideographs
      (unit >= 0x3400 && unit <= 0x4DBF) || // extension A
      (unit >= 0xF900 && unit <= 0xFAFF) || // compatibility ideographs
      (unit >= 0x3000 && unit <= 0x30FF) || // CJK punctuation, kana
      (unit >= 0xAC00 && unit <= 0xD7AF) || // Hangul
      (unit >= 0xFF00 && unit <= 0xFFEF); // full-width forms (，！？)

  static double _seconds(int unit) =>
      isCjk(unit) ? 1 / cjkPerSecond : 1 / otherPerSecond;

  /// The time [text] takes to read.
  static Duration duration(String text, {double speed = 1.0}) {
    var seconds = 0.0;
    for (final unit in text.codeUnits) {
      seconds += _seconds(unit);
    }
    return Duration(microseconds: (seconds / _safe(speed) * 1e6).round());
  }

  /// The character being read [elapsed] into reading [text].
  static int offsetAt(String text, Duration elapsed, {double speed = 1.0}) {
    if (text.isEmpty) return 0;
    var left = elapsed.inMicroseconds / 1e6 * _safe(speed);
    for (var i = 0; i < text.length; i++) {
      left -= _seconds(text.codeUnitAt(i));
      if (left < 0) return i;
    }
    return text.length - 1;
  }

  static double _safe(double speed) => speed > 0.05 ? speed : 0.05;
}
