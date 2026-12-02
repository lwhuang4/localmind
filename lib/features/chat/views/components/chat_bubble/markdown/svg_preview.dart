import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:localmind/core/services/share_service.dart';
import 'package:localmind/core/utils/safe_file_picker.dart';
import 'package:localmind/features/chat/views/components/chat_bubble/markdown/animated_svg_view.dart';
import 'package:path_provider/path_provider.dart';
import 'package:xml/xml.dart';

/// SVGs larger than this are not previewed.
const svgMaxBytes = 512 * 1024;

/// SVGs with more elements than this are not previewed.
const svgMaxElements = 5000;

/// The result of [sanitizeSvg]: [svg] when it can be shown, [error] when not.
class SanitizedSvg {
  const SanitizedSvg._({
    this.svg,
    this.error,
    this.removed = 0,
    this.title,
    this.animatedSvg,
  });

  final String? svg;
  final String? error;

  /// How many unsafe elements and attributes were dropped.
  final int removed;

  /// The SVG's `<title>`, for file names.
  final String? title;

  /// The same picture with its SMIL/CSS animations kept, for the sandboxed
  /// web view; null when it doesn't animate. [svg] is its still frame.
  final String? animatedSvg;

  bool get ok => svg != null;
  bool get animated => animatedSvg != null;

  SanitizedSvg _withAnimated(String? animated) => SanitizedSvg._(
    svg: svg,
    error: error,
    removed: removed,
    title: title,
    animatedSvg: animated,
  );
}

/// SMIL animation elements; kept only in [SanitizedSvg.animatedSvg].
const _animationElements = {
  'set',
  'animate',
  'animatemotion',
  'animatetransform',
  'animatecolor',
};

final _cssAnimation = RegExp(
  r'@keyframes|animation(-name)?\s*:',
  caseSensitive: false,
);
final _smilAnimation = RegExp(
  r'<(set|animate|animateMotion|animateTransform|animateColor)[\s/>]',
  caseSensitive: false,
);

/// Whether [svg] has SMIL or CSS animation.
bool hasSvgAnimation(String svg) =>
    _smilAnimation.hasMatch(svg) || _cssAnimation.hasMatch(svg);

const _blockedElements = {
  'script',
  'foreignobject',
  'iframe',
  'object',
  'embed',
  'audio',
  'video',
  'canvas',
  'handler',
  'listener',
  'set',
  'animate',
  'animatemotion',
  'animatetransform',
  'animatecolor',
};

final _safeDataImage = RegExp(
  r'^data:image/(png|jpe?g|gif|webp|bmp);base64,',
  caseSensitive: false,
);
final _externalUrl = RegExp(r'''url\(\s*['"]?\s*(?!#)''', caseSensitive: false);
final _scriptish = RegExp(r'(java|vb)script:|@import', caseSensitive: false);

/// Parses [source] as SVG and drops everything that could run code or reach
/// outside the picture: scripts, `on*` handlers, `<foreignObject>`,
/// animations, links other than `#local` ones, `<image>`s that aren't inline
/// pictures, and `url(...)`/`@import` pointing elsewhere. Refuses input over
/// [svgMaxBytes] or [svgMaxElements], malformed XML, and non-SVG roots.
SanitizedSvg sanitizeSvg(String source) {
  final still = _sanitize(source, keepAnimation: false);
  if (!still.ok || !hasSvgAnimation(source)) return still;
  final moving = _sanitize(source, keepAnimation: true);
  return still._withAnimated(
    moving.ok && hasSvgAnimation(moving.svg!) ? moving.svg : null,
  );
}

