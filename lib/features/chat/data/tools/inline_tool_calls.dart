import 'dart:convert';

import 'adapters/tool_transport_adapter.dart';

/// Tool calls a model wrote into its answer text instead of the structured
/// `tool_calls` field. Servers only parse a model's native tool format when
/// the request carries `tools`; otherwise Qwen-family models print it:
///
/// ```text
/// <tool_call>
/// <function=web.search>
/// <parameter=query>
/// weather today
/// </parameter>
/// </function>
/// </tool_call>
/// ```
///
/// Hermes-style models print `<tool_call>{"name": …, "arguments": …}</tool_call>`.
/// Both forms are recognised.
const inlineToolCallOpen = '<tool_call>';
const inlineToolCallClose = '</tool_call>';

final _functionTag = RegExp(r'<function=([^>\s]+)\s*>');
final _parameter = RegExp(
  r'<parameter=([^>\s]+)\s*>([\s\S]*?)(?:</parameter\s*>|(?=<parameter=)|(?=</function)|$)',
);

/// Parses the text between `<tool_call>` and `</tool_call>`, or null when it
/// is neither form.
ParsedToolCall? parseInlineToolCall(String body, {required String id}) {
  final function = _functionTag.firstMatch(body);
  if (function != null) {
    final arguments = <String, dynamic>{};
    for (final match in _parameter.allMatches(body, function.end)) {
      arguments[match[1]!] = _parameterValue(match[2]!);
    }
    return ParsedToolCall(id: id, name: function[1]!, arguments: arguments);
  }

  final trimmed = body.trim();
  if (!trimmed.startsWith('{')) return null;
  try {
    final decoded = jsonDecode(trimmed);
    if (decoded is! Map) return null;
    final name = decoded['name'];
    if (name is! String || name.isEmpty) return null;
    var arguments = decoded['arguments'] ?? decoded['parameters'];
    if (arguments is String) {
      arguments = arguments.trim().isEmpty ? const {} : jsonDecode(arguments);
    }
    return ParsedToolCall(
      id: id,
      name: name,
      arguments: arguments is Map
          ? Map<String, dynamic>.from(arguments)
          : <String, dynamic>{},
    );
  } catch (_) {
    return null;
  }
}

Object? _parameterValue(String raw) {
  final value = raw
      .replaceFirst(RegExp(r'^\r?\n'), '')
      .replaceFirst(RegExp(r'\r?\n$'), '');
  final trimmed = value.trim();
  if (RegExp(r'^-?\d+(\.\d+)?$').hasMatch(trimmed) ||
      trimmed == 'true' ||
      trimmed == 'false' ||
      trimmed == 'null' ||
      (trimmed.startsWith('{') && trimmed.endsWith('}')) ||
      (trimmed.startsWith('[') && trimmed.endsWith(']'))) {
    try {
      return jsonDecode(trimmed);
    } catch (_) {}
  }
  return value;
}

/// Answer text with its inline tool calls taken out.
typedef InlineToolCallSplit = ({String text, List<ParsedToolCall> calls});

/// Removes every `<tool_call>…</tool_call>` block from [text] (an unclosed
/// one at the end too) and returns the calls it held. Blocks that are
/// neither form stay in the text. Code fences are not special-cased: a
/// model quoting this markup in an answer is rare, a model emitting it
/// instead of calling the tool is not.
InlineToolCallSplit extractInlineToolCalls(String text) {
  if (!text.contains(inlineToolCallOpen)) return (text: text, calls: const []);
  final calls = <ParsedToolCall>[];
  final out = StringBuffer();
  var start = 0;
  while (true) {
    final open = text.indexOf(inlineToolCallOpen, start);
    if (open < 0) {
      out.write(text.substring(start));
      break;
    }
    final bodyStart = open + inlineToolCallOpen.length;
    final close = text.indexOf(inlineToolCallClose, bodyStart);
    final end = close < 0 ? text.length : close + inlineToolCallClose.length;
    final body = text.substring(bodyStart, close < 0 ? text.length : close);
    final call = parseInlineToolCall(body, id: 'inline_${calls.length}');
    out.write(text.substring(start, open));
    if (call == null) {
      out.write(text.substring(open, end));
    } else {
      calls.add(call);
    }
    start = end;
  }
  final cleaned = calls.isEmpty
      ? out.toString()
      : out.toString().replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  return (text: cleaned, calls: calls);
}

/// Streaming form of [extractInlineToolCalls]: holds back text from the
/// first `<tool_call>` (or a partial one at the end of a chunk) so the
/// markup never reaches the screen, and collects the calls.
class InlineToolCallDecoder {
  String _pending = '';
  final List<ParsedToolCall> _calls = [];

  /// Calls found so far.
  List<ParsedToolCall> get calls => List.unmodifiable(_calls);

  /// Text that is safe to show now.
  String add(String chunk) {
    _pending += chunk;
    final buffer = StringBuffer();
    while (true) {
      final open = _pending.indexOf(inlineToolCallOpen);
      if (open < 0) {
        final keep = _partialOpenSuffix(_pending);
        buffer.write(_pending.substring(0, _pending.length - keep));
        _pending = _pending.substring(_pending.length - keep);
        break;
      }
      final close = _pending.indexOf(inlineToolCallClose, open);
      if (close < 0) {
        buffer.write(_pending.substring(0, open));
        _pending = _pending.substring(open);
        break;
      }
      final end = close + inlineToolCallClose.length;
      final split = extractInlineToolCalls(_pending.substring(open, end));
      buffer.write(_pending.substring(0, open));
      if (split.calls.isEmpty) {
        buffer.write(split.text);
      } else {
        _add(split.calls);
      }
      _pending = _pending.substring(end);
    }
    return buffer.toString();
  }

  /// The rest of the text once the stream ends. An unclosed block that
  /// parses as a call becomes a call; anything else is returned as text.
  String flush() {
    final text = _pending;
    _pending = '';
    if (text.isEmpty) return '';
    final split = extractInlineToolCalls(text);
    _add(split.calls);
    return split.text;
  }

  void _add(List<ParsedToolCall> calls) {
    for (final call in calls) {
      _calls.add(
        ParsedToolCall(
          id: 'inline_${_calls.length}',
          name: call.name,
          arguments: call.arguments,
        ),
      );
    }
  }

  static int _partialOpenSuffix(String text) {
    for (var length = inlineToolCallOpen.length - 1; length > 0; length--) {
      if (text.endsWith(inlineToolCallOpen.substring(0, length))) {
        return length;
      }
    }
    return 0;
  }
}
