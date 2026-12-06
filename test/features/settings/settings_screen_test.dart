import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/core/models/enums.dart';
import 'package:localmind/core/providers/app_providers.dart';
import 'package:localmind/core/providers/storage_providers.dart';
import 'package:localmind/core/services/android_assistant_service.dart';
import 'package:localmind/core/theme/app_theme.dart';
import 'package:localmind/features/personas/data/models/persona.dart';
import 'package:localmind/features/personas/providers/personas_providers.dart';
import 'package:localmind/features/servers/data/models/server.dart';
import 'package:localmind/features/servers/providers/server_providers.dart';
import 'package:localmind/features/settings/views/settings_screen.dart';
import 'package:localmind/features/tts/data/voice_preview.dart';
import 'package:localmind/features/tts/providers/tts_providers.dart';
import 'package:localmind/l10n/app_localizations.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoServers extends ServersNotifier {
  @override
  Future<List<Server>> build() async => const [];
}

class _NoPersonas extends PersonasNotifier {
  @override
  Future<List<Persona>> build() async => const [];
}

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  List<Override> overrides = const [],
}) async {
  // The test font draws every glyph a full em wide; give rows room.
  tester.view.physicalSize = const Size(700, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      packageInfoProvider.overrideWith(
        (ref) async => PackageInfo(
          appName: 'LocalMind',
          packageName: 'test',
          version: '1.0.0',
          buildNumber: '1',
        ),
      ),
      serversProvider.overrideWith(_NoServers.new),
      personasNotifierProvider.overrideWith(_NoPersonas.new),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: ShadTheme(
        data: AppTheme.lightShadTheme,
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: SettingsViews()),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 100));
  return container;
}

class _RecordingTts extends TtsNotifier {
  final spoken = <(String, String?, bool)>[];
  @override
  TtsState build() => const TtsState();
  @override
  Future<void> speak(
    String text, {
    EngineId? engineId,
    String? voiceId,
    bool isPreview = false,
    String? messageId,
    String? conversationId,
    bool streamed = false,
  }) async => spoken.add((text, voiceId, isPreview));
}

class _FakeAssistant extends AndroidAssistantService {
  _FakeAssistant() : super(supportedPlatform: true);

  AndroidAssistantStatus status = AndroidAssistantStatus.available;
  int requests = 0;

  @override
  Future<AndroidAssistantStatus> getStatus() async => status;

  @override
  Future<bool> requestRole() async {
    requests++;
    return false;
  }

  @override
  Future<void> openSettings() async {}
}

