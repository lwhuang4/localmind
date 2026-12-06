import 'dart:typed_data';

import 'package:flutter/services.dart';

/// One transcription: the text (after the native noise filter), Whisper's
/// highest no-speech probability, its language and the time taken.
class WhisperResult {
  const WhisperResult({
    required this.text,
    this.noSpeech = 0,
    this.lang = '',
    this.ms = 0,
  });
  final String text;
  final double noSpeech;
  final String lang;
  final int ms;
}

/// whisper.cpp on the phone (WhisperNative.kt); a fake in tests.
abstract class WhisperBackend {
  /// Loads the model at [path] (frees one already loaded).
  Future<void> load(String path);

  /// [pcm] = 16 kHz mono floats. [fallback]: 0 partial (one greedy pass),
  /// 1 final (temperature fallback), 2 a sampled re-decode.
  Future<WhisperResult> transcribe(
    Float32List pcm, {
    required int threads,
    required int audioCtx,
    required String prompt,
    required int beam,
    required int fallback,
    required String lang,
  });

  Future<void> free();

  /// The SHA-256 (hex) of the file at [path].
  Future<String> sha256(String path);
}

class ChannelWhisperBackend implements WhisperBackend {
  static const _channel = MethodChannel('localmind/whisper');

  @override
  Future<void> load(String path) =>
      _channel.invokeMethod<String>('load', {'path': path});

  @override
  Future<WhisperResult> transcribe(
    Float32List pcm, {
    required int threads,
    required int audioCtx,
    required String prompt,
    required int beam,
    required int fallback,
    required String lang,
  }) async {
    final map = (await _channel.invokeMapMethod<String, Object?>('transcribe', {
      'pcm': pcm,
      'threads': threads,
      'audioCtx': audioCtx,
      'prompt': prompt,
      'beam': beam,
      'fallback': fallback,
      'lang': lang,
    }))!;
    return WhisperResult(
      text: map['text'] as String? ?? '',
      noSpeech: (map['noSpeech'] as num?)?.toDouble() ?? 0,
      lang: map['lang'] as String? ?? '',
      ms: (map['ms'] as num?)?.toInt() ?? 0,
    );
  }

  @override
  Future<void> free() => _channel.invokeMethod<void>('free');

  @override
  Future<String> sha256(String path) async =>
      (await _channel.invokeMethod<String>('sha256', {'path': path}))!;
}
