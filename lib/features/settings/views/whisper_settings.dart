import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:localmind/core/providers/app_providers.dart';
import 'package:localmind/l10n/app_localizations.dart';

import '../../stt/whisper/whisper_models.dart';

/// Dictation engines (PerfTrack pt_deng: Whisper on phone or the phone's).
const dictationEngines = ['auto', 'whisper', 'phone'];

/// The Whisper rows of the dictation page: engine, model, word list and
/// simplified Chinese.
class WhisperSettings extends ConsumerWidget {
  const WhisperSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final model = whisperModelNamed(settings.whisperModel);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          title: Text(l10n.dictation_engine),
          subtitle: Text(l10n.dictation_engine_desc),
          trailing: DropdownButton<String>(
            key: const ValueKey('dictation_engine'),
            value: dictationEngines.contains(settings.dictationEngine)
                ? settings.dictationEngine
                : 'auto',
            items: [
              DropdownMenuItem(
                value: 'auto',
                child: Text(l10n.dictation_engine_auto),
              ),
              DropdownMenuItem(
                value: 'whisper',
                child: Text(l10n.dictation_engine_whisper),
              ),
              DropdownMenuItem(
                value: 'phone',
                child: Text(l10n.dictation_engine_phone),
              ),
            ],
            onChanged: (value) {
              if (value != null) notifier.setDictationEngine(value);
            },
          ),
        ),
        if (settings.dictationEngine != 'phone') ...[
          _WhisperModelTile(model: model),
          ListTile(
            title: Text(l10n.dictation_vocab),
            subtitle: TextFormField(
              key: const ValueKey('dictation_vocab'),
              initialValue: settings.dictationVocab,
              maxLines: 3,
              minLines: 1,
              decoration: InputDecoration(
                helperText: l10n.dictation_vocab_desc,
              ),
              onChanged: notifier.setDictationVocab,
            ),
          ),
          if (model.multilingual)
            SwitchListTile(
              key: const ValueKey('dictation_simplified'),
              title: Text(l10n.dictation_simplified),
              subtitle: Text(l10n.dictation_simplified_desc),
              value: settings.dictationSimplifiedChinese,
              onChanged: notifier.setDictationSimplifiedChinese,
            ),
        ],
      ],
    );
  }
}

/// The model choice, and Download / Delete for it.
class _WhisperModelTile extends ConsumerStatefulWidget {
  const _WhisperModelTile({required this.model});
  final WhisperModel model;

  @override
  ConsumerState<_WhisperModelTile> createState() => _WhisperModelTileState();
}

class _WhisperModelTileState extends ConsumerState<_WhisperModelTile> {
  double? _progress;
  String? _error;
  CancelToken? _cancel;

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }

  Future<void> _download() async {
    final model = widget.model;
    final cancel = _cancel = CancelToken();
    setState(() {
      _progress = 0;
      _error = null;
    });
    try {
      await ref
          .read(whisperModelStoreProvider)
          .download(
            model,
            cancel: cancel,
            onProgress: (p) {
              if (mounted) setState(() => _progress = p);
            },
          );
    } catch (e) {
      if (mounted && !cancel.isCancelled) setState(() => _error = '$e');
    } finally {
      _cancel = null;
      if (mounted) {
        setState(() => _progress = null);
        ref.invalidate(whisperModelInstalledProvider(model.name));
      }
    }
  }

  Future<void> _delete() async {
    final model = widget.model;
    await ref.read(whisperModelStoreProvider).delete(model);
    if (mounted) ref.invalidate(whisperModelInstalledProvider(model.name));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final model = widget.model;
    final installed =
        ref.watch(whisperModelInstalledProvider(model.name)).value ?? false;
    final progress = _progress;
    final String status;
    if (progress != null) {
      status = l10n.whisper_model_downloading((progress * 100).round());
    } else if (_error != null) {
      status = l10n.whisper_model_failed(_error!);
    } else if (installed) {
      status = l10n.whisper_model_ready;
    } else {
      status = l10n.whisper_model_desc(model.name, model.megabytes);
    }
    return ListTile(
      title: Row(
        children: [
          Flexible(child: Text(l10n.whisper_model)),
          const SizedBox(width: 12),
          DropdownButton<String>(
            key: const ValueKey('whisper_model'),
            value: model.name,
            items: [
              for (final m in whisperModels)
                DropdownMenuItem(
                  value: m.name,
                  child: Text('${m.name} (${m.megabytes} MB)'),
                ),
            ],
            onChanged: progress != null
                ? null
                : (value) {
                    if (value != null) {
                      ref
                          .read(settingsProvider.notifier)
                          .setWhisperModel(value);
                    }
                  },
          ),
        ],
      ),
      subtitle: Text(status),
      trailing: progress != null
          ? IconButton(
              key: const ValueKey('whisper_model_cancel'),
              icon: const Icon(Icons.close),
              onPressed: () => _cancel?.cancel(),
            )
          : installed
          ? TextButton(
              key: const ValueKey('whisper_model_delete'),
              onPressed: () => unawaited(_delete()),
              child: Text(l10n.whisper_model_delete),
            )
          : FilledButton(
              key: const ValueKey('whisper_model_download'),
              onPressed: () => unawaited(_download()),
              child: Text(l10n.whisper_model_download),
            ),
    );
  }
}
