import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:audioplayers_platform_interface/audioplayers_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/stt/utils/chime.dart';

/// How the fake phone plays the chime.
enum _Phone { plays, neverCompletes, refusesSource, errorEvent }

class _FakePlatform implements AudioplayersPlatformInterface {
  _FakePlatform(this.phone);
  final _Phone phone;
  final _events = <String, StreamController<AudioEvent>>{};

  @override
  Future<void> create(String playerId) async =>
      _events[playerId] = StreamController<AudioEvent>.broadcast();

  @override
  Stream<AudioEvent> getEventStream(String playerId) =>
      _events[playerId]!.stream;

  @override
  Future<void> setSourceBytes(
    String playerId,
    Uint8List bytes, {
    String? mimeType,
  }) async {
    final events = _events[playerId]!;
    switch (phone) {
      case _Phone.refusesSource:
        throw PlatformException(code: 'AndroidAudioError');
      case _Phone.errorEvent:
        scheduleMicrotask(
          () => events.addError(PlatformException(code: 'AndroidAudioError')),
        );
      case _Phone.plays:
      case _Phone.neverCompletes:
        scheduleMicrotask(
          () => events.add(
            const AudioEvent(
              eventType: AudioEventType.prepared,
              isPrepared: true,
            ),
          ),
        );
    }
  }

  @override
  Future<void> resume(String playerId) async {
    if (phone != _Phone.plays) return;
    Timer(
      const Duration(milliseconds: 200),
      () => _events[playerId]!.add(
        const AudioEvent(eventType: AudioEventType.complete),
      ),
    );
  }

  @override
  Future<void> dispose(String playerId) async => _events[playerId]?.close();

  @override
  Future<int?> getCurrentPosition(String playerId) async => null;

  @override
  Future<int?> getDuration(String playerId) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _Global implements GlobalAudioplayersPlatformInterface {
  @override
  Stream<GlobalAudioEvent> getGlobalEventStream() => const Stream.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    GlobalAudioplayersPlatformInterface.instance = _Global();
    AudioPlayer.preparationTimeout = const Duration(milliseconds: 500);
  });

  for (final phone in _Phone.values) {
    test('chime ($phone): no uncaught error, never hangs '
        '(the 20:58 wake-word crash was "Bad state: No element")', () async {
      AudioplayersPlatformInterface.instance = _FakePlatform(phone);
      final uncaught = <Object>[];
      await runZonedGuarded(() async {
        try {
          await playChime().timeout(const Duration(seconds: 3));
        } on TimeoutException {
          rethrow;
        } catch (_) {
          // The wake controller catches a chime that fails.
        }
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }, (error, _) => uncaught.add(error));
      expect(uncaught, isEmpty);
    });
  }
}
