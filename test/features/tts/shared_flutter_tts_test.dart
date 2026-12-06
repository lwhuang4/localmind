import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:localmind/core/models/enums.dart';
import 'package:localmind/core/providers/app_providers.dart';
import 'package:localmind/features/settings/data/models/app_settings.dart';
import 'package:localmind/features/tts/data/voice_preview.dart';
import 'package:localmind/features/tts/providers/tts_providers.dart';

class _Settings extends SettingsNotifier {
  @override
  AppSettings build() =>
      AppSettings(ttsEngine: EngineId.system, ttsProcessMarkdown: false);
}

void _noWorker(SendPort responses) {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const flutterTts = MethodChannel('flutter_tts');
  const audioSession = MethodChannel('com.ryanheise.audio_session');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    messenger.setMockMethodCallHandler(flutterTts, (call) async {
      if (call.method == 'getVoices') return <Object>[];
      if (call.method == 'getDefaultVoice') return <String, String>{};
      return 1;
    });
    messenger.setMockMethodCallHandler(audioSession, (_) async => null);
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(flutterTts, null);
    messenger.setMockMethodCallHandler(audioSession, null);
  });

  /// The platform says the phone voice finished speaking.
  Future<void> platformCompletes() => messenger.handlePlatformMessage(
    'flutter_tts',
    const StandardMethodCodec().encodeMethodCall(
      const MethodCall('speak.onComplete'),
    ),
    (_) {},
  );

  test('a reading still ends after the voice list and a preview ran', () async {
    final container = ProviderContainer.test(
      overrides: [
        ttsProvider.overrideWith(
          () => TtsNotifier(player: AudioPlayer(), workerEntry: _noWorker),
        ),
        settingsProvider.overrideWith(_Settings.new),
      ],
    );
    await container.read(ttsProvider.notifier).speak('Hello there.');
    expect(container.read(ttsProvider).isSpeaking, isTrue);
    // Opening Settings > Voice lists the voices; picking one previews it.
    await container.read(systemZhVoicesProvider.future);
    VoicePreview();
    await platformCompletes();
    expect(container.read(ttsProvider).isSpeaking, isFalse);
  });
}
