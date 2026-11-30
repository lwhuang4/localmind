import 'package:html/parser.dart' as html_parser;

import '../data/tools/web/web_page_fetcher.dart';
import 'markdown_code_segments.dart';

/// gpt_markdown shows HTML tags as raw text (only `<u>` is understood), and
/// models often answer with `<br>`, `<b>`, `<a href>` or HTML tables —
/// especially after reading web pages. Rewrites the common tags as markdown
/// and decodes HTML entities so the reply reads as formatted text.
///
/// Only known HTML tag names are touched, so `List<String>` or `<think>`
/// survive, and code (fenced blocks and inline spans) is left alone. A
/// whole HTML document outside a code block is reduced to its readable text.
/// `<br>` inside markdown table rows is kept: the table builder handles it.
String normalizeInlineHtml(String input) {
  if (!_anyHtml.hasMatch(input)) return input;

  final out = StringBuffer();
  for (final segment in splitFencedCode(input)) {
    if (segment.isCode) {
      out.write(segment.text);
      continue;
    }
    if (_htmlDocument.hasMatch(segment.text)) {
      out.write(WebPageFetcher.extractReadableText(segment.text).text);
      continue;
    }
    var last = 0;
    final prose = StringBuffer();
    for (final match in _inlineCode.allMatches(segment.text)) {
      prose.write(_convert(segment.text.substring(last, match.start)));
      prose.write(match[0]);
      last = match.end;
    }
    prose.write(_convert(segment.text.substring(last)));
    out.write(prose.toString().replaceAll(_extraBlankLines, '\n\n'));
  }
  return out.toString();
}

const _tagNames =
    'a|abbr|article|b|big|blockquote|center|cite|code|dd|del|details|div|'
    'dl|dt|em|figcaption|figure|font|footer|h[1-6]|header|hr|i|img|ins|kbd|'
    'li|main|mark|nav|ol|p|pre|q|section|small|span|strike|strong|sub|'
    'summary|sup|table|tbody|td|tfoot|th|thead|tr|tt|ul|var';

final _anyHtml = RegExp(
  '</?(?:$_tagNames|br)(?:\\s[^<>]*)?/?>|&(?:[a-z]+|#\\d+|#x[0-9a-f]+);',
  caseSensitive: false,
);
final _htmlDocument = RegExp(
  r'<!doctype html|<html[\s>]',
  caseSensitive: false,
);

/// A backtick run, then the shortest text up to a run of the same length.
final _inlineCode = RegExp(r'(?<!`)(`+)(?!`)[\s\S]*?(?<!`)\1(?!`)');
final _extraBlankLines = RegExp(r'\n[ \t]*\n(?:[ \t]*\n)+');

RegExp _tag(String names, {bool closing = false}) => RegExp(
  closing ? '</(?:$names)\\s*>' : '<(?:$names)(?:\\s[^<>]*)?/?>',
  caseSensitive: false,
);

final _table = RegExp(r'<table[\s>][\s\S]*?</table\s*>', caseSensitive: false);
final _link = RegExp(
  r'''<a\s[^<>]*?href\s*=\s*["']([^"']*)["'][^<>]*>([\s\S]*?)</a\s*>''',
  caseSensitive: false,
);
final _image = RegExp(
  r'''<img\s[^<>]*?src\s*=\s*["']([^"']+)["'][^<>]*>''',
  caseSensitive: false,
);
final _imageAlt = RegExp(
  r'''alt\s*=\s*["']([^"']*)["']''',
  caseSensitive: false,
);
final _heading = RegExp(
  r'<h([1-6])(?:\s[^<>]*)?>([\s\S]*?)</h\1\s*>',
  caseSensitive: false,
);
final _summary = RegExp(
  r'<summary(?:\s[^<>]*)?>([\s\S]*?)</summary\s*>',
  caseSensitive: false,
);
final _lineBreak = _tag('br');
final _rule = _tag('hr');
final _bold = RegExp(r'</?(?:b|strong)(?:\s[^<>]*)?>', caseSensitive: false);
final _italic = RegExp(
  r'</?(?:i|em|cite|var)(?:\s[^<>]*)?>',
  caseSensitive: false,
);
final _strike = RegExp(
  r'</?(?:del|strike)(?:\s[^<>]*)?>',
  caseSensitive: false,
);
final _code = RegExp(r'</?(?:code|kbd|tt)(?:\s[^<>]*)?>', caseSensitive: false);
final _listItem = _tag('li');
final _paragraph = RegExp(
  r'</?(?:p|div|section|article|header|footer|main|nav|figure|figcaption|'
  r'blockquote|pre|ul|ol|dl|dd|dt|details|center)(?:\s[^<>]*)?>',
  caseSensitive: false,
);
final _leftover = RegExp(
  '</?(?:$_tagNames)(?:\\s[^<>]*)?/?>',
  caseSensitive: false,
);

