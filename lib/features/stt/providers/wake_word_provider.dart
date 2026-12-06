import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../core/logger/app_logger.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/services/voice_audio_channels.dart';
import '../../tts/providers/tts_providers.dart';
import '../../voice_mode/providers/voice_mode_provider.dart';
import '../utils/chime.dart';
import '../utils/wake_phrase.dart';
import '../wake_word.dart';
import 'stt_providers.dart';

/// Asks the chat box to start dictating (the wake word, talk-over). The
/// count goes up once per request.
class DictationRequest extends Notifier<int> {
  @override
  int build() => 0;

  void request() => state++;
}

final dictationRequestProvider = NotifierProvider<DictationRequest, int>(
  DictationRequest.new,
);

/// The KWS model's BPE pieces (assets/models/kws/bpe.vocab).
final wakeVocabProvider = FutureProvider<BpeVocab>((ref) async {
  return BpeVocab.parse(
    await rootBundle.loadString('assets/models/kws/bpe.vocab'),
  );
});

/// Makes the spotter for a keyword line and threshold.
typedef KeywordEngineFactory =
    Future<KeywordEngine> Function(String keywordLine, double threshold);

Future<KeywordEngine> _sherpaEngine(String line, double threshold) async =>
    SherpaKeywordEngine.create(
      modelDir: await kwsModelDir(),
      keywordLine: line,
      threshold: threshold,
    );

/// The wake word (PerfTrack WakeRec, dictation.js 1306-1435): while
/// LocalMind is on screen, not dictating, not reading aloud and not in voice
/// mode, it listens for the phrase; when heard it releases the microphone,
/// chimes and asks for dictation. It listens again [relistenDelay] after
/// dictation ends. State: true while listening.
class WakeWordController extends Notifier<bool> {
  WakeWordController({
    KeywordEngineFactory? engine,
    Stream<Int16List> Function()? frames,
    Future<void> Function()? chime,
    Future<bool> Function()? micPermission,
    this.relistenDelay = const Duration(milliseconds: 700),
  }) : _engine = engine ?? _sherpaEngine,
       _frames = frames ?? (() => micPcmFrames('plain')),
       _chime = chime ?? playChime,
       _micPermission =
           micPermission ??
           (() async => (await Permission.microphone.request()).isGranted);

  final KeywordEngineFactory _engine;
  final Stream<Int16List> Function() _frames;
  final Future<void> Function() _chime;
  final Future<bool> Function() _micPermission;
  final Duration relistenDelay;

  StreamSubscription<Int16List>? _sub;
  KeywordEngine? _keywords;
  String? _keywordsFor;
  bool _visible = true;
  bool _holdOff = false;
  Timer? _holdTimer;
  int _gen = 0;
  bool _starting = false;

  @override
  bool build() {
    final lifecycle = AppLifecycleListener(
      onStateChange: (s) {
        _visible = s == AppLifecycleState.resumed;
        _update();
      },
    );
    ref.listen(settingsProvider, (_, _) => _update());
    ref.listen(wakeVocabProvider, (_, _) => _update());
    ref.listen(sttProvider.select((s) => s.isListening), (was, now) {
      if (was == true && !now) {
        // Dictation ended: wait a moment before listening again.
        _holdOff = true;
        _holdTimer?.cancel();
        _holdTimer = Timer(relistenDelay, () {
          _holdOff = false;
          _update();
        });
      }
      _update();
    });
    ref.listen(ttsProvider.select((s) => s.isSpeaking), (_, _) => _update());
    ref.listen(voiceModeProvider, (_, _) => _update());
    ref.onDispose(() {
      lifecycle.dispose();
      _holdTimer?.cancel();
      _stopListening();
      _keywords?.dispose();
    });
    Future.microtask(_update);
    return false;
  }

  /// The keyword line for the saved phrase, or null when it can't be used.
  String? _keywordLine() {
    final vocab = ref.read(wakeVocabProvider).value;
    if (vocab == null) return null;
    final check = checkWakePhrase(ref.read(settingsProvider).wakePhrase, vocab);
    return check.ok ? wakeKeywordLine(check) : null;
  }

  bool _allowed() {
    final s = ref.read(settingsProvider);
    if (!s.wakeWordEnabled || !_visible || _holdOff) return false;
    if (ref.read(sttProvider).isListening) return false;
    if (ref.read(ttsProvider).isSpeaking) return false;
    final voice = ref.read(voiceModeProvider);
    return !voice.isActive && voice.phase == VoiceModePhase.idle;
  }

  void _update() {
    if (!ref.mounted) return;
    final line = _allowed() ? _keywordLine() : null;
    if (line == null) {
      _stopListening();
      return;
    }
    if (_sub == null && !_starting) unawaited(_startListening(line));
  }

  Future<void> _startListening(String line) async {
    _starting = true;
    final gen = _gen + 1;
    try {
      await _start(line);
    } catch (e) {
      // Runs unawaited: an error here would reach the crash screen.
      Log.warning('Wake word: could not start listening: $e');
    } finally {
      _starting = false;
      // Stopped while starting: look again (a failed spotter doesn't retry).
      if (_gen != gen && ref.mounted) Future.microtask(_update);
    }
  }

  Future<void> _start(String line) async {
    final gen = ++_gen;
    if (!await _micPermission()) {
      Log.warning('Wake word: no microphone permission; turned off');
      if (ref.mounted) {
        ref.read(settingsProvider.notifier).setWakeWordEnabled(false);
      }
      return;
    }
    final threshold = wakeThreshold(
      ref.read(settingsProvider).wakeWordSensitivity,
    );
    final key = '$line|$threshold';
    try {
      if (_keywordsFor != key) {
        _keywords?.dispose();
        _keywords = null;
        _keywords = await _engine(line, threshold);
        _keywordsFor = key;
      }
    } catch (e) {
      Log.warning('Wake word: the spotter failed to start: $e');
      return;
    }
    if (!ref.mounted || gen != _gen || !_allowed()) return;
    final spotter = WakeWordSpotter(_keywords!);
    _sub = _frames().listen(
      (frame) {
        final f = Float32List(frame.length);
        for (var i = 0; i < frame.length; i++) {
          f[i] = frame[i] / 32768.0;
        }
        if (spotter.accept(f)) unawaited(_heard());
      },
      onError: (Object e) {
        Log.warning('Wake word microphone: $e');
        _stopListening();
      },
    );
    state = true;
  }

  Future<void> _heard() async {
    _stopListening();
    if (ref.read(settingsProvider).wakeWordChime) {
      try {
        await _chime();
      } catch (_) {}
      // So the chime's tail isn't dictated.
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    if (!ref.mounted) return;
    ref.read(dictationRequestProvider.notifier).request();
  }

  void _stopListening() {
    _gen++;
    final sub = _sub;
    _sub = null;
    if (sub != null) unawaited(sub.cancel());
    if (ref.mounted && state) state = false;
  }
}

final wakeWordProvider = NotifierProvider<WakeWordController, bool>(
  WakeWordController.new,
);
