import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:localmind/features/chat/data/tools/web/web_sources.dart';
import 'package:localmind/features/chat/views/components/chat_bubble/markdown/animated_svg_view.dart';
import 'package:localmind/features/chat/views/components/chat_bubble/markdown/svg_preview.dart';
import 'package:url_launcher/url_launcher.dart';

/// Loads a picture's bytes.
typedef WebImageLoader = Future<Uint8List> Function(String url);

/// Pictures larger than this are not shown.
const webImageMaxBytes = 8 * 1024 * 1024;

final _dio = Dio(
  BaseOptions(
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 15),
    responseType: ResponseType.bytes,
    headers: {
      'User-Agent': 'Mozilla/5.0 (Mobile; LocalMind) AppleWebKit/537.36',
      'Accept': 'image/*,image/svg+xml',
    },
  ),
);

/// Downloads [url] with a time limit and a size cap, and only if the server
/// says it is a picture.
Future<Uint8List> loadWebImage(String url) async {
  final cancel = CancelToken();
  final response = await _dio.get<List<int>>(
    url,
    cancelToken: cancel,
    onReceiveProgress: (received, total) {
      if (received > webImageMaxBytes || total > webImageMaxBytes) {
        cancel.cancel('too large');
      }
    },
  );
  final type = response.headers.value('content-type') ?? '';
  if (type.isNotEmpty &&
      !type.startsWith('image/') &&
      !(isSvgUrl(url) && _svgAsText.hasMatch(type))) {
    throw StateError('not a picture: $type');
  }
  return Uint8List.fromList(response.data ?? const []);
}

/// Some servers send .svg files as XML or plain text.
final _svgAsText = RegExp(
  r'^(text/(xml|plain)|application/(xml|octet-stream))',
);

/// Whether [url]'s path ends in `.svg`.
bool isSvgUrl(String url) =>
    Uri.tryParse(url.trim())?.path.toLowerCase().endsWith('.svg') ?? false;

/// Sanitized SVGs for downloaded bytes, so rebuilds don't parse again.
final _svgs = Expando<SanitizedSvg>();

SanitizedSvg? _svgFor(Uint8List bytes) {
  if (!looksLikeSvgBytes(bytes)) return null;
  return _svgs[bytes] ??= sanitizeSvg(utf8.decode(bytes, allowMalformed: true));
}

bool isWebImageUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  return uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty;
}

Future<void> _openExternal(String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null || !isWebImageUrl(url)) return;
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}

/// Recently requested pictures, so scrolling back doesn't download again.
final _cache = <String, Future<Uint8List>>{};

/// Pictures already downloaded, shown at once when a reply is rebuilt
/// (gpt_markdown recreates its inline widgets) instead of flashing a
/// spinner.
final _loaded = <String, Uint8List>{};

void _remember(String url, Uint8List bytes) {
  _loaded.remove(url);
  _loaded[url] = bytes;
  if (_loaded.length > 60) _loaded.remove(_loaded.keys.first);
}

Future<Uint8List> _cachedLoad(String url, WebImageLoader loader) {
  final existing = _cache.remove(url);
  final future = existing ?? loader(url);
  _cache[url] = future;
  if (_cache.length > 60) _cache.remove(_cache.keys.first);
  // A failed load isn't kept, so the next attempt tries again.
  future.then<void>(
    (_) {},
    onError: (_) {
      _cache.remove(url);
    },
  );
  return future;
}

/// A picture from the web: http(s) only, loaded with a size and time limit,
/// trying [fallbackUrl] when [url] fails, and a quiet placeholder when both
/// do.
class SafeNetworkImage extends StatefulWidget {
  const SafeNetworkImage({
    super.key,
    required this.url,
    this.fallbackUrl,
    this.alt,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.loader,
  });

  final String url;
  final String? fallbackUrl;
  final String? alt;
  final double? width;
  final double? height;
  final BoxFit fit;

  /// Overrides the download, for tests.
  final WebImageLoader? loader;

  /// The default download for every [SafeNetworkImage]; tests replace it.
  static WebImageLoader defaultLoader = loadWebImage;

  @override
  State<SafeNetworkImage> createState() => _SafeNetworkImageState();
}

class _SafeNetworkImageState extends State<SafeNetworkImage> {
  late Future<Uint8List> _bytes;
  Uint8List? _ready;

  @override
  void initState() {
    super.initState();
    _start();
  }

  void _start() {
    _ready = _loaded[widget.url] ?? _loaded[widget.fallbackUrl];
    _bytes = _ready != null ? Future.value(_ready) : _load();
  }

