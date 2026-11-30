import 'dart:convert';

import '../data/tools/web/web_sources.dart';
import 'markdown_html.dart';

/// Results of a `web.search`-style tool: numbered `[n] title — link —
/// snippet` lines, or (older replies) a JSON list of objects with a `url`.
/// Null when [output] is something else.
List<Map<String, dynamic>>? parseSearchResults(String output) {
  final trimmed = output.trim();
  final lines = parseSourceLines(trimmed);
  if (lines.isNotEmpty &&
      lines.length == trimmed.split('\n').where((l) => l.isNotEmpty).length) {
    return [
      for (final source in lines)
        {
          'n': source.number,
          'title': source.title,
          'url': source.url,
          'snippet': source.snippet,
        },
    ];
  }
  if (!trimmed.startsWith('[')) return null;
  try {
    final decoded = jsonDecode(trimmed);
    if (decoded is! List || decoded.isEmpty) return null;
    final results = <Map<String, dynamic>>[];
    for (final item in decoded) {
      if (item is! Map || item['url'] is! String) return null;
      results.add(Map<String, dynamic>.from(item));
    }
    return results;
  } catch (_) {
    return null;
  }
}

/// A tool's output as readable markdown: search results become a numbered
/// list of links with their snippets, an HTML page becomes its text, and
/// anything else is returned unchanged.
String toolResultMarkdown(String output) {
  final results = parseSearchResults(output);
  if (results == null) return readableToolOutput(output);
  final lines = <String>[];
  for (var i = 0; i < results.length; i++) {
    final result = results[i];
    final url = result['url'] as String;
    final title = _oneLine(result['title']?.toString() ?? '');
    final label = (title.isEmpty ? url : title).replaceAll(
      RegExp(r'[\[\]]'),
      '',
    );
    lines.add('${result['n'] ?? i + 1}. **[$label]($url)**');
    final snippet = _oneLine(result['snippet']?.toString() ?? '');
    if (snippet.isNotEmpty) lines.add('   $snippet');
  }
  return lines.join('\n');
}

String _oneLine(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();
