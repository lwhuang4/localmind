/// Custom wake phrases for the sherpa-onnx keyword spotter: the model wants
/// each phrase as SentencePiece pieces (`▁HE Y ▁MIN D`), so this file holds a
/// small SentencePiece encoder (pieces + scores from the model's bpe.model,
/// a unigram model, exported to assets/models/kws/bpe.vocab) and the checks
/// that keep a phrase usable.
library;

/// The model's SentencePiece pieces and their scores (log probabilities).
class BpeVocab {
  BpeVocab(this.scores, this.ids);

  /// `piece<TAB>score` per line, in id order (the file SentencePiece's
  /// `spm_export_vocab` writes).
  factory BpeVocab.parse(String text) {
    final scores = <String, double>{};
    final ids = <String, int>{};
    var id = 0;
    for (final line in text.split('\n')) {
      if (line.isEmpty) continue;
      final tab = line.indexOf('\t');
      if (tab <= 0) continue;
      final piece = line.substring(0, tab);
      scores[piece] = double.tryParse(line.substring(tab + 1)) ?? 0;
      ids[piece] = id++;
    }
    return BpeVocab(scores, ids);
  }

  final Map<String, double> scores;

  /// Piece → id (its rank: the lower, the more frequent).
  final Map<String, int> ids;

  static const unknown = '<unk>';
  static const _control = {'<blk>', '<sos/eos>', '<unk>'};

  bool has(String piece) =>
      scores.containsKey(piece) && !_control.contains(piece);
}

/// SentencePiece encoding as the model's bpe.model does it (a unigram
/// model): each word becomes "▁WORD" and is split into the pieces whose
/// scores (log probabilities) add up highest (Viterbi). A character no piece
/// covers becomes `<unk>`.
List<String> bpeEncode(String text, BpeVocab vocab) {
  final unkScore = vocab.scores.values.reduce((a, b) => a < b ? a : b) - 10;
  final maxLen = vocab.scores.keys.fold(
    0,
    (m, p) => p.length > m ? p.length : m,
  );
  final out = <String>[];
  for (final word in text.trim().split(RegExp(r'\s+'))) {
    if (word.isEmpty) continue;
    final w = '▁$word';
    final best = List<double>.filled(w.length + 1, double.negativeInfinity);
    final from = List<int>.filled(w.length + 1, -1);
    final piece = List<String?>.filled(w.length + 1, null);
    best[0] = 0;
    for (var end = 1; end <= w.length; end++) {
      for (var start = end - 1; start >= 0 && end - start <= maxLen; start--) {
        if (best[start] == double.negativeInfinity) continue;
        final sub = w.substring(start, end);
        double? score = vocab.has(sub) ? vocab.scores[sub] : null;
        if (score == null && end - start == 1) score = unkScore;
        if (score == null) continue;
        final total = best[start] + score;
        if (total > best[end]) {
          best[end] = total;
          from[end] = start;
          piece[end] = vocab.has(sub) ? sub : BpeVocab.unknown;
        }
      }
    }
    final pieces = <String>[];
    for (var end = w.length; end > 0; end = from[end]) {
      pieces.add(piece[end]!);
    }
    out.addAll(pieces.reversed);
  }
  return out;
}

/// A wake phrase as the spotter needs it, or why it can't be used.
class WakePhraseCheck {
  const WakePhraseCheck._(this.phrase, this.tokens, this.error);

  /// The phrase as typed, tidied (lower case, single spaces).
  final String phrase;
  final List<String> tokens;

  /// Null when the phrase is fine; otherwise a message for the user.
  final String? error;

  bool get ok => error == null;
}

/// Phrases other assistants or LocalMind itself already use, and words
/// said all the time.
const _takenPhrases = {
  'ok',
  'okay',
  'hey',
  'hi',
  'hello',
  'yes',
  'no',
  'stop',
  'thanks',
  'thank you',
  'send it',
  'stop listening',
  'clear all',
  'clear everything',
  'hey google',
  'ok google',
  'okay google',
  'hey siri',
  'alexa',
  'hey bixby',
  'hi bixby',
  'hey alexa',
  'hey cortana',
};

/// Fewest BPE pieces in a phrase ("hey mind" has 4); shorter ones wake
/// LocalMind by mistake.
const minWakeTokens = 4;

/// Most pieces in a phrase (a long phrase is hard to say the same way).
const maxWakeTokens = 12;

/// Checks [input] and turns it into BPE pieces with [vocab].
WakePhraseCheck checkWakePhrase(String input, BpeVocab vocab) {
  final phrase = input.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  WakePhraseCheck fail(String why) => WakePhraseCheck._(phrase, const [], why);
  if (phrase.isEmpty) return fail('Type a wake phrase, like "hey mind".');
  if (!RegExp(r"^[a-z' ]+$").hasMatch(phrase)) {
    return fail('Use English letters only (a to z), like "hey mind".');
  }
  final words = phrase.split(' ');
  if (words.length > 5) return fail('Use at most 5 words.');
  if (_takenPhrases.contains(phrase)) {
    return fail('"$phrase" is said too often or wakes another assistant.');
  }
  final tokens = bpeEncode(phrase.toUpperCase(), vocab);
  if (tokens.contains(BpeVocab.unknown)) {
    return fail('"$phrase" has sounds the wake model doesn\'t know.');
  }
  // Only everyday whole words ("and the", "you know") would fire all day.
  final common = tokens.every(
    (t) => t.startsWith('▁') && (vocab.ids[t] ?? 9999) < 150,
  );
  if (common) return fail('"$phrase" is too common: pick a rarer word.');
  if (tokens.length < minWakeTokens) {
    return fail(
      '"$phrase" is too short: use two words or more, like "hey mind".',
    );
  }
  if (tokens.length > maxWakeTokens) return fail('"$phrase" is too long.');
  return WakePhraseCheck._(phrase, tokens, null);
}

/// One line of the spotter's keywords: "▁HE Y ▁MIN D @hey_mind".
String wakeKeywordLine(WakePhraseCheck check) {
  assert(check.ok);
  return '${check.tokens.join(' ')} @${check.phrase.replaceAll(' ', '_')}';
}

/// Sensitivity → the spotter's keyword threshold (PerfTrack SherpaWake.java:
/// low 0.40, normal 0.25, high 0.15; lower = wakes more easily).
double wakeThreshold(String sensitivity) => switch (sensitivity) {
  'low' => 0.40,
  'high' => 0.15,
  _ => 0.25,
};
