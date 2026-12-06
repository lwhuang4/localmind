import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/stt/whisper/whisper_backend.dart';
import 'package:localmind/features/stt/whisper/whisper_dictation.dart';

class _Call {
  _Call(this.samples, this.prompt, this.beam, this.fallback, this.lang);
  final int samples;
  final String prompt;
  final int beam, fallback;
  final String lang;
}

class _FakeBackend implements WhisperBackend {
  final calls = <_Call>[];
  final replies = <String>[];
  String? loaded;
  bool failLoad = false;
  Duration took = Duration.zero;
  void Function(Duration)? advance;
  String lang = '';
  Completer<void>? gate;

  @override
  Future<void> load(String path) async {
    if (failLoad) throw StateError('bad model');
    loaded = path;
  }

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
    calls.add(_Call(pcm.length, prompt, beam, fallback, lang));
    advance?.call(took);
    await gate?.future;
    return WhisperResult(
      text: replies.isEmpty ? '' : replies.removeAt(0),
      lang: this.lang,
    );
  }

  @override
  Future<void> free() async => loaded = null;

  @override
  Future<String> sha256(String path) async => '';
}

void main() {
  late _FakeBackend backend;
  late StreamController<Int16List> mic;
  late double p;
  late DateTime now;
  late WhisperDictation d;
  late List<String> finals;
  late List<String> partials;
  late List<String?> ends;

  setUp(() {
    backend = _FakeBackend();
    mic = StreamController<Int16List>.broadcast();
    p = 0;
    now = DateTime(2026, 12, 5);
    backend.advance = (t) => now = now.add(t);
    d = WhisperDictation(
      backend: backend,
      mic: () => mic.stream,
      loadProb: () async =>
          (_) => p,
      clock: () => now,
      threads: 4,
    );
    finals = [];
    partials = [];
    ends = [];
  });

  Future<void> say(int ms, double prob) async {
    p = prob;
    for (var i = 0; i < ms ~/ 20; i++) {
      now = now.add(const Duration(milliseconds: 20));
      mic.add(Int16List(320));
    }
    await pumpEventQueue();
  }

  Future<void> start({
    bool continuous = false,
    String vocab = 'AXN, LP9',
    String lang = 'en',
    bool live = false,
  }) => d.start(
    WhisperDictationOptions(
      modelPath: '/m/small.bin',
      continuous: continuous,
      vocab: vocab,
      lang: lang,
    ),
    onFinal: finals.add,
    onPartial: live ? partials.add : null,
    onEnd: ends.add,
  );

  /// Like [say], one frame at a time, letting queued work run in between.
  Future<void> talk(int ms, double prob) async {
    p = prob;
    for (var i = 0; i < ms ~/ 20; i++) {
      now = now.add(const Duration(milliseconds: 20));
      mic.add(Int16List(320));
      await pumpEventQueue(times: 2);
    }
  }

  List<_Call> live() => backend.calls.where((c) => c.fallback == 0).toList();

  test('an utterance is transcribed and cleaned; one-shot then ends', () async {
    backend.replies.add('Send it. Send it. Send it. Thanks for watching.');
    await start();
    expect(backend.loaded, '/m/small.bin');
    await say(500, 0);
    await say(1500, 0.9);
    await say(800, 0.1);
    expect(finals, ['Send it.']);
    expect(ends, [null]);
    expect(mic.hasListener, isFalse);
    expect(backend.calls.single.beam, 5);
    expect(backend.calls.single.fallback, 1);
  });

  test(
    'the word list is the prompt from 2.5 s; Mandarin gets the nudge',
    () async {
      backend.replies.addAll(['one', 'two', '三']);
      await start(continuous: true);
      await say(1500, 0.9);
      await say(800, 0.1);
      await say(3000, 0.9);
      await say(800, 0.1);
      expect(backend.calls[0].prompt, '');
      expect(backend.calls[1].prompt, 'AXN, LP9.');
      await d.stop(flush: false);
      await start(continuous: true, lang: 'zh');
      await say(3000, 0.9);
      await say(800, 0.1);
      expect(backend.calls[2].prompt, '以下是普通话的句子。 AXN, LP9.');
      expect(backend.calls[2].lang, 'zh');
    },
  );

  test('a loop is decoded again, sampled, and the better one kept', () async {
    backend.replies.addAll([
      'go go go go go go go go go go go go',
      'go to the station',
    ]);
    await start();
    await say(1500, 0.9);
    await say(800, 0.1);
    expect(backend.calls, hasLength(2));
    expect(backend.calls[1].fallback, 2);
    expect(backend.calls[1].beam, 1);
    expect(backend.calls[1].prompt, '');
    expect(finals, ['go to the station']);
  });

  test('a slow final drops beam search for the next ones', () async {
    backend.replies.addAll(['one', 'two']);
    backend.took = const Duration(milliseconds: 1600);
    await start(continuous: true);
    await say(1500, 0.9);
    await say(800, 0.1);
    await say(1500, 0.9);
    await say(800, 0.1);
    expect(backend.calls.map((c) => c.beam), [5, 1]);
  });

  test('traditional Chinese comes out simplified', () async {
    backend.replies.add('請幫我總結會議');
    await start(lang: 'zh');
    await say(1500, 0.9);
    await say(800, 0.1);
    expect(finals, ['请帮我总结会议']);
  });

  test('Stop while talking still sends the words so far', () async {
    backend.replies.add('half a sentence');
    await start(continuous: true);
    await say(1500, 0.9);
    await d.stop();
    await pumpEventQueue();
    expect(finals, ['half a sentence']);
    expect(mic.hasListener, isFalse);
  });

  test('quiet ends it: 8 s without words, or 120 s when continuous', () async {
    await start();
    await say(8100, 0);
    expect(ends, [null]);
    ends.clear();
    await start(continuous: true);
    await say(60000, 0);
    expect(ends, isEmpty);
    await say(61000, 0);
    expect(ends, [null]);
  });

  test('a model that does not load ends it with the error', () async {
    backend.failLoad = true;
    await start();
    expect(ends.single, contains('could not load'));
    expect(mic.hasListener, isFalse);
  });

  test(
    'live words: ~900 ms in, then every 1.2 s; the final replaces them',
    () async {
      backend.replies.addAll(['what', 'what is the', 'what is the weather']);
      await start(continuous: true, live: true);
      await talk(500, 0);
      await talk(3000, 0.9);
      expect(partials, ['what', 'what is the', 'what is the weather']);
      expect(live().map((c) => c.beam), [1, 1, 1]);
      backend.replies.add('What is the weather?');
      await talk(800, 0.1);
      expect(finals, ['What is the weather?']);
      expect(partials, hasLength(3));
    },
  );

  test('a long utterance: live words of the newest 6 s, with "… "', () async {
    backend.replies.addAll(List.filled(10, 'words'));
    await start(continuous: true, live: true);
    await talk(8000, 0.9);
    expect(live().last.samples, 6000 * 16);
    expect(partials.last, '… words');
  });

  test('no live words while a transcription is running', () async {
    backend.replies.addAll(['one', 'two']);
    backend.gate = Completer<void>();
    await start(continuous: true, live: true);
    await talk(3000, 0.9);
    expect(backend.calls, hasLength(1));
    backend.gate!.complete();
    await talk(100, 0.9);
    expect(partials, ['one']);
  });

  test('no words after live words: an empty final takes them back', () async {
    backend.replies.addAll(['hmm', '']);
    await start(continuous: true, live: true);
    await talk(1500, 0.9);
    expect(partials, ['hmm']);
    await talk(800, 0.1);
    expect(finals, ['']);
  });

  test('live words under "auto" use the last final\'s language', () async {
    backend.lang = 'zh';
    backend.replies.addAll(['第一', '第一句', '第二']);
    await start(continuous: true, lang: 'auto', live: true);
    await talk(500, 0.9);
    await talk(800, 0.1);
    expect(finals, ['第一句']);
    await talk(1500, 0.9);
    expect(live().first.lang, 'auto'); // no final yet
    expect(live().last.lang, 'zh');
  });
}
