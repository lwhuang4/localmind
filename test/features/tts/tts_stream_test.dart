// Reading a reply while it streams (t90): parts join one reading that stays
// on until the last part is spoken.
import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:localmind/core/models/enums.dart';
import 'package:localmind/core/providers/app_providers.dart';
import 'package:localmind/features/settings/data/models/app_settings.dart';
import 'package:localmind/features/tts/data/piper_tts_downloader.dart';
import 'package:localmind/features/tts/data/piper_tts_model.dart';
import 'package:localmind/features/tts/providers/tts_model_providers.dart';
import 'package:localmind/features/tts/providers/tts_providers.dart';
import 'package:localmind/features/tts/providers/tts_worker.dart';

EngineId engine = EngineId.system;

class _Settings extends SettingsNotifier {
  @override
  AppSettings build() =>
      AppSettings(ttsEngine: engine, ttsProcessMarkdown: false);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const flutterTts = MethodChannel('flutter_tts');
  const audioSession = MethodChannel('com.ryanheise.audio_session');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final spoken = <String>[];
  late ProviderContainer container;
  late TtsNotifier tts;
  late _StreamPlayer player;

  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> platform(String method, [Object? args]) =>
      messenger.handlePlatformMessage(
        'flutter_tts',
        const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
        (_) {},
      );

  setUp(() {
    spoken.clear();
    messenger.setMockMethodCallHandler(flutterTts, (call) async {
      if (call.method == 'speak') spoken.add(call.arguments as String);
      if (call.method == 'getDefaultVoice') return <String, String>{};
      return 1;
    });
    messenger.setMockMethodCallHandler(audioSession, (_) async => null);
  });

  void makeContainer(EngineId e) {
    engine = e;
    player = _StreamPlayer();
    container = ProviderContainer.test(
      overrides: [
        ttsProvider.overrideWith(
          () => TtsNotifier(player: player, workerEntry: _fakeWorker),
        ),
        settingsProvider.overrideWith(_Settings.new),
        piperTtsDownloaderProvider.overrideWithValue(_Downloader()),
      ],
    );
    tts = container.read(ttsProvider.notifier);
  }

  tearDown(() {
    messenger.setMockMethodCallHandler(flutterTts, null);
    messenger.setMockMethodCallHandler(audioSession, null);
  });

  group('phone voice', () {
    setUp(() => makeContainer(EngineId.system));

    test('parts are spoken in order as they arrive; the reading stays on '
        'between them and ends after the last', () async {
      tts.beginStream(messageId: 'm1');
      tts.appendStream('m1', 'The capital is Paris.');
      await settle();
      expect(spoken, ['The capital is Paris.']);
      expect(container.read(ttsProvider).isSpeaking, isTrue);

      tts.appendStream('m1', 'It sits on the Seine.');
      await settle();
      expect(spoken, hasLength(1)); // queued behind the first

      await platform('speak.onComplete');
      await settle();
      expect(spoken, ['The capital is Paris.', 'It sits on the Seine.']);

      // Caught up with the reply: still reading, waiting for more.
      await platform('speak.onComplete');
      await settle();
      expect(container.read(ttsProvider).isSpeaking, isTrue);
      tts.appendStream('m1', 'Bon voyage!');
      await settle();
      expect(spoken.last, 'Bon voyage!');

      tts.endStream('m1');
      await platform('speak.onComplete');
      await settle();
      expect(container.read(ttsProvider).isSpeaking, isFalse);
    });

    test('the highlight offset runs on across parts', () async {
      tts.beginStream(messageId: 'm1');
      tts.appendStream('m1', 'One two.');
      tts.appendStream('m1', 'Three four.');
      await settle();
      await platform('speak.onComplete');
      await settle();
      await platform('speak.onProgress', {
        'text': 'Three four.',
        'start': 6,
        'end': 10,
        'word': 'four',
      });
      final s = container.read(ttsProvider);
      expect(s.playingContent, 'One two. Three four.');
      expect(s.playingContent!.substring(s.spokenCharOffset), 'four.');
    });

    test('stop ends the stream: no more parts are read', () async {
      tts.beginStream(messageId: 'm1');
      tts.appendStream('m1', 'One.');
      tts.appendStream('m1', 'Two.');
      await settle();
      await tts.stop();
      tts.appendStream('m1', 'Three.');
      await platform('speak.onComplete');
      await settle();
      expect(spoken, ['One.']);
      expect(container.read(ttsProvider).isSpeaking, isFalse);
      expect(tts.isStreaming('m1'), isFalse);
    });

    test('a reply that ends before its first part is never started', () async {
      tts.beginStream(messageId: 'm1');
      tts.endStream('m1');
      tts.appendStream('m1', 'Late.');
      await settle();
      expect(spoken, isEmpty);
    });
  });

