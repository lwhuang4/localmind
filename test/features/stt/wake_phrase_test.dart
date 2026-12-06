import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/stt/utils/wake_phrase.dart';

void main() {
  final vocab = BpeVocab.parse(
    File('assets/models/kws/bpe.vocab').readAsStringSync(),
  );

  test('BPE pieces match SentencePiece (bpe.model) exactly', () {
    // Expected pieces from sentencepiece 0.2 encode_as_pieces on the
    // model's bpe.model.
    const cases = [
      ("HEY MIND", "▁HE Y ▁MIN D"),
      ("HEY LOCAL MIND", "▁HE Y ▁LO C AL ▁MIN D"),
      ("OKAY LIWEI", "▁OKAY ▁LI W E I"),
      ("HEY JARVIS", "▁HE Y ▁JA R VI S"),
      ("COMPUTER", "▁COMP U TER"),
      ("HELLO THERE FRIEND", "▁HE LL O ▁THERE ▁FRIEND"),
      ("DON'T STOP", "▁DON ' T ▁ST O P"),
      ("HEY Z", "▁HE Y ▁ Z"),
      ("HEY COPILOT", "▁HE Y ▁CO P IL O T"),
      ("WAKE UP BUDDY", "▁WA KE ▁UP ▁BU D D Y"),
      ("QUIZZICAL XYLOPHONE", "▁QU I Z Z ICAL ▁ X Y LO PH ONE"),
      ("JUMPING JACK", "▁JU M P ING ▁JA CK"),
      ("SAMANTHA", "▁SA MAN TH A"),
      ("HEY PERFTRACK", "▁HE Y ▁PER F T RA CK"),
      ("OPEN THE POD BAY DOORS", "▁O P EN ▁THE ▁PO D ▁BA Y ▁DO OR S"),
      ("LISTEN UP", "▁LI S T EN ▁UP"),
      ("YO ROBOT", "▁ Y O ▁RO B O T"),
      ("HEY ASSISTANT", "▁HE Y ▁AS S IST ANT"),
      ("GOOD MORNING", "▁GOOD ▁MO R N ING"),
      ("HI THERE", "▁HI ▁THERE"),
      ("EXCUSE ME", "▁EX C U SE ▁ME"),
      ("ATTENTION PLEASE", "▁AT T ENT ION ▁P LE AS E"),
      ("MARVIN", "▁MAR VI N"),
      ("HEY BUDDY", "▁HE Y ▁BU D D Y"),
      ("OKAY COMPUTER", "▁OKAY ▁COMP U TER"),
      ("WHAT'S UP", "▁WHAT ' S ▁UP"),
      ("ZZZ", "▁ Z Z Z"),
      ("AAAA BBBB", "▁A A A A ▁B B B B"),
      ("HEY QWERTY", "▁HE Y ▁ Q W ER TY"),
      ("LOCALMIND", "▁LO C AL M IN D"),
    ];
    for (final (text, pieces) in cases) {
      expect(bpeEncode(text, vocab).join(' '), pieces, reason: text);
    }
  });

  test('the default phrase is fine and gives the bench keyword line', () {
    final c = checkWakePhrase('  Hey   Mind ', vocab);
    expect(c.ok, isTrue);
    expect(c.phrase, 'hey mind');
    expect(wakeKeywordLine(c), '▁HE Y ▁MIN D @hey_mind');
    expect(
      wakeKeywordLine(checkWakePhrase('hey local mind', vocab)),
      '▁HE Y ▁LO C AL ▁MIN D @hey_local_mind',
    );
  });

  test('phrases that cannot work are refused with a reason', () {
    String? why(String p) => checkWakePhrase(p, vocab).error;
    expect(why(''), contains('Type a wake phrase'));
    expect(why('你好'), contains('English letters'));
    expect(why('hey 2'), contains('English letters'));
    expect(why('ok google'), contains('another assistant'));
    expect(why('hello'), contains('too often'));
    expect(why('and the'), contains('too common'));
    expect(why('marvin'), contains('too short'));
    expect(why('one two three four five six'), contains('at most 5 words'));
    expect(why('hey jarvis'), isNull);
    expect(why("what's up buddy"), isNull);
  });

  test('sensitivity maps to PerfTrack thresholds', () {
    expect(wakeThreshold('low'), 0.40);
    expect(wakeThreshold('normal'), 0.25);
    expect(wakeThreshold('high'), 0.15);
    expect(wakeThreshold('other'), 0.25);
  });
}
