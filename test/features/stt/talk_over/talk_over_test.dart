import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/core/services/voice_audio_channels.dart';
import 'package:localmind/features/stt/talk_over/talk_over.dart';
import 'package:localmind/features/stt/talk_over/talk_over_detector.dart';

Int16List frame(int amp) => Int16List.fromList(List.filled(320, amp));

void main() {
  test('talk-over is wanted per mode, never in voice mode', () {
    expect(talkOverWanted('auto', dictating: true, voiceMode: false), isTrue);
    expect(talkOverWanted('auto', dictating: false, voiceMode: false), isFalse);
    expect(talkOverWanted('on', dictating: false, voiceMode: false), isTrue);
    expect(talkOverWanted('off', dictating: true, voiceMode: false), isFalse);
    expect(talkOverWanted('on', dictating: true, voiceMode: true), isFalse);
  });

  late StreamController<Int16List> mic;
  late List<TalkOverEngine> opened;
  late bool aec;
  late int bargeIns;
  TalkOver make({double p = 0.9}) {
    mic = StreamController<Int16List>();
    opened = [];
    bargeIns = 0;
    return TalkOver(
      onBargeIn: () => bargeIns++,
      startDelay: Duration.zero,
      loadProb: () async =>
          (_) => p,
      frames: (engine, onStart) {
        opened.add(engine);
        scheduleMicrotask(() => onStart(aec, false));
        return mic.stream;
      },
    );
  }

  setUp(() => aec = true);

  test('aec3: held speech stops the reading once and closes the mic', () async {
    final t = make();
    await t.start(() => TalkOverEngine.aec3);
    await Future<void>.delayed(Duration.zero);
    expect(opened, [TalkOverEngine.aec3]);
    for (var i = 0; i < 30; i++) {
      mic.add(frame(300));
    }
    await Future<void>.delayed(Duration.zero);
    expect(bargeIns, 1);
    expect(t.active, isFalse);
  });

  test('no echo canceller: off for this reading', () async {
    aec = false;
    final t = make();
    await t.start(() => TalkOverEngine.builtIn);
    await Future<void>.delayed(Duration.zero);
    expect(t.active, isFalse);
    expect(bargeIns, 0);
  });

  test('stop before the delay ends never opens the mic', () async {
    mic = StreamController<Int16List>();
    var openedCount = 0;
    final t = TalkOver(
      onBargeIn: () {},
      startDelay: const Duration(milliseconds: 50),
      loadProb: () async =>
          (_) => 0.0,
      frames: (engine, onStart) {
        openedCount++;
        return mic.stream;
      },
    );
    final started = t.start(() => TalkOverEngine.builtIn);
    t.stop();
    await started;
    expect(openedCount, 0);
  });

  test('aec3Pieces splits by sentence and caps the length', () {
    expect(aec3Pieces('One. Two? Three!'), ['One. Two? Three!']);
    expect(aec3Pieces('One. Two.', maxChars: 5), ['One.', 'Two.']);
    final long = List.filled(100, 'word').join(' ');
    final pieces = aec3Pieces(long, maxChars: 50);
    expect(pieces.every((p) => p.length <= 50), isTrue);
    expect(pieces.join(' '), long);
    expect(aec3Pieces('  '), isEmpty);
  });
}
