import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../../../../core/models/enums.dart';
import '../../../utils/attachment_helpers.dart';
import '../../models/message.dart';
import '../tool_definition.dart';
import '../tool_registry.dart';
import 'image_ops.dart';
import 'ort_ffi.dart';

/// A running picture job: its result, and a way to stop it.
class ImageJobHandle {
  ImageJobHandle(this.result, this.cancel);
  final Future<ImageJobResult> result;
  final void Function() cancel;
}

typedef ImageJobRunner =
    ImageJobHandle Function(ImageJob job, void Function(double) onProgress);

/// What the chat shows while a picture job runs.
class ImageToolStatus {
  const ImageToolStatus(this.label, [this.fraction]);
  final String label;
  final double? fraction;
}

/// The pictures of a conversation, oldest first: images the user attached
/// and pictures the app made. Their position (from 1) is how the model
/// names them.
List<String> chatImagePaths(Iterable<Message> messages) => [
  for (final message in messages)
    if (message.role == MessageRole.user ||
        message.role == MessageRole.assistant)
      for (final path in message.attachmentPaths ?? const <String>[])
        if (AttachmentHelpers.isImagePath(path)) path,
];

/// image.upscale and image.edit: make a new picture from one in the chat
/// and show it with the reply. The original is never changed.
class ImageToolProvider implements ToolProvider {
  ImageToolProvider({
    required this.attachmentsDirectory,
    this.resolvePath,
    Future<Uint8List?> Function()? loadModel,
    ImageJobRunner? runJob,
    this.ortLibrary,
    this.jobTimeout = const Duration(minutes: 3),
  }) : _loadModel = loadModel ?? loadBundledUpscaleModel,
       _runJob = runJob ?? runImageJobInIsolate;

  static const upscaleTool = 'image.upscale';
  static const editTool = 'image.edit';
  static const modelAsset = 'assets/models/realesr-general-x4v3.onnx';

  static bool isImageTool(String name) =>
      name == upscaleTool || name == editTool;

  /// Where results are written (the app's attachments folder).
  final Future<Directory> Function() attachmentsDirectory;

  /// Maps a stored path to where the file is now (app updates can move the
  /// sandbox).
  final String Function(String path)? resolvePath;
  final Future<Uint8List?> Function() _loadModel;
  final ImageJobRunner _runJob;
  final String? ortLibrary;
  final Duration jobTimeout;

  /// The open chat's pictures; the chat sets it before each round. Pictures
  /// a call makes are added, so a later call can work on them.
  List<String> chatImages = const [];

  /// The running job's progress, null when none runs.
  final ValueNotifier<ImageToolStatus?> status = ValueNotifier(null);

  ImageJobHandle? _running;

  /// Stops the running job, if any (the user pressed Stop).
  void cancel() => _running?.cancel();

  static const _imageArg = {
    'type': 'string',
    'description':
        'Which picture: its number (1 = the first picture in the chat), '
        '"latest" (default) or "previous".',
  };

  @override
  Future<List<ToolDefinition>> listTools() async {
    if (chatImages.isEmpty) return const [];
    return const [
      ToolDefinition(
        name: upscaleTool,
        description:
            'Upscale (enlarge) a picture from this chat 2× or 4× and show the '
            'new picture to the user. Pictures are numbered in the order they '
            'appear in the chat; by default the latest one is used. method '
            '"auto" uses on-device AI (sharper, a few seconds to half a '
            'minute) for pictures up to 2 MP and a fast resize for larger '
            'ones. Results are at most 16 MP: crop large photos first with '
            'image.edit.',
        inputSchema: {
          'type': 'object',
          'properties': {
            'image': _imageArg,
            'scale': {
              'type': 'integer',
              'enum': [2, 4],
              'description': 'How much to enlarge: 2 (default) or 4.',
            },
            'method': {
              'type': 'string',
              'enum': ['auto', 'ai', 'fast'],
              'description':
                  '"auto" (default), "ai" (on-device super-resolution) or '
                  '"fast" (bicubic and sharpen).',
            },
          },
        },
        providerType: ToolProviderType.builtIn,
        timeout: Duration(minutes: 4),
      ),
      ToolDefinition(
        name: editTool,
        description:
            'Edit a picture from this chat and show the new picture to the '
            'user; the original is kept. Steps run in order. Pictures are '
            'numbered in the order they appear in the chat; by default the '
            'latest one is used.',
        inputSchema: {
          'type': 'object',
          'properties': {
            'image': _imageArg,
            'ops': {
              'type': 'array',
              'description':
                  'Steps, in order. crop: left, top, width, height as '
                  'fractions (0-1) of the picture. resize: width and/or '
                  'height in pixels, or scale. rotate: degrees (90, 180, 270, '
                  'clockwise). flip: direction "horizontal" or "vertical". '
                  'sharpen, denoise: amount 0-1. brightness, contrast: amount '
                  '-1 to 1 (0 = unchanged). grayscale.',
              'items': {
                'type': 'object',
                'properties': {
                  'op': {'type': 'string', 'enum': editOps},
                  'left': {'type': 'number'},
                  'top': {'type': 'number'},
                  'width': {'type': 'number'},
                  'height': {'type': 'number'},
                  'scale': {'type': 'number'},
                  'degrees': {'type': 'number'},
                  'direction': {
                    'type': 'string',
                    'enum': ['horizontal', 'vertical'],
                  },
                  'amount': {'type': 'number'},
                },
                'required': ['op'],
              },
            },
          },
          'required': ['ops'],
        },
        providerType: ToolProviderType.builtIn,
        timeout: Duration(minutes: 4),
      ),
    ];
  }

