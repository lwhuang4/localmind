import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/core/providers/storage_providers.dart';
import 'package:localmind/features/chat/views/components/chat_bubble/markdown/animated_svg_view.dart';
import 'package:localmind/features/chat/views/components/chat_bubble/markdown/markdown_code_block.dart';
import 'package:localmind/features/chat/views/components/chat_bubble/markdown/svg_preview.dart';
import 'package:localmind/features/chat/views/components/chat_bubble/markdown/themed_gpt_markdown.dart';
import 'package:localmind/features/chat/views/components/chat_bubble/markdown/web_image.dart';
import 'package:localmind/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

final mommy = File(
  'test/features/chat/fixtures/super-mommy-animated.svg',
).readAsStringSync();

String block(String svg) => '```svg\n$svg\n```';

const fakeWebView = ValueKey('fake_web_view');

void main() {
  final pages = <String>[];
  VoidCallback? ready;

  setUp(() {
    pages.clear();
    AnimatedSvgView.resetPlaying();
    AnimatedSvgView.webViewBuilder =
        (context, html, {required zoomable, onReady}) {
          pages.add(html);
          ready = onReady;
          return ColoredBox(key: fakeWebView, color: const Color(0xFF00FF00));
        };
  });
  tearDown(AnimatedSvgView.resetPlaying);

  group('animated SVG sanitizing', () {
    test('keeps SMIL and CSS animation only in the animated copy', () {
      final result = sanitizeSvg(mommy);
      expect(result.ok, isTrue);
      expect(result.animated, isTrue);
      final moving = result.animatedSvg!;
      expect(moving, contains('<animateTransform'));
      expect(moving, contains('<animate attributeName="opacity"'));
      expect(moving, contains('@keyframes bob'));
      expect(result.svg, isNot(contains('<animate')));
      expect(hasSvgAnimation(result.svg!), isTrue, reason: 'CSS stays');
    });

    test('static pictures have no animated copy', () {
      final panda = File(
        'test/features/chat/fixtures/panda-bike.svg',
      ).readAsStringSync();
      expect(sanitizeSvg(panda).animated, isFalse);
    });

    test('drops animations that change links or handlers', () {
      const svg = '''
<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 10 10">
  <a href="#x"><set attributeName="href" to="javascript:alert(1)"/><rect width="4" height="4"/></a>
  <use xlink:href="#r"><animate attributeName="xlink:href" values="https://evil.example/a.svg#x" dur="1s"/></use>
  <rect id="r" width="2" height="2"><animate attributeName="onclick" to="alert(2)" dur="1s"/></rect>
  <rect width="3" height="3"><animate attributeName="fill" values="url(https://evil.example/p);red" dur="1s"/>
  <animate attributeName="opacity" values="1;0;1" dur="1s" repeatCount="indefinite"/></rect>
  <style>@import url(https://evil.example/x.css); @keyframes k { to { opacity: 0 } }</style>
</svg>''';
      final moving = sanitizeSvg(svg).animatedSvg!;
      for (final banned in [
        'javascript:',
        'evil.example',
        'alert',
        '@import',
      ]) {
        expect(moving, isNot(contains(banned)), reason: banned);
      }
      expect(moving, contains('attributeName="opacity"'));
      expect('<set'.allMatches(moving), isEmpty);
    });

    test('the page blocks every load and runs no script', () {
      final html = animatedSvgHtml(sanitizeSvg(mommy).animatedSvg!);
      expect(html, contains("default-src 'none'"));
      expect(html, contains('user-scalable=no'));
      expect(html, isNot(contains('<script')));
      expect(
        animatedSvgHtml('<svg/>', zoomable: true),
        contains('maximum-scale=8'),
      );
    });

    test('aspect ratio comes from the viewBox, then width/height', () {
      expect(svgAspectRatio(mommy), closeTo(400 / 300, 1e-9));
      expect(svgAspectRatio('<svg width="200px" height="100px"/>'), 2);
      expect(svgAspectRatio('<svg/>'), 1);
    });
  });

  group('animated SVG in chat', () {
    Future<void> pump(
      WidgetTester tester,
      Widget body, {
      bool reduceMotion = false,
    }) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(disableAnimations: reduceMotion),
              child: child!,
            ),
            home: Scaffold(body: body),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    Widget chat(String content, {double before = 0}) => SingleChildScrollView(
      child: Column(
        children: [
          SizedBox(height: before),
          MarkdownBodyContent(content: content, isDark: false),
        ],
      ),
    );

    testWidgets('plays in the web view; the chat keeps the touches', (
      tester,
    ) async {
      await pump(tester, chat('Here it is:\n\n${block(mommy)}'));

      expect(find.byKey(fakeWebView), findsOneWidget);
      final ignore = tester.widget<IgnorePointer>(
        find
            .ancestor(
              of: find.byKey(fakeWebView),
              matching: find.byType(IgnorePointer),
            )
            .first,
      );
      expect(ignore.ignoring, isTrue);
      expect(pages.last, contains('<animateTransform'));
      final size = tester.getSize(find.byKey(const ValueKey('animated_svg')));
      expect(size.width / size.height, closeTo(400 / 300, 0.01));

      // Show code and Copy still work.
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      await tester.tap(find.text('Show code'));
      await tester.pump();
      expect(find.byType(HighlightedCode), findsOneWidget);
      await tester.tap(find.text('Copy'));
      await tester.pump();
      expect(copied?.trimRight(), mommy.trimRight());
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('reduce motion shows a still frame with a play button', (
      tester,
    ) async {
      await pump(tester, chat(block(mommy)), reduceMotion: true);
      expect(find.byKey(fakeWebView), findsNothing);
      expect(find.byKey(const ValueKey('animated_svg_still')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('animated_svg_play')));
      await tester.pump();
      expect(find.byKey(fakeWebView), findsOneWidget);
    });

    testWidgets('only two play at once; play swaps out the oldest', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pump(
        tester,
        chat([block(mommy), block(mommy), block(mommy)].join('\n\n')),
      );
      expect(find.byKey(fakeWebView), findsNWidgets(maxPlayingSvgs));
      expect(find.byKey(const ValueKey('animated_svg_play')), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const ValueKey('animated_svg_play')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('animated_svg_play')));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(fakeWebView), findsNWidgets(maxPlayingSvgs));
      expect(AnimatedSvgView.playingCount, maxPlayingSvgs);
      expect(find.byKey(const ValueKey('animated_svg_play')), findsOneWidget);
    });

    testWidgets('shows the still frame while the chat scrolls', (tester) async {
      await pump(tester, chat('${block(mommy)}\n\n${'More text.\n\n' * 40}'));
      expect(find.byKey(fakeWebView), findsOneWidget);

      // Until the page has drawn, the still frame covers the web view.
      final cover = find.descendant(
        of: find.byKey(const ValueKey('animated_svg')),
        matching: find.byKey(const ValueKey('animated_svg_still')),
      );
      expect(cover, findsOneWidget);
      ready!();
      await tester.pump();
      expect(cover, findsNothing);

      final gesture = await tester.startGesture(const Offset(400, 300));
      await gesture.moveBy(const Offset(0, -40));
      await tester.pump();
      await gesture.moveBy(const Offset(0, -40));
      await tester.pump();
      expect(find.byKey(fakeWebView), findsNothing, reason: 'paused');
      expect(find.byKey(const ValueKey('animated_svg_play')), findsNothing);
      expect(AnimatedSvgView.playingCount, 0);

      await gesture.up();
      await tester.pumpAndSettle();
      await tester.pump(svgResumeAfterScroll);
      await tester.pump();
      expect(find.byKey(fakeWebView), findsOneWidget, reason: 'resumed');
    });

    testWidgets('stops while scrolled off screen', (tester) async {
      await pump(tester, chat(block(mommy), before: 3000));
      expect(find.byKey(fakeWebView), findsNothing);
      expect(find.byKey(const ValueKey('animated_svg_still')), findsOneWidget);

      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, -3000),
      );
      await tester.pumpAndSettle();
      await tester.pump(svgResumeAfterScroll);
      await tester.pump();
      expect(find.byKey(fakeWebView), findsOneWidget);

      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, 3000),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byKey(fakeWebView), findsNothing);
      expect(AnimatedSvgView.playingCount, 0);
    });

    testWidgets('full screen plays and takes pinch zoom', (tester) async {
      await pump(tester, chat(block(mommy)));
      await tester.tap(find.byKey(const ValueKey('svg_preview')));
      await tester.pumpAndSettle();

      expect(find.byType(SvgViewer), findsOneWidget);
      final viewerWeb = find.descendant(
        of: find.byType(SvgViewer),
        matching: find.byKey(fakeWebView),
      );
      expect(viewerWeb, findsOneWidget);
      final ignore = tester.widget<IgnorePointer>(
        find
            .ancestor(of: viewerWeb, matching: find.byType(IgnorePointer))
            .first,
      );
      expect(ignore.ignoring, isFalse);
      expect(pages.last, contains('user-scalable=yes'));
      expect(find.byType(InteractiveViewer), findsNothing);
    });

    testWidgets('animated .svg images play too', (tester) async {
      SafeNetworkImage.defaultLoader = (_) async =>
          Uint8List.fromList(utf8.encode(mommy));
      addTearDown(() => SafeNetworkImage.defaultLoader = loadWebImage);
      await pump(
        tester,
        const ThemedGptMarkdown(
          content: '![Super Mommy](https://example.com/super-mommy.svg)',
          isDark: false,
          style: TextStyle(),
        ),
      );
      await tester.pump();
      expect(find.byType(AnimatedSvgView), findsOneWidget);
      expect(find.byKey(fakeWebView), findsOneWidget);
    });
  });
}
