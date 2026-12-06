import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:localmind/core/providers/app_providers.dart';
import 'package:localmind/core/utils/system_insets.dart';
import 'package:localmind/l10n/app_localizations.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../../stt/talk_over/talk_over.dart';
import '../data/models/app_settings.dart';
import 'wake_word_settings.dart';
import 'whisper_settings.dart';

/// Recognizer locales the phone offers for dictation.
final dictationLocalesProvider = FutureProvider<List<LocaleName>>((ref) async {
  try {
    // Android 13+ asks the on-device recognizer, which may never answer.
    return await SpeechToText().locales().timeout(
      const Duration(seconds: 5),
      onTimeout: () => const [],
    );
  } catch (_) {
    // No plugin channel (tests, unsupported platform): only the default.
    return const [];
  }
});

/// Always offered: the phone's online recognizer takes them even when the
/// on-device one (all Android 13+ lists) has no language pack for them.
final _alwaysOffered = [
  LocaleName('zh-CN', '中文（普通话）'),
  LocaleName('en-US', 'English (US)'),
];

/// Mandarin first, then English, then the rest: the two people actually
/// look for come to the top of the picker. zh-CN and en-US are always there.
List<LocaleName> orderDictationLocales(List<LocaleName> locales) {
  final ids = {for (final l in locales) l.localeId.toLowerCase()};
  locales = [
    ...locales,
    for (final l in _alwaysOffered)
      if (!ids.contains(l.localeId.toLowerCase())) l,
  ];
  int rank(LocaleName locale) {
    final id = locale.localeId.toLowerCase();
    if (id.startsWith('zh') || id.startsWith('cmn')) return 0;
    if (id.startsWith('en')) return 1;
    return 2;
  }

  return [...locales]..sort((a, b) {
    final byRank = rank(a).compareTo(rank(b));
    return byRank != 0 ? byRank : a.localeId.compareTo(b.localeId);
  });
}

/// Dictation settings (and, later, talk-over and the wake word).
/// Dictation and talk-over settings (and, later, the wake word).
class VoiceInputPage extends ConsumerWidget {
  const VoiceInputPage({super.key});

