import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/stt/utils/auto_send_timer.dart';

void main() {
  late int sends;
  late bool blocked;
  late AutoSendTimer timer;

  setUp(() {
    sends = 0;
    blocked = false;
    timer = AutoSendTimer(
      onSend: () => sends++,
      onChanged: () {},
      isBlocked: () => blocked,
    );
  });

  test('sends once after the delay', () {
    fakeAsync((async) {
      timer.arm(const Duration(seconds: 2));
      expect(timer.secondsLeft, 2);
      async.elapse(const Duration(milliseconds: 1000));
      expect(timer.secondsLeft, 1);
      expect(sends, 0);
      async.elapse(const Duration(milliseconds: 1000));
      expect(sends, 1);
      expect(timer.isArmed, isFalse);
      async.elapse(const Duration(seconds: 5));
      expect(sends, 1);
    });
  });

  test('cancel keeps it from sending; arm restarts the count', () {
    fakeAsync((async) {
      timer.arm(const Duration(seconds: 2));
      async.elapse(const Duration(milliseconds: 1400));
      timer.arm(const Duration(seconds: 2));
      async.elapse(const Duration(milliseconds: 1400));
      expect(sends, 0);
      timer.cancel();
      async.elapse(const Duration(seconds: 5));
      expect(sends, 0);
    });
  });

  test('waits while blocked, then continues', () {
    fakeAsync((async) {
      timer.arm(const Duration(seconds: 1));
      blocked = true;
      async.elapse(const Duration(seconds: 10));
      expect(sends, 0);
      expect(timer.blocked, isTrue);
      blocked = false;
      async.elapse(const Duration(seconds: 1));
      expect(sends, 1);
    });
  });
}
