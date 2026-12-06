import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/core/providers/app_providers.dart';
import 'package:localmind/core/providers/storage_providers.dart';
import 'package:localmind/core/theme/app_theme.dart';
import 'package:localmind/features/chat/providers/chat_providers.dart';
import 'package:localmind/features/chat/views/components/chat_input_bar.dart';
import 'package:localmind/features/servers/data/models/server.dart';
import 'package:localmind/features/servers/providers/server_providers.dart';
import 'package:localmind/features/settings/data/models/app_settings.dart';
import 'package:localmind/features/stt/providers/stt_providers.dart';
import 'package:localmind/features/tts/providers/tts_providers.dart';
import 'package:localmind/l10n/app_localizations.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:speech_to_text_platform_interface/speech_to_text_platform_interface.dart';

class _FakeSpeech extends SpeechToTextPlatform {
  int listens = 0;

  void say(String words, {bool last = false}) {
    onTextRecognition?.call(
      jsonEncode({
        'alternates': [
          {'recognizedWords': words, 'confidence': 0.9},
        ],
        'resultType': last ? 2 : 0,
      }),
    );
    // A real recognizer ends the session after the final result.
    if (last) onStatus?.call('done');
  }

  @override
  Future<bool> hasPermission() async => true;
  @override
  Future<bool> initialize({
    debugLogging = false,
    List<SpeechConfigOption>? options,
  }) async => true;
  @override
  Future<bool> listen({
    String? localeId,
    partialResults = true,
    onDevice = false,
    int listenMode = 0,
    sampleRate = 0,
    SpeechListenOptions? options,
  }) async {
    listens++;
    onStatus?.call('listening');
    return true;
  }

  @override
  Future<void> stop() async => onStatus?.call('done');
  @override
  Future<void> cancel() async {}
  @override
  Future<List<dynamic>> locales() async => [];
}

class _StubChatNotifier extends ChatNotifier {
  @override
  ChatState build() => const ChatState();
}

class _StubActiveServerNotifier extends ActiveServerNotifier {
  @override
  Server? build() => null;
}

class _StubServersNotifier extends ServersNotifier {
  @override
  Future<List<Server>> build() async => const [];
}

class _StubTtsNotifier extends TtsNotifier {
  @override
  TtsState build() => const TtsState();
}

class _Settings extends SettingsNotifier {
  _Settings(this._initial);
  final AppSettings _initial;

  @override
  AppSettings build() => _initial;
}

late SpeechToTextPlatform _originalPlatform;
late _FakeSpeech _fake;

Future<TextEditingController> _pumpBar(
  WidgetTester tester, {
  bool spokenPunctuation = true,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        chatProvider.overrideWith(_StubChatNotifier.new),
        activeServerProvider.overrideWith(_StubActiveServerNotifier.new),
        serversProvider.overrideWith(_StubServersNotifier.new),
        ttsProvider.overrideWith(_StubTtsNotifier.new),
        sttProvider.overrideWith(
          () => SttNotifier(speechFactory: SpeechToText.withMethodChannel),
        ),
        settingsProvider.overrideWith(
          () => _Settings(
            AppSettings(dictationSpokenPunctuation: spokenPunctuation),
          ),
        ),
      ],
      child: ShadTheme(
        data: AppTheme.lightShadTheme,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: ChatInputBar(onSend: (text, {attachments}) {}, onStop: () {}),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return tester.widget<TextField>(find.byType(TextField).first).controller!;
}

Future<void> _startListening(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Start listening'));
  await tester.pump();
  await tester.pump();
}

void main() {
  setUp(() {
    _originalPlatform = SpeechToTextPlatform.instance;
    _fake = _FakeSpeech();
    SpeechToTextPlatform.instance = _fake;
  });
  tearDown(() {
    SpeechToTextPlatform.instance = _originalPlatform;
  });

  testWidgets('dictated words go in at the cursor', (tester) async {
    final controller = await _pumpBar(tester);
    await tester.enterText(find.byType(TextField).first, 'Hello world');
    await tester.pump();
    controller.selection = const TextSelection.collapsed(offset: 5);
    await tester.pump();
    await _startListening(tester);
    _fake.say('there comma', last: true);
    await tester.pump();
    expect(controller.text, 'Hello there, world');
  });

  testWidgets('a second sentence continues after the first', (tester) async {
    final controller = await _pumpBar(tester);
    await _startListening(tester);
    _fake.say('one period', last: true);
    await tester.pump();
    expect(controller.text, 'One.');
    // The real recognizer ends the session after pauseFor; advance past it
    // (continuous mode automates the restart in P4).
    await tester.pump(const Duration(seconds: 6));
    await _startListening(tester);
    _fake.say('two');
    await tester.pump();
    expect(controller.text, 'One. Two');
  });

  testWidgets('spoken punctuation can be turned off', (tester) async {
    final controller = await _pumpBar(tester, spokenPunctuation: false);
    await _startListening(tester);
    _fake.say('a comma b', last: true);
    await tester.pump();
    expect(controller.text, 'A comma b');
  });

  testWidgets('typing while listening stops listening', (tester) async {
    final controller = await _pumpBar(tester);
    await _startListening(tester);
    _fake.say('hi');
    await tester.pump();
    await tester.enterText(find.byType(TextField).first, 'typed');
    await tester.pump();
    await tester.pump();
    expect(find.byTooltip('Start listening'), findsOneWidget);
    expect(controller.text, 'typed');
  });
}
