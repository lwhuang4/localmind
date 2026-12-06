// Widget tests for the read-aloud highlight and the Follow reading chip
// (t87 E). A fake TtsNotifier emits the progress states the engines emit.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:localmind/features/chat/views/components/tts_reading_markdown.dart';
import 'package:localmind/features/tts/providers/reading_follow_provider.dart';
import 'package:localmind/features/tts/providers/tts_providers.dart';
import 'package:localmind/l10n/app_localizations.dart';

const _reply = 'The capital is Paris. It sits on the Seine. Bon voyage!';

void main() {
  late _FakeTts tts;

  setUp(() => tts = _FakeTts());

  String? highlightedText(WidgetTester tester) {
    final marks = find.byKey(const ValueKey('tts_reading_mark_text'));
    if (marks.evaluate().isEmpty) return null;
    return (marks.evaluate().single.widget as Text).data;
  }

  void speak({int offset = 0, List<String>? chunks}) {
    final chunkIndex = chunks == null ? -1 : 0;
    tts.emit(
      const TtsState(isSpeaking: true).copyWith(
        playingMessageId: 'm1',
        playingContent: _reply,
        spokenCharOffset: chunks == null ? offset : -1,
        chunks: chunks ?? const [],
        currentChunkIndex: chunkIndex,
      ),
    );
  }

  late ProviderContainer harnessContainer;

  Future<void> pumpReading(
    WidgetTester tester, {
    double pad = 0,
    bool withChip = false,
  }) async {
    harnessContainer = ProviderContainer(
      overrides: [ttsProvider.overrideWith(() => tts)],
    );
    addTearDown(harnessContainer.dispose);
    final list = ListView(
      children: [
        if (pad > 0) SizedBox(height: pad),
        const TtsReadingMarkdown(
          messageId: 'm1',
          content: _reply,
          isDark: false,
        ),
        const SizedBox(height: 1600),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: harnessContainer,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            child: Stack(
              children: [
                // The chat screen puts a touch listener on the list.
                Listener(
                  onPointerDown: (_) => harnessContainer
                      .read(readingFollowProvider.notifier)
                      .userTouched(),
                  child: list,
                ),
                if (withChip)
                  const Positioned(
                    left: 0,
                    right: 0,
                    bottom: 20,
                    child: Center(child: ReadAloudFollowButton()),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('the sentence being read is highlighted, then the next', (
    tester,
  ) async {
    await pumpReading(tester);
    expect(highlightedText(tester), isNull);

    speak(offset: 0);
    await tester.pump();
    expect(highlightedText(tester), 'The capital is Paris.');

    // Past the first sentence's letters and digits.
    speak(offset: 22);
    await tester.pump();
    expect(highlightedText(tester), 'It sits on the Seine.');

    // The reading ends: the highlight is gone.
    tts.emit(const TtsState());
    await tester.pump();
    expect(highlightedText(tester), isNull);
  });

  testWidgets('chunked engines highlight the piece being spoken', (
    tester,
  ) async {
    await pumpReading(tester);
    tts.emit(
      const TtsState(isSpeaking: true).copyWith(
        playingMessageId: 'm1',
        playingContent: _reply,
        spokenCharOffset: -1,
        chunks: const [
          'The capital is Paris.',
          'It sits on the Seine.',
          ' Bon voyage!',
        ],
        currentChunkIndex: 1,
      ),
    );
    await tester.pump();
    expect(highlightedText(tester), 'It sits on the Seine.');
  });

  testWidgets('the reading follows the sentence into view', (tester) async {
    // Start far above the bubble; the first highlight must scroll to it.
    await pumpReading(tester, pad: 700, withChip: true);
    expect(find.byKey(const ValueKey('tts_reading_mark_text')), findsNothing);

    speak(offset: 0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(highlightedText(tester), 'The capital is Paris.');
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('tts_reading_mark_text'))).dy,
      inInclusiveRange(0, 600),
    );
  });

  testWidgets('a hand scroll away shows the chip; tapping follows back', (
    tester,
  ) async {
    await pumpReading(tester, pad: 0, withChip: true);
    speak(offset: 22);
    await tester.pump();
    expect(highlightedText(tester), 'It sits on the Seine.');
    expect(find.byKey(const ValueKey('read_aloud_follow')), findsNothing);

    // A real drag suspends the follow (perftrack's hand scroll).
    await tester.drag(find.byType(ListView), const Offset(0, 500));
    await tester.pump();
    expect(harnessContainer.read(readingFollowProvider).userPaused, isTrue);
    expect(find.byKey(const ValueKey('read_aloud_follow')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('read_aloud_follow')));
    await tester.pump();
    expect(find.byKey(const ValueKey('read_aloud_follow')), findsNothing);
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('tts_reading_mark_text'))).dy,
      inInclusiveRange(0, 600),
    );
  });
}

class _FakeTts extends TtsNotifier {
  _FakeTts() : super(player: _FakePlayer());

  TtsState _state = const TtsState();
  bool _built = false;

  @override
  TtsState build() {
    _built = true;
    return _state;
  }

  void emit(TtsState next) {
    _state = next;
    if (_built) state = next;
  }
}

class _FakePlayer extends Fake implements AudioPlayer {}
