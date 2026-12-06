import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:audio_session/audio_session.dart';
import 'package:file_picker/file_picker.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../../../core/logger/app_logger.dart';
import '../../../core/models/enums.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/services/voice_audio_channels.dart';
import '../../../core/utils/safe_file_picker.dart';
import '../utils/speech_timing.dart';
import '../utils/tts_text_processor.dart';
import 'tts_model_providers.dart';
import '../data/piper_tts_model.dart';
import '../data/shared_flutter_tts.dart';
import '../data/system_tts_configuration.dart';
import 'tts_worker.dart';
import '../utils/wav_merge.dart';
import '../../stt/providers/stt_providers.dart';
import '../../stt/talk_over/talk_over.dart';
import '../../voice_mode/providers/voice_mode_provider.dart';

final ttsProvider = NotifierProvider<TtsNotifier, TtsState>(() {
  return TtsNotifier();
});

/// The phone engine's Chinese voices, each kept as the whole map
/// `flutter_tts` reported so `setVoice` works on Android (name + locale)
/// and iOS (identifier).
final systemZhVoicesProvider = FutureProvider<List<Map<String, String>>>((
  ref,
) async {
  try {
    final raw = await sharedFlutterTts.getVoices;
    if (raw is! List) return const [];
    final voices = <Map<String, String>>[];
    for (final v in raw) {
      if (v is! Map) continue;
      final voice = <String, String>{
        for (final e in v.entries)
          if (e.key is String && e.value is String)
            e.key as String: e.value as String,
      };
      final locale = (voice['locale'] ?? voice['language'] ?? '').toLowerCase();
      if (locale.startsWith('zh') || locale.startsWith('cmn')) {
        voices.add(voice);
      }
    }
    return voices;
  } catch (_) {
    // No plugin channel (tests, unsupported platform): offer nothing extra.
    return const [];
  }
});

class TtsState {
  final bool isSpeaking;
  final bool isPaused;
  final bool isInitializing;
  final String? error;
  final EngineId? activeEngine;
  final String? playingContent;
  final String? playingMessageId;
  final String? playingConversationId;
  final bool isPreview;
  final Duration position;
  final Duration duration;
  final bool canSeek;
  final bool isSeekPending;
  final double playbackSpeed;

  /// Text chunks currently being read aloud, in order. Cleared when
  /// playback stops. Useful for word-level progress UI.
  final List<String> chunks;

  /// Index of the chunk currently being read. -1 when nothing is playing.
  final int currentChunkIndex;

  /// Character offset currently reported by a TTS engine with native
  /// word-progress support. Falls back to an estimated offset for engines
  /// that only expose playback time.
  final int spokenCharOffset;

  const TtsState({
    this.isSpeaking = false,
    this.isPaused = false,
    this.isInitializing = false,
    this.error,
    this.activeEngine,
    this.playingContent,
    this.playingMessageId,
    this.playingConversationId,
    this.isPreview = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.canSeek = false,
    this.isSeekPending = false,
    this.playbackSpeed = 1.0,
    this.chunks = const [],
    this.currentChunkIndex = -1,
    this.spokenCharOffset = -1,
  });

  TtsState copyWith({
    bool? isSpeaking,
    bool? isPaused,
    bool? isInitializing,
    String? error,
    EngineId? activeEngine,
    String? playingContent,
    String? playingMessageId,
    String? playingConversationId,
    bool? isPreview,
    Duration? position,
    Duration? duration,
    bool? canSeek,
    bool? isSeekPending,
    double? playbackSpeed,
    bool clearPlayingTarget = false,
    bool resetProgress = false,
    List<String>? chunks,
    int? currentChunkIndex,
    int? spokenCharOffset,
  }) {
    return TtsState(
      isSpeaking: isSpeaking ?? this.isSpeaking,
      isPaused: isPaused ?? this.isPaused,
      isInitializing: isInitializing ?? this.isInitializing,
      error: error,
      activeEngine: activeEngine ?? this.activeEngine,
      playingContent: playingContent,
      playingMessageId: clearPlayingTarget
          ? null
          : (playingMessageId ?? this.playingMessageId),
      playingConversationId: clearPlayingTarget
          ? null
          : (playingConversationId ?? this.playingConversationId),
      isPreview: isPreview ?? this.isPreview,
      position: resetProgress ? Duration.zero : (position ?? this.position),
      duration: resetProgress ? Duration.zero : (duration ?? this.duration),
      canSeek: canSeek ?? this.canSeek,
      isSeekPending: isSeekPending ?? this.isSeekPending,
      playbackSpeed: playbackSpeed ?? this.playbackSpeed,
      chunks: chunks ?? this.chunks,
      currentChunkIndex: currentChunkIndex ?? this.currentChunkIndex,
      spokenCharOffset: resetProgress
          ? -1
          : (spokenCharOffset ?? this.spokenCharOffset),
    );
  }
}

class TtsNotifier extends Notifier<TtsState> {
  TtsNotifier({
    AudioPlayer? player,
    this._workerEntry = ttsWorkerEntry,
    Aec3SpeakerChannel? aec3,
    bool? isAndroid,
  }) : _player = player ?? AudioPlayer(),
       _aec3 = aec3 ?? Aec3SpeakerChannel(),
       _isAndroid = isAndroid ?? Platform.isAndroid;

  final Aec3SpeakerChannel _aec3;
  final bool _isAndroid;

  /// A reply read while it is still arriving (t90), or null.
  _ReadStream? _stream;
  bool _keepStreamOnStop = false;

  /// Piper/Kitten: the player played everything it had; it goes on when
  /// the next streamed part is in the playlist.
  bool _chunkWaiting = false;

  /// Phone voice: where the part being spoken starts in the reading so far,
  /// and the part itself (both 0 / '' for a normal reading).
  int _systemSegmentBase = 0;
  String _systemSegment = '';
  StreamSubscription<Aec3SpeakerEvent>? _aec3Events;
  List<String> _aec3Pieces = const [];
  int _aec3Generation = -1;

  /// True while the current reading plays through AEC3 (talk-over then
  /// cleans the microphone with it).
  bool get aec3Reading =>
      _aec3Generation >= 0 && _aec3Generation == _systemSpeakGeneration;

  FlutterTts? _flutterTts;
  final _systemTtsConfiguration = SystemTtsConfiguration();
  final AudioPlayer _player;
  final void Function(SendPort) _workerEntry;
  bool _isPlayerDisposed = false;
  bool _isStopping = false;
  Future<void>? _stopFuture;
  List<String> _chunks = [];
  int _currentChunkIndex = 0;
  EngineId? _currentEngine;
  String? _currentVoice;
  String? _currentModelPath;
  String? _currentVoicesPath;
  String? _currentTokensPath;
  String? _currentDataDir;
  String? _currentLexicon;

  // Isolate worker fields
  Isolate? _workerIsolate;
  SendPort? _workerSendPort;
  final ReceivePort _mainReceivePort = ReceivePort();
  final Map<int, Uint8List> _synthesizedChunks = {};
  int _lastEnqueuedChunk = -1;
  static const int _lookAheadCount = 2;
  Completer<void>? _initCompleter;
  bool _isWorkerInitializing = false;
  int _currentSessionId = 0;
  int _speakRequestId = 0;

  StreamSubscription<void>? _playerCompleteSubscription;
  int _playbackSessionId = 0;
  Completer<SendPort>? _workerPortCompleter;

