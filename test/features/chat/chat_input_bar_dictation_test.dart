import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/core/models/enums.dart';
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

  void say(String words, {bool last = false, bool endSession = true}) {
    onTextRecognition?.call(
      jsonEncode({
        'alternates': [
          {'recognizedWords': words, 'confidence': 0.9},
        ],
        'resultType': last ? 2 : 0,
      }),
    );
    // A real recognizer ends the session after the final result.
    if (last && endSession) onStatus?.call('done');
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

final _testServer = Server(
  id: 'remote',
  name: 'Remote',
  type: ServerType.ollama,
  host: '127.0.0.1',
  port: 11434,
  createdAt: DateTime.utc(2026, 9, 28),
  lastConnectedAt: DateTime.utc(2026, 9, 28),
  status: ConnectionStatus.connected,
);

Future<TextEditingController> _pumpBar(
  WidgetTester tester, {
  bool spokenPunctuation = true,
  bool voiceCommands = true,
  bool continuous = false,
  bool autoSend = false,
  List<String>? sent,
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
        activeChatTargetProvider.overrideWithValue(
          ActiveChatTarget(
            server: _testServer,
            selectedModel: null,
            effectiveModelId: 'm',
            modelLabel: 'M',
          ),
        ),
        settingsProvider.overrideWith(
          () => _Settings(
            AppSettings(
              dictationSpokenPunctuation: spokenPunctuation,
              dictationVoiceCommands: voiceCommands,
              // These tests drive the recognizer by hand; continuous mode
              // would restart it behind their back (stt_continuous_test.dart
              // covers it). The command tests opt in where PerfTrack keeps
              // listening after a command.
              dictationContinuous: continuous,
              // The countdown has its own tests below; the older dictation
              // tests leave it off so no periodic timer outlives them.
              dictationAutoSend: autoSend,
            ),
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
            body: ChatInputBar(
              onSend: (text, {attachments}) => sent?.add(text),
              onStop: () {},
            ),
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

  testWidgets('"send it" sends the words and keeps listening', (tester) async {
    final sent = <String>[];
    final controller = await _pumpBar(tester, sent: sent, continuous: true);
    await _startListening(tester);
    // endSession: false keeps the recognizer session (and its timers) down
    // to one; the continuous restart itself is covered by
    // stt_continuous_test.dart.
    _fake.say('hello there send it', last: true, endSession: false);
    await tester.pump();
    expect(sent, ['Hello there']);
    expect(controller.text, '');
    expect(find.byTooltip('Stop listening'), findsOneWidget);
  });

  testWidgets('"stop listening" stops and keeps the text', (tester) async {
    final sent = <String>[];
    final controller = await _pumpBar(tester, sent: sent);
    await _startListening(tester);
    _fake.say('draft reply stop listening', last: true);
    await tester.pump();
    expect(controller.text, 'Draft reply');
    expect(find.byTooltip('Start listening'), findsOneWidget);
    expect(sent, isEmpty);
  });

  testWidgets('"clear everything" empties the box and Undo brings it back', (
    tester,
  ) async {
    final controller = await _pumpBar(tester);
    await tester.enterText(find.byType(TextField).first, 'abc');
    await tester.pump();
    controller.selection = const TextSelection.collapsed(offset: 3);
    await tester.pump();
    await _startListening(tester);
    _fake.say('clear everything', last: true);
    await tester.pump();
    expect(controller.text, '');
    // Let the SnackBar finish its entrance animation before tapping.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect(controller.text, 'abc');
  });

  testWidgets('commands are plain words when the setting is off', (
    tester,
  ) async {
    final sent = <String>[];
    final controller = await _pumpBar(tester, voiceCommands: false, sent: sent);
    await _startListening(tester);
    _fake.say('ok send it', last: true);
    await tester.pump();
    expect(controller.text, 'Ok send it');
    expect(sent, isEmpty);
  });

  group('auto-send', () {
    testWidgets('a pause sends the dictated text', (tester) async {
      final sent = <String>[];
      await _pumpBar(tester, autoSend: true, sent: sent);
      await _startListening(tester);
      _fake.say('hello there', last: true, endSession: false);
      await tester.pump();
      expect(find.text('Auto-send in 2 s · tap to cancel'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(sent, ['Hello there']);
    });

    testWidgets('tapping the countdown cancels it', (tester) async {
      final sent = <String>[];
      final controller = await _pumpBar(tester, autoSend: true, sent: sent);
      await _startListening(tester);
      _fake.say('hello there', last: true, endSession: false);
      await tester.pump();
      expect(find.text('Auto-send in 2 s · tap to cancel'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('auto_send_countdown')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      expect(sent, isEmpty);
      expect(controller.text, 'Hello there');
    });

    testWidgets('speaking again resets it', (tester) async {
      final sent = <String>[];
      await _pumpBar(tester, autoSend: true, sent: sent);
      await _startListening(tester);
      _fake.say('one', last: true);
      await tester.pump();
      expect(find.textContaining('Auto-send'), findsOneWidget);
      // The user keeps the mic on: start the next run (the recognizer ended
      // with the final result, like a real Android session). Words arriving
      // now cancel the countdown.
      await tester.tap(find.byTooltip('Start listening'));
      await tester.pump();
      await tester.pump();
      _fake.say('two');
      await tester.pump();
      expect(find.textContaining('Auto-send'), findsNothing);
      // Let the package's pause timer retire the first session (it also
      // re-sends the last words as final on a delayed timer, which re-arms
      // the countdown), then unmount so every timer is disposed before that
      // re-armed countdown can fire.
      await tester.pump(const Duration(milliseconds: 6500));
      expect(sent, isEmpty);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('off in settings: no countdown', (tester) async {
      final sent = <String>[];
      await _pumpBar(tester, sent: sent);
      await _startListening(tester);
      _fake.say('x', last: true, endSession: false);
      await tester.pump();
      expect(find.textContaining('Auto-send'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      expect(sent, isEmpty);
    });
  });
}
