import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// An expected failure, worded for the model (it tells the user).
class ImageToolException implements Exception {
  ImageToolException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Pictures larger than this are not opened (a 12 MP phone photo is fine).
const maxInputPixels = 24000000;

/// No result is larger than 4096 × 4096.
const maxOutputPixels = 4096 * 4096;

/// AI upscaling takes up to about 2 MP: on the phone's CPU that is about
/// 20–30 s.
const maxAiInputPixels = 2100000;

/// Results up to this size are saved as PNG, larger ones as JPEG.
const maxPngPixels = 8000000;

enum UpscaleMethod {
  auto,
  ai,
  fast;

  static UpscaleMethod parse(Object? value) => switch ('$value'.trim()) {
    'ai' || 'AI' => ai,
    'fast' || 'bicubic' => fast,
    _ => auto,
  };
}

/// Runs the 4× super-resolution model on one tile: [chw] holds the tile's
/// RGB values (0–1, planar) and the result is the tile at 4× in the same
/// layout.
typedef TileRunner =
    Float32List Function(Float32List chw, int width, int height);

String megapixels(int pixels) => (pixels / 1e6).toStringAsFixed(1);

/// Decodes [bytes] for editing: checks the size first, then applies the
/// EXIF orientation.
img.Image decodeForTool(Uint8List bytes) {
  final decoder = img.findDecoderForData(bytes);
  if (decoder == null) {
    throw ImageToolException('The picture is not in a format I can open.');
  }
  final info = decoder.startDecode(bytes);
  if (info != null && info.width * info.height > maxInputPixels) {
    throw ImageToolException(
      'The picture is ${info.width}×${info.height} '
      '(${megapixels(info.width * info.height)} MP); the limit is '
      '${megapixels(maxInputPixels)} MP.',
    );
  }
  final image = decoder.decode(bytes, frame: 0);
  if (image == null) {
    throw ImageToolException('The picture could not be decoded.');
  }
  final baked = img.bakeOrientation(image);
  final channels = baked.hasAlpha ? 4 : 3;
  if (baked.format == img.Format.uint8 &&
      !baked.hasPalette &&
      baked.numChannels == channels) {
    return baked;
  }
  return baked.convert(
    format: img.Format.uint8,
    numChannels: channels,
    alpha: 255,
  );
}

/// Encodes a result: PNG up to [maxPngPixels], JPEG above.
({Uint8List bytes, String extension}) encodeForTool(img.Image image) {
  if (image.width * image.height <= maxPngPixels) {
    return (bytes: img.encodePng(image, level: 4), extension: 'png');
  }
  return (bytes: img.encodeJpg(image, quality: 92), extension: 'jpg');
}

void checkOutputSize(int width, int height, {String? hint}) {
  if (width * height <= maxOutputPixels) return;
  throw ImageToolException(
    'The result would be $width×$height (${megapixels(width * height)} MP), '
    'over the ${megapixels(maxOutputPixels)} MP limit.'
    '${hint == null ? '' : ' $hint'}',
  );
}

/// Bicubic resize plus a light sharpen: quick, but adds no detail.
img.Image fastUpscale(img.Image src, int scale) {
  final resized = img.copyResize(
    src,
    width: src.width * scale,
    height: src.height * scale,
    interpolation: img.Interpolation.cubic,
  );
  return _sharpen(resized, 0.35);
}

/// Upscales [src] 2× or 4× with the 4× model, tile by tile: [tile] pixel
/// tiles with [pad] pixels of context on each side, so seams don't show.
/// For 2× each 4× tile is averaged down 2×2, so the 4× picture never has
/// to fit in memory.
Future<img.Image> aiUpscale(
  img.Image src,
  int scale,
  TileRunner run, {
  int tile = 256,
  int pad = 16,
  void Function(double fraction)? onProgress,
  bool Function()? isCancelled,
}) async {
  assert(scale == 2 || scale == 4);
  final width = src.width, height = src.height;
  final outWidth = width * scale, outHeight = height * scale;
  final out = Uint8List(outWidth * outHeight * 3);
  final rgb = src.numChannels >= 3
      ? src.getBytes(order: img.ChannelOrder.rgb)
      : src.convert(numChannels: 3).getBytes(order: img.ChannelOrder.rgb);
  final tilesX = (width + tile - 1) ~/ tile;
  final tilesY = (height + tile - 1) ~/ tile;
  final total = tilesX * tilesY;
  var done = 0;
  final shrink = 4 ~/ scale;

  for (var ty = 0; ty < height; ty += tile) {
    for (var tx = 0; tx < width; tx += tile) {
      // Lets a cancel message in between tiles.
      await Future<void>.delayed(Duration.zero);
      if (isCancelled?.call() ?? false) {
        throw ImageToolException('Cancelled.');
      }
      final coreW = math.min(tile, width - tx);
      final coreH = math.min(tile, height - ty);
      final x0 = math.max(0, tx - pad), y0 = math.max(0, ty - pad);
      final x1 = math.min(width, tx + coreW + pad);
      final y1 = math.min(height, ty + coreH + pad);
      final rw = x1 - x0, rh = y1 - y0;
      final plane = rw * rh;
      final input = Float32List(3 * plane);
      for (var y = 0; y < rh; y++) {
        var src3 = ((y0 + y) * width + x0) * 3;
        final row = y * rw;
        for (var x = 0; x < rw; x++, src3 += 3) {
          input[row + x] = rgb[src3] / 255;
          input[plane + row + x] = rgb[src3 + 1] / 255;
          input[2 * plane + row + x] = rgb[src3 + 2] / 255;
        }
      }
      final result = run(input, rw, rh);
      final ow = rw * 4, oh = rh * 4, oPlane = ow * oh;
      if (result.length != 3 * oPlane) {
        throw ImageToolException('The upscaling model returned a wrong size.');
      }
      // The tile's own pixels inside the padded 4× result.
      final cx = (tx - x0) * 4, cy = (ty - y0) * 4;
      final destW = coreW * scale, destH = coreH * scale;
      final area = shrink * shrink;
      for (var y = 0; y < destH; y++) {
        var dest = ((ty * scale + y) * outWidth + tx * scale) * 3;
        for (var x = 0; x < destW; x++, dest += 3) {
          for (var c = 0; c < 3; c++) {
            var sum = 0.0;
            for (var dy = 0; dy < shrink; dy++) {
              final base =
                  c * oPlane + (cy + y * shrink + dy) * ow + cx + x * shrink;
              for (var dx = 0; dx < shrink; dx++) {
                sum += result[base + dx];
              }
            }
            out[dest + c] = (sum / area * 255).round().clamp(0, 255);
          }
        }
      }
      done++;
      onProgress?.call(done / total);
    }
  }

  final upscaled = img.Image.fromBytes(
    width: outWidth,
    height: outHeight,
    bytes: out.buffer,
    numChannels: 3,
  );
  if (!src.hasAlpha) return upscaled;
  // The model sees colour only; the transparency is resized as is.
  final alpha = img.copyResize(
    src,
    width: outWidth,
    height: outHeight,
    interpolation: img.Interpolation.cubic,
  );
  final withAlpha = upscaled.convert(numChannels: 4, alpha: 255);
  for (final pixel in withAlpha) {
    pixel.a = alpha.getPixel(pixel.x, pixel.y).a;
  }
  return withAlpha;
}

/// The steps image.edit understands.
const editOps = [
  'crop',
  'resize',
  'rotate',
  'flip',
  'sharpen',
  'denoise',
  'brightness',
  'contrast',
  'grayscale',
];

/// [raw] as a list of steps; models sometimes send it as a JSON string or a
/// single step.
List<Map<String, dynamic>> parseEditOps(Object? raw) {
  var value = raw;
  if (value is String) {
    try {
      value = jsonDecode(value);
    } on FormatException {
      throw ImageToolException('"ops" must be a list of steps.');
    }
  }
  if (value is Map) value = [value];
  if (value is! List || value.isEmpty) {
    throw ImageToolException(
      '"ops" must be a non-empty list of steps, e.g. '
      '[{"op": "crop", "left": 0, "top": 0, "width": 0.5, "height": 1}].',
    );
  }
  return [
    for (final step in value)
      if (step is Map)
        Map<String, dynamic>.from(step)
      else if (step is String)
        {'op': step}
      else
        throw ImageToolException('Each step must be an object with "op".'),
  ];
}

double? _num(Map<String, dynamic> step, List<String> keys) {
  for (final key in keys) {
    final value = step[key];
    if (value is num) return value.toDouble();
    if (value is String) {
      final parsed = double.tryParse(value.replaceAll('%', '').trim());
      if (parsed != null) {
        return value.contains('%') ? parsed / 100 : parsed;
      }
    }
  }
  return null;
}

double _amount(Map<String, dynamic> step, double fallback) =>
    _num(step, const ['amount', 'value', 'strength', 'level']) ?? fallback;

/// Applies [ops] in order and returns the new picture; [src] is unchanged.
img.Image applyEdits(img.Image src, List<Map<String, dynamic>> ops) {
  var image = src;
  for (final step in ops) {
    final op = '${step['op'] ?? step['type'] ?? step['name'] ?? ''}'
        .trim()
        .toLowerCase();
    image = switch (op) {
      'crop' => _crop(image, step),
      'resize' || 'scale' => _resize(image, step),
      'rotate' => _rotate(image, step),
      'flip' || 'mirror' => img.copyFlip(
        image,
        direction: '${step['direction'] ?? step['axis'] ?? ''}'.startsWith('v')
            ? img.FlipDirection.vertical
            : img.FlipDirection.horizontal,
      ),
      'sharpen' => _sharpen(image, _amount(step, 0.5).clamp(0, 1).toDouble()),
      'denoise' => _denoise(image, _amount(step, 0.5).clamp(0, 1).toDouble()),
      'brightness' || 'brighten' => img.adjustColor(
        img.Image.from(image),
        brightness: 1 + _amount(step, 0.2).clamp(-0.9, 1),
      ),
      'contrast' => img.adjustColor(
        img.Image.from(image),
        contrast: 1 + _amount(step, 0.2).clamp(-1, 1),
      ),
      'grayscale' ||
      'greyscale' ||
      'gray' ||
      'grey' => img.grayscale(img.Image.from(image)),
      _ => throw ImageToolException(
        'Unknown step "$op". Steps: ${editOps.join(', ')}.',
      ),
    };
  }
  return image;
}

img.Image _crop(img.Image image, Map<String, dynamic> step) {
  final left = _num(step, const ['left', 'x']) ?? 0;
  final top = _num(step, const ['top', 'y']) ?? 0;
  var width = _num(step, const ['width', 'w']);
  var height = _num(step, const ['height', 'h']);
  final values = [left, top, ?width, ?height];
  // Fractions (0–1) unless the model clearly gave pixels.
  final fractions = values.every((v) => v >= 0 && v <= 1);
  int px(double v, int size) => fractions ? (v * size).round() : v.round();
  final x = px(left, image.width).clamp(0, image.width - 1);
  final y = px(top, image.height).clamp(0, image.height - 1);
  final w = width == null ? image.width - x : px(width, image.width);
  final h = height == null ? image.height - y : px(height, image.height);
  final cw = math.min(w, image.width - x), ch = math.min(h, image.height - y);
  if (cw < 1 || ch < 1) {
    throw ImageToolException('The crop area is empty.');
  }
  return img.copyCrop(image, x: x, y: y, width: cw, height: ch);
}

img.Image _resize(img.Image image, Map<String, dynamic> step) {
  final scale = _num(step, const ['scale', 'factor']);
  var width = _num(step, const ['width', 'w'])?.round();
  var height = _num(step, const ['height', 'h'])?.round();
  if (scale != null && width == null && height == null) {
    if (scale <= 0 || scale > 8) {
      throw ImageToolException(
        'The resize scale must be above 0 and at most 8.',
      );
    }
    width = (image.width * scale).round();
    height = (image.height * scale).round();
  }
  if (width == null && height == null) {
    throw ImageToolException('resize needs width, height or scale.');
  }
  width ??= (image.width * height! / image.height).round();
  height ??= (image.height * width / image.width).round();
  if (width < 1 || height < 1) {
    throw ImageToolException('The new size is too small.');
  }
  checkOutputSize(width, height);
  final shrinking = width * height < image.width * image.height;
  return img.copyResize(
    image,
    width: width,
    height: height,
    interpolation: shrinking
        ? img.Interpolation.average
        : img.Interpolation.cubic,
  );
}

img.Image _rotate(img.Image image, Map<String, dynamic> step) {
  final degrees =
      _num(step, const ['degrees', 'angle', 'amount', 'value']) ?? 90;
  final normalized = degrees.round() % 360;
  if (normalized % 90 != 0) {
    throw ImageToolException('rotate takes 90, 180 or 270 degrees.');
  }
  return img.copyRotate(image, angle: normalized);
}

img.Image _sharpen(img.Image image, double amount) {
  if (amount <= 0) return image;
  return img.convolution(
    img.Image.from(image),
    filter: const [0, -1, 0, -1, 5, -1, 0, -1, 0],
    amount: amount,
  );
}

/// A 3 × 3 median filter mixed with the original by [amount].
img.Image _denoise(img.Image image, double amount) {
  if (amount <= 0) return image;
  final width = image.width, height = image.height;
  final channels = image.numChannels;
  final src = image.getBytes();
  final out = Uint8List.fromList(src);
  final window = List<int>.filled(9, 0);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      for (var c = 0; c < math.min(channels, 3); c++) {
        var n = 0;
        for (var dy = -1; dy <= 1; dy++) {
          final yy = (y + dy).clamp(0, height - 1);
          for (var dx = -1; dx <= 1; dx++) {
            final xx = (x + dx).clamp(0, width - 1);
            window[n++] = src[(yy * width + xx) * channels + c];
          }
        }
        window.sort();
        final i = (y * width + x) * channels + c;
        out[i] = (src[i] + (window[4] - src[i]) * amount).round();
      }
    }
  }
  return img.Image.fromBytes(
    width: width,
    height: height,
    bytes: out.buffer,
    numChannels: channels,
  );
}

