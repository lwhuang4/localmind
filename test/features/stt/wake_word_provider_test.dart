import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/core/providers/app_providers.dart';
import 'package:localmind/features/settings/data/models/app_settings.dart';
import 'package:localmind/features/stt/providers/stt_providers.dart';
import 'package:localmind/features/stt/providers/wake_word_provider.dart';
import 'package:localmind/features/stt/wake_word.dart';
import 'package:localmind/features/tts/providers/tts_providers.dart';

class _Settings extends SettingsNotifier {
  _Settings(this._initial);
  final AppSettings _initial;
  @override
  AppSettings build() => _initial;
  void set(AppSettings s) => state = s;
}

class _Stt extends SttNotifier {
  @override
  SttState build() => const SttState();
  void listening(bool on) => state = state.copyWith(isListening: on);
}

class _Tts extends TtsNotifier {
  @override
  TtsState build() => const TtsState();
  void reading(bool on) => state = state.copyWith(isSpeaking: on);
}

/// Hears the phrase when a frame's first sample is 1000.
class _Engine implements KeywordEngine {
  @override
  String? accept(Float32List samples) =>
      samples.isNotEmpty && (samples[0] * 32768).round() == 1000
      ? 'hey_mind'
      : null;
  @override
  void dispose() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late StreamController<Int16List> mic;
  late List<String> engines;
  late int chimes;
  late ProviderContainer c;

  Future<bool> Function() permission = () async => true;

