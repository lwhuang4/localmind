import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/core/providers/app_providers.dart';
import 'package:localmind/core/providers/storage_providers.dart';
import 'package:localmind/core/theme/app_theme.dart';
import 'package:localmind/features/settings/data/models/app_settings.dart';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:localmind/features/settings/views/voice_input_page.dart';
import 'package:localmind/features/stt/providers/wake_word_provider.dart';
import 'package:localmind/features/stt/whisper/whisper_backend.dart';
import 'package:localmind/features/stt/whisper/whisper_models.dart';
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

/// Models "on the phone" in memory; a download goes 50 % then 100 %.
class _FakeStore extends WhisperModelStore {
  _FakeStore() : super(backend: _NoBackend());
  final have = <String>{};
  final downloads = <String>[];

  @override
  Future<File?> installed(WhisperModel m) async =>
      have.contains(m.name) ? File('/m/${m.file}') : null;

  @override
  Future<File> download(
    WhisperModel m, {
    void Function(double progress)? onProgress,
    CancelToken? cancel,
  }) async {
    downloads.add(m.name);
    onProgress?.call(0.5);
    onProgress?.call(1);
    have.add(m.name);
    return File('/m/${m.file}');
  }

  @override
  Future<void> delete(WhisperModel m) async => have.remove(m.name);
}

class _NoBackend implements WhisperBackend {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

late _FakeStore _store;

/// Pumps the page with the real [SettingsNotifier] on a mocked prefs, and
/// returns the container plus the saved-settings reader.
Future<(ProviderContainer, SharedPreferences)> _pumpPage(
  WidgetTester tester, {
  List<LocaleName>? locales,
  Map<String, Object> savedSettings = const {},
}) async {
  // The whole page fits, so every row is built.
  tester.view.physicalSize = const Size(1080, 4000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(savedSettings);
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      dictationLocalesProvider.overrideWith((ref) async => locales ?? const []),
      whisperModelStoreProvider.overrideWithValue(_store),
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
  setUp(() => _store = _FakeStore());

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

  testWidgets('talk-over: engine choice, and Off hides it', (tester) async {
    final (container, _) = await _pumpPage(tester);
    expect(container.read(settingsProvider).talkOverMode, 'auto');
    await tester.tap(find.byKey(const ValueKey('talk_over_engine')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('WebRTC (AEC3)').last);
    await tester.pumpAndSettle();
    expect(container.read(settingsProvider).talkOverEngine, 'aec3');

    await tester.tap(find.byKey(const ValueKey('talk_over_mode')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Off').last);
    await tester.pumpAndSettle();
    expect(container.read(settingsProvider).talkOverMode, 'off');
    expect(find.byKey(const ValueKey('talk_over_engine')), findsNothing);
  });

  testWidgets('Whisper: download the model, then Delete; Phone hides it', (
    tester,
  ) async {
    final (container, _) = await _pumpPage(tester);
    expect(container.read(settingsProvider).dictationEngine, 'auto');
    expect(find.text('small · 181 MB'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('whisper_model_download')));
    await tester.pumpAndSettle();
    expect(_store.downloads, ['small']);
    expect(find.text('On this phone'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('whisper_model_delete')));
    await tester.pumpAndSettle();
    expect(_store.have, isEmpty);

    await tester.tap(find.byKey(const ValueKey('dictation_engine')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Phone recognizer').last);
    await tester.pumpAndSettle();
    expect(container.read(settingsProvider).dictationEngine, 'phone');
    expect(find.byKey(const ValueKey('whisper_model')), findsNothing);
  });

  testWidgets('Whisper: the word list is saved; simplified Chinese only for '
      'the multilingual model', (tester) async {
    final (container, _) = await _pumpPage(tester);
    // The default model, small, is multilingual.
    expect(find.byKey(const ValueKey('dictation_simplified')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('dictation_vocab')),
      'AXN, LP9',
    );
    await tester.pumpAndSettle();
    expect(container.read(settingsProvider).dictationVocab, 'AXN, LP9');
    container.read(settingsProvider.notifier).setWhisperModel('small.en');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('dictation_simplified')), findsNothing);
  });

  testWidgets('wake word: own phrase checked as typed; only a good one is '
      'saved', (tester) async {
    final (container, _) = await _pumpPage(tester);
    await tester.tap(find.byKey(const ValueKey('wake_word')));
    await tester.pumpAndSettle();
    expect(container.read(settingsProvider).wakeWordEnabled, isTrue);
    await tester.runAsync(() => container.read(wakeVocabProvider.future));
    await tester.enterText(
      find.byKey(const ValueKey('wake_phrase')),
      'ok google',
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('wakes another assistant'), findsOneWidget);
    expect(container.read(settingsProvider).wakePhrase, 'hey mind');
    await tester.enterText(
      find.byKey(const ValueKey('wake_phrase')),
      'hey jarvis',
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('wakes another assistant'), findsNothing);
    expect(container.read(settingsProvider).wakePhrase, 'hey jarvis');
  });

  testWidgets('the read-new-replies-aloud switch is saved', (tester) async {
    final (container, prefs) = await _pumpPage(tester);
    expect(container.read(settingsProvider).autoSpeakEnabled, isFalse);
    await tester.tap(find.byKey(const ValueKey('auto_speak_replies')));
    await tester.pumpAndSettle();
    expect(container.read(settingsProvider).autoSpeakEnabled, isTrue);
    expect(
      AppSettings.fromJson(prefs.getString('appSettings')!).autoSpeakEnabled,
      isTrue,
    );
  });
}