/// One image.upscale or image.edit run, as it crosses into the worker
/// isolate.
class ImageJob {
  ImageJob({
    required this.inputPath,
    required this.outputStem,
    required this.edit,
    this.scale = 2,
    this.method = UpscaleMethod.auto,
    this.ops = const [],
    this.model,
    this.ortLibrary,
  });

  final String inputPath;

  /// The result's path without the extension.
  final String outputStem;
  final bool edit;
  final int scale;
  final UpscaleMethod method;
  final List<Map<String, dynamic>> ops;

  /// The super-resolution model (ONNX bytes); without it AI is unavailable.
  final Uint8List? model;
  final String? ortLibrary;
}

class ImageJobResult {
  const ImageJobResult({
    required this.path,
    required this.inputWidth,
    required this.inputHeight,
    required this.width,
    required this.height,
    required this.summary,
  });

  final String path;
  final int inputWidth, inputHeight, width, height;

  /// What was done, e.g. "AI upscale ×4" or "crop, brightness".
  final String summary;
}

/// Runs [job]: decode, process, encode and write the result file.
/// [tileRunner] runs the AI model (null: AI unavailable).
Future<ImageJobResult> runImageJob(
  ImageJob job, {
  TileRunner? tileRunner,
  void Function(double fraction)? onProgress,
  bool Function()? isCancelled,
}) async {
  final file = File(job.inputPath);
  if (!file.existsSync()) {
    throw ImageToolException('The picture file is missing.');
  }
  final src = decodeForTool(file.readAsBytesSync());
  final img.Image result;
  final String summary;
  if (job.edit) {
    result = applyEdits(src, job.ops);
    summary = job.ops
        .map((s) => '${s['op'] ?? s['type'] ?? s['name']}')
        .join(', ');
  } else {
    final scale = job.scale;
    final outW = src.width * scale, outH = src.height * scale;
    checkOutputSize(
      outW,
      outH,
      hint: scale == 4 && src.width * src.height * 4 <= maxOutputPixels
          ? 'Use scale 2, or crop it first (image.edit).'
          : 'Crop it first (image.edit with a crop step).',
    );
    final pixels = src.width * src.height;
    final aiFits = pixels <= maxAiInputPixels;
    if (job.method == UpscaleMethod.ai && !aiFits) {
      throw ImageToolException(
        'AI upscaling takes pictures up to about '
        '${megapixels(maxAiInputPixels)} MP; this one is '
        '${src.width}×${src.height} (${megapixels(pixels)} MP). Crop it first, '
        'or use method "fast".',
      );
    }
    final useAi =
        tileRunner != null &&
        (job.method == UpscaleMethod.ai ||
            (job.method == UpscaleMethod.auto && aiFits));
    if (job.method == UpscaleMethod.ai && tileRunner == null) {
      throw ImageToolException('AI upscaling is not available on this device.');
    }
    if (useAi) {
      result = await aiUpscale(
        src,
        scale,
        tileRunner,
        onProgress: onProgress,
        isCancelled: isCancelled,
      );
      summary = 'AI upscale ×$scale';
    } else {
      result = fastUpscale(src, scale);
      summary = 'fast upscale ×$scale';
    }
  }
  if (isCancelled?.call() ?? false) throw ImageToolException('Cancelled.');
  final encoded = encodeForTool(result);
  final path = '${job.outputStem}.${encoded.extension}';
  final pending = File('$path.part');
  pending.writeAsBytesSync(encoded.bytes, flush: true);
  pending.renameSync(path);
  return ImageJobResult(
    path: path,
    inputWidth: src.width,
    inputHeight: src.height,
    width: result.width,
    height: result.height,
    summary: summary,
  );
}
