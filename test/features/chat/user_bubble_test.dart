import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/core/models/enums.dart';
import 'package:localmind/core/theme/colors.dart';
import 'package:localmind/features/chat/data/models/message.dart';
import 'package:localmind/features/chat/views/components/chat_bubble/markdown/themed_gpt_markdown.dart';
import 'package:localmind/features/chat/views/components/chat_bubble/user_bubble.dart';

const _content =
    'Check [the guide](https://support.apple.com/) and run `adb devices`.\n\n'
    '> quoted line';

Widget _harness(Brightness brightness) => MaterialApp(
  theme: ThemeData(brightness: brightness),
  home: Scaffold(
    body: UserBubble(
      message: Message(
        id: 'u1',
        conversationId: 'c',
        role: MessageRole.user,
        content: _content,
        createdAt: DateTime.utc(2026, 11, 29),
      ),
    ),
  ),
);

void main() {
  for (final (brightness, fill) in [
    (Brightness.light, AppColors.userBubbleLight),
    (Brightness.dark, AppColors.userBubbleDark),
  ]) {
    testWidgets('user bubble is solid teal with white text ($brightness)', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(brightness));
      await tester.pumpAndSettle();

      final bubble = tester.widget<Container>(
        find
            .descendant(
              of: find.byKey(const ValueKey('user_bubble_u1')),
              matching: find.byType(Container),
            )
            .first,
      );
      final decoration = bubble.decoration! as BoxDecoration;
      expect(decoration.color, fill);
      expect(
        (decoration.borderRadius! as BorderRadiusDirectional).bottomEnd,
        const Radius.circular(4),
      );

      final markdown = tester.widget<ThemedGptMarkdown>(
        find.byType(ThemedGptMarkdown),
      );
      expect(markdown.style.color, Colors.white);
      expect(markdown.onAccent, isTrue);

      // The link is white and underlined.
      final spans = <TextSpan>[];
      for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
        rich.text.visitChildren((span) {
          if (span is TextSpan && (span.text?.contains('the guide') ?? false)) {
            spans.add(span);
          }
          return true;
        });
      }
      expect(spans, isNotEmpty);
      expect(spans.first.style?.color, Colors.white);
      expect(spans.first.style?.decoration, TextDecoration.underline);

      // Inline code sits on the dark translucent chip in white.
      final code = tester.widget<MarkdownInlineCode>(
        find.byType(MarkdownInlineCode),
      );
      expect(code.onAccent, isTrue);
      final chip = tester.widget<Container>(
        find
            .descendant(
              of: find.byType(MarkdownInlineCode),
              matching: find.byType(Container),
            )
            .first,
      );
      expect(
        (chip.decoration! as BoxDecoration).color,
        AppColors.userBubbleCode,
      );
      expect(
        tester.widget<Text>(find.text('adb devices')).style?.color,
        Colors.white,
      );
    });
  }

  testWidgets('assistant markdown keeps its own colours', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ThemedGptMarkdown(
            content: 'Run `ls`.',
            isDark: false,
            style: TextStyle(color: Colors.black),
          ),
        ),
      ),
    );
    final chip = tester.widget<Container>(
      find
          .descendant(
            of: find.byType(MarkdownInlineCode),
            matching: find.byType(Container),
          )
          .first,
    );
    expect((chip.decoration! as BoxDecoration).color, const Color(0xFFF0F0F2));
  });
}
