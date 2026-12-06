// Tests for the READ ALOUD setting (t87 D): a finished reply is read once,
// sending a message or opening another chat ends the reading, and voice
// mode keeps its own control of the reading. t90: the reply is read while
// it streams, sentence by sentence, and not again when it completes.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:localmind/core/models/enums.dart';
import 'package:localmind/core/providers/app_providers.dart';
import 'package:localmind/core/providers/chat_background_service_provider.dart';
import 'package:localmind/core/providers/storage_providers.dart';
import 'package:localmind/core/services/chat_background_service.dart';
import 'package:localmind/features/chat/data/chat_service.dart';
import 'package:localmind/features/chat/data/models/chat_parameters.dart';
import 'package:localmind/features/chat/data/models/message.dart' show Message;
import 'package:localmind/features/chat/data/tools/tool_definition.dart';
import 'package:localmind/features/chat/data/tools/tool_registry.dart';
import 'package:localmind/features/chat/providers/chat_mcp_providers.dart';
import 'package:localmind/features/chat/providers/chat_notifier.dart';
import 'package:localmind/features/chat/providers/chat_params_providers.dart';
import 'package:localmind/features/chat/providers/chat_service_providers.dart';
import 'package:localmind/features/chat/providers/model_selection_providers.dart';
import 'package:localmind/features/chat/providers/tooling_providers.dart';
import 'package:localmind/features/conversations/data/models/conversation.dart';
import 'package:localmind/features/conversations/providers/conversation_providers.dart'
    as conv;