SanitizedSvg _sanitize(String source, {required bool keepAnimation}) {
  if (utf8.encode(source).length > svgMaxBytes) {
    return const SanitizedSvg._(error: 'too large');
  }
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(source.trim().replaceFirst('\uFEFF', ''));
  } catch (_) {
    return const SanitizedSvg._(error: 'malformed');
  }
  final root = doc.rootElement;
  if (root.name.local.toLowerCase() != 'svg') {
    return const SanitizedSvg._(error: 'not an svg');
  }
  final elements = doc.descendants.whereType<XmlElement>().toList();
  if (elements.length > svgMaxElements) {
    return const SanitizedSvg._(error: 'too many elements');
  }

  var removed = 0;
  for (final node in doc.children.toList()) {
    if (node is XmlDoctype || node is XmlProcessing) {
      doc.children.remove(node);
    }
  }
  for (final element in elements) {
    final parent = element.parent;
    if (parent == null) continue; // inside an element already removed
    final name = element.name.local.toLowerCase();
    final animation = _animationElements.contains(name);
    if (animation &&
        !keepAnimation &&
        parent is XmlElement &&
        !_animatesUnsafeAttribute(element)) {
      _freezeFirstFrame(element, parent);
    }
    if ((_blockedElements.contains(name) && !(keepAnimation && animation)) ||
        (animation && _animatesUnsafeAttribute(element)) ||
        (name == 'image' && !_safeDataImage.hasMatch(_href(element) ?? '')) ||
        (name == 'style' && _hasExternalRef(element.innerText))) {
      parent.children.remove(element);
      removed++;
      continue;
    }
    for (final attribute in element.attributes.toList()) {
      final local = attribute.name.local.toLowerCase();
      final value = attribute.value.trim();
      final drop =
          local.startsWith('on') ||
          (attribute.name.prefix == 'xml' && local == 'base') ||
          _scriptish.hasMatch(value) ||
          _externalUrl.hasMatch(value) ||
          (local == 'href' &&
              !value.startsWith('#') &&
              !(name == 'image' && _safeDataImage.hasMatch(value)));
      if (drop) {
        element.attributes.remove(attribute);
        removed++;
      }
    }
  }
  final title = root
      .findElements('title')
      .map((e) => e.innerText.trim())
      .where((t) => t.isNotEmpty)
      .firstOrNull;
  return SanitizedSvg._(svg: doc.toXmlString(), removed: removed, title: title);
}

/// Applies an animation's starting value to the element it animates, so the
/// still picture matches the animation's first frame (what the web view
/// shows when it starts). Skips animations that start later, motion paths,
/// and values that point outside the picture.
void _freezeFirstFrame(XmlElement animation, XmlElement target) {
  final begin = (animation.getAttribute('begin') ?? '0').trim();
  if (!RegExp(r'^0(\.0*)?(s|ms)?$').hasMatch(begin)) return;
  final name = animation.name.local.toLowerCase();
  // Motion paths, and animations aimed at another element by href.
  if (name == 'animatemotion' || _href(animation) != null) return;
  final attribute = animation.getAttribute('attributeName')?.trim();
  final values = animation.getAttribute('values');
  final first = name == 'set'
      ? animation.getAttribute('to')
      : values != null
      ? values.split(';').first
      : animation.getAttribute('from');
  final value = first?.trim();
  if (value == null || value.isEmpty) return;
  if (_scriptish.hasMatch(value) || _externalUrl.hasMatch(value)) return;
  if (name == 'animatetransform') {
    final type = (animation.getAttribute('type') ?? 'translate').trim();
    if (!RegExp(r'^(translate|scale|rotate|skewX|skewY)$').hasMatch(type)) {
      return;
    }
    final own = target.getAttribute('transform');
    final additive = animation.getAttribute('additive') == 'sum';
    target.setAttribute(
      'transform',
      additive && own != null ? '$own $type($value)' : '$type($value)',
    );
    return;
  }
  if (attribute == null || attribute.isEmpty) return;
  target.setAttribute(attribute, value);
}

/// SMIL that would change a link or an event handler.
bool _animatesUnsafeAttribute(XmlElement element) {
  final target = (element.getAttribute('attributeName') ?? '')
      .trim()
      .toLowerCase();
  return target.endsWith('href') || target.startsWith('on');
}

String? _href(XmlElement element) =>
    element.getAttribute('href') ??
    element.attributes
        .where((a) => a.name.local == 'href')
        .map((a) => a.value)
        .firstOrNull;

bool _hasExternalRef(String css) =>
    _externalUrl.hasMatch(css) || _scriptish.hasMatch(css);

final _svgPrologue = RegExp(
  r'^(\s|<\?xml[^>]*\?>|<!--[\s\S]*?-->|<!DOCTYPE[^>]*>)*',
  caseSensitive: false,
);

