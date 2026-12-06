import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/tts/utils/stream_reading.dart';

/// Feeds [chunks] as a growing reply; what each step releases.
List<String?> feed(StreamReadingCutter c, List<String> chunks) {
  var content = '';
  return [for (final chunk in chunks) c.take(content += chunk)];
}

void main() {
  test('complete sentences go as soon as they end, in order', () {
    final c = StreamReadingCutter();
    expect(
      feed(c, ['The capital', ' is Paris.', ' It sits', ' on the Seine. B']),
      [
        null,
        null, // "Paris." isn't followed by anything yet
        'The capital is Paris.',
        ' It sits on the Seine.',
      ],
    );
    expect(
      c.flush('The capital is Paris. It sits on the Seine. Bon voyage!'),
      ' Bon voyage!',
    );
  });

  test('Chinese sentence ends need no space', () {
    final c = StreamReadingCutter();
    expect(feed(c, ['你好。', '今天']), ['你好。', null]);
  });

  test('a code block is held until it closes, then goes whole', () {
    final c = StreamReadingCutter();
    expect(
      feed(c, [
        'Run this:\n',
        '```dart\nprint("a. b. c.");\n',
        'more();\n',
        '```\n',
        'Done. ',
      ]),
      [
        'Run this:\n',
        null,
        null,
        '```dart\nprint("a. b. c.");\nmore();\n```\n',
        'Done.',
      ],
    );
  });

  test('a table goes only when it has ended', () {
    final c = StreamReadingCutter();
    expect(
      feed(c, [
        'Here:\n',
        '| a. | b. |\n',
        '|---|---|\n',
        '| 1 | 2 |\n',
        'After. ',
      ]),
      [
        'Here:\n',
        null,
        null,
        null,
        '| a. | b. |\n|---|---|\n| 1 | 2 |\nAfter.',
      ],
    );
  });

  test('an open think block is never read', () {
    final c = StreamReadingCutter();
    expect(feed(c, ['<think>Let me see. Hmm.', ' Ok.</think>\n', 'Answer. ']), [
      null,
      null,
      'Answer.',
    ]);
  });

  test('flush after a final reply that dropped a prefix', () {
    final c = StreamReadingCutter();
    feed(c, ['Intro. Body. ', 'Tail']);
    // The final text lost its first part; the rest is found after "Body."
    expect(c.flush('Body. Tail end.'), ' Tail end.');
  });

  test('nothing is taken twice', () {
    final c = StreamReadingCutter();
    expect(feed(c, ['One. ', 'Two. ']), ['One.', ' Two.']);
    expect(c.take('One. Two. '), isNull);
    expect(c.flush('One. Two. '), '');
  });

  test('Chinese: cut at 。！？ (full width), never at ，', () {
    final c = StreamReadingCutter();
    expect(c.take('你好，今天'), isNull);
    expect(c.take('你好，今天天气很好！我们去'), '你好，今天天气很好！');
    expect(c.take('你好，今天天气很好！我们去公园吗？OK'), '我们去公园吗？');
    expect(c.flush('你好，今天天气很好！我们去公园吗？OK'), 'OK');
  });
}