  @override
  void didUpdateWidget(SafeNetworkImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.fallbackUrl != widget.fallbackUrl) {
      _start();
    }
  }

  Future<Uint8List> _load() async {
    final loader = widget.loader ?? SafeNetworkImage.defaultLoader;
    final urls = [widget.url, ?widget.fallbackUrl].where(isWebImageUrl).toSet();
    Object error = ArgumentError('not an http(s) link');
    for (final url in urls) {
      try {
        final bytes = await _cachedLoad(url, loader);
        if (bytes.isNotEmpty) {
          _remember(url, bytes);
          return bytes;
        }
      } catch (e) {
        error = e;
      }
    }
    throw error;
  }

  @override
  Widget build(BuildContext context) {
    // Placeholders need a size even when the picture sizes itself.
    Widget placeholder(Widget child) => SizedBox(
      width: widget.width ?? 160,
      height: widget.height ?? 120,
      child: child,
    );
    return FutureBuilder<Uint8List>(
      future: _bytes,
      initialData: _ready,
      builder: (context, snapshot) {
        if (snapshot.hasError) return placeholder(_Fallback(alt: widget.alt));
        final bytes = snapshot.data;
        if (bytes == null) {
          return placeholder(
            const _Loading(key: ValueKey('web_image_loading')),
          );
        }
        final svg = _svgFor(bytes);
        if (svg != null) {
          if (!svg.ok) return placeholder(_Fallback(alt: widget.alt));
          if (svg.animated) {
            return AnimatedSvgView(
              key: const ValueKey('web_image_loaded'),
              svg: svg,
              width: widget.width,
              height: widget.height,
              maxHeight: widget.height ?? 320,
            );
          }
          return SafeSvg(
            key: const ValueKey('web_image_loaded'),
            svg: svg.svg!,
            width: widget.width,
            height: widget.height,
            fit: widget.fit == BoxFit.cover ? BoxFit.contain : widget.fit,
            semanticsLabel: widget.alt,
            onError: (_) => placeholder(_Fallback(alt: widget.alt)),
          );
        }
        final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2;
        return Image.memory(
          bytes,
          key: const ValueKey('web_image_loaded'),
          fit: widget.fit,
          width: widget.width,
          height: widget.height,
          // Decode no larger than shown (or a phone-screen width).
          cacheWidth: ((widget.width ?? 400) * dpr).round(),
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => placeholder(_Fallback(alt: widget.alt)),
        );
      },
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading({super.key});

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    child: const Center(
      child: SizedBox(
        width: 18,
        height: 18,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
    ),
  );
}

class _Fallback extends StatelessWidget {
  const _Fallback({this.alt});

  final String? alt;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return ColoredBox(
      key: const ValueKey('web_image_fallback'),
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              HugeIcon(
                icon: HugeIcons.strokeRoundedImageNotFound01,
                color: muted,
                size: 20,
              ),
              if (alt != null && alt!.trim().isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  alt!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11, color: muted),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The pictures a reply's web tools found, keyed by picture and preview
/// link (see [webImagesFromEvents]).
class WebImageScope extends InheritedWidget {
  const WebImageScope({super.key, required this.images, required super.child});

  final Map<String, WebSource> images;

  static Map<String, WebSource> of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WebImageScope>()?.images ??
      const {};

  @override
  bool updateShouldNotify(WebImageScope oldWidget) =>
      !identical(oldWidget.images, images);
}

/// Full screen, zoomable.
Future<void> showWebImageViewer(
  BuildContext context, {
  required String url,
  String? fallbackUrl,
  String? alt,
  String? pageUrl,
}) => showDialog<void>(
  context: context,
  barrierColor: Colors.black87,
  builder: (context) => Dialog.fullscreen(
    backgroundColor: Colors.black,
    child: Stack(
      children: [
        Positioned.fill(
          child: InteractiveViewer(
            maxScale: 5,
            child: Center(
              child: SafeNetworkImage(
                url: url,
                fallbackUrl: fallbackUrl,
                alt: alt,
                fit: BoxFit.contain,
              ),
            ),
          ),
        ),
        Positioned(
          top: 8,
          right: 8,
          child: SafeArea(
            child: Row(
              children: [
                if (pageUrl != null)
                  IconButton(
                    tooltip: 'Open page',
                    color: Colors.white,
                    onPressed: () => _openExternal(pageUrl),
                    icon: const HugeIcon(
                      icon: HugeIcons.strokeRoundedLinkSquare01,
                      color: Colors.white,
                    ),
                  ),
                IconButton(
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const HugeIcon(
                    icon: HugeIcons.strokeRoundedCancel01,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  ),
);

/// `![alt](url)` in a reply: a capped-size picture; tap for full screen,
/// long-press to open the page it came from. A picture the web tools found
/// shows its small preview inline and the full picture full screen.
class MarkdownWebImage extends StatelessWidget {
  const MarkdownWebImage({
    super.key,
    required this.url,
    this.width,
    this.height,
    this.maxHeight = 220,
  });

  final String url;
  final double? width;
  final double? height;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    final source = WebImageScope.of(context)[url];
    final full = source?.imageUrl ?? url;
    final preview = source?.thumbnailUrl ?? url;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
      child: GestureDetector(
        key: ValueKey('markdown_image_$url'),
        onTap: () => showWebImageViewer(
          context,
          url: full,
          fallbackUrl: preview,
          alt: source?.title,
          pageUrl: source?.url,
        ),
        onLongPress: () => _openExternal(source?.url ?? full),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: height ?? maxHeight,
            maxWidth: width ?? double.infinity,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SafeNetworkImage(
              url: preview,
              fallbackUrl: full == preview ? null : full,
              alt: source?.title,
              width: width,
              height: height,
              fit: BoxFit.contain,
            ),
          ),
        ),
      ),
    );
  }
}

/// Picture results as a grid of previews: tap for full screen, long-press
/// to open the page.
class WebImageGrid extends StatelessWidget {
  const WebImageGrid({super.key, required this.images, this.tileSize = 96});

  final List<WebSource> images;
  final double tileSize;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      key: const ValueKey('web_image_grid'),
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final image in images)
          GestureDetector(
            key: ValueKey('web_image_tile_${image.number}'),
            onTap: () => showWebImageViewer(
              context,
              url: image.imageUrl!,
              fallbackUrl: image.thumbnailUrl,
              alt: image.title,
              pageUrl: image.url,
            ),
            onLongPress: () => _openExternal(image.url),
            child: Tooltip(
              message: '[${image.number}] ${image.title}',
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SafeNetworkImage(
                  url: image.thumbnailUrl ?? image.imageUrl!,
                  fallbackUrl: image.imageUrl,
                  alt: image.title,
                  width: tileSize,
                  height: tileSize,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
