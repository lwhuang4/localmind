import 'dart:io';
import 'dart:math' as math;

/// PerfTrack TextFix (2.6, 2.9): Whisper's repetition loops and its text
/// clean-up, unit-tested like PerfTrack's tests/android/TextFixTest.java.
class TextFix {
  static const maxRepeat = 2, maxGram = 4;

  static final _punct = RegExp(r'''[!"#$%&'()*+,\-./:;<=>?@\[\\\]^_`{|}~…]''');
  static final _space = RegExp(r'\s+');

  /// The text with long repeats collapsed: any run of 1-4 words repeated 3+
  /// times in a row becomes its last copy; CJK by characters. [removed]
  /// (when given) gets how many words / characters were dropped.
  static String collapse(String? text, [List<int>? removed]) {
    if (removed != null && removed.isNotEmpty) removed[0] = 0;
    if (text == null) return '';
    final cj = collapseCjk(text);
    if (cj != text) {
      if (removed != null && removed.isNotEmpty) {
        removed[0] = text.length - cj.length;
      }
      text = cj;
    }
    final w = text.trim().split(_space);
    if (w.length <= maxRepeat) return text;
    final k = [for (final x in w) x.toLowerCase().replaceAll(_punct, '')];
    final out = <String>[];
    var drop = 0;
    for (var i = 0; i < w.length;) {
      var best = 0, bestN = 0;
      for (
        var n = 1;
        n <= maxGram && i + n * (maxRepeat + 1) <= w.length;
        n++
      ) {
        var reps = 1;
        while (i + (reps + 1) * n <= w.length && _same(k, i, i + reps * n, n)) {
          reps++;
        }
        if (reps > maxRepeat && reps * n > best * bestN) {
          best = reps;
          bestN = n;
        }
      }
      if (bestN == 0) {
        out.add(w[i++]);
        continue;
      }
      final last = i + (best - 1) * bestN;
      for (var j = 0; j < bestN; j++) {
        out.add(w[last + j]);
      }
      drop += (best - 1) * bestN;
      i += best * bestN;
    }
    if (removed != null && removed.isNotEmpty) removed[0] += drop;
    return drop == 0 ? text : out.join(' ');
  }

  static bool cjk(int c) =>
      (c >= 0x3400 && c <= 0x9fff) || (c >= 0xf900 && c <= 0xfaff);

  static bool hasCjk(String s) => s.codeUnits.any(cjk);

  static const _seps = '.!?,:;…，。！？、；：';
  static bool _sep(String c) => c.trim().isEmpty || _seps.contains(c);

  /// CJK has no spaces: a phrase of 4+ characters twice or more in a row
  /// (only punctuation / spaces between) keeps one copy; 2-3 characters
  /// from 4 copies.
  static String collapseCjk(String? t) {
    if (t == null) return '';
    if (!hasCjk(t)) return t;
    final out = StringBuffer();
    var i = 0;
    final n = t.length;
    while (i < n) {
      var hit = false;
      for (var len = math.min(30, (n - i) ~/ 2); len >= 2 && !hit; len--) {
        final u = t.substring(i, i + len);
        if (!hasCjk(u) || _sep(u[0]) || _sep(u[len - 1])) continue;
        var j = i + len, k = 1;
        for (;;) {
          var s = j;
          while (s < n && _sep(t[s])) {
            s++;
          }
          if (t.startsWith(u, s)) {
            j = s + len;
            k++;
          } else {
            break;
          }
        }
        if ((len >= 4 && k >= 2) || k >= 4) {
          out.write(u);
          i = j;
          hit = true;
        }
      }
      if (!hit) out.write(t[i++]);
    }
    return out.toString();
  }

  /// How much of the text is repetition (0..1); >= 0.4 -> decode again.
  static double coverage(String? t) {
    if (t == null || t.isEmpty) return 0;
    return 1.0 - collapse(t).length / t.length;
  }

