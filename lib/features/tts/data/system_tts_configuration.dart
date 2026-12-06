import 'dart:convert';

import 'package:flutter_tts/flutter_tts.dart';

import '../utils/tts_text_processor.dart';

/// Keeps the app aligned with Android's chosen TTS engine. Each engine owns
/// its default voice/language; forcing en-US can disable third-party voices.
class SystemTtsConfiguration {
  String? _engine;
  bool _zhApplied = false;

  Future<void> prepare(FlutterTts tts, {required bool isAndroid}) async {
    if (!isAndroid) return;
    final selected = await tts.getDefaultEngine;
    if (selected is! String || selected.trim().isEmpty) return;
    if (selected == _engine) return;
    // setEngine completes after native initialization and reports failures.
    await tts.setEngine(selected);
    _engine = selected;
  }

  /// PerfTrack's per-language voice rule: only a reply detected as Chinese
  /// uses the saved Chinese voice, and it never lingers onto English — the
  /// next non-Chinese reply goes back to the engine's own default voice.
  /// Does nothing while no Chinese voice is saved ([zhVoiceJson] empty).
  Future<void> applySpeechLanguage(
    FlutterTts tts, {
    required String text,
    required String zhVoiceJson,
  }) async {
    final zhVoice = _decodeVoice(zhVoiceJson);
    if (zhVoice != null && TtsTextProcessor.speechLanguage(text) == 'zh-CN') {
      await tts.setLanguage('zh-CN');
      await tts.setVoice(zhVoice);
      _zhApplied = true;
      return;
    }
    if (_zhApplied) {
      await tts.clearVoice();
      await tts.setLanguage('en-US');
      _zhApplied = false;
    }
  }

  /// The voice as `flutter_tts` reported it from `getVoices` (Android needs
  /// `name` + `locale`, iOS `identifier`), or null when unusable.
  static Map<String, String>? _decodeVoice(String json) {
    if (json.isEmpty) return null;
    try {
      final decoded = jsonDecode(json);
      if (decoded is! Map) return null;
      final voice = <String, String>{
        for (final e in decoded.entries)
          if (e.key is String && e.value is String)
            e.key as String: e.value as String,
      };
      return voice.isEmpty ? null : voice;
    } catch (_) {
      return null;
    }
  }
}
