import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/chat/views/components/chat_auto_scroll_controller.dart';

/// A chat: earlier messages, your message, then the streaming reply: a
/// thinking box and the answer text (keyed like the real bubble). A later
/// round moves the old rounds above. The viewport is 600 px tall.
class _Chat extends StatefulWidget {
  const _Chat({super.key, required this.auto, required this.controller});

  final ChatAutoScrollController auto;
  final ScrollController controller;

  @override
  State<_Chat> createState() => _ChatState();
}

class _ChatState extends State<_Chat> {
  String? conversationId = 'c';
  String userId = 'u1';
  String roundId = 'r1';
  double earlierRounds = 0;
  double thinking = 0;
  double answer = 0;
  bool streaming = false;

  void set({
    double? thinking,
    double? answer,
    bool? streaming,
    String? userId,
  }) => setState(() {
    this.thinking = thinking ?? this.thinking;
    this.answer = answer ?? this.answer;
    this.streaming = streaming ?? this.streaming;
    this.userId = userId ?? this.userId;
  });

  void setConversation(String? id) => setState(() => conversationId = id);

  /// The next round (a tool follow-up or the final-answer round).
  void nextRound() => setState(() {
    earlierRounds += thinking + answer;
    thinking = 0;
    answer = 0;
    roundId = '${roundId}x';
  });

  @override
  Widget build(BuildContext context) {
    widget.auto.update(
      conversationId: conversationId,
      lastUserMessageId: userId,
      isStreaming: streaming,
      streamingMessageId: streaming ? roundId : null,
      hasAnswerText: answer > 0,
    );
    return MaterialApp(
      home: Scaffold(
        body: Stack(
          children: [
            NotificationListener<Notification>(
              onNotification: widget.auto.handleNotification,
              child: ListView(
                controller: widget.controller,
                children: [
                  const SizedBox(height: 900, child: Text('earlier')),
                  const SizedBox(height: 80, child: Text('you')),
                  SizedBox(height: earlierRounds),
                  SizedBox(height: thinking, child: const Text('thinking')),
                  if (answer > 0)
                    KeyedSubtree(
                      key: widget.auto.answerKey,
                      child: SizedBox(
                        height: answer,
                        child: const Text('answer'),
                      ),
                    ),
                ],
              ),
            ),
            NewTextBelowButton(autoScroll: widget.auto, bottom: 20),
          ],
        ),
      ),
    );
  }
}

