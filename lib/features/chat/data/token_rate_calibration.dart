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

  /// Until any model on a server has finished a reply: the middle of what
  /// Qwen4 (llama.cpp) and Qwen3.8 Flash Next (TensorFold) measured on AXN,
  /// 2.05–2.8 characters a token for code and thinking. Prose runs higher
  /// (about 4), so a first prose reply reads high until it is learnt.
  static const defaultCharsPerToken = 2.4;

  /// Weight of the newest reply in the running average.
  static const _newWeight = 0.5;

  final SharedPreferences? _prefs;
  final _charsPerToken = <String, double>{};

  static String keyFor(String serverId, String? modelId) =>
      '$serverId|${modelId ?? ''}';

  /// The learnt value for [key]; for a model not seen yet, the average of
  /// the server's other models, then [defaultCharsPerToken].
  double charsPerToken(String key) {
    final known = _charsPerToken[key];
    if (known != null) return known;
    final server = key.substring(0, key.indexOf('|') + 1);
    final siblings = [
      for (final entry in _charsPerToken.entries)
        if (entry.key.startsWith(server)) entry.value,
    ];
    if (siblings.isEmpty) return defaultCharsPerToken;
    return siblings.reduce((a, b) => a + b) / siblings.length;
  }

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