  /// The picture [ref] names, as (number, path), or null.
  (int, String)? pickImage(Object? ref) {
    final images = chatImages;
    if (images.isEmpty) return null;
    final text = '${ref ?? ''}'.trim().toLowerCase();
    int index;
    if (text.isEmpty || text == 'latest' || text == 'last') {
      index = images.length;
    } else if (text == 'previous') {
      index = images.length - 1;
    } else if (text == 'first') {
      index = 1;
    } else {
      final digits = RegExp(r'-?\d+').firstMatch(text)?.group(0);
      if (digits == null) return null;
      index = int.parse(digits);
      // Negative numbers count back from the latest picture.
      if (index <= 0) index = images.length + index;
    }
    if (index < 1 || index > images.length) return null;
    return (index, images[index - 1]);
  }

  @override
  Future<ToolExecutionResult> execute(
    String name,
    Map<String, dynamic> args,
  ) async {
    if (!isImageTool(name)) {
      return const ToolExecutionResult.failure('Unknown tool');
    }
    final picked = pickImage(args['image']);
    if (picked == null) {
      return ToolExecutionResult.failure(
        chatImages.isEmpty
            ? 'There is no picture in this chat. Ask the user to attach one.'
            : 'There is no picture "${args['image']}". The chat has '
                  '${chatImages.length} picture(s), numbered from 1.',
      );
    }
    final (number, storedPath) = picked;
    final directory = await attachmentsDirectory();
    final inputPath = resolvePath?.call(storedPath) ?? storedPath;
    final edit = name == editTool;

    final List<Map<String, dynamic>> ops;
    final int scale;
    final UpscaleMethod method;
    try {
      ops = edit ? parseEditOps(args['ops']) : const [];
      scale = (_int(args['scale']) ?? 2) >= 3 ? 4 : 2;
      method = UpscaleMethod.parse(args['method']);
    } on ImageToolException catch (e) {
      return ToolExecutionResult.failure(e.message);
    }

    final Uint8List? model;
    if (!edit && method != UpscaleMethod.fast) {
      model = await _loadModel();
    } else {
      model = null;
    }
    await directory.create(recursive: true);
    final job = ImageJob(
      inputPath: inputPath,
      outputStem: p.join(directory.path, 'generated-image-${_newId()}'),
      edit: edit,
      scale: scale,
      method: method,
      ops: ops,
      model: model,
      ortLibrary: ortLibrary,
    );

    final label = edit
        ? 'Editing picture $number'
        : 'Upscaling picture $number ×$scale';
    status.value = ImageToolStatus(label);
    final stopwatch = Stopwatch()..start();
    final handle = _runJob(job, (fraction) {
      status.value = ImageToolStatus(label, fraction);
    });
    _running = handle;
    try {
      final result = await handle.result.timeout(
        jobTimeout,
        onTimeout: () {
          handle.cancel();
          throw ImageToolException(
            'It took longer than ${jobTimeout.inMinutes} minutes and was '
            'stopped. Try a smaller picture or method "fast".',
          );
        },
      );
      chatImages = [...chatImages, result.path];
      final seconds = (stopwatch.elapsedMilliseconds / 1000).toStringAsFixed(1);
      return ToolExecutionResult.success(
        'Created picture ${chatImages.length} '
        '(${result.width}×${result.height}) from picture $number '
        '(${result.inputWidth}×${result.inputHeight}): ${result.summary}, '
        '$seconds s. It is shown to the user in the chat.',
        attachments: [result.path],
      );
    } on ImageToolException catch (e) {
      return ToolExecutionResult.failure(e.message);
    } finally {
      if (identical(_running, handle)) _running = null;
      status.value = null;
    }
  }

