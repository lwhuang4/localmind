import 'dart:async';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:localmind/core/models/enums.dart';
import 'package:localmind/core/providers/app_providers.dart';
import 'package:localmind/core/services/voice_audio_channels.dart';
import 'package:localmind/features/settings/data/models/app_settings.dart';
import 'package:localmind/features/tts/providers/tts_providers.dart';

class _FakeAec3 extends Aec3SpeakerChannel {
  final events$ = StreamController<Aec3SpeakerEvent>.broadcast();
  final spoken = <List<String>>[];
  bool accept = true;
  int stops = 0;

  @override
  Stream<Aec3SpeakerEvent> get events => events$.stream;

  @override
  Future<bool> speak(List<String> pieces, {required double rate}) async {
    spoken.add(pieces);
    return accept;
  }

  @override
  Future<void> stop() async => stops++;
}

String engine = 'aec3';
String mode = 'on';

class _Settings extends SettingsNotifier {
  @override
  AppSettings build() => AppSettings(
    ttsEngine: EngineId.system,
    ttsProcessMarkdown: false,
    talkOverEngine: engine,
    talkOverMode: mode,
  );
}

void _noWorker(SendPort responses) {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const flutterTts = MethodChannel('flutter_tts');
  const audioSession = MethodChannel('com.ryanheise.audio_session');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final ttsCalls = <MethodCall>[];
  late _FakeAec3 aec3;
  late ProviderContainer container;

  setUp(() {
    engine = 'aec3';
    mode = 'on';
    ttsCalls.clear();
    messenger.setMockMethodCallHandler(flutterTts, (call) async {
      ttsCalls.add(call);
      return 1;
    });
    messenger.setMockMethodCallHandler(audioSession, (_) async => null);
    aec3 = _FakeAec3();
    container = ProviderContainer.test(
      overrides: [
        ttsProvider.overrideWith(
          () => TtsNotifier(
            player: AudioPlayer(),
            workerEntry: _noWorker,
            aec3: aec3,
            isAndroid: true,
          ),
        ),
        settingsProvider.overrideWith(_Settings.new),
      ],
    );
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(flutterTts, null);
    messenger.setMockMethodCallHandler(audioSession, null);
  });

  List<String> spokenByFlutterTts() => [
    for (final c in ttsCalls)
      if (c.method == 'speak') c.arguments as String,
  ];

  test('with the aec3 engine the phone voice reads through AEC3', () async {
    final tts = container.read(ttsProvider.notifier);
    await tts.speak('Hello there. How are you?');
    expect(aec3.spoken, [
      ['Hello there. How are you?'],
    ]);
    expect(spokenByFlutterTts(), isEmpty);
    expect(tts.aec3Reading, isTrue);
    expect(container.read(ttsProvider).isSpeaking, isTrue);

    aec3.events$.add(const Aec3SpeakerEvent());
    await Future<void>.delayed(Duration.zero);
    expect(container.read(ttsProvider).isSpeaking, isFalse);
    expect(tts.aec3Reading, isFalse);
  });

  test('an AEC3 failure reads the rest with flutter_tts', () async {
    final tts = container.read(ttsProvider.notifier);
    await tts.speak('${'A' * 290}. Second piece here.');
    expect(aec3.spoken.single, hasLength(2));
    aec3.events$.add(const Aec3SpeakerEvent(error: 'route', failedAt: 1));
    await Future<void>.delayed(Duration.zero);
    expect(spokenByFlutterTts(), ['Second piece here.']);
  });

  test('AEC3 refused: flutter_tts reads it as usual', () async {
    aec3.accept = false;
    await container.read(ttsProvider.notifier).speak('Hello.');
    expect(spokenByFlutterTts(), ['Hello.']);
  });

  test('stop stops the AEC3 reading', () async {
    final tts = container.read(ttsProvider.notifier);
    await tts.speak('Hello.');
    await tts.stop();
    expect(aec3.stops, 1);
    expect(tts.aec3Reading, isFalse);
  });

  test('the built-in engine or talk-over off never uses AEC3', () async {
    engine = 'built-in';
    await container.read(ttsProvider.notifier).speak('Hello.');
    expect(aec3.spoken, isEmpty);
    expect(spokenByFlutterTts(), ['Hello.']);
  });

  test('talk-over auto without dictation does not use AEC3', () async {
    mode = 'auto';
    await container.read(ttsProvider.notifier).speak('Hello.');
    expect(aec3.spoken, isEmpty);
  });
}
