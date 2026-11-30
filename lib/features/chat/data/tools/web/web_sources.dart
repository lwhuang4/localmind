import '../../../utils/markdown_code_segments.dart';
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

  /// For a picture result (`web.images`, or a picture among `web.search`
  /// results): the picture and its small preview.
  String? get imageUrl => _field(snippet, 'image');
  String? get thumbnailUrl => _field(snippet, 'thumbnail');
  bool get isImage => imageUrl != null;

  static String? _field(String snippet, String name) =>
      RegExp('(?:^| — )$name: (https?://\\S+)').firstMatch(snippet)?[1];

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

/// `[n] title — page — image: link — thumbnail: link` for a picture.
String formatImageLine(
  int number,
  String title,
  String page,
  String image, [
  String? thumbnail,
]) => formatSourceLine(
  number,
  title,
  page,
  'image: $image${thumbnail == null ? '' : ' — thumbnail: $thumbnail'}',
);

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
    } else if (event.toolName == WebToolProvider.searchTool ||
        event.toolName == WebToolProvider.imagesTool) {
      searched.addAll(parseSourceLines(result));
    }
  }
  return (fetched: fetched, searched: searched);
}

/// `[3]` or `[1, 3]` in prose, not a link's `[text](`.
final _citation = RegExp(r'\[(\d+(?:\s*,\s*\d+)*)\](?!\()');

Iterable<int> _citedNumbers(String answer) sync* {
  for (final match in _citation.allMatches(_prose(answer))) {
    yield* match[1]!.split(',').map((n) => int.parse(n.trim()));
  }
}

/// [text] without code blocks and inline code.
String _prose(String text) => [
  for (final segment in splitFencedCode(text))
    if (!segment.isCode) segment.text.replaceAll(_inlineCode, ' '),
].join('\n');

final _inlineCode = RegExp(r'(?<!`)(`+)(?!`)[\s\S]*?(?<!`)\1(?!`)');

/// Applies [convert] to the prose of [text], leaving code untouched.
String _mapProse(String text, String Function(String) convert) {
  final out = StringBuffer();
  for (final segment in splitFencedCode(text)) {
    if (segment.isCode) {
      out.write(segment.text);
      continue;
    }
    var last = 0;
    for (final match in _inlineCode.allMatches(segment.text)) {
      out.write(convert(segment.text.substring(last, match.start)));
      out.write(match[0]);
      last = match.end;
    }
    out.write(convert(segment.text.substring(last)));
  }
  return out.toString();
}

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
  final cited = _citedNumbers(answer).toSet();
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

/// [answer] with a Sources footer whose entries are numbered 1..k in order,
/// and its `[n]` markers (the tools' numbers) rewritten to match. A source
/// the answer cites is always listed; a marker that matches no source is
/// removed. Null when there is nothing to add or the answer has its own
/// sources list.
String? buildSourcedAnswer({
  required String answer,
  required List<WebSource> fetched,
  required List<WebSource> searched,
}) {
  if (answer.trim().isEmpty || hasOwnSourcesList(answer)) return null;
  final picked = selectFooterSources(
    answer: answer,
    fetched: fetched,
    searched: searched,
  );
  final known = <int, WebSource>{
    for (final source in [...searched, ...fetched]) source.number: source,
  };
  final listed = {
    for (final source in picked) WebSourceLedger._key(source.url),
  };
  for (final number in _citedNumbers(answer)) {
    final source = known[number];
    if (source != null && listed.add(WebSourceLedger._key(source.url))) {
      picked.add(source);
    }
  }
  if (picked.isEmpty) return null;

  // Old number → new; numbers of the same page (fetched and searched under
  // one ledger number, or aliases) share the entry.
  final byUrl = {
    for (var i = 0; i < picked.length; i++)
      WebSourceLedger._key(picked[i].url): i + 1,
  };
  final renumber = <int, int>{
    for (final entry in known.entries)
      entry.key: ?byUrl[WebSourceLedger._key(entry.value.url)],
  };
  final body = _mapProse(
    answer.trimRight(),
    (prose) => prose.replaceAllMapped(_citation, (match) {
      final numbers = <int>{
        for (final n in match[1]!.split(',')) ?renumber[int.parse(n.trim())],
      }.toList()..sort();
      // A marker with no source leaves a placeholder, removed below with
      // the space before it.
      return numbers.isEmpty ? '\u0000' : numbers.map((n) => '[$n]').join();
    }),
  ).replaceAll(RegExp('[ \t]*\u0000'), '');
  final footer = sourcesFooter(body, [
    for (var i = 0; i < picked.length; i++)
      WebSource(
        number: i + 1,
        title: picked[i].title,
        url: picked[i].url,
        fetched: picked[i].fetched,
      ),
  ]);
  return footer == null ? null : '$body\n\n$footer';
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

final _footerEntry = RegExp(
  r'^\*\*\[(\d+)\]\*\* \[([^\]\n]*)\]\((https?://[^)\s]+)\)(?: · (\S+))?\s*$',
);

/// [content] split into the answer and the entries of the Sources footer
/// the app added, or null when it has none.
({String body, List<WebSource> sources})? splitSourcesFooter(String content) {
  final start = content.lastIndexOf('\n$sourcesHeading\n');
  if (start < 0) return null;
  final sources = <WebSource>[];
  for (final line
      in content.substring(start + sourcesHeading.length + 2).split('\n')) {
    if (line.trim().isEmpty) continue;
    final match = _footerEntry.firstMatch(line.trim());
    if (match == null) return null;
    sources.add(
      WebSource(number: int.parse(match[1]!), title: match[2]!, url: match[3]!),
    );
  }
  if (sources.isEmpty) return null;
  return (body: content.substring(0, start).trimRight(), sources: sources);
}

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

/// The pictures web tools found in [events], by picture and preview link,
/// so a reply can show the preview inline, the picture full screen and the
/// page on long-press.
Map<String, WebSource> webImagesFromEvents(List<ToolEvent>? events) {
  final images = <String, WebSource>{};
  for (final event in events ?? const <ToolEvent>[]) {
    if (event.status != ToolEventStatus.completed ||
        (event.toolName != WebToolProvider.searchTool &&
            event.toolName != WebToolProvider.imagesTool)) {
      continue;
    }
    for (final source in parseSourceLines(event.result ?? '')) {
      if (!source.isImage) continue;
      images.putIfAbsent(source.imageUrl!, () => source);
      if (source.thumbnailUrl case final thumb?) {
        images.putIfAbsent(thumb, () => source);
      }
    }
  }
  return images;
}