import 'package:localmind/features/servers/data/models/server.dart';
import 'package:localmind/features/servers/providers/server_providers.dart';
import 'package:localmind/features/settings/data/models/app_settings.dart';
import 'package:localmind/features/tts/providers/tts_providers.dart';
import 'package:localmind/features/voice_mode/providers/voice_mode_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Set per test before the settings are first read.
bool autoSpeakOn = false;
VoiceModeState voiceMode = const VoiceModeState();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _ControllableChatService chatService;
  late _RecordingTts tts;
  late ProviderContainer container;
  late _TestChatNotifier notifier;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    chatService = _ControllableChatService();
    tts = _RecordingTts();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        activeServerProvider.overrideWith(_RemoteServerNotifier.new),
        activeChatTargetProvider.overrideWithValue(
          ActiveChatTarget(
            server: _remoteServer,
            selectedModel: null,
            effectiveModelId: 'model',
            modelLabel: 'Model',
          ),
        ),
        chatProvider.overrideWith(_TestChatNotifier.new),
        chatServiceProvider.overrideWithValue(chatService),
        chatServiceFactoryProvider.overrideWithValue((_) => chatService),
        chatParamsProvider.overrideWithValue(ChatParameters.defaults()),
        chatMcpConfigProvider.overrideWith(_DisabledMcpNotifier.new),
        toolRegistryProvider.overrideWithValue(ToolRegistry(providers: [])),
        chatBackgroundServiceProvider.overrideWithValue(
          _TestChatBackgroundService(),
        ),
        settingsProvider.overrideWith(_TestSettingsNotifier.new),
        voiceModeProvider.overrideWith(_VoiceModeNotifier.new),
        ttsProvider.overrideWith(() => tts),
        conv.conversationsProvider.overrideWith(_FakeConversationsNotifier.new),
      ],
    );
    await container.read(conv.conversationsProvider.future);
    notifier = container.read(chatProvider.notifier) as _TestChatNotifier;
  });

  tearDown(() {
    container.dispose();
    autoSpeakOn = false;
    voiceMode = const VoiceModeState();
  });

  Future<void> pump() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> replyInA(String text) async {
    await notifier.loadConversation(_conversationA);
    await notifier.sendMessage('Hi');
    await pump();
    expect(chatService.controllers, hasLength(1));
    chatService.emit(text);
    await chatService.finish();
    await pump();
  }

  test('a finished reply is read aloud once', () async {
    autoSpeakOn = true;
    await replyInA('The answer is 42.');
    expect(tts.read, ['The answer is 42.']);
    expect(tts.spoken, isEmpty, reason: 'read while streaming, not again');
    expect(tts.events.last, 'end');
  });

  /// Past the chat's 80 ms UI update, which carries the streamed text.
  Future<void> tick() async {
    await Future<void>.delayed(const Duration(milliseconds: 120));
    await pump();
  }

  Future<void> startInA() async {
    await notifier.loadConversation(_conversationA);
    await notifier.sendMessage('Hi');
    await pump();
  }

  test('sentences are read as they stream in, in order; the last partial '
      'is read when the reply ends', () async {
    autoSpeakOn = true;
    await startInA();
    chatService.emit('Hello there. How');
    await tick();
    expect(tts.read, ['Hello there.']);
    expect(tts.events.first, 'begin');
    chatService.emit(' are you? I am');
    await tick();
    expect(tts.read, ['Hello there.', 'How are you?']);
    chatService.emit(' fine');
    await tick();
    expect(tts.read, hasLength(2));
    await chatService.finish();
    await pump();
    expect(tts.read, ['Hello there.', 'How are you?', 'I am fine.']);
    expect(tts.spoken, isEmpty);
    expect(tts.events.last, 'end');
  });

  test('code in a streaming reply is not read', () async {
    autoSpeakOn = true;
    await startInA();
    chatService.emit('Run this:\n```dart\nprint(1);\n');
    await tick();
    expect(tts.read, ['Run this:']);
    chatService.emit('print(2);\n```\nThat prints. Done');
    await tick();
    await chatService.finish();
    await pump();
    expect(tts.read.join(' '), isNot(contains('print(')));
    expect(tts.read.join(' '), contains('code omitted'));
    expect(tts.read.last, 'Done.');
  });

  test('stopping the reading drops the rest of the reply', () async {
    autoSpeakOn = true;
    await startInA();
    chatService.emit('One. Two');
    await tick();
    await container.read(ttsProvider.notifier).stop();
    chatService.emit(' more. Three.');
    await tick();
    await chatService.finish();
    await pump();
    expect(tts.read, ['One.']);
    expect(tts.spoken, isEmpty, reason: 'not read again at completion');
  });

  test('a stopped generation reads what it has, then stops', () async {
    autoSpeakOn = true;
    await startInA();
    chatService.emit('One. Two');
    await tick();
    await notifier.cancelStream();
    await pump();
    expect(tts.read, ['One.', 'Two.']);
    expect(tts.events.last, 'end');
    expect(tts.spoken, isEmpty);
  });

  Message assistant(
    String id,
    String content, {
    String? parent,
    MessageStatus status = MessageStatus.streaming,
  }) => Message(
    id: id,
    conversationId: _conversationA.id,
    role: MessageRole.assistant,
    content: content,
    createdAt: DateTime.utc(2026, 11, 30),
    status: status,
    parentMessageId: parent,
  );

  /// A reply in two tool rounds: round A, then its continuation B.
  Future<void> toolRounds({bool stopAfterA = false}) async {
    await notifier.loadConversation(_conversationA);
    final a0 = assistant('a', '');
    notifier.setState(
      container
          .read(chatProvider)
          .copyWith(allMessages: [a0], streamingMessage: a0),
    );
    notifier.setState(
      container
          .read(chatProvider)
          .copyWith(streamingMessage: assistant('a', 'Let me look. ')),
    );
    if (stopAfterA) await container.read(ttsProvider.notifier).stop();
    final aDone = assistant(
      'a',
      'Let me look.',
      status: MessageStatus.complete,
    );
    final b0 = assistant('b', '', parent: 'a');
    notifier.setState(
      container
          .read(chatProvider)
          .copyWith(allMessages: [aDone, b0], streamingMessage: b0),
    );
    notifier.setState(
      container
          .read(chatProvider)
          .copyWith(
            streamingMessage: assistant('b', 'Found it. Bye', parent: 'a'),
          ),
    );
    final bDone = assistant(
      'b',
      'Found it. Bye',
      parent: 'a',
      status: MessageStatus.complete,
    );
    notifier.setState(
      container
          .read(chatProvider)
          .copyWith(allMessages: [aDone, bDone], clearStreaming: true),
    );
  }

  test('a tool round goes on in the same reading', () async {
    autoSpeakOn = true;
    await toolRounds();
    expect(tts.read, ['Let me look.', 'Found it.', 'Bye.']);
    expect(tts.events, [
      'begin',
      'append',
      'retarget',
      'append',
      'append',
      'end',
    ]);
  });

  test('a reading stopped in one tool round stays stopped', () async {
    autoSpeakOn = true;
    await toolRounds(stopAfterA: true);
    expect(tts.read, ['Let me look.']);
    expect(tts.events.where((e) => e == 'begin'), hasLength(1));
  });

  test('a long reply is cut at the read-aloud limit, once', () async {
    autoSpeakOn = true;
    await startInA();
    final sentence = '${'word ' * 30}end. ';
    for (var i = 0; i < 40; i++) {
      chatService.emit(sentence);
    }
    await tick();
    await chatService.finish();
    await pump();
    final all = tts.read.join(' ');
    expect(all.length, lessThanOrEqualTo(4100));
    expect(RegExp('left out').allMatches(all), hasLength(1));
  });

  test('nothing is read when the setting is off', () async {
    autoSpeakOn = false;
    await replyInA('The answer is 42.');
    expect(tts.spoken, isEmpty);
  });

  test('sending a message ends the reading', () async {
    autoSpeakOn = true;
    await replyInA('First reply.');
    final before = tts.stops;
    await notifier.sendMessage('And again?');
    expect(tts.stops, before + 1);
    await chatService.finish();
    await pump();
  });

  test('sending with nothing being read leaves the TTS alone', () async {
    autoSpeakOn = false;
    await replyInA('First reply.');
    await notifier.sendMessage('And again?');
    expect(tts.stops, 0);
    await chatService.finish();
    await pump();
  });

  test('opening another chat ends the reading', () async {
    autoSpeakOn = true;
    await replyInA('First reply.');
    final before = tts.stops;
    await notifier.loadConversation(_conversationB);
    expect(tts.stops, before + 1);
  });

  test('voice mode keeps its own control of the reading', () async {
    autoSpeakOn = true;
    voiceMode = const VoiceModeState(
      isActive: true,
      phase: VoiceModePhase.listening,
    );
    // Voice mode's own UI would have built the provider already.
    container.read(voiceModeProvider);
    await replyInA('First reply.');
    expect(tts.spoken, isEmpty);
    await notifier.sendMessage('And again?');
    expect(tts.stops, 0);
    await chatService.finish();
    await pump();
  });
}

