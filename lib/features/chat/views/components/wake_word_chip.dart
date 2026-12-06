import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../../../core/providers/app_providers.dart';
import '../../../../core/services/app_haptics.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../stt/providers/wake_word_provider.dart';

/// The ear chip next to the mic (PerfTrack's wake icon, dictation.js
/// 1327-1352): accent and breathing while it listens for the wake phrase,
/// muted while the wake word is on but not listening right now, dimmed when
/// the user paused it. Tapping it pauses or resumes the wake word for this
/// chat session. Hidden while the wake word setting is off.
class WakeWordChip extends ConsumerStatefulWidget {
  const WakeWordChip({super.key});

  @override
  ConsumerState<WakeWordChip> createState() => _WakeWordChipState();
}

class _WakeWordChipState extends ConsumerState<WakeWordChip>
    with SingleTickerProviderStateMixin {
  late final AnimationController _breath = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  void _syncBreath(WakeWordStatus status) {
    if (status == WakeWordStatus.listening) {
      if (!_breath.isAnimating) _breath.repeat(reverse: true);
    } else {
      _breath.stop();
    }
  }

  String _tip(AppLocalizations l10n, WakeWordState s, String phrase) {
    switch (s.status) {
      case WakeWordStatus.listening:
        return l10n.wake_chip_listening(phrase);
      case WakeWordStatus.paused:
        return l10n.wake_chip_paused(phrase);
      case WakeWordStatus.idle:
      case WakeWordStatus.off:
        return l10n.wake_chip_on(_reason(l10n, s));
    }
  }

  String _reason(AppLocalizations l10n, WakeWordState s) {
    switch (s.reason) {
      case WakeWordReason.dictating:
        return l10n.wake_reason_dictating;
      case WakeWordReason.readingAloud:
        return l10n.wake_reason_reading;
      case WakeWordReason.inBackground:
        return l10n.wake_reason_background;
      case WakeWordReason.voiceMode:
        return l10n.wake_reason_voice_mode;
      case WakeWordReason.noMicPermission:
        return l10n.wake_reason_no_mic;
      case WakeWordReason.noModel:
        return l10n.wake_reason_no_model;
      case WakeWordReason.badPhrase:
        return l10n.wake_reason_bad_phrase;
      case WakeWordReason.waitingAfterDictation:
        return l10n.wake_reason_wait;
      case WakeWordReason.failed:
        return l10n.wake_reason_failed(s.failure);
      case WakeWordReason.starting:
      case null:
        return l10n.wake_reason_starting;
    }
  }

  /// PerfTrack's title(): show the phrase the way a person would read it.
  static String _titleCase(String phrase) => phrase
      .split(RegExp(r'\s+'))
      .map(
        (w) =>
            w.isEmpty ? w : w[0].toUpperCase() + w.substring(1).toLowerCase(),
      )
      .join(' ');

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(wakeWordProvider);
    ref.listen<WakeWordState>(wakeWordProvider, (_, next) {
      _syncBreath(next.status);
    });
    _syncBreath(s.status);
    if (s.status == WakeWordStatus.off) return const SizedBox.shrink();

    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final listening = s.status == WakeWordStatus.listening;
    final paused = s.status == WakeWordStatus.paused;
    final wakePhrase = ref.watch(
      settingsProvider.select((st) => st.wakePhrase),
    );
    final phrase = _titleCase(wakePhrase);

    return Tooltip(
      message: _tip(l10n, s, phrase),
      child: GestureDetector(
        key: const ValueKey('wake_word_chip'),
        behavior: HitTestBehavior.opaque,
        onTap: () {
          ref.read(appHapticsProvider).light();
          ref.read(wakeWordProvider.notifier).togglePaused();
        },
        child: AnimatedBuilder(
          animation: _breath,
          builder: (context, child) => Opacity(
            opacity: listening ? 0.55 + 0.45 * _breath.value : 1.0,
            child: child,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: HugeIcon(
              icon: paused
                  ? HugeIcons.strokeRoundedEarOff
                  : HugeIcons.strokeRoundedEar,
              size: 20,
              color: listening
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onSurface.withValues(alpha: 0.45),
            ),
          ),
        ),
      ),
    );
  }
}
