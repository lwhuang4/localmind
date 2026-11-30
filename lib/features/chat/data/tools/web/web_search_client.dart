import 'package:dio/dio.dart';

/// Where built-in web search sends queries.
enum WebSearchProviderKind {
  /// A SearXNG instance, usually self-hosted. Needs `json` in its
  /// `search.formats` setting.
  searxng,
  brave,
  tavily;

  bool get needsApiKey => this != WebSearchProviderKind.searxng;

  static WebSearchProviderKind parse(Object? raw) =>
      WebSearchProviderKind.values.firstWhere(
        (kind) => kind.name == raw,
        orElse: () => WebSearchProviderKind.searxng,
      );
}

class WebSearchResult {
  const WebSearchResult({
    required this.title,
    required this.url,
    this.snippet = '',
    this.imageUrl,
    this.thumbnailUrl,
  });

  final String title;

  /// The page the result (or the picture) is on.
  final String url;
  final String snippet;

  /// For a picture result: the picture itself and a small preview.
  final String? imageUrl;
  final String? thumbnailUrl;

  bool get isImage => imageUrl != null;

  Map<String, dynamic> toJson() => {
    'title': title,
    'url': url,
    if (snippet.isNotEmpty) 'snippet': snippet,
    'img_src': ?imageUrl,
    'thumbnail_src': ?thumbnailUrl,
  };
}

class WebSearchException implements Exception {
  const WebSearchException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// One search backend.
abstract class WebSearchClient {
  Future<List<WebSearchResult>> search(String query, {int count = 5});
}

/// A backend that can also search for pictures.
abstract class WebImageSearchClient implements WebSearchClient {
  Future<List<WebSearchResult>> searchImages(String query, {int count = 6});
}

/// SearXNG rewrites picture results' text to
/// `Image: ![title](thumb) full size: <link>`; that belongs in the image
/// fields, not in a snippet.
final _imageMarkdown = RegExp(
  r'(?:Image:\s*)?!\[[^\]]*\]\([^)\s]*\)(?:\s*full size:\s*\S+)?',
);

String? _httpUrl(Object? value) {
  final text = value?.toString().trim() ?? '';
  if (text.startsWith('//')) return 'https:$text';
  return text.startsWith('http://') || text.startsWith('https://')
      ? text
      : null;
}

final _tagPattern = RegExp(r'<[^>]+>');
final _spacePattern = RegExp(r'\s+');

/// Search APIs wrap matches in `<strong>` and similar; keep plain text.
String _plain(Object? value) => (value?.toString() ?? '')
    .replaceAll(_tagPattern, '')
    .replaceAll('&amp;', '&')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll(_spacePattern, ' ')
    .trim();

List<WebSearchResult> _results(
  Object? list, {
  required String snippetKey,
  required int count,
}) {
  if (list is! List) return const [];
  final results = <WebSearchResult>[];
  for (final item in list) {
    if (item is! Map) continue;
    final url = item['url']?.toString() ?? '';
    if (!url.startsWith('http')) continue;
    final image = _httpUrl(item['img_src']);
    results.add(
      WebSearchResult(
        title: _plain(item['title']).isEmpty ? url : _plain(item['title']),
        url: url,
        snippet: image != null
            ? ''
            : _plain(item[snippetKey])
                  .replaceAll(_imageMarkdown, '')
                  .replaceAll(_spacePattern, ' ')
                  .trim(),
        imageUrl: image,
        thumbnailUrl: image == null ? null : _httpUrl(item['thumbnail_src']),
      ),
    );
    if (results.length >= count) break;
  }
  return results;
}

Never _fail(DioException e, String provider) {
  final status = e.response?.statusCode;
  if (status == 401 || status == 403) {
    throw WebSearchException('$provider rejected the API key or URL.');
  }
  if (status == 429) {
    throw WebSearchException('$provider rate limit or quota reached.');
  }
  if (status != null) {
    throw WebSearchException('$provider answered HTTP $status.');
  }
  final reason = e.message ?? e.error?.toString();
  throw WebSearchException(
    reason == null || reason.isEmpty
        ? 'Could not reach $provider.'
        : 'Could not reach $provider: $reason',
  );
}

class SearxngSearchClient implements WebImageSearchClient {
  SearxngSearchClient(this.baseUrl, {Dio? dio}) : _dio = dio ?? Dio();

