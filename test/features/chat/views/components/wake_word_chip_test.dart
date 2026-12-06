import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:localmind/core/providers/app_providers.dart';
import 'package:localmind/core/services/app_haptics.dart';
import 'package:localmind/features/chat/views/components/wake_word_chip.dart';
import 'package:localmind/features/settings/data/models/app_settings.dart';
import 'package:localmind/features/stt/providers/wake_word_provider.dart';
import 'package:localmind/features/stt/wake_word.dart';
import 'package:localmind/l10n/app_localizations.dart';

class _Settings extends SettingsNotifier {
  _Settings(this._initial);
  final AppSettings _initial;
  @override
  AppSettings build() => _initial;
}

class _NullEngine implements KeywordEngine {
  @override
  String? accept(Float32List samples) => null;
  @override
  void dispose() {}
}

/// A wake controller that shows a fixed state and records chip taps.
class _FakeWake extends WakeWordController {
  _FakeWake(this._initial)
    : super(
        engine: (line, threshold) async => _NullEngine(),
        frames: () => const Stream.empty(),
        chime: () async {},
        micPermission: () async => true,
      );

  final WakeWordState _initial;
  int taps = 0;

  @override
  WakeWordState build() => _initial;

  @override
  void togglePaused() {
    taps++;
    state = const WakeWordState(WakeWordStatus.paused);
  }
}

Widget _host(_FakeWake fake) {
  return ProviderScope(
    overrides: [
      wakeWordProvider.overrideWith(() => fake),
      settingsProvider.overrideWith(
        () => _Settings(
          AppSettings(wakeWordEnabled: true, wakePhrase: 'hey mind'),
        ),
      ),
      appHapticsProvider.overrideWith((ref) => AppHaptics(() => false)),
    ],
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: Row(children: [WakeWordChip()])),
    ),
  );
}

void main() {
  const chip = ValueKey('wake_word_chip');

  Future<void> pumpChip(WidgetTester tester, WakeWordState s) async {
    await tester.pumpWidget(_host(_FakeWake(s)));
    await tester.pump();
  }

  Color iconColor(WidgetTester tester) {
    final icon = tester.widget<HugeIcon>(
      find.descendant(of: find.byKey(chip), matching: find.byType(HugeIcon)),
    );
    return icon.color!;
  }

  testWidgets('listening: accent ear with the tap-to-pause tooltip', (
    tester,
  ) async {
    await pumpChip(tester, const WakeWordState(WakeWordStatus.listening));

    expect(find.byKey(chip), findsOneWidget);
    expect(
      find.byTooltip('Listening for "Hey Mind" (tap to pause)'),
      findsOneWidget,
    );
    final theme = Theme.of(tester.element(find.byKey(chip)));
    expect(iconColor(tester), theme.colorScheme.primary);
  });

  testWidgets('on but not listening: muted ear with the reason', (
    tester,
  ) async {
    await pumpChip(
      tester,
      const WakeWordState(
        WakeWordStatus.idle,
        reason: WakeWordReason.dictating,
      ),
    );

    expect(find.byKey(chip), findsOneWidget);
    expect(
      find.byTooltip('Wake word on; not listening right now (dictating)'),
      findsOneWidget,
    );
    final theme = Theme.of(tester.element(find.byKey(chip)));
    expect(iconColor(tester), isNot(theme.colorScheme.primary));
  });

  testWidgets('paused: tap to listen again', (tester) async {
    await pumpChip(tester, const WakeWordState(WakeWordStatus.paused));

    expect(
      find.byTooltip('Wake word paused (tap to listen for "Hey Mind")'),
      findsOneWidget,
    );
  });

  testWidgets('tapping the listening ear pauses it', (tester) async {
    final fake = _FakeWake(const WakeWordState(WakeWordStatus.listening));
    await tester.pumpWidget(_host(fake));
    await tester.pump();

    await tester.tap(find.byKey(chip));
    await tester.pump();

    expect(fake.taps, 1);
    expect(
      find.byTooltip('Wake word paused (tap to listen for "Hey Mind")'),
      findsOneWidget,
    );
  });

  testWidgets('hidden when the wake word is off', (tester) async {
    await pumpChip(tester, const WakeWordState(WakeWordStatus.off));

    expect(find.byKey(chip), findsNothing);
  });
}
