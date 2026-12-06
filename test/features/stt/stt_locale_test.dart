import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/core/providers/app_providers.dart';
import 'package:localmind/features/settings/data/models/app_settings.dart';
import 'package:localmind/features/stt/providers/stt_providers.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:speech_to_text_platform_interface/speech_to_text_platform_interface.dart';

class _Settings extends SettingsNotifier {
  _Settings(this._initial);
  final AppSettings _initial;

  @override
  AppSettings build() => _initial;
}

class _FakeSpeechPlatform extends SpeechToTextPlatform {
  String? lastLocaleId;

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
    lastLocaleId = localeId ?? options?.localeId;
    return true;
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> cancel() async {}

  @override
  Future<List<dynamic>> locales() async => [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeSpeechPlatform platform;
  late SpeechToTextPlatform original;

  setUp(() {
    original = SpeechToTextPlatform.instance;
    platform = _FakeSpeechPlatform();
    SpeechToTextPlatform.instance = platform;
  });

  tearDown(() => SpeechToTextPlatform.instance = original);

  Future<String?> startWith(String locale) async {
    final container = ProviderContainer(
      overrides: [
        sttProvider.overrideWith(
          () => SttNotifier(speechFactory: SpeechToText.withMethodChannel),
        ),
        settingsProvider.overrideWith(
          () => _Settings(AppSettings(dictationLocale: locale)),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(sttProvider.notifier).startListening(onResult: (_) {});
    return platform.lastLocaleId;
  }

  test('listen() receives the saved dictation locale', () async {
    expect(await startWith('zh-CN'), 'zh-CN');
  });

  test('an empty locale leaves the phone default', () async {
    expect(await startWith(''), isNull);
  });
}