void main() {
  testWidgets('Set as default opens Android\'s page with a hint; status '
      'refreshes on return', (tester) async {
    final assistant = _FakeAssistant();
    await _pump(
      tester,
      overrides: [androidAssistantServiceProvider.overrideWithValue(assistant)],
    );
    final button = find.text('Set as default assistant');
    await tester.scrollUntilVisible(
      button,
      300,
      scrollable: find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pump();
    expect(find.text('Not active'), findsOneWidget);
    expect(find.byKey(const ValueKey('assistant_choose_hint')), findsOneWidget);

    await tester.tap(button);
    await tester.pump();
    expect(assistant.requests, 1);
    expect(
      find.textContaining('choose LocalMind', findRichText: true),
      findsWidgets,
    );

    // The user picks it in Android settings and comes back.
    assistant.status = AndroidAssistantStatus.active;
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    await tester.pump();
    expect(find.text('Active'), findsOneWidget);
    expect(find.byKey(const ValueKey('assistant_choose_hint')), findsNothing);
  });

  testWidgets('scrolled settings stay below the status bar', (tester) async {
    tester.view.padding = const FakeViewPadding(top: 40);
    addTearDown(tester.view.resetPadding);
    await _pump(tester);
    expect(tester.getTopLeft(find.byType(CustomScrollView)).dy, 40);
  });

  testWidgets('search keeps matching rows and hides the rest', (tester) async {
    await _pump(tester);
    expect(find.text('Haptic Feedback'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('settings_search')),
      'haptic',
    );
    await tester.pump();
    expect(find.text('Haptic Feedback'), findsOneWidget);
    expect(find.text('Streaming Responses'), findsNothing);
    expect(find.text('Language'), findsNothing);
  });

  testWidgets('search finds options one level down', (tester) async {
    await _pump(tester);
    await tester.enterText(
      find.byKey(const ValueKey('settings_search')),
      'temperature',
    );
    await tester.pump();
    expect(find.text('More chat options'), findsOneWidget);
    expect(find.text('Haptic Feedback'), findsNothing);

    await tester.tap(find.text('More chat options'));
    await tester.pumpAndSettle();
    expect(find.text('Send temperature'), findsOneWidget);
  });

  testWidgets('the theme control switches the app theme', (tester) async {
    final container = await _pump(tester);
    await tester.tap(find.text('Dark').first);
    await tester.pump();
    expect(container.read(themeModeProvider), AppThemeType.dark);
  });

  for (final (code, name) in [('pl', 'Polski'), ('vi', 'Tiếng Việt')]) {
    testWidgets('the language dropdown saves $name', (tester) async {
      final container = await _pump(tester);
      final language = find.byWidgetPredicate(
        (widget) =>
            widget is DropdownButton<String?> &&
            widget.items!.any((item) => item.value == code),
      );

      await tester.tap(language);
      await tester.pumpAndSettle();
      final option = find.text(name).last;
      await tester.ensureVisible(option);
      await tester.tap(option);
      await tester.pumpAndSettle();

      expect(container.read(settingsProvider).localeCode, code);
      final prefs = container.read(sharedPreferencesProvider);
      expect(prefs.getString('appSettings'), contains('"localeCode":"$code"'));
    });
  }

  testWidgets('switch rows toggle from anywhere on the row', (tester) async {
    final container = await _pump(tester);
    final before = container.read(settingsProvider).hapticFeedbackEnabled;
    await tester.tap(find.text('Haptic Feedback'));
    await tester.pump();
    expect(container.read(settingsProvider).hapticFeedbackEnabled, !before);
  });

  testWidgets('the read-new-replies-aloud row saves the setting', (
    tester,
  ) async {
    final container = await _pump(tester);
    expect(container.read(settingsProvider).autoSpeakEnabled, isFalse);
    final row = find.text('Read new replies aloud');
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pump();
    expect(container.read(settingsProvider).autoSpeakEnabled, isTrue);
  });

  testWidgets('the phone engine can get a saved Chinese voice', (tester) async {
    final container = await _pump(
      tester,
      overrides: [
        systemZhVoicesProvider.overrideWith(
          (ref) async => const [
            {'locale': 'zh-CN', 'name': 'xiaowei'},
          ],
        ),
      ],
    );
    const channel = MethodChannel('flutter_tts');
    final ttsCalls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          ttsCalls.add(call);
          if (call.method == 'getDefaultVoice') {
            return const {'name': 'engdefault', 'locale': 'en-US'};
          }
          return 1;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    final dropdown = find.byKey(const ValueKey('tts_system_voice_zh'));
    expect(dropdown, findsOneWidget);
    // Disabled until a voice is chosen.
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('tts_system_voice_zh_preview')),
          )
          .onPressed,
      isNull,
    );
    await tester.scrollUntilVisible(
      dropdown,
      300,
      scrollable: find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('xiaowei').last);
    await tester.pumpAndSettle();
    expect(
      container.read(settingsProvider).ttsSystemVoiceZh,
      jsonEncode(const {'locale': 'zh-CN', 'name': 'xiaowei'}),
    );
    // The picked voice speaks its sample and the engine voice is restored.
    final spoken = ttsCalls
        .where((c) => c.method == 'speak')
        .map((c) => c.arguments is Map ? c.arguments['text'] : c.arguments)
        .toList();
    expect(spoken, [VoicePreview.zhSample]);
    expect(ttsCalls.last.method, 'setVoice');
    expect(ttsCalls.last.arguments, const {
      'name': 'engdefault',
      'locale': 'en-US',
    });
    // The row now offers a replay button.
    final replay = find.byKey(const ValueKey('tts_system_voice_zh_preview'));
    expect(replay, findsOneWidget);
    await tester.tap(replay);
    await tester.pumpAndSettle();
    expect(ttsCalls.where((c) => c.method == 'speak'), hasLength(2));
  });

  testWidgets('picking a bundled voice reads a sample in it', (tester) async {
    final tts = _RecordingTts();
    final container = await _pump(
      tester,
      overrides: [ttsProvider.overrideWith(() => tts)],
    );
    container.read(settingsProvider.notifier).setTtsEngine(EngineId.piper);
    await tester.pumpAndSettle();
    final voice = voicesForEngine(EngineId.piper).last;
    final chip = find.text(voice.name);
    await tester.scrollUntilVisible(
      chip,
      300,
      scrollable: find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(container.read(settingsProvider).ttsVoiceId, voice.id);
    expect(tts.spoken, [(VoicePreview.enSample, voice.id, true)]);
  });
}
