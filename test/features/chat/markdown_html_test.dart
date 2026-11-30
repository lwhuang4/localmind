import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/chat/utils/markdown_html.dart';
import 'package:localmind/features/chat/utils/tool_result_format.dart';
import 'package:localmind/features/chat/views/components/chat_bubble/markdown/themed_gpt_markdown.dart';

void main() {
  group('normalizeInlineHtml', () {
    test('leaves plain markdown untouched', () {
      const text = 'Use **bold** and `List<String>` here. 3 < 4 > 2.';
      expect(normalizeInlineHtml(text), same(text));
    });

    test('rewrites common inline tags as markdown', () {
      expect(
        normalizeInlineHtml(
          'Line one<br>Line <b>two</b> and <em>three</em>, '
          'see <a href="https://example.com/a">the docs</a>.',
        ),
        'Line one\nLine **two** and *three*, '
        'see [the docs](https://example.com/a).',
      );
    });

    test('turns lists, headings and paragraphs into blocks', () {
      expect(
        normalizeInlineHtml(
          '<h2>Results</h2><p>Found:</p><ul><li>One</li><li>Two</li></ul>',
        ).trim(),
        '## Results\n\nFound:\n\n- One\n- Two',
      );
    });

    test('decodes entities and drops unknown wrappers', () {
      expect(
        normalizeInlineHtml(
          '<span style="color:red">AT&amp;T&nbsp;&#8211; ok</span>',
        ),
        'AT&T – ok',
      );
    });

    test('converts an HTML table to a markdown table', () {
      expect(
        normalizeInlineHtml(
          '<table><tr><th>City</th><th>Temp</th></tr>'
          '<tr><td>Seattle</td><td>8 °C</td></tr></table>',
        ).trim(),
        '| City | Temp |\n| --- | --- |\n| Seattle | 8 °C |',
      );
    });

    test('keeps code, unknown tags and <br> in markdown table rows', () {
      const text =
          '`<b>x</b>` <think>hm</think>\n'
          '| a | b |\n|---|---|\n| 1<br>2 | 3 |\n'
          '```html\n<p>keep</p>\n```\n';
      expect(normalizeInlineHtml(text), text);
    });

    test('reduces a whole HTML page to its text', () {
      final out = normalizeInlineHtml(
        '<!DOCTYPE html><html><head><title>T</title><script>x()</script>'
        '</head><body><main><p>Hello</p><p>World</p></main></body></html>',
      );
      expect(out, 'Hello\nWorld');
    });
  });

  group('readableToolOutput', () {
    test('keeps JSON and plain text', () {
      const json = '[{"title": "<b>x</b>"}]';
      expect(readableToolOutput(json), json);
      expect(readableToolOutput('No results found.'), 'No results found.');
    });

    test('shows an HTML page as readable text', () {
      expect(
        readableToolOutput(
          '<html><head><title>News</title></head>'
          '<body><nav>menu</nav><article><h1>Big</h1><p>Story</p></article>'
          '</body></html>',
        ),
        'News\n\nBig\nStory',
      );
    });
  });

  group('toolResultMarkdown', () {
    test('turns web.search JSON into a list of links', () {
      const json =
          '[{"title": "Official Apple Support", "url": "https://support.apple.com/", '
          '"snippet": "Learn more about popular features."}, '
          '{"title": "Track [sleep]", "url": "https://support.apple.com/en-us/108906"}]';
      expect(
        toolResultMarkdown(json),
        '1. **[Official Apple Support](https://support.apple.com/)**\n'
        '   Learn more about popular features.\n'
        '2. **[Track sleep](https://support.apple.com/en-us/108906)**',
      );
      expect(parseSearchResults(json), hasLength(2));
    });

    test('keeps other JSON and text', () {
      expect(toolResultMarkdown('{"a": 1}'), '{"a": 1}');
      expect(parseSearchResults('[1, 2]'), isNull);
      expect(toolResultMarkdown('No results found.'), 'No results found.');
    });
  });

  testWidgets('a reply that is only tool-call markup shows nothing raw', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ThemedGptMarkdown(
            content:
                'Let me look.\n<tool_call>\n<function=web.search>\n'
                '<parameter=query>\nsleep\n</parameter>\n</function>\n</tool_call>',
            isDark: false,
            style: TextStyle(),
          ),
        ),
      ),
    );
    expect(find.textContaining('tool_call', findRichText: true), findsNothing);
    expect(find.textContaining('function=', findRichText: true), findsNothing);
    expect(
      find.textContaining('Let me look.', findRichText: true),
      findsWidgets,
    );
  });

  testWidgets('assistant markdown shows no raw HTML tags', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ThemedGptMarkdown(
            content: 'Sunny<br><b>Warm</b> &amp; dry',
            isDark: false,
            style: TextStyle(),
          ),
        ),
      ),
    );

    expect(find.textContaining('<br>', findRichText: true), findsNothing);
    expect(find.textContaining('<b>', findRichText: true), findsNothing);
    expect(find.textContaining('&amp;', findRichText: true), findsNothing);
    expect(find.textContaining('Warm', findRichText: true), findsWidgets);
  });
}
