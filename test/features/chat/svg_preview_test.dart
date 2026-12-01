import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/core/providers/storage_providers.dart';
import 'package:localmind/features/chat/views/components/chat_bubble/markdown/markdown_code_block.dart';
import 'package:localmind/features/chat/views/components/chat_bubble/markdown/svg_preview.dart';
import 'package:localmind/features/chat/views/components/chat_bubble/markdown/themed_gpt_markdown.dart';
import 'package:localmind/features/chat/views/components/chat_bubble/markdown/web_image.dart';
import 'package:localmind/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

final panda = File(
  'test/features/chat/fixtures/panda-bike.svg',
).readAsStringSync();

/// The reply from the user's screenshot, with the full test picture.
final pandaReply =
    'Here is a panda riding a bicycle. Save it as panda-bike.svg (or paste '
    'it into any SVG viewer/browser) and it renders immediately:\n\n'
    '```svg\n$panda```\n\nEnjoy!';

void main() {
  group('sanitizeSvg', () {
    test('keeps the panda picture whole', () {
      final result = sanitizeSvg(panda);
      expect(result.ok, isTrue);
      expect(result.removed, 0);
      expect(result.title, 'Panda riding a bicycle');
      expect(result.svg, contains('linearGradient id="sky"'));
      expect(result.svg, contains('fill="url(#sky)"'));
      expect(svgFileStem(result), 'panda-riding-a-bicycle');
    });

    test('drops scripts, handlers, foreignObject and outside links', () {
      const dirty = '''
<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" onload="alert(1)" viewBox="0 0 10 10">
  <script>alert('x')</script>
  <style>@import url(https://evil.example/x.css); rect { fill: red }</style>
  <foreignObject width="10" height="10"><div xmlns="http://www.w3.org/1999/xhtml">hi</div></foreignObject>
  <a href="javascript:alert(2)"><rect width="5" height="5" onclick="alert(3)"/></a>
  <a xlink:href="https://evil.example/"><circle r="2"/></a>
  <use href="https://evil.example/sprite.svg#icon"/>
  <use xlink:href="#local"/>
  <image href="https://tracker.example/pixel.png" width="1" height="1"/>
  <image xlink:href="file:///etc/passwd" width="1" height="1"/>
  <image href="data:text/html;base64,PHNjcmlwdD4=" width="1" height="1"/>
  <image href="data:image/png;base64,iVBORw0KGgo=" width="1" height="1"/>
  <rect id="local" width="2" height="2" fill="url(https://evil.example/f)" style="fill: url('http://evil.example/p')"/>
  <animate attributeName="href" to="javascript:alert(4)"/>
  <set attributeName="onclick" to="alert(5)"/>
</svg>''';
      final result = sanitizeSvg(dirty);
      expect(result.ok, isTrue);
      final svg = result.svg!;
      for (final banned in [
        '<script',
        'alert',
        'onload',
        'onclick',
        'foreignObject',
        'evil.example',
        'tracker.example',
        'file://',
        'data:text/html',
        '@import',
        'javascript:',
        '<animate',
        '<set',
      ]) {
        expect(svg, isNot(contains(banned)), reason: banned);
      }
      expect(svg, contains('xlink:href="#local"'));
      expect(svg, contains('data:image/png;base64,iVBORw0KGgo='));
      expect('<image'.allMatches(svg).length, 1);
      expect(svg, contains('<circle r="2"/>'), reason: 'link text kept');
      expect(result.removed, greaterThan(10));
    });

    test('refuses an SVG over the size cap', () {
      final big =
          '<svg xmlns="http://www.w3.org/2000/svg"><desc>'
          '${'x' * svgMaxBytes}</desc></svg>';
      final result = sanitizeSvg(big);
      expect(result.ok, isFalse);
      expect(result.error, 'too large');
    });

    test('refuses an SVG with too many elements', () {
      final many =
          '<svg xmlns="http://www.w3.org/2000/svg">'
          '${'<rect/>' * (svgMaxElements + 1)}</svg>';
      expect(sanitizeSvg(many).error, 'too many elements');
    });

    test('refuses malformed XML and non-SVG roots', () {
      expect(sanitizeSvg('<svg><g></svg>').error, 'malformed');
      expect(sanitizeSvg('<html><svg/></html>').error, 'not an svg');
    });
  });

  group('isPreviewableSvgBlock', () {
    test('svg blocks, and xml/html blocks with one svg root', () {
      expect(isPreviewableSvgBlock('svg', panda), isTrue);
      expect(
        isPreviewableSvgBlock('xml', '<?xml version="1.0"?>\n$panda'),
        isTrue,
      );
      expect(isPreviewableSvgBlock('html', '<!-- hi -->\n$panda'), isTrue);
      expect(isPreviewableSvgBlock('xml', '<note><to>x</to></note>'), isFalse);
      expect(isPreviewableSvgBlock('dart', panda), isFalse);
    });

    test('not while the block is still streaming', () {
      expect(isPreviewableSvgBlock('svg', panda, closed: false), isFalse);
      final half = panda.substring(0, panda.length ~/ 2);
      expect(isPreviewableSvgBlock('svg', half), isFalse);
    });
  });

  group('SVG code block', () {
    late String? copied;

    Future<void> pump(WidgetTester tester, String content) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      copied = null;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SingleChildScrollView(
                child: MarkdownBodyContent(content: content, isDark: false),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('the panda reply shows a preview; code behind a toggle', (
      tester,
    ) async {
      await pump(tester, pandaReply);

      expect(find.byKey(const ValueKey('svg_preview')), findsOneWidget);
      expect(find.byType(SafeSvg), findsOneWidget);
      expect(find.byType(HighlightedCode), findsNothing);

      await tester.tap(find.text('Show code'));
      await tester.pump();
      expect(find.byType(HighlightedCode), findsOneWidget);
      expect(find.text('Hide code'), findsOneWidget);

      await tester.tap(find.text('Copy'));
      await tester.pump();
      expect(copied, panda.trimRight());

      await tester.tap(find.text('Hide code'));
      await tester.pump();
      expect(find.byType(HighlightedCode), findsNothing);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('a tap opens the full-screen viewer with save and share', (
      tester,
    ) async {
      await pump(tester, pandaReply);
      await tester.tap(find.byKey(const ValueKey('svg_preview')));
      await tester.pumpAndSettle();

      expect(find.byType(SvgViewer), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(find.byTooltip('Share .svg'), findsOneWidget);
      expect(find.byTooltip('Save .svg'), findsOneWidget);
      expect(find.byTooltip('Save as PNG'), findsOneWidget);
      expect(find.text('Panda riding a bicycle'), findsOneWidget);
    });

    testWidgets('while streaming the block stays code only', (tester) async {
      final streaming = pandaReply.substring(
        0,
        pandaReply.indexOf('```\n\nEnjoy'),
      );
      await pump(tester, streaming);
      expect(find.byType(SafeSvg), findsNothing);
      expect(find.byType(HighlightedCode), findsOneWidget);
      expect(find.text('Show code'), findsNothing);
    });

    testWidgets('a malformed SVG falls back to code with a note', (
      tester,
    ) async {
      await pump(
        tester,
        '```svg\n<svg xmlns="http://www.w3.org/2000/svg"><g><rect/></svg>\n```',
      );
      expect(find.byType(SafeSvg), findsNothing);
      expect(find.text("Can't preview this SVG (malformed)"), findsOneWidget);
      expect(find.byType(HighlightedCode), findsOneWidget);
    });

    testWidgets('an oversize SVG falls back to code with a note', (
      tester,
    ) async {
      final big =
          '<svg xmlns="http://www.w3.org/2000/svg"><desc>'
          '${'x' * svgMaxBytes}</desc></svg>';
      await pump(tester, '```svg\n$big\n```');
      expect(find.byType(SafeSvg), findsNothing);
      expect(find.text("Can't preview this SVG (too large)"), findsOneWidget);
    });
  });

  group('Markdown .svg images', () {
    Future<void> pumpImage(WidgetTester tester, String svg, String name) async {
      SafeNetworkImage.defaultLoader = (_) async =>
          Uint8List.fromList(utf8.encode(svg));
      addTearDown(() => SafeNetworkImage.defaultLoader = loadWebImage);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ThemedGptMarkdown(
              content: '![Panda](https://example.com/art/$name.svg)',
              isDark: false,
              style: const TextStyle(),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    testWidgets('render through the safe SVG renderer', (tester) async {
      await pumpImage(tester, panda, 'panda');
      expect(find.byType(SafeSvg), findsOneWidget);
      expect(find.byKey(const ValueKey('web_image_fallback')), findsNothing);
    });

    testWidgets('are sanitized first', (tester) async {
      await pumpImage(
        tester,
        '<svg xmlns="http://www.w3.org/2000/svg" onload="alert(1)">'
            '<script>alert(2)</script><rect width="4" height="4"/></svg>',
        'scripted',
      );
      final svg = tester.widget<SafeSvg>(find.byType(SafeSvg)).svg;
      expect(svg, isNot(contains('alert')));
      expect(svg, contains('<rect'));
    });

    testWidgets('an oversize one shows the fallback', (tester) async {
      await pumpImage(
        tester,
        '<svg xmlns="http://www.w3.org/2000/svg"><desc>'
            '${'x' * svgMaxBytes}</desc></svg>',
        'huge',
      );
      expect(find.byType(SafeSvg), findsNothing);
      expect(find.byKey(const ValueKey('web_image_fallback')), findsOneWidget);
    });

    test('.svg links are recognised', () {
      expect(isSvgUrl('https://x.org/a/b.SVG?w=2'), isTrue);
      expect(isSvgUrl('https://x.org/a/b.png'), isFalse);
      expect(
        looksLikeSvgBytes(
          Uint8List.fromList(
            utf8.encode('\uFEFF<?xml version="1.0"?>\n<svg/>'),
          ),
        ),
        isTrue,
      );
    });
  });
}
