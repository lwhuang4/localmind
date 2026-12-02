import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/chat/views/components/chat_auto_scroll_controller.dart';

/// A chat: earlier messages, your message, and a reply that grows like a
/// streaming answer. The viewport is 600 px tall.
class _Chat extends StatefulWidget {
  const _Chat({super.key, required this.auto, required this.controller});

  final ChatAutoScrollController auto;
  final ScrollController controller;

  @override
  State<_Chat> createState() => _ChatState();
}

class _ChatState extends State<_Chat> {
  final userKey = GlobalKey();
  String userId = 'u1';
  double reply = 0;
  bool streaming = false;

  void set({double? reply, bool? streaming, String? userId}) => setState(() {
    this.reply = reply ?? this.reply;
    this.streaming = streaming ?? this.streaming;
    this.userId = userId ?? this.userId;
  });

  @override
  Widget build(BuildContext context) {
    widget.auto
      ..lastUserMessageKey = userKey
      ..update(
        conversationId: 'c',
        lastUserMessageId: userId,
        isStreaming: streaming,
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
                  SizedBox(key: userKey, height: 80, child: const Text('you')),
                  SizedBox(height: reply, child: const Text('reply')),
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

  Future<void> grow(WidgetTester tester, double to) async {
    chat.currentState!.set(reply: to);
    await tester.pump();
    await tester.pump();
    await tester.pump();
  }

  /// Where your message's bottom (the reply's top) is on screen.
  double replyTopOnScreen(WidgetTester tester) =>
      tester.getBottomLeft(find.text('you')).dy;

  bool buttonShown(WidgetTester tester) {
    final opacity = tester.widget<AnimatedOpacity>(
      find.ancestor(
        of: find.byKey(const ValueKey('new_text_below')),
        matching: find.byType(AnimatedOpacity),
      ),
    );
    return opacity.opacity == 1;
  }

  testWidgets('a reply is followed only until its top nears the top', (
    tester,
  ) async {
    await pump(tester);
    // You sent a message: the view goes to the end, the reply is pinned.
    chat.currentState!.set(userId: 'u2', streaming: true);
    await tester.pumpAndSettle();
    expect(auto.pinned, isTrue);

    // Short reply: follows the end.
    await grow(tester, 200);
    final p = controller.position;
    expect(p.pixels, p.maxScrollExtent);

    // Long reply: stops with the reply's top 48 px below the top.
    await grow(tester, 900);
    expect(
      replyTopOnScreen(tester),
      closeTo(ChatAutoScrollController.pinMargin, 0.5),
    );
    final stoppedAt = controller.position.pixels;

    // More text goes below; nothing moves, the button shows.
    await grow(tester, 1500);
    await grow(tester, 1600);
    await tester.pump(const Duration(milliseconds: 200));
    expect(controller.position.pixels, stoppedAt);
    expect(buttonShown(tester), isTrue);

    // The button goes to the end.
    await tester.tap(find.text('↓ New text'));
    await tester.pumpAndSettle();
    expect(controller.position.pixels, controller.position.maxScrollExtent);
    expect(buttonShown(tester), isFalse);
  });

  testWidgets('a scroll of yours stops the following at once', (tester) async {
    await pump(tester);
    chat.currentState!.set(userId: 'u2', streaming: true);
    await tester.pumpAndSettle();
    await grow(tester, 300);

    // Scroll up a little while it streams.
    await tester.drag(find.byType(ListView), const Offset(0, 120));
    await tester.pumpAndSettle();
    expect(auto.pinned, isFalse);
    final reading = controller.position.pixels;

    await grow(tester, 400);
    await grow(tester, 500);
    expect(controller.position.pixels, reading, reason: 'no pull back down');
    await tester.pump(const Duration(milliseconds: 200));
    expect(buttonShown(tester), isTrue);
  });

  testWidgets('it never scrolls up by itself', (tester) async {
    await pump(tester);
    chat.currentState!.set(userId: 'u2', streaming: true);
    await tester.pumpAndSettle();
    await grow(tester, 1200);
    final pixels = controller.position.pixels;
    // The reply shrinks (e.g. markup removed at the end): no jump up.
    await grow(tester, 1000);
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
    await grow(tester, 400);
    expect(controller.position.pixels, 100);
    await tester.pump(const Duration(milliseconds: 200));
    expect(buttonShown(tester), isTrue);
  });
}
