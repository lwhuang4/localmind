import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:localmind/features/tts/data/system_tts_configuration.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter_tts');
  final calls = <MethodCall>[];
  String? engine;
  bool fail = false;
  Map<String, String>? defaultVoice;

  setUp(() {
    calls.clear();
    engine = 'org.example.sherpatts';
    fail = false;
    defaultVoice = {'name': 'en-gb-x-gba-local', 'locale': 'en-GB'};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'getDefaultEngine') return engine;
          if (call.method == 'getDefaultVoice') return defaultVoice;
          if (call.method == 'setEngine' && fail) {
            throw PlatformException(code: 'TtsError');
          }
          return 1;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'uses selected third-party engine without forcing language or voice',
    () async {
      final config = SystemTtsConfiguration();
      final tts = FlutterTts();
      await config.prepare(tts, isAndroid: true);
      await config.prepare(tts, isAndroid: true);
      expect(calls.map((c) => c.method), [
        'getDefaultEngine',
        'setEngine',
        'getDefaultEngine',
      ]);
      expect(calls[1].arguments, 'org.example.sherpatts');
      engine = 'org.example.other';
      await config.prepare(tts, isAndroid: true);
      expect(calls.last.method, 'setEngine');
      expect(calls.last.arguments, engine);
    },
  );

  test('initialization failure is surfaced and retried next time', () async {
    final config = SystemTtsConfiguration();
    final tts = FlutterTts();
    fail = true;
    await expectLater(
      config.prepare(tts, isAndroid: true),
      throwsA(isA<PlatformException>()),
    );
    fail = false;
    await config.prepare(tts, isAndroid: true);
    expect(calls.where((c) => c.method == 'setEngine'), hasLength(2));
  });

  test(
    'does not send Android calls on other platforms or select an empty engine',
    () async {
      final config = SystemTtsConfiguration();
      final tts = FlutterTts();
      await config.prepare(tts, isAndroid: false);
      expect(calls, isEmpty);
      engine = null;
      await config.prepare(tts, isAndroid: true);
      expect(calls.map((c) => c.method), ['getDefaultEngine']);
    },
  );

  group('applySpeechLanguage', () {
    const zhJson = '{"locale":"zh-CN","name":"xiaowei"}';

    test('Chinese reply uses the saved Chinese voice', () async {
      final config = SystemTtsConfiguration();
      await config.applySpeechLanguage(
        FlutterTts(),
        text: '你好 world',
        zhVoiceJson: zhJson,
      );
      expect(calls.map((c) => c.method), [
        'getDefaultVoice',
        'setLanguage',
        'setVoice',
      ]);
      expect(calls[1].arguments, 'zh-CN');
      expect(calls[2].arguments, {'name': 'xiaowei', 'locale': 'zh-CN'});
    });

    test('English after Chinese restores the engine\'s own voice, no forced '
        'language', () async {
      final config = SystemTtsConfiguration();
      final tts = FlutterTts();
      await config.applySpeechLanguage(tts, text: '你好', zhVoiceJson: zhJson);
      await config.applySpeechLanguage(tts, text: '再见', zhVoiceJson: zhJson);
      expect(calls.where((c) => c.method == 'getDefaultVoice'), hasLength(1));
      calls.clear();
      await config.applySpeechLanguage(
        tts,
        text: 'hello there',
        zhVoiceJson: zhJson,
      );
      expect(calls.map((c) => c.method), ['setVoice']);
      expect(calls.single.arguments, {
        'name': 'en-gb-x-gba-local',
        'locale': 'en-GB',
      });
      calls.clear();
      await config.applySpeechLanguage(
        tts,
        text: 'still english',
        zhVoiceJson: zhJson,
      );
      expect(calls, isEmpty);
    });

    test('no default voice reported: back to the engine default', () async {
      defaultVoice = null;
      final config = SystemTtsConfiguration();
      final tts = FlutterTts();
      await config.applySpeechLanguage(tts, text: '你好', zhVoiceJson: zhJson);
      calls.clear();
      await config.applySpeechLanguage(tts, text: 'hi', zhVoiceJson: zhJson);
      expect(calls.map((c) => c.method), ['clearVoice']);
    });

    test('nothing happens without a saved voice', () async {
      final config = SystemTtsConfiguration();
      await config.applySpeechLanguage(
        FlutterTts(),
        text: '你好世界',
        zhVoiceJson: '',
      );
      await config.applySpeechLanguage(
        FlutterTts(),
        text: 'plain english',
        zhVoiceJson: zhJson,
      );
      expect(calls, isEmpty);
    });

    test('a broken saved voice is ignored', () async {
      final config = SystemTtsConfiguration();
      await config.applySpeechLanguage(
        FlutterTts(),
        text: '你好世界',
        zhVoiceJson: 'not json',
      );
      expect(calls, isEmpty);
    });
  });
}
