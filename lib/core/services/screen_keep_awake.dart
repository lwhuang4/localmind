import 'package:flutter_riverpod/flutter_riverpod.dart';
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
    if (first) await _apply(true);
  }

  Future<void> release(String holder) async {
    if (!_holders.remove(holder)) return;
    if (_holders.isEmpty) await _apply(false);
  }
}

final screenKeepAwakeProvider = Provider<ScreenKeepAwake>(
  (ref) => ScreenKeepAwake.shared,
);