  final String baseUrl;
  final Dio _dio;

  @override
  Future<List<WebSearchResult>> search(String query, {int count = 5}) =>
      _search(query, count: count);

  /// `categories=images`: results carry `img_src` and `thumbnail_src`.
  @override
  Future<List<WebSearchResult>> searchImages(
    String query, {
    int count = 6,
  }) async => [
    for (final result in await _search(query, count: count, category: 'images'))
      if (result.isImage) result,
  ];

  Future<List<WebSearchResult>> _search(
    String query, {
    required int count,
    String? category,
  }) async {
    final base = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (base.isEmpty) {
      throw const WebSearchException('No SearXNG URL is set.');
    }
    try {
      final response = await _dio.get<Object?>(
        '$base/search',
        queryParameters: {
          'q': query,
          'format': 'json',
          'categories': ?category,
        },
        options: Options(responseType: ResponseType.json),
      );
      final data = response.data;
      if (data is! Map) {
        throw const WebSearchException(
          'SearXNG did not return JSON. Enable the json format in its '
          'settings.yml (search.formats).',
        );
      }
      return _results(data['results'], snippetKey: 'content', count: count);
    } on DioException catch (e) {
      if (e.response?.statusCode == 403) {
        throw const WebSearchException(
          'SearXNG refused JSON results. Enable the json format in its '
          'settings.yml (search.formats).',
        );
      }
      _fail(e, 'SearXNG');
    }
  }
}

class BraveSearchClient implements WebImageSearchClient {
  BraveSearchClient(this.apiKey, {Dio? dio}) : _dio = dio ?? Dio();

  final String apiKey;
  final Dio _dio;

  @override
  Future<List<WebSearchResult>> search(String query, {int count = 5}) async {
    try {
      final response = await _dio.get<Object?>(
        'https://api.search.brave.com/res/v1/web/search',
        queryParameters: {'q': query, 'count': count},
        options: Options(
          headers: {
            'Accept': 'application/json',
            'X-Subscription-Token': apiKey,
          },
          responseType: ResponseType.json,
        ),
      );
      final data = response.data;
      final web = data is Map ? data['web'] : null;
      return _results(
        web is Map ? web['results'] : null,
        snippetKey: 'description',
        count: count,
      );
    } on DioException catch (e) {
      _fail(e, 'Brave Search');
    }
  }

  @override
  Future<List<WebSearchResult>> searchImages(
    String query, {
    int count = 6,
  }) async {
    try {
      final response = await _dio.get<Object?>(
        'https://api.search.brave.com/res/v1/images/search',
        queryParameters: {'q': query, 'count': count},
        options: Options(
          headers: {
            'Accept': 'application/json',
            'X-Subscription-Token': apiKey,
          },
          responseType: ResponseType.json,
        ),
      );
      final data = response.data;
      final list = data is Map ? data['results'] : null;
      if (list is! List) return const [];
      return _results(
        [
          for (final item in list)
            if (item is Map)
              {
                'title': item['title'],
                'url': item['url'],
                'img_src': (item['properties'] as Map?)?['url'],
                'thumbnail_src': (item['thumbnail'] as Map?)?['src'],
              },
        ],
        snippetKey: 'none',
        count: count,
      );
    } on DioException catch (e) {
      _fail(e, 'Brave Search');
    }
  }
}

class TavilySearchClient implements WebSearchClient {
  TavilySearchClient(this.apiKey, {Dio? dio}) : _dio = dio ?? Dio();

  final String apiKey;
  final Dio _dio;

  @override
  Future<List<WebSearchResult>> search(String query, {int count = 5}) async {
    try {
      final response = await _dio.post<Object?>(
        'https://api.tavily.com/search',
        data: {'query': query, 'max_results': count},
        options: Options(
          headers: {'Authorization': 'Bearer $apiKey'},
          responseType: ResponseType.json,
        ),
      );
      final data = response.data;
      return _results(
        data is Map ? data['results'] : null,
        snippetKey: 'content',
        count: count,
      );
    } on DioException catch (e) {
      _fail(e, 'Tavily');
    }
  }
}
