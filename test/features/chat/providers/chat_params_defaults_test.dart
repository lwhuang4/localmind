import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/core/models/enums.dart';
import 'package:localmind/core/providers/app_providers.dart';
import 'package:localmind/core/providers/storage_providers.dart';
import 'package:localmind/features/chat/providers/chat_params_providers.dart';
import 'package:localmind/features/chat/providers/model_selection_providers.dart';
import 'package:localmind/features/conversations/data/models/conversation.dart';
import 'package:localmind/features/conversations/providers/conversation_providers.dart'
    as conv;
import 'package:localmind/features/servers/data/models/server.dart';
import 'package:localmind/features/servers/providers/server_providers.dart';
import 'package:localmind/features/settings/data/models/app_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

Server _server(ServerType type) => Server(
  id: type.name,
  name: type.name,
  type: type,
  host: '127.0.0.1',
  port: 8787,
  createdAt: DateTime.utc(2026, 11, 29),
  lastConnectedAt: DateTime.utc(2026, 11, 29),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<ProviderContainer> container({
    required Server server,
    AppSettings? settings,
    Conversation? conversation,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final c = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        settingsProvider.overrideWith(
          () => _Settings(settings ?? AppSettings()),
        ),
        activeServerProvider.overrideWith(() => _Server(server)),
        activeModelContextLengthProvider.overrideWith((ref) async => null),
        conv.activeConversationProvider.overrideWith(
          () => _ActiveConversation(conversation),
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  test('max tokens defaults to 32k; the old 2048 default moves to it once', () {
    expect(AppSettings().maxTokens, 32768);
    expect(AppSettings.fromMap(const {}).maxTokens, 32768);
    expect(AppSettings.fromMap(const {'maxTokens': 2048}).maxTokens, 32768);
    expect(AppSettings.fromMap(const {'maxTokens': 4000}).maxTokens, 4000);
    // After the move, a deliberate 2048 stays.
    final chosen = AppSettings.fromMap(const {
      'maxTokens': 2048,
    }).copyWith(maxTokens: 2048);
    expect(AppSettings.fromJson(chosen.toJson()).maxTokens, 2048);
  });

  test(
    'a remote server that reports no context is assumed to have 32k',
    () async {
      final c = await container(server: _server(ServerType.openAICompatible));
      await c.read(activeModelContextLengthProvider.future);
      final params = c.read(chatParamsProvider);
      expect(params.contextLength, 32768);
      expect(params.contextLengthExplicit, isFalse);
      expect(params.maxTokens, 32768);
    },
  );

  test('on-device keeps its context setting', () async {
    final c = await container(server: _server(ServerType.onDevice));
    await c.read(activeModelContextLengthProvider.future);
    expect(c.read(chatParamsProvider).contextLength, 4096);
  });

  test('a chosen context length and per-chat overrides are kept', () async {
    final chosen = await container(
      server: _server(ServerType.openAICompatible),
      settings: AppSettings(contextLength: 8192, contextLengthOverridden: true),
    );
    expect(chosen.read(chatParamsProvider).contextLength, 8192);

    final perChat = await container(
      server: _server(ServerType.openAICompatible),
      conversation: Conversation(
        id: 'c',
        title: 'Chat',
        createdAt: DateTime.utc(2026, 11, 29),
        updatedAt: DateTime.utc(2026, 11, 29),
        contextLength: 16384,
        maxTokens: 1024,
      ),
    );
    final params = perChat.read(chatParamsProvider);
    expect(params.contextLength, 16384);
    expect(params.maxTokens, 1024);
  });
}

class _Settings extends SettingsNotifier {
  _Settings(this._settings);
  final AppSettings _settings;

  @override
  AppSettings build() => _settings;
}

class _Server extends ActiveServerNotifier {
  _Server(this._server);
  final Server _server;

  @override
  Server? build() => _server;
}

class _ActiveConversation extends conv.ActiveConversationNotifier {
  _ActiveConversation(this._conversation);
  final Conversation? _conversation;

  @override
  Conversation? build() => _conversation;
}
