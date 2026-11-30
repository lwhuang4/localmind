import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/chat/views/components/chat_bubble/markdown/themed_gpt_markdown.dart';
import 'package:localmind/features/chat/views/components/chat_bubble/markdown/web_image.dart';

void main() {
  testWidgets('loads Markdown image URLs through the safe web loader', (
    tester,
  ) async {
    const url = 'https://example.com/picture.png';
    final asked = <String>[];
    SafeNetworkImage.defaultLoader = (u) async {
      asked.add(u);
      throw StateError('offline');
    };
    addTearDown(() => SafeNetworkImage.defaultLoader = loadWebImage);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ThemedGptMarkdown(
            content: '![Example picture]($url)',
            isDark: false,
            style: TextStyle(),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(asked, [url]);
    expect(find.byType(SafeNetworkImage), findsOneWidget);
  });

  testWidgets(
    'MarkdownBodyContent wraps with SelectionArea when selectable is true',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: MarkdownBodyContent(
              content: 'Hello world',
              isDark: false,
              selectable: true,
            ),
          ),
        ),
      );

      expect(find.byType(SelectionArea), findsOneWidget);
      expect(find.text('Hello world'), findsOneWidget);
    },
  );

  testWidgets(
    'MarkdownBodyContent does not wrap with SelectionArea when selectable is false',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: MarkdownBodyContent(
              content: 'Streaming content',
              isDark: false,
              selectable: false,
            ),
          ),
        ),
      );

      expect(find.byType(SelectionArea), findsNothing);
      expect(find.text('Streaming content'), findsOneWidget);
    },
  );
}
