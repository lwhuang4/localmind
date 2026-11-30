import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/core/models/enums.dart';
import 'package:localmind/core/providers/storage_providers.dart';
import 'package:localmind/features/chat/data/models/message.dart';
import 'package:localmind/features/chat/data/tools/tool_definition.dart';
import 'package:localmind/features/chat/data/tools/tool_event.dart';
import 'package:localmind/features/chat/data/tools/web/web_sources.dart';
import 'package:localmind/features/chat/views/components/chat_bubble/assistant_bubble.dart';
import 'package:localmind/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

ToolEvent _done(String tool, String result) => ToolEvent(
  eventId: '${tool}_${result.hashCode}.completed',
  timestamp: DateTime.utc(2026, 11, 29),
  status: ToolEventStatus.completed,
  toolName: tool,
  providerType: ToolProviderType.builtIn,
  result: result,
);

/// Two searches, then two pages read, as the web tools return them.
final _turn = [
  _done(
    'web.search',
    '[1] Track your sleep with Apple Watch — https://support.apple.com/en-us/108906 — Use the Sleep app\n'
        '[2] Official Apple Support — https://support.apple.com/ — Help for all products',
  ),
  _done(
    'web.search',
    '[1] Track your sleep with Apple Watch — https://support.apple.com/en-us/108906 — Use the Sleep app\n'
        '[3] Sleep tracking review — https://www.example.com/sleep — Hands-on',
  ),
  _done(
    'web.fetch',
    '[1] Track your sleep with Apple Watch — https://support.apple.com/en-us/108906\n\nOpen the Sleep app…',
  ),
  _done(
    'web.fetch',
    '[4] Set up Sleep on Apple Watch — https://support.apple.com/guide/watch/sleep\n\nSchedules…',
  ),
];

