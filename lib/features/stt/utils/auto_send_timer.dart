import 'dart:async';

/// Counts down to an automatic send after dictation pauses.
class AutoSendTimer {
  AutoSendTimer({
    required this.onSend,
    required this.onChanged,
    required this.isBlocked,
    this.tick = const Duration(milliseconds: 200),
  });

  /// Called once when the countdown reaches zero.
  final void Function() onSend;

  /// Called whenever [isArmed], [secondsLeft] or [blocked] may have changed.
  final void Function() onChanged;

  /// While true (a reply streams or is read aloud) the countdown waits.
  final bool Function() isBlocked;
  final Duration tick;

  Timer? _timer;
  Duration _left = Duration.zero;
  bool _blocked = false;

  bool get isArmed => _timer != null;
  bool get blocked => _blocked;

  /// Whole seconds left, rounded up (2 s → "2", 1.8 s → "2").
  int get secondsLeft => (_left.inMilliseconds / 1000).ceil();

  /// Starts (or restarts) the countdown from [delay].
  void arm(Duration delay) {
    _timer?.cancel();
    _left = delay;
    _blocked = isBlocked();
    _timer = Timer.periodic(tick, _onTick);
    onChanged();
  }

  void _onTick(Timer _) {
    final blocked = isBlocked();
    if (blocked != _blocked) {
      _blocked = blocked;
      onChanged();
    }
    if (blocked) return;
    _left -= tick;
    if (_left > Duration.zero) {
      onChanged();
      return;
    }
    _stop();
    onChanged();
    onSend();
  }

  /// Stops the countdown without sending.
  void cancel() {
    if (_timer == null) return;
    _stop();
    onChanged();
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    _left = Duration.zero;
    _blocked = false;
  }

  void dispose() => _stop();
}
