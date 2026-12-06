import 'dart:convert';

import 'package:flutter_tts/flutter_tts.dart';

import '../utils/tts_text_processor.dart';

/// Keeps the app aligned with Android's chosen TTS engine. Each engine owns
/// its default voice/language; forcing en-US can disable third-party voices.
class SystemTtsConfiguration {
  String? _engine;
  bool _zhApplied = false;

  /// The engine's own voice before a Chinese reply switched it (restored
  /// after); null = none reported.
  Map<String, String>? _restoreVoice;

  Future<void> prepare(FlutterTts tts, {required bool isAndroid}) async {
    if (!isAndroid) return;
    final selected = await tts.getDefaultEngine;
    if (selected is! String || selected.trim().isEmpty) return;
    if (selected == _engine) return;
    // setEngine completes after native initialization and reports failures.
    await tts.setEngine(selected);
    _engine = selected;
    // A new engine starts with its own default voice.
    _zhApplied = false;
    _restoreVoice = null;
  }

  /// PerfTrack's per-language voice rule: only a reply detected as Chinese
  /// uses the saved Chinese voice, and it never lingers onto English — the
  /// next non-Chinese reply gets back the voice the engine had before (its
  /// default voice and locale; never a forced language). Does nothing while
  /// no Chinese voice is saved ([zhVoiceJson] empty).
  Future<void> applySpeechLanguage(
    FlutterTts tts, {
    required String text,
    required String zhVoiceJson,
  }) async {
    final zhVoice = _decodeVoice(zhVoiceJson);
    if (zhVoice != null && TtsTextProcessor.speechLanguage(text) == 'zh-CN') {
      if (!_zhApplied) _restoreVoice = await _defaultVoice(tts);
      await tts.setLanguage('zh-CN');
      await tts.setVoice(zhVoice);
      _zhApplied = true;
      return;
    }
    if (_zhApplied) {
      final previous = _restoreVoice;
      if (previous != null) {
        await tts.setVoice(previous);
      } else {
        await tts.clearVoice();
      }
      _zhApplied = false;
      _restoreVoice = null;
    }
  }

  static Future<Map<String, String>?> _defaultVoice(FlutterTts tts) async {
    try {
      final raw = await tts.getDefaultVoice;
      if (raw is! Map) return null;
      final voice = <String, String>{
        for (final e in raw.entries)
          if (e.key is String && e.value is String)
            e.key as String: e.value as String,
      };
      return voice['name'] == null ? null : voice;
    } catch (_) {
      return null;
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
