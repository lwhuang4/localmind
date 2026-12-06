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
    expect(s.talkOver, isFalse);
    expect(s.wakeWordEnabled, isFalse);
    expect(s.wakeWordPhrase, 'hey local mind');
    expect(s.wakeWordChime, isTrue);
    expect(s.wakeWordSensitivity, 'normal');
  });

  test('voice settings round-trip', () {
    final s = AppSettings(
      dictationAutoSend: false,
      dictationAutoSendSeconds: 5,
      hubTtsUrl: 'https://hub:8443',
      hubTtsVoiceEn: 'Piper - Amy',
      talkOver: true,
      wakeWordEnabled: true,
      wakeWordSensitivity: 'high',
    );
    final r = AppSettings.fromMap(s.toMap());
    expect(r.dictationAutoSend, isFalse);
    expect(r.dictationAutoSendSeconds, 5);
    expect(r.hubTtsUrl, 'https://hub:8443');
    expect(r.hubTtsVoiceEn, 'Piper - Amy');
    expect(r.talkOver, isTrue);
    expect(r.wakeWordEnabled, isTrue);
    expect(r.wakeWordSensitivity, 'high');
  });

  test('auto-send seconds snap to the offered choices', () {
    expect(normalizeAutoSendSeconds(3), 3);
    expect(normalizeAutoSendSeconds(9), 5);
    expect(normalizeAutoSendSeconds(0), 2);
    expect(normalizeAutoSendSeconds(null), 2);
  });
}
