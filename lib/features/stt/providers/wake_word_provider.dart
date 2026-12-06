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

/// Dictation is on but its microphone is closed for now: while the reply
/// to what was sent is coming and while it's read aloud (t93). The chat box
/// opens it again after; the wake word must not take the mic meanwhile.
class DictationHold extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool held) {
    if (state != held) state = held;
  }
}

final dictationHoldProvider = NotifierProvider<DictationHold, bool>(
  DictationHold.new,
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

/// What the ear chip shows (PerfTrack wake.show()/tip()/why(),
/// dictation.js 1327-1352).
enum WakeWordStatus {
  /// The wake word is off in Settings: the chip hides.
  off,

  /// It is watching for the phrase.
  listening,

  /// On, but not listening right now: [WakeWordState.reason] says why.
  idle,

  /// The user paused it by tapping the chip (this app session only).
  paused,
}

/// Why the wake word is on but not listening ([WakeWordStatus.idle]). The
/// chip turns it into tooltip text.
enum WakeWordReason {
  starting,
  dictating,
  readingAloud,
  inBackground,
  voiceMode,
  noMicPermission,
  noModel,
  badPhrase,
  waitingAfterDictation,
  failed,
}

/// The [WakeWordController] state, watched by the ear chip.
class WakeWordState {
  const WakeWordState(this.status, {this.reason, this.failure = ''});

  final WakeWordStatus status;

  /// Why it is [WakeWordStatus.idle]; null for the other states.
  final WakeWordReason? reason;

  /// The error behind [WakeWordReason.failed].
  final String failure;

  @override
  bool operator ==(Object other) =>
      other is WakeWordState &&
      other.status == status &&
      other.reason == reason &&
      other.failure == failure;

  @override
  int get hashCode => Object.hash(status, reason, failure);
}

/// The wake word (PerfTrack WakeRec, dictation.js 1306-1435): while
/// LocalMind is on screen, not dictating, not reading aloud and not in voice
/// mode, it listens for the phrase; when heard it releases the microphone,
/// chimes and asks for dictation. It listens again [relistenDelay] after
/// dictation ends. State: [WakeWordState] for the ear chip.
class WakeWordController extends Notifier<WakeWordState> {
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
  bool _paused = false;
  bool _permissionDenied = false;
  String? _failed;
  bool? _wasEnabled;

  @override
  WakeWordState build() {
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
    ref.listen(dictationHoldProvider, (_, _) => _update());
    ref.listen(voiceModeProvider, (_, _) => _update());
    ref.onDispose(() {
      lifecycle.dispose();
      _holdTimer?.cancel();
      _stopListening();
      _keywords?.dispose();
    });
    Future.microtask(_update);
    return ref.read(settingsProvider).wakeWordEnabled
        ? const WakeWordState(
            WakeWordStatus.idle,
            reason: WakeWordReason.starting,
          )
        : const WakeWordState(WakeWordStatus.off);
  }

  /// The keyword line for the saved phrase, or null when it can't be used.
  String? _keywordLine() {
    final vocab = ref.read(wakeVocabProvider).value;
    if (vocab == null) return null;
    final check = checkWakePhrase(ref.read(settingsProvider).wakePhrase, vocab);
    return check.ok ? wakeKeywordLine(check) : null;
  }

  bool _allowed() {
    if (_paused || _permissionDenied || _failed != null) return false;
    final s = ref.read(settingsProvider);
    if (!s.wakeWordEnabled || !_visible || _holdOff) return false;
    if (ref.read(sttProvider).isListening) return false;
    if (ref.read(dictationHoldProvider)) return false;
    if (ref.read(ttsProvider).isSpeaking) return false;
    final voice = ref.read(voiceModeProvider);
    return !voice.isActive && voice.phase == VoiceModePhase.idle;
  }

  /// Why it's on but not listening right now, as the chip tooltip wants it
  /// (PerfTrack wake.why(), dictation.js 1313-1318).
  WakeWordReason _why() {
    if (_failed != null) return WakeWordReason.failed;
    if (_permissionDenied) return WakeWordReason.noMicPermission;
    if (!_visible) return WakeWordReason.inBackground;
    if (ref.read(sttProvider).isListening || ref.read(dictationHoldProvider)) {
      return WakeWordReason.dictating;
    }
    if (ref.read(ttsProvider).isSpeaking) return WakeWordReason.readingAloud;
    final voice = ref.read(voiceModeProvider);
    if (voice.isActive || voice.phase != VoiceModePhase.idle) {
      return WakeWordReason.voiceMode;
    }
    if (_holdOff) return WakeWordReason.waitingAfterDictation;
    if (ref.read(wakeVocabProvider).value == null) {
      return WakeWordReason.noModel;
    }
    return WakeWordReason.badPhrase;
  }

  void _set(WakeWordState next) {
    if (!ref.mounted) return;
    if (state != next) state = next;
  }

  /// The chip tap: pause the wake word for this chat session (it releases
  /// the microphone), or listen again when it's paused.
  void togglePaused() {
    _paused = !_paused;
    _update();
  }

  void _update() {
    if (!ref.mounted) return;
    final enabled = ref.read(settingsProvider).wakeWordEnabled;
    if (enabled && _wasEnabled == false) {
      // Turned back on in Settings: forget the chip pause and old failures.
      _paused = false;
      _permissionDenied = false;
      _failed = null;
    }
    _wasEnabled = enabled;
    if (!enabled) {
      _stopListening();
      _set(const WakeWordState(WakeWordStatus.off));
      return;
    }
    if (_paused) {
      _stopListening();
      _set(const WakeWordState(WakeWordStatus.paused));
      return;
    }
    final line = _allowed() ? _keywordLine() : null;
    if (line == null) {
      _stopListening();
      if (_starting) return; // the chip keeps showing 'starting' meanwhile
      _set(WakeWordState(WakeWordStatus.idle, reason: _why()));
      return;
    }
    if (_sub != null) {
      _set(const WakeWordState(WakeWordStatus.listening));
      return;
    }
    if (!_starting) {
      _set(
        const WakeWordState(
          WakeWordStatus.idle,
          reason: WakeWordReason.starting,
        ),
      );
      unawaited(_startListening(line));
    }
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
      Log.warning('Wake word: no microphone permission');
      _permissionDenied = true;
      _update();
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
      _failed = '$e';
      _update();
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
        _update();
      },
    );
    _set(const WakeWordState(WakeWordStatus.listening));
  }

  Future<void> _heard() async {
    _stopListening();
    // Dictation is about to start; keep the chip muted meanwhile.
    _set(
      const WakeWordState(
        WakeWordStatus.idle,
        reason: WakeWordReason.dictating,
      ),
    );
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
    if (ref.mounted && state.status == WakeWordStatus.listening) {
      _set(
        const WakeWordState(
          WakeWordStatus.idle,
          reason: WakeWordReason.starting,
        ),
      );
    }
  }
}

final wakeWordProvider = NotifierProvider<WakeWordController, WakeWordState>(
  WakeWordController.new,
);
