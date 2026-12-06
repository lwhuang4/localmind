import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/logger/app_logger.dart';
import '../../settings/data/models/app_settings.dart';
import 'whisper_backend.dart';
import 'whisper_dictation.dart';

/// A whisper.cpp model LocalMind can download (the files and SHA-256s
/// PerfTrack pins in remote_api.py; from ggerganov/whisper.cpp on Hugging
/// Face, MIT).
class WhisperModel {
  const WhisperModel(this.name, this.file, this.bytes, this.sha256);
  final String name;
  final String file;
  final int bytes;
  final String sha256;

  /// Multilingual (Mandarin): the names without '.en'.
  bool get multilingual => !name.endsWith('.en');

  String get url =>
      'https://huggingface.co/ggerganov/whisper.cpp/resolve/main/$file';

  int get megabytes => (bytes / (1 << 20)).round();
}

const whisperModels = [
  WhisperModel(
    'base.en',
    'ggml-base.en-q5_1.bin',
    59721011,
    '4baf70dd0d7c4247ba2b81fafd9c01005ac77c2f9ef064e00dcf195d0e2fdd2f',
  ),
  WhisperModel(
    'small.en',
    'ggml-small.en-q5_1.bin',
    190098681,
    'bfdff4894dcb76bbf647d56263ea2a96645423f1669176f4844a1bf8e478ad30',
  ),
  WhisperModel(
    'small',
    'ggml-small-q5_1.bin',
    190085487,
    'ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb',
  ),
];

/// The user's default (2026-12-05): the multilingual small, for English and
/// Mandarin (PerfTrack's default is small.en).
const defaultWhisperModel = 'small';

WhisperModel whisperModelNamed(String name) => whisperModels.firstWhere(
  (m) => m.name == name,
  orElse: () => whisperModels.firstWhere((m) => m.name == defaultWhisperModel),
);

/// Downloads, checks and deletes the models in the app's support folder.
class WhisperModelStore {
  WhisperModelStore({
    required this.backend,
    Future<Directory> Function()? baseDir,
    Dio? dio,
  }) : _baseDir = baseDir ?? getApplicationSupportDirectory,
       _dio = dio ?? Dio();

  final WhisperBackend backend;
  final Future<Directory> Function() _baseDir;
  final Dio _dio;

  Future<File> fileFor(WhisperModel m) async =>
      File('${(await _baseDir()).path}/whisper/${m.file}');

  /// The model's file when it is fully there (its size is right).
  Future<File?> installed(WhisperModel m) async {
    final f = await fileFor(m);
    return await f.exists() && await f.length() == m.bytes ? f : null;
  }

  /// Downloads [m] to a .part file, checks size and SHA-256, then renames
  /// it. [onProgress] gets 0..1.
  Future<File> download(
    WhisperModel m, {
    void Function(double progress)? onProgress,
    CancelToken? cancel,
  }) async {
    final f = await fileFor(m);
    await f.parent.create(recursive: true);
    final part = File('${f.path}.part');
    try {
      await _dio.download(
        m.url,
        part.path,
        cancelToken: cancel,
        onReceiveProgress: (got, total) {
          final all = total > 0 ? total : m.bytes;
          onProgress?.call((got / all).clamp(0.0, 1.0));
        },
      );
      final size = await part.length();
      if (size != m.bytes) {
        throw StateError('The download is $size bytes, not ${m.bytes}');
      }
      final sum = await backend.sha256(part.path);
      if (sum != m.sha256) {
        throw StateError('The download is damaged (SHA-256 $sum)');
      }
      return await part.rename(f.path);
    } finally {
      if (await part.exists()) await part.delete();
    }
  }

  Future<void> delete(WhisperModel m) async {
    final f = await fileFor(m);
    if (await f.exists()) await f.delete();
  }
}

/// The chosen Whisper model's file when dictation should use it (engine
/// 'auto' or 'whisper', on Android, the model downloaded), else null.
Future<String?> installedWhisperModelPath(AppSettings s) async {
  if (s.dictationEngine == 'phone' ||
      defaultTargetPlatform != TargetPlatform.android) {
    return null;
  }
  try {
    final store = WhisperModelStore(backend: ChannelWhisperBackend());
    return (await store.installed(whisperModelNamed(s.whisperModel)))?.path;
  } catch (e) {
    Log.warning('Whisper model lookup failed: $e');
    return null;
  }
}

/// Finds the Whisper model for dictation (tests return null or a path).
final whisperModelPathProvider =
    Provider<Future<String?> Function(AppSettings settings)>(
      (ref) => installedWhisperModelPath,
    );

/// What Whisper is told the language is: 'en' for the .en models; for the
/// multilingual one the dictation Language setting ('' = detect, zh / cmn =
/// Mandarin, else its language code).
String whisperLanguageFor(WhisperModel model, String locale) {
  if (!model.multilingual) return 'en';
  final id = locale.trim().toLowerCase();
  if (id.isEmpty) return 'auto';
  if (id.startsWith('zh') || id.startsWith('cmn')) return 'zh';
  return id.split(RegExp('[-_]')).first;
}

/// Whisper's options for a dictation with the model at [path].
WhisperDictationOptions whisperOptionsFor(
  AppSettings s,
  String path, {
  required bool continuous,
}) => WhisperDictationOptions(
  modelPath: path,
  continuous: continuous,
  vocab: s.dictationVocab,
  lang: whisperLanguageFor(
    whisperModelNamed(s.whisperModel),
    s.dictationLocale,
  ),
  simplified: s.dictationSimplifiedChinese,
);

/// The model store (tests give a fake).
final whisperModelStoreProvider = Provider<WhisperModelStore>(
  (ref) => WhisperModelStore(backend: ChannelWhisperBackend()),
);

/// Whether the model [name] is on the phone.
final whisperModelInstalledProvider = FutureProvider.family<bool, String>((
  ref,
  name,
) async {
  try {
    final store = ref.read(whisperModelStoreProvider);
    return await store.installed(whisperModelNamed(name)) != null;
  } catch (_) {
    return false;
  }
});
