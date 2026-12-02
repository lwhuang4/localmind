import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/core/models/enums.dart';
import 'package:localmind/core/providers/app_providers.dart';
import 'package:localmind/core/providers/storage_providers.dart';
import 'package:localmind/features/chat/data/models/message.dart';
import 'package:localmind/features/chat/data/tools/tool_definition.dart';
import 'package:localmind/features/chat/data/tools/tool_event.dart';
import 'package:localmind/features/chat/providers/chat_notifier.dart';
import 'package:localmind/features/chat/utils/tool_turns.dart';
import 'package:localmind/features/chat/views/components/chat_bubble/tool_bubble/tool_bubble.dart';
import 'package:localmind/features/chat/views/components/message_list/message_list.dart';
import 'package:localmind/features/settings/data/models/app_settings.dart';
import 'package:localmind/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _at = DateTime.utc(2026, 11, 29);

List<ToolEvent> _call(
  String round,
  String tool,
  int n, {
  ToolEventStatus status = ToolEventStatus.completed,
}) {
  ToolEvent event(String suffix, ToolEventStatus s) => ToolEvent(
    eventId: '${round}_${tool}_$n.$suffix',
    timestamp: _at,
    status: s,
    toolName: tool,
    providerType: ToolProviderType.builtIn,
    arguments: {'n': n},
    result: s == ToolEventStatus.completed
        ? '[{"title": "T", "url": "https://a.b/"}]'
        : null,
    error: s == ToolEventStatus.failed ? 'HTTP 500' : null,
    durationMs: s == ToolEventStatus.running ? null : 600,
  );
  return [
    event('running', ToolEventStatus.running),
    event(status.name, status),
  ];
}

Message _assistant(
  String id,
  String content, {
  String? parent,
  List<ToolEvent>? events,
  int order = 0,
}) => Message(
  id: id,
  conversationId: 'c',
  role: MessageRole.assistant,
  content: content,
  createdAt: _at,
  parentMessageId: parent,
  threadOrder: order,
  toolEvents: events,
  toolCalls: events == null
      ? null
      : [
          for (final e in events.where(
            (e) => e.status != ToolEventStatus.running,
          ))
            ToolCallData(
              id: 'call_${e.eventId}',
              toolName: e.toolName,
              arguments: e.arguments ?? const {},
              result: e.result,
            ),
        ],
);

Message _tool(String id, String callId, {String? parent}) => Message(
  id: id,
  conversationId: 'c',
  role: MessageRole.tool,
  content:
      '[{"title": "Official Apple Support", "url": "https://support.apple.com/"}]',
  createdAt: _at,
  toolCallId: callId,
  parentMessageId: parent,
);

/// The reply from the user's screenshot: two searches, then two page reads,
/// then the answer — three assistant messages in one turn.
List<Message> _searchThenRead({bool fetchFails = false}) {
  final search = [
    ..._call('r1', 'web.search', 1),
    ..._call('r1', 'web.search', 2),
  ];
  final fetch = [
    ..._call('r2', 'web.fetch', 1),
    ..._call(
      'r2',
      'web.fetch',
      2,
      status: fetchFails ? ToolEventStatus.failed : ToolEventStatus.completed,
    ),
  ];
  return [
    Message(
      id: 'u',
      conversationId: 'c',
      role: MessageRole.user,
      content: 'How do I track sleep on Apple Watch?',
      createdAt: _at,
    ),
    _assistant('a1', "I'll look that up for you.", parent: 'u', events: search),
    _tool('t1', 'call_r1_web.search_1.completed', parent: 'a1'),
    _tool('t2', 'call_r1_web.search_2.completed', parent: 'a1'),
    _assistant(
      'a2',
      'Let me read the official pages.',
      parent: 'a1',
      events: fetch,
    ),
    _tool('t3', 'call_r2_web.fetch_1.completed', parent: 'a2'),
    _assistant(
      'a3',
      'Open the Sleep app and turn on Track Sleep.',
      parent: 'a2',
    ),
  ];
}

class _IdleChat extends ChatNotifier {
  @override
  ChatState build() => const ChatState();
}

class _Settings extends SettingsNotifier {
  _Settings(this.mode);
  final ToolActivityMode mode;

  @override
  AppSettings build() => AppSettings(toolActivity: mode.name);
}

