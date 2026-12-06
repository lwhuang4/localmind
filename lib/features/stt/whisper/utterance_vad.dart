import 'dart:typed_data';

/// Cuts the microphone into utterances by speech probability (PerfTrack
/// Vad.java, its Silero path): an utterance starts when p >= [startP] for 4
/// frames (80 ms; 500 ms before that are kept) and ends after [pauseMs] with
/// p < 0.35; at 30 s it is cut at its quietest 300 ms of the last 3 s and
/// the rest goes on. Clicks, coughs and noise (under 300 ms, under 200 ms
/// voiced or under 30 % voiced) are not sent.
class UtteranceVad {
  UtteranceVad({int pauseMs = pauseCapMs, this.startP = 0.5})
    : pauseMs = pauseMs.clamp(300, 10000);

  /// PerfTrack WhisperRec caps the pause at 700 ms.
  static const pauseCapMs = 700;
  static const frameMs = 20, maxMs = 30000, prerollMs = 500;
  static const minMs = 300, minVoicedMs = 200, recentMs = 3000;
  static const double endP = 0.35, minVoicedRatio = 0.3;

  final int pauseMs;
  final double startP;

  final _pre = <Int16List>[];
  final _preLv = <double>[];
  List<Int16List>? _utt;
  final _lv = <double>[];
  int _loud = 0, _silent = 0, _ms = 0, _voiced = 0;

  /// Why the last utterance ended and whether it was sent (for the log).
  String lastEnd = '', lastDecision = '';
  int lastSpeechMs = 0, lastVoicedMs = 0;

  bool get speaking => _utt != null;

  /// ms of the utterance going on (0 when none).
  int get speakingMs => _utt == null ? 0 : _ms;

  /// One 20 ms frame with its speech probability [p] and level (dB). Returns
  /// a finished utterance worth sending (16 kHz samples), or null.
  Int16List? push(Int16List frame, double p, double level) {
    final utt = _utt;
    if (utt == null) {
      _pre.add(frame);
      _preLv.add(level);
      while (_pre.length > prerollMs ~/ frameMs) {
        _pre.removeAt(0);
        _preLv.removeAt(0);
      }
      _loud = p >= startP ? _loud + 1 : 0;
      if (_loud >= 4) {
        _utt = [..._pre];
        _lv
          ..clear()
          ..addAll(_preLv);
        _ms = _pre.length * frameMs;
        _voiced = _loud * frameMs;
        _pre.clear();
        _preLv.clear();
        _silent = 0;
      }
      return null;
    }
    utt.add(frame);
    _lv.add(level);
    _ms += frameMs;
    if (p < endP) {
      _silent += frameMs;
    } else {
      _silent = 0;
      _voiced += frameMs;
    }
    if (_silent >= pauseMs) {
      _loud = 0;
      return _finish('a $_silent ms pause');
    }
    if (_ms >= maxMs) return _capCut();
    return null;
  }

  /// The utterance so far (for live words), or null.
  Int16List? snapshot() => _utt == null ? null : _join(_utt!);

  /// The utterance in progress (at Stop), or null when not worth sending.
  Int16List? flush() => _utt == null ? null : _finish('Stop');

  Int16List? _finish(String why) {
    final samples = _join(_utt!);
    lastSpeechMs = _ms - _silent < 0 ? 0 : _ms - _silent;
    lastVoicedMs = _voiced;
    lastEnd = why;
    _utt = null;
    _loud = 0;
    final worth =
        lastSpeechMs >= minMs &&
        _voiced >= minVoicedMs &&
        _voiced >= minVoicedRatio * lastSpeechMs;
    lastDecision = worth
        ? 'sent'
        : lastSpeechMs < minMs || _voiced < minVoicedMs
        ? 'not sent: too short'
        : 'not sent: too little voice';
    return worth ? samples : null;
  }

  Int16List _capCut() {
    final utt = _utt!;
    final nF = _lv.length;
    final from = nF - recentMs ~/ frameMs < 0 ? 0 : nF - recentMs ~/ frameMs;
    var best = nF - 1;
    var bestSum = double.infinity;
    for (var s = from; s + 15 <= nF; s++) {
      var a = 0.0;
      for (var i = 0; i < 15; i++) {
        a += _lv[s + i];
      }
      if (a < bestSum) {
        bestSum = a;
        best = s + 7;
      }
    }
    final cut = best.clamp(0, utt.length);
    final head = _join(utt.sublist(0, cut));
    final keepMs = _ms - cut * frameMs;
    lastSpeechMs = _ms - keepMs;
    lastVoicedMs = _voiced - keepMs < 0 ? 0 : _voiced - keepMs;
    lastEnd = 'the 30 s cap';
    lastDecision = 'sent';
    _utt = utt.sublist(cut);
    final rest = _lv.sublist(cut.clamp(0, nF));
    _lv
      ..clear()
      ..addAll(rest);
    _ms = keepMs;
    if (_voiced > keepMs) _voiced = keepMs;
    _silent = 0;
    return head;
  }

  static Int16List _join(List<Int16List> frames) {
    final out = Int16List(frames.fold(0, (n, f) => n + f.length));
    var o = 0;
    for (final f in frames) {
      out.setAll(o, f);
      o += f.length;
    }
    return out;
  }
}
