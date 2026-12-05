import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:localmind/core/models/enums.dart';
import 'package:localmind/features/chat/data/models/message.dart';
import 'package:localmind/features/chat/data/tools/image/image_ops.dart';
import 'package:localmind/features/chat/data/tools/image/image_tool_provider.dart';
import 'package:localmind/features/chat/data/tools/image/ort_ffi.dart';
import 'package:localmind/features/chat/data/tools/tool_definition.dart';
import 'package:localmind/features/chat/data/tools/tool_event.dart';
import 'package:localmind/features/chat/views/components/image_preview_dialog.dart';

/// A stand-in for the 4× model: nearest-neighbour, so results are exact.
Float32List nearest4x(Float32List chw, int width, int height) {
  final ow = width * 4, oh = height * 4;
  final out = Float32List(3 * ow * oh);
  for (var c = 0; c < 3; c++) {
    for (var y = 0; y < oh; y++) {
      for (var x = 0; x < ow; x++) {
        out[c * ow * oh + y * ow + x] =
            chw[c * width * height + (y ~/ 4) * width + (x ~/ 4)];
      }
    }
  }
  return out;
}

img.Image pattern(int width, int height) {
  final image = img.Image(width: width, height: height);
  for (final pixel in image) {
    pixel
      ..r = (pixel.x * 37 + pixel.y * 11) % 256
      ..g = (pixel.x * 5 + pixel.y * 53) % 256
      ..b = (pixel.x * pixel.y) % 256;
  }
  return image;
}

