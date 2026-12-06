import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// Thrown when ONNX Runtime can't load or run the model.
class OrtException implements Exception {
  OrtException(this.message);
  final String message;
  @override
  String toString() => message;
}

// Positions in the OrtApi function table, from onnxruntime_c_api.h at
// v1.22.0. The table only ever grows, so they hold for every runtime that
// serves [_apiVersion] (the APK ships ONNX Runtime 1.28 with sherpa-onnx).
const _apiVersion = 16;
const _getErrorMessage = 2;
const _createEnv = 3;
const _createSessionFromArray = 8;
const _run = 9;
const _createSessionOptions = 10;
const _setSessionGraphOptimizationLevel = 23;
const _setIntraOpNumThreads = 24;
const _createTensorWithDataAsOrtValue = 49;
const _getTensorMutableData = 51;
const _getDimensionsCount = 61;
const _getDimensions = 62;
const _getTensorTypeAndShape = 65;
const _createCpuMemoryInfo = 69;
const _releaseEnv = 92;
const _releaseStatus = 93;
const _releaseMemoryInfo = 94;
const _releaseSession = 95;
const _releaseValue = 96;
const _releaseTensorTypeAndShapeInfo = 99;
const _releaseSessionOptions = 100;

const _loggingLevelWarning = 2;
const _graphOptimizationAll = 99;
const _arenaAllocator = 1;
const _memTypeDefault = 0;
const _elementFloat = 1;

typedef _GetApiBaseC = Pointer<Pointer<NativeFunction<_GetApiC>>> Function();
typedef _GetApiC = Pointer<Pointer<Void>> Function(Uint32);
typedef _GetApi = Pointer<Pointer<Void>> Function(int);

typedef _OutC = Pointer<Void> Function(Pointer<Pointer<Void>>);
typedef _ReleaseC = Void Function(Pointer<Void>);
typedef _Release = void Function(Pointer<Void>);
typedef _ErrorMessageC = Pointer<Utf8> Function(Pointer<Void>);
typedef _CreateEnvC =
    Pointer<Void> Function(Int32, Pointer<Utf8>, Pointer<Pointer<Void>>);
typedef _CreateEnv =
    Pointer<Void> Function(int, Pointer<Utf8>, Pointer<Pointer<Void>>);
typedef _SetIntC = Pointer<Void> Function(Pointer<Void>, Int32);
typedef _SetInt = Pointer<Void> Function(Pointer<Void>, int);
typedef _CreateSessionFromArrayC =
    Pointer<Void> Function(
      Pointer<Void>,
      Pointer<Void>,
      Size,
      Pointer<Void>,
      Pointer<Pointer<Void>>,
    );
typedef _CreateSessionFromArray =
    Pointer<Void> Function(
      Pointer<Void>,
      Pointer<Void>,
      int,
      Pointer<Void>,
      Pointer<Pointer<Void>>,
    );
typedef _CreateCpuMemoryInfoC =
    Pointer<Void> Function(Int32, Int32, Pointer<Pointer<Void>>);
typedef _CreateCpuMemoryInfo =
    Pointer<Void> Function(int, int, Pointer<Pointer<Void>>);
typedef _CreateTensorC =
    Pointer<Void> Function(
      Pointer<Void>,
      Pointer<Void>,
      Size,
      Pointer<Int64>,
      Size,
      Int32,
      Pointer<Pointer<Void>>,
    );
typedef _CreateTensor =
    Pointer<Void> Function(
      Pointer<Void>,
      Pointer<Void>,
      int,
      Pointer<Int64>,
      int,
      int,
      Pointer<Pointer<Void>>,
    );
typedef _RunC =
    Pointer<Void> Function(
      Pointer<Void>,
      Pointer<Void>,
      Pointer<Pointer<Utf8>>,
      Pointer<Pointer<Void>>,
      Size,
      Pointer<Pointer<Utf8>>,
      Size,
      Pointer<Pointer<Void>>,
    );
typedef _Run =
    Pointer<Void> Function(
      Pointer<Void>,
      Pointer<Void>,
      Pointer<Pointer<Utf8>>,
      Pointer<Pointer<Void>>,
      int,
      Pointer<Pointer<Utf8>>,
      int,
      Pointer<Pointer<Void>>,
    );
typedef _ObjectOutC =
    Pointer<Void> Function(Pointer<Void>, Pointer<Pointer<Void>>);
typedef _SizeOutC = Pointer<Void> Function(Pointer<Void>, Pointer<Size>);
typedef _GetDimensionsC =
    Pointer<Void> Function(Pointer<Void>, Pointer<Int64>, Size);
