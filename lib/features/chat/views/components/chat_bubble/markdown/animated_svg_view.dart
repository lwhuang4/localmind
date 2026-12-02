import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:localmind/features/chat/views/components/chat_bubble/markdown/svg_preview.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:xml/xml.dart';

/// Blocks every load except inline styles and `data:` pictures/fonts; with
/// JavaScript off the page can only draw and animate.
const svgContentSecurityPolicy =
    "default-src 'none'; style-src 'unsafe-inline'; img-src data:; "
    "font-src data:; base-uri 'none'; form-action 'none'";

/// The page the web view shows: the sanitized SVG filling the view, no
/// scrolling, no network.
String animatedSvgHtml(String svg, {bool zoomable = false}) {
  final viewport = zoomable
      ? 'width=device-width, initial-scale=1, maximum-scale=8, user-scalable=yes'
      : 'width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no';
  return '<!DOCTYPE html><html><head><meta charset="utf-8">'
      '<meta http-equiv="Content-Security-Policy" '
      'content="$svgContentSecurityPolicy">'
      '<meta name="viewport" content="$viewport">'
      '<style>html,body{margin:0;padding:0;width:100%;height:100%;'
      'overflow:hidden;background:#fff}'
      'body>svg{display:block;width:100%;height:100%}</style>'
      '</head><body>$svg</body></html>';
}

/// Width ÷ height from the SVG's viewBox, else its width/height, else 1.
double svgAspectRatio(String svg) {
  try {
    final root = XmlDocument.parse(svg).rootElement;
    final box = (root.getAttribute('viewBox') ?? '')
        .trim()
        .split(RegExp(r'[\s,]+'))
        .map(double.tryParse)
        .toList();
    if (box.length == 4 && box.every((v) => v != null)) {
      final w = box[2]!, h = box[3]!;
      if (w > 0 && h > 0) return w / h;
    }
    double? size(String name) => double.tryParse(
      (root.getAttribute(name) ?? '').replaceAll(RegExp(r'[a-z%]+$'), ''),
    );
    final w = size('width'), h = size('height');
    if (w != null && h != null && w > 0 && h > 0) return w / h;
  } catch (_) {}
  return 1;
}

/// Builds the platform web view for [html]; tests replace it.
typedef SvgWebViewBuilder =
    Widget Function(
      BuildContext context,
      String html, {
      required bool zoomable,
      VoidCallback? onReady,
    });

/// How long the chat must stay still before animations resume.
const svgResumeAfterScroll = Duration(milliseconds: 250);

/// How long the still frame takes to fade out when the animation shows again.
const svgCoverFade = Duration(milliseconds: 120);

/// At most this many animated SVGs play at once; the rest show a still frame
/// with a play button.
const maxPlayingSvgs = 2;

/// The animated SVGs playing now, oldest first.
final _playing = <_AnimatedSvgViewState>{};

/// An SVG that animates (SMIL or CSS): plays in a locked-down web view while
/// it is on screen, otherwise shows its still frame. With the system's
/// "remove animations" setting, or when [maxPlayingSvgs] already play, the
/// still frame has a play button.
class AnimatedSvgView extends StatefulWidget {
  const AnimatedSvgView({
    super.key,
    required this.svg,
    this.maxHeight = 280,
    this.width,
    this.height,
    this.interactive = false,
  });

  /// Must have [SanitizedSvg.animatedSvg].
  final SanitizedSvg svg;
  final double maxHeight;
  final double? width;
  final double? height;

  /// Full screen: the web view takes touches (pinch to zoom). Otherwise it
  /// ignores them, so the chat scrolls and taps reach the preview.
  final bool interactive;

  static SvgWebViewBuilder webViewBuilder = _platformWebView;

  /// Stops every animated SVG, for tests.
  @visibleForTesting
  static void resetPlaying() => _playing.clear();

  @visibleForTesting
  static int get playingCount => _playing.length;

  @override
  State<AnimatedSvgView> createState() => _AnimatedSvgViewState();
}

class _AnimatedSvgViewState extends State<AnimatedSvgView> {
  bool _visible = true;

