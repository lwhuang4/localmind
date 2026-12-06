import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/core/services/screen_keep_awake.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'the screen stays on while any holder holds it, off after the last',
    () async {
      final calls = <bool>[];
      final s = ScreenKeepAwake(apply: (on) async => calls.add(on));

      await s.acquire('chat');
      await s.acquire('background');
      expect(calls, [true]); // only the first 0->1 transition enables

      await s.release('chat');
      expect(calls, [true]); // the background service still wants it on

      await s.release('background');
      expect(calls, [true, false]);

      await s.release('background'); // releasing again changes nothing
      expect(calls, [true, false]);
    },
  );

  test(
    'a platform error is logged, never thrown (callers don\'t await)',
    () async {
      final s = ScreenKeepAwake(
        apply: (on) async => throw StateError('no activity'),
      );
      await s.acquire('chat');
      await s.release('chat');
    },
  );
}
