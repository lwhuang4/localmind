// Tests for the READ ALOUD setting (t87 D): a finished reply is read once,
// sending a message or opening another chat ends the reading, and voice
// mode keeps its own control of the reading.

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
    expect(tts.spoken, ['The answer is 42.']);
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
  }) async {
    spoken.add(text);
    state = state.copyWith(isSpeaking: true);
  }

  @override
  Future<void> stop() async {
    stops++;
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
  ChatState build() => const ChatState();

  @override
  Future<List<Message>> loadConversationMessages(String conversationId) async =>
      const [];

  @override
  Future<void> persistMessage(Message message) async {}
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