typedef _GetDimensions =
    Pointer<Void> Function(Pointer<Void>, Pointer<Int64>, int);

/// The ONNX Runtime library to open: the copy sherpa-onnx ships in the APK
/// on Android, or [override] (tests on the Mac point it at a dylib).
String ortLibraryName([String? override]) {
  if (override != null && override.isNotEmpty) return override;
  if (Platform.isAndroid || Platform.isLinux) return 'libonnxruntime.so';
  if (Platform.isMacOS || Platform.isIOS) return 'libonnxruntime.dylib';
  return 'onnxruntime.dll';
}

/// A minimal ONNX Runtime session over the C API: float32 inputs and
/// outputs, run on the CPU.
class OrtSession {
  OrtSession._(Pointer<Pointer<Void>> api)
    : _errorMessage = _bind<_ErrorMessageC>(api, _getErrorMessage).asFunction(),
      _createEnvFn = _bind<_CreateEnvC>(api, _createEnv).asFunction(),
      _createOptions = _bind<_OutC>(api, _createSessionOptions).asFunction(),
      _setIntraOp = _bind<_SetIntC>(api, _setIntraOpNumThreads).asFunction(),
      _setOptimization = _bind<_SetIntC>(
        api,
        _setSessionGraphOptimizationLevel,
      ).asFunction(),
      _createSession = _bind<_CreateSessionFromArrayC>(
        api,
        _createSessionFromArray,
      ).asFunction(),
      _createMemoryInfo = _bind<_CreateCpuMemoryInfoC>(
        api,
        _createCpuMemoryInfo,
      ).asFunction(),
      _createTensor = _bind<_CreateTensorC>(
        api,
        _createTensorWithDataAsOrtValue,
      ).asFunction(),
      _runFn = _bind<_RunC>(api, _run).asFunction(),
      _typeAndShape = _bind<_ObjectOutC>(
        api,
        _getTensorTypeAndShape,
      ).asFunction(),
      _dimensionsCount = _bind<_SizeOutC>(
        api,
        _getDimensionsCount,
      ).asFunction(),
      _dimensions = _bind<_GetDimensionsC>(api, _getDimensions).asFunction(),
      _mutableData = _bind<_ObjectOutC>(
        api,
        _getTensorMutableData,
      ).asFunction(),
      _releaseFns = {
        for (final index in const [
          _releaseEnv,
          _releaseStatus,
          _releaseMemoryInfo,
          _releaseSession,
          _releaseValue,
          _releaseTensorTypeAndShapeInfo,
          _releaseSessionOptions,
        ])
          index: _bind<_ReleaseC>(api, index).asFunction<_Release>(),
      };

  static Pointer<NativeFunction<T>> _bind<T extends Function>(
    Pointer<Pointer<Void>> api,
    int index,
  ) => Pointer<NativeFunction<T>>.fromAddress(api[index].address);

  final _ErrorMessageC _errorMessage;
  final _CreateEnv _createEnvFn;
  final _OutC _createOptions;
  final _SetInt _setIntraOp;
  final _SetInt _setOptimization;
  final _CreateSessionFromArray _createSession;
  final _CreateCpuMemoryInfo _createMemoryInfo;
  final _CreateTensor _createTensor;
  final _Run _runFn;
  final _ObjectOutC _typeAndShape;
  final _SizeOutC _dimensionsCount;
  final _GetDimensions _dimensions;
  final _ObjectOutC _mutableData;
  final Map<int, _Release> _releaseFns;

  Pointer<Void> _env = nullptr;
  Pointer<Void> _session = nullptr;
  Pointer<Void> _memoryInfo = nullptr;

  /// Loads [model] (ONNX bytes) with the library at [libraryPath].
  static OrtSession create(
    Uint8List model, {
    String? libraryPath,
    int threads = 4,
  }) {
    final DynamicLibrary lib;
    try {
      lib = DynamicLibrary.open(ortLibraryName(libraryPath));
    } catch (e) {
      throw OrtException('ONNX Runtime is not available: $e');
    }
    final getApiBase = lib.lookupFunction<_GetApiBaseC, _GetApiBaseC>(
      'OrtGetApiBase',
    );
    final api = getApiBase().value.asFunction<_GetApi>()(_apiVersion);
    if (api == nullptr) {
      throw OrtException('ONNX Runtime does not serve API $_apiVersion');
    }

    final session = OrtSession._(api);
    try {
      using((arena) {
        final out = arena<Pointer<Void>>();
        session._check(
          session._createEnvFn(
            _loggingLevelWarning,
            'localmind'.toNativeUtf8(allocator: arena),
            out,
          ),
        );
        session._env = out.value;

        session._check(session._createOptions(out));
        final options = out.value;
        try {
          session._check(session._setIntraOp(options, threads));
          session._check(
            session._setOptimization(options, _graphOptimizationAll),
          );
          final data = arena<Uint8>(model.length);
          data.asTypedList(model.length).setAll(0, model);
          session._check(
            session._createSession(
              session._env,
              data.cast(),
              model.length,
              options,
              out,
            ),
          );
          session._session = out.value;
        } finally {
          session._release(_releaseSessionOptions, options);
        }

        session._check(
          session._createMemoryInfo(_arenaAllocator, _memTypeDefault, out),
        );
        session._memoryInfo = out.value;
      });
      return session;
    } catch (_) {
      session.close();
      rethrow;
    }
  }

