import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../../../core/logger/app_logger.dart';
import '../../chat/data/tools/image/ort_ffi.dart';

/// Silero VAD (the sherpa-onnx export: inputs x [1, 512], h and c [2, 1, 64];
/// outputs prob [1, 1], new_h, new_c) on 512-sample blocks of 16 kHz audio.
class SileroVad {
  SileroVad(this._session);

  /// Loads the model bytes (assets/models/vad/silero_vad.onnx).
  factory SileroVad.fromBytes(Uint8List model, {String? libraryPath}) =>
      SileroVad(OrtSession.create(model, libraryPath: libraryPath, threads: 1));

  static const blockSamples = 512;
  final OrtSession _session;
  Float32List _h = Float32List(128), _c = Float32List(128);

  /// Speech probability of one block (floats in -1..1).
  double prob(Float32List block) {
    final out = _session.runAll(
      {
        'x': (data: block, shape: const [1, blockSamples]),
        'h': (data: _h, shape: const [2, 1, 64]),
        'c': (data: _c, shape: const [2, 1, 64]),
      },
      const ['prob', 'new_h', 'new_c'],
    );
    _h = out['new_h']!.data;
    _c = out['new_c']!.data;
    return out['prob']!.data[0];
  }

  void reset() {
    _h = Float32List(128);
    _c = Float32List(128);
  }

  void close() => _session.close();
}

/// The speech probability and level of 20 ms frames of 16 kHz PCM, and the
/// noise floor, as PerfTrack's Vad measures them in its probe mode: p from
/// 512-sample blocks (the last one stays until the next is full), level =
/// 20·log10(rms + 1) of the int16 samples, floor = the median level of the
/// first 300 ms at >= 3 dB after a 100 ms warm-up.
class SpeechMeter {
  SpeechMeter(this._prob);

  /// Speech probability of a 512-sample block, < 0 when it can't tell.
  final double Function(Float32List block) _prob;

  static const frameMs = 20, warmupMs = 100, calMs = 300;
  static const double silentDb = 3;

  final _block = Float32List(SileroVad.blockSamples);
  int _nb = 0, _seenMs = 0;
  final _cal = <double>[];

  /// The last block's speech probability (-1 = none yet).
  double p = -1;

  /// The last frame's level, dB.
  double level = -200;

  /// The noise floor, dB (NaN until measured).
  double floor = double.nan;

  bool get calibrated => !floor.isNaN;

  /// One 20 ms frame (320 int16 samples).
  void push(Int16List frame) {
    var sum = 0.0;
    for (final s in frame) {
      sum += s * s.toDouble();
      _block[_nb++] = s / 32768.0;
      if (_nb == _block.length) {
        _nb = 0;
        final q = _prob(_block);
        if (q >= 0) p = q;
      }
    }
    level =
        20 *
        math.log(math.sqrt(frame.isEmpty ? 0 : sum / frame.length) + 1) /
        math.ln10;
    _seenMs += frameMs;
    if (floor.isNaN && _seenMs > warmupMs && level >= silentDb) {
      _cal.add(level);
      if (_cal.length == calMs ~/ frameMs) {
        final s = [..._cal]..sort();
        floor = s[s.length ~/ 2];
      }
    }
  }

  /// A new microphone or route: measure the floor again.
  void recalibrate() {
    floor = double.nan;
    _cal.clear();
    _seenMs = 0;
  }
}

/// Little-endian PCM16 bytes as int16 samples.
Int16List pcm16(Uint8List bytes) {
  final out = Int16List(bytes.length ~/ 2);
  final view = ByteData.sublistView(bytes);
  for (var i = 0; i < out.length; i++) {
    out[i] = view.getInt16(i * 2, Endian.little);
  }
  return out;
}

SileroVad? _silero;
bool _sileroFailed = false;

/// The app's Silero VAD (assets/models/vad/silero_vad.onnx), reset, as a
/// block -> probability function; null when ONNX Runtime can't run it.
/// Talk-over and Whisper dictation share it (never at the same time).
Future<double Function(Float32List block)?> loadSileroProb() async {
  if (_sileroFailed) return null;
  try {
    if (_silero == null) {
      final data = await rootBundle.load('assets/models/vad/silero_vad.onnx');
      _silero ??= SileroVad.fromBytes(data.buffer.asUint8List());
    }
  } catch (e) {
    _sileroFailed = true;
    Log.warning('Silero VAD failed to load: $e');
    return null;
  }
  final vad = _silero!..reset();
  return vad.prob;
}
