import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/voice_audio_channels.dart';
import '../../../core/logger/app_logger.dart';
import 'speech_meter.dart';
import 'talk_over_detector.dart';

/// Talk-over choices (PerfTrack pt_talkover): 'auto' = while a reading
/// pauses dictation, 'on' = whenever the app reads aloud, 'off'.
const talkOverModes = ['auto', 'on', 'off'];

/// Talk-over engines (PerfTrack pt_talk_engine_app).
const talkOverEngines = ['built-in', 'aec3'];

/// Whether a reading that starts now is listened over.
bool talkOverWanted(
  String mode, {
  required bool dictating,
  required bool voiceMode,
}) => !voiceMode && (mode == 'on' || (mode == 'auto' && dictating));

/// Listens while the app reads aloud and calls [onBargeIn] when the user
/// talks over the reading (PerfTrack WhisperRec's talk-over).
class TalkOver {
  TalkOver({
    required this.onBargeIn,
    Stream<Int16List> Function(
      TalkOverEngine engine,
      void Function(bool aec, bool bluetooth) onStart,
    )?
    frames,
    Future<double Function(Float32List block)?> Function()? loadProb,
    this.startDelay = const Duration(milliseconds: 300),
  }) : _frames = frames ?? _micFrames,
       _loadProb = loadProb ?? loadSileroProb;

  final void Function() onBargeIn;
  final Stream<Int16List> Function(
    TalkOverEngine engine,
    void Function(bool aec, bool bluetooth) onStart,
  )
  _frames;
  final Future<double Function(Float32List block)?> Function() _loadProb;

  /// Lets dictation release the microphone first.
  final Duration startDelay;

  StreamSubscription<Int16List>? _sub;
  int _generation = 0;

  bool get active => _sub != null;

  /// Starts listening after [startDelay]; [engine] is asked then (the AEC3
  /// reading has started by that time, or the built-in engine is used).
  Future<void> start(TalkOverEngine Function() engine) async {
    stop();
    final generation = ++_generation;
    if (startDelay > Duration.zero) {
      await Future<void>.delayed(startDelay);
      if (generation != _generation) return;
    }
    final prob = await _loadProb();
    if (generation != _generation) return;
    if (prob == null) {
      Log.warning('Talk-over: the speech detector is unavailable');
      return;
    }
    final chosen = engine();
    TalkOverDetector? detector;
    _sub =
        _frames(chosen, (aec, bluetooth) {
          Log.info(
            'Talk-over mic: $chosen, echo canceller ${aec ? 'on' : 'off'}'
            '${bluetooth ? ', Bluetooth' : ''}',
          );
          if (!aec) {
            Log.warning(
              'Talk-over: no echo canceller ($chosen); off for this reading',
            );
            stop();
            return;
          }
          detector = TalkOverDetector(
            engine: chosen,
            bluetooth: bluetooth,
            prob: prob,
          );
        }).listen(
          (frame) {
            final d = detector;
            if (d == null || generation != _generation) return;
            if (d.push(frame)) {
              Log.info('Talk-over: the user talked over the reading');
              stop();
              onBargeIn();
            }
          },
          onError: (Object error) {
            Log.warning('Talk-over microphone: $error');
            stop();
          },
        );
  }

  void stop() {
    _generation++;
    unawaited(_sub?.cancel());
    _sub = null;
  }

  static Stream<Int16List> _micFrames(
    TalkOverEngine engine,
    void Function(bool aec, bool bluetooth) onStart,
  ) => micPcmFrames(
    engine == TalkOverEngine.aec3 ? 'aec3' : 'built-in',
    onStart: onStart,
  );
}

/// Makes the chat box's [TalkOver] (tests give it fake microphone frames).
final talkOverFactoryProvider =
    Provider<TalkOver Function(void Function() onBargeIn)>(
      (ref) =>
          (onBargeIn) => TalkOver(onBargeIn: onBargeIn),
    );
