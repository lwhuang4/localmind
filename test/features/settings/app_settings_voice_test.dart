import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/settings/data/models/app_settings.dart';

void main() {
  test('voice settings default as PerfTrack does', () {
    final s = AppSettings.fromMap(const <String, dynamic>{});
    expect(s.dictationSpokenPunctuation, isTrue);
    expect(s.dictationContinuous, isTrue);
    expect(s.dictationVoiceCommands, isTrue);
    expect(s.dictationAutoSend, isTrue);
    expect(s.dictationAutoSendSeconds, 2);
    expect(s.hubTtsUrl, isEmpty);
    expect(s.talkOverMode, 'auto');
    expect(s.talkOverEngine, 'built-in');
    expect(s.wakeWordEnabled, isFalse);
    expect(s.wakePhrase, 'hey mind');
    expect(s.wakeWordChime, isTrue);
    expect(s.wakeWordSensitivity, 'normal');
    expect(s.keepScreenOnInChat, isFalse);
  });

  test('voice settings round-trip', () {
    final s = AppSettings(
      dictationAutoSend: false,
      dictationAutoSendSeconds: 5,
      hubTtsUrl: 'https://hub:8443',
      hubTtsVoiceEn: 'Piper - Amy',
      talkOverMode: 'on',
      talkOverEngine: 'aec3',
      wakeWordEnabled: true,
      wakeWordSensitivity: 'high',
      keepScreenOnInChat: true,
    );
    final r = AppSettings.fromMap(s.toMap());
    expect(r.dictationAutoSend, isFalse);
    expect(r.dictationAutoSendSeconds, 5);
    expect(r.hubTtsUrl, 'https://hub:8443');
    expect(r.hubTtsVoiceEn, 'Piper - Amy');
    expect(r.talkOverMode, 'on');
    expect(r.talkOverEngine, 'aec3');
    expect(r.wakeWordEnabled, isTrue);
    expect(r.wakeWordSensitivity, 'high');
    expect(r.keepScreenOnInChat, isTrue);
  });

  test('the old talkOver switch is not read: talk-over is auto', () {
    final s = AppSettings.fromMap(const {'talkOver': false});
    expect(s.talkOverMode, 'auto');
  });

  test('auto-send seconds snap to the offered choices', () {
    expect(normalizeAutoSendSeconds(3), 3);
    expect(normalizeAutoSendSeconds(9), 5);
    expect(normalizeAutoSendSeconds(0), 2);
    expect(normalizeAutoSendSeconds(null), 2);
  });

  test('the wake phrase is "hey mind"; the old saved default is not read', () {
    final s = AppSettings.fromMap(const {'wakeWordPhrase': 'hey local mind'});
    expect(s.wakePhrase, 'hey mind');
    final r = AppSettings.fromMap(
      AppSettings(wakePhrase: 'hey jarvis').toMap(),
    );
    expect(r.wakePhrase, 'hey jarvis');
  });

  test('Whisper settings: automatic engine, the multilingual small model', () {
    final s = AppSettings.fromMap(const <String, dynamic>{});
    expect(s.dictationEngine, 'auto');
    expect(s.whisperModel, 'small');
    expect(s.dictationVocab, defaultDictationVocab);
    expect(s.dictationSimplifiedChinese, isTrue);
    final r = AppSettings.fromMap(
      AppSettings(
        dictationEngine: 'phone',
        whisperModel: 'base.en',
        dictationVocab: 'AXN',
        dictationSimplifiedChinese: false,
      ).toMap(),
    );
    expect(r.dictationEngine, 'phone');
    expect(r.whisperModel, 'base.en');
    expect(r.dictationVocab, 'AXN');
    expect(r.dictationSimplifiedChinese, isFalse);
  });
}
