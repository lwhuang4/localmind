import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart' show FlutterTts;

import '../../../core/models/enums.dart';

import '../providers/tts_providers.dart';
import 'shared_flutter_tts.dart';
import 'system_tts_configuration.dart';

/// Speaks a one-line sample in a voice the user just picked, then gives the
/// engine back the voice it had (the 93d7bee rule: `getDefaultVoice` +
/// `setVoice`, never `setLanguage`). Picking another voice stops the sample
/// that is still playing.
class VoicePreview {
  /// [stopReading] ends a reading in progress first, so the reader ignores
  /// the sample's events (they arrive on the app's one FlutterTts).
  VoicePreview({FlutterTts Function()? tts, this.stopReading})
    : _ttsFactory = tts ?? (() => sharedFlutterTts);

  final FlutterTts Function() _ttsFactory;
  final Future<void> Function()? stopReading;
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
    await stopReading?.call();
    if (generation != _generation) return;
    final tts = _tts ??= _ttsFactory();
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

final voicePreviewProvider = Provider<VoicePreview>(
  (ref) => VoicePreview(
    stopReading: () async {
      if (ref.read(ttsProvider).isSpeaking) {
        await ref.read(ttsProvider.notifier).stop();
      }
    },
  ),
);

/// The sample a bundled voice (Piper, Kitten…) reads when picked.
String voicePreviewSample(Voice voice) {
  final lang = (voice.language ?? '').toLowerCase();
  return lang.startsWith('zh') || lang.startsWith('cmn')
      ? VoicePreview.zhSample
      : VoicePreview.enSample;
}