Future<void> _pump(
  WidgetTester tester,
  ToolActivityMode mode,
  List<Message> messages,
) async {
  tester.view.physicalSize = const Size(1080, 4800);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        settingsProvider.overrideWith(() => _Settings(mode)),
        chatProvider.overrideWith(_IdleChat.new),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: MessageList(
            scrollController: ScrollController(),
            messages: messages,
            allMessages: messages,
            isStreaming: false,
            onRetry: (_) {},
            onDelete: (_) {},
            onEdit: (_, _) {},
            onEditAssistant: (_, _) {},
            onBranch: (_) {},
            onContinue: (_) {},
            onCycleVariant: (_, _) {},
            onModelPicker: () {},
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  final copy = find.byKey(const ValueKey('message_action_copy'));
  final line = find.byKey(const ValueKey('tool_activity_line'));
  final card = find.text('SYSTEM ACTIONS');

  testWidgets('compact: one slim line for the whole reply, one action bar', (
    tester,
  ) async {
    await _pump(tester, ToolActivityMode.compact, _searchThenRead());

    expect(line, findsOneWidget);
    expect(find.text('Searched 2× · read 2 pages · 2.4 s'), findsOneWidget);
    expect(card, findsNothing);
    expect(find.byType(ToolBubble), findsNothing);
    expect(
      find.textContaining("I'll look that up", findRichText: true),
      findsWidgets,
    );
    expect(
      find.textContaining('Let me read', findRichText: true),
      findsWidgets,
    );
    expect(copy, findsOneWidget);

    await tester.tap(line);
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);
    expect(find.text('web.search'), findsNWidgets(2));
    expect(find.text('web.fetch'), findsNWidgets(2));
  });

  testWidgets('full: every round keeps its card and results', (tester) async {
    await _pump(tester, ToolActivityMode.full, _searchThenRead());

    expect(card, findsNWidgets(2));
    expect(find.byType(ToolBubble), findsNWidgets(3));
    expect(line, findsNothing);
    expect(copy, findsOneWidget);
  });

  testWidgets('hidden: nothing unless a call failed', (tester) async {
    await _pump(tester, ToolActivityMode.hidden, _searchThenRead());
    expect(line, findsNothing);
    expect(card, findsNothing);
    expect(find.byType(ToolBubble), findsNothing);
    expect(copy, findsOneWidget);

    await _pump(
      tester,
      ToolActivityMode.hidden,
      _searchThenRead(fetchFails: true),
    );
    expect(line, findsOneWidget);
    expect(find.textContaining('1 failed'), findsOneWidget);
  });

  testWidgets('a picture search reads as such in the compact line', (
    tester,
  ) async {
    final messages = [
      ..._searchThenRead().take(1),
      _assistant(
        'p1',
        'Here.',
        parent: 'u',
        events: _call('r1', 'web.images', 1),
      ),
    ];
    await _pump(tester, ToolActivityMode.compact, messages);
    expect(find.text('Searched pictures · 0.6 s'), findsOneWidget);
  });

  test('layoutToolTurns ties the rounds of one reply together', () {
    final slots = layoutToolTurns(_searchThenRead());
    expect(slots.keys, ['a1', 'a2', 'a3']);
    expect(slots['a1']!.showActionBar, isFalse);
    expect(slots['a2']!.showActionBar, isFalse);
    expect(slots['a3']!.showActionBar, isTrue);
    expect(slots['a1']!.turnToolEvents, hasLength(8));
    expect(slots['a2']!.hideOwnToolEvents, isTrue);
    expect(layoutToolTurns([_searchThenRead().first]), isEmpty);
  });

  test('a round that only thought and its final answer are one reply', () {
    final rounds = _searchThenRead();
    final thinking = _assistant('a4', '', parent: 'a3').copyWith(
      reasoningContent: 'Let me fetch one more.',
      stopReason: needsAnswerStopReason,
    );
    final answer = _assistant('a5', 'The answer.', parent: 'a4');
    // a3 was the final answer; here it is a tool round continued by a4.
    final timeline = [
      ...rounds.take(rounds.length - 1),
      rounds.last.copyWith(content: '', toolCalls: rounds[1].toolCalls),
      thinking,
      answer,
    ];
    final slots = layoutToolTurns(timeline);
    expect(slots['a4']!.showActionBar, isFalse);
    expect(slots['a5']!.showActionBar, isTrue);

    // On its own (no tools): still one reply with one action bar.
    final plain = layoutToolTurns([
      _assistant(
        't1',
        '',
      ).copyWith(reasoningContent: 'Hmm.', stopReason: needsAnswerStopReason),
      _assistant('t2', 'Answer.', parent: 't1'),
    ]);
    expect(plain['t1']!.showActionBar, isFalse);
    expect(plain['t2']!.showActionBar, isTrue);
  });

  test('tool activity defaults to compact and persists', () {
    expect(AppSettings().toolActivityMode, ToolActivityMode.compact);
    expect(
      AppSettings.fromMap(const {}).toolActivityMode,
      ToolActivityMode.compact,
    );
    final hidden = AppSettings(toolActivity: ToolActivityMode.hidden.name);
    expect(
      AppSettings.fromJson(hidden.toJson()).toolActivityMode,
      ToolActivityMode.hidden,
    );
  });
}
