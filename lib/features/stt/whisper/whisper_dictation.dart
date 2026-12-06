import 'dart:async';
import 'dart:typed_data';

import '../../../core/logger/app_logger.dart';
import '../talk_over/speech_meter.dart';
import 't2s.dart';
import 'text_fix.dart';
import 'utterance_vad.dart';
import 'whisper_backend.dart';

/// How one Whisper dictation runs (from the settings).
class WhisperDictationOptions {
  const WhisperDictationOptions({
    required this.modelPath,
    this.continuous = false,
    this.vocab = '',
    this.lang = 'en',
    this.simplified = true,
  });
  final String modelPath;
  final bool continuous;

  /// The user's word list (Whisper's initial prompt).
  final String vocab;

  /// 'en', 'zh' or 'auto' (the multilingual model only).
  final String lang;

  /// Chinese in simplified script.
  final bool simplified;
}

/// "Whisper on phone" dictation (PerfTrack WhisperRec): the microphone is
/// cut into utterances by speech probability; each one is transcribed on the
/// phone and cleaned (repetition loops, invented phrases, CJK caps,
/// simplified Chinese) before [onFinal]. Not continuous: ends after the first
/// words, or [firstWordsLimit] without any. Continuous: ends after
/// [quietLimit] without words.
class WhisperDictation {
  WhisperDictation({
    required this.backend,
    required this.mic,
    Future<double Function(Float32List block)?> Function()? loadProb,
    DateTime Function()? clock,
    int? threads,
  }) : _loadProb = loadProb ?? loadSileroProb,
       _clock = clock ?? DateTime.now,
       _threads = threads ?? TextFix.threads();

  static const quietLimit = Duration(seconds: 120);
  static const firstWordsLimit = Duration(seconds: 8);
  static const zhPrompt = '以下是普通话的句子。';

  final WhisperBackend backend;

  /// 20 ms frames of 16 kHz PCM16 ('plain' MicPcm in the app).
  final Stream<Int16List> Function() mic;
  final Future<double Function(Float32List block)?> Function() _loadProb;
  final DateTime Function() _clock;
  final int _threads;

  String? _loadedPath;
  StreamSubscription<Int16List>? _sub;
  Future<void> _queue = Future.value();
  int _run = 0;
  int _beam = 5;
  String _lastLang = '';
  late DateTime _lastWordsAt;
  UtteranceVad? _vad;

  bool get running => _sub != null;

  /// Starts listening. [onFinal] gets each utterance's text; [onEnd] once,
  /// when the run ends (null) or fails (the error).
  Future<void> start(
    WhisperDictationOptions options, {
    required void Function(String text) onFinal,
    required void Function(String? error) onEnd,
  }) async {
    await stop(flush: false);
    final run = ++_run;
    try {
      if (_loadedPath != options.modelPath) {
        await backend.load(options.modelPath);
        _loadedPath = options.modelPath;
      }
    } catch (e) {
      onEnd('Whisper could not load its model: $e');
      return;
    }
    final prob = await _loadProb();
    if (run != _run) return;
    if (prob == null) {
      onEnd('The speech detector is unavailable');
      return;
    }
    _options = options;
    _onFinal = onFinal;
    final meter = SpeechMeter(prob);
    final vad = _vad = UtteranceVad();
    _lastWordsAt = _clock();
    var ended = false;
    void end(String? error) {
      if (ended) return;
      ended = true;
      onEnd(error);
    }

    void deliver(String text) {
      if (run != _run || text.isEmpty) return;
      _lastWordsAt = _clock();
      onFinal(text);
      if (!options.continuous) {
        unawaited(stop(flush: false));
        end(null);
      }
    }

    _sub = mic().listen(
      (frame) {
        if (run != _run) return;
        meter.push(frame);
        final clip = vad.push(frame, meter.p, meter.level);
        if (clip != null) _enqueue(clip, options, deliver);
        final quiet = _clock().difference(_lastWordsAt);
        final limit = options.continuous ? quietLimit : firstWordsLimit;
        if (!vad.speaking && quiet >= limit) {
          unawaited(stop(flush: false));
          end(null);
        }
      },
      onError: (Object error) {
        if (run != _run) return;
        unawaited(stop(flush: false));
        end('$error');
      },
    );
  }

  /// Stops listening; with [flush] the words said so far are still sent.
  Future<void> stop({bool flush = true}) async {
    _run++;
    final sub = _sub;
    _sub = null;
    await sub?.cancel();
    final vad = _vad;
    _vad = null;
    final options = _options, onFinal = _onFinal;
    if (!flush || vad == null || options == null || onFinal == null) return;
    final clip = vad.flush();
    if (clip == null) return;
    _enqueue(clip, options, (text) {
      if (text.isNotEmpty) onFinal(text);
    });
  }

  WhisperDictationOptions? _options;
  void Function(String text)? _onFinal;

  void _enqueue(
    Int16List clip,
    WhisperDictationOptions options,
    void Function(String text) deliver,
  ) {
    _queue = _queue.then((_) async {
      try {
        deliver(await transcribe(clip, options));
      } catch (e) {
        Log.warning('Whisper: a clip failed: $e');
      }
    });
  }

  /// One utterance to cleaned text (PerfTrack WhisperRec.transcribeHere).
  Future<String> transcribe(
    Int16List clip,
    WhisperDictationOptions options,
  ) async {
    final ms = clip.length ~/ 16;
    final pcm = Float32List(clip.length);
    for (var i = 0; i < clip.length; i++) {
      pcm[i] = clip[i] / 32768.0;
    }
    final prompt = TextFix.prompt(options.vocab);
    final lang = options.lang;
    // No prompt under 2.5 s (loops); Mandarin gets a simplified-script nudge.
    final pr = ms < 2500
        ? ''
        : lang == 'zh'
        ? (prompt.isEmpty ? zhPrompt : '$zhPrompt $prompt')
        : prompt;
    final ctx = TextFix.audioCtx(clip.length);
    final beam = _beam;
    final started = _clock();
    final first = await backend.transcribe(
      pcm,
      threads: _threads,
      audioCtx: ctx,
      prompt: pr,
      beam: beam,
      fallback: 1,
      lang: lang,
    );
    final took = _clock().difference(started).inMilliseconds;
    if (beam > 1 && took > 1500) {
      _beam = 1;
      Log.info('Whisper: a final with beam $beam took $took ms: beam 1 now');
    }
    if (first.lang.isNotEmpty) _lastLang = first.lang;
    var t = TextFix.clean(first.text);
    final cov = TextFix.coverage(t);
    if (cov >= 0.4) {
      final again = await backend.transcribe(
        pcm,
        threads: _threads,
        audioCtx: ctx,
        prompt: '',
        beam: 1,
        fallback: 2,
        lang: lang,
      );
      final t2 = TextFix.clean(again.text);
      if (TextFix.coverage(t2) < cov) t = t2;
    }
    t = TextFix.collapse(t);
    if (TextFix.hasCjk(t)) {
      t = TextFix.capCjk(t, ms / 1000.0, 8);
      if (options.simplified) t = toSimplified(t);
    }
    return TextFix.dropInvented(t).trim();
  }

  /// The language of the last final ('auto' finds it).
  String get lastLang => _lastLang;

  Future<void> dispose() async {
    await stop(flush: false);
    await backend.free();
    _loadedPath = null;
  }
}
