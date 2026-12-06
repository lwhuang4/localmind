import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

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
import 'package:localmind/features/stt/providers/wake_word_provider.dart';
import 'package:localmind/features/stt/talk_over/talk_over.dart';
import 'package:localmind/features/stt/talk_over/talk_over_detector.dart';
import 'package:localmind/features/stt/utils/stt_error_messages.dart';
import 'package:localmind/features/stt/whisper/whisper_models.dart';
import 'package:localmind/features/tts/providers/tts_providers.dart';
import 'package:localmind/l10n/app_localizations.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:speech_to_text_platform_interface/speech_to_text_platform_interface.dart';

class _FakeSpeech extends SpeechToTextPlatform {
  int listens = 0;
  String? lastLocale;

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
    lastLocale = localeId;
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
  int stops = 0;

  @override
  TtsState build() => const TtsState();

  /// A reading starts or ends.
  void reading(bool on) => state = state.copyWith(isSpeaking: on);

  @override
  Future<void> stop() async {
    stops++;
    state = state.copyWith(isSpeaking: false);
  }
}

/// The talk-over microphone: frames the test pushes, the engines it opened.
class _FakeTalkOverMic {
  final frames = StreamController<Int16List>.broadcast();
  final opened = <TalkOverEngine>[];

  TalkOver make(void Function() onBargeIn) => TalkOver(
    onBargeIn: onBargeIn,
    startDelay: Duration.zero,
    loadProb: () async =>
        (_) => 1.0,
    frames: (engine, onStart) {
      opened.add(engine);
      scheduleMicrotask(() => onStart(true, false));
      return frames.stream;
    },
  );

  /// [ms] of 20 ms frames at amplitude [amp].
  void push(int ms, int amp) {
    for (var i = 0; i < ms ~/ 20; i++) {
      frames.add(Int16List.fromList(List.filled(320, amp)));
    }
  }
}

class _Settings extends SettingsNotifier {
  _Settings(this._initial);
  final AppSettings _initial;

  @override
  AppSettings build() => _initial;
}