  /// At most [per] CJK characters a second of audio + 8.
  static String capCjk(String t, double secs, int per) {
    final max = (secs * per).toInt() + 8;
    var n = 0;
    for (var i = 0; i < t.length; i++) {
      if (cjk(t.codeUnitAt(i)) && ++n > max) return t.substring(0, i);
    }
    return t;
  }

  static bool _same(List<String> k, int a, int b, int n) {
    for (var j = 0; j < n; j++) {
      if (k[a + j].isEmpty || k[a + j] != k[b + j]) return false;
    }
    return true;
  }

  /// Whisper's [bracketed], (parenthesised) and *starred* sound notes go;
  /// punctuation alone is nothing (PerfTrack WhisperLocal.clean).
  static String clean(String? t) {
    if (t == null) return '';
    final s = t
        .replaceAll(RegExp(r'\[[^\]]*\]|\([^)]*\)|\*[^*]*\*'), ' ')
        .replaceAll(_space, ' ')
        .trim();
    return RegExp(
          r'''^[!"#$%&'()*+,\-./:;<=>?@\[\\\]^_`{|}~\s]*$''',
        ).hasMatch(s)
        ? ''
        : s;
  }

  /// The user's word list as Whisper's initial prompt: one line, at most 400
  /// characters, ending with a full stop.
  static String prompt(String? words) {
    var s = (words ?? '').trim().replaceAll(_space, ' ');
    if (s.length > 400) s = s.substring(0, 400);
    return s.isEmpty || RegExp(r'[.!?]$').hasMatch(s) ? s : '$s.';
  }

  /// The encoder window for a clip of [samples] (16 kHz): at least 384
  /// frames for base / small (shorter windows loop), at most 1500.
  static int audioCtx(int samples) =>
      math.min(1500, math.max(384, (samples / 16000.0 * 50).ceil() + 128));

  /// Whisper's threads: the cores minus two, 2..6.
  static int threads([int? cores]) =>
      math.max(2, math.min(6, (cores ?? Platform.numberOfProcessors) - 2));

  // t164: phrases Whisper writes on noise / silence that nobody dictates
  // (its subtitle training data). "Thank you." / "you" stay (real replies).
  static const _invented =
      r'(?:thanks? (?:you )?for watching(?: and see you next time)?|'
      r'please (?:like and )?subscribe(?: to (?:my|the) channel)?|'
      r'like and subscribe|subtitles? by [^\n]{1,60}?|字幕由[^\n]{1,40}?提供|'
      r'请不吝点赞[^。]{0,40}|谢谢观看|感谢观看)';
  static final _inventedAll = RegExp(
    '^[\\s.,!…。，！]*(?:$_invented[\\s.,!…。，！]*)+\$',
    caseSensitive: false,
  );
  static final _inventedEnd = RegExp(
    '([.!?…。！？])\\s*$_invented[\\s.!…。！]*\$',
    caseSensitive: false,
  );

  /// A clip of only invented phrases is dropped; one at the end is cut
  /// ("… send it. Thanks for watching." -> "… send it.").
  static String dropInvented(String t) {
    if (_inventedAll.hasMatch(t)) return '';
    return t.replaceFirstMapped(_inventedEnd, (m) => m[1]!);
  }

  /// Text auto-send must not send on its own (an invented phrase, a bare
  /// "thank you" / "thanks", or punctuation only).
  static bool quietUnsafePhrase(String text) {
    final s = text.trim();
    return _inventedAll.hasMatch(s) ||
        RegExp(
          r'^[\s.,!?;:…。，！？；：、]*(?:thank you(?: very much)?|thanks)'
          r'[\s.,!?;:…。，！？；：、]*$',
          caseSensitive: false,
        ).hasMatch(s) ||
        (s.isNotEmpty &&
            RegExp(r'^[\s\p{P}\p{S}]*$', unicode: true).hasMatch(s));
  }
}