  group('phone voice, Chinese (t93)', () {
    setUp(() => makeContainer(EngineId.system));

    int offset() => container.read(ttsProvider).spokenCharOffset;

    test('without word positions from the engine, the highlight moves at '
        'the pace Chinese is read', () async {
      unawaited(tts.speak('今天天气很好。我们去公园散步吧。', messageId: 'm1'));
      await settle();
      await platform('speak.onStart');
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      // ~4.5 characters a second: the 5th character, not the 13th.
      expect(offset(), inInclusiveRange(3, 6));
      await tts.stop();
    });

    test('a streamed reading keeps moving when a Chinese part brings no '
        'word positions after an English part that did', () async {
      tts.beginStream(messageId: 'm1');
      tts.appendStream('m1', 'Hello there.');
      await settle();
      await platform('speak.onStart');
      await platform('speak.onProgress', {
        'text': 'Hello there.',
        'start': 6,
        'end': 11,
        'word': 'there',
      });
      expect(offset(), 6);
      tts.appendStream('m1', '今天天气很好。');
      await settle();
      await platform('speak.onComplete');
      await settle();
      expect(spoken.last, '今天天气很好。');
      await platform('speak.onStart');
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final s = container.read(ttsProvider);
      final base = 'Hello there. '.length;
      expect(offset(), inInclusiveRange(base, base + 3));
      expect(s.playingContent!.substring(offset()), startsWith('天'));
      await tts.stop();
    });
  });

  group('Piper/Kitten', () {
    setUp(() => makeContainer(EngineId.piper));

    test('parts join the playlist; when the player has caught up it goes on '
        'with the next part, and ends after the last', () async {
      tts.beginStream(messageId: 'm1');
      tts.appendStream('m1', 'First part.');
      tts.appendStream('m1', 'Second part.'); // while the first is set up
      await settle();
      await _until(() => player.sources.length == 2);
      expect(player.plays, 1);
      expect(container.read(ttsProvider).chunks, [
        'First part.',
        'Second part.',
      ]);

      // Played both: caught up with the reply.
      player.index(1);
      player.complete();
      await settle();
      expect(container.read(ttsProvider).isSpeaking, isTrue);

      tts.appendStream('m1', 'Third part.');
      await _until(() => player.sources.length == 3);
      await settle();
      expect(player.seeks, [2]);
      expect(player.plays, 2);

      tts.endStream('m1');
      player.index(2);
      player.complete();
      await settle();
      expect(container.read(ttsProvider).isSpeaking, isFalse);
    });

    test('sentences beyond the look-ahead are made together', () async {
      tts.beginStream(messageId: 'm1');
      tts.appendStream('m1', 'One.');
      await settle();
      await _until(() => player.sources.isNotEmpty);
      for (final part in ['Two.', 'Three.', 'Four.', 'Five.']) {
        tts.appendStream('m1', part);
      }
      await settle();
      // One is playing, Two and Three are being made: Four and Five wait
      // together.
      expect(container.read(ttsProvider).chunks, [
        'One.',
        'Two.',
        'Three.',
        'Four. Five.',
      ]);
      await tts.stop();
    });
  });
}

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(done(), isTrue);
}

void _fakeWorker(SendPort responses) {
  final requests = ReceivePort();
  responses.send(requests.sendPort);
  requests.listen((request) {
    if (request is TtsInitRequest) {
      responses.send(TtsWorkerResponse(isInitResponse: true));
    } else if (request is TtsSynthesizeRequest) {
      final bytes = ByteData(44)
        ..setUint32(24, 16000, Endian.little)
        ..setUint32(40, 3200, Endian.little);
      responses.send(
        TtsWorkerResponse(
          chunkIndex: request.chunkIndex,
          sessionId: request.sessionId,
          wavBytes: bytes.buffer.asUint8List(),
        ),
      );
    }
  });
}

class _Downloader extends PiperTtsDownloader {
  @override
  Future<Set<PiperTtsModelVariant>> getDownloadedVariants() async => {};
  @override
  Future<String?> getModelPath(PiperTtsModelVariant variant) async => 'model';
  @override
  Future<String?> getTokensPath(PiperTtsModelVariant variant) async => 'tokens';
  @override
  Future<Directory> getDataDir(PiperTtsModelVariant variant) async =>
      Directory.systemTemp;
}

class _StreamPlayer extends Fake implements AudioPlayer {
  final _states = StreamController<PlayerState>.broadcast();
  final _indexes = StreamController<int?>.broadcast();
  final sources = <AudioSource>[];
  final seeks = <int?>[];
  int plays = 0;

  void complete() => _states.add(PlayerState(true, ProcessingState.completed));
  void index(int i) => _indexes.add(i);

  @override
  Stream<PlayerState> get playerStateStream => _states.stream;
  @override
  Stream<PlaybackEvent> get playbackEventStream => const Stream.empty();
  @override
  Stream<int?> get currentIndexStream => _indexes.stream;
  @override
  Stream<Duration> get positionStream => const Stream.empty();
  @override
  Stream<Duration?> get durationStream => const Stream.empty();
  @override
  Duration get position => Duration.zero;
  @override
  Duration? get duration => null;
  @override
  int? get currentIndex => null;

  @override
  Future<Duration?> setAudioSources(
    List<AudioSource> audioSources, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
    ShuffleOrder? shuffleOrder,
  }) async {
    sources
      ..clear()
      ..addAll(audioSources);
    return const Duration(milliseconds: 100);
  }

  @override
  Future<void> addAudioSource(AudioSource audioSource) async =>
      sources.add(audioSource);
  @override
  Future<void> play() async => plays++;
  @override
  Future<void> seek(Duration? position, {int? index}) async => seeks.add(index);
  @override
  Future<void> setSpeed(double speed) async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> clearAudioSources() async => sources.clear();
  @override
  Future<void> dispose() async {}
}