/// Whether [text] is a single SVG document: an `<svg` root after an optional
/// XML declaration, comments or doctype, ending with `</svg>`.
bool looksLikeSvg(String text) {
  final body = text.replaceFirst('\uFEFF', '').replaceFirst(_svgPrologue, '');
  return RegExp(r'^<svg[\s>/]', caseSensitive: false).hasMatch(body) &&
      RegExp(r'</svg>\s*$', caseSensitive: false).hasMatch(body);
}

/// Whether bytes downloaded for a picture are an SVG document.
bool looksLikeSvgBytes(Uint8List bytes) {
  final head = utf8
      .decode(bytes.take(1024).toList(), allowMalformed: true)
      .replaceFirst('\uFEFF', '')
      .replaceFirst(_svgPrologue, '');
  return RegExp(r'^<svg[\s>/]', caseSensitive: false).hasMatch(head);
}

/// Fence labels whose block is previewed when it holds a single SVG root.
const _svgFenceLabels = {'svg', 'xml', 'html', 'image/svg+xml', ''};

/// Whether a fenced block should get an SVG preview: a finished (closed)
/// ```svg block, or ```xml/```html holding one complete `<svg>` document.
bool isPreviewableSvgBlock(
  String infoString,
  String code, {
  bool closed = true,
}) {
  if (!closed) return false;
  final label = infoString.trim().split(RegExp(r'\s+')).first.toLowerCase();
  return _svgFenceLabels.contains(label) && looksLikeSvg(code);
}

/// Renders a sanitized SVG string; [onError] shows when it can't be drawn.
class SafeSvg extends StatelessWidget {
  const SafeSvg({
    super.key,
    required this.svg,
    this.width,
    this.height,
    this.fit = BoxFit.contain,
    this.semanticsLabel,
    required this.onError,
  });

  final String svg;
  final double? width;
  final double? height;
  final BoxFit fit;
  final String? semanticsLabel;
  final WidgetBuilder onError;

  @override
  Widget build(BuildContext context) => SvgPicture.string(
    svg,
    key: const ValueKey('safe_svg'),
    width: width,
    height: height,
    fit: fit,
    semanticsLabel: semanticsLabel,
    errorBuilder: (context, _, _) => onError(context),
  );
}

/// "Can't preview" note shown instead of a picture.
class SvgPreviewUnavailable extends StatelessWidget {
  const SvgPreviewUnavailable({super.key, this.reason, required this.color});

  final String? reason;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
    key: const ValueKey('svg_preview_unavailable'),
    padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
    child: Text(
      reason == null
          ? "Can't preview this SVG"
          : "Can't preview this SVG ($reason)",
      style: TextStyle(fontSize: 12, color: color),
    ),
  );
}

/// The rendered picture shown above an SVG code block; tap for full screen.
class SvgPreview extends StatelessWidget {
  const SvgPreview({
    super.key,
    required this.svg,
    this.maxHeight = 280,
    this.onError,
  });

  final SanitizedSvg svg;
  final double maxHeight;
  final VoidCallback? onError;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return GestureDetector(
      key: const ValueKey('svg_preview'),
      behavior: HitTestBehavior.opaque,
      onTap: () => showSvgViewer(context, svg: svg),
      child: Container(
        // SVGs usually assume a white page.
        color: Colors.white,
        padding: const EdgeInsets.all(10),
        constraints: BoxConstraints(maxHeight: maxHeight, minHeight: 60),
        alignment: Alignment.center,
        child: svg.animated
            ? AnimatedSvgView(svg: svg, maxHeight: maxHeight - 20)
            : SafeSvg(
                svg: svg.svg!,
                semanticsLabel: svg.title,
                onError: (context) {
                  if (onError != null) {
                    WidgetsBinding.instance.addPostFrameCallback(
                      (_) => onError!(),
                    );
                  }
                  return SvgPreviewUnavailable(color: muted);
                },
              ),
      ),
    );
  }
}

String svgFileStem(SanitizedSvg svg) {
  final slug = (svg.title ?? '')
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  final stem = slug.isEmpty ? 'localmind-image' : slug;
  return stem.substring(0, math.min(stem.length, 48));
}

