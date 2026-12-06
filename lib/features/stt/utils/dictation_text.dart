import 'package:flutter/services.dart';

/// Spoken punctuation, as PerfTrack's dictation: whole words only (not
/// inside hyphenated words), longest phrases first.
final List<(RegExp, String)> _spokenMarks = [
  (_word('new paragraph'), '\n\n'),
  (_word('new line'), '\n'),
  (_word('question mark'), '? '),
  (_word('exclamation (?:mark|point)'), '! '),
  (_word('(?:full stop|period)'), '. '),
  (_word('comma'), ', '),
  (_word('colon'), ': '),
];

RegExp _word(String phrase) =>
    RegExp('[ \\t]*(?<![\\w-])$phrase(?![\\w-])[ \\t]*', caseSensitive: false);

/// [text] with spoken punctuation turned into marks: "hello comma world new
/// line ok period" → "hello, world\nOk." Capitalises after `.?!` and new lines.
String applySpokenPunctuation(String text) {
  var s = text;
  for (final (pattern, mark) in _spokenMarks) {
    s = s.replaceAll(pattern, mark);
  }
  s = s.replaceAll(RegExp(r'[ \t]+\n'), '\n');
  s = s.replaceAll(RegExp(r'\n[ \t]+'), '\n');
  s = s.replaceAll(RegExp(r'[ \t]{2,}'), ' ');
  s = s.replaceAll(RegExp(r'^[ \t]+|[ \t]+$'), '');
  return s.replaceAllMapped(
    RegExp(r'([.!?] |\n)([a-z])'),
    (m) => '${m[1]}${m[2]!.toUpperCase()}',
  );
}

/// Where dictated words go: between [base] (the text before the cursor when
/// listening started) and [tail] (the text after it).
class DictationSnapshot {
  const DictationSnapshot(this.base, this.tail);

  /// Splits [value] at its selection; a selected range is replaced.
  factory DictationSnapshot.of(TextEditingValue value) {
    final text = value.text;
    final selection = value.selection;
    if (!selection.isValid) return DictationSnapshot(text, '');
    final start = selection.start.clamp(0, text.length);
    final end = selection.end.clamp(0, text.length);
    return DictationSnapshot(text.substring(0, start), text.substring(end));
  }

  final String base;
  final String tail;

  /// The box with [words] inserted, the cursor right after them. [isFinal]
  /// adds a space before [tail] when it would touch the words.
  TextEditingValue apply(
    String words, {
    bool spokenPunctuation = true,
    bool isFinal = false,
  }) {
    var inserted = spokenPunctuation
        ? applySpokenPunctuation(words)
        : words.trim();
    if (inserted.isEmpty) {
      return TextEditingValue(
        text: '$base$tail',
        selection: TextSelection.collapsed(offset: base.length),
      );
    }
    final sentenceStart =
        base.trim().isEmpty || RegExp(r'([.!?]\s*|\n)$').hasMatch(base);
    if (sentenceStart) {
      inserted = inserted[0].toUpperCase() + inserted.substring(1);
    }
    final needsSpace =
        base.isNotEmpty &&
        !RegExp(r'\s$').hasMatch(base) &&
        !RegExp(r'^[\n,.!?:]').hasMatch(inserted);
    if (needsSpace) inserted = ' $inserted';
    final tailSpace =
        isFinal &&
            tail.isNotEmpty &&
            !RegExp(r'^[\s,.!?:]').hasMatch(tail) &&
            !RegExp(r'\s$').hasMatch(inserted)
        ? ' '
        : '';
    final head = '$base$inserted$tailSpace';
    return TextEditingValue(
      text: '$head$tail',
      selection: TextSelection.collapsed(offset: head.length),
    );
  }
}

enum VoiceCommand { send, stop, clear }

/// PerfTrack's default phrases (dictation.js: pt_dkw, pt_dstop, pt_dclear).
const voiceCommandPhrases = <VoiceCommand, List<String>>{
  VoiceCommand.send: ['send it', '发送'],
  VoiceCommand.stop: ['stop listening', '停止听写'],
  VoiceCommand.clear: ['clear everything', 'clear all', '全部清空', '清空'],
};

/// A command at the end of dictated text, and the text without it.
class VoiceCommandMatch {
  const VoiceCommandMatch(this.command, this.text);
  final VoiceCommand command;

  /// The dictated text without the phrase ('' for [VoiceCommand.clear]).
  final String text;
}

final _trailing = RegExp(r'[\s.,!?;:。，！？；：]+$');

/// The command [finalText] ends with, if any: "Hello there, send it." →
/// send with "Hello there". A repeated phrase ("send it send it") counts once.
/// English phrases must start at a word boundary ("resend it" isn't one).
VoiceCommandMatch? matchVoiceCommand(String finalText) {
  final stripped = finalText.replaceAll(_trailing, '');
  final lower = stripped.toLowerCase();
  for (final MapEntry(key: command, value: phrases)
      in voiceCommandPhrases.entries) {
    final sorted = [...phrases]..sort((a, b) => b.length.compareTo(a.length));
    for (final phrase in sorted) {
      if (!lower.endsWith(phrase)) continue;
      final cut = lower.length - phrase.length;
      final ascii = RegExp(r'^[a-z ]+$').hasMatch(phrase);
      if (ascii && cut > 0 && RegExp(r'[\w-]').hasMatch(lower[cut - 1])) {
        continue;
      }
      var rest = stripped.substring(0, cut).replaceAll(_trailing, '');
      while (rest.toLowerCase().endsWith(phrase)) {
        rest = rest
            .substring(0, rest.length - phrase.length)
            .replaceAll(_trailing, '');
      }
      return VoiceCommandMatch(
        command,
        command == VoiceCommand.clear ? '' : rest,
      );
    }
  }
  return null;
}
