import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logger/app_logger.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// The app's one owner of the wakelock. wakelock_plus is a single global
/// switch, so everyone who wants the screen on registers a named holder and
/// the switch is only turned off when the last one leaves — otherwise the
/// end of a reply or a model download would turn the screen off mid-chat.
class ScreenKeepAwake {
  ScreenKeepAwake({Future<void> Function(bool)? apply})
    : _apply = apply ?? _wakelock;

  /// The instance the real services share (the background chat service and
  /// the model downloaders are built outside the provider tree).
  static final ScreenKeepAwake shared = ScreenKeepAwake();

  static Future<void> _wakelock(bool on) =>
      on ? WakelockPlus.enable() : WakelockPlus.disable();

  final Future<void> Function(bool) _apply;
  final Set<String> _holders = {};

  Future<void> acquire(String holder) async {
    final first = _holders.isEmpty;
    _holders.add(holder);
    if (first) await _set(true);
  }

  Future<void> release(String holder) async {
    if (!_holders.remove(holder)) return;
    if (_holders.isEmpty) await _set(false);
  }

  /// Callers don't await this (the chat screen): a platform error must not
  /// become an uncaught error, which shows the crash screen.
  Future<void> _set(bool on) async {
    try {
      await _apply(on);
    } catch (e) {
      Log.warning(
        'Could not ${on ? 'keep' : 'stop keeping'} the screen on: $e',
      );
    }
  }
}

final screenKeepAwakeProvider = Provider<ScreenKeepAwake>(
  (ref) => ScreenKeepAwake.shared,
);