/// Draws [svg] to PNG bytes, the longest side [maxSide] pixels.
Future<Uint8List> svgToPng(String svg, {double maxSide = 2048}) async {
  final info = await vg.loadPicture(SvgStringLoader(svg), null);
  try {
    final size = info.size.isEmpty ? const Size(512, 512) : info.size;
    final scale = maxSide / math.max(size.width, size.height);
    final width = (size.width * scale).round();
    final height = (size.height * scale).round();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..drawColor(Colors.white, BlendMode.src)
      ..scale(scale);
    canvas.drawPicture(info.picture);
    final image = await recorder.endRecording().toImage(width, height);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  } finally {
    info.picture.dispose();
  }
}

Future<void> _saveSvg(BuildContext context, SanitizedSvg svg) => _save(
  context,
  '${svgFileStem(svg)}.svg',
  'svg',
  Uint8List.fromList(utf8.encode(svg.animatedSvg ?? svg.svg!)),
);

Future<void> _savePng(BuildContext context, SanitizedSvg svg) async {
  final Uint8List png;
  try {
    png = await svgToPng(svg.svg!);
  } catch (_) {
    if (context.mounted) _snack(context, "Couldn't convert to PNG");
    return;
  }
  if (context.mounted) {
    await _save(context, '${svgFileStem(svg)}.png', 'png', png);
  }
}

Future<void> _save(
  BuildContext context,
  String fileName,
  String extension,
  Uint8List bytes,
) async {
  final saved = await SafeFilePicker.saveFile(
    fileName: fileName,
    type: FileType.custom,
    allowedExtensions: [extension],
    bytes: bytes,
    context: context,
  );
  if (saved != null && context.mounted) _snack(context, 'Saved $fileName');
}

Future<void> _shareSvg(SanitizedSvg svg) async {
  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}/${svgFileStem(svg)}.svg');
  await file.writeAsString(svg.animatedSvg ?? svg.svg!);
  await ShareService.shareFiles([file.path]);
}

void _snack(BuildContext context, String text) => ScaffoldMessenger.maybeOf(
  context,
)?.showSnackBar(SnackBar(content: Text(text)));

/// Full screen, zoomable, with Share/Save as .svg and Save as PNG.
Future<void> showSvgViewer(BuildContext context, {required SanitizedSvg svg}) =>
    showDialog<void>(
      context: context,
      barrierColor: Colors.black87,
      builder: (context) => SvgViewer(svg: svg),
    );

class SvgViewer extends StatelessWidget {
  const SvgViewer({super.key, required this.svg});

  final SanitizedSvg svg;

  @override
  Widget build(BuildContext context) {
    const iconColor = Color(0xFF27272A);
    Widget action(
      String tooltip,
      List<List<dynamic>> icon,
      VoidCallback onTap,
    ) => IconButton(
      tooltip: tooltip,
      onPressed: onTap,
      icon: HugeIcon(icon: icon, color: iconColor),
    );
    return Dialog.fullscreen(
      key: const ValueKey('svg_viewer'),
      backgroundColor: const Color(0xFFF4F4F5),
      child: SafeArea(
        child: Column(
          children: [
            Row(
              children: [
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    svg.title ?? 'SVG',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: iconColor,
                    ),
                  ),
                ),
                action(
                  'Share .svg',
                  HugeIcons.strokeRoundedShare08,
                  () => _shareSvg(svg),
                ),
                action(
                  'Save .svg',
                  HugeIcons.strokeRoundedDownload04,
                  () => _saveSvg(context, svg),
                ),
                action(
                  'Save as PNG',
                  HugeIcons.strokeRoundedImage02,
                  () => _savePng(context, svg),
                ),
                action(
                  MaterialLocalizations.of(context).closeButtonTooltip,
                  HugeIcons.strokeRoundedCancel01,
                  () => Navigator.of(context).pop(),
                ),
              ],
            ),
            Expanded(
              child: svg.animated
                  // The web view zooms itself (pinch) and keeps animating.
                  ? Padding(
                      padding: const EdgeInsets.all(16),
                      child: Center(
                        child: AnimatedSvgView(
                          svg: svg,
                          interactive: true,
                          maxHeight: double.infinity,
                        ),
                      ),
                    )
                  : InteractiveViewer(
                      minScale: 0.5,
                      maxScale: 8,
                      child: Center(
                        child: Container(
                          color: Colors.white,
                          margin: const EdgeInsets.all(16),
                          child: SafeSvg(
                            svg: svg.svg!,
                            semanticsLabel: svg.title,
                            onError: (context) => const SvgPreviewUnavailable(
                              color: Color(0xFF52525B),
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
