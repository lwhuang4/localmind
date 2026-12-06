import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/stt/utils/dictation_reading_guard.dart';

void main() {
  late bool dictating;
  late List<String> calls;
  late DictationReadingGuard guard;

  setUp(() {
    dictating = true;
    calls = [];
    guard = DictationReadingGuard(
      isDictating: () => dictating,
      pause: () {
        calls.add('pause');
        dictating = false;
      },
      resume: () {
        calls.add('resume');
        dictating = true;
      },
    );
  });

  test('pauses while reading and resumes 700 ms after', () {
    fakeAsync((async) {
      guard.onSpeakingChanged(true);
      expect(calls, ['pause']);
      guard.onSpeakingChanged(false);
      async.elapse(const Duration(milliseconds: 600));
      expect(calls, ['pause']);
      async.elapse(const Duration(milliseconds: 200));
      expect(calls, ['pause', 'resume']);
    });
  });

  test('a new reading before the resume keeps it paused', () {
    fakeAsync((async) {
      guard.onSpeakingChanged(true);
      guard.onSpeakingChanged(false);
      async.elapse(const Duration(milliseconds: 300));
      guard.onSpeakingChanged(true);
      async.elapse(const Duration(seconds: 2));
      expect(calls, ['pause']);
      guard.onSpeakingChanged(false);
      async.elapse(const Duration(seconds: 1));
      expect(calls, ['pause', 'resume']);
    });
  });

  test('not dictating: reading changes nothing', () {
    fakeAsync((async) {
      dictating = false;
      guard.onSpeakingChanged(true);
      guard.onSpeakingChanged(false);
      async.elapse(const Duration(seconds: 1));
      expect(calls, isEmpty);
    });
  });

  test('the user tapping the mic cancels the resume', () {
    fakeAsync((async) {
      guard.onSpeakingChanged(true);
      guard.onSpeakingChanged(false);
      guard.cancel();
      async.elapse(const Duration(seconds: 1));
      expect(calls, ['pause']);
    });
  });
}
