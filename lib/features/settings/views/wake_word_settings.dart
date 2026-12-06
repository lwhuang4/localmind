import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:localmind/core/providers/app_providers.dart';
import 'package:localmind/l10n/app_localizations.dart';

import '../../stt/providers/wake_word_provider.dart';
import '../../stt/utils/wake_phrase.dart';

/// The wake word rows: on/off, the user's own phrase (checked as typed;
/// only a usable phrase is saved), sensitivity and the chime.
class WakeWordSettings extends ConsumerStatefulWidget {
  const WakeWordSettings({super.key});

  @override
  ConsumerState<WakeWordSettings> createState() => _WakeWordSettingsState();
}

class _WakeWordSettingsState extends ConsumerState<WakeWordSettings> {
  late final TextEditingController _phrase;
  String? _error;

  @override
  void initState() {
    super.initState();
    _phrase = TextEditingController(
      text: ref.read(settingsProvider).wakePhrase,
    );
  }

  @override
  void dispose() {
    _phrase.dispose();
    super.dispose();
  }

  void _onPhrase(String text) {
    final vocab = ref.read(wakeVocabProvider).value;
    if (vocab == null) return;
    final check = checkWakePhrase(text, vocab);
    setState(() => _error = check.error);
    if (check.ok) ref.read(settingsProvider.notifier).setWakePhrase(text);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SwitchListTile(
          key: const ValueKey('wake_word'),
          title: Text(l10n.wake_word),
          subtitle: Text(l10n.wake_word_desc),
          value: settings.wakeWordEnabled,
          onChanged: notifier.setWakeWordEnabled,
        ),
        if (settings.wakeWordEnabled) ...[
          ListTile(
            title: Text(l10n.wake_phrase),
            subtitle: TextField(
              key: const ValueKey('wake_phrase'),
              controller: _phrase,
              decoration: InputDecoration(
                hintText: l10n.wake_phrase_hint,
                errorText: _error,
                errorMaxLines: 3,
              ),
              onChanged: _onPhrase,
            ),
          ),
          ListTile(
            title: Text(l10n.wake_sensitivity),
            subtitle: Text(l10n.wake_sensitivity_desc),
            trailing: DropdownButton<String>(
              key: const ValueKey('wake_sensitivity'),
              value:
                  const [
                    'low',
                    'normal',
                    'high',
                  ].contains(settings.wakeWordSensitivity)
                  ? settings.wakeWordSensitivity
                  : 'normal',
              items: [
                DropdownMenuItem(
                  value: 'low',
                  child: Text(l10n.wake_sensitivity_low),
                ),
                DropdownMenuItem(
                  value: 'normal',
                  child: Text(l10n.wake_sensitivity_normal),
                ),
                DropdownMenuItem(
                  value: 'high',
                  child: Text(l10n.wake_sensitivity_high),
                ),
              ],
              onChanged: (value) {
                if (value != null) notifier.setWakeWordSensitivity(value);
              },
            ),
          ),
          SwitchListTile(
            key: const ValueKey('wake_chime'),
            title: Text(l10n.wake_chime),
            value: settings.wakeWordChime,
            onChanged: notifier.setWakeWordChime,
          ),
        ],
      ],
    );
  }
}
