import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:localmind/core/providers/app_providers.dart';
import 'package:localmind/features/chat/views/components/reasoning_widget.dart';
import 'package:localmind/features/settings/data/models/app_settings.dart';
import 'package:localmind/l10n/app_localizations.dart';

Widget _buildTestWidget({
  required String reasoningContent,
  bool isStreaming = false,
  bool hasMainContent = true,
  AppSettings? settings,
}) {
  final appSettings = settings ?? AppSettings();
  return ProviderScope(
    overrides: [
      settingsProvider.overrideWith(() => _MockSettingsNotifier(appSettings)),
    ],
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: SingleChildScrollView(
          child: ReasoningWidget(
            reasoningContent: reasoningContent,
            isStreaming: isStreaming,
            hasMainContent: hasMainContent,
          ),
        ),
      ),
    ),
  );
}

class _MockSettingsNotifier extends SettingsNotifier {
  final AppSettings _initial;
  _MockSettingsNotifier(this._initial);

  @override
  AppSettings build() => _initial;
}

void main() {
  group('ReasoningWidget Tests', () {
    testWidgets('shows nothing when Thinking is Hidden', (tester) async {
      for (final streaming in [true, false]) {
        await tester.pumpWidget(
          _buildTestWidget(
            reasoningContent: 'Secret chain of thought',
            isStreaming: streaming,
            settings: AppSettings(thinkingDisplay: 'hidden'),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Thinking'), findsNothing);
        expect(find.text('Secret chain of thought'), findsNothing);
        expect(find.byType(GptMarkdown), findsNothing);
      }
    });

    test('Thinking defaults to 2 lines and persists', () {
      expect(AppSettings().thinkingDisplayMode, ThinkingDisplay.twoLines);
      expect(
        AppSettings.fromMap(const {}).thinkingDisplayMode,
        ThinkingDisplay.twoLines,
      );
      final full = AppSettings(thinkingDisplay: 'full');
      expect(
        AppSettings.fromJson(full.toJson()).thinkingDisplayMode,
        ThinkingDisplay.full,
      );
    });

    test('old switches migrate: Hide thinking on -> Hidden, else 2 lines', () {
      expect(
        AppSettings.fromMap(const {
          'hideThinking': true,
          'autoCollapseThinking': true,
        }).thinkingDisplayMode,
        ThinkingDisplay.hidden,
      );
      expect(
        AppSettings.fromMap(const {
          'hideThinking': false,
          'autoCollapseThinking': true,
        }).thinkingDisplayMode,
        ThinkingDisplay.twoLines,
      );
      // The new key wins, and older builds still read hideThinking.
      final hidden = AppSettings(thinkingDisplay: 'hidden').toMap();
      expect(hidden['hideThinking'], isTrue);
      expect(
        AppSettings.fromMap({
          ...hidden,
          'hideThinking': false,
        }).thinkingDisplayMode,
        ThinkingDisplay.hidden,
      );
    });

    testWidgets(
      'remains expanded when hasMainContent is false (no main response)',
      (tester) async {
        await tester.pumpWidget(
          _buildTestWidget(
            reasoningContent: 'Thinking about the problem...',
            isStreaming: false,
            hasMainContent: false,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(GptMarkdown), findsOneWidget);
        expect(find.text('Thinking about the problem...'), findsOneWidget);

        final sizeTransition = tester.widget<SizeTransition>(
          find.byKey(const ValueKey('reasoning_full')),
        );
        expect(sizeTransition.sizeFactor.value, 1.0);
      },
    );

    testWidgets('folds to a two-line preview after the reply', (tester) async {
      await tester.pumpWidget(
        _buildTestWidget(
          reasoningContent: 'Step-by-step reasoning',
          isStreaming: false,
          hasMainContent: true,
        ),
      );
      await tester.pumpAndSettle();

      final sizeTransition = tester.widget<SizeTransition>(
        find.byKey(const ValueKey('reasoning_full')),
      );
      expect(sizeTransition.sizeFactor.value, 0.0);
      expect(
        find.byKey(const ValueKey('thinking_preview_head')),
        findsOneWidget,
      );
      expect(find.text('Step-by-step reasoning'), findsOneWidget);
    });

    testWidgets('default settings show the first two lines after generation', (
      tester,
    ) async {
      // Upstream (issue #28) kept it fully open; the fork folds it to a
      // two-line preview that unfolds on tap.
      await tester.pumpWidget(
        _buildTestWidget(
          reasoningContent: 'The answer lived inside the thinking block',
          isStreaming: false,
          hasMainContent: true,
        ),
      );
      await tester.pumpAndSettle();

      final sizeTransition = tester.widget<SizeTransition>(
        find.byKey(const ValueKey('reasoning_full')),
      );
      expect(sizeTransition.sizeFactor.value, 0.0);
      final preview = tester.widget<SizeTransition>(
        find.byKey(const ValueKey('reasoning_preview')),
      );
      expect(preview.sizeFactor.value, 1.0);
      expect(
        find.text('The answer lived inside the thinking block'),
        findsOneWidget,
      );
    });

    testWidgets('shows a live two-line preview while streaming', (
      tester,
    ) async {
      await tester.pumpWidget(
        _buildTestWidget(
          reasoningContent: 'Currently thinking live...',
          isStreaming: true,
          hasMainContent: true,
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      final sizeTransition = tester.widget<SizeTransition>(
        find.byKey(const ValueKey('reasoning_full')),
      );
      expect(sizeTransition.sizeFactor.value, 0.0);
      expect(
        find.byKey(const ValueKey('thinking_preview_live')),
        findsOneWidget,
      );
      expect(find.text('Currently thinking live...'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets(
      'is folded to the preview when it has finished and there is an answer',
      (tester) async {
        await tester.pumpWidget(
          _buildTestWidget(
            reasoningContent: 'Finished thinking',
            isStreaming: false,
            hasMainContent: true,
          ),
        );
        await tester.pumpAndSettle();

        final sizeTransition = tester.widget<SizeTransition>(
          find.byKey(const ValueKey('reasoning_full')),
        );
        expect(sizeTransition.sizeFactor.value, 0.0);
        expect(find.byKey(const ValueKey('reasoning_preview')), findsOneWidget);
      },
    );

    testWidgets('toggles expanded state on tap', (tester) async {
      await tester.pumpWidget(
        _buildTestWidget(
          reasoningContent: 'Click to see details',
          isStreaming: false,
          hasMainContent: true,
        ),
      );
      await tester.pumpAndSettle();

      // Initially collapsed
      var sizeTransition = tester.widget<SizeTransition>(
        find.byKey(const ValueKey('reasoning_full')),
      );
      expect(sizeTransition.sizeFactor.value, 0.0);

      // Tap header to expand
      await tester.tap(find.byType(InkWell));
      await tester.pumpAndSettle();

      sizeTransition = tester.widget<SizeTransition>(
        find.byKey(const ValueKey('reasoning_full')),
      );
      expect(sizeTransition.sizeFactor.value, 1.0);

      // Tap header to collapse again
      await tester.tap(find.byType(InkWell));
      await tester.pumpAndSettle();

      sizeTransition = tester.widget<SizeTransition>(
        find.byKey(const ValueKey('reasoning_full')),
      );
      expect(sizeTransition.sizeFactor.value, 0.0);
    });

    testWidgets(
      'transitions from streaming to non-streaming: remains expanded if hasMainContent is false',
      (tester) async {
        await tester.pumpWidget(
          _buildTestWidget(
            reasoningContent: 'Full answer in reasoning block',
            isStreaming: true,
            hasMainContent: false,
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));

        // Stream ends, rebuild with isStreaming: false
        await tester.pumpWidget(
          _buildTestWidget(
            reasoningContent: 'Full answer in reasoning block',
            isStreaming: false,
            hasMainContent: false,
          ),
        );
        await tester.pumpAndSettle();

        final sizeTransition = tester.widget<SizeTransition>(
          find.byKey(const ValueKey('reasoning_full')),
        );
        expect(sizeTransition.sizeFactor.value, 1.0);
      },
    );

    testWidgets(
      'transitions from streaming to non-streaming: stays folded to the preview',
      (tester) async {
        await tester.pumpWidget(
          _buildTestWidget(
            reasoningContent: 'Intermediary reasoning',
            isStreaming: true,
            hasMainContent: true,
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));

        var sizeTransition = tester.widget<SizeTransition>(
          find.byKey(const ValueKey('reasoning_full')),
        );
        expect(sizeTransition.sizeFactor.value, 0.0);
        expect(
          find.byKey(const ValueKey('thinking_preview_live')),
          findsOneWidget,
        );

        // Stream ends, rebuild with isStreaming: false and hasMainContent: true
        await tester.pumpWidget(
          _buildTestWidget(
            reasoningContent: 'Intermediary reasoning',
            isStreaming: false,
            hasMainContent: true,
          ),
        );
        await tester.pumpAndSettle();

        sizeTransition = tester.widget<SizeTransition>(
          find.byKey(const ValueKey('reasoning_full')),
        );
        expect(sizeTransition.sizeFactor.value, 0.0);
        expect(find.byKey(const ValueKey('reasoning_preview')), findsOneWidget);
      },
    );

    testWidgets(
      'transitions from streaming to non-streaming: respects manual expand/collapse toggle',
      (tester) async {
        await tester.pumpWidget(
          _buildTestWidget(
            reasoningContent: 'Streaming reasoning...',
            isStreaming: true,
            hasMainContent: true,
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));

        // User unfolds it while streaming
        await tester.tap(find.byType(InkWell));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        var sizeTransition = tester.widget<SizeTransition>(
          find.byKey(const ValueKey('reasoning_full')),
        );
        expect(sizeTransition.sizeFactor.value, 1.0);

        // Stream finishes: since the user unfolded it, it stays open
        await tester.pumpWidget(
          _buildTestWidget(
            reasoningContent: 'Streaming reasoning...',
            isStreaming: false,
            hasMainContent: true,
          ),
        );
        await tester.pumpAndSettle();

        sizeTransition = tester.widget<SizeTransition>(
          find.byKey(const ValueKey('reasoning_full')),
        );
        expect(sizeTransition.sizeFactor.value, 1.0);
      },
    );
    testWidgets('Full keeps it open while streaming and after the reply', (
      tester,
    ) async {
      for (final streaming in [true, false]) {
        await tester.pumpWidget(
          _buildTestWidget(
            reasoningContent: 'Open thinking',
            isStreaming: streaming,
            settings: AppSettings(thinkingDisplay: 'full'),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          tester
              .widget<SizeTransition>(
                find.byKey(const ValueKey('reasoning_full')),
              )
              .sizeFactor
              .value,
          1.0,
        );
        expect(find.byType(GptMarkdown), findsOneWidget);
      }
    });

    testWidgets('the live preview shows the latest lines at a fixed height', (
      tester,
    ) async {
      final early = List.generate(8, (i) => 'Early step $i.').join(' ');
      await tester.pumpWidget(
        _buildTestWidget(reasoningContent: 'First idea.', isStreaming: true),
      );
      await tester.pump(const Duration(milliseconds: 300));
      final live = find.byKey(const ValueKey('thinking_preview_live'));
      final startHeight = tester.getSize(find.byType(ReasoningWidget)).height;
      final liveHeight = tester.getSize(live).height;

      final long =
          '$early\n\n- Now checking the **latest** idea about `sleep_tracking`.';
      await tester.pumpWidget(
        _buildTestWidget(reasoningContent: long, isStreaming: true),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.getSize(live).height, liveHeight);
      expect(
        tester.getSize(find.byType(ReasoningWidget)).height,
        startHeight,
        reason: 'streaming must not move the chat',
      );
      final shown = tester.widget<Text>(
        find.descendant(of: live, matching: find.byType(Text)),
      );
      expect(
        shown.data,
        endsWith('Now checking the latest idea about sleep_tracking.'),
      );
    });

    testWidgets('tapping the preview unfolds all of it and folds it back', (
      tester,
    ) async {
      final text = List.generate(30, (i) => 'Reasoning line $i.').join('\n');
      await tester.pumpWidget(
        _buildTestWidget(reasoningContent: text, isStreaming: false),
      );
      await tester.pumpAndSettle();
      final folded = tester.getSize(find.byType(ReasoningWidget)).height;
      final head = tester.widget<Text>(
        find.byKey(const ValueKey('thinking_preview_head')),
      );
      expect(head.maxLines, 2);
      expect(head.data, startsWith('Reasoning line 0. Reasoning line 1.'));

      await tester.tap(find.byKey(const ValueKey('thinking_preview_head')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SizeTransition>(
              find.byKey(const ValueKey('reasoning_full')),
            )
            .sizeFactor
            .value,
        1.0,
      );
      expect(
        tester.getSize(find.byType(ReasoningWidget)).height,
        greaterThan(folded * 3),
      );

      await tester.tap(find.byType(InkWell));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(ReasoningWidget)).height, folded);
    });

    test('preview text drops markdown markers and keeps names', () {
      expect(
        ThinkingPreview.plain(
          '## Plan\n1. Use **bold** and `code_name`\n- ~~old~~',
        ),
        'Plan Use bold and code_name old',
      );
      final tail = ThinkingPreview.tail('word ' * 200);
      expect(tail, startsWith('…'));
      expect(tail.length, lessThanOrEqualTo(401));
    });
  });
}
