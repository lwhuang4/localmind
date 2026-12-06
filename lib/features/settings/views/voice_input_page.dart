import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:localmind/core/providers/app_providers.dart';
import 'package:localmind/core/utils/system_insets.dart';
import 'package:localmind/l10n/app_localizations.dart';

import '../data/models/app_settings.dart';

/// Dictation settings (and, later, talk-over and the wake word).
class VoiceInputPage extends ConsumerWidget {
  const VoiceInputPage({super.key});

  /// Labels on this page, so the main settings search can lead here.
  static List<String> searchTerms(AppLocalizations l10n) => [
    l10n.dictation_spoken_punctuation,
    l10n.dictation_continuous,
    l10n.dictation_voice_commands,
    l10n.dictation_auto_send,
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
        ],
      ),
    );
  }
}
