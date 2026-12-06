import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/stt/utils/dictation_text.dart';

TextEditingValue _at(String text, int cursor) => TextEditingValue(
  text: text,
  selection: TextSelection.collapsed(offset: cursor),
);

void main() {
  group('spoken punctuation', () {
    test('marks, spacing and capitals', () {
      expect(
        applySpokenPunctuation(
          'hello comma world period how are you question mark',
        ),
        'hello, world. How are you?',
      );
      expect(applySpokenPunctuation('first new line second'), 'first\nSecond');
      expect(applySpokenPunctuation('a new paragraph b'), 'a\n\nB');
      expect(applySpokenPunctuation('wow exclamation point'), 'wow!');
      expect(applySpokenPunctuation('note colon buy milk'), 'note: buy milk');
    });

    test('only whole words', () {
      expect(
        applySpokenPunctuation('a comma-separated list'),
        'a comma-separated list',
      );
      expect(applySpokenPunctuation('periodic table'), 'periodic table');
      expect(applySpokenPunctuation('3.5 litres'), '3.5 litres');
    });
  });

  group('DictationSnapshot', () {
    test('inserts at the cursor with a space and keeps the tail', () {
      final snap = DictationSnapshot.of(_at('Hello world', 5));
      final v = snap.apply('there', isFinal: true);
      expect(v.text, 'Hello there world');
      expect(v.selection.baseOffset, 'Hello there'.length);
      // A final result that would touch the tail gets a space before it.
      final w = DictationSnapshot.of(_at('ab', 1)).apply('x', isFinal: true);
      expect(w.text, 'a x b');
    });

    test('an empty box starts with a capital', () {
      final v = const DictationSnapshot('', '').apply('hello comma you');
      expect(v.text, 'Hello, you');
      expect(v.selection.baseOffset, v.text.length);
    });

    test('a partial result does not add the tail space', () {
      final v = DictationSnapshot.of(_at('ab', 1)).apply('x');
      expect(v.text, 'a xb');
    });

    test('after a sentence end the words start with a capital', () {
      final v = DictationSnapshot.of(_at('Done.', 5)).apply('next one');
      expect(v.text, 'Done. Next one');
    });

    test('punctuation sticks to the text before it', () {
      final v = DictationSnapshot.of(_at('Hi', 2)).apply('comma bob');
      expect(v.text, 'Hi, bob');
    });

    test('no words leaves the box as it was', () {
      final v = DictationSnapshot.of(_at('abc', 1)).apply('  ');
      expect(v.text, 'abc');
      expect(v.selection.baseOffset, 1);
    });
  });

  group('voice commands', () {
    test('send at the end, trailing punctuation allowed', () {
      final m = matchVoiceCommand('Hello there, send it.')!;
      expect(m.command, VoiceCommand.send);
      expect(m.text, 'Hello there');
      expect(matchVoiceCommand('send it send it')!.text, '');
      expect(matchVoiceCommand('你好发送')!.text, '你好');
    });

    test('stop keeps the text; clear empties it', () {
      final stop = matchVoiceCommand('draft text stop listening')!;
      expect(stop.command, VoiceCommand.stop);
      expect(stop.text, 'draft text');
      final clear = matchVoiceCommand('whatever. Clear everything!')!;
      expect(clear.command, VoiceCommand.clear);
      expect(clear.text, '');
      expect(matchVoiceCommand('clear all')!.command, VoiceCommand.clear);
    });

    test('not in the middle, not inside a word', () {
      expect(matchVoiceCommand('send it to bob'), isNull);
      expect(matchVoiceCommand('please resend it'), isNull);
      expect(matchVoiceCommand('hello'), isNull);
    });
  });
}
