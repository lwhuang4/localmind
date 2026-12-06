import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';

import 'system_tts_configuration.dart';

/// Speaks a one-line sample in a voice the user just picked, then gives the
/// engine back the voice it had (the 93d7bee rule: `getDefaultVoice` +
/// `setVoice`, never `setLanguage`). Picking another voice stops the sample
/// that is still playing.
class VoicePreview {
  static const zhSample = '你好，这是中文语音。';
  static const enSample = 'Hello, this is the selected voice.';

  FlutterTts? _tts;
  int _generation = 0;

  static bool soundsChinese(Map<String, String> voice) {
    final locale =
        (voice['locale'] ?? voice['language'] ?? voice['identifier'] ?? '')
            .toLowerCase();
    return locale.startsWith('zh') || locale.startsWith('cmn');
  }

  Future<void> play(Map<String, String> voice) async {
    final generation = ++_generation;
    final tts = _tts ??= FlutterTts();
    Map<String, String>? previous;
    var switched = false;
    try {
      // Any sample still playing must not bleed into this one.
      await tts.stop();
      if (generation != _generation) return;
      previous = await SystemTtsConfiguration.defaultVoice(tts);
      await tts.setVoice(voice);
      switched = true;
      await tts.awaitSpeakCompletion(true);
      await tts.speak(soundsChinese(voice) ? zhSample : enSample);
    } catch (_) {
      // No engine (tests, unsupported platform): nothing to hear.
    }
    if (!switched || generation != _generation) return;
    try {
      if (previous != null) {
        await tts.setVoice(previous);
      } else {
        await tts.clearVoice();
      }
    } catch (_) {}
  }

  Future<void> stop() async {
    _generation++;
    try {
      await _tts?.stop();
    } catch (_) {}
  }
}

final voicePreviewProvider = Provider<VoicePreview>((ref) => VoicePreview());
