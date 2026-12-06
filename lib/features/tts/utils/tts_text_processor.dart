/// Prepares text for text-to-speech by stripping markdown and normalizing
/// characters that engines misread (e.g. `$1` → "dollar one"). The rules
/// follow PerfTrack's read-aloud (phone/web/speak.js).
class TtsTextProcessor {
  /// Longest text read aloud; longer replies are cut at a sentence end.
  static const maxChars = 4000;

  static String process(String text, {required bool stripMarkdown}) {
    if (text.isEmpty) return text;
    var result = text;
    if (stripMarkdown) {
      result = _stripMarkdown(result);
    }
    result = _normalizeForSpeech(result);
    return capForSpeech(_endLines(result).trim());
  }

  /// [text] cut to [max] characters at the last sentence end, plus a note.
  static String capForSpeech(String text, {int max = maxChars}) {
    if (text.length <= max) return text;
    final head = text.substring(0, max);
    final ends = RegExp(r'[.!?。！？](\s|$)').allMatches(head).toList();
    final cut = ends.isNotEmpty && ends.last.start > max ~/ 2
        ? ends.last.start + 1
        : max;
    return '${text.substring(0, cut).trim()} The rest is left out.';
  }

  /// 'zh-CN' when [text] has more Chinese characters than English words.
  static String speechLanguage(String text) {
    final chinese = RegExp(r'[\u4e00-\u9fff]').allMatches(text).length;
    final english = RegExp(r'[A-Za-z]+').allMatches(text).length;
    return chinese > english ? 'zh-CN' : 'en-US';
  }

  static String _stripMarkdown(String text) {
    var s = text;
    // Fenced code blocks, also one still open at the end
    s = s.replaceAll(RegExp(r'`{3}[\s\S]*?`{3}'), 'code omitted.');
    s = s.replaceAll(RegExp(r'`{3}[\s\S]*$'), 'code omitted.');
    // Pipe tables: two or more lines that start and end with |
    s = s.replaceAll(
      RegExp(r'(?:^[ \t]*\|.*\|[ \t]*(?:\n|$)){2,}', multiLine: true),
      'table omitted.\n',
    );
    // HTML comments and tags
    s = s.replaceAll(RegExp(r'<!--[\s\S]*?-->'), ' ');
    s = s.replaceAll(RegExp(r'</?[a-zA-Z][^>\n]*>'), ' ');
    // Inline code
    s = s.replaceAllMapped(RegExp(r'`([^`]+)`'), (m) => m.group(1) ?? '');
    // Images ![alt](url)
    s = s.replaceAllMapped(
      RegExp(r'!\[([^\]]*)\]\([^)]*\)'),
      (m) => m.group(1)?.isNotEmpty == true ? m.group(1)! : ' ',
    );
    // Links [text](url)
    s = s.replaceAllMapped(
      RegExp(r'\[([^\]]+)\]\([^)]*\)'),
      (m) => m.group(1)!,
    );
    // Bare URLs
    s = s.replaceAll(RegExp(r'https?://[^\s)>\]]+'), 'link');
    // Bold / italic
    s = s.replaceAllMapped(RegExp(r'\*\*\*(.+?)\*\*\*'), (m) => m.group(1)!);
    s = s.replaceAllMapped(RegExp(r'\*\*(.+?)\*\*'), (m) => m.group(1)!);
    s = s.replaceAllMapped(RegExp(r'\*(.+?)\*'), (m) => m.group(1)!);
    s = s.replaceAllMapped(RegExp(r'__(.+?)__'), (m) => m.group(1)!);
    s = s.replaceAllMapped(RegExp(r'_(.+?)_'), (m) => m.group(1)!);
    // Headings
    s = s.replaceAll(RegExp(r'^#{1,6}\s+', multiLine: true), '');
    // Blockquote
    s = s.replaceAll(RegExp(r'^>\s?', multiLine: true), '');
    // Horizontal rules
    s = s.replaceAll(RegExp(r'^-{3,}$', multiLine: true), ' ');
    // List markers
    s = s.replaceAll(RegExp(r'^[\s]*[-*+]\s+', multiLine: true), '');
    s = s.replaceAll(RegExp(r'^[\s]*\d+\.\s+', multiLine: true), '');
    // Residual asterisks / underscores used as emphasis markers
    s = s.replaceAll('*', '').replaceAll('_', '');
    return s;
  }

  static String _normalizeForSpeech(String text) {
    var s = text;
    // HTML entities
    s = s
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&amp;', '&');
    // Emoji and pictographs
    s = s.replaceAll(
      RegExp(
        r'[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\u{FE0F}\u{200D}]',
        unicode: true,
      ),
      '',
    );
    // Ids, hashes and long numbers nobody wants read digit by digit
    s = s.replaceAll(
      RegExp(
        r'\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b',
      ),
      'an id',
    );
    s = s.replaceAll(
      RegExp(r'\b(?=[0-9a-f]*\d)(?=[0-9a-f]*[a-f])[0-9a-f]{12,}\b'),
      'a hash',
    );
    s = s.replaceAll(RegExp(r'\b\d{12,}\b'), 'a long number');
    // 3×4, 3 x 4 → "3 times 4"
    s = s.replaceAllMapped(
      RegExp(r'(\d)\s*[×x]\s*(\d)'),
      (m) => '${m[1]} times ${m[2]}',
    );
    // Arrows and bullets → a pause
    s = s.replaceAll(RegExp(r'\s*[→←⇒⟶•]\s*'), ', ');
    // `$1`, `$42` in templates → "1 dollars" not "dollar one"
    s = s.replaceAllMapped(
      RegExp(r'\$(\d+(?:\.\d+)?)'),
      (m) => '${m.group(1)} dollars',
    );
    // Lone `$` symbols (not followed by a word character, e.g. `$HOME`)
    s = s.replaceAll(RegExp(r'\$(?!\w)'), ' dollars ');
    // Collapse whitespace
    s = s.replaceAll(RegExp(r'[ \t]+'), ' ');
    s = s.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return s;
  }

  /// Every non-empty line ends with punctuation, so engines pause there.
  static String _endLines(String text) => text
      .split('\n')
      .map((line) {
        final t = line.trimRight();
        if (t.trim().isEmpty) return '';
        return RegExp(r'[.!?:;,。！？：；，]$').hasMatch(t) ? t : '$t.';
      })
      .join('\n');
}
