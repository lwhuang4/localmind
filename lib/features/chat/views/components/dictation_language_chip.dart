import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/providers/app_providers.dart';
import '../../../../core/services/app_haptics.dart';
import '../../../../l10n/app_localizations.dart';

/// The dictation-language chip by the mic (PerfTrack's langChip/clang,
/// settings.js 25-37 and chat.js 2077): it shows 'A' (auto), 'EN' or
/// '中' (or the short code of another saved locale); a tap cycles
/// auto, English, 中文 Mandarin and back, and the next listen uses it.
class DictationLanguageChip extends ConsumerWidget {
  const DictationLanguageChip({super.key, this.onCycled});

  /// Called after the new locale is saved; the chat box restarts a running
  /// dictation so the new language takes hold right away.
  final void Function(String locale)? onCycled;

  static String _lang(String locale) =>
      locale.split(RegExp('[-_]')).first.toLowerCase();

  /// PerfTrack's 'A', 'EN' and '中'; anything else keeps its own code.
  static String shortCode(String locale) {
    if (locale.isEmpty) return 'A';
    if (_lang(locale) == 'en') return 'EN';
    if (_lang(locale) == 'zh') return '中';
    return _lang(locale).toUpperCase();
  }

  /// The language names PerfTrack's DLANGS shows in the tooltip.
  static String nameOf(String locale) {
    if (locale.isEmpty) return 'Auto';
    if (_lang(locale) == 'en') return 'English';
    if (_lang(locale) == 'zh') return '中文 Mandarin';
    return locale;
  }

  /// auto → English → 中文 → auto; any other saved locale goes back to
  /// auto (PerfTrack chat.js clang()).
  static String nextOf(String locale) {
    if (locale.isEmpty) return 'en-US';
    if (_lang(locale) == 'en') return 'zh-CN';
    return '';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locale = ref.watch(settingsProvider.select((s) => s.dictationLocale));
    return Tooltip(
      message: AppLocalizations.of(
        context,
      )!.dictation_language_tip(nameOf(locale)),
      child: GestureDetector(
        key: const ValueKey('dictation_language_chip'),
        behavior: HitTestBehavior.opaque,
        onTap: () {
          ref.read(appHapticsProvider).light();
          final next = nextOf(locale);
          ref.read(settingsProvider.notifier).setDictationLocale(next);
          onCycled?.call(next);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 6),
          child: Text(
            shortCode(locale),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: Theme.of(
                context,
              ).colorScheme.onSurface.withValues(alpha: 0.6),
            ),
          ),
        ),
      ),
    );
  }
}