late _Settings _settingsState;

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
  String talkOverMode = 'auto',
  String dictationEngine = 'auto',
  String dictationLocale = '',
  _FakeTalkOverMic? talkOverMic,
  List<String>? sent,
  bool sendLikeChat = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  ProviderContainer? scope;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        whisperModelPathProvider.overrideWithValue((_) async => null),
        if (talkOverMic != null)
          talkOverFactoryProvider.overrideWithValue(talkOverMic.make),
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
          () => _settingsState = _Settings(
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
              talkOverMode: talkOverMode,
              dictationEngine: dictationEngine,
              dictationLocale: dictationLocale,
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
              onSend: (text, {attachments}) {
                sent?.add(text);
                final container = scope;
                if (!sendLikeChat || container == null) return;
                // Like ChatNotifier.sendMessage: the mic closes while the
                // model answers, and the reply starts streaming.
                unawaited(container.read(sttProvider.notifier).stopListening());
                container.read(isStreamingProvider.notifier).setStreaming(true);
              },
              onStop: () {},
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  scope = ProviderScope.containerOf(tester.element(find.byType(ChatInputBar)));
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

  group('talk-over', () {
    _StubTtsNotifier tts(WidgetTester tester) =>
        ProviderScope.containerOf(
              tester.element(find.byType(ChatInputBar)),
            ).read(ttsProvider.notifier)
            as _StubTtsNotifier;

    testWidgets('talking over a reading stops it and dictates', (tester) async {
      final mic = _FakeTalkOverMic();
      await _pumpBar(tester, talkOverMic: mic);
      await _startListening(tester);
      expect(_fake.listens, 1);

      tts(tester).reading(true);
      await tester.pump();
      await tester.pump();
      expect(mic.opened, [TalkOverEngine.builtIn]);

      mic.push(600, 300); // the reading's echo, ~50 dB
      await tester.pump();
      expect(tts(tester).stops, 0);
      mic.push(600, 18000); // the user, ~85 dB
      await tester.pump();
      await tester.pump();
      expect(tts(tester).stops, 1);
      expect(_fake.listens, 2);
    });

    ProviderContainer scope(WidgetTester tester) =>
        ProviderScope.containerOf(tester.element(find.byType(ChatInputBar)));

    Future<void> sendByVoice(WidgetTester tester) async {
      await _startListening(tester);
      _fake.say('hello there', last: true, endSession: false);
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(find.byTooltip('Start listening'), findsOneWidget);
    }

    testWidgets('a reply read while it streams: talk-over listens, and '
        'dictation comes back after a long reading (t93)', (tester) async {
      final mic = _FakeTalkOverMic();
      final sent = <String>[];
      await _pumpBar(
        tester,
        talkOverMic: mic,
        autoSend: true,
        continuous: true,
        sendLikeChat: true,
        sent: sent,
      );
      await sendByVoice(tester);
      expect(sent, ['Hello there']);
      expect(scope(tester).read(dictationHoldProvider), isTrue);

      // The first sentence is read while the reply is still coming.
      tts(tester).reading(true);
      await tester.pump();
      await tester.pump();
      expect(mic.opened, [TalkOverEngine.builtIn]);

      // The reply ends long before its reading does.
      scope(tester).read(isStreamingProvider.notifier).setStreaming(false);
      await tester.pump(const Duration(milliseconds: 300));
      expect(_fake.listens, 1);
      await tester.pump(const Duration(minutes: 3));
      expect(_fake.listens, 1);
      expect(scope(tester).read(dictationHoldProvider), isTrue);

      tts(tester).reading(false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pump();
      expect(_fake.listens, 2);
      expect(find.byTooltip('Stop listening'), findsOneWidget);
      expect(scope(tester).read(dictationHoldProvider), isFalse);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a reading of over 2 minutes while dictating: dictation '
        'comes back after it', (tester) async {
      await _pumpBar(tester, continuous: true);
      await _startListening(tester);
      tts(tester).reading(true);
      await tester.pump();
      await tester.pump();
      expect(find.byTooltip('Start listening'), findsOneWidget);
      await tester.pump(const Duration(minutes: 3));
      tts(tester).reading(false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pump();
      expect(_fake.listens, 2);
      expect(find.byTooltip('Stop listening'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a reply that is not read: dictation comes back after it', (
      tester,
    ) async {
      await _pumpBar(
        tester,
        autoSend: true,
        continuous: true,
        sendLikeChat: true,
      );
      await sendByVoice(tester);
      scope(tester).read(isStreamingProvider.notifier).setStreaming(false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(_fake.listens, 2);
      expect(scope(tester).read(dictationHoldProvider), isFalse);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('off: a reading only pauses dictation', (tester) async {
      final mic = _FakeTalkOverMic();
      await _pumpBar(tester, talkOverMode: 'off', talkOverMic: mic);
      await _startListening(tester);
      tts(tester).reading(true);
      await tester.pump();
      await tester.pump();
      expect(mic.opened, isEmpty);
    });

    testWidgets('auto: no talk-over when not dictating', (tester) async {
      final mic = _FakeTalkOverMic();
      await _pumpBar(tester, talkOverMic: mic);
      tts(tester).reading(true);
      await tester.pump();
      await tester.pump();
      expect(mic.opened, isEmpty);
    });

    testWidgets('on: talk-over without dictation, the mic closes after', (
      tester,
    ) async {
      final mic = _FakeTalkOverMic();
      await _pumpBar(tester, talkOverMode: 'on', talkOverMic: mic);
      tts(tester).reading(true);
      await tester.pump();
      await tester.pump();
      expect(mic.opened, hasLength(1));
      expect(mic.frames.hasListener, isTrue);
      tts(tester).reading(false);
      await tester.pump();
      expect(mic.frames.hasListener, isFalse);
      await tester.pump(const Duration(seconds: 1));
    });
  });

  testWidgets('Whisper chosen but its model missing: an error, no listening', (
    tester,
  ) async {
    await _pumpBar(tester, dictationEngine: 'whisper');
    await _startListening(tester);
    expect(_fake.listens, 0);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ChatInputBar)),
    );
    expect(container.read(sttProvider).error, whisperModelMissingCode);
  });

  group('dictation language chip', () {
    const chipKey = ValueKey('dictation_language_chip');

    Future<void> tapChip(WidgetTester tester) async {
      await tester.tap(find.byKey(chipKey));
      await tester.pump();
      await tester.pump();
    }

    testWidgets('a tap cycles auto, EN, 中 and the running listen follows', (
      tester,
    ) async {
      await _pumpBar(tester);
      expect(
        find.descendant(of: find.byKey(chipKey), matching: find.text('A')),
        findsOneWidget,
      );
      await _startListening(tester);
      expect(_fake.listens, 1);
      expect(_fake.lastLocale, isNull);

      await tapChip(tester);
      expect(_settingsState.state.dictationLocale, 'en-US');
      expect(_fake.listens, 2); // dictating: restarted with the new language
      expect(_fake.lastLocale, 'en-US');
      expect(
        find.descendant(of: find.byKey(chipKey), matching: find.text('EN')),
        findsOneWidget,
      );

      await tapChip(tester);
      expect(_settingsState.state.dictationLocale, 'zh-CN');
      expect(_fake.listens, 3);
      expect(_fake.lastLocale, 'zh-CN');
      expect(
        find.descendant(of: find.byKey(chipKey), matching: find.text('\u4e2d')),
        findsOneWidget,
      );

      await tapChip(tester);
      expect(_settingsState.state.dictationLocale, isEmpty);
      expect(_fake.listens, 4);
      expect(_fake.lastLocale, isNull);
    });

    testWidgets('not dictating: a tap saves it and the next listen uses it', (
      tester,
    ) async {
      await _pumpBar(tester);
      await tapChip(tester);
      expect(_fake.listens, 0);
      await _startListening(tester);
      expect(_fake.lastLocale, 'en-US');
    });

    testWidgets('a saved other locale shows its short code; a tap goes auto', (
      tester,
    ) async {
      await _pumpBar(tester, dictationLocale: 'ja-JP');
      expect(
        find.descendant(of: find.byKey(chipKey), matching: find.text('JA')),
        findsOneWidget,
      );
      await tapChip(tester);
      expect(_settingsState.state.dictationLocale, isEmpty);
      expect(
        find.descendant(of: find.byKey(chipKey), matching: find.text('A')),
        findsOneWidget,
      );
    });

    testWidgets('the tooltip names the language (PerfTrack DLANGS)', (
      tester,
    ) async {
      await _pumpBar(tester, dictationLocale: 'zh-CN');
      expect(
        find.byTooltip(
          'Dictation language: \u4e2d\u6587 Mandarin (tap to change)',
        ),
        findsOneWidget,
      );
    });
  });

  testWidgets('the phone recognizer shows words live, before the phrase ends', (
    tester,
  ) async {
    final controller = await _pumpBar(tester);
    await _startListening(tester);
    _fake.say('what is');
    await tester.pump();
    expect(controller.text, 'What is');
    _fake.say('what is the weather');
    await tester.pump();
    expect(controller.text, 'What is the weather');
    _fake.say('what is the weather', last: true);
    await tester.pump();
    expect(controller.text, 'What is the weather');
  });

  testWidgets('an empty final takes the live words back out', (tester) async {
    final controller = await _pumpBar(tester);
    await tester.enterText(find.byType(TextField).first, 'Hi');
    await tester.pump();
    await _startListening(tester);
    _fake.say('hmm');
    await tester.pump();
    expect(controller.text, 'Hi hmm');
    _fake.say('', last: true);
    await tester.pump();
    expect(controller.text, 'Hi');
  });
}
