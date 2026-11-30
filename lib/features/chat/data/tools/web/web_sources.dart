import '../tool_event.dart';
import 'web_tool_provider.dart';

/// A web page a reply drew on: its `[number]`, title and link.
class WebSource {
  const WebSource({
    required this.number,
    required this.title,
    required this.url,
    this.snippet = '',
    this.fetched = false,
  });

  final int number;
  final String title;
  final String url;
  final String snippet;

  /// Read in full with `web.fetch`, not just listed by a search.
  final bool fetched;

  String get domain {
    final host = Uri.tryParse(url)?.host ?? '';
    return host.startsWith('www.') ? host.substring(4) : host;
  }
}

/// Numbers every link the web tools hand the model, so `[n]` means the same
/// page in every search and fetch of one reply. Reset at the start of each
/// user turn.
class WebSourceLedger {
  final Map<String, int> _numbers = {};

  int numberFor(String url) =>
      _numbers.putIfAbsent(_key(url), () => _numbers.length + 1);

  /// Gives [alias] (a redirect target, say) the same number as [url].
  void alias(String url, String alias) {
    final number = numberFor(url);
    _numbers.putIfAbsent(_key(alias), () => number);
  }

  void reset() => _numbers.clear();

  static String _key(String url) {
    var key = url.trim();
    while (key.endsWith('/')) {
      key = key.substring(0, key.length - 1);
    }
    return key;
  }
}

/// `[3] Title — https://example.com/page — snippet`, the line format of
/// `web.search` results and of the first line of a `web.fetch` result.
final _sourceLine = RegExp(
  r'^\[(\d+)\] (.*?) — (https?://\S+)(?: — (.*))?$',
  multiLine: true,
);

String formatSourceLine(int number, String title, String url, [String? note]) {
  final clean = title.replaceAll(RegExp(r'\s+'), ' ').trim();
  final extra = note?.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
  return '[$number] ${clean.isEmpty ? url : clean} — $url'
      '${extra.isEmpty ? '' : ' — $extra'}';
}

/// The numbered sources in a tool output, in order.
List<WebSource> parseSourceLines(String output, {bool fetched = false}) => [
  for (final match in _sourceLine.allMatches(output))
    WebSource(
      number: int.parse(match[1]!),
      title: match[2]!,
      url: match[3]!,
      snippet: match[4] ?? '',
      fetched: fetched,
    ),
];

/// The per-message web search context ([WebSearchService.buildContext]):
/// `[n] Title` then the link on the next line; results with a page excerpt
/// were read.
final _contextHead = RegExp(r'^\[(\d+)\] (.+)$');

List<WebSource> parseWebContextSources(String context) {
  final sources = <WebSource>[];
  for (final block in context.split(RegExp(r'\n\n(?=\[\d+\] )'))) {
    final lines = block.split('\n');
    if (lines.length < 2) continue;
    final head = _contextHead.firstMatch(lines[0]);
    final url = lines[1].trim();
    if (head == null || !url.startsWith('http')) continue;
    sources.add(
      WebSource(
        number: int.parse(head[1]!),
        title: head[2]!.trim(),
        url: url,
        fetched: block.contains('\nPage excerpt:'),
      ),
    );
  }
  return sources;
}

/// Pages read and results listed by the completed web tool calls in
/// [events].
({List<WebSource> fetched, List<WebSource> searched}) webSourcesFromEvents(
  List<ToolEvent> events,
) {
  final fetched = <WebSource>[];
  final searched = <WebSource>[];
  for (final event in events) {
    if (event.status != ToolEventStatus.completed) continue;
    final result = event.result ?? '';
    if (event.toolName == WebToolProvider.fetchTool) {
      final first = result.split('\n').first;
      fetched.addAll(parseSourceLines(first, fetched: true).take(1));
    } else if (event.toolName == WebToolProvider.searchTool) {
      searched.addAll(parseSourceLines(result));
    }
  }
  return (fetched: fetched, searched: searched);
}

final _citation = RegExp(r'\[(\d+)\](?!\()');

/// Which sources the footer lists: pages that were read first, then the
/// search results the answer cites; when it cites none, the top search
/// results. One entry per link.
List<WebSource> selectFooterSources({
  required String answer,
  required List<WebSource> fetched,
  required List<WebSource> searched,
  int topResults = 3,
  int max = 8,
}) {
  final cited = {
    for (final match in _citation.allMatches(answer)) int.parse(match[1]!),
  };
  final citedSearch = [
    for (final source in searched)
      if (cited.contains(source.number)) source,
  ];
  final picked = <WebSource>[];
  final seen = <String>{};
  void add(WebSource source) {
    if (picked.length >= max) return;
    if (seen.add(WebSourceLedger._key(source.url))) picked.add(source);
  }

  fetched.forEach(add);
  (citedSearch.isNotEmpty ? citedSearch : searched.take(topResults)).forEach(
    add,
  );
  return picked;
}

const sourcesHeading = '**Sources**';

/// A "Sources" heading or label the model wrote itself.
final _ownSources = RegExp(
  r'^\s*(?:#{1,6}\s*)?(?:\*\*|__)?(?:sources|references)(?:\*\*|__)?\s*:?\s*(?:\*\*)?\s*$',
  multiLine: true,
  caseSensitive: false,
);

bool hasOwnSourcesList(String answer) => _ownSources.hasMatch(answer);

/// The footer appended to an answer, or null when there is nothing to list
/// or the answer already ends with its own sources.
String? sourcesFooter(String answer, List<WebSource> sources) {
  if (sources.isEmpty || hasOwnSourcesList(answer)) return null;
  final lines = [
    for (final source in sources)
      '**[${source.number}]** [${_linkText(source.title, source.url)}]'
          '(${source.url}) · ${source.domain}',
  ];
  return '$sourcesHeading\n\n${lines.join('\n\n')}';
}

String _linkText(String title, String url) {
  final text = title.replaceAll(RegExp(r'[\[\]]'), '').trim();
  return text.isEmpty ? url : text;
}

/// A footer line: `**[n]** [title](link) · domain`. (gpt_markdown drops a
/// plain `[n]` that is followed by a link on the same line.)
final _footerLine = RegExp(
  r'^\*\*\[(\d+)\]\*\* \[[^\]\n]*\]\((https?://[^)\s]+)\)',
  multiLine: true,
);

/// `[n]` → link, read from the Sources footer in [content], so the numbers
/// in the answer can open their page.
Map<String, String> footerSourceLinks(String content) {
  final start = content.lastIndexOf(sourcesHeading);
  if (start < 0) return const {};
  return {
    for (final match in _footerLine.allMatches(content, start))
      match[1]!: match[2]!,
  };
}