  ProviderContainer make({
    bool enabled = true,
    String phrase = 'hey mind',
    bool micGranted = true,
  }) {
    mic = StreamController<Int16List>.broadcast();
    engines = [];
    chimes = 0;
    final container = ProviderContainer.test(
      overrides: [
        settingsProvider.overrideWith(
          () => _Settings(
            AppSettings(wakeWordEnabled: enabled, wakePhrase: phrase),
          ),
        ),
        sttProvider.overrideWith(_Stt.new),
        ttsProvider.overrideWith(_Tts.new),
        wakeWordProvider.overrideWith(
          () => WakeWordController(
            engine: (line, threshold) async {
              engines.add('$line $threshold');
              return _Engine();
            },
            frames: () => mic.stream,
            chime: () async => chimes++,
            micPermission: () =>
                micGranted ? permission() : Future.value(false),
            relistenDelay: const Duration(milliseconds: 50),
          ),
        ),
      ],
    );
    container.listen(wakeWordProvider, (_, _) {});
    return container;
  }

  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await pumpEventQueue();
    }
  }

  Int16List frame([int first = 0]) => Int16List(320)..[0] = first;

  test('the phrase chimes, releases the mic and asks for dictation', () async {
    c = make();
    await c.read(wakeVocabProvider.future);
    await settle();
    expect(engines, ['▁HE Y ▁MIN D @hey_mind 0.25']);
    expect(c.read(wakeWordProvider).status, WakeWordStatus.listening);
    expect(mic.hasListener, isTrue);
    mic.add(frame());
    mic.add(frame(1000));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(chimes, 1);
    expect(c.read(dictationRequestProvider), 1);
    expect(mic.hasListener, isFalse);
  });

  test('never while dictating or reading aloud; again 700 ms after', () async {
    c = make();
    await c.read(wakeVocabProvider.future);
    await settle();
    expect(mic.hasListener, isTrue);
    (c.read(sttProvider.notifier) as _Stt).listening(true);
    await settle();
    expect(mic.hasListener, isFalse);
    (c.read(sttProvider.notifier) as _Stt).listening(false);
    await settle();
    expect(mic.hasListener, isFalse); // the hold-off
    await Future<void>.delayed(const Duration(milliseconds: 80));
    await settle();
    expect(mic.hasListener, isTrue);
    (c.read(ttsProvider.notifier) as _Tts).reading(true);
    await settle();
    expect(mic.hasListener, isFalse);
  });

  test('not while dictation is held for a reply or a reading (t93): the '
      'reading ends and dictation, not the wake word, takes the mic', () async {
    c = make();
    await c.read(wakeVocabProvider.future);
    await settle();
    expect(mic.hasListener, isTrue);
    c.read(dictationHoldProvider.notifier).set(true);
    await settle();
    expect(mic.hasListener, isFalse);
    expect(c.read(wakeWordProvider).reason, WakeWordReason.dictating);
    (c.read(ttsProvider.notifier) as _Tts).reading(true);
    await settle();
    (c.read(ttsProvider.notifier) as _Tts).reading(false);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    await settle();
    expect(mic.hasListener, isFalse);
    c.read(dictationHoldProvider.notifier).set(false);
    await settle();
    expect(mic.hasListener, isTrue);
  });

  test('off, or a phrase that fails the check: no microphone', () async {
    c = make(enabled: false);
    await c.read(wakeVocabProvider.future);
    await settle();
    expect(mic.hasListener, isFalse);
    expect(c.read(wakeWordProvider).status, WakeWordStatus.off);
    c = make(phrase: 'ok google');
    await c.read(wakeVocabProvider.future);
    await settle();
    expect(mic.hasListener, isFalse);
    expect(engines, isEmpty);
    final s = c.read(wakeWordProvider);
    expect(s.status, WakeWordStatus.idle);
    expect(s.reason, WakeWordReason.badPhrase);
  });

  test('the chip state says why it is not listening', () async {
    c = make();
    await c.read(wakeVocabProvider.future);
    await settle();
    expect(c.read(wakeWordProvider).status, WakeWordStatus.listening);
    (c.read(sttProvider.notifier) as _Stt).listening(true);
    await settle();
    var s = c.read(wakeWordProvider);
    expect(s.status, WakeWordStatus.idle);
    expect(s.reason, WakeWordReason.dictating);
    (c.read(sttProvider.notifier) as _Stt).listening(false);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    await settle();
    (c.read(ttsProvider.notifier) as _Tts).reading(true);
    await settle();
    s = c.read(wakeWordProvider);
    expect(s.status, WakeWordStatus.idle);
    expect(s.reason, WakeWordReason.readingAloud);
  });

  test('the chip tap pauses; tapping again listens again', () async {
    c = make();
    await c.read(wakeVocabProvider.future);
    await settle();
    expect(c.read(wakeWordProvider).status, WakeWordStatus.listening);
    c.read(wakeWordProvider.notifier).togglePaused();
    await settle();
    expect(c.read(wakeWordProvider).status, WakeWordStatus.paused);
    expect(mic.hasListener, isFalse);
    c.read(wakeWordProvider.notifier).togglePaused();
    await settle();
    expect(c.read(wakeWordProvider).status, WakeWordStatus.listening);
    expect(mic.hasListener, isTrue);
  });

  test(
    'no microphone permission mutes the chip; the setting stays on',
    () async {
      c = make(micGranted: false);
      await c.read(wakeVocabProvider.future);
      await settle();
      expect(mic.hasListener, isFalse);
      final s = c.read(wakeWordProvider);
      expect(s.status, WakeWordStatus.idle);
      expect(s.reason, WakeWordReason.noMicPermission);
      expect(c.read(settingsProvider).wakeWordEnabled, isTrue);
    },
  );

  test('turning it off releases the microphone', () async {
    c = make();
    await c.read(wakeVocabProvider.future);
    await settle();
    expect(mic.hasListener, isTrue);
    (c.read(settingsProvider.notifier) as _Settings).set(
      AppSettings(wakeWordEnabled: false),
    );
    await settle();
    expect(mic.hasListener, isFalse);
  });

  test('a failing permission check is not an uncaught error', () async {
    permission = () async => throw StateError('permission plugin failed');
    final uncaught = <Object>[];
    await runZonedGuarded(() async {
      c = make();
      await c.read(wakeVocabProvider.future);
      await settle();
    }, (error, _) => uncaught.add(error));
    expect(uncaught, isEmpty);
    expect(mic.hasListener, isFalse);
    permission = () async => true;
  });
}
