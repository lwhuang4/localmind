import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../../features/stt/talk_over/speech_meter.dart';

/// The microphone as 20 ms frames of 16 kHz PCM16 (MicPcm.kt). [mode]:
/// 'plain' (the wake word), 'built-in' (the phone's echo canceller) or
/// 'aec3' (cleaned with the reading's AEC3 session). [onStart] gets whether
/// echo cancelling is really on and whether the output is Bluetooth.
Stream<Int16List> micPcmFrames(
  String mode, {
  void Function(bool aec, bool bluetooth)? onStart,
}) => const EventChannel('localmind/mic_pcm')
    .receiveBroadcastStream({'mode': mode})
    .where((event) {
      if (event is Map) {
        onStart?.call(event['aec'] == true, event['bt'] == true);
        return false;
      }
      return event is Uint8List;
    })
    .map((event) => pcm16(event as Uint8List));

/// A finished or failed AEC3 reading: [failedAt] = the piece it stopped at.
class Aec3SpeakerEvent {
  const Aec3SpeakerEvent({this.error, this.failedAt = -1});
  final String? error;
  final int failedAt;
  bool get done => error == null;
}

/// The phone's TTS played with the reading fed to AEC3 (Aec3Speaker.kt).
class Aec3SpeakerChannel {
  static const _methods = MethodChannel('localmind/aec3_speaker');
  static const _events = EventChannel('localmind/aec3_speaker/events');

  Stream<Aec3SpeakerEvent>? _stream;

  /// Done / error events; listen before [speak].
  Stream<Aec3SpeakerEvent> get events =>
      _stream ??= _events.receiveBroadcastStream().map((event) {
        final map = event as Map;
        return map['type'] == 'done'
            ? const Aec3SpeakerEvent()
            : Aec3SpeakerEvent(
                error: '${map['error']}',
                failedAt: (map['at'] as num?)?.toInt() ?? 0,
              );
      });

  Future<bool> available() async {
    try {
      return await _methods.invokeMethod<bool>('available') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Starts reading [pieces] at Android speech [rate] (1.0 = normal); false
  /// when AEC3 or the TTS engine isn't available.
  Future<bool> speak(List<String> pieces, {required double rate}) async {
    try {
      return await _methods.invokeMethod<bool>('speak', {
            'pieces': pieces,
            'rate': rate,
          }) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> stop() async {
    try {
      await _methods.invokeMethod<void>('stop');
    } on PlatformException {
      // Nothing to stop.
    } on MissingPluginException {
      // Not on Android.
    }
  }
}

/// [text] in sentence-sized pieces of at most [maxChars] (one TTS
/// synthesizeToFile each).
List<String> aec3Pieces(String text, {int maxChars = 300}) {
  final sentences = RegExp(
    r'[^.!?。！？\n]+[.!?。！？]*\s*',
  ).allMatches(text).map((m) => m.group(0)!.trim()).where((s) => s.isNotEmpty);
  final pieces = <String>[];
  var current = '';
  void add(String s) {
    if (current.isEmpty) {
      current = s;
    } else if (current.length + 1 + s.length <= maxChars) {
      current = '$current $s';
    } else {
      pieces.add(current);
      current = s;
    }
  }

  for (final sentence in sentences) {
    var s = sentence;
    while (s.length > maxChars) {
      var cut = s.lastIndexOf(' ', maxChars);
      if (cut <= 0) cut = maxChars;
      add(s.substring(0, cut).trim());
      s = s.substring(cut).trim();
    }
    if (s.isNotEmpty) add(s);
  }
  if (current.isNotEmpty) pieces.add(current);
  return pieces;
}