  bool _isPreview = false;
  final Map<int, AudioSource> _playlistBuffer = {};
  int _nextPlaylistIndexToAdd = 0;
  StreamSubscription<int?>? _currentIndexSubscription;
  StreamSubscription<PlaybackEvent>? _playerEventSubscription;
  StreamSubscription<Duration>? _positionSubscription;
  StreamSubscription<Duration?>? _durationSubscription;
  Timer? _systemProgressTimer;

  // Progress tracking
  final Map<int, Duration> _chunkDurations = {};
  Duration _totalDuration = Duration.zero;
  Duration _chunkOffset = Duration.zero;
  final StreamController<void> _onChunkChanged =
      StreamController<void>.broadcast();

  // System TTS approximate seek
  String? _systemFullText;
  Duration _systemSkippedOffset = Duration.zero;
  DateTime? _systemSpeakStart;
  bool _systemHasNativeProgress = false;
  int _systemSpeakGeneration = 0;

  _MessageAudioCache? _messageAudioCache;

  static const playbackSpeedOptions = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0];

  AudioPlayer get player => _player;
  Stream<Duration> get onPositionChanged => _player.positionStream;
  Duration get totalDuration => _totalDuration;
  Duration get chunkOffset => _chunkOffset;
  Stream<void> get onChunkChanged => _onChunkChanged.stream;

  @override
  TtsState build() {
    ref.keepAlive();

    ref.listen(settingsProvider, (previous, next) {
      if (previous?.ttsEngine != next.ttsEngine) {
        state = state.copyWith(activeEngine: next.ttsEngine);
      }
    });

    _playerCompleteSubscription = _player.playerStateStream.listen((
      playerState,
    ) {
      if (playerState.processingState != ProcessingState.completed) return;
      if (_isStopping || state.isInitializing) return;
      if (_currentSessionId != _playbackSessionId) return;
      final stream = _stream;
      final streaming = stream != null && stream.chunked;
      if (_nextPlaylistIndexToAdd < _chunks.length ||
          _lastEnqueuedChunk < _chunks.length - 1 ||
          (streaming && stream.open)) {
        // Streaming: caught up with the reply; go on with its next part.
        if (streaming) {
          _chunkWaiting = true;
          _enqueueNextChunks();
        }
        return;
      }
      _onPlaybackFinished();
    });

    _playerEventSubscription = _player.playbackEventStream.listen(
      (_) {},
      onError: (Object error) {
        Log.warning('TTS player event error: $error');
        if (state.isSpeaking && !_isStopping) {
          _onPlaybackFinished();
        }
      },
    );

    _currentIndexSubscription = _player.currentIndexStream.listen((index) {
      if (!_isActivePlayback(_playbackSessionId)) return;
      if (index != null && index != _currentChunkIndex) {
        _currentChunkIndex = index;
        state = state.copyWith(currentChunkIndex: index);
        _updateChunkOffset();
        _onChunkChanged.add(null);
        _enqueueNextChunks();
        _updatePlaybackProgress();
      }
    });

    _positionSubscription = _player.positionStream.listen((_) {
      _updatePlaybackProgress();
    });

    _durationSubscription = _player.durationStream.listen((_) {
      _updatePlaybackProgress();
    });

    _setupWorkerListener();

    // Reading ends when the app goes to the background (PerfTrack READ
    // ALOUD); a screen turning off lands here as paused/hidden too. Voice
    // mode keeps managing its own reading.
    final lifecycle = AppLifecycleListener(
      onHide: _stopForBackground,
      onPause: _stopForBackground,
      onDetach: _stopForBackground,
    );
    ref.onDispose(lifecycle.dispose);

    ref.onDispose(() {
      _workerPortCompleter?.completeError(StateError('Disposed'));
      _workerPortCompleter = null;
      _workerIsolate?.kill();
      _mainReceivePort.close();
      _playerCompleteSubscription?.cancel();
      _playerEventSubscription?.cancel();
      _currentIndexSubscription?.cancel();
      _positionSubscription?.cancel();
      _durationSubscription?.cancel();
      _systemProgressTimer?.cancel();
      _aec3Events?.cancel();
      if (_aec3Generation >= 0) unawaited(_aec3.stop());
      _onChunkChanged.close();
      if (!_isPlayerDisposed) {
        _isPlayerDisposed = true;
        try {
          _player.dispose();
        } catch (_) {}
      }
    });

    final settings = ref.read(settingsProvider);
    return TtsState(activeEngine: settings.ttsEngine);
  }

  void _setupWorkerListener() {
    // Finish adding each worker response before processing the next one.
    _mainReceivePort.asyncMap(_handleWorkerMessage).listen(null);
  }

  Future<void> _handleWorkerMessage(Object? message) async {
    if (message is SendPort) {
      _workerSendPort = message;
      _workerPortCompleter?.complete(message);
      _workerPortCompleter = null;
      return;
    }
    if (message is! TtsWorkerResponse) return;
    if (message.isInitResponse) {
      _initCompleter?.complete();
      _initCompleter = null;
    } else if (message.chunkIndex case final index?) {
      final sessionId = message.sessionId;
      if (sessionId == null || !_isActivePlayback(sessionId)) return;
      try {
        final bytes = message.wavBytes;
        if (bytes == null || bytes.isEmpty) {
          throw StateError(message.error ?? 'TTS worker returned no audio');
        }
        _synthesizedChunks[index] = bytes;
        _computeChunkDuration(index, bytes);
        await _addChunkToPlaylist(sessionId, index, bytes);
        if (_isActivePlayback(sessionId)) _updatePlaybackProgress();
      } catch (error, stackTrace) {
        await _handlePlaybackFailure(sessionId, error, stackTrace);
      }
    } else if (message.error != null) {
      Log.error('Worker general error: ${message.error}');
      _initCompleter?.completeError(message.error!);
      _initCompleter = null;
    }
  }

  Future<void> _ensureWorker() async {
    final pendingPort = _workerPortCompleter;
    if (pendingPort != null) {
      await pendingPort.future.timeout(const Duration(seconds: 10));
      return;
    }
    if (_workerIsolate != null) return;

    Log.info('Spawning TTS worker isolate...');
    final portCompleter = Completer<SendPort>();
    _workerPortCompleter = portCompleter;
    _workerIsolate = await Isolate.spawn(
      _workerEntry,
      _mainReceivePort.sendPort,
    );

    await portCompleter.future.timeout(const Duration(seconds: 10));
  }

  void _computeChunkDuration(int index, Uint8List wavBytes) {
    if (wavBytes.length < 44) return;
    final data = ByteData.view(wavBytes.buffer, wavBytes.offsetInBytes, 44);
    final sampleRate = data.getUint32(24, Endian.little);
    final dataSize = data.getUint32(40, Endian.little);
    final sampleCount = dataSize ~/ 2;
    final durationMs = (sampleCount * 1000) ~/ sampleRate;
    _chunkDurations[index] = Duration(milliseconds: durationMs);
    _totalDuration = Duration.zero;
    for (final d in _chunkDurations.values) {
      _totalDuration += d;
    }
    _updatePlaybackProgress();
  }

  void _updateChunkOffset() {
    var offset = Duration.zero;
    for (var i = 0; i < _currentChunkIndex; i++) {
      offset += _chunkDurations[i] ?? Duration.zero;
    }
    _chunkOffset = offset;
  }

  Duration _averageChunkDuration() {
    if (_chunkDurations.isEmpty) return const Duration(seconds: 3);
    final totalMs = _chunkDurations.values.fold<int>(
      0,
      (sum, d) => sum + d.inMilliseconds,
    );
    return Duration(milliseconds: totalMs ~/ _chunkDurations.length);
  }

  Duration _estimatedTotalDuration() {
    if (_chunks.isEmpty) return Duration.zero;
    if (_chunkDurations.length >= _chunks.length) return _totalDuration;
    final avg = _averageChunkDuration();
    return Duration(milliseconds: avg.inMilliseconds * _chunks.length);
  }

  Duration _computeGlobalPosition() {
    if (state.activeEngine == EngineId.system) {
      return _systemEstimatedPosition();
    }
    _updateChunkOffset();
    return _chunkOffset + _player.position;
  }

  void _updatePlaybackProgress() {
    if (!state.isSpeaking || state.isPreview) return;

    if (state.activeEngine == EngineId.system) {
      return;
    }

    final position = _computeGlobalPosition();
    final duration = _estimatedTotalDuration();
    state = state.copyWith(
      position: position,
      duration: duration,
      canSeek:
          !state.isInitializing &&
          duration > Duration.zero &&
          _nextPlaylistIndexToAdd >= _chunks.length,
    );
  }

  /// The phone voice's rate (1.0 = normal), as [_applySystemSpeechRate]
  /// sets it.
  double get _systemSpeed =>
      ref.read(settingsProvider).ttsSpeed * state.playbackSpeed;

  Duration _systemEstimatedDuration() {
    if (_systemFullText == null) return Duration.zero;
    return SpeechTiming.duration(_systemFullText!, speed: _systemSpeed);
  }

  /// Time since the part being spoken started (a streamed reply is spoken
  /// part by part).
  Duration get _systemSegmentElapsed => _systemSpeakStart == null
      ? Duration.zero
      : DateTime.now().difference(_systemSpeakStart!);

  Duration _systemEstimatedPosition() {
    final full = _systemFullText ?? '';
    final before = SpeechTiming.duration(
      full.substring(0, _systemSegmentBase.clamp(0, full.length)),
      speed: _systemSpeed,
    );
    final pos = before + _systemSkippedOffset + _systemSegmentElapsed;
    final total = _systemEstimatedDuration();
    return pos > total ? total : pos;
  }

  void _stopSystemProgressTimer() {
    _systemProgressTimer?.cancel();
    _systemProgressTimer = null;
  }

  void _startSystemProgressTimer(int speakGeneration) {
    _stopSystemProgressTimer();
    _systemProgressTimer = Timer.periodic(const Duration(milliseconds: 80), (
      timer,
    ) {
      if (_isStopping ||
          speakGeneration != _systemSpeakGeneration ||
          !state.isSpeaking ||
          state.activeEngine != EngineId.system) {
        timer.cancel();
        if (identical(_systemProgressTimer, timer)) {
          _systemProgressTimer = null;
        }
        return;
      }

      final duration = _systemEstimatedDuration();
      final position = _systemEstimatedPosition();
      final text = _systemFullText ?? '';
      int? estimatedCharOffset;
      if (!_systemHasNativeProgress && text.isNotEmpty) {
        // No word positions from the engine for this part: estimate them at
        // the language's pace (Chinese is read ~3x slower per character).
        final segment = _systemSegment.isEmpty ? text : _systemSegment;
        final inSegment = SpeechTiming.offsetAt(
          segment,
          _systemSegmentElapsed,
          speed: _systemSpeed,
        );
        estimatedCharOffset = (_systemSegmentBase + inSegment).clamp(
          0,
          text.length - 1,
        );
      }

      state = state.copyWith(
        position: position,
        duration: duration,
        spokenCharOffset: estimatedCharOffset,
        playingContent: state.playingContent,
      );
    });
  }

  bool _voiceModeActive() {
    if (!ref.exists(voiceModeProvider)) return false;
    final voice = ref.read(voiceModeProvider);
    return voice.isActive || voice.phase != VoiceModePhase.idle;
  }

  /// Reads [text] with the phone's TTS through AEC3 (PerfTrack Speak's aec3
  /// path); false when it can't, so the caller uses flutter_tts.
  Future<bool> _speakAec3(String text, int generation) async {
    final pieces = aec3Pieces(text);
    if (pieces.isEmpty) return false;
    _aec3Events ??= _aec3.events.listen(_onAec3Event);
    // flutter_tts on Android doubles its rate, so this matches it.
    final rate = (ref.read(settingsProvider).ttsSpeed * state.playbackSpeed)
        .clamp(0.1, 4.0)
        .toDouble();
    final started = await _aec3.speak(pieces, rate: rate);
    if (_isStopping || generation != _systemSpeakGeneration) {
      if (started) unawaited(_aec3.stop());
      return true;
    }
    if (!started) {
      Log.warning('AEC3 reading unavailable; using the phone voice as usual');
      return false;
    }
    _aec3Pieces = pieces;
    _aec3Generation = generation;
    return true;
  }

  void _onAec3Event(Aec3SpeakerEvent event) {
    final generation = _aec3Generation;
    if (generation < 0 || generation != _systemSpeakGeneration) return;
    if (_isStopping) return;
    _aec3Generation = -1;
    if (event.done) {
      if (_systemStreamNext(generation)) return;
      _finishSystemReading();
      return;
    }
    Log.warning('AEC3 reading failed (${event.error}); the rest as usual');
    final rest = _aec3Pieces
        .skip(event.failedAt.clamp(0, _aec3Pieces.length))
        .join(' ');
    if (rest.trim().isEmpty) {
      _finishSystemReading();
      return;
    }
    unawaited(_flutterTts?.speak(rest));
  }

  /// Starts reading reply [messageId] while it is still arriving (t90):
  /// [appendStream] adds its parts as they become readable, [endStream] says
  /// the reply is complete. The reading stays on (isSpeaking) until the last
  /// part is spoken, so dictation and the wake word wait for all of it.
  void beginStream({required String messageId, String? conversationId}) {
    _stream = _ReadStream(messageId, conversationId);
  }

  /// [text] (already prepared for speech) is read after what came before.
  void appendStream(String messageId, String text) {
    final s = _stream;
    if (s == null || s.messageId != messageId || !s.open) return;
    if (text.trim().isEmpty) return;
    if (!s.started) {
      s.started = true;
      s.chunked = ref.read(settingsProvider).ttsEngine != EngineId.system;
      unawaited(
        speak(
          text,
          messageId: messageId,
          conversationId: s.conversationId,
          streamed: true,
        ),
      );
      return;
    }
    if (s.chunked) {
      // Until the first part's reading is set up, parts wait.
      if (s.ready) {
        _appendChunks(text);
      } else {
        s.queue.add(text);
      }
      return;
    }
    s.queue.add(text);
    if (s.idle) _systemStreamNext(s.generation);
  }

  /// The reply is complete: the reading ends after its last part.
  void endStream(String messageId) {
    final s = _stream;
    if (s == null || s.messageId != messageId) return;
    s.open = false;
    if (!s.started) {
      _stream = null;
      return;
    }
    if (s.chunked) {
      if (_chunkWaiting &&
          _nextPlaylistIndexToAdd >= _chunks.length &&
          _lastEnqueuedChunk >= _chunks.length - 1) {
        _onPlaybackFinished();
      }
      return;
    }
    if (s.idle && s.queue.isEmpty) {
      _stream = null;
      _finishSystemReading();
    }
  }

  /// Whether reply [messageId] is being read as a stream.
  bool isStreaming(String messageId) => _stream?.messageId == messageId;

  /// The reply went on in a new message (a tool round): its text joins the
  /// same reading, and the highlight moves to [to].
  void retargetStream(String from, String to) {
    final s = _stream;
    if (s == null || s.messageId != from || !s.open) return;
    s.messageId = to;
    if (state.playingMessageId == from) {
      state = state.copyWith(playingMessageId: to);
    }
  }

  /// New parts join the last chunk while it isn't being made yet (up to a
  /// chunk's size), so short sentences are made together, not one by one.
  void _appendChunks(String text) {
    for (final piece in _splitText(text)) {
      final last = _chunks.length - 1;
      if (last > _lastEnqueuedChunk &&
          last > _currentChunkIndex &&
          _chunks[last].length + 1 + piece.length <= 250) {
        _chunks[last] = '${_chunks[last]} $piece';
      } else {
        _chunks.add(piece);
      }
    }
    final before = state.playingContent ?? '';
    state = state.copyWith(
      chunks: List.of(_chunks),
      playingContent: before.isEmpty ? text : '$before $text',
      duration: _estimatedTotalDuration(),
    );
    _enqueueNextChunks();
  }

  /// Phone voice, streaming: speak the next part, or wait for one while the
  /// reply is still arriving. False when the reading is over.
  bool _systemStreamNext(int generation) {
    final s = _stream;
    if (s == null || s.chunked || _isStopping) return false;
    if (generation != s.generation) return false;
    if (s.queue.isEmpty) {
      if (s.open) {
        s.idle = true;
        return true;
      }
      _stream = null;
      return false;
    }
    s.idle = false;
    // Parts that piled up are spoken as one utterance (no gaps between).
    final part = s.queue.join(' ');
    s.queue.clear();
    unawaited(_speakSystemPart(part, s));
    return true;
  }

  Future<void> _speakSystemPart(String part, _ReadStream s) async {
    final generation = s.generation;
    final before = _systemFullText ?? '';
    _systemSegmentBase = before.isEmpty ? 0 : before.length + 1;
    _systemSegment = part;
    _systemFullText = before.isEmpty ? part : '$before $part';
    _systemSpeakStart = DateTime.now();
    _systemHasNativeProgress = false;
    state = state.copyWith(
      playingContent: _systemFullText,
      chunks: [_systemFullText!],
      duration: _systemEstimatedDuration(),
    );
    try {
      await _systemTtsConfiguration.applySpeechLanguage(
        _flutterTts!,
        text: part,
        zhVoiceJson: ref.read(settingsProvider).ttsSystemVoiceZh,
      );
      if (_isStopping || generation != _systemSpeakGeneration) return;
      if (s.aec3 && await _speakAec3(part, generation)) return;
      await _flutterTts!.speak(part);
    } catch (e) {
      Log.warning('Reading a part of a streamed reply failed: $e');
      if (_isStopping || generation != _systemSpeakGeneration) return;
      if (!_systemStreamNext(generation)) _finishSystemReading();
    }
  }

  void _finishSystemReading() {
    _resetSystemSeekState();
    state = state.copyWith(
      isSpeaking: false,
      isPaused: false,
      playingContent: null,
      clearPlayingTarget: true,
      resetProgress: true,
      canSeek: false,
      chunks: const [],
      currentChunkIndex: -1,
    );
  }

  void _resetSystemSeekState() {
    _systemSegmentBase = 0;
    _systemSegment = '';
    _systemFullText = null;
    _systemSkippedOffset = Duration.zero;
    _systemSpeakStart = null;
    _systemHasNativeProgress = false;
    _stopSystemProgressTimer();
  }

  void _resetProgress() {
    _chunkDurations.clear();
    _totalDuration = Duration.zero;
    _chunkOffset = Duration.zero;
    _resetSystemSeekState();
  }

  void _deleteChunkFile(int sessionId, int chunkIndex) {
    if (chunkIndex < 0) return;
    Future.microtask(() async {
      try {
        final tempFile = File(
          '${Directory.systemTemp.path}/tts_chunk_${sessionId}_$chunkIndex.wav',
        );
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
      } catch (_) {}
    });
  }

  void _cleanupSessionFiles(int sessionId, int chunkCount) {
    for (var i = 0; i < chunkCount; i++) {
      _deleteChunkFile(sessionId, i);
    }
  }

  void _onPlaybackFinished() {
    if (_isStopping) return;
    if (_currentSessionId != _playbackSessionId) return;
    _stream = null;
    _chunkWaiting = false;
    _saveMessageAudioCache();
    _cleanupSessionFiles(_currentSessionId, _chunks.length);
    _resetProgress();
    state = state.copyWith(
      isSpeaking: false,
      isPaused: false,
      isInitializing: false,
      playingContent: null,
      isPreview: false,
      clearPlayingTarget: true,
      resetProgress: true,
      chunks: const [],
      currentChunkIndex: -1,
      canSeek: false,
      isSeekPending: false,
    );
    // Hand the iOS audio session back to record so a follow-up
    // STT startListening() can capture audio immediately.
    unawaited(_configureAudioSessionForSpeech());
  }

  Future<void> _configureAudioSessionForSpeech() async {
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.speech());
    } catch (e) {
      Log.error('Error configuring audio session for speech: $e');
    }
  }

  List<String> _splitText(String text) {
    if (text.length <= 250) return [text];

    final regex = RegExp(r'(?<=[.!?])\s+');
    final sentences = text.split(regex);

    final List<String> chunks = [];
    String currentChunk = "";

    for (final sentence in sentences) {
      if ((currentChunk.length + sentence.length) > 250 &&
          currentChunk.isNotEmpty) {
        chunks.add(currentChunk.trim());
        currentChunk = "";
      }

      if (sentence.length > 250) {
        final subRegex = RegExp(r'(?<=[,;])\s+');
        final parts = sentence.split(subRegex);
        for (final part in parts) {
          if ((currentChunk.length + part.length) > 250 &&
              currentChunk.isNotEmpty) {
            chunks.add(currentChunk.trim());
            currentChunk = "";
          }
          currentChunk += "$part ";
        }
      } else {
        currentChunk += "$sentence ";
      }
    }

    if (currentChunk.trim().isNotEmpty) {
      chunks.add(currentChunk.trim());
    }

    return chunks;
  }

  Future<void> _initEngine(
    int sessionId,
    EngineId engineId, {
    String? voiceId,
  }) async {
    await _ensureWorker();

    if (_isWorkerInitializing && _initCompleter != null) {
      await _initCompleter!.future.timeout(const Duration(seconds: 30));
    }
    if (!_isActivePlayback(sessionId)) return;

    String modelPath = '';
    String voicesPath = '';
    String tokensPath = '';
    String dataDir = '';
    String lexicon = '';

    switch (engineId) {
      case EngineId.kitten:
        final variant = ref.read(settingsProvider).kittenTtsModelVariant;
        final kittenDl = ref.read(kittenTtsDownloaderProvider);
        final mPath = await kittenDl.getModelPath(variant);
        final vPath = await kittenDl.getVoicesPath(variant);
        final tPath = await kittenDl.getTokensPath(variant);
        final dDir = await kittenDl.getDataDir(variant);
        if (mPath == null || vPath == null || tPath == null) {
          throw StateError(
            'Kitten model files not found for ${variant.name}. Please download them in the Model Manager.',
          );
        }
        modelPath = mPath;
        voicesPath = vPath;
        tokensPath = tPath;
        dataDir = dDir.path;
        break;
      case EngineId.piper:
        final selectedVoiceId =
            voiceId ??
            ref.read(settingsProvider).ttsVoiceId ??
            piperVoices.first.id;
        final requestedVariant = PiperTtsModelVariant.values.firstWhere(
          (v) => v.id == selectedVoiceId,
          orElse: () => PiperTtsModelVariant.enUsLessacMedium,
        );
        final downloader = ref.read(piperTtsDownloaderProvider);
        final downloadedVariants = await downloader.getDownloadedVariants();
        final variant = downloadedVariants.contains(requestedVariant)
            ? requestedVariant
            : downloadedVariants.isNotEmpty
            ? downloadedVariants.first
            : requestedVariant;
        final mPath = await downloader.getModelPath(variant);
        final tPath = await downloader.getTokensPath(variant);
        final dDir = await downloader.getDataDir(variant);
        if (mPath == null || tPath == null) {
          throw StateError(
            'Piper voice files not found for ${variant.displayName}. Please download them in the Model Manager.',
          );
        }
        modelPath = mPath;
        tokensPath = tPath;
        dataDir = dDir.path;
        break;
      default:
        return;
    }
    if (!_isActivePlayback(sessionId)) return;

    if (_currentEngine == engineId &&
        !_isWorkerInitializing &&
        _currentModelPath == modelPath &&
        _currentVoicesPath == voicesPath &&
        _currentTokensPath == tokensPath &&
        _currentDataDir == dataDir &&
        _currentLexicon == lexicon) {
      return;
    }

    _isWorkerInitializing = true;

    try {
      _initCompleter = Completer<void>();
      _workerSendPort!.send(
        TtsInitRequest(
          engineId: engineId,
          modelPath: modelPath,
          voicesPath: voicesPath,
          tokensPath: tokensPath,
          dataDir: dataDir,
          lexicon: lexicon,
        ),
      );

      await _initCompleter!.future.timeout(const Duration(seconds: 30));
      _currentEngine = engineId;
      _currentModelPath = modelPath;
      _currentVoicesPath = voicesPath;
      _currentTokensPath = tokensPath;
      _currentDataDir = dataDir;
      _currentLexicon = lexicon;
    } finally {
      _isWorkerInitializing = false;
    }
  }

  Future<void> speak(
    String text, {
    EngineId? engineId,
    String? voiceId,
    bool isPreview = false,
    String? messageId,
    String? conversationId,
    bool streamed = false,
  }) async {
    if (text.trim().isEmpty) return;
    // A streamed reply's first part (beginStream/appendStream): its text is
    // already prepared, and the stream must outlive the stop below.
    final stream = streamed ? _stream : null;
    if (streamed && stream == null) return;

    final settings = ref.read(settingsProvider);
    if (settings.ttsProcessMarkdown && !streamed) {
      text = TtsTextProcessor.process(text, stripMarkdown: true);
      if (text.trim().isEmpty) return;
    }

    engineId ??= settings.ttsEngine;
    final resolvedEngine = engineId;

    final availableVoices = voicesForEngine(resolvedEngine);
    final resolvedVoiceId =
        voiceId ??
        settings.ttsVoiceId ??
        (availableVoices.isNotEmpty ? availableVoices.first.id : null);

    Future<bool> tryPlayCached() async {
      if (isPreview ||
          messageId == null ||
          _messageAudioCache == null ||
          _messageAudioCache!.messageId != messageId ||
          _messageAudioCache!.text != text ||
          _messageAudioCache!.engine != resolvedEngine ||
          _messageAudioCache!.voice != resolvedVoiceId) {
        return false;
      }
      await _playFromCache(
        isPreview: isPreview,
        messageId: messageId,
        conversationId: conversationId,
        engineId: resolvedEngine,
        text: text,
      );
      return true;
    }

    final requestId = ++_speakRequestId;
    final pendingStop = _stopFuture;
    if (pendingStop != null) await pendingStop;
    if (_isPlayerDisposed || requestId != _speakRequestId) return;
    if (state.isSpeaking) {
      // Ending the previous reading must not end this stream.
      _keepStreamOnStop = streamed;
      try {
        await _stopPlayback();
      } finally {
        _keepStreamOnStop = false;
      }
      await Future.delayed(const Duration(milliseconds: 100));
      if (_isPlayerDisposed || _isStopping || requestId != _speakRequestId) {
        if (stream != null && _stream == stream) _stream = null;
        return;
      }
    }
    if (requestId != _speakRequestId || (streamed && _stream != stream)) {
      return; // stopped meanwhile
    }
    if (streamed) {
      stream!.chunked = resolvedEngine != EngineId.system;
    } else {
      _stream = null; // a reading asked for by hand replaces a stream
    }

    if (!streamed && await tryPlayCached()) return;

    if (resolvedEngine == EngineId.system) {
      final useAec3 =
          _isAndroid &&
          !isPreview &&
          settings.talkOverEngine == 'aec3' &&
          talkOverWanted(
            settings.talkOverMode,
            dictating: ref.read(sttProvider).isListening,
            voiceMode: _voiceModeActive(),
          );
      _currentSessionId++;
      _flutterTts ??= sharedFlutterTts;
      _resetSystemSeekState();
      final speakGeneration = ++_systemSpeakGeneration;
      if (stream != null) {
        stream.generation = speakGeneration;
        stream.aec3 = useAec3;
      }
      _systemFullText = text;
      _systemSegment = text;
      _systemSkippedOffset = Duration.zero;
      _systemSpeakStart = null;
      _systemHasNativeProgress = false;
      final estimatedDuration = _systemEstimatedDuration();
      state = state.copyWith(
        isSpeaking: true,
        isPaused: false,
        isInitializing: false,
        error: null,
        activeEngine: EngineId.system,
        playingContent: text,
        playingMessageId: isPreview ? null : (stream?.messageId ?? messageId),
        playingConversationId: isPreview ? null : conversationId,
        isPreview: isPreview,
        canSeek: false,
        position: Duration.zero,
        duration: estimatedDuration,
        chunks: [text],
        currentChunkIndex: 0,
        spokenCharOffset: 0,
      );
      try {
        await _systemTtsConfiguration.prepare(
          _flutterTts!,
          isAndroid: Platform.isAndroid,
        );
        if (_isStopping || speakGeneration != _systemSpeakGeneration) return;
        await _systemTtsConfiguration.applySpeechLanguage(
          _flutterTts!,
          text: text,
          zhVoiceJson: settings.ttsSystemVoiceZh,
        );
        if (_isStopping || speakGeneration != _systemSpeakGeneration) return;
        await _applySystemSpeechRate();
        _flutterTts!.setStartHandler(() {
          if (_isStopping || speakGeneration != _systemSpeakGeneration) return;
          _systemSpeakStart = DateTime.now();
          // Word positions are per utterance: an engine may report them for
          // one language and not another (t93).
          _systemHasNativeProgress = false;
          _startSystemProgressTimer(speakGeneration);
        });
        _flutterTts!.setProgressHandler((spokenText, start, end, word) {
          if (_isStopping || speakGeneration != _systemSpeakGeneration) return;
          if (text.isEmpty) return;

          if (!_systemHasNativeProgress) {
            Log.info('TTS: the engine reports word positions ($start-$end)');
          }
          _systemHasNativeProgress = true;
          // Streaming: the offset is into the part being spoken.
          final part = _systemSegment.isEmpty ? text : _systemSegment;
          final full = _systemFullText ?? text;
          final offset =
              _systemSegmentBase + start.clamp(0, part.length - 1).toInt();
          final duration = _systemEstimatedDuration();
          final position = Duration(
            microseconds:
                (duration.inMicroseconds *
                        (offset / full.length.clamp(1, 1 << 30)))
                    .round(),
          );
          state = state.copyWith(
            position: position,
            duration: duration,
            spokenCharOffset: offset,
            playingContent: state.playingContent,
          );
        });
        _flutterTts!.setCompletionHandler(() {
          if (_isStopping || speakGeneration != _systemSpeakGeneration) return;
          if (_systemStreamNext(speakGeneration)) return;
          _finishSystemReading();
        });
        _flutterTts!.setErrorHandler((msg) {
          if (_isStopping || speakGeneration != _systemSpeakGeneration) return;
          _resetSystemSeekState();
          state = state.copyWith(
            isSpeaking: false,
            isPaused: false,
            playingContent: null,
            error: msg.toString(),
            clearPlayingTarget: true,
            resetProgress: true,
            canSeek: false,
            chunks: const [],
            currentChunkIndex: -1,
          );
        });
        _flutterTts!.setCancelHandler(() {
          if (_isStopping || speakGeneration != _systemSpeakGeneration) return;
        });
        await _flutterTts!.awaitSpeakCompletion(true);
        if (_isStopping || speakGeneration != _systemSpeakGeneration) return;
        _systemSpeakStart = DateTime.now();
        _startSystemProgressTimer(speakGeneration);
        if (useAec3 && await _speakAec3(text, speakGeneration)) return;
        final result = await _flutterTts!.speak(text);
        if (result == 0 || result == -1) {
          throw StateError('The selected TTS engine could not speak');
        }
      } catch (e) {
        if (_isStopping || speakGeneration != _systemSpeakGeneration) return;
        _resetSystemSeekState();
        state = state.copyWith(
          isSpeaking: false,
          isPaused: false,
          error: 'System TTS unavailable',
          playingContent: null,
          clearPlayingTarget: true,
          resetProgress: true,
          canSeek: false,
          chunks: const [],
          currentChunkIndex: -1,
        );
        rethrow;
      }
      return;
    }

    _resetProgress();
    _chunks = _splitText(text);
    _currentChunkIndex = 0;
    state = state.copyWith(chunks: _chunks, currentChunkIndex: 0);
    if (stream != null) {
      // Parts that arrived while this was being set up.
      stream.ready = true;
      for (final part in stream.queue) {
        _chunks.addAll(_splitText(part));
        text = '$text $part';
      }
      stream.queue.clear();
      state = state.copyWith(chunks: List.of(_chunks));
    }
    _currentVoice = resolvedVoiceId;
    _synthesizedChunks.clear();
    _lastEnqueuedChunk = -1;
    final sessionId = ++_currentSessionId;
    _playbackSessionId = sessionId;

    _isPreview = isPreview;
    _playlistBuffer.clear();
    _nextPlaylistIndexToAdd = 0;
    state = state.copyWith(
      isSpeaking: true,
      isPaused: false,
      isInitializing: true,
      error: null,
      activeEngine: engineId,
      playingContent: text,
      playingMessageId: isPreview ? null : (stream?.messageId ?? messageId),
      playingConversationId: isPreview ? null : conversationId,
      isPreview: isPreview,
      spokenCharOffset: -1,
    );

    try {
      await _player.stop();
      if (!_isActivePlayback(sessionId)) return;
      await _player.clearAudioSources();
      if (!_isActivePlayback(sessionId)) return;
      unawaited(_configureAudioSessionForSpeech());
      await _initEngine(sessionId, resolvedEngine, voiceId: resolvedVoiceId);
      if (!_isActivePlayback(sessionId)) return;
      await _player.setSpeed(state.playbackSpeed);
      if (!_isActivePlayback(sessionId)) return;
      state = state.copyWith(
        isInitializing: false,
        canSeek: false,
        duration: _estimatedTotalDuration(),
      );
      _enqueueNextChunks();
    } catch (error, stackTrace) {
      await _handlePlaybackFailure(sessionId, error, stackTrace);
    }
  }

  bool _isActivePlayback(int sessionId) =>
      !_isPlayerDisposed &&
      !_isStopping &&
      sessionId == _currentSessionId &&
      sessionId == _playbackSessionId &&
      state.isSpeaking;

  Future<void> _handlePlaybackFailure(
    int sessionId,
    Object error,
    StackTrace stackTrace,
  ) async {
    if (!_isActivePlayback(sessionId)) return;
    Log.warning('TTS playback failed: $error\n$stackTrace');
    await _stopPlayback(error: error.toString());
  }

  Future<void> _playAudio(int sessionId) async {
    try {
      await _player.play();
    } catch (error, stackTrace) {
      await _handlePlaybackFailure(sessionId, error, stackTrace);
    }
  }

  Future<void> _addChunkToPlaylist(
    int sessionId,
    int chunkIndex,
    Uint8List wavBytes,
  ) async {
    if (!_isActivePlayback(sessionId) || chunkIndex >= _chunks.length) return;

    final tempDir = Directory.systemTemp;
    final tempFile = File(
      '${tempDir.path}/tts_chunk_${sessionId}_$chunkIndex.wav',
    );
    try {
      await tempFile.writeAsBytes(wavBytes);
    } finally {
      if (!_isActivePlayback(sessionId)) {
        _deleteChunkFile(sessionId, chunkIndex);
      }
    }
    if (!_isActivePlayback(sessionId)) return;

    final source = AudioSource.file(
      tempFile.path,
      tag: MediaItem(
        id: 'tts_chunk_${sessionId}_$chunkIndex',
        album: _isPreview ? 'Voice Preview' : 'LocalMind TTS',
        title: _chunks[chunkIndex],
        artist: _currentEngine == EngineId.kitten ? 'Kitten TTS' : 'Piper TTS',
      ),
    );

    _playlistBuffer[chunkIndex] = source;
    while (_playlistBuffer.containsKey(_nextPlaylistIndexToAdd)) {
      final indexBeingAdded = _nextPlaylistIndexToAdd;
      final src = _playlistBuffer.remove(indexBeingAdded)!;
      if (indexBeingAdded == 0) {
        await _player.setAudioSources([src]);
        if (!_isActivePlayback(sessionId)) return;
        await _player.setSpeed(state.playbackSpeed);
      } else {
        await _player.addAudioSource(src);
      }
      if (!_isActivePlayback(sessionId)) return;

      _nextPlaylistIndexToAdd++;

      if (_chunkWaiting && indexBeingAdded > 0) {
        // The player had played everything: on to the new part.
        _chunkWaiting = false;
        await _player.seek(Duration.zero, index: indexBeingAdded);
        if (!_isActivePlayback(sessionId)) return;
        if (!state.isPaused) unawaited(_playAudio(sessionId));
      }

      final streamOpen = _stream?.open ?? false;
      if (_nextPlaylistIndexToAdd >= _chunks.length && !streamOpen) {
        state = state.copyWith(isInitializing: false, canSeek: true);
        _saveMessageAudioCache();
      } else {
        state = state.copyWith(isInitializing: false);
      }
      if (indexBeingAdded == 0 &&
          _isActivePlayback(sessionId) &&
          !state.isPaused) {
        unawaited(_playAudio(sessionId));
      }
    }
  }

  void _enqueueChunk(int chunkIndex) {
    if (_workerSendPort == null || _currentEngine == null) return;
    if (chunkIndex >= _chunks.length) return;

    final settings = ref.read(settingsProvider);
    final availableVoices = voicesForEngine(_currentEngine!);
    final voiceId =
        _currentVoice ??
        settings.ttsVoiceId ??
        (availableVoices.isNotEmpty ? availableVoices.first.id : null);

    while (_lastEnqueuedChunk < chunkIndex) {
      _lastEnqueuedChunk++;
      final index = _lastEnqueuedChunk;
      Log.debug('Enqueuing synthesis for chunk $index');
      _workerSendPort!.send(
        TtsSynthesizeRequest(
          text: _chunks[index],
          voiceId: voiceId ?? '',
          speed: settings.ttsSpeed,
          chunkIndex: index,
          sessionId: _currentSessionId,
        ),
      );
    }
  }

  Future<void> _ensurePlaylistThrough(int sessionId, int targetIndex) async {
    if (targetIndex < 0 || targetIndex >= _chunks.length) return;
    _enqueueChunk(targetIndex);

    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (_isActivePlayback(sessionId) &&
        _nextPlaylistIndexToAdd <= targetIndex &&
        DateTime.now().isBefore(deadline)) {
      await Future.delayed(const Duration(milliseconds: 50));
      if (!_isActivePlayback(sessionId)) return;
      if (_lastEnqueuedChunk < targetIndex) {
        _enqueueChunk(targetIndex);
      }
    }
  }

  int _chunkIndexForPosition(Duration target) {
    var accumulated = Duration.zero;
    for (var i = 0; i < _chunks.length; i++) {
      final chunkDuration = _chunkDurations[i] ?? _averageChunkDuration();
      if (accumulated + chunkDuration > target) return i;
      accumulated += chunkDuration;
    }
    return _chunks.isEmpty ? 0 : _chunks.length - 1;
  }

  Future<void> seekTo(Duration target) async {
    if (!state.isSpeaking ||
        state.isPreview ||
        state.activeEngine == EngineId.system) {
      return;
    }

    final sessionId = _currentSessionId;
    state = state.copyWith(isSeekPending: true);
    try {
      final maxDuration = _estimatedTotalDuration();
      if (maxDuration <= Duration.zero) return;

      var clamped = target;
      if (clamped.isNegative) clamped = Duration.zero;
      if (clamped > maxDuration) clamped = maxDuration;

      final targetChunk = _chunkIndexForPosition(clamped);
      await _ensurePlaylistThrough(sessionId, targetChunk);
      if (!_isActivePlayback(sessionId)) return;

      var chunkStart = Duration.zero;
      for (var i = 0; i < targetChunk; i++) {
        chunkStart += _chunkDurations[i] ?? _averageChunkDuration();
      }
      final localPosition = clamped - chunkStart;

      if (_player.currentIndex != targetChunk) {
        await _player.seek(Duration.zero, index: targetChunk);
        if (!_isActivePlayback(sessionId)) return;
      }
      if (localPosition > Duration.zero) {
        await _player.seek(localPosition);
      } else {
        await _player.seek(Duration.zero);
      }
      if (!_isActivePlayback(sessionId)) return;
      _currentChunkIndex = targetChunk;
      state = state.copyWith(currentChunkIndex: targetChunk);
      _updateChunkOffset();
      _updatePlaybackProgress();
    } catch (error, stackTrace) {
      await _handlePlaybackFailure(sessionId, error, stackTrace);
    } finally {
      if (_isActivePlayback(sessionId)) {
        state = state.copyWith(isSeekPending: false);
      }
    }
  }

  Future<void> skipForward() async {
    if (state.activeEngine == EngineId.system) return;
    if (!state.isSpeaking && !state.isPaused) return;
    final skip = Duration(seconds: ref.read(settingsProvider).ttsSkipSeconds);
    await seekTo(_computeGlobalPosition() + skip);
  }

  Future<void> skipBackward() async {
    if (state.activeEngine == EngineId.system) return;
    if (!state.isSpeaking && !state.isPaused) return;
    final skip = Duration(seconds: ref.read(settingsProvider).ttsSkipSeconds);
    await seekTo(_computeGlobalPosition() - skip);
  }

  void _enqueueNextChunks() {
    if (_workerSendPort == null || _currentEngine == null) return;

    final settings = ref.read(settingsProvider);
    final availableVoices = voicesForEngine(_currentEngine!);
    final voiceId =
        _currentVoice ??
        settings.ttsVoiceId ??
        (availableVoices.isNotEmpty ? availableVoices.first.id : null);

    while (_lastEnqueuedChunk < _chunks.length - 1 &&
        _lastEnqueuedChunk < _currentChunkIndex + _lookAheadCount) {
      _lastEnqueuedChunk++;
      final chunkIndex = _lastEnqueuedChunk;
      final text = _chunks[chunkIndex];

      Log.debug('Enqueuing synthesis for chunk $chunkIndex');
      _workerSendPort!.send(
        TtsSynthesizeRequest(
          text: text,
          voiceId: voiceId ?? '',
          speed: settings.ttsSpeed,
          chunkIndex: chunkIndex,
          sessionId: _currentSessionId,
        ),
      );
    }
  }

  void pause() {
    if (state.isPaused || !state.isSpeaking) return;
    if (state.activeEngine == EngineId.system) {
      if (_aec3Generation >= 0) {
        _aec3Generation = -1;
        unawaited(_aec3.stop());
      }
      _flutterTts?.pause();
    } else {
      _player.pause();
    }
    state = state.copyWith(isPaused: true);
  }

  void resume() {
    if (!state.isPaused) return;
    if (state.activeEngine == EngineId.system) {
      unawaited(
        _flutterTts?.speak(_systemFullText ?? state.playingContent ?? ''),
      );
    } else if (_nextPlaylistIndexToAdd > 0 && !_isStopping) {
      unawaited(_playAudio(_currentSessionId));
    }
    state = state.copyWith(isPaused: false);
  }

  void togglePauseResume() {
    if (state.isPaused) {
      resume();
    } else if (state.isSpeaking) {
      pause();
    }
  }

  Future<void> stop() {
    _speakRequestId++;
    return _stopPlayback();
  }

  void _stopForBackground() {
    if (!state.isSpeaking || _isStopping) return;
    if (_voiceModeActive()) return;
    unawaited(stop());
  }

  Future<void> _stopPlayback({String? error}) =>
      _stopFuture ??= _stop(error).whenComplete(() {
        _isStopping = false;
        _stopFuture = null;
      });

  Future<void> _stop(String? error) async {
    _isStopping = true;
    if (!_keepStreamOnStop) _stream = null;
    _chunkWaiting = false;
    _systemSpeakGeneration++;
    final sessionId = _currentSessionId++;
    if (_isPlayerDisposed) return;
    try {
      await _player.stop();
      await _player.clearAudioSources();
    } catch (_) {}
    if (_aec3Generation >= 0) {
      _aec3Generation = -1;
      await _aec3.stop();
    }
    try {
      await _flutterTts?.stop();
    } catch (error) {
      Log.warning('Could not stop system TTS: $error');
    }
    _cleanupSessionFiles(sessionId, _chunks.length);
    if (_isPlayerDisposed) return;
    _resetProgress();
    state = state.copyWith(
      isSpeaking: false,
      isPaused: false,
      isInitializing: false,
      error: error,
      playingContent: null,
      isPreview: false,
      clearPlayingTarget: true,
      resetProgress: true,
      chunks: const [],
      currentChunkIndex: -1,
      canSeek: false,
      isSeekPending: false,
    );
    unawaited(_configureAudioSessionForSpeech());
  }

  Future<void> setPlaybackSpeed(double speed) async {
    if (!playbackSpeedOptions.contains(speed)) return;
    state = state.copyWith(playbackSpeed: speed);
    if (state.activeEngine == EngineId.system) {
      await _applySystemSpeechRate();
      return;
    }
    if (!state.isSpeaking && !state.isPaused) return;
    try {
      await _player.setSpeed(speed);
    } catch (e) {
      Log.error('Failed to set playback speed: $e');
    }
  }

  void cyclePlaybackSpeed() {
    final options = playbackSpeedOptions;
    final currentIndex = options.indexOf(state.playbackSpeed);
    final nextIndex = currentIndex < 0
        ? 2
        : (currentIndex + 1) % options.length;
    unawaited(setPlaybackSpeed(options[nextIndex]));
  }

  Future<void> _applySystemSpeechRate() async {
    if (_flutterTts == null) return;
    final settings = ref.read(settingsProvider);
    await _flutterTts!.setSpeechRate(
      (settings.ttsSpeed * state.playbackSpeed * 0.5).clamp(0.0, 1.0),
    );
  }

  Future<void> _playFromCache({
    required bool isPreview,
    required String messageId,
    required String? conversationId,
    required EngineId engineId,
    required String text,
  }) async {
    final cache = _messageAudioCache!;
    _resetProgress();
    _chunks = List<String>.from(cache.chunks);
    _currentChunkIndex = 0;
    state = state.copyWith(chunks: _chunks, currentChunkIndex: 0);
    _currentVoice = cache.voice;
    _synthesizedChunks.clear();
    _synthesizedChunks.addAll(cache.synthesizedChunks);
    _chunkDurations.clear();
    _chunkDurations.addAll(cache.chunkDurations);
    _totalDuration = Duration.zero;
    for (final duration in _chunkDurations.values) {
      _totalDuration += duration;
    }
    _lastEnqueuedChunk = _chunks.length - 1;
    final sessionId = ++_currentSessionId;
    _playbackSessionId = sessionId;
    _isPreview = isPreview;
    _playlistBuffer.clear();
    _nextPlaylistIndexToAdd = 0;
    state = state.copyWith(
      isSpeaking: true,
      isPaused: false,
      isInitializing: true,
      error: null,
      activeEngine: engineId,
      playingContent: text,
      playingMessageId: messageId,
      playingConversationId: conversationId,
      isPreview: isPreview,
      duration: _totalDuration,
    );

    try {
      await _player.stop();
      if (!_isActivePlayback(sessionId)) return;
      for (var i = 0; i < _chunks.length; i++) {
        await _addChunkToPlaylist(sessionId, i, cache.synthesizedChunks[i]!);
        if (!_isActivePlayback(sessionId)) return;
      }
    } catch (error, stackTrace) {
      await _handlePlaybackFailure(sessionId, error, stackTrace);
    }
  }

  void _saveMessageAudioCache() {
    final messageId = state.playingMessageId;
    final text = state.playingContent;
    if (state.isPreview || messageId == null || text == null) return;
    if (_chunks.isEmpty) return;

    final settings = ref.read(settingsProvider);
    final availableVoices = voicesForEngine(
      state.activeEngine ?? _currentEngine ?? EngineId.kitten,
    );
    final resolvedVoice =
        _currentVoice ??
        settings.ttsVoiceId ??
        (availableVoices.isNotEmpty ? availableVoices.first.id : null);

    for (var i = 0; i < _chunks.length; i++) {
      final bytes = _synthesizedChunks[i];
      if (bytes == null || bytes.isEmpty) return;
    }

    _messageAudioCache = _MessageAudioCache(
      messageId: messageId,
      text: text,
      engine: state.activeEngine ?? _currentEngine ?? EngineId.kitten,
      voice: resolvedVoice,
      chunks: List<String>.from(_chunks),
      synthesizedChunks: Map<int, Uint8List>.from(_synthesizedChunks),
      chunkDurations: Map<int, Duration>.from(_chunkDurations),
    );
  }

  Future<bool> downloadCurrentAudio() async {
    if (state.activeEngine == EngineId.system || state.isPreview) {
      return false;
    }
    if (!state.isSpeaking && !state.isPaused) return false;

    try {
      final wavFiles = <Uint8List>[];
      for (var i = 0; i < _chunks.length; i++) {
        final cached = _synthesizedChunks[i];
        if (cached != null && cached.isNotEmpty) {
          wavFiles.add(cached);
          continue;
        }
        final tempFile = File(
          '${Directory.systemTemp.path}/tts_chunk_${_currentSessionId}_$i.wav',
        );
        if (tempFile.existsSync()) {
          wavFiles.add(await tempFile.readAsBytes());
        }
      }

      if (wavFiles.isEmpty) return false;

      final merged = mergeWavFiles(wavFiles);
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final saved = await SafeFilePicker.saveFile(
        dialogTitle: 'Save TTS audio',
        fileName: 'localmind_tts_$timestamp.wav',
        type: FileType.custom,
        allowedExtensions: const ['wav'],
        bytes: merged,
      );
      return saved != null;
    } catch (e, st) {
      Log.warning('Failed to download TTS audio: $e\n$st');
      return false;
    }
  }

  Future<void> previewVoice(Voice voice) async {
    await speak(
      ttsPreviewSample,
      engineId: voice.engine,
      voiceId: voice.id,
      isPreview: true,
    );
  }
}

