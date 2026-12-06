import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/stt/providers/stt_providers.dart';
import 'package:localmind/features/stt/whisper/whisper_backend.dart';
import 'package:localmind/features/stt/whisper/whisper_dictation.dart';

class _FakeWhisper extends WhisperDictation {
  _FakeWhisper()
    : super(backend: _NoBackend(), mic: () => const Stream.empty());

  WhisperDictationOptions? started;
  void Function(String)? say;
  void Function(String)? sayLive;
  void Function(String?)? end;
  final stops = <bool>[];
  bool _running = false;

  @override
  bool get running => _running;

  @override
  Future<void> start(
    WhisperDictationOptions options, {
    required void Function(String text) onFinal,
    void Function(String text)? onPartial,
    required void Function(String? error) onEnd,
  }) async {
    started = options;
    say = onFinal;
    sayLive = onPartial;
    end = onEnd;
    _running = true;
  }

  @override
  Future<void> dispose() async {}

  @override
  Future<void> stop({bool flush = true}) async {
    stops.add(flush);
    _running = false;
  }
}

class _NoBackend implements WhisperBackend {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _FakeWhisper whisper;
  late bool granted;
  late ProviderContainer container;

  setUp(() {
    whisper = _FakeWhisper();
    granted = true;
    container = ProviderContainer.test(
      overrides: [
        sttProvider.overrideWith(
          () => SttNotifier(
            whisperFactory: () => whisper,
            micPermission: () async => granted,
          ),
        ),
      ],
    );
  });

  const options = WhisperDictationOptions(modelPath: '/m.bin', lang: 'en');

  test(
    'Whisper options: Whisper listens and its words arrive as finals',
    () async {
      final results = <String>[], finals = <String>[];
      await container
          .read(sttProvider.notifier)
          .startListening(
            onResult: results.add,
            onFinal: finals.add,
            whisper: options,
          );
      expect(whisper.started, same(options));
      expect(container.read(sttProvider).isListening, isTrue);
      whisper.say!('Hello there');
      expect(results, ['Hello there']);
      expect(finals, ['Hello there']);
      whisper.end!(null);
      expect(container.read(sttProvider).isListening, isFalse);
    },
  );

  test('Stop flushes the words so far; cancel does not', () async {
    final stt = container.read(sttProvider.notifier);
    await stt.startListening(onResult: (_) {}, whisper: options);
    await stt.stopListening();
    await stt.startListening(onResult: (_) {}, whisper: options);
    await stt.cancelListening();
    expect(whisper.stops, [true, false]);
    expect(container.read(sttProvider).isListening, isFalse);
  });

  test('no microphone permission: an error, Whisper never starts', () async {
    granted = false;
    await container
        .read(sttProvider.notifier)
        .startListening(onResult: (_) {}, whisper: options);
    expect(whisper.started, isNull);
    expect(container.read(sttProvider).error, contains('permission'));
  });

  test('a Whisper error ends listening with it', () async {
    await container
        .read(sttProvider.notifier)
        .startListening(onResult: (_) {}, whisper: options);
    whisper.end!('Whisper could not load its model');
    expect(container.read(sttProvider).isListening, isFalse);
    expect(container.read(sttProvider).error, contains('could not load'));
  });

  test(
    'live words go in as results; an empty final still reaches the box',
    () async {
      final results = <String>[], finals = <String>[];
      await container
          .read(sttProvider.notifier)
          .startListening(
            onResult: results.add,
            onFinal: finals.add,
            whisper: options,
          );
      whisper.sayLive!('what is');
      expect(results, ['what is']);
      expect(finals, isEmpty);
      whisper.say!('');
      expect(finals, ['']);
      expect(results, ['what is']);
    },
  );
}
