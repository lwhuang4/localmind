import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/core/providers/app_providers.dart';
import 'package:localmind/core/providers/storage_providers.dart';
import 'package:localmind/core/theme/app_theme.dart';
import 'package:localmind/features/settings/data/models/app_settings.dart';
import 'package:localmind/features/settings/views/voice_input_page.dart';
import 'package:localmind/l10n/app_localizations.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _app(Widget home) => ShadTheme(
  data: AppTheme.lightShadTheme,
  child: MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: home,
  ),
);

/// Pumps the page with the real [SettingsNotifier] on a mocked prefs, and
/// returns the container plus the saved-settings reader.
Future<(ProviderContainer, SharedPreferences)> _pumpPage(
  WidgetTester tester, {
  List<LocaleName>? locales,
  Map<String, Object> savedSettings = const {},
}) async {
  SharedPreferences.setMockInitialValues(savedSettings);
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      dictationLocalesProvider.overrideWith((ref) async => locales ?? const []),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: _app(const VoiceInputPage()),
    ),
  );
  await tester.pumpAndSettle();
  return (container, prefs);
}

void main() {
  testWidgets('switches change the dictation settings and are saved', (
    tester,
  ) async {
    final (container, prefs) = await _pumpPage(tester);
    expect(container.read(settingsProvider).dictationAutoSend, isTrue);
    await tester.tap(find.byKey(const ValueKey('dictation_auto_send')));
    await tester.pumpAndSettle();
    expect(container.read(settingsProvider).dictationAutoSend, isFalse);
    expect(
      AppSettings.fromJson(prefs.getString('appSettings')!).dictationAutoSend,
      isFalse,
    );
    // The pause dropdown only shows while auto-send is on.
    expect(
      find.byKey(const ValueKey('dictation_auto_send_seconds')),
      findsNothing,
    );
  });

  testWidgets('the pause length can be chosen', (tester) async {
    final (container, _) = await _pumpPage(tester);
    await tester.tap(find.byKey(const ValueKey('dictation_auto_send_seconds')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('5 s').last);
    await tester.pumpAndSettle();
    expect(container.read(settingsProvider).dictationAutoSendSeconds, 5);
  });

  testWidgets('voice commands and spoken punctuation can be turned off', (
    tester,
  ) async {
    final (container, _) = await _pumpPage(tester);
    await tester.tap(find.byKey(const ValueKey('dictation_voice_commands')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('dictation_spoken_punctuation')),
    );
    await tester.pumpAndSettle();
    final settings = container.read(settingsProvider);
    expect(settings.dictationVoiceCommands, isFalse);
    expect(settings.dictationSpokenPunctuation, isFalse);
  });

  testWidgets('Mandarin comes first and picking it is saved', (tester) async {
    final (container, prefs) = await _pumpPage(
      tester,
      locales: [
        LocaleName('en-US', 'English'),
        LocaleName('zh-CN', '中文（中国）'),
        LocaleName('fr-FR', 'français'),
      ],
    );
    await tester.tap(find.byKey(const ValueKey('dictation_locale')));
    await tester.pumpAndSettle();
    // Mandarin sits right under "Phone default", above English.
    expect(
      tester.getTopLeft(find.text('中文（中国）').last).dy,
      lessThan(tester.getTopLeft(find.text('English').last).dy),
    );
    await tester.tap(find.text('中文（中国）').last);
    await tester.pumpAndSettle();
    expect(container.read(settingsProvider).dictationLocale, 'zh-CN');
    expect(
      AppSettings.fromJson(prefs.getString('appSettings')!).dictationLocale,
      'zh-CN',
    );
  });

  testWidgets('a saved locale the recognizer dropped stays listed', (
    tester,
  ) async {
    final settings = AppSettings(dictationLocale: 'zh-TW');
    await _pumpPage(
      tester,
      locales: [LocaleName('en-US', 'English')],
      savedSettings: {'appSettings': settings.toJson()},
    );
    expect(find.text('zh-TW'), findsWidgets);
  });

  testWidgets('Mandarin is offered even when the recognizer lists none', (
    tester,
  ) async {
    final (container, _) = await _pumpPage(
      tester,
      locales: [LocaleName('fr-FR', 'français')],
    );
    await tester.tap(find.byKey(const ValueKey('dictation_locale')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('中文（普通话）').last);
    await tester.pumpAndSettle();
    expect(container.read(settingsProvider).dictationLocale, 'zh-CN');
  });
}