const ttsPreviewSample = "Hello, this is a preview of the selected voice";

class _MessageAudioCache {
  const _MessageAudioCache({
    required this.messageId,
    required this.text,
    required this.engine,
    required this.voice,
    required this.chunks,
    required this.synthesizedChunks,
    required this.chunkDurations,
  });

  final String messageId;
  final String text;
  final EngineId engine;
  final String? voice;
  final List<String> chunks;
  final Map<int, Uint8List> synthesizedChunks;
  final Map<int, Duration> chunkDurations;
}

/// A reply read while it is still arriving (t90).
class _ReadStream {
  _ReadStream(this.messageId, this.conversationId);

  /// The message being read; a tool round's next message takes over.
  String messageId;
  final String? conversationId;

  /// More parts may come.
  bool open = true;

  /// The first part is being read.
  bool started = false;

  /// Piper/Kitten (parts join the playlist) rather than the phone voice
  /// (parts are spoken one after another).
  bool chunked = false;

  /// Phone voice: through AEC3 (talk-over).
  bool aec3 = false;

  /// Piper/Kitten: the first part's reading is set up; later parts join it.
  bool ready = false;

  /// Phone voice: the reading's generation, the parts not yet spoken, and
  /// whether it's waiting for the next part.
  int generation = -1;
  final queue = <String>[];
  bool idle = false;
}
