import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/stt/providers/stt_providers.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:speech_to_text_platform_interface/speech_to_text_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeSpeechPlatform platform;
  late SpeechToTextPlatform original;
  late ProviderContainer container;
  late SttNotifier notifier;
  var now = DateTime(2026, 12, 5, 12);

  setUp(() {
    original = SpeechToTextPlatform.instance;
    platform = _FakeSpeechPlatform();
    SpeechToTextPlatform.instance = platform;
    now = DateTime(2026, 12, 5, 12);
    container = ProviderContainer(
      overrides: [
        sttProvider.overrideWith(
          () => SttNotifier(
            speechFactory: SpeechToText.withMethodChannel,
            clock: () => now,
          ),
        ),
      ],
    );
    notifier = container.read(sttProvider.notifier);
  });

  tearDown(() {
    container.dispose();
    SpeechToTextPlatform.instance = original;
  });

  Future<void> start({bool continuous = false}) =>
      notifier.startListening(onResult: (_) {}, continuous: continuous);

  Future<void> waitRestart() => Future<void>.delayed(
    SttNotifier.continuousRestartDelay + const Duration(milliseconds: 50),
  );

  test('continuous listening restarts after the recognizer stops', () async {
    await start(continuous: true);
    platform.emitStatus('listening');
    platform.emitWords('hello', last: true);
    platform.emitStatus('done');
    await waitRestart();
    expect(platform.listens, 2);
    expect(container.read(sttProvider).isListening, isTrue);
  });

  test('without continuous it stops', () async {
    await start();
    platform.emitStatus('listening');
    platform.emitWords('hello', last: true);
    platform.emitStatus('done');
    await waitRestart();
    expect(platform.listens, 1);
    expect(container.read(sttProvider).isListening, isFalse);
  });

  test('stops after 120 s without words', () async {
    await start(continuous: true);
    platform.emitStatus('listening');
    platform.emitWords('hello', last: true);
    now = now.add(const Duration(seconds: 121));
    platform.emitStatus('done');
    await waitRestart();
    expect(platform.listens, 1);
    expect(container.read(sttProvider).isListening, isFalse);
  });

  test('no match restarts quietly in continuous mode', () async {
    await start(continuous: true);
    platform.emitStatus('listening');
    platform.emitError('error_no_match');
    await waitRestart();
    expect(platform.listens, 2);
    expect(container.read(sttProvider).error, isNull);
  });

  test('the user stopping ends continuous mode', () async {
    await start(continuous: true);
    platform.emitStatus('listening');
    await notifier.stopListening();
    platform.emitStatus('done');
    await waitRestart();
    expect(platform.listens, 1);
  });
}

class _FakeSpeechPlatform extends SpeechToTextPlatform {
  int listens = 0;

  void emitStatus(String status) => onStatus?.call(status);

  void emitWords(String words, {bool last = false}) => onTextRecognition?.call(
    jsonEncode({
      'alternates': [
        {'recognizedWords': words, 'confidence': 0.9},
      ],
      'resultType': last ? 2 : 0,
    }),
  );

  void emitError(String code) {
    onError?.call(jsonEncode({'errorMsg': code, 'permanent': true}));
  }

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<bool> initialize({
    debugLogging = false,
    List<SpeechConfigOption>? options,
  }) async => true;

  @override
  Future<bool> listen({
    String? localeId,
    partialResults = true,
    onDevice = false,
    int listenMode = 0,
    sampleRate = 0,
    SpeechListenOptions? options,
  }) async {
    listens++;
    return true;
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> cancel() async {}

  @override
  Future<List<dynamic>> locales() async => [];
}