void main() {
  late Directory temp;

  setUp(() => temp = Directory.systemTemp.createTempSync('image_tool_'));
  tearDown(() => temp.deleteSync(recursive: true));

  String writePng(String name, img.Image image) {
    final file = File('${temp.path}/$name')
      ..writeAsBytesSync(img.encodePng(image));
    return file.path;
  }

  group('edits', () {
    final src = pattern(100, 50);

    test('crop takes fractions of the picture, or pixels', () {
      final half = applyEdits(src, [
        {'op': 'crop', 'left': 0.5, 'top': 0, 'width': 0.5, 'height': 1},
      ]);
      expect([half.width, half.height], [50, 50]);
      expect(half.getPixel(0, 0), src.getPixel(50, 0));

      final pixels = applyEdits(src, [
        {'op': 'crop', 'left': 10, 'top': 5, 'width': 20, 'height': 30},
      ]);
      expect([pixels.width, pixels.height], [20, 30]);
      expect(pixels.getPixel(0, 0), src.getPixel(10, 5));
    });

    test('rotate 90 turns clockwise; steps run in order', () {
      final rotated = applyEdits(src, [
        {'op': 'rotate', 'degrees': 90},
      ]);
      expect([rotated.width, rotated.height], [50, 100]);
      // The top-left corner ends up top-right.
      expect(rotated.getPixel(49, 0), src.getPixel(0, 0));

      final chained = applyEdits(src, [
        {'op': 'resize', 'scale': 0.5},
        {'op': 'grayscale'},
        {'op': 'flip', 'direction': 'horizontal'},
      ]);
      expect([chained.width, chained.height], [50, 25]);
      final p = chained.getPixel(3, 3);
      expect(p.r, p.g);
      expect(p.g, p.b);
    });

    test('brightness and contrast follow the sign of amount', () {
      num mean(img.Image i) =>
          i.fold<num>(0, (sum, p) => sum + p.luminance) / (i.width * i.height);
      final brighter = applyEdits(src, [
        {'op': 'brightness', 'amount': 0.3},
      ]);
      final darker = applyEdits(src, [
        {'op': 'brightness', 'amount': -0.3},
      ]);
      expect(mean(brighter), greaterThan(mean(src)));
      expect(mean(darker), lessThan(mean(src)));
      // The original is never changed.
      expect(src.getPixel(7, 7), pattern(100, 50).getPixel(7, 7));
    });

    test('sharpen and denoise keep the size', () {
      for (final op in ['sharpen', 'denoise', 'contrast']) {
        final out = applyEdits(src, [
          {'op': op, 'amount': 0.5},
        ]);
        expect([out.width, out.height], [100, 50], reason: op);
      }
    });

    test('bad steps are explained to the model', () {
      expect(
        () => applyEdits(src, [
          {'op': 'sepia'},
        ]),
        throwsA(
          isA<ImageToolException>().having(
            (e) => e.message,
            'message',
            contains('crop'),
          ),
        ),
      );
      expect(
        () => applyEdits(src, [
          {'op': 'rotate', 'degrees': 45},
        ]),
        throwsA(isA<ImageToolException>()),
      );
      expect(
        () => applyEdits(src, [
          {'op': 'resize', 'width': 5000, 'height': 5000},
        ]),
        throwsA(isA<ImageToolException>()),
      );
    });

    test('ops may arrive as a JSON string or a single step', () {
      expect(parseEditOps('[{"op":"grayscale"}]'), [
        {'op': 'grayscale'},
      ]);
      expect(parseEditOps({'op': 'flip'}), [
        {'op': 'flip'},
      ]);
      expect(() => parseEditOps('nope'), throwsA(isA<ImageToolException>()));
      expect(() => parseEditOps([]), throwsA(isA<ImageToolException>()));
    });
  });

  group('AI upscaling in tiles', () {
    final src = pattern(21, 13);

    test('4× tiles join without seams', () async {
      final progress = <double>[];
      final out = await aiUpscale(
        src,
        4,
        nearest4x,
        tile: 8,
        pad: 2,
        onProgress: progress.add,
      );
      expect([out.width, out.height], [84, 52]);
      final expected = img.copyResize(src, width: 84, height: 52);
      for (final pixel in out) {
        final e = expected.getPixel(pixel.x, pixel.y);
        expect([pixel.r, pixel.g, pixel.b], [e.r, e.g, e.b]);
      }
      expect(progress, hasLength(6));
      expect(progress.last, 1.0);
    });

    test('2× averages each 4× tile down', () async {
      final out = await aiUpscale(src, 2, nearest4x, tile: 8, pad: 2);
      expect([out.width, out.height], [42, 26]);
      expect(out.getPixel(41, 25), src.getPixel(20, 12));
      expect(out.getPixel(10, 7), src.getPixel(5, 3));
    });

    test('stops between tiles when cancelled', () async {
      var calls = 0;
      await expectLater(
        aiUpscale(
          src,
          4,
          (chw, w, h) {
            calls++;
            return nearest4x(chw, w, h);
          },
          tile: 8,
          isCancelled: () => calls >= 2,
        ),
        throwsA(isA<ImageToolException>()),
      );
      expect(calls, 2);
    });
  });

  group('upscale limits', () {
    ImageJob job(String path, {int scale = 2, UpscaleMethod? method}) =>
        ImageJob(
          inputPath: path,
          outputStem: '${temp.path}/generated-image-ab',
          edit: false,
          scale: scale,
          method: method ?? UpscaleMethod.auto,
        );

    test('auto uses AI for small pictures', () async {
      final path = writePng('small.png', pattern(40, 30));
      final result = await runImageJob(job(path), tileRunner: nearest4x);
      expect(result.summary, 'AI upscale ×2');
      expect([result.width, result.height], [80, 60]);
      expect(result.path, endsWith('generated-image-ab.png'));
      expect(File(result.path).existsSync(), isTrue);
    });

    test('auto falls back to fast above 2 MP; "ai" refuses', () async {
      final path = writePng('big.png', img.Image(width: 1600, height: 1400));
      var ran = false;
      Float32List spy(Float32List c, int w, int h) {
        ran = true;
        return nearest4x(c, w, h);
      }

      final result = await runImageJob(job(path), tileRunner: spy);
      expect(result.summary, 'fast upscale ×2');
      expect(ran, isFalse);
      // 3200 × 2800 is over 8 MP, so it's saved as JPEG.
      expect(result.path, endsWith('.jpg'));
      await expectLater(
        runImageJob(job(path, method: UpscaleMethod.ai), tileRunner: spy),
        throwsA(
          isA<ImageToolException>().having(
            (e) => e.message,
            'message',
            contains('Crop it first'),
          ),
        ),
      );
    });

    test('a result over 16 MP is refused with a way out', () async {
      final path = writePng('mid.png', img.Image(width: 1100, height: 1000));
      await expectLater(
        runImageJob(job(path, scale: 4), tileRunner: nearest4x),
        throwsA(
          isA<ImageToolException>().having(
            (e) => e.message,
            'message',
            allOf(contains('16.8 MP limit'), contains('Use scale 2')),
          ),
        ),
      );
    });
  });

  group('ImageToolProvider', () {
    ImageToolProvider provider({ImageJobRunner? runJob}) => ImageToolProvider(
      attachmentsDirectory: () async => Directory('${temp.path}/attachments'),
      loadModel: () async => null,
      runJob:
          runJob ??
          (job, onProgress) => ImageJobHandle(
            runImageJob(job, tileRunner: nearest4x, onProgress: onProgress),
            () {},
          ),
    );

    test('is offered only when the chat has a picture', () async {
      final tools = provider();
      expect(await tools.listTools(), isEmpty);
      tools.chatImages = ['/a.png'];
      expect((await tools.listTools()).map((t) => t.name), [
        ImageToolProvider.upscaleTool,
        ImageToolProvider.editTool,
      ]);
      expect(
        (await tools.listTools()).every(
          (t) => t.timeout! > const Duration(minutes: 1),
        ),
        isTrue,
      );
    });

    test('pictures are numbered from 1 in chat order', () {
      final tools = provider()..chatImages = ['/1.png', '/2.jpg', '/3.png'];
      expect(tools.pickImage(null), (3, '/3.png'));
      expect(tools.pickImage('latest'), (3, '/3.png'));
      expect(tools.pickImage('previous'), (2, '/2.jpg'));
      expect(tools.pickImage(1), (1, '/1.png'));
      expect(tools.pickImage('image 2'), (2, '/2.jpg'));
      expect(tools.pickImage(-1), (2, '/2.jpg'));
      expect(tools.pickImage(4), isNull);
      expect(tools.pickImage('the cat'), isNull);
    });

    test('chat pictures: attachments and made pictures, not files', () {
      Message m(MessageRole role, List<String> paths) => Message(
        id: '${role.name}${paths.length}',
        conversationId: 'c',
        role: role,
        content: '',
        createdAt: DateTime(2026),
        attachmentPaths: paths,
      );
      expect(
        chatImagePaths([
          m(MessageRole.user, ['/photo.jpg', '/notes.txt']),
          m(MessageRole.assistant, ['/generated-image-1.png']),
          m(MessageRole.tool, ['/x.png']),
        ]),
        ['/photo.jpg', '/generated-image-1.png'],
      );
    });

    test('makes a new picture, shows it, and numbers it next', () async {
      final tools = provider()
        ..chatImages = [writePng('photo.png', pattern(32, 24))];
      final statuses = <ImageToolStatus?>[];
      tools.status.addListener(() => statuses.add(tools.status.value));

      final upscaled = await tools.execute(ImageToolProvider.upscaleTool, {
        'scale': 4,
      });
      expect(upscaled.success, isTrue, reason: upscaled.error);
      expect(
        upscaled.output,
        startsWith(
          'Created picture 2 (128×96) from '
          'picture 1 (32×24): AI upscale ×4',
        ),
      );
      expect(upscaled.output, contains('shown to the user'));
      expect(upscaled.output, isNot(contains(temp.path)));
      final made = upscaled.attachments.single;
      expect(
        made,
        matches(RegExp(r'attachments/generated-image-[0-9a-f-]+\.png$')),
      );
      expect(tools.chatImages, hasLength(2));
      expect(statuses.first?.label, 'Upscaling picture 1 ×4');
      expect(statuses.last, isNull);

      final edited = await tools.execute(ImageToolProvider.editTool, {
        'ops': [
          {'op': 'crop', 'width': 0.5},
        ],
      });
      expect(edited.success, isTrue, reason: edited.error);
      expect(
        edited.output,
        startsWith('Created picture 3 (64×96) from picture 2'),
      );
    });

    test('explains a missing picture or a failed job', () async {
      final none = await provider().execute(ImageToolProvider.upscaleTool, {});
      expect(none.success, isFalse);
      expect(none.error, contains('no picture'));

      final tools = provider()..chatImages = ['${temp.path}/gone.png'];
      final missing = await tools.execute(ImageToolProvider.editTool, {
        'ops': [
          {'op': 'grayscale'},
        ],
      });
      expect(missing.error, 'The picture file is missing.');
      expect(tools.chatImages, hasLength(1));

      final badRef = await tools.execute(ImageToolProvider.upscaleTool, {
        'image': 7,
      });
      expect(badRef.error, contains('1 picture(s)'));
    });

    test('Stop cancels the running job', () async {
      var cancelled = false;
      final tools = provider(
        runJob: (job, onProgress) => ImageJobHandle(
          Future.delayed(
            const Duration(milliseconds: 50),
            () => throw ImageToolException('Cancelled.'),
          ),
          () => cancelled = true,
        ),
      )..chatImages = ['/a.png'];
      final result = tools.execute(ImageToolProvider.upscaleTool, {});
      while (tools.status.value == null) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      tools.cancel();
      expect(cancelled, isTrue);
      expect((await result).error, 'Cancelled.');
    });
  });

  test('a tool event keeps the pictures it made', () {
    final event = ToolEvent(
      eventId: 'e',
      timestamp: DateTime(2026),
      status: ToolEventStatus.completed,
      toolName: ImageToolProvider.upscaleTool,
      providerType: ToolProviderType.builtIn,
      result: 'Created picture 2',
      attachments: const ['/a/generated-image-1.png'],
    );
    expect(ToolEvent.fromMap(event.toMap()).attachments, [
      '/a/generated-image-1.png',
    ]);
    expect(
      ToolEvent.fromMap({...event.toMap()}..remove('attachments')).attachments,
      isNull,
    );
  });

  testWidgets('the picture preview offers Share and Save to gallery', (
    tester,
  ) async {
    final saved = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showImagePreview(context, '/p.png'),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    expect(find.byKey(const ValueKey('image_preview_share')), findsOneWidget);
    expect(find.byKey(const ValueKey('image_preview_save')), findsOneWidget);

    final context = tester.element(
      find.byKey(const ValueKey('image_preview_save')),
    );
    await saveImageToGallery(
      context,
      '/p.png',
      saveToGallery: (path) async {
        saved.add(path);
        return true;
      },
    );
    await tester.pump();
    expect(saved, ['/p.png']);
    expect(find.text('Saved to Pictures/LocalMind'), findsWidgets);
  });

  // The real model through the real runtime: needs ONNX Runtime on this
  // machine (LOCALMIND_ORT_DYLIB, or the sr-bench venv on the Mac).
  final ortLibrary =
      Platform.environment['LOCALMIND_ORT_DYLIB'] ??
      '/Volumes/MacEnter/local/sr-bench/.venv/lib/python3.12/site-packages/'
          'onnxruntime/capi/libonnxruntime.1.22.0.dylib';
  test(
    'the bundled model upscales through ONNX Runtime',
    () async {
      final model = File(
        'assets/models/realesr-general-x4v3.onnx',
      ).readAsBytesSync();
      final session = OrtSession.create(model, libraryPath: ortLibrary);
      addTearDown(session.close);
      final src = pattern(40, 30);
      final out = await aiUpscale(
        src,
        4,
        (chw, w, h) => session.run(chw, [1, 3, h, w]).data,
        tile: 24,
      );
      expect([out.width, out.height], [160, 120]);
      // Close to the source colours on average (it sharpens, not recolours).
      var diff = 0;
      for (var y = 0; y < 30; y++) {
        for (var x = 0; x < 40; x++) {
          final a = src.getPixel(x, y);
          final b = out.getPixel(x * 4 + 2, y * 4 + 2);
          diff += (a.r - b.r).abs().toInt();
        }
      }
      expect(diff / 1200, lessThan(40));
    },
    skip: File(ortLibrary).existsSync() ? false : 'ONNX Runtime not found',
  );
}
