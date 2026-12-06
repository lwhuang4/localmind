import 'dart:async';

/// Stops dictation while the app reads aloud and starts it again after.
class DictationReadingGuard {
  DictationReadingGuard({
    required this.isDictating,
    required this.pause,
    required this.resume,
    this.resumeDelay = const Duration(milliseconds: 700),
  });

  /// True while the user is dictating into the chat box.
  final bool Function() isDictating;

  /// Stops listening (keeps the text).
  final void Function() pause;

  /// Starts listening again.
  final void Function() resume;

  /// PerfTrack waits 700 ms so the end of the reading isn't heard.
  final Duration resumeDelay;

  bool _paused = false;
  Timer? _resumeTimer;

  /// True between a pause for reading and the resume.
  bool get pausedForReading => _paused;

  /// Call when read-aloud starts ([speaking] true) or ends (false).
  void onSpeakingChanged(bool speaking) {
    if (speaking) {
      _resumeTimer?.cancel();
      _resumeTimer = null;
      if (!_paused && isDictating()) {
        _paused = true;
        pause();
      }
      return;
    }
    if (!_paused) return;
    _resumeTimer?.cancel();
    _resumeTimer = Timer(resumeDelay, () {
      _resumeTimer = null;
      if (!_paused) return;
      _paused = false;
      resume();
    });
  }

  /// The user started or stopped dictation themselves: no automatic resume.
  void cancel() {
    _paused = false;
    _resumeTimer?.cancel();
    _resumeTimer = null;
  }

  void dispose() => cancel();
}
