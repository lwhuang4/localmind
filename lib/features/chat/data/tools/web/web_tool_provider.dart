import '../tool_definition.dart';
import '../tool_registry.dart';
import 'web_search_client.dart';
import 'web_search_service.dart';
import 'web_sources.dart';

/// `web.search` and `web.fetch`, offered to models that call tools.
class WebToolProvider implements ToolProvider {
  WebToolProvider({
    required this.service,
    this.enabled = true,
    WebSourceLedger? ledger,
  }) : ledger = ledger ?? WebSourceLedger();

  final WebSearchService service;
  final bool enabled;

  /// Numbers the links so `[n]` is the same page across one reply's calls.
  final WebSourceLedger ledger;

  static const searchTool = 'web.search';
  static const fetchTool = 'web.fetch';

  static bool isWebTool(String name) => name == searchTool || name == fetchTool;

  @override
  Future<List<ToolDefinition>> listTools() async {
    if (!enabled || !await service.isConfigured()) return const [];
    return const [
      ToolDefinition(
        name: searchTool,
        description:
            'Search the web. Returns numbered results, one per line: '
            '[n] title — link — snippet. Use it for recent events, facts you '
            'are unsure of, or anything the user asks you to look up. Follow '
            'up with web.fetch to read a result. Cite the sources you use as '
            '[n].',
        inputSchema: {
          'type': 'object',
          'properties': {
            'query': {'type': 'string', 'description': 'What to search for.'},
            'count': {
              'type': 'integer',
              'description': 'Number of results, 1 to 10. Defaults to 5.',
            },
          },
          'required': ['query'],
        },
        providerType: ToolProviderType.builtIn,
      ),
      ToolDefinition(
        name: fetchTool,
        description:
            'Read a web page and return its main text, after a first line '
            '[n] title — link. Use it on a link from web.search or one the '
            'user gave. Cite the sources you use as [n].',
        inputSchema: {
          'type': 'object',
          'properties': {
            'url': {'type': 'string', 'description': 'An http or https link.'},
          },
          'required': ['url'],
        },
        providerType: ToolProviderType.builtIn,
      ),
    ];
  }

  @override
  Future<ToolExecutionResult> execute(
    String name,
    Map<String, dynamic> args,
  ) async {
    try {
      switch (name) {
        case searchTool:
          final query = args['query']?.toString() ?? '';
          final count = (args['count'] as num?)?.toInt() ?? 5;
          final results = await service.search(query, count: count);
          if (results.isEmpty) {
            return const ToolExecutionResult.success('No results found.');
          }
          return ToolExecutionResult.success(
            [
              for (final r in results)
                formatSourceLine(
                  ledger.numberFor(r.url),
                  r.title,
                  r.url,
                  r.snippet,
                ),
            ].join('\n'),
          );
        case fetchTool:
          final requested = args['url']?.toString() ?? '';
          final page = await service.fetch(requested);
          ledger.alias(requested, page.url);
          final note = page.truncated ? '\n\n[Page text was shortened.]' : '';
          final head = formatSourceLine(
            ledger.numberFor(page.url),
            page.title,
            page.url,
          );
          return ToolExecutionResult.success('$head\n\n${page.text}$note');
        default:
          return const ToolExecutionResult.failure('Unknown web tool');
      }
    } on WebSearchException catch (e) {
      return ToolExecutionResult.failure(e.message);
    } catch (e) {
      return ToolExecutionResult.failure('Web tool failed: $e');
    }
  }
}