class _RecordingTts extends TtsNotifier {
  _RecordingTts() : super(player: _FakeAudioPlayer());

  final spoken = <String>[];
  int stops = 0;

  /// Streamed reading: begin/append/end calls, the text appended, and the
  /// message being read.
  final events = <String>[];
  final read = <String>[];
  String? _streamId;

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
  }) async {
    spoken.add(text);
    state = state.copyWith(isSpeaking: true);
  }

  @override
  void beginStream({required String messageId, String? conversationId}) {
    events.add('begin');
    _streamId = messageId;
  }

  @override
  void appendStream(String messageId, String text) {
    if (messageId != _streamId) return;
    events.add('append');
    read.add(text);
    state = state.copyWith(isSpeaking: true);
  }

  @override
  void endStream(String messageId) {
    if (messageId != _streamId) return;
    events.add('end');
  }

  @override
  bool isStreaming(String messageId) => _streamId == messageId;

  @override
  void retargetStream(String from, String to) {
    if (from != _streamId) return;
    events.add('retarget');
    _streamId = to;
  }

  @override
  Future<void> stop() async {
    stops++;
    _streamId = null;
    state = state.copyWith(isSpeaking: false);
  }
}

class _FakeAudioPlayer extends Fake implements AudioPlayer {}

class _ControllableChatService implements ChatService {
  final List<StreamController<ChatResponse>> controllers = [];

  void emit(String content) {
    controllers.last.add(
      ChatResponse(type: ChatResponseType.message, content: content),
    );
  }

  Future<void> finish() async {
    controllers.last.add(const ChatResponse(type: ChatResponseType.done));
    await controllers.last.close();
  }

  @override
  Stream<ChatResponse> sendMessage({
    required Server server,
    required String modelId,
    required List<Message> messages,
    required ChatParameters params,
    List<McpIntegration>? integrations,
    List<ToolDefinition>? tools,
    bool continueGeneration = false,
  }) {
    final controller = StreamController<ChatResponse>();
    controllers.add(controller);
    return controller.stream;
  }

  @override
  void cancelStream() {}
}

class _TestChatNotifier extends ChatNotifier {
  @override
  ChatState build() {
    followRepliesForReading();
    return const ChatState();
  }

  @override
  Future<List<Message>> loadConversationMessages(String conversationId) async =>
      const [];

  @override
  Future<void> persistMessage(Message message) async {}

  void setState(ChatState value) => state = value;
}

class _TestSettingsNotifier extends SettingsNotifier {
  @override
  AppSettings build() => AppSettings(
    mcpEnabled: false,
    newChatMcpEnabled: false,
    resumeLastChat: false,
    autoGenerateTitle: false,
    autoSpeakEnabled: autoSpeakOn,
  );
}

class _VoiceModeNotifier extends VoiceModeNotifier {
  @override
  VoiceModeState build() => voiceMode;
}

class _TestChatBackgroundService extends ChatBackgroundService {
  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}
}

class _FakeConversationsNotifier extends conv.ConversationsNotifier {
  @override
  Future<List<Conversation>> build() async => [_conversationA, _conversationB];

  @override
  Future<void> syncConversationStats(
    String id, {
    required int messageCount,
    required int characterCount,
    String? preview,
  }) async {}

  @override
  Future<void> updateTokenCount(String id, int totalTokenCount) async {}

  @override
  Future<void> incrementPromptsProcessed(String id) async {}
}

class _RemoteServerNotifier extends ActiveServerNotifier {
  @override
  Server? build() => _remoteServer;
}

class _DisabledMcpNotifier extends ChatMcpConfigNotifier {
  @override
  ChatMcpConfig build() => const ChatMcpConfig(enabled: false);
}

final _remoteServer = Server(
  id: 'remote',
  name: 'Remote',
  type: ServerType.ollama,
  host: '127.0.0.1',
  port: 11434,
  createdAt: DateTime.utc(2026, 9, 28),
  lastConnectedAt: DateTime.utc(2026, 9, 28),
  status: ConnectionStatus.connected,
);

final _conversationA = Conversation(
  id: 'conversation-a',
  title: 'Chat A',
  createdAt: DateTime.utc(2026, 9, 28),
  updatedAt: DateTime.utc(2026, 9, 28),
);

final _conversationB = Conversation(
  id: 'conversation-b',
  title: 'Chat B',
  createdAt: DateTime.utc(2026, 9, 28),
  updatedAt: DateTime.utc(2026, 9, 28),
);
