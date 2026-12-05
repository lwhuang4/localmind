import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Characters per token for each server and model, learnt from the token
/// counts (`usage`) at the end of earlier replies. The live tok/s counts
/// streamed text with it, so it doesn't depend on how a server splits its
/// stream: llama.cpp sends one token per delta, TensorFold one delta per
/// decode round (2–6 tokens), and either may change.
class TokenRateCalibration {
  TokenRateCalibration([this._prefs]) {
    final raw = _prefs?.getString(prefsKey);
    if (raw == null) return;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      for (final entry in map.entries) {
        final value = (entry.value as num).toDouble();
        if (value > 0) _charsPerToken[entry.key] = value;
      }
    } catch (_) {
      _charsPerToken.clear();
    }
  }

  static const prefsKey = 'tokenRateCharsPerToken';

  /// Until a server's usage has been seen: code and thinking run about
  /// 2–3 characters a token, prose about 4.
  static const defaultCharsPerToken = 3.0;

  /// Weight of the newest reply in the running average.
  static const _newWeight = 0.5;

  final SharedPreferences? _prefs;
  final _charsPerToken = <String, double>{};

  static String keyFor(String serverId, String? modelId) =>
      '$serverId|${modelId ?? ''}';

  double charsPerToken(String key) =>
      _charsPerToken[key] ?? defaultCharsPerToken;

  /// Learns from a finished reply: [tokens] from the server's usage and
  /// the [chars] it streamed (answer and thinking).
  void record(String key, {required int tokens, required int chars}) {
    if (tokens <= 0 || chars <= 0) return;
    final sample = chars / tokens;
    final old = _charsPerToken[key];
    _charsPerToken[key] = old == null
        ? sample
        : old * (1 - _newWeight) + sample * _newWeight;
    _prefs?.setString(prefsKey, jsonEncode(_charsPerToken));
  }

  /// Tokens in [chars] streamed characters from [key]'s server and model.
  int estimate(String key, int chars) =>
      chars <= 0 ? 0 : (chars / charsPerToken(key)).round();
}
