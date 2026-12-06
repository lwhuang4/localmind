import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/tts/data/voice_preview.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter_tts');
  final calls = <MethodCall>[];
  Object? defaultVoice;
  var speakDelay = Duration.zero;

  setUp(() {
    calls.clear();
    defaultVoice = {'name': 'engdefault', 'locale': 'en-US'};
    speakDelay = Duration.zero;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'getDefaultVoice') return defaultVoice;
          if (call.method == 'speak' && speakDelay > Duration.zero) {
            await Future<void>.delayed(speakDelay);
          }
          return 1;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  String spoken(MethodCall call) {
    final args = call.arguments;
    return args is Map ? args['text'] as String : args as String;
  }

  const zhVoice = {'name': 'xiaowei', 'locale': 'zh-CN'};
  const enVoice = {'name': 'samantha', 'locale': 'en-US'};
  const engineVoice = {'name': 'engdefault', 'locale': 'en-US'};

  test('a picked Chinese voice speaks the Chinese sample, then the engine '
      'voice is restored without touching the language', () async {
    await VoicePreview().play(zhVoice);
    expect(calls.map((c) => c.method), [
      'stop',
      'getDefaultVoice',
      'setVoice',
      'awaitSpeakCompletion',
      'speak',
      'setVoice',
    ]);
    expect(calls[2].arguments, zhVoice);
    expect(spoken(calls[4]), VoicePreview.zhSample);
    expect(calls[5].arguments, engineVoice);
    expect(calls.where((c) => c.method == 'setLanguage'), isEmpty);
  });

  test('a non-Chinese voice gets the English sample', () async {
    await VoicePreview().play(enVoice);
    expect(
      spoken(calls.firstWhere((c) => c.method == 'speak')),
      VoicePreview.enSample,
    );
  });

  test('with no reported default voice the preview clears the voice', () async {
    defaultVoice = null;
    await VoicePreview().play(zhVoice);
    expect(calls.last.method, 'clearVoice');
  });

  test(
    'a second pick stops the first sample and only the last restores',
    () async {
      speakDelay = const Duration(milliseconds: 60);
      final preview = VoicePreview();
      final first = preview.play(zhVoice);
      await Future<void>.delayed(const Duration(milliseconds: 15));
      final second = preview.play(enVoice);
      await second;
      await first;
      expect(calls.where((c) => c.method == 'stop'), hasLength(2));
      expect(
        calls.where(
          (c) =>
              c.method == 'setVoice' &&
              (c.arguments as Map)['name'] == 'engdefault',
        ),
        hasLength(1),
      );
    },
  );

  test('a reading in progress is stopped before the sample speaks', () async {
    final order = <String>[];
    await VoicePreview(
      stopReading: () async => order.add('stop reading'),
    ).play(zhVoice);
    order.addAll(calls.map((c) => c.method).where((m) => m == 'speak'));
    expect(order, ['stop reading', 'speak']);
  });
}
