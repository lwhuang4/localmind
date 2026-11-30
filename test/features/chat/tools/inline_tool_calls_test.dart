import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/chat/data/tools/inline_tool_calls.dart';

/// What Qwen3.8 Flash Next (LM Studio, via AI Gate) wrote as its answer
/// when the follow-up request carried no `tools`.
const _qwenReply = '''<tool_call>
<function=web.search>
<parameter=count>
10
</parameter>
<parameter=query>
site:support.apple.com Apple Watch sleep tracking enable track sleep
</parameter>
</function>
</tool_call>''';

void main() {
  test('parses the Qwen XML form and removes it from the text', () {
    final split = extractInlineToolCalls(_qwenReply);
    expect(split.text, isEmpty);
    expect(split.calls, hasLength(1));
    expect(split.calls.single.name, 'web.search');
    expect(split.calls.single.arguments, {
      'count': 10,
      'query':
          'site:support.apple.com Apple Watch sleep tracking enable track sleep',
    });
  });

  test('parses the Hermes JSON form, with string arguments too', () {
    final split = extractInlineToolCalls(
      'Let me check.\n<tool_call>\n{"name": "web.fetch", "arguments": '
      '{"url": "https://support.apple.com/en-us/108906"}}\n</tool_call>\n'
      '<tool_call>{"name":"web.search","arguments":"{\\"query\\":\\"x\\"}"}'
      '</tool_call>',
    );
    expect(split.text, 'Let me check.');
    expect(split.calls.map((c) => c.name), ['web.fetch', 'web.search']);
    expect(split.calls.first.arguments, {
      'url': 'https://support.apple.com/en-us/108906',
    });
    expect(split.calls.last.arguments, {'query': 'x'});
  });

  test('leaves text alone when there is no tool call', () {
    const text = 'Use <tool_call> tags? No: <tool_call>not json</tool_call>';
    expect(extractInlineToolCalls(text).calls, isEmpty);
    expect(extractInlineToolCalls(text).text, text);
    expect(extractInlineToolCalls('plain').text, 'plain');
  });

  test('streaming decoder never shows the markup, split anywhere', () {
    for (final size in [1, 3, 7, 50]) {
      final decoder = InlineToolCallDecoder();
      final shown = StringBuffer();
      const text = 'Searching now.\n$_qwenReply';
      for (var i = 0; i < text.length; i += size) {
        shown.write(
          decoder.add(
            text.substring(i, i + size > text.length ? text.length : i + size),
          ),
        );
      }
      shown.write(decoder.flush());
      expect(shown.toString().trim(), 'Searching now.', reason: 'size $size');
      expect(decoder.calls.single.name, 'web.search');
      expect(decoder.calls.single.arguments['count'], 10);
    }
  });

  test('an unclosed block at the end of the stream still counts', () {
    final decoder = InlineToolCallDecoder();
    final shown = decoder.add(
      '<tool_call>\n<function=web.fetch>\n<parameter=url>\nhttps://a.b/\n',
    );
    expect(shown, isEmpty);
    expect(decoder.flush(), isEmpty);
    expect(decoder.calls.single.arguments, {'url': 'https://a.b/'});
  });
}
