import 'dart:typed_data';

import 'barge_in.dart';
import 'speech_meter.dart';

/// The talk-over engines (PerfTrack #663): the phone's own echo canceller
/// with BargeIn's echo gating, or WebRTC AEC3 fed with the reading itself.
enum TalkOverEngine { builtIn, aec3 }

/// Decides, frame by frame, when the user talks over a reading. Built-in:
/// PerfTrack WhisperRec's `barge.frame(p, level, START_P, floor)`. AEC3: the
/// audio is already cleaned, so speech (p >= 0.5) held 250 ms is enough.
class TalkOverDetector {
  TalkOverDetector({
    required this.engine,
    required bool bluetooth,
    required double Function(Float32List block) prob,
  }) : meter = SpeechMeter(prob),
       barge = BargeIn(bluetooth: bluetooth);

  static const double startP = 0.5;
  static const aec3HoldMs = 250;

  final TalkOverEngine engine;
  final SpeechMeter meter;
  final BargeIn barge;
  int _heldMs = 0;
  bool _fired = false;

  /// One 20 ms frame; true once, when the user talks over the reading.
  bool push(Int16List frame) {
    meter.push(frame);
    if (_fired) return false;
    final bool now;
    if (engine == TalkOverEngine.aec3) {
      _heldMs = meter.p >= startP ? _heldMs + SpeechMeter.frameMs : 0;
      now = _heldMs >= aec3HoldMs;
    } else {
      now = barge.frame(
        meter.p,
        meter.level,
        startP,
        meter.calibrated ? meter.floor : double.nan,
      );
    }
    if (now) _fired = true;
    return now;
  }
}
