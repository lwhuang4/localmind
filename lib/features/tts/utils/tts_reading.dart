/// The sentence being read aloud starts and ends with these in the markdown
/// (Unicode private-use characters, which no reply contains).
const readingMarkStart = '\uE000';
const readingMarkEnd = '\uE001';

/// Sentence model for the read-aloud highlight (t87 E), ported from
/// PerfTrack phone/web/speak.js (followText / followRanges / followTick).
///
/// The reading position arrives as an offset into the PROCESSED text the
/// engine is speaking ([TtsState.playingContent]). Sentences are taken from
/// the original message and matched into the processed text by their letters
/// and digits only, so markdown stripped for speech still finds its place.
/// Code blocks and tables are never read, so they get no parts.
class ReadingPart {
  const ReadingPart({
    required this.normStart,
    required this.normEnd,
    required this.sourceStart,
    required this.sourceEnd,
    required this.highlightable,
  });

  /// Start in the normalized processed text (see [TtsReadingMap.normalize]).
  final int normStart;
  final int normEnd;

  /// The sentence's range in the ORIGINAL message content.
  final int sourceStart;
  final int sourceEnd;

  /// Whether marking the source slice (see [TtsReadingMap.decoratedContent])
  /// can't break the markdown: every inline construct in it is closed inside
  /// it, so the marks don't cross one.
  final bool highlightable;
}

/// One source line outside skipped regions; sentences are matched per line.
class _Block {
  const _Block(this.start, this.end);
  final int start;
  final int end;
}

class TtsReadingMap {
  TtsReadingMap._(this.parts, this._content);

  final List<ReadingPart> parts;
  final String _content;

  static final _keep = RegExp(r'[^\p{L}\p{N}]', unicode: true);
  static final _sentence = RegExp(r'[^.!?。！？]+[.!?。！？]*');
  static final _fence = RegExp(r'^\s*(```|~~~)');
  static final _tableRow = RegExp(r'^\s*\|.*\|\s*$');
  static final _linkTarget = RegExp(r'\]\([^)]*\)');

  /// Whether every inline construct in [slice] is closed inside it (the
  /// read-aloud marks must not cross one).
  static bool _balanced(String slice) {
    if (slice.contains(readingMarkStart) || slice.contains(readingMarkEnd)) {
      return false;
    }
    int count(Pattern p, [String? s]) => p.allMatches(s ?? slice).length;
    final noBold = slice.replaceAll('**', '');
    return count('**').isEven &&
        count('*', noBold).isEven &&
        count('__').isEven &&
        count('~~').isEven &&
        count('`').isEven &&
        count('[') == count(']') &&
        count('(') == count(')') &&
        count('<') == count('>') &&
        count(r'$').isEven;
  }

  /// PerfTrack's followText: letters and digits only, lower case.
  static String normalize(String text) =>
      text.replaceAll(_keep, '').toLowerCase();

  /// Builds the sentence list of [content] matched against the spoken
  /// (processed) text. Parts arrive in reading order.
  factory TtsReadingMap.build({
    required String content,
    required String spoken,
  }) {
    final spokenNorm = normalize(spoken);
    final parts = <ReadingPart>[];
    var after = 0;
    for (final block in _blocks(content)) {
      final text = content.substring(block.start, block.end);
      for (final match in _sentence.allMatches(text)) {
        // Link targets aren't spoken (the speech text drops them).
        final needle = normalize(match.group(0)!.replaceAll(_linkTarget, ']'));
        if (needle.isEmpty) continue;
        final at = spokenNorm.indexOf(needle, after);
        if (at < 0) continue;
        after = at + needle.length;
        final start = block.start + match.start;
        final end = block.start + match.end;
        parts.add(
          ReadingPart(
            normStart: at,
            normEnd: after,
            sourceStart: start,
            sourceEnd: end,
            highlightable: _balanced(content.substring(start, end)),
          ),
        );
      }
    }
    return TtsReadingMap._(parts, content);
  }

  /// Source lines, skipping fenced code blocks and pipe tables.
  static List<_Block> _blocks(String content) {
    final blocks = <_Block>[];
    var offset = 0;
    var inFence = false;
    for (final line in content.split('\n')) {
      final start = offset;
      offset += line.length + 1;
      if (_fence.hasMatch(line)) {
        inFence = !inFence;
        continue;
      }
      if (inFence) continue;
      if (_tableRow.hasMatch(line)) continue;
      if (line.trim().isEmpty) continue;
      blocks.add(_Block(start, start + line.length));
    }
    return blocks;
  }

  /// The part being read at [offset] characters into the processed text,
  /// the way PerfTrack picks the range under the spoken position (or the
  /// last one that ended before it). Null when nothing matches.
  ReadingPart? partForSpokenOffset(String spoken, int offset) {
    if (parts.isEmpty) return null;
    final clamped = offset.clamp(0, spoken.length);
    final at = normalize(spoken.substring(0, clamped)).length;
    for (final part in parts) {
      if (at >= part.normStart && at < part.normEnd) return part;
    }
    ReadingPart? last;
    for (final part in parts) {
      if (part.normEnd <= at) last = part;
    }
    return last;
  }

  /// [content] with [readingMarkStart]/[readingMarkEnd] around the current
  /// sentence, drawn by [ReadingMarkMd], or null when the sentence can't be
  /// marked safely (the caller keeps the plain render).
  String? decoratedContent(ReadingPart part) {
    if (!part.highlightable) return null;
    var end = part.sourceEnd;
    while (end > part.sourceStart && _isSpace(_content[end - 1])) {
      end--;
    }
    var start = part.sourceStart;
    while (start < end && _isSpace(_content[start])) {
      start++;
    }
    if (start >= end) return null;
    final slice = _content.substring(start, end);
    if (slice.isEmpty) return null;
    // Leading markdown (list markers, quote bars) stays outside the wrap.
    final marker = RegExp(
      r'^(?:\s*(?:[-*+]|\d+\.|>))+\s*',
    ).matchAsPrefix(slice);
    final wrapFrom = start + (marker?.end ?? 0);
    return '${_content.substring(0, wrapFrom)}'
        '$readingMarkStart${_content.substring(wrapFrom, end)}$readingMarkEnd'
        '${_content.substring(end)}';
  }

  static bool _isSpace(String char) => char.trim().isEmpty;
}

/// The reading position in the processed text from [TtsState]-like fields.
/// Engines with native word progress report [spokenCharOffset]; chunked
/// engines (Piper/Kitten/AEC3) fall back to the start of the current piece.
int readingOffsetOf({
  required List<String> chunks,
  required int currentChunkIndex,
  required int spokenCharOffset,
}) {
  if (spokenCharOffset >= 0) return spokenCharOffset;
  if (chunks.isEmpty || currentChunkIndex < 0) return 0;
  var offset = 0;
  for (var i = 0; i < currentChunkIndex && i < chunks.length; i++) {
    offset += chunks[i].length;
  }
  return offset;
}
