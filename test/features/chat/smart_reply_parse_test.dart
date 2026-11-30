import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/chat/data/smart_reply_service.dart';

void main() {
  test('reads a JSON array, also in a code fence or with text around it', () {
    const expected = ['Yes, sleep apnea notifications', 'How accurate is it?'];
    for (final reply in [
      '["Yes, sleep apnea notifications", "How accurate is it?"]',
      '```json\n["Yes, sleep apnea notifications", "How accurate is it?"]\n```',
      'Here you go:\n["Yes, sleep apnea notifications", "How accurate is it?"] Hope it helps',
    ]) {
      expect(parseSmartReplySuggestions(reply), expected, reason: reply);
    }
  });

  test('keeps the complete strings of a cut-off array, never raw JSON', () {
    expect(
      parseSmartReplySuggestions(
        '["Yes, sleep apnea notifications", "How does it track REM',
      ),
      ['Yes, sleep apnea notifications'],
    );
    expect(parseSmartReplySuggestions('["How does it track'), isEmpty);
    expect(parseSmartReplySuggestions('{"suggestions": '), isEmpty);
  });

  test('still reads a plain list, at most three', () {
    expect(
      parseSmartReplySuggestions(
        '1. Tell me more\n2. "Thanks"\n- Next\n- Four',
      ),
      ['Tell me more', 'Thanks', 'Next'],
    );
  });
}
