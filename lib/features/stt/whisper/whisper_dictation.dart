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

  /// Live words (PerfTrack WhisperRec 2.5/2.6/2.9, t231): the first 900 ms
  /// into an utterance, then every [partialMinMs]..[partialMaxMs] (the last
  /// one's time + [partialBreathMs]), of the newest [partialTailMs] only, and
  /// only while no transcription is running.
  static const firstPartialMs = 900;
  static const partialMinMs = 1200, partialMaxMs = 4000;
  static const partialTailMs = 6000, partialBreathMs = 500;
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
  int _clipNo = 0;
  int _partialFor = 0;
  int _partialShownFor = 0;
  int _jobs = 0;
  int _partialGapMs = partialMinMs;
  DateTime _lastPartial = DateTime.fromMillisecondsSinceEpoch(0);

  bool get running => _sub != null;

  /// Starts listening. [onFinal] gets each utterance's text ('' when
  /// Whisper heard no words after live words were shown, so they go);
  /// [onPartial] the live words of the utterance going on; [onEnd] once,
  /// when the run ends (null) or fails (the error).
  Future<void> start(
    WhisperDictationOptions options, {
    required void Function(String text) onFinal,
    void Function(String text)? onPartial,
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

    void deliver(String text, int no) {
      if (run != _run) return;
      if (text.isEmpty) {
        if (_partialShownFor == no) onFinal('');
        return;
      }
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
        if (clip != null) {
          final no = ++_clipNo;
          _enqueue(clip, options, (text) => deliver(text, no));
        } else if (onPartial != null && vad.speaking) {
          _maybePartial(vad, options, onPartial, run);
        }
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
    final no = ++_clipNo;
    _enqueue(clip, options, (text) {
      if (text.isNotEmpty || _partialShownFor == no) onFinal(text);
    });
  }

  WhisperDictationOptions? _options;
  void Function(String text)? _onFinal;

  void _enqueue(
    Int16List clip,
    WhisperDictationOptions options,
    void Function(String text) deliver,
  ) {
    _jobs++;
    _queue = _queue.then((_) async {
      try {
        deliver(await transcribe(clip, options));
      } catch (e) {
        Log.warning('Whisper: a clip failed: $e');
      } finally {
        _jobs--;
      }
    });
  }

  /// Live words of the utterance going on, when due (PerfTrack's cadence).
  void _maybePartial(
    UtteranceVad vad,
    WhisperDictationOptions options,
    void Function(String text) onPartial,
    int run,
  ) {
    final sp = vad.speakingMs;
    final no = _clipNo + 1;
    if (sp < firstPartialMs || _jobs > 0) return;
    final first = _partialFor != no;
    final since = _clock().difference(_lastPartial).inMilliseconds;
    if (!first && since < _partialGapMs) return;
    var samples = vad.snapshot();
    if (samples == null) return;
    _partialFor = no;
    _lastPartial = _clock();
    // The newest 6 s only, not the whole growing clip ("… " before it).
    final tail = partialTailMs * 16;
    final cut = samples.length > tail;
    if (cut) samples = Int16List.sublistView(samples, samples.length - tail);
    final clip = samples;
    _jobs++;
    _queue = _queue.then((_) async {
      try {
        final started = _clock();
        final text = await transcribe(clip, options, partial: true);
        final took = _clock().difference(started).inMilliseconds;
        _partialGapMs = (took + partialBreathMs).clamp(
          partialMinMs,
          partialMaxMs,
        );
        // Still that utterance (no final since), still this run.
        if (run == _run && text.isNotEmpty && no == _clipNo + 1) {
          _partialShownFor = no;
          onPartial(cut ? '… $text' : text);
        }
      } catch (e) {
        Log.warning('Whisper: live words failed: $e');
      } finally {
        _jobs--;
      }
    });
  }

  /// One utterance to cleaned text (PerfTrack WhisperRec.transcribeHere).
  /// [partial]: live words - one greedy pass, the last final's language for
  /// 'auto', no re-decode, invented phrases kept until the final.
  Future<String> transcribe(
    Int16List clip,
    WhisperDictationOptions options, {
    bool partial = false,
  }) async {
    final ms = clip.length ~/ 16;
    final pcm = Float32List(clip.length);
    for (var i = 0; i < clip.length; i++) {
      pcm[i] = clip[i] / 32768.0;
    }
    final prompt = TextFix.prompt(options.vocab);
    final lang = partial && options.lang == 'auto' && _lastLang.isNotEmpty
        ? _lastLang
        : options.lang;
    // No prompt under 2.5 s (loops); Mandarin gets a simplified-script nudge.
    final pr = ms < 2500
        ? ''
        : lang == 'zh'
        ? (prompt.isEmpty ? zhPrompt : '$zhPrompt $prompt')
        : prompt;
    final ctx = TextFix.audioCtx(clip.length);
    final beam = partial ? 1 : _beam;
    final started = _clock();
    final first = await backend.transcribe(
      pcm,
      threads: _threads,
      audioCtx: ctx,
      prompt: pr,
      beam: beam,
      fallback: partial ? 0 : 1,
      lang: lang,
    );
    if (partial) {
      var p = TextFix.collapse(TextFix.clean(first.text));
      if (TextFix.hasCjk(p)) {
        p = TextFix.capCjk(p, ms / 1000.0, 8);
        if (options.simplified) p = toSimplified(p);
      }
      return p.trim();
    }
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