  void _release(int index, Pointer<Void> object) {
    if (object != nullptr) _releaseFns[index]!(object);
  }

  void _check(Pointer<Void> status) {
    if (status == nullptr) return;
    final message = _errorMessage(status).toDartString();
    _release(_releaseStatus, status);
    throw OrtException(message);
  }

  /// Runs the model on [input] with [shape]; returns the output values and
  /// their shape.
  ({Float32List data, List<int> shape}) run(
    Float32List input,
    List<int> shape, {
    String inputName = 'input',
    String outputName = 'output',
  }) => runAll(
    {inputName: (data: input, shape: shape)},
    [outputName],
  )[outputName]!;

  /// Runs the model on float32 [inputs] (name -> values and shape); returns
  /// the [outputNames] float32 outputs by name.
  Map<String, ({Float32List data, List<int> shape})> runAll(
    Map<String, ({Float32List data, List<int> shape})> inputs,
    List<String> outputNames,
  ) {
    if (_session == nullptr) throw OrtException('The session is closed');
    return using((arena) {
      final out = arena<Pointer<Void>>();
      final names = inputs.keys.toList();
      final inNames = arena<Pointer<Utf8>>(names.length);
      final inValues = arena<Pointer<Void>>(names.length);
      final outNames = arena<Pointer<Utf8>>(outputNames.length);
      final outValues = arena<Pointer<Void>>(outputNames.length);
      for (var i = 0; i < outputNames.length; i++) {
        outNames[i] = outputNames[i].toNativeUtf8(allocator: arena);
        outValues[i] = nullptr;
      }
      for (var i = 0; i < names.length; i++) {
        inValues[i] = nullptr;
      }
      try {
        for (var i = 0; i < names.length; i++) {
          final input = inputs[names[i]]!;
          final data = arena<Float>(input.data.length);
          data.asTypedList(input.data.length).setAll(0, input.data);
          final dims = arena<Int64>(input.shape.length);
          for (var d = 0; d < input.shape.length; d++) {
            dims[d] = input.shape[d];
          }
          _check(
            _createTensor(
              _memoryInfo,
              data.cast(),
              input.data.length * 4,
              dims,
              input.shape.length,
              _elementFloat,
              out,
            ),
          );
          inValues[i] = out.value;
          inNames[i] = names[i].toNativeUtf8(allocator: arena);
        }
        _check(
          _runFn(
            _session,
            nullptr,
            inNames,
            inValues,
            names.length,
            outNames,
            outputNames.length,
            outValues,
          ),
        );
        final result = <String, ({Float32List data, List<int> shape})>{};
        for (var o = 0; o < outputNames.length; o++) {
          final value = outValues[o];
          _check(_typeAndShape(value, out));
          final info = out.value;
          final List<int> outShape;
          try {
            final count = arena<Size>();
            _check(_dimensionsCount(info, count));
            final outDims = arena<Int64>(count.value);
            _check(_dimensions(info, outDims, count.value));
            outShape = [for (var i = 0; i < count.value; i++) outDims[i]];
          } finally {
            _release(_releaseTensorTypeAndShapeInfo, info);
          }
          _check(_mutableData(value, out));
          final length = outShape.fold<int>(1, (a, b) => a * b);
          result[outputNames[o]] = (
            data: Float32List.fromList(
              out.value.cast<Float>().asTypedList(length),
            ),
            shape: outShape,
          );
        }
        return result;
      } finally {
        for (var i = 0; i < names.length; i++) {
          _release(_releaseValue, inValues[i]);
        }
        for (var o = 0; o < outputNames.length; o++) {
          _release(_releaseValue, outValues[o]);
        }
      }
    });
  }

  void close() {
    _release(_releaseMemoryInfo, _memoryInfo);
    _release(_releaseSession, _session);
    _release(_releaseEnv, _env);
    _memoryInfo = nullptr;
    _session = nullptr;
    _env = nullptr;
  }
}