void main() {
  late ChatAutoScrollController auto;
  late ScrollController controller;
  late GlobalKey<_ChatState> chat;

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    auto = ChatAutoScrollController();
    controller = ScrollController();
    auto.attach(controller);
    chat = GlobalKey<_ChatState>();
    await tester.pumpWidget(
      _Chat(key: chat, auto: auto, controller: controller),
    );
    await tester.pumpAndSettle();
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
    await tester.pump();
  }

  Future<void> send(WidgetTester tester) async {
    chat.currentState!.set(userId: 'u2', streaming: true);
    await tester.pumpAndSettle();
  }

  Future<void> think(WidgetTester tester, double to) async {
    chat.currentState!.set(thinking: to);
    await settle(tester);
  }

  Future<void> answer(WidgetTester tester, double to) async {
    chat.currentState!.set(answer: to);
    await settle(tester);
  }

  double atEnd() => controller.position.maxScrollExtent;

  bool buttonShown(WidgetTester tester) {
    final opacity = tester.widget<AnimatedOpacity>(
      find.ancestor(
        of: find.byKey(const ValueKey('new_text_below')),
        matching: find.byType(AnimatedOpacity),
      ),
    );
    return opacity.opacity == 1;
  }

  testWidgets('a long thinking phase keeps following the bottom', (
    tester,
  ) async {
    await pump(tester);
    await send(tester);
    for (final h in const <double>[200, 800, 1500, 2400]) {
      await think(tester, h);
      expect(controller.position.pixels, atEnd(), reason: 'thinking $h');
    }
    await tester.pump(const Duration(milliseconds: 200));
    expect(buttonShown(tester), isFalse);
  });

  testWidgets('the answer pins at its own top', (tester) async {
    await pump(tester);
    await send(tester);
    await think(tester, 700);
    expect(controller.position.pixels, atEnd());

    // A short answer still fits: follows the end.
    await answer(tester, 150);
    expect(controller.position.pixels, atEnd());

    // A long one stops with its top 48 px below the top of the chat.
    await answer(tester, 900);
    expect(
      tester.getTopLeft(find.text('answer')).dy,
      closeTo(ChatAutoScrollController.pinMargin, 0.5),
    );
    final stoppedAt = controller.position.pixels;

    await answer(tester, 1400);
    await answer(tester, 1500);
    await tester.pump(const Duration(milliseconds: 200));
    expect(controller.position.pixels, stoppedAt);
    expect(buttonShown(tester), isTrue);

    await tester.tap(find.text('↓ New text'));
    await tester.pumpAndSettle();
    expect(controller.position.pixels, atEnd());
  });

  testWidgets('a drag during thinking stops following', (tester) async {
    await pump(tester);
    await send(tester);
    await think(tester, 900);
    expect(controller.position.pixels, atEnd());

    await tester.drag(find.byType(ListView), const Offset(0, 150));
    await tester.pumpAndSettle();
    final reading = controller.position.pixels;

    await think(tester, 1300);
    expect(controller.position.pixels, reading, reason: 'no pull back');
    // Nor once the answer starts.
    await answer(tester, 300);
    expect(controller.position.pixels, reading);
    await tester.pump(const Duration(milliseconds: 200));
    expect(buttonShown(tester), isTrue);
  });

  testWidgets('a later round follows its thinking, then pins its answer', (
    tester,
  ) async {
    await pump(tester);
    await send(tester);
    await think(tester, 300);
    await answer(tester, 1000);
    final stoppedAt = controller.position.pixels;
    expect(stoppedAt, lessThan(atEnd()));

    // The final-answer round: thinking again, followed to the bottom.
    chat.currentState!.nextRound();
    await settle(tester);
    await think(tester, 400);
    expect(controller.position.pixels, atEnd());

    await answer(tester, 900);
    expect(
      tester.getTopLeft(find.text('answer')).dy,
      closeTo(ChatAutoScrollController.pinMargin, 0.5),
    );
  });

  testWidgets('a new chat getting its id mid-reply keeps following', (
    tester,
  ) async {
    await pump(tester);
    chat.currentState!.setConversation(null);
    await tester.pumpAndSettle();
    await send(tester);
    await think(tester, 300);
    // The chat is saved and gets its id while the model thinks.
    chat.currentState!.setConversation('new');
    await settle(tester);
    await think(tester, 1200);
    expect(controller.position.pixels, atEnd());
  });

  testWidgets('it never scrolls up by itself', (tester) async {
    await pump(tester);
    await send(tester);
    await think(tester, 300);
    await answer(tester, 1200);
    final pixels = controller.position.pixels;
    // The reply shrinks (e.g. markup removed at the end): no jump up.
    await answer(tester, 1000);
    expect(controller.position.pixels, lessThanOrEqualTo(pixels));
    chat.currentState!.set(streaming: false);
    await tester.pumpAndSettle();
    expect(controller.position.pixels, lessThanOrEqualTo(pixels));
  });

  testWidgets('a reply that starts while you read above is not followed', (
    tester,
  ) async {
    await pump(tester);
    controller.jumpTo(100);
    await tester.pump();
    // e.g. a regenerated reply: no new message of yours.
    chat.currentState!.set(streaming: true);
    await tester.pump();
    expect(auto.pinned, isFalse);
    await think(tester, 400);
    expect(controller.position.pixels, 100);
    await tester.pump(const Duration(milliseconds: 200));
    expect(buttonShown(tester), isTrue);
  });
}