  /// Labels on this page, so the main settings search can lead here.
  static List<String> searchTerms(AppLocalizations l10n) => [
    l10n.dictation_spoken_punctuation,
    l10n.dictation_continuous,
    l10n.dictation_voice_commands,
    l10n.dictation_auto_send,
    l10n.dictation_engine,
    l10n.whisper_model,
    l10n.dictation_vocab,
    l10n.talk_over,
    l10n.talk_over_engine,
    l10n.wake_word,
    l10n.wake_phrase,
    l10n.auto_speak_replies,
    l10n.keep_screen_on_in_chat,
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.voice_input_settings)),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          24 + bottomSystemInset(context),
        ),
        children: [
          _LanguageSetting(
            selected: settings.dictationLocale,
            onChanged: notifier.setDictationLocale,
          ),
          const WhisperSettings(),
          SwitchListTile(
            key: const ValueKey('dictation_spoken_punctuation'),
            title: Text(l10n.dictation_spoken_punctuation),
            subtitle: Text(l10n.dictation_spoken_punctuation_desc),
            value: settings.dictationSpokenPunctuation,
            onChanged: notifier.setDictationSpokenPunctuation,
          ),
          SwitchListTile(
            key: const ValueKey('dictation_continuous'),
            title: Text(l10n.dictation_continuous),
            subtitle: Text(l10n.dictation_continuous_desc),
            value: settings.dictationContinuous,
            onChanged: notifier.setDictationContinuous,
          ),
          SwitchListTile(
            key: const ValueKey('dictation_voice_commands'),
            title: Text(l10n.dictation_voice_commands),
            subtitle: Text(l10n.dictation_voice_commands_desc),
            value: settings.dictationVoiceCommands,
            onChanged: notifier.setDictationVoiceCommands,
          ),
          SwitchListTile(
            key: const ValueKey('dictation_auto_send'),
            title: Text(l10n.dictation_auto_send),
            subtitle: Text(l10n.dictation_auto_send_desc),
            value: settings.dictationAutoSend,
            onChanged: notifier.setDictationAutoSend,
          ),
          if (settings.dictationAutoSend)
            ListTile(
              title: Text(l10n.dictation_auto_send_seconds),
              trailing: DropdownButton<int>(
                key: const ValueKey('dictation_auto_send_seconds'),
                value: settings.dictationAutoSendSeconds,
                items: [
                  for (final s in autoSendSecondsChoices)
                    DropdownMenuItem(
                      value: s,
                      child: Text(l10n.dictation_seconds(s)),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) {
                    notifier.setDictationAutoSendSeconds(value);
                  }
                },
              ),
            ),
          ListTile(
            title: Text(l10n.talk_over),
            subtitle: Text(l10n.talk_over_desc),
            trailing: DropdownButton<String>(
              key: const ValueKey('talk_over_mode'),
              value: talkOverModes.contains(settings.talkOverMode)
                  ? settings.talkOverMode
                  : 'auto',
              items: [
                DropdownMenuItem(
                  value: 'auto',
                  child: Text(l10n.talk_over_auto),
                ),
                DropdownMenuItem(value: 'on', child: Text(l10n.talk_over_on)),
                DropdownMenuItem(value: 'off', child: Text(l10n.talk_over_off)),
              ],
              onChanged: (value) {
                if (value != null) notifier.setTalkOverMode(value);
              },
            ),
          ),
          if (settings.talkOverMode != 'off')
            ListTile(
              title: Text(l10n.talk_over_engine),
              subtitle: Text(l10n.talk_over_engine_desc),
              trailing: DropdownButton<String>(
                key: const ValueKey('talk_over_engine'),
                value: talkOverEngines.contains(settings.talkOverEngine)
                    ? settings.talkOverEngine
                    : 'built-in',
                items: [
                  DropdownMenuItem(
                    value: 'built-in',
                    child: Text(l10n.talk_over_engine_builtin),
                  ),
                  DropdownMenuItem(
                    value: 'aec3',
                    child: Text(l10n.talk_over_engine_aec3),
                  ),
                ],
                onChanged: (value) {
                  if (value != null) notifier.setTalkOverEngine(value);
                },
              ),
            ),
          const WakeWordSettings(),
          SwitchListTile(
            key: const ValueKey('auto_speak_replies'),
            title: Text(l10n.auto_speak_replies),
            subtitle: Text(l10n.auto_speak_replies_desc),
            value: settings.autoSpeakEnabled,
            onChanged: notifier.setAutoSpeakEnabled,
          ),
          SwitchListTile(
            key: const ValueKey('keep_screen_on_in_chat'),
            title: Text(l10n.keep_screen_on_in_chat),
            subtitle: Text(l10n.keep_screen_on_in_chat_desc),
            value: settings.keepScreenOnInChat,
            onChanged: notifier.setKeepScreenOnInChat,
          ),
        ],
      ),
    );
  }
}

/// Recognizer language; `''` keeps the phone's default. The saved choice
/// stays listed even when the recognizer no longer offers it.
class _LanguageSetting extends ConsumerWidget {
  const _LanguageSetting({required this.selected, required this.onChanged});

  final String selected;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final locales = orderDictationLocales(
      ref.watch(dictationLocalesProvider).value ?? const [],
    );
    final known = {for (final l in locales) l.localeId};
    return ListTile(
      title: Text(l10n.dictation_locale),
      subtitle: Text(l10n.dictation_locale_desc),
      trailing: DropdownButton<String>(
        key: const ValueKey('dictation_locale'),
        value: selected,
        items: [
          DropdownMenuItem(
            value: '',
            child: Text(l10n.dictation_locale_default),
          ),
          for (final l in locales)
            DropdownMenuItem(
              value: l.localeId,
              child: Text(l.name.isEmpty ? l.localeId : l.name),
            ),
          if (selected.isNotEmpty && !known.contains(selected))
            DropdownMenuItem(value: selected, child: Text(selected)),
        ],
        onChanged: (value) {
          if (value != null) onChanged(value);
        },
      ),
    );
  }
}