void main() {
  renumberingTests();

  test('read pages come first, then the search results the answer cites', () {
    final found = webSourcesFromEvents(_turn);
    final picked = selectFooterSources(
      answer: 'Turn on Track Sleep [1][3].',
      fetched: found.fetched,
      searched: found.searched,
    );
    expect(picked.map((s) => s.number), [1, 4, 3]);
    expect(picked.first.fetched, isTrue);

    final footer = sourcesFooter('Turn on Track Sleep [1][3].', picked)!;
    expect(
      footer,
      '**Sources**\n\n'
      '**[1]** [Track your sleep with Apple Watch](https://support.apple.com/en-us/108906) · support.apple.com\n\n'
      '**[4]** [Set up Sleep on Apple Watch](https://support.apple.com/guide/watch/sleep) · support.apple.com\n\n'
      '**[3]** [Sleep tracking review](https://www.example.com/sleep) · example.com',
    );
    expect(footerSourceLinks('Answer\n\n$footer'), {
      '1': 'https://support.apple.com/en-us/108906',
      '4': 'https://support.apple.com/guide/watch/sleep',
      '3': 'https://www.example.com/sleep',
    });
  });

  test('with no citation: the read pages and the top results, no repeats', () {
    final found = webSourcesFromEvents(_turn);
    final picked = selectFooterSources(
      answer: 'Turn on Track Sleep.',
      fetched: found.fetched,
      searched: found.searched,
    );
    expect(picked.map((s) => s.number), [1, 4, 2]);
  });

  test('no web tools, no footer; the model\'s own list is not repeated', () {
    final none = webSourcesFromEvents([_done('lookup', 'value')]);
    expect(
      sourcesFooter(
        'Answer',
        selectFooterSources(
          answer: 'Answer',
          fetched: none.fetched,
          searched: none.searched,
        ),
      ),
      isNull,
    );
    final found = webSourcesFromEvents(_turn);
    final sources = selectFooterSources(
      answer: 'x',
      fetched: found.fetched,
      searched: found.searched,
    );
    for (final own in [
      'Answer [1].\n\nSources:\n- https://support.apple.com/',
      'Answer.\n\n## Sources\n1. Apple',
      'Answer.\n\n**References**\n[1] Apple',
    ]) {
      expect(sourcesFooter(own, sources), isNull, reason: own);
    }
  });

  test('numbers stay the same for a link across calls', () {
    final ledger = WebSourceLedger();
    expect(ledger.numberFor('https://a.com/x'), 1);
    expect(ledger.numberFor('https://b.com/'), 2);
    expect(ledger.numberFor('https://a.com/x/'), 1);
    ledger.alias('https://b.com', 'https://www.b.com/home');
    expect(ledger.numberFor('https://www.b.com/home'), 2);
    ledger.reset();
    expect(ledger.numberFor('https://b.com/'), 1);
  });

  test('reads the per-message search context', () {
    final sources = parseWebContextSources(
      'Web search results for the user\'s latest message.\n\n'
      '[1] Apple Watch sleep\nhttps://support.apple.com/en-us/108906\nUse it\nPage excerpt:\nOpen…\n\n'
      '[2] Other\nhttps://example.com/',
    );
    expect(sources.map((s) => (s.number, s.fetched)), [(1, true), (2, false)]);
  });

  testWidgets('Copy includes the sources and [n] opens its page', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    const content =
        'Turn on Track Sleep in the Sleep app [1].\n\n'
        '**Sources**\n\n'
        '**[1]** [Track your sleep with Apple Watch](https://support.apple.com/en-us/108906) · support.apple.com';
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: AssistantBubble(
              message: Message(
                id: 'a',
                conversationId: 'c',
                role: MessageRole.assistant,
                content: content,
                createdAt: DateTime.utc(2026, 11, 29),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('source_tag_1')), findsWidgets);
    // Each source is one row: number, title and domain together.
    final row = tester.widget<RichText>(
      find.descendant(
        of: find.byKey(const ValueKey('source_row_1')),
        matching: find.byType(RichText),
      ),
    );
    expect(
      row.text.toPlainText(),
      '[1] Track your sleep with Apple Watch · support.apple.com',
    );
    // The footer line shows its title, not just the domain.
    expect(
      find.textContaining(
        'Track your sleep with Apple Watch',
        findRichText: true,
      ),
      findsWidgets,
    );

    await tester.tap(find.byKey(const ValueKey('message_action_copy')));
    await tester.pump(const Duration(seconds: 3));
    expect(copied, content);
  });
}

List<WebSource> _results(List<int> numbers) => [
  for (final n in numbers)
    WebSource(number: n, title: 'Page $n', url: 'https://site$n.test/p'),
];

void renumberingTests() {
  test('cited ledger numbers become 1..k in footer order', () {
    final out = buildSourcedAnswer(
      answer: 'Turn it on in Settings [2]. Charge it first [4].',
      fetched: const [],
      searched: _results([1, 2, 3, 4, 5]),
    )!;
    expect(
      out,
      'Turn it on in Settings [1]. Charge it first [2].\n\n'
      '**Sources**\n\n'
      '**[1]** [Page 2](https://site2.test/p) · site2.test\n\n'
      '**[2]** [Page 4](https://site4.test/p) · site4.test',
    );
  });

  test('a cited source missing from the footer is added; unknown ones go', () {
    final out = buildSourcedAnswer(
      answer: 'Read it [1], see also [5] and [9]. Code `arr[5]` stays.',
      fetched: [
        WebSource(
          number: 1,
          title: 'Guide',
          url: 'https://site1.test/p',
          fetched: true,
        ),
      ],
      searched: _results([1, 5]),
    )!;
    expect(
      out.split('\n\n**Sources**').first,
      'Read it [1], see also [2] and. Code `arr[5]` stays.',
    );
    expect(splitSourcesFooter(out)!.sources.map((s) => s.url), [
      'https://site1.test/p',
      'https://site5.test/p',
    ]);
  });

  test('grouped citations are split and renumbered', () {
    final out = buildSourcedAnswer(
      answer: 'Both say so [2, 4].',
      fetched: const [],
      searched: _results([2, 4]),
    )!;
    expect(out, startsWith('Both say so [1][2].'));
  });
}