String _convert(String text) {
  if (!_anyHtml.hasMatch(text)) return text;
  var result = text.replaceAllMapped(_table, (m) => _tableToMarkdown(m[0]!));
  result = result
      .replaceAllMapped(_link, (m) {
        final label = _stripTags(m[2]!).trim();
        final url = m[1]!.trim();
        if (url.isEmpty) return label;
        return '[${label.isEmpty ? url : label}]($url)';
      })
      .replaceAllMapped(_image, (m) {
        final alt = _imageAlt.firstMatch(m[0]!)?[1] ?? '';
        return '![$alt](${m[1]!.trim()})';
      })
      .replaceAllMapped(
        _heading,
        (m) => '\n\n${'#' * int.parse(m[1]!)} ${_stripTags(m[2]!).trim()}\n\n',
      )
      .replaceAllMapped(
        _summary,
        (m) => '\n\n**${_stripTags(m[1]!).trim()}**\n\n',
      );
  result = _replaceLineBreaks(result)
      .replaceAll(_rule, '\n\n---\n\n')
      .replaceAll(_bold, '**')
      .replaceAll(_italic, '*')
      .replaceAll(_strike, '~~')
      .replaceAll(_code, '`')
      .replaceAll(_listItem, '\n- ')
      .replaceAll(_tag('li', closing: true), '')
      .replaceAll(_paragraph, '\n\n')
      .replaceAll(_leftover, '');
  return _decodeEntities(result);
}

/// `<br>` becomes a newline, except inside markdown table rows.
String _replaceLineBreaks(String text) {
  if (!_lineBreak.hasMatch(text)) return text;
  return text
      .split('\n')
      .map(
        (line) => line.trimLeft().startsWith('|')
            ? line
            : line.replaceAll(_lineBreak, '\n'),
      )
      .join('\n');
}

String _tableToMarkdown(String html) {
  final table = html_parser.parseFragment(html).querySelector('table');
  if (table == null) return _stripTags(html);
  final rows = <List<String>>[];
  for (final row in table.querySelectorAll('tr')) {
    final cells = row.children
        .where((cell) => cell.localName == 'td' || cell.localName == 'th')
        .map(
          (cell) => cell.text
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim()
              .replaceAll('|', r'\|'),
        )
        .toList();
    if (cells.isNotEmpty) rows.add(cells);
  }
  if (rows.isEmpty) return '';
  final width = rows.map((r) => r.length).reduce((a, b) => a > b ? a : b);
  String line(List<String> cells) =>
      '| ${[...cells, for (var i = cells.length; i < width; i++) ''].join(' | ')} |';
  return [
    '',
    line(rows.first),
    '|${List.filled(width, ' --- ').join('|')}|',
    for (final row in rows.skip(1)) line(row),
    '',
  ].join('\n');
}

String _stripTags(String html) =>
    _decodeEntities(html.replaceAll(_lineBreak, ' ').replaceAll(_leftover, ''));

const _namedEntities = {
  'nbsp': ' ',
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'quot': '"',
  'apos': "'",
  'ndash': '–',
  'mdash': '—',
  'hellip': '…',
  'lsquo': '‘',
  'rsquo': '’',
  'ldquo': '“',
  'rdquo': '”',
  'middot': '·',
  'bull': '•',
  'copy': '©',
  'reg': '®',
  'trade': '™',
  'deg': '°',
  'times': '×',
};
final _entity = RegExp(
  r'&(?:([a-z]+)|#(\d+)|#x([0-9a-f]+));',
  caseSensitive: false,
);

String _decodeEntities(String text) {
  if (!text.contains('&')) return text;
  return text.replaceAllMapped(_entity, (m) {
    if (m[1] != null) return _namedEntities[m[1]!.toLowerCase()] ?? m[0]!;
    final code = m[2] != null
        ? int.tryParse(m[2]!)
        : int.tryParse(m[3]!, radix: 16);
    if (code == null || code <= 0 || code > 0x10FFFF) return m[0]!;
    return String.fromCharCode(code);
  });
}

/// Tool output for display: an HTML page (e.g. from an MCP or LM Studio
/// fetch tool) is shown as its readable text instead of raw markup.
String readableToolOutput(String output) {
  final trimmed = output.trimLeft();
  final looksLikeHtml =
      _htmlDocument.hasMatch(output) ||
      (trimmed.startsWith('<') && _leftover.allMatches(output).length >= 3);
  if (!looksLikeHtml) return output;
  final page = WebPageFetcher.extractReadableText(output);
  final text = [page.title, page.text].where((s) => s.isNotEmpty).join('\n\n');
  return text.isEmpty ? output : text;
}
