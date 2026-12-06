// Pure tests for the read-aloud sentence map (t87 E).

import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/tts/utils/tts_reading.dart';
import 'package:localmind/features/tts/utils/tts_text_processor.dart';

void main() {
  group('TtsReadingMap', () {
    test('matches sentences into the processed text in order', () {
      const content = 'Hello there. Second sentence here! Third one last.';
      final map = TtsReadingMap.build(content: content, spoken: content);
      expect(map.parts, hasLength(3));
      expect(map.parts.first.normStart, 0);
      // Offsets advance monotonically.
      expect(
        map.parts[1].normStart,
        greaterThanOrEqualTo(map.parts.first.normEnd),
      );
      expect(
        map.parts[2].normStart,
        greaterThanOrEqualTo(map.parts[1].normEnd),
      );
    });

    test('partForSpokenOffset walks through the reply', () {
      const content = 'Alpha. Bravo. Charlie.';
      final map = TtsReadingMap.build(content: content, spoken: content);
      expect(map.parts, hasLength(3));
      expect(map.partForSpokenOffset(content, 0)!.sourceStart, 0);
      final first = map.parts.first;
      final second = map.parts[1];
      expect(
        map.partForSpokenOffset(content, first.normStart)!.normStart,
        first.normStart,
      );
      expect(
        map.partForSpokenOffset(content, second.normStart)!.normStart,
        second.normStart,
      );
    });

    test('matches when markdown was stripped for speech', () {
      const content = 'Use **bold** words here. Then the rest.';
      const spoken = 'Use bold words here. Then the rest.';
      final map = TtsReadingMap.build(content: content, spoken: spoken);
      expect(map.parts, hasLength(2));
      // Closed markdown inside a sentence doesn't stop the highlight.
      expect(map.parts.first.highlightable, isTrue);
      expect(map.parts.last.highlightable, isTrue);
    });

    test('code blocks and tables are never part of the reading', () {
      const content =
          'Intro line.\n'
          '```\n'
          'code that is not spoken\n'
          '```\n'
          '| a | b |\n'
          '| - | - |\n'
          'Outro line.';
      const spoken = 'Intro line. Outro line.';
      final map = TtsReadingMap.build(content: content, spoken: spoken);
      expect(map.parts, hasLength(2));
      expect(
        content.substring(
          map.parts.first.sourceStart,
          map.parts.first.sourceEnd,
        ),
        'Intro line.',
      );
      expect(
        content.substring(map.parts.last.sourceStart, map.parts.last.sourceEnd),
        'Outro line.',
      );
    });

    test('decoratedContent wraps the chosen sentence only', () {
      const content = 'First one. Second one.';
      final map = TtsReadingMap.build(content: content, spoken: content);
      final decorated = map.decoratedContent(map.parts.last);
      expect(
        decorated,
        'First one. ${readingMarkStart}Second one.$readingMarkEnd',
      );
    });

    test('a sentence with closed markdown is marked (bold, code, links)', () {
      const content =
          'Has **bold** and `code` and [a link](https://example). Next.';
      final map = TtsReadingMap.build(
        content: content,
        spoken: 'Has bold and code and a link. Next.',
      );
      expect(
        map.decoratedContent(map.parts.first),
        '${readingMarkStart}Has **bold** and `code` and [a link](https://example).'
        '$readingMarkEnd Next.',
      );
    });

    test('a sentence that would split markdown is left unmarked', () {
      const content = '**Bold one. Bold two.** After.';
      final map = TtsReadingMap.build(
        content: content,
        spoken: 'Bold one. Bold two. After.',
      );
      // "**Bold one." opens a bold its sentence doesn't close.
      expect(map.decoratedContent(map.parts.first), isNull);
    });

    test('list markers stay outside the highlight wrap', () {
      const content = '- Item one. Item two.';
      final map = TtsReadingMap.build(
        content: content,
        spoken: 'Item one. Item two.',
      );
      final decorated = map.decoratedContent(map.parts.first);
      expect(
        decorated,
        '- ${readingMarkStart}Item one.$readingMarkEnd Item two.',
      );
    });
  });

  group('readingOffsetOf', () {
    test('prefers the engine-reported offset', () {
      expect(
        readingOffsetOf(
          chunks: const ['a', 'bb'],
          currentChunkIndex: 1,
          spokenCharOffset: 5,
        ),
        5,
      );
    });

    test('falls back to the start of the current chunk', () {
      expect(
        readingOffsetOf(
          chunks: const ['aaa', 'bb', 'c'],
          currentChunkIndex: 2,
          spokenCharOffset: -1,
        ),
        5,
      );
    });
  });

  test('Chinese and mixed replies (t93): the spoken position finds its '
      'sentence through full-width punctuation and markdown', () {
    const content = '今天天气很好。We go to the **park** today！\n\n- 明天下雨吗？要带伞。';
    final spoken = TtsTextProcessor.process(content, stripMarkdown: true);
    final map = TtsReadingMap.build(content: content, spoken: spoken);
    String at(String inSpoken) {
      final part = map.partForSpokenOffset(spoken, spoken.indexOf(inSpoken))!;
      return content.substring(part.sourceStart, part.sourceEnd).trim();
    }

    expect(map.parts, hasLength(4));
    expect(at('天气'), '今天天气很好。');
    expect(at('park'), 'We go to the **park** today！');
    expect(at('下雨'), '- 明天下雨吗？');
    expect(at('带伞'), '要带伞。');
  });
}
