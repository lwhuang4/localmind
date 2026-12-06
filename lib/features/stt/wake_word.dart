import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

/// What spots the wake phrase in audio (sherpa in the app, a fake in tests).
abstract class KeywordEngine {
  /// Feeds 16 kHz samples; the keyword's tag (e.g. 'hey_mind') when heard.
  String? accept(Float32List samples);
  void dispose();
}

/// The KWS model files (sherpa-onnx-kws-zipformer-gigaspeech-3.3M, Apache-2.0)
/// in assets/models/kws/.
const kwsEncoder = 'encoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx';
const kwsDecoder = 'decoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx';
const kwsJoiner = 'joiner-epoch-12-avg-2-chunk-16-left-64.int8.onnx';
const kwsTokens = 'tokens.txt';

/// Copies the KWS model from the assets to the app's support folder once
/// (sherpa reads files); returns the folder.
Future<String> kwsModelDir() async {
  final dir = Directory('${(await getApplicationSupportDirectory()).path}/kws');
  await dir.create(recursive: true);
  for (final name in const [kwsEncoder, kwsDecoder, kwsJoiner, kwsTokens]) {
    final data = await rootBundle.load('assets/models/kws/$name');
    final file = File('${dir.path}/$name');
    if (!await file.exists() || await file.length() != data.lengthInBytes) {
      await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
    }
  }
  return dir.path;
}

/// sherpa-onnx's keyword spotter with one phrase ([keywordLine], from
/// wakeKeywordLine) at [threshold] (wakeThreshold).
class SherpaKeywordEngine implements KeywordEngine {
  SherpaKeywordEngine._(this._spotter, this._stream);

  /// [modelDir] holds the model files; [libraryPath] is for tests on the Mac
  /// (the app loads sherpa's own library).
  factory SherpaKeywordEngine.create({
    required String modelDir,
    required String keywordLine,
    required double threshold,
    String? libraryPath,
  }) {
    sherpa.initBindings(libraryPath);
    final config = sherpa.KeywordSpotterConfig(
      model: sherpa.OnlineModelConfig(
        transducer: sherpa.OnlineTransducerModelConfig(
          encoder: '$modelDir/$kwsEncoder',
          decoder: '$modelDir/$kwsDecoder',
          joiner: '$modelDir/$kwsJoiner',
        ),
        tokens: '$modelDir/$kwsTokens',
        numThreads: 1,
        debug: false,
      ),
      keywordsBuf: keywordLine,
      keywordsBufSize: utf8.encode(keywordLine).length,
      keywordsThreshold: threshold,
      maxActivePaths: 4,
    );
    final spotter = sherpa.KeywordSpotter(config);
    return SherpaKeywordEngine._(spotter, spotter.createStream());
  }

  final sherpa.KeywordSpotter _spotter;
  final sherpa.OnlineStream _stream;

  @override
  String? accept(Float32List samples) {
    _stream.acceptWaveform(samples: samples, sampleRate: 16000);
    while (_spotter.isReady(_stream)) {
      _spotter.decode(_stream);
      final keyword = _spotter.getResult(_stream).keyword;
      if (keyword.isNotEmpty) {
        _spotter.reset(_stream);
        return keyword;
      }
    }
    return null;
  }

  @override
  void dispose() {
    _stream.free();
    _spotter.free();
  }
}

/// One phrase -> one wake: hits within [cooldown] of the last are ignored.
class WakeWordSpotter {
  WakeWordSpotter(
    this.engine, {
    this.cooldown = const Duration(seconds: 2),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final KeywordEngine engine;
  final Duration cooldown;
  final DateTime Function() _clock;
  DateTime? _last;

  /// True when the phrase was just heard.
  bool accept(Float32List samples) {
    if (engine.accept(samples) == null) return false;
    final now = _clock();
    final last = _last;
    if (last != null && now.difference(last) < cooldown) return false;
    _last = now;
    return true;
  }
}
