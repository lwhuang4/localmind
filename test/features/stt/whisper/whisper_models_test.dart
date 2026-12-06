import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/settings/data/models/app_settings.dart';
import 'package:localmind/features/stt/whisper/whisper_models.dart';

void main() {
  test('Whisper language follows the dictation Language setting', () {
    final small = whisperModelNamed('small');
    final smallEn = whisperModelNamed('small.en');
    expect(whisperLanguageFor(smallEn, 'zh-CN'), 'en');
    expect(whisperLanguageFor(small, ''), 'auto');
    expect(whisperLanguageFor(small, 'zh-CN'), 'zh');
    expect(whisperLanguageFor(small, 'cmn-Hans-CN'), 'zh');
    expect(whisperLanguageFor(small, 'en-GB'), 'en');
    expect(whisperLanguageFor(small, 'fr_FR'), 'fr');
  });

  test('options carry the word list, simplified script and model path', () {
    final o = whisperOptionsFor(
      AppSettings(dictationVocab: 'AXN', dictationLocale: 'zh-CN'),
      '/m.bin',
      continuous: true,
    );
    expect(o.modelPath, '/m.bin');
    expect(o.vocab, 'AXN');
    expect(o.lang, 'zh'); // the default model, small, is multilingual
    expect(o.simplified, isTrue);
    expect(o.continuous, isTrue);
  });

  test('an unknown model name falls back to small', () {
    expect(whisperModelNamed('large').name, 'small');
    expect(whisperModels.map((m) => m.megabytes), [57, 181, 181]);
  });
}
