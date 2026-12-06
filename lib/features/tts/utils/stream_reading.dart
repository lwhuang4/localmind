/// Cuts a reply that is still arriving into the text that can be read aloud
/// now (t90): up to the last complete sentence or line, never inside a code
/// fence, a table or a `<think>` block that is still open. What is taken
/// goes to the read-aloud text rules (TtsTextProcessor) like a whole reply.
class StreamReadingCutter {
  /// [start]: text already there (a continued reply) that isn't read again.
  StreamReadingCutter({int start = 0}) : _consumed = start;

  int _consumed;
  String _lastTaken = '';

  /// How much of the reply has been taken.
  int get consumed => _consumed;

  static final _sentenceEnd = RegExp(r'[.!?]+(?=\s)|[。！？]');
  static final _think = RegExp(r'<think>[\s\S]*?</think>');

  /// [text] without thinking; null when nothing is left to read.
  static String? _readable(String text) {
    final t = text.replaceAll(_think, '');
    return t.trim().isEmpty ? null : t;
  }

  /// The new text of [content] that ends where it can be read (a sentence
  /// end, a line end, a closed code block or table), or null.
  String? take(String content) {
    if (content.length < _consumed) return null;
    final end = stableEnd(content, _consumed);
    if (end <= _consumed) return null;
    final taken = content.substring(_consumed, end);
    _consumed = end;
    _lastTaken = taken;
    return _readable(taken);
  }

  /// Everything not taken yet: the reply ended. [content] is the final
  /// reply, which may differ from the streamed text before what was taken
  /// (e.g. a thinking block moved out): then the rest is found after the
  /// last text taken.
  String flush(String content) {
    var from = _consumed;
    if (_lastTaken.isNotEmpty &&
        (content.length < _consumed ||
            !content.substring(0, _consumed).endsWith(_lastTaken))) {
      from = _after(content, _lastTaken);
    }
    final rest = from < content.length ? content.substring(from) : '';
    _consumed = content.length;
    return _readable(rest) ?? '';
  }

  /// Where [content] goes on after the text [taken] ended: found by all of
  /// it, else its last sentence, else its last 20 characters; else nothing
  /// is left (better silent than read twice).
  static int _after(String content, String taken) {
    final t = taken.trimRight();
    final sentences = t
        .split(RegExp(r'(?<=[.!?。！？])\s+'))
        .where((x) => x.trim().isNotEmpty)
        .toList();
    for (final probe in [
      t,
      if (sentences.isNotEmpty) sentences.last,
      if (t.length > 20) t.substring(t.length - 20),
    ]) {
      final at = content.lastIndexOf(probe);
      if (at >= 0) return at + probe.length;
    }
    return content.length;
  }

  /// Where the readable part of [s] ends (at least [from]).
  static int stableEnd(String s, int from) {
    var best = from;
    var inFence = false;
    var inThink = false;
    var lineStart = 0;
    while (lineStart < s.length) {
      final nl = s.indexOf('\n', lineStart);
      final complete = nl >= 0;
      final lineEnd = complete ? nl : s.length;
      final line = s.substring(lineStart, lineEnd);
      final trimmed = line.trimLeft();
      final next = complete ? lineEnd + 1 : lineEnd;
      if (!inThink && !inFence && trimmed.startsWith('<think>')) {
        inThink = true;
      }
      if (inThink) {
        if (line.contains('</think>')) {
          inThink = false;
          if (complete && next > best) best = next;
        }
        if (!complete) break;
        lineStart = next;
        continue;
      }
      if (trimmed.startsWith('```') || trimmed.startsWith('~~~')) {
        if (!complete) break; // the fence line is still arriving
        inFence = !inFence;
        // A closed block is whole: it can go (the rules say "code omitted").
        if (!inFence && next > best) best = next;
        lineStart = next;
        continue;
      }
      if (inFence) {
        if (!complete) break;
        lineStart = next;
        continue;
      }
      if (trimmed.startsWith('|')) {
        // Table rows go only when the table has ended (a line after it).
        if (!complete) break;
        lineStart = next;
        continue;
      }
      // A line that isn't a table row: any table before it is complete.
      if (lineStart > best && lineStart >= from) best = lineStart;
      for (final m in _sentenceEnd.allMatches(line)) {
        final at = lineStart + m.end;
        if (at > best) best = at;
      }
      if (complete && next > best) best = next;
      if (!complete) break;
      lineStart = next;
    }
    return best;
  }
}