  /// The chat is scrolling: show the still frame. A live web view makes
  /// Flutter re-raster the whole screen on each of its frames (even when it
  /// isn't painted) and move the platform view on every scroll frame, which
  /// drops frames.
  bool _scrolling = false;

  /// The web view has drawn its page; until then the still frame covers it.
  bool _ready = false;

  Timer? _resume;
  ValueListenable<bool>? _scrollingNotifier;
  bool _userStarted = false;
  bool _evicted = false;
  ScrollPosition? _position;

  bool get _reduceMotion =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.maybeOf(context)?.position;
    if (position != _position) {
      _position?.removeListener(_checkVisible);
      _scrollingNotifier?.removeListener(_onScrolling);
      _position = position?..addListener(_checkVisible);
      _scrollingNotifier = position?.isScrollingNotifier
        ?..addListener(_onScrolling);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkVisible());
  }

  @override
  void dispose() {
    _position?.removeListener(_checkVisible);
    _scrollingNotifier?.removeListener(_onScrolling);
    _resume?.cancel();
    _playing.remove(this);
    super.dispose();
  }

  void _onScrolling() {
    if (!mounted || widget.interactive) return;
    if (_scrollingNotifier?.value ?? false) {
      _resume?.cancel();
      if (!_scrolling) setState(() => _scrolling = true);
    } else {
      _resume?.cancel();
      _resume = Timer(svgResumeAfterScroll, () {
        if (mounted && _scrolling) setState(() => _scrolling = false);
      });
    }
  }

  void _onReady() {
    if (mounted && !_ready) setState(() => _ready = true);
  }

  /// On screen when any part of it is inside the scroll view's viewport.
  void _checkVisible() {
    if (!mounted) return;
    final box = context.findRenderObject();
    final viewport = _position == null
        ? null
        : RenderAbstractViewport.maybeOf(box);
    var visible = true;
    if (box is RenderBox && box.hasSize && viewport is RenderBox) {
      final viewportBox = viewport as RenderBox;
      final top = box.localToGlobal(Offset.zero, ancestor: viewportBox).dy;
      visible =
          top + box.size.height > -50 && top < viewportBox.size.height + 50;
    }
    if (visible != _visible) setState(() => _visible = visible);
  }

  /// Whether this view may run its web view now.
  bool _claim() {
    if (_playing.contains(this)) return true;
    final waitsForTap = _reduceMotion || _evicted;
    if (waitsForTap && !_userStarted) return false;
    if (_playing.length >= maxPlayingSvgs) {
      if (!_userStarted) return false;
      _playing.first._evict();
    }
    _playing.add(this);
    return true;
  }

  /// Another preview the user started took this one's slot. Called during
  /// that preview's build, so the rebuild waits for the frame to end.
  void _evict() {
    _playing.remove(this);
    _evicted = true;
    _userStarted = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  void _play() => setState(() {
    _userStarted = true;
    _evicted = false;
  });

  @override
  Widget build(BuildContext context) {
    final aspect = svgAspectRatio(widget.svg.svg!);
    final ticking = TickerMode.valuesOf(context).enabled;
    final canPlay = _visible && ticking;
    // Not while scrolling: even a hidden live web view costs a re-raster
    // per animation frame.
    final playing = canPlay && !_scrolling && _claim();
    if (!playing) {
      _playing.remove(this);
      _ready = false;
    }
    final covered = !playing || !_ready;
    // Waiting for a tap: reduce motion, or the others use the play slots.
    final showPlay =
        !playing && !_scrolling && (_reduceMotion || _evicted || canPlay);

    return LayoutBuilder(
      builder: (context, constraints) {
        var width =
            widget.width ??
            (constraints.maxWidth.isFinite ? constraints.maxWidth : 320.0);
        var height = widget.height ?? width / aspect;
        final maxHeight = constraints.maxHeight.isFinite
            ? constraints.maxHeight.clamp(0.0, widget.maxHeight)
            : widget.maxHeight;
        if (widget.height == null && height > maxHeight) {
          height = maxHeight;
          if (widget.width == null) width = height * aspect;
        }
        return SizedBox(
          key: const ValueKey('animated_svg'),
          width: width,
          height: height,
          // One stable tree: the still frame's widget must survive the
          // switch between playing and paused, or flutter_svg reloads its
          // picture and a blank frame flickers through.
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (playing)
                IgnorePointer(
                  key: const ValueKey('animated_svg_web'),
                  ignoring: !widget.interactive,
                  child: AnimatedSvgView.webViewBuilder(
                    context,
                    animatedSvgHtml(
                      widget.svg.animatedSvg!,
                      zoomable: widget.interactive,
                    ),
                    zoomable: widget.interactive,
                    onReady: _onReady,
                  ),
                ),
              // Over the web view until its page has painted, then fades
              // out so the hand-over doesn't jump.
              IgnorePointer(
                key: const ValueKey('animated_svg_still_layer'),
                ignoring: playing,
                child: AnimatedOpacity(
                  key: const ValueKey('animated_svg_cover'),
                  opacity: covered ? 1 : 0,
                  duration: covered ? Duration.zero : svgCoverFade,
                  child: _StillFrame(
                    svg: widget.svg,
                    showPlay: showPlay,
                    onPlay: _play,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _StillFrame extends StatelessWidget {
  const _StillFrame({
    required this.svg,
    required this.showPlay,
    required this.onPlay,
  });

  final SanitizedSvg svg;
  final bool showPlay;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) => Stack(
    key: const ValueKey('animated_svg_still'),
    fit: StackFit.expand,
    children: [
      SafeSvg(
        svg: svg.svg!,
        semanticsLabel: svg.title,
        onError: (context) =>
            const SvgPreviewUnavailable(color: Color(0xFF52525B)),
      ),
      if (showPlay)
        Center(
          child: Material(
            color: Colors.black54,
            shape: const CircleBorder(),
            child: InkWell(
              key: const ValueKey('animated_svg_play'),
              customBorder: const CircleBorder(),
              onTap: onPlay,
              child: const Padding(
                padding: EdgeInsets.all(12),
                child: HugeIcon(
                  icon: HugeIcons.strokeRoundedPlay,
                  color: Colors.white,
                  size: 26,
                ),
              ),
            ),
          ),
        ),
    ],
  );
}

Widget _platformWebView(
  BuildContext context,
  String html, {
  required bool zoomable,
  VoidCallback? onReady,
}) => _SvgWebView(html: html, zoomable: zoomable, onReady: onReady);

/// System web view with JavaScript, file and content access, geolocation and
/// every navigation off; the page's CSP blocks all network loads.
class _SvgWebView extends StatefulWidget {
  const _SvgWebView({required this.html, required this.zoomable, this.onReady});

  final String html;
  final bool zoomable;
  final VoidCallback? onReady;

  @override
  State<_SvgWebView> createState() => _SvgWebViewState();
}

class _SvgWebViewState extends State<_SvgWebView> {
  late final WebViewController _controller;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.disabled)
      ..setBackgroundColor(Colors.white)
      ..enableZoom(widget.zoomable)
      ..setNavigationDelegate(
        NavigationDelegate(
          // Give the page a moment to paint before the still frame lifts.
          onPageFinished: (_) =>
              Future<void>.delayed(const Duration(milliseconds: 200), () {
                if (mounted) widget.onReady?.call();
              }),
          onNavigationRequest: (request) =>
              request.url.startsWith('about:') ||
                  request.url.startsWith('data:')
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
        ),
      );
    final platform = _controller.platform;
    if (platform is AndroidWebViewController) {
      platform
        ..setAllowFileAccess(false)
        ..setAllowContentAccess(false)
        ..setGeolocationEnabled(false)
        ..setMediaPlaybackRequiresUserGesture(true)
        ..setVerticalScrollBarEnabled(false)
        ..setHorizontalScrollBarEnabled(false)
        ..setOverScrollMode(WebViewOverScrollMode.never);
    }
    _controller.loadHtmlString(widget.html);
  }

  @override
  Widget build(BuildContext context) => WebViewWidget(
    key: const ValueKey('svg_web_view'),
    controller: _controller,
  );
}
