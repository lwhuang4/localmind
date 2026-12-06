// PerfTrack tests/android/TextFixTest.java (the repetition parts), ported.
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/stt/whisper/t2s.dart';
import 'package:localmind/features/stt/whisper/text_fix.dart';

void main() {
  test('75x "Sand it." -> once, dropped words counted', () {
    final loop = StringBuffer('What is that? I just had a');
    for (var i = 0; i < 75; i++) {
      loop.write(' Sand it.');
    }
    final r = [0];
    expect(
      TextFix.collapse(loop.toString(), r),
      'What is that? I just had a Sand it.',
    );
    expect(r[0], 148);
  });

  test('runs keep their last copy; twice is left alone', () {
    expect(TextFix.collapse('send it, send it, send it, send it.'), 'send it.');
    expect(TextFix.collapse('Send it. Send it. Send it.'), 'Send it.');
    expect(TextFix.collapse('very very good'), 'very very good');
    expect(TextFix.collapse('no no no no no'), 'no');
    expect(
      TextFix.collapse(
        'the GPU is at the GPU is at the GPU is at the GPU is at 80 %',
      ),
      'the GPU is at 80 %',
    );
    const normal =
        'Restart the server, then check the GPU memory and the logs.';
    final r = [0];
    expect(TextFix.collapse(normal, r), normal);
    expect(r[0], 0);
    expect(TextFix.collapse(''), '');
    expect(TextFix.collapse(null), '');
    expect(TextFix.collapse('... ... ... ... ok'), '... ... ... ... ok');
  });

  test('CJK loops by characters, coverage and the cap', () {
    expect(TextFix.collapse('改成自動模式,改成自動模式,改成自動模式'), '改成自動模式');
    expect(TextFix.collapse('谢谢谢谢'), '谢谢谢谢');
    expect(TextFix.collapse('好的好的'), '好的好的');
    expect(TextFix.collapse('打开文件。打开文件。'), '打开文件。');
    expect(TextFix.coverage('改成自動模式,改成自動模式,改成自動模式'), greaterThan(0.6));
    expect(TextFix.coverage('请打开文件'), 0);
    expect(TextFix.capCjk('一二三四五六七八九十一二三四五六七八九十一二三四五六七八九十', 1.0, 8).length, 16);
  });

  test('clean, prompt, audio window, threads', () {
    expect(TextFix.clean(' [BLANK_AUDIO] '), '');
    expect(TextFix.clean('(music) Hello *laughs* there'), 'Hello there');
    expect(TextFix.clean('...'), '');
    expect(TextFix.prompt(' AXN,  LP9 '), 'AXN, LP9.');
    expect(TextFix.prompt('Done!'), 'Done!');
    expect(TextFix.prompt('x' * 500).length, 401);
    expect(TextFix.audioCtx(16000), 384);
    expect(TextFix.audioCtx(16000 * 10), 628);
    expect(TextFix.audioCtx(16000 * 40), 1500);
    expect(TextFix.threads(8), 6);
    expect(TextFix.threads(2), 2);
  });

  test('traditional -> simplified keeps the length', () {
    expect(toSimplified('改成自動模式'), '改成自动模式');
    expect(toSimplified('請幫我總結會議'), '请帮我总结会议');
    expect(toSimplified('Hello 你好'), 'Hello 你好');
  });

  test(
    't164: invented phrases are dropped or cut; auto-send holds on them',
    () {
      expect(TextFix.dropInvented('Thanks for watching!'), '');
      expect(TextFix.dropInvented('Subtitles by the Amara.org community'), '');
      expect(TextFix.dropInvented('谢谢观看'), '');
      expect(TextFix.dropInvented('Send it. Thanks for watching.'), 'Send it.');
      expect(TextFix.dropInvented('Thank you.'), 'Thank you.');
      expect(TextFix.dropInvented('I was watching it.'), 'I was watching it.');
      expect(TextFix.quietUnsafePhrase('Thank you.'), isTrue);
      expect(TextFix.quietUnsafePhrase('thanks'), isTrue);
      expect(TextFix.quietUnsafePhrase('...'), isTrue);
      expect(TextFix.quietUnsafePhrase('Please like and subscribe.'), isTrue);
      expect(TextFix.quietUnsafePhrase('Thank you for the summary.'), isFalse);
    },
  );
}
