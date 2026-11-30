import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/chat/data/tools/tool_definition.dart';
import 'package:localmind/features/chat/data/tools/tool_event.dart';
import 'package:localmind/features/chat/data/tools/web/web_search_client.dart';
import 'package:localmind/features/chat/data/tools/web/web_search_service.dart';
import 'package:localmind/features/chat/data/tools/web/web_sources.dart';
import 'package:localmind/features/chat/data/tools/web/web_tool_provider.dart';
import 'package:localmind/features/chat/views/components/chat_bubble/markdown/themed_gpt_markdown.dart';
import 'package:localmind/features/chat/views/components/chat_bubble/markdown/web_image.dart';

/// Trimmed live answers from the AXN SearXNG (public pages only).
String _fixture(String name) =>
    File('test/features/chat/tools/fixtures/$name').readAsStringSync();

class _Fixtures implements HttpClientAdapter {
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final images = options.queryParameters['categories'] == 'images';
    return ResponseBody.fromString(
      _fixture(
        images ? 'searxng_images.json' : 'searxng_web_with_pictures.json',
      ),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _NoKeys extends WebSearchKeyStore {
  @override
  Future<String?> read(WebSearchProviderKind kind) async => null;
}

WebSearchService _service(_Fixtures adapter) => WebSearchService(
  kind: WebSearchProviderKind.searxng,
  searxngUrl: 'http://searx.test',
  keyStore: _NoKeys(),
  client: SearxngSearchClient(
    'http://searx.test',
    dio: Dio()..httpClientAdapter = adapter,
  ),
);

/// A 1×1 transparent PNG.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

void main() {
  rebuildTests();

  group('SearXNG pictures', () {
    test('searchImages reads img_src, thumbnail_src and the page', () async {
      final adapter = _Fixtures();
      final client = SearxngSearchClient(
        'http://searx.test/',
        dio: Dio()..httpClientAdapter = adapter,
      );
      final images = await client.searchImages('apple watch sleep app');

      expect(adapter.requests.single.queryParameters['categories'], 'images');
      expect(images, hasLength(4));
      final first = images.first;
      expect(
        first.url,
        'https://support.apple.com/guide/watch/get-started-with-health-features-apd7941a2f19/watchos',
      );
      expect(first.imageUrl, startsWith('https://help.apple.com/assets/'));
      expect(first.thumbnailUrl, startsWith('https://ts2.mm.bing.net/th?id='));
      expect(first.snippet, isEmpty);
      expect(
        images.last.thumbnailUrl,
        startsWith('https://thumb.wikimedia.org/'),
      );
    });

    test('web.search keeps picture markdown out of snippets', () async {
      final client = SearxngSearchClient(
        'http://searx.test',
        dio: Dio()..httpClientAdapter = _Fixtures(),
      );
      final results = await client.search('apple watch sleep screenshot');
      expect(results.where((r) => r.isImage), hasLength(2));
      for (final result in results) {
        expect(result.snippet, isNot(contains('![')));
        expect(result.snippet, isNot(contains('full size:')));
      }
      expect(results.where((r) => !r.isImage).first.snippet, isNotEmpty);
    });
  });

  group('web.images', () {
    test('is offered only where picture search exists', () async {
      final tools = await WebToolProvider(
        service: _service(_Fixtures()),
      ).listTools();
      expect(tools.map((t) => t.name), contains(WebToolProvider.imagesTool));
      expect(WebToolProvider.isWebTool(WebToolProvider.imagesTool), isTrue);

      final tavily = WebSearchService(
        kind: WebSearchProviderKind.tavily,
        searxngUrl: '',
        keyStore: _NoKeys(),
        client: TavilySearchClient('key'),
      );
      expect(tavily.supportsImages, isFalse);
      final tavilyTools = await WebToolProvider(service: tavily).listTools();
      expect(
        tavilyTools.map((t) => t.name),
        isNot(contains(WebToolProvider.imagesTool)),
      );
    });

    test('returns numbered pictures in the same ledger as web.search', () async {
      final provider = WebToolProvider(service: _service(_Fixtures()));
      final search = await provider.execute(WebToolProvider.searchTool, {
        'query': 'apple watch sleep screenshot',
      });
      final images = await provider.execute(WebToolProvider.imagesTool, {
        'query': 'apple watch sleep app',
        'count': 4,
      });
      expect(images.success, isTrue);
      final lines = images.output.split('\n');
      expect(lines, hasLength(4));
      expect(
        lines.first,
        matches(
          RegExp(
            r'^\[\d+\] Get started with health features on Apple Wa… — '
            r'https://support\.apple\.com/\S+ — image: https://help\.apple\.com/\S+ — '
            r'thumbnail: https://ts2\.mm\.bing\.net/\S+$',
          ),
        ),
      );

      final fromSearch = {
        for (final s in parseSourceLines(search.output)) s.url: s.number,
      };
      final pictures = parseSourceLines(images.output);
      expect(pictures.every((s) => s.isImage), isTrue);
      // A page already numbered by web.search keeps its number.
      for (final picture in pictures) {
        if (fromSearch[picture.url] case final n?) {
          expect(picture.number, n);
        }
      }
      // New pages continue after the search's numbers.
      expect(
        pictures.map((p) => p.number).toSet().length,
        pictures.map((p) => p.url).toSet().length,
      );
    });

    test('picture pages feed the Sources footer and the picture index', () {
      final output = [
        formatImageLine(
          3,
          'Sleep app',
          'https://support.apple.com/sleep',
          'https://help.apple.com/a.png',
          'https://ts2.mm.bing.net/th?id=A',
        ),
      ].join('\n');
      final events = [
        ToolEvent(
          eventId: 'e.completed',
          timestamp: DateTime.utc(2026, 11, 29),
          status: ToolEventStatus.completed,
          toolName: WebToolProvider.imagesTool,
          providerType: ToolProviderType.builtIn,
          result: output,
        ),
      ];
      final found = webSourcesFromEvents(events);
      expect(found.searched.single.url, 'https://support.apple.com/sleep');
      final out = buildSourcedAnswer(
        answer: 'Here it is: ![Sleep app](https://help.apple.com/a.png) [3]',
        fetched: found.fetched,
        searched: found.searched,
      )!;
      expect(
        out,
        startsWith(
          'Here it is: ![Sleep app](https://help.apple.com/a.png) [1]',
        ),
      );
      expect(
        out,
        contains('**[1]** [Sleep app](https://support.apple.com/sleep)'),
      );

      final index = webImagesFromEvents(events);
      expect(index.keys, [
        'https://help.apple.com/a.png',
        'https://ts2.mm.bing.net/th?id=A',
      ]);
      expect(
        index['https://help.apple.com/a.png']!.url,
        'https://support.apple.com/sleep',
      );
    });
  });

  group('picture widgets', () {
    Widget app(Widget child) => MaterialApp(
      home: Scaffold(body: Center(child: child)),
    );

    testWidgets('loads a picture', (tester) async {
      final asked = <String>[];
      await tester.pumpWidget(
        app(
          SafeNetworkImage(
            url: 'https://img.test/ok.png',
            width: 80,
            height: 80,
            loader: (url) async {
              asked.add(url);
              return _png;
            },
          ),
        ),
      );
      await tester.pump();
      expect(asked, ['https://img.test/ok.png']);
      expect(find.byKey(const ValueKey('web_image_loaded')), findsOneWidget);
    });

    testWidgets('falls back to the second link, then to a placeholder', (
      tester,
    ) async {
      final asked = <String>[];
      Future<Uint8List> loader(String url) async {
        asked.add(url);
        if (url.contains('good')) return _png;
        throw StateError('404');
      }

      await tester.pumpWidget(
        app(
          SafeNetworkImage(
            url: 'https://img.test/bad-thumb.png',
            fallbackUrl: 'https://img.test/good-full.png',
            loader: loader,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(asked, [
        'https://img.test/bad-thumb.png',
        'https://img.test/good-full.png',
      ]);
      expect(find.byKey(const ValueKey('web_image_loaded')), findsOneWidget);

      await tester.pumpWidget(
        app(
          SafeNetworkImage(
            url: 'https://img.test/bad-only.png',
            alt: 'Sleep app',
            loader: loader,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('web_image_fallback')), findsOneWidget);
      expect(find.text('Sleep app'), findsOneWidget);
    });

    testWidgets('never loads a non-http link', (tester) async {
      final asked = <String>[];
      for (final url in [
        'file:///sdcard/secret.png',
        'data:image/png;base64,AAAA',
        'javascript:alert(1)',
        'content://media/1',
      ]) {
        await tester.pumpWidget(
          app(
            SafeNetworkImage(
              key: ValueKey(url),
              url: url,
              loader: (u) async {
                asked.add(u);
                return _png;
              },
            ),
          ),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('web_image_fallback')),
          findsOneWidget,
          reason: url,
        );
      }
      expect(asked, isEmpty);
    });

    testWidgets('a reply\'s picture shows its preview, capped in size', (
      tester,
    ) async {
      final asked = <String>[];
      SafeNetworkImage.defaultLoader = (url) async {
        asked.add(url);
        return _png;
      };
      addTearDown(() => SafeNetworkImage.defaultLoader = loadWebImage);
      final source = parseSourceLines(
        formatImageLine(
          1,
          'Sleep app',
          'https://support.apple.com/sleep',
          'https://help.apple.com/full.png',
          'https://ts2.mm.bing.net/th?id=thumb',
        ),
      ).single;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WebImageScope(
              images: {source.imageUrl!: source, source.thumbnailUrl!: source},
              child: const ThemedGptMarkdown(
                content:
                    'Here: ![Sleep app](https://help.apple.com/full.png) [1]',
                isDark: false,
                style: TextStyle(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(asked.first, 'https://ts2.mm.bing.net/th?id=thumb');
      final box = tester.getSize(
        find.byKey(
          const ValueKey('markdown_image_https://help.apple.com/full.png'),
        ),
      );
      expect(box.height, lessThanOrEqualTo(220 + 8));
    });

    testWidgets('the grid shows one preview per picture', (tester) async {
      SafeNetworkImage.defaultLoader = (url) async => _png;
      addTearDown(() => SafeNetworkImage.defaultLoader = loadWebImage);
      final images = parseSourceLines(
        [
          for (var i = 1; i <= 4; i++)
            formatImageLine(
              i,
              'Picture $i',
              'https://page$i.test/',
              'https://img$i.test/full.png',
              'https://img$i.test/thumb.png',
            ),
        ].join('\n'),
      );
      await tester.pumpWidget(app(WebImageGrid(images: images)));
      await tester.pump();
      for (var i = 1; i <= 4; i++) {
        expect(find.byKey(ValueKey('web_image_tile_$i')), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('web_image_loaded')), findsNWidgets(4));
    });
  });
}

void rebuildTests() {
  testWidgets('a picture already loaded shows at once when rebuilt', (
    tester,
  ) async {
    var calls = 0;
    Future<Uint8List> loader(String url) async {
      calls++;
      return _png;
    }

    Widget image(Key key) => MaterialApp(
      home: Scaffold(
        body: SafeNetworkImage(
          key: key,
          url: 'https://img.test/rebuilt.png',
          width: 40,
          height: 40,
          loader: loader,
        ),
      ),
    );
    await tester.pumpWidget(image(const ValueKey(1)));
    await tester.pump();
    expect(find.byKey(const ValueKey('web_image_loaded')), findsOneWidget);

    // A new State (what gpt_markdown does on rebuild): no spinner frame.
    await tester.pumpWidget(image(const ValueKey(2)));
    expect(find.byKey(const ValueKey('web_image_loaded')), findsOneWidget);
    expect(find.byKey(const ValueKey('web_image_loading')), findsNothing);
    expect(calls, 1);
  });
}
