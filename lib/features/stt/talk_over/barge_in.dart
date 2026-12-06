import 'dart:collection';
import 'dart:math' as math;

/// When the user's voice over a reading stops it (talk-over with the
/// "built-in" echo canceller). A port of PerfTrack's BargeIn.java (t197,
/// t270, #527 review, t290), same constants. The reading's own echo through
/// the echo canceller is speech too, so a barge-in needs speech held
/// [holdMs] and [marginDb] (12 dB on Bluetooth) over the echo's running
/// maximum, each frame counted [lagMs] late; or, over an echo that never
/// sounded like speech, confident speech [speechHoldMs] in a row [floorDb]
/// over the noise floor ([speechAfterMs] into the reading). Never in the
/// first [afterMs].
class BargeIn {
  BargeIn({required bool bluetooth})
    : margin = bluetooth ? marginBtDb : marginDb;

  static const frameMs = 20,
      afterMs = 500,
      holdMs = 250,
      lagMs = 300,
      windowMs = 500,
      strongAfterMs = 2500;
  static const double marginDb = 6, marginBtDb = 12, strongDb = 4;
  static const speechAfterMs = 5000, speechHoldMs = 500;
  static const double echoPMax = 0.3, voiceP = 0.9, floorDb = 6;

  final double margin;
  final _lag = Queue<double>();
  double _echo = -200;
  int _readMs = 0, _voiceMs = 0;
  final _win = List<bool>.filled(windowMs ~/ frameMs, false);
  int _wi = 0, _wn = 0;
  final _pend =
      Queue<
        List<double>
      >(); // {ms, level, p}: voice not yet known to be the user's
  int _lastV = -(1 << 30);
  bool _turn = false; // the user's speech that barged in, still going
  double _echoP = -1; // the echo's speech p (max, lagMs late)
  final _lagP = Queue<double>();
  int _pMs = 0; // confident speech in a row, ms

  /// The last barge-in came from the speech path.
  bool bySpeech = false;
  int _offAt = -1;
  double _offP = 0;

  /// One 20 ms frame of a reading: its speech probability [p], level [level]
  /// (dB), the start threshold [startP] and the noise floor [floor] (dB; NaN =
  /// not known: no speech path). True = the user talks over it now.
  bool frame(
    double p,
    double level,
    double startP, [
    double floor = double.nan,
  ]) {
    _readMs += frameMs;
    if (_readMs <= afterMs) {
      _echo = math.max(_echo, level);
      _echoP = math.max(_echoP, p);
      _offCheck();
      return false;
    }
    final pv =
        !floor.isNaN &&
        _readMs > speechAfterMs &&
        _echoP < echoPMax &&
        p >= voiceP &&
        level >= floor + floorDb;
    _pMs = pv ? _pMs + frameMs : 0;
    final v = p >= startP && level >= _echo + margin;
    final strong =
        v && _readMs > strongAfterMs && level >= _echo + margin + strongDb;
    if (v) _lastV = _readMs;
    if (pv) _lastV = _readMs;
    final user = v || pv || (p >= startP && _readMs - _lastV < windowMs);
    if (_turn && _readMs - _lastV >= windowMs) _turn = false;
    _voiceMs = v ? _voiceMs + frameMs : 0;
    if (_win[_wi]) _wn--;
    _win[_wi] = strong;
    if (strong) _wn++;
    _wi = (_wi + 1) % _win.length;
    if (user && !_turn) _pend.addLast([_readMs.toDouble(), level, p]);
    _lag.addLast(user ? double.nan : level);
    if (_lag.length > lagMs ~/ frameMs) {
      final x = _lag.removeFirst();
      if (!x.isNaN) _echo = math.max(_echo, x);
    }
    _lagP.addLast(user ? double.nan : p);
    if (_lagP.length > lagMs ~/ frameMs) {
      final x = _lagP.removeFirst();
      if (!x.isNaN) _echoP = math.max(_echoP, x);
    }
    // Voice that brought no barge-in within windowMs was the echo after all.
    while (_pend.isNotEmpty && _pend.first[0] <= _readMs - windowMs) {
      final x = _pend.removeFirst();
      _echo = math.max(_echo, x[1]);
      _echoP = math.max(_echoP, x[2]);
    }
    _offCheck();
    final speech = _pMs >= speechHoldMs;
    if (_voiceMs >= holdMs || _wn * frameMs >= holdMs || speech) {
      bySpeech = speech && _voiceMs < holdMs && _wn * frameMs < holdMs;
      _pMs = 0;
      _win.fillRange(0, _win.length, false);
      _wn = 0;
      _voiceMs = 0;
      _pend.clear(); // the user's own voice never raises the echo's bar
      _turn = true;
      return true;
    }
    return false;
  }

  void _offCheck() {
    if (_offAt < 0 && _echoP >= echoPMax) {
      _offAt = _readMs;
      _offP = _echoP;
    }
  }

  double get echoDb => _echo;
  double get echoP => _echoP;
  int get readMs => _readMs;

  /// Ms into the reading its echo first sounded like speech, else -1.
  int get speechOffAt => _offAt;
  double get speechOffP => _offP;
  int get voiceMs => _voiceMs;
}