  static int? _int(Object? value) => value is num
      ? value.round()
      : int.tryParse('${value ?? ''}'.replaceAll(RegExp(r'[^0-9]'), ''));

  static final _random = math.Random();

  static String _newId() {
    final micros = DateTime.now().microsecondsSinceEpoch.toRadixString(16);
    final noise = _random.nextInt(1 << 32).toRadixString(16).padLeft(8, '0');
    return '$micros-$noise';
  }
}

Uint8List? _bundledModel;

/// The super-resolution model bundled with the app (4.9 MB), kept once
/// loaded.
Future<Uint8List?> loadBundledUpscaleModel() async {
  if (_bundledModel != null) return _bundledModel;
  try {
    final data = await rootBundle.load(ImageToolProvider.modelAsset);
    return _bundledModel = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
  } catch (_) {
    return null;
  }
}

/// Runs [job] in a background isolate, so the chat stays smooth.
ImageJobHandle runImageJobInIsolate(
  ImageJob job,
  void Function(double) onProgress,
) {
  final port = ReceivePort();
  final completer = Completer<ImageJobResult>();
  SendPort? control;
  Isolate? isolate;
  var cancelRequested = false;

  void finish([Object? error]) {
    if (completer.isCompleted) return;
    if (error != null) {
      completer.completeError(error);
    }
    port.close();
  }

  port.listen((message) {
    if (message is SendPort) {
      control = message;
      if (cancelRequested) message.send(true);
    } else if (message is double) {
      onProgress(message);
    } else if (message is ImageJobResult) {
      completer.complete(message);
      finish();
    } else if (message is String) {
      finish(ImageToolException(message));
    } else if (message is List) {
      // An uncaught error in the worker.
      finish(ImageToolException('The picture could not be processed.'));
    } else if (message == null) {
      finish(ImageToolException('The picture could not be processed.'));
    }
  });

  Isolate.spawn(
    _imageWorker,
    (port.sendPort, job),
    onError: port.sendPort,
    onExit: port.sendPort,
    debugName: 'image-tool',
  ).then((spawned) {
    isolate = spawned;
    if (completer.isCompleted) spawned.kill(priority: Isolate.immediate);
  }, onError: (Object e) => finish(ImageToolException('$e')));

  return ImageJobHandle(completer.future, () {
    if (completer.isCompleted) return;
    cancelRequested = true;
    control?.send(true);
    // A step that doesn't check for cancel (a big resize) is cut short.
    Timer(const Duration(seconds: 2), () {
      if (completer.isCompleted) return;
      isolate?.kill(priority: Isolate.immediate);
      finish(ImageToolException('Cancelled.'));
    });
  });
}

Future<void> _imageWorker((SendPort, ImageJob) args) async {
  final (main, job) = args;
  final control = ReceivePort();
  var cancelled = false;
  control.listen((_) => cancelled = true);
  main.send(control.sendPort);
  OrtSession? session;
  try {
    TileRunner? runner;
    if (!job.edit && job.method != UpscaleMethod.fast && job.model != null) {
      try {
        final threads = math.max(1, math.min(4, Platform.numberOfProcessors));
        final opened = OrtSession.create(
          job.model!,
          libraryPath: job.ortLibrary,
          threads: threads,
        );
        session = opened;
        runner = (chw, width, height) =>
            opened.run(chw, [1, 3, height, width]).data;
      } on OrtException catch (e) {
        if (job.method == UpscaleMethod.ai) {
          throw ImageToolException('AI upscaling is not available: $e');
        }
      }
    }
    final result = await runImageJob(
      job,
      tileRunner: runner,
      onProgress: main.send,
      isCancelled: () => cancelled,
    );
    main.send(result);
  } on ImageToolException catch (e) {
    main.send(e.message);
  } on OrtException catch (e) {
    main.send('AI upscaling failed: $e');
  } catch (e) {
    main.send('The picture could not be processed: $e');
  } finally {
    session?.close();
    control.close();
  }
}
