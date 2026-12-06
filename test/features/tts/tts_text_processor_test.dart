import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/tts/utils/tts_text_processor.dart';

String speech(String s) => TtsTextProcessor.process(s, stripMarkdown: true);

/// Three backticks (written this way so this spec's code fences stay intact).
const fence = '\x60\x60\x60';

void main() {
  test('code blocks and tables are not read', () {
    expect(
      speech('Run this:\n${fence}bash\nls -la\n$fence\nDone'),
      'Run this:\ncode omitted.\nDone.',
    );
    expect(speech('Start\n${fence}dart\nvoid main'), 'Start.\ncode omitted.');
    expect(
      speech('Totals\n| a | b |\n|---|---|\n| 1 | 2 |\nEnd'),
      'Totals.\ntable omitted.\nEnd.',
    );
  });

  test('links, URLs, HTML and emoji', () {
    expect(
      speech('See [the docs](https://x.io/a) or https://y.io/b now'),
      'See the docs or link now.',
    );
    expect(speech('<b>Bold</b> <!-- note --> text 🎉👍'), 'Bold text.');
    expect(speech('Tom &amp; Jerry'), 'Tom & Jerry.');
  });

  test('ids, hashes, long numbers and times', () {
    expect(
      speech('id 123e4567-e89b-12d3-a456-426614174000 ok'),
      'id an id ok.',
    );
    expect(speech('commit 3f04c17ab12cd9e0 merged'), 'commit a hash merged.');
    expect(speech('call 123456789012 now'), 'call a long number now.');
    expect(speech('a 3×4 grid'), 'a 3 times 4 grid.');
  });

  test('every line ends with punctuation', () {
    expect(speech('# Title\n- one\n- two!'), 'Title.\none.\ntwo!');
  });

  test('long text is cut at a sentence end', () {
    final long = 'This is a sentence. ' * 300;
    final out = speech(long);
    expect(out.length, lessThan(4100));
    expect(out, endsWith('sentence. The rest is left out.'));
  });

  test('language', () {
    expect(TtsTextProcessor.speechLanguage('你好，今天天气很好'), 'zh-CN');
    expect(TtsTextProcessor.speechLanguage('Hello 你'), 'en-US');
  });
}
